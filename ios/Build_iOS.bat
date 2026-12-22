@echo off
chcp 65001 >nul
title OpenDeck Music - Build iOS
echo ============================================================
echo   OpenDeck Music - iOS Build (GitHub Actions macos-latest)
echo ============================================================
echo.
echo Native iOS builds require macOS + Xcode.
echo This script triggers release.yml on GitHub Actions (macos-latest).
echo.
set /p GO=Start cloud iOS build on GitHub Actions? (Y/n): 
if /I "%GO%"=="n" exit /b 0

cd /d "%~dp0.."
gh workflow run release.yml
if %ERRORLEVEL% EQU 0 (
    echo.
    echo [OK] iOS build started on GitHub Actions!
    echo      https://github.com/GamerNamless/OpenDeckMusic/actions
) else (
    echo [ERROR] Could not trigger workflow. Check gh auth status.
)
echo.
pause
exit /b %ERRORLEVEL%