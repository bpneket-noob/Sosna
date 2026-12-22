<#
.SYNOPSIS
    Собирает встроенный Python-рантайм для «Сосны» (папка runtime/).

.DESCRIPTION
    Раньше рантайм собирался вручную на машине автора, и установщик
    паковал его «как есть». Из-за шаблона "_*.py" в Excludes установщика
    (и в .gitignore) из сборки выпадали encodings\__init__.py,
    importlib\_bootstrap.py и все __init__.py пакетов — Python не
    запускался вообще.

    Этот скрипт делает рантайм с нуля и ПРОВЕРЯЕТ результат:

      1. качает python-<версия>-amd64.exe с python.org и сверяет SHA-256;
      2. ставит его молча во временную папку (если эта же версия Python
         уже установлена в системе — установщик молча её «чинит», и мы
         берём копию оттуда);
      3. доустанавливает закреплённые зависимости из requirements.txt;
      4. вычищает только байткод (__pycache__, *.pyc) и ненужные Docs/Tools;
      5. сверяет, что в runtime/ лежит каждый файл из эталонной установки
         (именно эта проверка ловит пропавшие __init__.py);
      6. импортирует в собранном рантайме все модули приложения.

    Ничего, кроме runtime/, скрипт не трогает.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\build_runtime.ps1
#>
[CmdletBinding()]
param(
    # Куда положить собранный рантайм (по умолчанию runtime\ в репозитории)
    [string]$OutDir,
    # Версия Python — та же, что в requirements и в сборке 1.3.10
    [string]$PythonVersion = '3.12.10',
    # SHA-256 официального установщика (пусто — не проверять)
    [string]$Sha256 = '67b5635e80ea51072b87941312d00ec8927c4db9ba18938f7ad2d27b328b95fb',
    # Временная папка для установщика и распаковки
    [string]$WorkDir = (Join-Path $env:TEMP 'sosna-build')
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
# На CI консоль charmap — заставляем Python писать в UTF-8.
$env:PYTHONIOENCODING = 'utf-8'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $repo 'runtime' }
$OutDir = [IO.Path]::GetFullPath($OutDir)

function Write-Step($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }

function Copy-Tree($from, $to, [string[]]$skipDirs, [string[]]$skipFiles) {
    $rcArgs = @($from, $to, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($skipDirs) { $rcArgs += '/XD'; $rcArgs += $skipDirs }
    if ($skipFiles) { $rcArgs += '/XF'; $rcArgs += $skipFiles }
    $rc = & robocopy @rcArgs
    if ($rc -ge 8) { throw "robocopy $from -> $to завершился с кодом $rc" }
}

function Get-InstalledPython($version) {
    # Найти уже установленный CPython нужной версии (реестр Windows).
    $key = 'Python\PythonCore\{0}\InstallPath' -f ($version -replace '(\d+\.\d+).*', '$1')
    foreach ($root in 'HKCU:\Software', 'HKLM:\Software', 'HKLM:\Software\WOW6432Node') {
        $p = Join-Path $root $key
        if (Test-Path $p) {
            $path = (Get-ItemProperty $p -ErrorAction SilentlyContinue).'(default)'
            if ($path -and (Test-Path (Join-Path $path 'python.exe'))) { return $path.TrimEnd('\') }
        }
    }
    return $null
}

# ---------------------------------------------------------------- установщик
Write-Step "Python ${PythonVersion}: установщик"
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$exeName = "python-$PythonVersion-amd64.exe"
$exePath = Join-Path $WorkDir $exeName
$url = "https://www.python.org/ftp/python/$PythonVersion/$exeName"

if (-not (Test-Path $exePath)) {
    Write-Host "    скачиваю $url"
    Invoke-WebRequest -Uri $url -OutFile $exePath -UseBasicParsing
}
if ($Sha256) {
    $hash = (Get-FileHash -Path $exePath -Algorithm SHA256).Hash.ToLower()
    if ($hash -ne $Sha256.ToLower()) {
        throw "SHA-256 установщика не совпал: ожидали $Sha256, получили $hash"
    }
    Write-Host '    SHA-256 сходится'
}

# ------------------------------------------------------------------- установка
$pyDir = Join-Path $WorkDir 'py'
if (Test-Path $pyDir) { Remove-Item $pyDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $pyDir | Out-Null

Write-Step "Python ${PythonVersion}: тихая установка в $pyDir"
$installArgs = @(
    '/quiet'
    'InstallAllUsers=0'
    "TargetDir=`"$pyDir`""
    'Include_launcher=0'
    'AssociateFiles=0'
    'Shortcuts=0'
    'PrependPath=0'
    'Include_test=0'
    'Include_doc=0'
    'Include_pip=1'
    'Include_tcltk=1'
) -join ' '
$proc = Start-Process -FilePath $exePath -ArgumentList $installArgs -Wait -PassThru -NoNewWindow
if ($proc.ExitCode -ne 0) { throw "Установка Python завершилась с кодом $($proc.ExitCode)" }

if (-not (Test-Path (Join-Path $pyDir 'python.exe'))) {
    # Установщик Python не ставит вторую копию той же версии рядом с уже
    # установленной — он молча «ремонтирует» её и в TargetDir ничего не
    # кладёт. Тогда просто копируем уже установленную версию.
    Write-Step 'Эта же версия Python уже установлена в системе — беру её копию'
    $existing = Get-InstalledPython $PythonVersion
    if (-not $existing) {
        throw "Не удалось поставить Python $PythonVersion в $pyDir и не найдено уже установленного. Убери конфликтующую установку."
    }
    Write-Host "    копирую из $existing"
    Copy-Tree $existing $pyDir @() @()
}

if (-not (Test-Path (Join-Path $pyDir 'python.exe'))) { throw 'python.exe не найден после установки' }

# --------------------------------------------------------------- зависимости
Write-Step 'Зависимости из requirements.txt'
$req = Join-Path $repo 'requirements.txt'
$target = Join-Path $WorkDir 'site-packages'
if (Test-Path $target) { Remove-Item $target -Recurse -Force }
New-Item -ItemType Directory -Force -Path $target | Out-Null

$py = Join-Path $pyDir 'python.exe'
& $py -m pip --version *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Step 'pip отсутствует — восстанавливаю через ensurepip'
    & $py -m ensurepip --default-pip
}
& $py -m pip install --disable-pip-version-check `
    --no-warn-script-location --target $target -r $req
if ($LASTEXITCODE -ne 0) { throw "pip install не удался (код $LASTEXITCODE)" }

# pip из python.org в payload не нужен — экономим ~11 МБ и убираем лишний код
foreach ($junk in 'pip', 'setuptools', 'wheel', '_distutils_hack') {
    $p = Join-Path $target $junk
    if (Test-Path $p) { Remove-Item $p -Recurse -Force }
}
Get-ChildItem $target -Filter '*.dist-info' -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^(pip|setuptools|wheel)-' } |
    Remove-Item -Recurse -Force

# --------------------------------------------------------------------- копия
Write-Step "Копирую рантайм в $OutDir"
if (Test-Path $OutDir) { Remove-Item $OutDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

# Исключаем только то, что точно не нужно. Никогда — "_*.py": это снесёт
# __init__.py и Python не запустится.
Copy-Tree $pyDir $OutDir `
    @('Doc', 'Tools', '__pycache__', 'ensurepip', 'turtledemo', 'idlelib', 'site-packages') `
    @('*.pyc')

# site-packages копируем отдельно (его чистили выше)
Copy-Tree $target (Join-Path $OutDir 'Lib\site-packages') @('__pycache__') @('*.pyc')

# ------------------------------------------------------------- проверка целости
# Главная проверка: в рантайме должен быть КАЖДЫЙ файл эталонной установки.
# Именно её не хватало раньше — шаблон "_*.py" вырезал __init__.py,
# и приложение падало с "no codec search functions registered".
Write-Step 'Проверяю, что не пропало ни одного файла'
$skipDirs = @('Doc', 'Tools', '__pycache__', 'ensurepip', 'turtledemo', 'idlelib')

function Get-TreeFiles([string]$root) {
    # Обходим дерево сами: Get-ChildItem возвращает FullName в длинной форме
    # (C:\Users\runneradmin\...), а $root может быть в короткой (C:\Users\RUNNER~1\...),
    # и вычитание префикса тогда даёт мусор. Свои относительные пути всегда верны.
    $result = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Stack
    $stack.Push(@($root, ''))
    while ($stack.Count -gt 0) {
        $item = $stack.Pop()
        $dir = $item[0]
        $rel = $item[1]
        foreach ($file in [IO.Directory]::EnumerateFiles($dir)) {
            $name = [IO.Path]::GetFileName($file)
            if ([IO.Path]::GetExtension($name) -eq '.pyc') { continue }
            if ($rel) { $result.Add("$rel\$name") } else { $result.Add($name) }
        }
        foreach ($sub in [IO.Directory]::EnumerateDirectories($dir)) {
            $name = [IO.Path]::GetFileName($sub)
            if ($skipDirs -contains $name) { continue }
            if ($rel) { $stack.Push(@($sub, "$rel\$name")) } else { $stack.Push(@($sub, $name)) }
        }
    }
    return $result
}

$expected = Get-TreeFiles $pyDir | Where-Object { $_ -notlike 'Lib\site-packages\*' }
$actual = Get-TreeFiles $OutDir | Where-Object { $_ -notlike 'Lib\site-packages\*' }
$missing = Compare-Object -ReferenceObject $expected -DifferenceObject $actual |
    Where-Object { $_.SideIndicator -eq '<=' } |
    ForEach-Object { $_.InputObject }

if ($missing) {
    Write-Host "    ПРОПАЛО $($missing.Count) файл(ов):" -ForegroundColor Red
    $missing | Select-Object -First 30 | ForEach-Object { Write-Host "      $_" -ForegroundColor Red }
    throw 'Рантайм собран неполно — установщик собирать нельзя'
}
Write-Host "    все $($expected.Count) файлов на месте"

# --------------------------------------------------------------- смоук-тест
Write-Step 'Импортирую модули приложения в собранном рантайме'
$smoke = @'
import sys
mods = ["encodings", "importlib", "importlib.metadata", "collections",
        "concurrent.futures", "ctypes", "email", "html", "http.client",
        "json", "logging", "sqlite3", "tkinter", "unittest", "urllib.request",
        "xml", "zipfile", "zoneinfo",
        "numpy", "PIL", "ctranslate2", "transformers", "safetensors",
        "sentencepiece", "pystray", "keyboard", "mss", "requests",
        "huggingface_hub", "winocr", "yaml", "rich"]
bad = []
for m in mods:
    try:
        __import__(m)
    except Exception as e:
        bad.append("%s: %s" % (m, e))
if bad:
    print("\n".join(bad))
    sys.exit(1)
print("SMOKE_OK")
'@
$smokeFile = Join-Path $WorkDir 'smoke.py'
Set-Content -Path $smokeFile -Value $smoke -Encoding UTF8
# Запускаем через cmd: сторонние библиотеки (transformers) пишут в stderr
# предупреждения, а PowerShell 5.1 считает их ошибками и обрывает скрипт.
$errFile = Join-Path $WorkDir 'smoke.err'
$pyExe = Join-Path $OutDir 'python.exe'
$cmdLine = '"' + $pyExe + '" "' + $smokeFile + '" 2>"' + $errFile + '"'
& cmd.exe /c $cmdLine
$smokeCode = $LASTEXITCODE
if ($smokeCode -ne 0) {
    if (Test-Path $errFile) { Get-Content $errFile | ForEach-Object { Write-Host "    $_" -ForegroundColor Red } }
    throw "Смоук-тест не пройден (код $smokeCode) — рантайм неполон"
}
Write-Host '    всё импортируется'

$size = '{0:N0} МБ' -f ((Get-ChildItem $OutDir -Recurse -File | Measure-Object Length -Sum).Sum / 1MB)
Write-Host "Готово: $OutDir ($size)" -ForegroundColor Green
