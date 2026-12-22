@echo off
chcp 65001 >nul
title OpenDeck Music - Build Windows x64
echo ============================================================
echo   OpenDeck Music - Windows x64 Release Build (Rust + EXE + ZIP)
echo ============================================================
echo.
set "PATH=C:\Users\root\.cargo\bin;C:\Users\root\flutter\bin;%PATH%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\Release\installers\Rebuild_Release_Folder.ps1"
set EXIT_CODE=%ERRORLEVEL%
echo.
if %EXIT_CODE% EQU 0 (
    echo [OK] Windows build finished!
    echo      EXE: %~dp0..\Release\app\opendeck_music.exe
    echo      ZIP: %~dp0..\Release\installers\
) else (
    echo [ERROR] Windows build failed with exit code %EXIT_CODE%.
)
echo.
pause
exit /b %EXIT_CODE%