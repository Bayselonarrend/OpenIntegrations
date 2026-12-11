use std::io::{ErrorKind, Read, Write};
use std::mem::ManuallyDrop;
use std::net::TcpStream;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use rustls::pki_types::ServerName;
use rustls::{ClientConfig, ClientConnection, Stream};
use suppaftp::{FtpError, FtpResult, TlsConnector, TlsStream};

struct Shared {
    conn: Mutex<ClientConnection>,
    /// Сокет рядом с соединением: билет читается и из потока команды, и из канала данных.
    sock: std::cell::UnsafeCell<ManuallyDrop<TcpStream>>,
    taken: AtomicBool,
    /// Канал данных vsftpd закрывает без close_notify, когда reuse не сошёлся.
    data: bool,
}

// Сокет и соединение использует один поток компоненты. Sync нужен только типу коннектора.
unsafe impl Send for Shared {}
unsafe impl Sync for Shared {}

pub struct ControlSlot {
    current: Mutex<Option<Arc<Shared>>>,
}

impl ControlSlot {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            current: Mutex::new(None),
        })
    }
}

pub struct SessionConnector {
    config: Arc<ClientConfig>,
    slot: Arc<ControlSlot>,
}

static CURRENT_CONFIG: Mutex<Option<Arc<ClientConfig>>> = Mutex::new(None);

impl SessionConnector {
    pub fn new(config: ClientConfig) -> (Self, Arc<ControlSlot>) {
        let config = Arc::new(config);
        *CURRENT_CONFIG.lock().unwrap_or_else(|err| err.into_inner()) = Some(config.clone());
        let slot = ControlSlot::new();
        (
            Self {
                config,
                slot: slot.clone(),
            },
            slot,
        )
    }

    pub fn from_shared(config: Arc<ClientConfig>) -> Self {
        let slot = ControlSlot::new();
        Self { config, slot }
    }
}

pub fn current_config() -> Option<Arc<ClientConfig>> {
    CURRENT_CONFIG
        .lock()
        .unwrap_or_else(|err| err.into_inner())
        .clone()
}

impl std::fmt::Debug for SessionConnector {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("SessionConnector")
    }
}

pub struct SessionStream {
    io: SessionIo,
    slot: Option<Arc<ControlSlot>>,
    shutdown: bool,
    harvest_on_drop: bool,
}

pub struct SessionIo {
    shared: Arc<Shared>,
}

impl std::fmt::Debug for SessionStream {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("SessionStream")
    }
}

impl TlsConnector for SessionConnector {
    type Stream = SessionStream;

    fn connect(&self, domain: &str, stream: TcpStream) -> FtpResult<Self::Stream> {
        let is_control = self
            .slot
            .current
            .lock()
            .unwrap_or_else(|err| err.into_inner())
            .is_none();

        let server_name = ServerName::try_from(domain.to_string())
            .map_err(|err| FtpError::SecureError(err.to_string()))?;
        let connection = ClientConnection::new(Arc::clone(&self.config), server_name)
            .map_err(|err| FtpError::SecureError(err.to_string()))?;
        let shared = Arc::new(Shared {
            conn: Mutex::new(connection),
            sock: std::cell::UnsafeCell::new(ManuallyDrop::new(stream)),
            taken: AtomicBool::new(false),
            data: !is_control,
        });
        if is_control {
            *self
                .slot
                .current
                .lock()
                .unwrap_or_else(|err| err.into_inner()) = Some(shared.clone());
        }

        Ok(SessionStream {
            io: SessionIo { shared },
            slot: is_control.then(|| self.slot.clone()),
            shutdown: true,
            harvest_on_drop: !is_control,
        })
    }
}

impl TlsStream for SessionStream {
    type InnerStream = SessionIo;

    fn tcp_stream(mut self) -> TcpStream {
        self.shutdown = false;
        self.harvest_on_drop = false;
        take_socket(&self.io.shared)
    }

    fn get_ref(&self) -> &TcpStream {
        // Вызовы get_ref в suppaftp короткие: адрес и таймаут, без одновременного read.
        unsafe { &*self.io.shared.sock.get() }
    }

    fn mut_ref(&mut self) -> &mut Self::InnerStream {
        &mut self.io
    }
}

impl Drop for SessionStream {
    fn drop(&mut self) {
        if self.harvest_on_drop && !self.io.shared.taken.load(Ordering::Acquire) {
            // Билет TLS 1.3 уже лежит в буфере канала. Ждать данные передачи нельзя:
            // сервер не пришлёт 226, пока клиент не закроет канал.
            harvest_shared(&self.io.shared, Duration::ZERO);
        }
        if let Some(slot) = &self.slot {
            let mut guard = slot.current.lock().unwrap_or_else(|err| err.into_inner());
            if guard
                .as_ref()
                .is_some_and(|current| Arc::ptr_eq(current, &self.io.shared))
            {
                *guard = None;
            }
        }
        if self.shutdown && !self.io.shared.taken.load(Ordering::Acquire) {
            close_tls(&self.io.shared);
            // ManuallyDrop иначе не шлёт FIN. vsftpd после 522 рвёт сессию,
            // если канал данных так и не закрыт.
            let _socket = take_socket(&self.io.shared);
        }
    }
}

impl Read for SessionIo {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let mut conn = lock_conn(&self.shared);
        let sock = unsafe { &mut **self.shared.sock.get() };
        match Stream::new(&mut *conn, sock).read(buf) {
            Err(err) if self.shared.data && unexpected_tls_eof(&err) => Ok(0),
            other => other,
        }
    }
}

impl Write for SessionIo {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        let mut conn = lock_conn(&self.shared);
        let sock = unsafe { &mut **self.shared.sock.get() };
        Stream::new(&mut *conn, sock).write(buf)
    }

    fn flush(&mut self) -> std::io::Result<()> {
        let mut conn = lock_conn(&self.shared);
        let sock = unsafe { &mut **self.shared.sock.get() };
        Stream::new(&mut *conn, sock).flush()
    }
}

fn harvest_shared(shared: &Shared, budget: Duration) {
    if shared.taken.load(Ordering::Acquire) {
        return;
    }
    let mut conn = lock_conn(shared);
    let previous = unsafe { (&**shared.sock.get()).read_timeout().ok().flatten() };
    if unsafe { &**shared.sock.get() }.set_nonblocking(true).is_err() {
        return;
    }
    let restore = RestoreBlocking {
        sock: shared.sock.get(),
        previous,
    };
    let start = Instant::now();
    {
        let sock = unsafe { &mut **shared.sock.get() };
        for _ in 0..16 {
            match conn.read_tls(sock) {
                Ok(0) => break,
                Ok(_) => {
                    if conn.process_new_packets().is_err() {
                        break;
                    }
                }
                Err(err) if err.kind() == ErrorKind::Interrupted => continue,
                Err(err)
                    if err.kind() == ErrorKind::WouldBlock || err.kind() == ErrorKind::TimedOut =>
                {
                    if budget.is_zero() || start.elapsed() >= budget {
                        break;
                    }
                    std::thread::sleep(Duration::from_millis(5));
                }
                Err(_) => break,
            }
        }
        while conn.wants_write() {
            match conn.write_tls(sock) {
                Ok(0) => break,
                Ok(_) => {}
                Err(err) if err.kind() == ErrorKind::Interrupted => continue,
                Err(_) => break,
            }
        }
    }
    drop(restore);
}

fn close_tls(shared: &Shared) {
    if shared.taken.load(Ordering::Acquire) {
        return;
    }
    let mut conn = lock_conn(shared);
    let sock = unsafe { &mut **shared.sock.get() };
    conn.send_close_notify();
    let _ = conn.write_tls(sock);
}

fn take_socket(shared: &Shared) -> TcpStream {
    shared.taken.store(true, Ordering::Release);
    unsafe { ManuallyDrop::take(&mut *shared.sock.get()) }
}

fn lock_conn(shared: &Shared) -> MutexGuard<'_, ClientConnection> {
    shared.conn.lock().unwrap_or_else(|err| err.into_inner())
}

struct RestoreBlocking {
    sock: *mut ManuallyDrop<TcpStream>,
    previous: Option<Duration>,
}

impl Drop for RestoreBlocking {
    fn drop(&mut self) {
        if self.sock.is_null() {
            return;
        }
        let sock = unsafe { &**self.sock };
        let _ = sock.set_nonblocking(false);
        let _ = sock.set_read_timeout(self.previous);
    }
}

fn unexpected_tls_eof(err: &std::io::Error) -> bool {
    err.kind() == ErrorKind::UnexpectedEof || err.to_string().contains("close_notify")
}
