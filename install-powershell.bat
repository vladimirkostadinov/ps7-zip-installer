@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem Native Windows utilities only: curl, certutil, tar, robocopy, reg.
rem Usage: Install-PowerShell.bat [version|ZIP|user|system] [user|system]
rem No argument: latest stable, automatic target selection.
rem Existing persistent PATH values are not rewritten (fail closed).
set "ARG=%~1"
set "REQUESTED_MODE=%~2"
if /I "%ARG%"=="user" (set "REQUESTED_MODE=user" & set "ARG=")
if /I "%ARG%"=="system" (set "REQUESTED_MODE=system" & set "ARG=")
if not "%~3"=="" goto USAGE
if defined REQUESTED_MODE if /I not "%REQUESTED_MODE%"=="user" if /I not "%REQUESTED_MODE%"=="system" goto USAGE
set "USER_INSTALL=%LOCALAPPDATA%\Microsoft\PowerShell\7"
set "SYSTEM_INSTALL=%ProgramFiles%\PowerShell\7"
if /I "%REQUESTED_MODE%"=="user" (set "INSTALL=%USER_INSTALL%" & set "SCOPE=USER" & goto TARGET)
if /I "%REQUESTED_MODE%"=="system" (set "INSTALL=%SYSTEM_INSTALL%" & set "SCOPE=SYSTEM" & goto TARGET)
if exist "%USER_INSTALL%\pwsh.exe" (set "INSTALL=%USER_INSTALL%" & set "SCOPE=USER" & goto TARGET)
if exist "%SYSTEM_INSTALL%\pwsh.exe" (set "INSTALL=%SYSTEM_INSTALL%" & set "SCOPE=SYSTEM" & goto TARGET)
set "INSTALL=%USER_INSTALL%"
set "SCOPE=USER"
:TARGET
if /I "%SCOPE%"=="SYSTEM" (
 fltmc >nul 2>&1
 if errorlevel 1 (echo [ERROR] Run CMD as administrator for system install. & exit /b 1)
)
where tar.exe >nul 2>&1 || (echo [ERROR] tar.exe missing. & exit /b 1)
where robocopy.exe >nul 2>&1 || (echo [ERROR] robocopy.exe missing. & exit /b 1)
where certutil.exe >nul 2>&1 || (echo [ERROR] certutil.exe missing. & exit /b 1)
set "WORK=%TEMP%\PS7_Install_%RANDOM%_%RANDOM%"
if exist "%WORK%" (echo [ERROR] Temporary directory collision. & exit /b 1)
mkdir "%WORK%" || exit /b 1
set "STAGE=%WORK%\stage"
set "ZIP="
set "DOWNLOADED=0"
if /I "%ARG:~-4%"==".zip" goto LOCAL_ZIP
where curl.exe >nul 2>&1 || (echo [ERROR] curl.exe missing. & goto FAILED)
if not defined ARG goto LATEST
set "VERSION=%ARG%"
goto VERSION_READY
:LATEST
echo [INFO] Resolving latest stable PowerShell release...
set "RELEASE_URL="
for /f "delims=" %%U in ('curl.exe -fsSL --retry 3 -o NUL -w "%%{url_effective}" "https://github.com/PowerShell/PowerShell/releases/latest"') do set "RELEASE_URL=%%U"
if not defined RELEASE_URL (echo [ERROR] Latest release lookup failed. & goto FAILED)
for %%V in ("%RELEASE_URL%") do set "TAG=%%~nxV"
if not "%TAG:~0,1%"=="v" (echo [ERROR] Unexpected release URL. & goto FAILED)
set "VERSION=%TAG:~1%"
:VERSION_READY
rem Restrict version to digits and periods; reject empty or malformed strings.
if not defined VERSION goto FAILED
for /f "delims=0123456789. tokens=1" %%V in ("%VERSION%") do (echo [ERROR] Invalid version. & goto FAILED)
set "ZIP=%WORK%\PowerShell-%VERSION%-win-x64.zip"
set "MANIFEST=%WORK%\hashes.sha256"
set "BASE=https://github.com/PowerShell/PowerShell/releases/download/v%VERSION%"
echo [INFO] Downloading PowerShell %VERSION% Windows x64 ZIP...
curl.exe -fL --retry 3 --connect-timeout 30 -o "%ZIP%" "%BASE%/PowerShell-%VERSION%-win-x64.zip"
if errorlevel 1 (echo [ERROR] ZIP download failed. & goto FAILED)
echo [INFO] Downloading official SHA256 manifest...
curl.exe -fL --retry 3 --connect-timeout 30 -o "%MANIFEST%" "%BASE%/hashes.sha256"
if errorlevel 1 (echo [ERROR] SHA256 manifest download failed. & goto FAILED)
set "DOWNLOADED=1"
set "EXPECTED="
rem Official manifest can be UTF-16 LE. TYPE converts its text to console output.
rem Never pass the UTF-16 file directly to FINDSTR.
for /f "tokens=1,2" %%A in ('type "%MANIFEST%" ^| findstr /I /L /C:"PowerShell-%VERSION%-win-x64.zip"') do (
 if /I "%%B"=="PowerShell-%VERSION%-win-x64.zip" set "EXPECTED=%%A"
 if /I "%%B"=="*PowerShell-%VERSION%-win-x64.zip" set "EXPECTED=%%A"
)
if not defined EXPECTED (echo [ERROR] ZIP entry missing from checksum manifest. & goto FAILED)
rem Validate 64 hexadecimal characters before using the expected checksum.
if not "%EXPECTED:~64%"=="" (echo [ERROR] Invalid expected SHA256 length. & goto FAILED)
if "%EXPECTED:~63,1%"=="" (echo [ERROR] Expected SHA256 too short. & goto FAILED)
for /f "delims=0123456789abcdefABCDEF" %%H in ("%EXPECTED%") do (echo [ERROR] Expected SHA256 is not hexadecimal. & goto FAILED)
certutil -hashfile "%ZIP%" SHA256 >"%WORK%\actual.out" 2>nul
if errorlevel 1 (echo [ERROR] Cannot hash downloaded ZIP. & goto FAILED)
findstr /I /X /L /C:"%EXPECTED%" "%WORK%\actual.out" >nul
if errorlevel 1 (echo [ERROR] SHA256 mismatch: refusing installation. & goto FAILED)
echo [OK] Downloaded ZIP SHA256 matches official manifest.
goto ZIP_READY
:LOCAL_ZIP
for %%F in ("%ARG%") do set "ZIP=%%~fF"
if not exist "%ZIP%" (echo [ERROR] Local ZIP not found. & goto FAILED)
echo [WARNING] Local ZIP mode: no official checksum verification performed.
:ZIP_READY
set "MODE=INSTALL"
if exist "%INSTALL%\pwsh.exe" set "MODE=UPDATE"
if /I "%MODE%"=="INSTALL" if exist "%INSTALL%" (
 dir /a /b "%INSTALL%" 2>nul | findstr /r "." >nul
 if not errorlevel 1 (echo [ERROR] Target exists and is nonempty. & goto FAILED)
 dir /a /b "%INSTALL%" >nul 2>&1
 if errorlevel 1 (echo [ERROR] Cannot inspect target. & goto FAILED)
)
set "BACKUP=%INSTALL%.backup"
if /I "%MODE%"=="UPDATE" if exist "%BACKUP%" (echo [ERROR] Backup already exists. & goto FAILED)
set "BACKUP_CREATED=0"
set "TARGET_OWNED=0"
echo [1/5] Extracting...
mkdir "%STAGE%" || goto FAILED
tar.exe -xf "%ZIP%" -C "%STAGE%"
if errorlevel 1 goto FAILED
if not exist "%STAGE%\pwsh.exe" (echo [ERROR] Invalid Windows binary ZIP. & goto FAILED)
echo [2/5] Validating extracted executable...
"%STAGE%\pwsh.exe" -Version
if errorlevel 1 goto FAILED
if /I "%MODE%"=="UPDATE" (
 tasklist /FI "IMAGENAME eq pwsh.exe" /NH 2>nul | find /I "pwsh.exe" >nul
 if not errorlevel 1 (echo [ERROR] Close all pwsh.exe processes. & goto FAILED)
)
echo [3/5] Preparing target...
for %%D in ("%INSTALL%") do if not exist "%%~dpD" mkdir "%%~dpD"
for %%D in ("%INSTALL%") do if not exist "%%~dpD" (echo [ERROR] Parent unavailable. & goto FAILED)
if /I "%MODE%"=="UPDATE" goto BACKUP_EXISTING
set "TARGET_OWNED=1"
goto COPY_FILES
:BACKUP_EXISTING
move "%INSTALL%" "%BACKUP%"
if errorlevel 1 (echo [ERROR] Backup move failed. & goto FAILED)
set "BACKUP_CREATED=1"
if not exist "%BACKUP%\pwsh.exe" goto ROLLBACK
set "TARGET_OWNED=1"
:COPY_FILES
echo [4/5] Copying and verifying...
if not exist "%INSTALL%" mkdir "%INSTALL%"
if not exist "%INSTALL%" goto ROLLBACK
robocopy "%STAGE%" "%INSTALL%" /E /R:2 /W:2 /COPY:DAT /DCOPY:DAT /XJ /NFL /NDL /NJH /NP
if errorlevel 8 goto ROLLBACK
if not exist "%INSTALL%\pwsh.exe" goto ROLLBACK
"%INSTALL%\pwsh.exe" -Version
if errorlevel 1 goto ROLLBACK
echo [5/6] Checking persistent PATH...
call :REGISTER_PATH
if errorlevel 1 echo [WARNING] Existing PATH unchanged. Launch using full path if necessary.
echo [6/6] Configuring VS Code when safe...
call :CONFIGURE_VSCODE
if errorlevel 1 echo [WARNING] VS Code settings were preserved; manual merge may be required.
echo [SUCCESS] %MODE% %SCOPE% complete: "%INSTALL%\pwsh.exe"
if /I "%MODE%"=="UPDATE" echo [INFO] Backup retained: "%BACKUP%"
if exist "%WORK%" rmdir /s /q "%WORK%"
exit /b 0
:ROLLBACK
echo [ERROR] Installation failed. Attempting rollback...
if "%TARGET_OWNED%"=="1" if exist "%INSTALL%" rmdir /s /q "%INSTALL%"
if "%BACKUP_CREATED%"=="1" (
 if exist "%INSTALL%" (echo [CRITICAL] Target remains; backup at "%BACKUP%".) else (
  move "%BACKUP%" "%INSTALL%"
  if errorlevel 1 echo [CRITICAL] Restore failed; backup remains at "%BACKUP%".
 )
)
:FAILED
if defined WORK if exist "%WORK%" rmdir /s /q "%WORK%"
echo [ERROR] Installation not completed.
exit /b 1
:USAGE
echo Usage: %~nx0 [version^|ZIP^|user^|system] [user^|system]
exit /b 2
:REGISTER_PATH
rem Fail closed. Never rewrite an existing persistent PATH with CMD.
if /I "%SCOPE%"=="USER" (set "REGKEY=HKCU\Environment") else (set "REGKEY=HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Environment")
reg query "%REGKEY%" /v Path >nul 2>&1
if not errorlevel 1 (echo [INFO] Existing %SCOPE% PATH preserved. & exit /b 1)
reg query "%REGKEY%" >nul 2>&1
if errorlevel 1 exit /b 1
reg add "%REGKEY%" /v Path /t REG_EXPAND_SZ /d "%INSTALL%" /f >nul
if errorlevel 1 exit /b 1
echo [OK] Created persistent %SCOPE% PATH. Sign out/in to refresh.
exit /b 0

:CONFIGURE_VSCODE
rem Only create missing settings or replace a demonstrably empty JSON object.
rem Arbitrary VS Code JSONC cannot be merged losslessly using CMD alone.
set "VSCODE_DIR=%APPDATA%\Code\User"
set "VSCODE_FILE=%VSCODE_DIR%\settings.json"
if not exist "%APPDATA%\Code" (echo [INFO] VS Code user data not found; skipped. & exit /b 0)
if not exist "%VSCODE_DIR%" (echo [INFO] VS Code User directory missing; skipped. & exit /b 0)
if exist "%VSCODE_FILE%" goto VSCODE_EXISTING
goto VSCODE_WRITE
:VSCODE_EXISTING
rem Exact byte-for-byte comparison with known empty objects; no unsafe parsing.
>"%WORK%\empty-one.json" echo {}
>"%WORK%\empty-multi.json" echo {
>>"%WORK%\empty-multi.json" echo }
fc /b "%VSCODE_FILE%" "%WORK%\empty-one.json" >nul 2>&1
if not errorlevel 1 goto VSCODE_BACKUP
fc /b "%VSCODE_FILE%" "%WORK%\empty-multi.json" >nul 2>&1
if not errorlevel 1 goto VSCODE_BACKUP
echo [INFO] Existing VS Code settings are nonempty or complex; preserved without changes.
call :WRITE_VSCODE_SNIPPET
exit /b 1
:VSCODE_BACKUP
set "VSCODE_BACKUP=%VSCODE_FILE%.ps7-backup"
if exist "%VSCODE_BACKUP%" (echo [WARNING] VS Code backup already exists; skipped. & exit /b 1)
copy /b "%VSCODE_FILE%" "%VSCODE_BACKUP%" >nul
if errorlevel 1 (echo [ERROR] VS Code settings backup failed. & exit /b 1)
:VSCODE_WRITE
set "VSCODE_EXE=%INSTALL%\pwsh.exe"
set "VSCODE_EXE=%VSCODE_EXE:\=\\%"
set "VSCODE_TMP=%WORK%\vscode-settings.json"
>"%VSCODE_TMP%" echo {
>>"%VSCODE_TMP%" echo   "terminal.integrated.profiles.windows": {
>>"%VSCODE_TMP%" echo     "PowerShell 7": { "path": "%VSCODE_EXE%", "args": ["-NoLogo"] }
>>"%VSCODE_TMP%" echo   },
>>"%VSCODE_TMP%" echo   "terminal.integrated.defaultProfile.windows": "PowerShell 7",
>>"%VSCODE_TMP%" echo   "powershell.powerShellAdditionalExePaths": {
>>"%VSCODE_TMP%" echo     "PowerShell 7 Custom": "%VSCODE_EXE%"
>>"%VSCODE_TMP%" echo   },
>>"%VSCODE_TMP%" echo   "powershell.powerShellDefaultVersion": "PowerShell 7 Custom"
>>"%VSCODE_TMP%" echo }
if not exist "%VSCODE_TMP%" (echo [ERROR] VS Code staging failed. & exit /b 1)
copy /y /b "%VSCODE_TMP%" "%VSCODE_FILE%" >nul
if errorlevel 1 goto VSCODE_RESTORE
fc /b "%VSCODE_TMP%" "%VSCODE_FILE%" >nul 2>&1
if errorlevel 1 goto VSCODE_RESTORE
echo [OK] VS Code PowerShell settings created or updated from empty settings.
exit /b 0
:VSCODE_RESTORE
if defined VSCODE_BACKUP if exist "%VSCODE_BACKUP%" copy /y /b "%VSCODE_BACKUP%" "%VSCODE_FILE%" >nul
if not defined VSCODE_BACKUP if exist "%VSCODE_FILE%" del /q "%VSCODE_FILE%" >nul 2>&1
echo [ERROR] VS Code settings write failed; attempted restore.
exit /b 1

:WRITE_VSCODE_SNIPPET
rem Never edit nonempty VS Code settings. Produce an insertion snippet instead.
set "VSCODE_EXE=%INSTALL%\pwsh.exe"
set "VSCODE_EXE=%VSCODE_EXE:\=\\%"
set "VSCODE_SNIPPET=%VSCODE_DIR%\powershell7-settings-to-add.txt"
>"%VSCODE_SNIPPET%" echo   "terminal.integrated.profiles.windows": {
>>"%VSCODE_SNIPPET%" echo     "PowerShell 7": { "path": "%VSCODE_EXE%", "args": ["-NoLogo"] }
>>"%VSCODE_SNIPPET%" echo   },
>>"%VSCODE_SNIPPET%" echo   "terminal.integrated.defaultProfile.windows": "PowerShell 7",
>>"%VSCODE_SNIPPET%" echo   "powershell.powerShellAdditionalExePaths": {
>>"%VSCODE_SNIPPET%" echo     "PowerShell 7 Custom": "%VSCODE_EXE%"
>>"%VSCODE_SNIPPET%" echo   },
>>"%VSCODE_SNIPPET%" echo   "powershell.powerShellDefaultVersion": "PowerShell 7 Custom"
if not exist "%VSCODE_SNIPPET%" (echo [WARNING] Could not create VS Code snippet. & exit /b 1)
echo [INFO] Existing settings unchanged: "%VSCODE_FILE%"
echo [INFO] Suggested settings saved to: "%VSCODE_SNIPPET%"
echo [ACTION] Open settings.json in VS Code and insert these properties inside the outer braces.
echo [ACTION] Add a comma after the preceding property if necessary.
echo [ACTION] If a key already exists, merge into that key instead of duplicating it.
exit /b 0
