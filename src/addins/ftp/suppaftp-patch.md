# Правка suppaftp 8.0.2

В репозитории лежат только изменённые файлы. Остальной исходник suppaftp берётся
с crates.io при сборке: `prepare-suppaftp.lua` распаковывает его в
`target/suppaftp-8.0.2` и копирует сюда файлы поверх. Этот каталог подключён в
`Cargo.toml` через `[patch.crates-io]`, поэтому `release.bat` запускает скрипт до
`../build.bat`. Перед `cargo check` или `cargo build` без `release.bat` скрипт
нужно запустить вручную: `lua prepare-suppaftp.lua` из каталога компоненты.

Версия зафиксирована в трёх местах: `Cargo.toml` (`=8.0.2`), `prepare-suppaftp.lua`
(`VERSION`) и имя каталога в `[patch.crates-io]`. При обновлении suppaftp нужно
сверить изменённые файлы с новой версией: копирование поверх перезаписывает файл
целиком.

## src/lib.rs

`TlsConnector` добавлен в `pub use sync_ftp::{…}`. Модуль `sync_ftp` закрытый,
без ре-экспорта компонента не может реализовать этот трейт для своего коннектора.

## src/sync_ftp/mod.rs

- `begin_data_transfer`: после `data_command` сбрасывает поток, чтобы рукопожатие
  канала данных успело положить билет в кэш до чтения ответа 150 или 522. При
  ошибке закрывает канал и снимает `data_connection_open`.
- `open_data_transfer`: один повтор команды при 522. Используется в
  `retr_into_stream`, `put_into_stream`, `appe_into_stream`.
- `stream_lines` и `transfer_lines`: тот же повтор для списка каталога.
- `session_reuse_required`: 522 в ответе и обрыв без `close_notify`, которым
  vsftpd сопровождает отказ в повторе сессии.
