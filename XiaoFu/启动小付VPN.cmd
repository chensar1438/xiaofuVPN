@echo off
cd /d "%~dp0"
set "runtime=%LOCALAPPDATA%\hermes\node\node.exe"
if not exist "%runtime%" set "runtime=node.exe"
"%runtime%" app.cjs open
if errorlevel 1 pause
