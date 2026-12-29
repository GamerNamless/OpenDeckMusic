@echo off
chcp 65001 >nul
title OpenDeck Music - GitHub Cloud Build (All Platforms)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build_cloud_release.ps1" -Watch
set EXIT_CODE=%ERRORLEVEL%
echo.
if %EXIT_CODE% EQU 0 (
    echo [OK] Cloud release workflow completed!
) else (
    echo [ERROR] Cloud release trigger failed with exit code %EXIT_CODE%. See Push\logs\ for details.
)
echo.
pause
exit /b %EXIT_CODE%
