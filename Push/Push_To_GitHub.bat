@echo off
chcp 65001 >nul
title OpenDeck Music - GitHub Push and Release Menu
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0push_to_github.ps1" -Interactive
set EXIT_CODE=%ERRORLEVEL%
echo.
if %EXIT_CODE% EQU 0 (
    echo [OK] Done!
) else (
    echo [ERROR] Failed with exit code %EXIT_CODE%. See Push\logs\ for details.
)
echo.
pause
exit /b %EXIT_CODE%