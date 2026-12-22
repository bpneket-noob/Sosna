<#
.SYNOPSIS
    Собирает установщик «Сосны» целиком: рантайм + базы переводов + .iss.

.DESCRIPTION
    Порядок:
      1. tools\build_runtime.ps1 — встроенный Python 3.12 с зависимостями;
      2. базы переводов (три движка) с HuggingFace — тем же кодом, что и
         приложение (updater.update пишет и манифесты installed.json);
      3. ISCC.exe (Inno Setup 6) — сборка Sosna-Setup-<версия>.exe в dist\.

    Требуется Inno Setup 6 (https://jrsoftware.org/isdl.php). Если ISCC.exe
    не найден — скрипт скачает и поставит установщик Inno Setup сам.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1
#>
[CmdletBinding()]
param(
    [switch]$SkipModels,
    [string]$Version,
    [string]$IsccPath
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
# На CI консоль charmap — Python должен писать в UTF-8, иначе кириллица
# из сообщений updater роняет сборку (UnicodeEncodeError).
$env:PYTHONIOENCODING = 'utf-8'
$repo = Split-Path -Parent $PSScriptRoot
$runtime = Join-Path $repo 'runtime'
$models = Join-Path $repo 'models'
$dist = Join-Path $repo 'dist'

function Write-Step($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }

# ------------------------------------------------------------------- рантайм
Write-Step 'Рантайм'
& (Join-Path $PSScriptRoot 'build_runtime.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Сборка рантайма не удалась' }

# --------------------------------------------------------------------- модели
if (-not $SkipModels) {
    Write-Step 'Базы переводов (HuggingFace, ~2 ГБ)'
    $py = Join-Path $runtime 'python.exe'
    if (-not (Test-Path $py)) { throw "Нет $py — рантайм собран неверно" }
    Push-Location $repo
    try {
        # updater отдаёт русское сообщение — печатаем только ASCII,
        # иначе Python упадёт с UnicodeEncodeError на консоли CI
        # (там кодовая страница charmap, а не UTF-8).
        $env:PYTHONIOENCODING = 'utf-8'
        & $py -c "import updater; updater.update(); print('MODELS_OK')"
        if ($LASTEXITCODE -ne 0) { throw 'Не удалось скачать базы переводов' }
    } finally { Pop-Location }

    # Проверяем базы: без config.json CTranslate2 не грузит модель
    # ("type must be string, but is null"). Раньше установщик вырезал
    # config.json шаблоном в Excludes — ловим это до сборки.
    Write-Step 'Проверяю базы переводов'
    $legacy = Join-Path $models 'installed.json'
    if (Test-Path $legacy) { Remove-Item $legacy -Force }
    foreach ($engine in 'opus-mt-en-ru', 'nllb-ct2', 'nllb-1.3b-ct2') {
        foreach ($file in 'config.json', 'model.bin') {
            $p = Join-Path $models "$engine\$file"
            if (-not (Test-Path $p)) { throw "В базе $engine нет $file — перевод работать не будет" }
            if ((Get-Item $p).Length -eq 0) { throw "В базе $engine файл $file пуст" }
        }
    }
}

# ----------------------------------------------------------------- Inno Setup
if (-not $IsccPath) {
    $candidates = @(
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
    )
    $IsccPath = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}
if (-not $IsccPath) {
    Write-Step 'Ставлю Inno Setup (в профиль пользователя, без прав админа)'
    $work = Join-Path $env:TEMP 'sosna-build'
    New-Item -ItemType Directory -Force -Path $work | Out-Null
    $inno = Join-Path $work 'innosetup.exe'
    if (-not (Test-Path $inno)) {
        # Закреплённая ссылка на релиз Inno Setup (а не «latest»):
        # https://jrsoftware.org/isdl.php
        $innoUrl = 'https://github.com/jrsoftware/issrc/releases/download/is-6_7_4/innosetup-6.7.4.exe'
        Write-Host "    скачиваю $innoUrl"
        Invoke-WebRequest -Uri $innoUrl -OutFile $inno -UseBasicParsing
    }
    $innoDir = Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6'
    $innoArgs = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /CURRENTUSER /DIR=`"$innoDir`""
    $p = Start-Process -FilePath $inno -ArgumentList $innoArgs -Wait -PassThru
    if ($p.ExitCode -ne 0) {
        # /CURRENTUSER есть не во всех версиях — пробуем без него
        $innoArgs = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /DIR=`"$innoDir`""
        $p = Start-Process -FilePath $inno -ArgumentList $innoArgs -Wait -PassThru
    }
    if ($p.ExitCode -ne 0) { throw "Установка Inno Setup не удалась (код $($p.ExitCode))" }
    $IsccPath = Join-Path $innoDir 'ISCC.exe'
    if (-not (Test-Path $IsccPath)) { throw 'ISCC.exe не найден после установки Inno Setup' }
}
Write-Step "Inno Setup: $IsccPath"

# ----------------------------------------------------------------- сборка .exe
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Write-Step 'Собираю установщик'
Push-Location $repo
try {
    $isccArgs = @()
    if ($Version) { $isccArgs += "/DMyAppVersion=$Version" }
    $isccArgs += (Join-Path $repo 'installer_sosna_setup.iss')
    & $IsccPath @isccArgs
    if ($LASTEXITCODE -ne 0) { throw "ISCC завершился с кодом $LASTEXITCODE" }
} finally { Pop-Location }

$exe = Get-ChildItem $dist -Filter 'Sosna-Setup-*.exe' |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $exe) { throw 'Установщик не собран' }
$mb = [math]::Round($exe.Length / 1MB)
Write-Host "Готово: $($exe.FullName) ($mb МБ)" -ForegroundColor Green
if ($exe.Length -ge 2GB) {
    Write-Warning 'Файл больше 2 ГБ — GitHub не примет такой релиз. Убери один движок или жми LZMA2 сильнее.'
}
