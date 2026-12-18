@echo off
setlocal
rem PACK_SOURCE: address of the GitHub repo that holds pack.json. build-pack fills it in.
rem Empty: install from the .mrpack file in this folder.
set "PACK_SOURCE=https://raw.githubusercontent.com/junginmi2020-cpu/mc-pack/main"
cd /d "%~dp0"
set "PSH=powershell -NoProfile -ExecutionPolicy Bypass"
rem With options (tests): run in this window as before.
if not "%~1"=="" goto visible
rem No options: hand off to a hidden PowerShell and close this window right away (only the launcher window shows).
if exist "%~dp0play.ps1" goto hidlocal
if not defined PACK_SOURCE goto nosource
start "" /min %PSH% -WindowStyle Hidden -Command "$ErrorActionPreference='Stop'; try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch { }; $d = Join-Path $env:LOCALAPPDATA 'mc-modpacks\boot'; New-Item -ItemType Directory -Force -Path $d | Out-Null; $f = Join-Path $d 'play.ps1'; try { $w = New-Object Net.WebClient; $w.Headers.Add('User-Agent', 'mc-modpack-player/1.3'); $w.DownloadFile($env:PACK_SOURCE.TrimEnd('/') + '/play.ps1?t=' + [DateTime]::UtcNow.Ticks, $f + '.part'); Move-Item -Force -LiteralPath ($f + '.part') -Destination $f } catch { if (-not (Test-Path -LiteralPath $f)) { Add-Type -AssemblyName System.Windows.Forms; $u = [Text.Encoding]::UTF8; [void][Windows.Forms.MessageBox]::Show($u.GetString([Convert]::FromBase64String('7Iuk7ZaJ6riw66W8IOuwm+yngCDrqrvtlojslrTsmpQuIOyduO2EsOuEtyDsl7DqsrDsnYQg7ZmV7J247ZWY6rOgIOuqhyDrtoQg65KkIOuLpOyLnCDsi6TtlontlbQg7KO87IS47JqULg==')), $u.GetString([Convert]::FromBase64String('66qo65OcIOyEnOuyhCDsi6TtlonquLA='))); exit 1 } }; & $f -Source $env:PACK_SOURCE -Gui"
exit /b 0
:hidlocal
if not defined PACK_SOURCE goto hidlocalonly
start "" /min %PSH% -WindowStyle Hidden -File "%~dp0play.ps1" -Gui -Source "%PACK_SOURCE%"
exit /b 0
:hidlocalonly
start "" /min %PSH% -WindowStyle Hidden -File "%~dp0play.ps1" -Gui
exit /b 0
:visible
if exist "%~dp0play.ps1" goto local
if not defined PACK_SOURCE goto nosource
rem Only play.bat was given: download the launcher once, then it keeps itself up to date.
%PSH% -Command "$ErrorActionPreference='Stop'; try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch { }; $d = Join-Path $env:LOCALAPPDATA 'mc-modpacks\boot'; New-Item -ItemType Directory -Force -Path $d | Out-Null; $f = Join-Path $d 'play.ps1'; $w = New-Object Net.WebClient; $w.Headers.Add('User-Agent', 'mc-modpack-player/1.3'); $w.DownloadFile($env:PACK_SOURCE.TrimEnd('/') + '/play.ps1?t=' + [DateTime]::UtcNow.Ticks, $f + '.part'); Move-Item -Force -LiteralPath ($f + '.part') -Destination $f"
if errorlevel 1 if not exist "%LOCALAPPDATA%\mc-modpacks\boot\play.ps1" goto fail
%PSH% -File "%LOCALAPPDATA%\mc-modpacks\boot\play.ps1" -Source "%PACK_SOURCE%" %*
if errorlevel 1 pause
exit /b
:local
if not defined PACK_SOURCE goto localonly
%PSH% -File "%~dp0play.ps1" -Source "%PACK_SOURCE%" %*
if errorlevel 1 pause
exit /b
:localonly
%PSH% -File "%~dp0play.ps1" %*
if errorlevel 1 pause
exit /b
:nosource
echo [ERROR] play.ps1 is missing and no pack address is set.
echo Ask for a new play.bat, or put play.bat in the folder you received.
pause
exit /b 1
:fail
echo [ERROR] Could not download the launcher. Check your internet and try again in a few minutes.
pause
exit /b 1
