@echo off
chcp 65001 >nul
title OpenDeck Music - Build Android APK and AAB
echo ============================================================
echo   OpenDeck Music - Android Release Build (ARM64 / ARMv7)
echo ============================================================
echo.
set "PATH=C:\Users\root\.cargo\bin;C:\Users\root\flutter\bin;%PATH%"
cd /d "%~dp0.."

where cargo-ndk >nul 2>&1
if %ERRORLEVEL% EQU 0 (
    echo [1/3] Building Rust DSP for Android...
    cargo ndk -t arm64-v8a -t armeabi-v7a -o android\app\src\main\jniLibs build --release --manifest-path native\rust_audio_engine\Cargo.toml
    if %ERRORLEVEL% NEQ 0 goto :fail
) else (
    echo [INFO] cargo-ndk not found - skipping native Rust JNI build.
)

echo [2/3] Building Flutter Android APK (release)...
call flutter pub get
call flutter build apk --release
if %ERRORLEVEL% NEQ 0 goto :fail

echo [3/3] Copying APK to Release\android\...
if not exist "Release\android" mkdir "Release\android"
copy /Y "build\app\outputs\flutter-apk\app-release.apk" "Release\android\OpenDeckMusic-Android-Release.apk" >nul

echo.
echo [OK] Android APK ready: %~dp0..\Release\android\OpenDeckMusic-Android-Release.apk
echo.
set /p BUILD_AAB=Build Google Play App Bundle (.aab) too? (y/N): 
if /I "%BUILD_AAB%"=="y" (
    call flutter build appbundle --release
    if %ERRORLEVEL% EQU 0 (
        copy /Y "build\app\outputs\bundle\release\app-release.aab" "Release\android\OpenDeckMusic-Android-Release.aab" >nul
        echo [OK] AAB ready: %~dp0..\Release\android\OpenDeckMusic-Android-Release.aab
    )
)
echo.
pause
exit /b 0

:fail
echo.
echo [ERROR] Android build failed. Run flutter doctor to verify Android SDK.
echo.
pause
exit /b 1