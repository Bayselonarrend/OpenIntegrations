use crate::configuration::FtpSettings;
use crate::passive_establish;
use base64::engine::general_purpose;
use base64::Engine;
use chrono::{DateTime, Utc};
use common_core::JanxValue;
use common_janx::{janx, IntoJanx};
use common_tcp::proxy_settings::ProxySettings;
use common_tcp::tls_settings::TlsSettings;
use common_utils::utils::{janx_error, janx_success};
use serde::Serialize;
use std::io::{copy, BufReader, Cursor, ErrorKind, Read, Write};
use std::net::{Shutdown, SocketAddr, TcpStream};
use std::str::FromStr;
use std::string::String;
use std::sync::Arc;
use std::time::Duration;
use suppaftp::list::File;
use suppaftp::types::Response;
use suppaftp::{
    DataStream, FtpError, FtpResult, FtpStream, Mode, RustlsConnector, RustlsFtpStream, Status,
    TlsStream,
};

pub enum FtpClient {
    Secure(RustlsFtpStream),
    Insecure(FtpStream),
}

#[derive(Serialize)]
struct FtpObject {
    name: String,
    is_directory: bool,
    is_symlink: bool,
    symlink_path: String,
    size: usize,
    modified: String,
    list_string: String,
}

impl FtpObject {
    fn from_file_object(file: &File, list_string: &str) -> FtpObject {
        let symlink = match file.symlink() {
            Some(p) => p.to_str().unwrap_or(""),
            None => "",
        };

        let modified_date: DateTime<Utc> = file.modified().into();
        let modified_string = modified_date.to_rfc3339();

        FtpObject {
            name: file.name().to_string(),
            is_directory: file.is_directory(),
            is_symlink: file.is_symlink(),
            symlink_path: symlink.to_string(),
            size: file.size(),
            modified: modified_string,
            list_string: list_string.to_string(),
        }
    }

    fn from_list_string(list_string: &str) -> FtpObject {
        FtpObject {
            name: "".to_string(),
            is_directory: false,
            is_symlink: false,
            symlink_path: "".to_string(),
            size: 0,
            modified: "".to_string(),
            list_string: list_string.to_string(),
        }
    }
}

impl FtpClient {
    pub fn login(self, user: Option<&str>, pass: Option<&str>) -> Result<FtpClient, String> {
        let user = match user {
            Some(u) => u,
            None => return Ok(self),
        };

        let pass = pass.unwrap_or_else(|| "");

        match self {
            FtpClient::Secure(mut stream) => match stream.login(user, pass) {
                Ok(_) => Ok(FtpClient::Secure(stream)),
                Err(e) => Err(e.to_string()),
            },
            FtpClient::Insecure(mut stream) => match stream.login(user, pass) {
                Ok(_) => Ok(FtpClient::Insecure(stream)),
                Err(e) => Err(e.to_string()),
            },
        }
    }

    pub fn get_welcome_msg(&self) -> JanxValue {
        let msg = match self {
            FtpClient::Secure(stream) => stream.get_welcome_msg().unwrap_or(""),
            FtpClient::Insecure(stream) => stream.get_welcome_msg().unwrap_or(""),
        };

        janx_success(Some(msg.into_janx()), Some("data"))
    }

    pub fn make_directory(&mut self, path: &str) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => stream.mkdir(path),
            FtpClient::Insecure(stream) => stream.mkdir(path),
        };

        match result {
            Ok(_) => janx_success(None, None),
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn remove_directory(&mut self, path: &str) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => stream.rmdir(path),
            FtpClient::Insecure(stream) => stream.rmdir(path),
        };

        match result {
            Ok(_) => janx_success(None, None),
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn list_directory(&mut self, path: &str) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => stream.list(Some(path)),
            FtpClient::Insecure(stream) => stream.list(Some(path)),
        };

        match result {
            Ok(d) => {
                let mut objects = Vec::new();
                let count = d.len();

                for path in d {
                    objects.push(match File::from_str(&path) {
                        Ok(f) => FtpObject::from_file_object(&f, &path),
                        Err(_) => FtpObject::from_list_string(&path),
                    })
                }
                let data: Vec<JanxValue> = objects.iter().map(ftp_object_value).collect();
                janx!({
                    "result": true,
                    "count": count,
                    "data": data,
                })
            }
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn upload_data(&mut self, path: &str, data: &[u8]) -> JanxValue {
        let mut cursor = Cursor::new(data);
        self.upload_from_reader(path, &mut cursor)
    }

    pub fn upload_file(&mut self, path: &str, filepath: &str) -> JanxValue {
        let file = match std::fs::File::open(filepath) {
            Ok(f) => f,
            Err(e) => return janx_error(format!("File error: {}", e)),
        };

        let mut buf_reader = BufReader::with_capacity(256 * 1024, file);
        self.upload_from_reader(path, &mut buf_reader)
    }

    pub fn download_to_file(&mut self, path: &str, file_path: &str) -> JanxValue {
        let mut file = match std::fs::File::create(file_path) {
            Ok(f) => f,
            Err(e) => return janx_error(format!("File error: {}", e)),
        };

        match self.download_to_writer(path, &mut file) {
            Ok(b) => janx!({
                "result": true,
                "bytes": b,
                "filepath": file_path,
            }),
            Err(e) => janx_error(e),
        }
    }

    pub fn download_to_vec(&mut self, path: &str) -> Result<Vec<u8>, String> {
        let mut buffer = Vec::new();
        self.download_to_writer(path, &mut buffer)?;
        Ok(buffer)
    }

    pub fn remove_file(&mut self, path: &str) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => stream.rm(path),
            FtpClient::Insecure(stream) => stream.rm(path),
        };

        match result {
            Ok(_) => janx_success(None, None),
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn object_size(&mut self, path: &str) -> JanxValue {
        match self.get_size(path) {
            Ok(b) => janx!({
                "result": true,
                "bytes": b,
            }),
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn rename_object(&mut self, path: &str, new_path: &str) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => stream.rename(path, new_path),
            FtpClient::Insecure(stream) => stream.rename(path, new_path),
        };

        match result {
            Ok(_) => janx_success(None, None),
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn execute_command(&mut self, command: &str) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => stream.site(command),
            FtpClient::Insecure(stream) => stream.site(command),
        };

        match result {
            Ok(r) => process_ftp_response(r),
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn execute_standard_command(&mut self, command: &str) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => {
                stream.custom_command(command, all_status_variants().as_slice())
            }
            FtpClient::Insecure(stream) => {
                stream.custom_command(command, all_status_variants().as_slice())
            }
        };

        match result {
            Ok(r) => process_ftp_response(r),
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn ping(&mut self) -> bool {
        let result = match self {
            FtpClient::Secure(stream) => stream.noop(),
            FtpClient::Insecure(stream) => stream.noop(),
        };

        match result {
            Ok(_) => true,
            Err(_) => false,
        }
    }

    pub fn get_features(&mut self) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => stream.feat(),
            FtpClient::Insecure(stream) => stream.feat(),
        };

        match result {
            Ok(f) => {
                let data = f
                    .into_iter()
                    .map(|(k, v)| (k, v.map(JanxValue::String).unwrap_or(JanxValue::Null)))
                    .collect::<std::collections::BTreeMap<String, JanxValue>>();
                janx_success(Some(JanxValue::Object(data)), Some("data"))
            }
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn get_current_directory(&mut self) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => stream.pwd(),
            FtpClient::Insecure(stream) => stream.pwd(),
        };

        match result {
            Ok(p) => janx!({
                "result": true,
                "path": p,
            }),
            Err(e) => janx_error(e.to_string()),
        }
    }

    pub fn change_current_directory(&mut self, path: &str) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => stream.cwd(path),
            FtpClient::Insecure(stream) => stream.cwd(path),
        };

        match result {
            Ok(_) => janx_success(None, None),
            Err(e) => janx_error(e.to_string()),
        }
    }

    fn upload_from_reader<R: Read>(&mut self, path: &str, reader: &mut R) -> JanxValue {
        let result = match self {
            FtpClient::Secure(stream) => upload_secure(stream, path, reader),
            FtpClient::Insecure(stream) => upload_plain(stream, path, reader),
        };

        match result {
            Ok(b) => janx!({
                "result": true,
                "bytes": b,
            }),
            Err(e) => janx_error(e),
        }
    }

    fn download_to_writer<W: Write>(&mut self, path: &str, writer: &mut W) -> Result<u64, String> {
        let result = match self {
            FtpClient::Secure(stream) => stream.retr(path, |stream| {
                copy(stream, writer).map_err(|e| FtpError::ConnectionError(e))
            }),
            FtpClient::Insecure(stream) => stream.retr(path, |stream| {
                copy(stream, writer).map_err(|e| FtpError::ConnectionError(e))
            }),
        };

        match result {
            Ok(b) => Ok(b),
            Err(e) => Err(e.to_string()),
        }
    }

    fn get_size(&mut self, path: &str) -> FtpResult<usize> {
        match self {
            FtpClient::Secure(stream) => stream.size(path),
            FtpClient::Insecure(stream) => stream.size(path),
        }
    }
}

pub fn configure_ftp_client(
    ftp_settings: &FtpSettings,
    tls_settings: Option<&TlsSettings>,
    proxy_settings: Option<&ProxySettings>,
    tcp_stream: TcpStream,
) -> Result<FtpClient, String> {
    let mode = if ftp_settings.passive {
        Mode::Passive
    } else {
        Mode::Active
    };
    let passive_proxy = ftp_settings.passive && proxy_settings.is_some();

    if tls_settings.is_some_and(|s| s.use_tls) {
        let tls = tls_settings.unwrap();
        let config = tls.get_rustls_config_tls12().map_err(|e| e.to_string())?;

        let tls_connector = RustlsConnector::from(Arc::new(config));

        let mut ftp_stream =
            RustlsFtpStream::connect_with_stream(tcp_stream).map_err(|e| e.to_string())?;

        ftp_stream.set_mode(mode);
        ftp_stream.set_passive_nat_workaround(true);

        let mut secure_stream = ftp_stream
            .into_secure(tls_connector, &ftp_settings.domain)
            .map_err(|e| e.to_string())?;

        if passive_proxy {
            let ftp_settings_clone = ftp_settings.clone();
            let proxy_settings_clone = proxy_settings.cloned();

            secure_stream = secure_stream.passive_stream_builder(move |addr: SocketAddr| {
                passive_establish::make_passive_proxy_stream(
                    &ftp_settings_clone,
                    &proxy_settings_clone,
                    addr,
                )
            });
        } else {
            let ftp_settings_clone = ftp_settings.clone();

            secure_stream = secure_stream.passive_stream_builder(move |addr: SocketAddr| {
                passive_establish::make_passive_direct_stream(&ftp_settings_clone, addr)
            });
        }

        Ok(FtpClient::Secure(secure_stream))
    } else {
        let mut ftp_stream =
            FtpStream::connect_with_stream(tcp_stream).map_err(|e| e.to_string())?;

        ftp_stream.set_mode(mode);
        ftp_stream.set_passive_nat_workaround(true);

        if passive_proxy {
            let ftp_settings_clone = ftp_settings.clone();
            let proxy_settings_clone = proxy_settings.cloned();

            ftp_stream = ftp_stream.passive_stream_builder(move |addr: SocketAddr| {
                passive_establish::make_passive_proxy_stream(
                    &ftp_settings_clone,
                    &proxy_settings_clone,
                    addr,
                )
            });
        } else {
            let ftp_settings_clone = ftp_settings.clone();

            ftp_stream = ftp_stream.passive_stream_builder(move |addr: SocketAddr| {
                passive_establish::make_passive_direct_stream(&ftp_settings_clone, addr)
            });
        }

        Ok(FtpClient::Insecure(ftp_stream))
    }
}

fn upload_secure<R: Read>(
    stream: &mut RustlsFtpStream,
    path: &str,
    reader: &mut R,
) -> Result<u64, String> {
    let mut data_stream = stream
        .put_with_stream(path)
        .map_err(|e| format!("Data stream error: {}", e))?;

    let bytes = copy(reader, &mut data_stream).map_err(|e| format!("Upload error: {}", e))?;
    shutdown_ftps_data(&mut data_stream)?;

    stream
        .finalize_put_stream(data_stream)
        .map(|_| bytes)
        .map_err(|e| format!("Finalize error: {}", e))
}

fn upload_plain<R: Read>(
    stream: &mut FtpStream,
    path: &str,
    reader: &mut R,
) -> Result<u64, String> {
    let mut data_stream = stream
        .put_with_stream(path)
        .map_err(|e| format!("Data stream error: {}", e))?;

    let bytes = copy(reader, &mut data_stream).map_err(|e| format!("Upload error: {}", e))?;

    stream
        .finalize_put_stream(data_stream)
        .map(|_| bytes)
        .map_err(|e| format!("Finalize error: {}", e))
}

fn shutdown_ftps_data<T>(stream: &mut DataStream<T>) -> Result<(), String>
where
    T: TlsStream<InnerStream = rustls::StreamOwned<rustls::ClientConnection, TcpStream>>,
{
    let DataStream::Ssl(tls) = stream else {
        return Ok(());
    };

    // Сервер подтверждает STOR после close_notify на канале данных.
    // Алерт уходит до закрытия сокета, затем читается ответ: иначе сервер
    // не видит TLS shutdown и отвечает 421.
    finish_rustls_data(tls.mut_ref())
}

fn finish_rustls_data(
    io: &mut rustls::StreamOwned<rustls::ClientConnection, TcpStream>,
) -> Result<(), String> {
    io.flush().map_err(|e| format!("Upload error: {}", e))?;

    let _ = io.sock.set_nodelay(true);
    io.conn.send_close_notify();
    while io.conn.wants_write() {
        match io.conn.write_tls(&mut io.sock) {
            Ok(0) => return Err("Upload error: TLS shutdown stalled".to_string()),
            Ok(_) => {}
            Err(e) if e.kind() == ErrorKind::Interrupted => {}
            Err(e) => return Err(format!("Upload error: {}", e)),
        }
    }

    let previous_timeout = io.sock.read_timeout().ok().flatten();
    let wait = previous_timeout
        .map(|current| current.min(Duration::from_secs(5)))
        .unwrap_or(Duration::from_secs(5));
    let _ = io.sock.set_read_timeout(Some(wait));

    let mut buf = [0u8; 4096];
    loop {
        let state = match io.conn.process_new_packets() {
            Ok(state) => state,
            Err(_) => break,
        };

        if state.plaintext_bytes_to_read() > 0 {
            loop {
                match io.conn.reader().read(&mut buf) {
                    Ok(0) | Err(_) => break,
                    Ok(_) => {}
                }
            }
        }

        if state.peer_has_closed() || !io.conn.wants_read() {
            break;
        }

        match io.conn.read_tls(&mut io.sock) {
            Ok(0) => break,
            Ok(_) => {}
            Err(e) if e.kind() == ErrorKind::Interrupted => {}
            Err(_) => break,
        }
    }

    let _ = io.sock.set_read_timeout(previous_timeout);
    let _ = io.sock.shutdown(Shutdown::Write);
    Ok(())
}

fn ftp_object_value(obj: &FtpObject) -> JanxValue {
    janx!({
        "name": obj.name.clone(),
        "is_directory": obj.is_directory,
        "is_symlink": obj.is_symlink,
        "symlink_path": obj.symlink_path.clone(),
        "size": obj.size,
        "modified": obj.modified.clone(),
        "list_string": obj.list_string.clone(),
    })
}

pub fn process_ftp_response(response: Response) -> JanxValue {
    let code = response.status.code();
    let body = response.body;

    let body_value = match String::from_utf8(body) {
        Ok(text) => JanxValue::String(text),
        Err(original_bytes) => {
            let base64 = general_purpose::STANDARD.encode(&original_bytes.into_bytes());
            janx!({ "BYTES": base64 })
        }
    };

    janx!({
        "result": true,
        "data": body_value,
        "status": code,
    })
}

pub fn all_status_variants() -> Vec<Status> {
    use Status::*;
    vec![
        RestartMarker,
        ReadyMinute,
        AlreadyOpen,
        AboutToSend,
        CommandOk,
        CommandNotImplemented,
        System,
        Directory,
        File,
        Help,
        Name,
        Ready,
        Closing,
        DataConnectionOpen,
        ClosingDataConnection,
        PassiveMode,
        LongPassiveMode,
        ExtendedPassiveMode,
        LoggedIn,
        LoggedOut,
        LogoutAck,
        AuthOk,
        RequestedFileActionOk,
        PathCreated,
        NeedPassword,
        LoginNeedAccount,
        RequestFilePending,
        NotAvailable,
        CannotOpenDataConnection,
        TransferAborted,
        InvalidCredentials,
        HostUnavailable,
        RequestFileActionIgnored,
        ActionAborted,
        RequestedActionNotTaken,
        BadCommand,
        BadArguments,
        NotImplemented,
        BadSequence,
        NotImplementedParameter,
        NotLoggedIn,
        StoringNeedAccount,
        FileUnavailable,
        PageTypeUnknown,
        ExceededStorage,
        BadFilename,
        Unknown,
    ]
}
