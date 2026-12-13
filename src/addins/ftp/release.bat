@echo off

:: Установить переменную
set CARGO_NAME=opi_ftp
set LIB_NAME=OPI_FTP
set ADDIN_DIR=%~dp0
set FOLV=true

:: suppaftp скачивается с crates.io, изменённые файлы накладываются до cargo
lua "%~dp0prepare-suppaftp.lua"
if errorlevel 1 exit /b 1

call ../build.bat