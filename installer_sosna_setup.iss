; Установщик «Сосны» — Inno Setup 6
; Сборка: tools\build_installer.ps1 (ставит ISCC, если его нет)
;
; ВАЖНО: в Excludes нельзя добавлять шаблоны вида "_*.py" и "config.json".
; Inno Setup применяет их к имени файла в любой папке, а из-за этого
; установщик 1.3.10 вырезал:
;   * encodings\__init__.py, importlib\_bootstrap.py и все __init__.py
;     пакетов — Python не запускался вообще ("no codec search functions
;     registered");
;   * config.json у моделей — CTranslate2 не грузил ни одну базу
;     ("type must be string, but is null").
; Приватные модули Python и конфиги моделей выбрасывать нельзя.

#define MyAppName "Сосна"
; Версию можно переопределить из командной строки:
;   ISCC.exe /DMyAppVersion=1.3.11 installer_sosna_setup.iss
#ifndef MyAppVersion
  #define MyAppVersion "1.3.11"
#endif
#define MyAppPublisher "Сосна"
#define MyAppURL "https://github.com/bpneket-noob/Sosna"

[Setup]
AppId={{6F5A3D2E-1B4C-4E8A-9F0D-2C7B8A1E5D3F}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={localappdata}\Programs\Sosna
DefaultGroupName={#MyAppName}
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
; Пути относительные — Inno Setup решает их относительно папки .iss,
; поэтому сборка работает и на машине автора, и в CI.
OutputDir=dist
OutputBaseFilename=Sosna-Setup-{#MyAppVersion}
SetupIconFile=sosna.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayName={#MyAppName}
UninstallDisplayIcon={app}\sosna.ico
CloseApplications=yes
RestartApplications=yes

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Files]
; Код приложения
Source: "*.py";            DestDir: "{app}"; Flags: ignoreversion
Source: "sosna.ico";       DestDir: "{app}"; Flags: ignoreversion
Source: "start_sosna.bat"; DestDir: "{app}"; Flags: ignoreversion
Source: "assets\*";        DestDir: "{app}\assets"; Flags: recursesubdirs createallsubdirs ignoreversion
Source: "requirements.txt"; DestDir: "{app}"; Flags: ignoreversion

; Встроенный Python 3.12 — Doc/ не нужен (54 МБ), байткод вычищен при сборке
Source: "runtime\*"; DestDir: "{app}\runtime"; \
    Flags: recursesubdirs createallsubdirs ignoreversion; \
    Excludes: "__pycache__\*,*.pyc,Doc\*,ensurepip\*,turtledemo\*,idlelib\*"

; Базы переводов (~2 ГБ) — служебный кэш HuggingFace не нужен.
; Внимание: config.json моделей нужен CTranslate2, исключать нельзя
; (та же история, что с "_*.py": шаблон ловится по имени в любой папке).
Source: "models\*"; DestDir: "{app}\models"; \
    Flags: recursesubdirs createallsubdirs ignoreversion; \
    Excludes: "*.cache\*"

[Icons]
Name: "{userdesktop}\{#MyAppName}"; Filename: "{app}\runtime\pythonw.exe"; Parameters: """{app}\launcher.py"""; WorkingDir: "{app}"; IconFilename: "{app}\sosna.ico"; Comment: "Сосна — офлайн-переводчик фрагмента экрана"
Name: "{userstartup}\{#MyAppName}"; Filename: "{app}\runtime\pythonw.exe"; Parameters: """{app}\launcher.py"""; WorkingDir: "{app}"
Name: "{group}\{#MyAppName}"; Filename: "{app}\runtime\pythonw.exe"; Parameters: """{app}\launcher.py"""; WorkingDir: "{app}"; IconFilename: "{app}\sosna.ico"
Name: "{group}\Настройки Сосны"; Filename: "{app}\runtime\pythonw.exe"; Parameters: """{app}\launcher.py"""; WorkingDir: "{app}"
Name: "{group}\Удалить Сосну"; Filename: "{uninstallexe}"

[Run]
Filename: "{app}\runtime\pythonw.exe"; Parameters: """{app}\launcher.py"""; WorkingDir: "{app}"; Description: "Запустить Сосну"; Flags: nowait postinstall skipifsilent

[Messages]
WelcomeLabel2=Это установит Сосну {#MyAppVersion} — офлайн-переводчик фрагмента экрана (Windows OCR + нейросети NLLB/Opus-MT, всё работает локально).%n%nВсе три базы переводов включены в установщик (~2.3 ГБ). После установки приложение добавится в автозапуск и появится в трее (значок 🌲).
FinishedLabelNoIcons=Сосна установлена!%n%nПриложение уже запущено — ищите значок 🌲 в трее. Горячие клавиши: Ctrl+Alt+T (фрагмент), Ctrl+Alt+F (весь экран), Ctrl+Alt+L (живые субтитры), Ctrl+Alt+R (повтор).
