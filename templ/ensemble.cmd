@echo off
setlocal EnableExtensions DisableDelayedExpansion
pushd "%~dp0" || exit /b 1
set "BASEBOX_VERSION="
set "pending="
if exist "FREEGEOS\SETUP.NEW" goto selection
if exist "BASEBOX\setup.sh" goto setup
if not exist "BASEBOX\setup.cmd" goto selection
:setup
if not exist "BASEBOX\setup.cmd" goto invalid
call "BASEBOX\setup.cmd"
if errorlevel 1 goto invalid
set "pending=1"
:selection
if not exist "BASEBOX\basebox.launch.conf" goto invalid
for /f "usebackq delims=" %%L in ("BASEBOX\basebox.launch.conf") do (
    set "line=%%L"
    call :config
    if errorlevel 1 goto invalid
)
if not defined BASEBOX_VERSION goto invalid
if defined pending (
    rem Keep this platform's setup until the other script is removed.
    del /q "BASEBOX\setup.sh" >nul 2>&1
    if exist "BASEBOX\setup.sh" goto invalid
    del /q "BASEBOX\setup.cmd" >nul 2>&1
    if exist "BASEBOX\setup.cmd" goto invalid
)
type nul > ensemble.log
call "BASEBOX\%BASEBOX_VERSION%\ensemble-run.cmd" %*
set "status=%errorlevel%"
popd
exit /b %status%

:config
setlocal EnableDelayedExpansion
if not "!line:~0,17!"=="# BASEBOX_VERSION" (endlocal & exit /b 0)
if not "!line:~0,18!"=="# BASEBOX_VERSION=" (endlocal & exit /b 1)
set "tag=!line:~18!"
call :validate
if errorlevel 1 (endlocal & exit /b 1)
if defined BASEBOX_VERSION (endlocal & exit /b 1)
endlocal & set "BASEBOX_VERSION=%tag%"
exit /b 0

:validate
if not defined tag exit /b 1
if not "!tag:~32!"=="" exit /b 1
if "!tag:~-1!"=="." exit /b 1
set "bad=!tag!"
for %%C in (a b c d e f g h i j k l m n o p q r s t u v w x y z 0 1 2 3 4 5 6 7 8 9) do if defined bad set "bad=!bad:%%C=!"
for %%C in (. _ -) do (
    if "!tag:~0,1!"=="%%C" exit /b 1
    if defined bad set "bad=!bad:%%C=!"
)
if defined bad exit /b 1
for /f "tokens=1 delims=." %%D in ("!tag!") do (
    for %%N in (CON NUL AUX PRN) do if /i "%%D"=="%%N" exit /b 1
    for %%N in (0 1 2 3 4 5 6 7 8 9) do if /i "%%D"=="COM%%N" exit /b 1
    for %%N in (0 1 2 3 4 5 6 7 8 9) do if /i "%%D"=="LPT%%N" exit /b 1
)
if not exist "BASEBOX\!tag!\ensemble-run.cmd" exit /b 1
exit /b 0

:invalid
echo Invalid Basebox setup or selection. Check BASEBOX\basebox.launch.conf. 1>&2
popd
exit /b 1
