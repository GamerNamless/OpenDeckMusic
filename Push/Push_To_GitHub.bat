@echo off
chcp 65001 >nul
title OpenDeck Music - Push to GitHub (Public)
echo ============================================================
echo   OpenDeck Music - Push to Public GitHub Repository
echo ============================================================
echo.
set /p COMMIT_MSG=Commit message (leave empty for auto timestamp): 
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0push_to_github.ps1" -CommitMessage "%COMMIT_MSG%"
set EXIT_CODE=%ERRORLEVEL%
echo.
if %EXIT_CODE% EQU 0 (
    echo [OK] Push completed successfully!
) else (
    echo [ERROR] Push failed with exit code %EXIT_CODE%. Check Push\logs\ for details.
)
echo.
pause
exit /b %EXIT_CODE%
