@echo off
if not exist "%~dp0HDMI ARC Surround.exe" (
  echo Run Install.bat or Configure.bat first.
  pause
  exit /b 1
)
start "" "%~dp0HDMI ARC Surround.exe"
