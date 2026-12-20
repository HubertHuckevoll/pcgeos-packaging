@echo off
setlocal EnableExtensions DisableDelayedExpansion
pushd "%~dp0" || exit /b 1
set "BASEBOX_VERSION="
if exist UPDATE.BAT (
    for /f "usebackq delims=" %%L in ("UPDATE.BAT") do (
        set "line=%%L"
        call :request
        if errorlevel 1 goto invalid
    )
)
if not defined BASEBOX_VERSION if exist "BASEBOX\basebox.launch.conf" (
    for /f "usebackq delims=" %%L in ("BASEBOX\basebox.launch.conf") do (
        set "line=%%L"
        call :config
        if errorlevel 1 goto invalid
    )
)
if not defined BASEBOX_VERSION (
    for /d %%D in (BASEBOX\*) do (
        set "tag=%%~nxD"
        call :candidate
        if errorlevel 1 goto invalid
    )
)
if not defined BASEBOX_VERSION goto invalid
if not defined BASEBOX_BUILD set "BASEBOX_BUILD=%BASEBOX_VERSION%"
setlocal EnableDelayedExpansion
set "tag=!BASEBOX_BUILD!"
call :validate
if errorlevel 1 goto invalid
if exist UPDATE.BAT if not "!tag!"=="!BASEBOX_VERSION!" goto invalid
endlocal
type nul > ensemble.log
call "BASEBOX\%BASEBOX_BUILD%\ensemble-run.cmd" %*
set "status=%errorlevel%"
popd
exit /b %status%

:request
setlocal EnableDelayedExpansion
set "probe=!line: =!"
set "probe=!probe:	=!"
if "!probe:~0,1!"=="@" set "probe=!probe:~1!"
if /i not "!probe:~0,10!"=="remBASEBOX" exit /b 0
if not "!line:~0,12!"=="rem BASEBOX=" exit /b 1
set "tag=!line:~12!"
goto select

:config
setlocal EnableDelayedExpansion
if not "!line:~0,18!"=="# BASEBOX_VERSION=" exit /b 0
set "tag=!line:~18!"
:select
call :validate
if errorlevel 1 exit /b 1
goto save

:candidate
setlocal EnableDelayedExpansion
call :validate
if errorlevel 1 exit /b 0
:save
if defined BASEBOX_VERSION exit /b 1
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
echo Invalid or ambiguous Basebox selection. Check UPDATE.BAT and BASEBOX_BUILD. 1>&2
popd
exit /b 1
