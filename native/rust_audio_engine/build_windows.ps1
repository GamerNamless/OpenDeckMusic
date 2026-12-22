# Builds rust_audio_engine.dll for Windows x64 in release mode.
$ErrorActionPreference = 'Stop'
$crateDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Push-Location $crateDir
try {
    cargo build --release
} finally {
    Pop-Location
}
