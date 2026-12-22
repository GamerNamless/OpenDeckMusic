@echo off
chcp 65001 >nul
title OpenDeck Music - Publish GitHub Release
echo ============================================================
echo   OpenDeck Music - Push Code + Publish GitHub Release ZIP
echo ============================================================
echo.
set /p REL_TAG=Release tag (default v1.0.0): 
if "%REL_TAG%"=="" set REL_TAG=v1.0.0
set /p COMMIT_MSG=Commit message (leave empty for auto timestamp): 
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0push_to_github.ps1" -CommitMessage "%COMMIT_MSG%" -PublishRelease -ReleaseTag "%REL_TAG%"
set EXIT_CODE=%ERRORLEVEL%
echo.
if %EXIT_CODE% EQU 0 (
    echo [OK] Code pushed and Release %REL_TAG% published!
) else (
    echo [ERROR] Publish failed with exit code %EXIT_CODE%. Check Push\logs\ for details.
)
echo.
pause
exit /b %EXIT_CODE%
