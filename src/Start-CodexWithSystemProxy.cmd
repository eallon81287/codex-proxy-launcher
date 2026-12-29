@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Start-CodexWithSystemProxy.ps1" %*
if errorlevel 1 (
  echo.
  echo [Codex Proxy Launcher] Pre-check or launch failed.
  echo Details: "%~dp0logs\launcher.log"
  if not defined NO_PAUSE pause
)
endlocal