@echo off
chcp 65001 >nul
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "PCLFix.ps1" -ExePath "%~1"
if errorlevel 1 pause