@echo off
rem Запуск «Сосны» из папки установки (относительные пути — работает на любой машине)
rem Через launcher.py: если приложение не стартует, ошибка попадёт
rem в %APPDATA%\Sosna\logs\startup.log и в окно с сообщением.
set "SOSNA_DIR=%~dp0"
start "" "%SOSNA_DIR%runtime\pythonw.exe" "%SOSNA_DIR%launcher.py"
