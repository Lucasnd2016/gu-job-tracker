@echo off
rem Double-click to refresh job data, then open the dashboard.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-Jobs.ps1"
start "" "%~dp0dashboard.html"
