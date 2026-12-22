@echo off
chcp 65001 >nul
title OpenDeck Music - Build macOS
echo ============================================================
echo   OpenDeck Music - macOS Build (GitHub Actions macos-latest)
echo ============================================================
echo.
echo Native macOS builds require Xcode on macOS.
echo This script triggers release.yml on GitHub Actions (macos-latest).
echo.
set /p GO=Start cloud macOS build on GitHub Actions? (Y/n): 
if /I "%GO%"=="n" exit /b 0

cd /d "%~dp0.."
gh workflow run release.yml
if %ERRORLEVEL% EQU 0 (
    echo.
    echo [OK] macOS build started on GitHub Actions!
    echo      https://github.com/GamerNamless/OpenDeckMusic/actions
) else (
    echo [ERROR] Could not trigger workflow. Check gh auth status.
)
echo.
pause
exit /b %ERRORLEVEL%