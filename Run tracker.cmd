@echo off
rem Double-click to download the latest job data from GitHub (updated there at 8 AM and 5 PM Eastern),
rem then open the dashboard on this computer. The shared website updates by itself; you don't need this for it.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Get-CloudData.ps1"
start "" "%~dp0dashboard.html"
