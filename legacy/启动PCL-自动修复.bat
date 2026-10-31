@echo off
rem ============================================================
rem  PCL one-click launcher (self-healing patch)
rem  Checks the patch before starting PCL and re-applies it if
rem  PCL was updated/replaced. No-op when already patched.
rem  Send a shortcut of this file to Desktop to use it instead
rem  of the original PCL shortcut.
rem ============================================================
cd /d "%~dp0"

tasklist /FI "IMAGENAME eq Plain Craft Launcher 2.exe" 2>nul | find /I "Plain Craft Launcher 2.exe" >nul
if not errorlevel 1 (
    start "" "Plain Craft Launcher 2.exe"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "_fix-pcl.ps1" -Silent >nul 2>&1

start "" "Plain Craft Launcher 2.exe"