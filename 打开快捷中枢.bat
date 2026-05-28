@echo off
cd /d "%~dp0QuickHub"
powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0QuickHub\QuickHub.ps1"
