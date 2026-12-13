use std::sync::mpsc::Sender;
use std::sync::Arc;
use std::time::Duration;

use rustls::ClientConfig;

use common_backend::SyncBackendThread;
use common_core::JanxValue;
use common_logs::Logger;
use common_tcp::proxy_settings::ProxySettings;
use common_tcp::tcp_establish;
use common_tcp::tls_settings::TlsSettings;
use common_utils::utils::janx_error;

fn session_died(text: &str) -> bool {
    text.contains("522")
        || text.contains("close_notify")
        || text.contains("os error 10053")
        || text.contains("os error 10054")
        || text.contains("connection was aborted")
        || text.contains("Connection reset")
        || text.contains("broken pipe")
}

fn session_closed(value: &JanxValue) -> bool {
    let JanxValue::Object(map) = value else {
        return false;
    };
    let Some(JanxValue::String(text)) = map.get("error") else {
        return false;
    };
    session_died(text)
}

use crate::configuration::FtpSettings;
use crate::ftp_client::{self, FtpClient};

pub enum WorkerCommand {
    Connect {
        ftp_settings: FtpSettings,
        tls_settings: Option<TlsSettings>,
        proxy_settings: Option<ProxySettings>,
        response: Sender<Result<(), String>>,
    },
    Close {
        response: Sender<Result<(), String>>,
    },
    GetWelcomeMsg {
        response: Sender<JanxValue>,
    },
    MakeDirectory {
        path: String,
        response: Sender<JanxValue>,
    },
    RemoveDirectory {
        path: String,
        response: Sender<JanxValue>,
    },
    ListDirectory {
        path: String,
        response: Sender<JanxValue>,
    },
    UploadData {
        path: String,
        data: Vec<u8>,
        response: Sender<JanxValue>,
    },
    UploadFile {
        path: String,
        filepath: String,
        response: Sender<JanxValue>,
    },
    RemoveFile {
        path: String,
        response: Sender<JanxValue>,
    },
    ObjectSize {
        path: String,
        response: Sender<JanxValue>,
    },
    RenameObject {
        path: String,
        new_path: String,
        response: Sender<JanxValue>,
    },
    DownloadToFile {
        path: String,
        filepath: String,
        response: Sender<JanxValue>,
    },
    DownloadToBuffer {
        path: String,
        response: Sender<Result<Vec<u8>, String>>,
    },
    Ping {
        response: Sender<bool>,
    },
    ExecuteCommand {
        command: String,
        response: Sender<JanxValue>,
    },
    GetCurrentDirectory {
        response: Sender<JanxValue>,
    },
    ChangeCurrentDirectory {
        path: String,
        response: Sender<JanxValue>,
    },
    GetFeatures {
        response: Sender<JanxValue>,
    },
    ExecuteStandardCommand {
        command: String,
        response: Sender<JanxValue>,
    },
    SetLogger {
        logger: Arc<Logger>,
        response: Sender<Result<(), String>>,
    },
    IsConnected {
        response: Sender<bool>,
    },
    Shutdown,
}

struct Session {
    logger: Option<Arc<Logger>>,
    client: Option<FtpClient>,
    ftp_settings: Option<FtpSettings>,
    tls_settings: Option<TlsSettings>,
    proxy_settings: Option<ProxySettings>,
    /// Кэш TLS этого соединения. Второе ОткрытьСоединение его не подменяет.
    tls_config: Option<Arc<ClientConfig>>,
}

impl Session {
    fn new(logger: Option<Arc<Logger>>) -> Self {
        Self {
            logger,
            client: None,
            ftp_settings: None,
            tls_settings: None,
            proxy_settings: None,
            tls_config: None,
        }
    }

    fn log(&self, message: &str) {
        if let Some(ref logger) = self.logger {
            common_logs::log!(logger, "{}", message);
        }
    }

    fn require_client(&mut self) -> Result<&mut FtpClient, JanxValue> {
        self.client
            .as_mut()
            .ok_or_else(|| janx_error("FTP client is not initialized"))
    }

    fn connect(
        &mut self,
        ftp_settings: FtpSettings,
        tls_settings: Option<TlsSettings>,
        proxy_settings: Option<ProxySettings>,
    ) -> Result<(), String> {
        if self.client.is_some() {
            return Err("Client already initialized".to_string());
        }

        self.log("Connecting to FTP...");

        let tls_ref = tls_settings.as_ref();
        let host = &ftp_settings.domain;
        let port = ftp_settings.port;

        let tcp_stream = tcp_establish::create_tcp_connection(host, port, &proxy_settings)
            .map_err(|e| e.to_string())?;

        let w_timeout = Some(Duration::from_secs(ftp_settings.write_timeout));
        let r_timeout = Some(Duration::from_secs(ftp_settings.read_timeout));

        tcp_stream
            .set_write_timeout(w_timeout)
            .map_err(|e| e.to_string())?;
        tcp_stream
            .set_read_timeout(r_timeout)
            .map_err(|e| e.to_string())?;

        let (client, tls_config) = ftp_client::configure_ftp_client(
            &ftp_settings,
            tls_ref,
            proxy_settings.as_ref(),
            tcp_stream,
            None,
        )?;

        let login = ftp_settings.login.as_deref();
        let password = ftp_settings.password.as_deref();

        let auth = client.login(login, password)?;

        self.ftp_settings = Some(ftp_settings);
        self.tls_settings = tls_settings;
        self.proxy_settings = proxy_settings;
        self.tls_config = tls_config;
        self.client = Some(auth);
        self.log("Connected to FTP");
        Ok(())
    }

    fn reconnect_shared(&mut self) -> Result<(), String> {
        let config = self.tls_config.clone().ok_or("no tls session")?;
        let ftp_settings = self.ftp_settings.clone().ok_or("no ftp settings")?;
        let tls_settings = self.tls_settings.clone();
        let proxy_settings = self.proxy_settings.clone();
        self.client = None;

        let tcp_stream = tcp_establish::create_tcp_connection(
            &ftp_settings.domain,
            ftp_settings.port,
            &proxy_settings,
        )
        .map_err(|e| e.to_string())?;
        let w_timeout = Some(Duration::from_secs(ftp_settings.write_timeout));
        let r_timeout = Some(Duration::from_secs(ftp_settings.read_timeout));
        tcp_stream
            .set_write_timeout(w_timeout)
            .map_err(|e| e.to_string())?;
        tcp_stream
            .set_read_timeout(r_timeout)
            .map_err(|e| e.to_string())?;

        let (client, _) = ftp_client::configure_ftp_client(
            &ftp_settings,
            tls_settings.as_ref(),
            proxy_settings.as_ref(),
            tcp_stream,
            Some(config),
        )?;
        let auth = client.login(
            ftp_settings.login.as_deref(),
            ftp_settings.password.as_deref(),
        )?;
        self.client = Some(auth);
        Ok(())
    }

    fn retry_value(&mut self, mut op: impl FnMut(&mut FtpClient) -> JanxValue) -> JanxValue {
        let Some(client) = self.client.as_mut() else {
            return janx_error("FTP client is not initialized");
        };
        let result = op(client);
        if !session_closed(&result) {
            return result;
        }
        if self.reconnect_shared().is_err() {
            return result;
        }
        let Some(client) = self.client.as_mut() else {
            return result;
        };
        op(client)
    }

    fn retry_download(&mut self, path: &str) -> Result<Vec<u8>, String> {
        let Some(client) = self.client.as_mut() else {
            return Err("FTP client is not initialized".to_string());
        };
        match client.download_to_vec(path) {
            Ok(buf) => Ok(buf),
            Err(err) if session_died(&err) => {
                if self.reconnect_shared().is_err() {
                    return Err(err);
                }
                let Some(client) = self.client.as_mut() else {
                    return Err(err);
                };
                client.download_to_vec(path)
            }
            Err(err) => Err(err),
        }
    }

    fn close(&mut self) {
        self.tls_config = None;
        if let Some(mut client) = self.client.take() {
            self.log("Closing FTP connection");
            match &mut client {
                FtpClient::Secure(stream) => {
                    let _ = stream.quit();
                }
                FtpClient::Insecure(stream) => {
                    let _ = stream.quit();
                }
            }
        }
    }
}

pub fn spawn_thread(
    logger: Option<Arc<Logger>>,
) -> Result<SyncBackendThread<WorkerCommand>, String> {
    SyncBackendThread::spawn("opi_ftp_backend", move |rx| {
        let mut session = Session::new(logger);

        while let Ok(cmd) = rx.recv() {
            match cmd {
                WorkerCommand::Connect {
                    ftp_settings,
                    tls_settings,
                    proxy_settings,
                    response,
                } => {
                    let result = session.connect(ftp_settings, tls_settings, proxy_settings);
                    let _ = response.send(result);
                }
                WorkerCommand::Close { response } => {
                    session.close();
                    let _ = response.send(Ok(()));
                }
                WorkerCommand::GetWelcomeMsg { response } => {
                    let _ = response.send(session.retry_value(|c| c.get_welcome_msg()));
                }
                WorkerCommand::MakeDirectory { path, response } => {
                    let _ = response.send(session.retry_value(|c| c.make_directory(&path)));
                }
                WorkerCommand::RemoveDirectory { path, response } => {
                    let _ = response.send(session.retry_value(|c| c.remove_directory(&path)));
                }
                WorkerCommand::ListDirectory { path, response } => {
                    let _ = response.send(session.retry_value(|c| c.list_directory(&path)));
                }
                WorkerCommand::UploadData {
                    path,
                    data,
                    response,
                } => {
                    let _ = response.send(session.retry_value(|c| c.upload_data(&path, &data)));
                }
                WorkerCommand::UploadFile {
                    path,
                    filepath,
                    response,
                } => {
                    let _ = response.send(session.retry_value(|c| c.upload_file(&path, &filepath)));
                }
                WorkerCommand::RemoveFile { path, response } => {
                    let _ = response.send(session.retry_value(|c| c.remove_file(&path)));
                }
                WorkerCommand::ObjectSize { path, response } => {
                    let _ = response.send(session.retry_value(|c| c.object_size(&path)));
                }
                WorkerCommand::RenameObject {
                    path,
                    new_path,
                    response,
                } => {
                    let _ = response
                        .send(session.retry_value(|c| c.rename_object(&path, &new_path)));
                }
                WorkerCommand::DownloadToFile {
                    path,
                    filepath,
                    response,
                } => {
                    let _ = response
                        .send(session.retry_value(|c| c.download_to_file(&path, &filepath)));
                }
                WorkerCommand::DownloadToBuffer { path, response } => {
                    let _ = response.send(session.retry_download(&path));
                }
                WorkerCommand::Ping { response } => {
                    let result = match session.require_client() {
                        Ok(c) => c.ping(),
                        Err(_) => false,
                    };
                    let _ = response.send(result);
                }
                WorkerCommand::ExecuteCommand { command, response } => {
                    let _ = response.send(session.retry_value(|c| c.execute_command(&command)));
                }
                WorkerCommand::GetCurrentDirectory { response } => {
                    let _ = response.send(session.retry_value(|c| c.get_current_directory()));
                }
                WorkerCommand::ChangeCurrentDirectory { path, response } => {
                    let _ =
                        response.send(session.retry_value(|c| c.change_current_directory(&path)));
                }
                WorkerCommand::GetFeatures { response } => {
                    let _ = response.send(session.retry_value(|c| c.get_features()));
                }
                WorkerCommand::ExecuteStandardCommand { command, response } => {
                    let _ =
                        response.send(session.retry_value(|c| c.execute_standard_command(&command)));
                }
                WorkerCommand::SetLogger { logger, response } => {
                    session.logger = Some(logger);
                    session.log("Logger initialized");
                    let _ = response.send(Ok(()));
                }
                WorkerCommand::IsConnected { response } => {
                    let _ = response.send(session.client.is_some());
                }
                WorkerCommand::Shutdown => {
                    session.log("Shutting down FTP backend");
                    session.close();
                    break;
                }
            }
        }
    })
}
