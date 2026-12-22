# Builds librust_audio_engine.so for Android ABIs via cargo-ndk.
# Prerequisites: Android NDK installed, `rustup target add aarch64-linux-android armv7-linux-androideabi`, `cargo install cargo-ndk`.
$ErrorActionPreference = 'Stop'
$crateDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent (Split-Path -Parent $crateDir)
$jniLibs = Join-Path $repoRoot 'android\app\src\main\jniLibs'

Push-Location $crateDir
try {
    cargo ndk -t arm64-v8a -t armeabi-v7a -o $jniLibs build --release
} finally {
    Pop-Location
}
