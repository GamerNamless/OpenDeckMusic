@echo off
chcp 65001 >nul
title OpenDeck Music - Build Android APK
echo ============================================================
echo   OpenDeck Music - Android Release Build (APK)
echo ============================================================
echo.
set "PATH=C:\Users\root\.cargo\bin;C:\Users\root\flutter\bin;%PATH%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build_android.ps1"
set EXIT_CODE=%ERRORLEVEL%
echo.
if %EXIT_CODE% EQU 0 (
    echo [OK] Android APK built! See Release\android\
) else (
    echo [ERROR] Android build failed with exit code %EXIT_CODE%.
)
echo.
pause
exit /b %EXIT_CODE%
