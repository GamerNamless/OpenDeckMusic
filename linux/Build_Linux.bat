@echo off
chcp 65001 >nul
title OpenDeck Music - Build Linux x64
echo ============================================================
echo   OpenDeck Music - Linux Release Build (GitHub Actions / WSL2)
echo ============================================================
echo.
echo   [1] Cloud build via GitHub Actions (recommended on Windows)
echo   [2] Local build via WSL2 (requires Flutter + Rust + libmpv in WSL)
echo.
set /p MODE=Choose [1-2] (default 1): 
if "%MODE%"=="2" goto :wsl

echo.
echo Dispatching release.yml on GitHub Actions...
cd /d "%~dp0.."
gh workflow run release.yml
if %ERRORLEVEL% EQU 0 (
    echo [OK] Linux build started on GitHub Actions!
    echo      Download artifact opendeck-linux from Actions tab.
) else (
    echo [ERROR] Could not trigger GitHub Actions. Check gh auth status.
)
pause
exit /b %ERRORLEVEL%

:wsl
echo.
echo Running build inside WSL2...
wsl bash -lc "cd \"$(wslpath -a '%~dp0..')\" && cargo build --release --manifest-path native/rust_audio_engine/Cargo.toml && flutter pub get && flutter build linux --release && mkdir -p Release/linux && tar -czf Release/linux/OpenDeckMusic-Linux-x64.tar.gz -C build/linux/x64/release/bundle ."
echo.
pause
exit /b %ERRORLEVEL%