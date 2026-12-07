@echo off
setlocal
cd /d "%TEMP%"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\Uninstall-Local.ps1"
set "rc=%errorlevel%"
pause
exit /b %rc%
