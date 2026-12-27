@echo off
rem Starts ZeroTouchWin. Windows then asks for administrator rights.
if not exist "%~dp0src\Core.ps1" (
  echo Please extract the whole ZIP file first, then run Start.bat.
  echo Bitte zuerst die ZIP-Datei vollstaendig entpacken und dann Start.bat ausfuehren.
  pause
  exit /b 1
)
start "" /min "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0ZeroTouchWin.ps1"
