@echo off
rem Starts the local No-Upload Lockdown website and opens it in the default browser.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Serve-Website.ps1" %*
if errorlevel 1 pause
