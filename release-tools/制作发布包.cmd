@echo off
chcp 65001 >nul
cd /d "%~dp0"
set "runtime=%LOCALAPPDATA%\hermes\node\node.exe"
if not exist "%runtime%" set "runtime=node.exe"
"%runtime%" publish.cjs
pause