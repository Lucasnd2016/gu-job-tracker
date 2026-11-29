@echo off
rem Double-click to upload the current dashboard to the shared website (GitHub Pages) right now.
rem If GitHub asks you to sign in, a browser window opens; approve it.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Publish-Site.ps1"
echo.
echo Website: https://lucasnd2016.github.io/gu-job-tracker/
pause
