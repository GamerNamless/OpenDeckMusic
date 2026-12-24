param(
    [switch]$BuildAab,
    [switch]$SplitPerAbi
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$androidDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $androidDir
$totalStopwatch = [System.Diagnostics.Stopwatch]::StartNew()

$env:PATH = "C:\Users\root\.cargo\bin;C:\Users\root\flutter\bin;$env:PATH"

# Auto-detect ANDROID_HOME & JAVA_HOME if missing
if (-not $env:ANDROID_HOME -and (Test-Path "$env:LOCALAPPDATA\Android\sdk")) {
    $env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\sdk"
}
if (-not $env:JAVA_HOME) {
    $jdkCandidate = Get-ChildItem 'C:\Program Files\Eclipse Adoptium\jdk-17*' -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($jdkCandidate) { $env:JAVA_HOME = $jdkCandidate.FullName }
}

$appVersion = '1.7.0'
$pubspecPath = Join-Path $repoRoot 'pubspec.yaml'
if (Test-Path $pubspecPath) {
    $verMatch = Select-String -Path $pubspecPath -Pattern '^\s*version:\s*([0-9]+\.[0-9]+\.[0-9]+)' | Select-Object -First 1
    if ($verMatch) { $appVersion = $verMatch.Matches[0].Groups[1].Value }
}

function Format-Elapsed {
    param([TimeSpan]$Span)
    return ('{0:00}:{1:00}' -f [int][Math]::Floor($Span.TotalMinutes), $Span.Seconds)
}

function Invoke-TimedStep {
    param(
        [string]$StepTag,
        [string]$Title,
        [string]$FilePath,
        [string]$Arguments,
        [int]$Percent = 0
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $isRedirected = [Console]::IsOutputRedirected
    $resolvedExe = (Get-Command $FilePath -ErrorAction Stop).Source

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $resolvedExe
    $psi.Arguments = $Arguments
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi

    $outputLines = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    $lastLineRef = [ref]''

    $onData = {
        param($sender, $e)
        if (-not [string]::IsNullOrWhiteSpace($e.Data)) {
            $Event.MessageData.Queue.Enqueue($e.Data)
            $Event.MessageData.Last.Value = $e.Data.Trim()
        }
    }

    $stateObj = [PSCustomObject]@{ Queue = $outputLines; Last = $lastLineRef }
    $outSub = Register-ObjectEvent -InputObject $proc -EventName OutputDataReceived -Action $onData -MessageData $stateObj
    $errSub = Register-ObjectEvent -InputObject $proc -EventName ErrorDataReceived -Action $onData -MessageData $stateObj

    if ($isRedirected) {
        Write-Host "$StepTag $Title..." -ForegroundColor Cyan
    }

    try {
        [void]$proc.Start()
        $proc.BeginOutputReadLine()
        $proc.BeginErrorReadLine()

        $frames = @('|', '/', '-', '\')
        $frameIdx = 0
        $lastHeartbeatSec = -1

        while (-not $proc.HasExited) {
            $elapsed = Format-Elapsed $sw.Elapsed
            $detail = $lastLineRef.Value
            if ($detail.Length -gt 54) { $detail = $detail.Substring(0, 51) + '...' }

            if (-not $isRedirected) {
                $spin = $frames[$frameIdx % $frames.Length]
                $frameIdx++
                $statusLine = "$StepTag [$elapsed] [$spin] $Title"
                if ($detail) { $statusLine += "  |  $detail" }
                $maxWidth = 115
                try { $maxWidth = [Math]::Max(60, [Console]::WindowWidth - 2) } catch {}
                if ($statusLine.Length -gt $maxWidth) { $statusLine = $statusLine.Substring(0, $maxWidth) }
                Write-Host ("`r" + $statusLine.PadRight($maxWidth)) -NoNewline -ForegroundColor Cyan
                Write-Progress -Activity "OpenDeck Music v$appVersion — Сборка Android" -Status "$StepTag $Title ($elapsed)" -CurrentOperation $detail -PercentComplete $Percent
            } else {
                $sec = [int]$sw.Elapsed.TotalSeconds
                if ($sec -ge 10 -and ($sec % 10 -eq 0) -and $sec -ne $lastHeartbeatSec) {
                    $lastHeartbeatSec = $sec
                    Write-Host "  ... [$elapsed] $Title | $detail" -ForegroundColor DarkGray
                }
            }
            Start-Sleep -Milliseconds 160
        }
        $proc.WaitForExit()
    } finally {
        Unregister-Event -SourceIdentifier $outSub.Name -ErrorAction SilentlyContinue
        Unregister-Event -SourceIdentifier $errSub.Name -ErrorAction SilentlyContinue
        Remove-Job -Id $outSub.Id -Force -ErrorAction SilentlyContinue
        Remove-Job -Id $errSub.Id -Force -ErrorAction SilentlyContinue
    }

    $sw.Stop()
    $elapsedFinal = Format-Elapsed $sw.Elapsed

    if (-not $isRedirected) {
        $clearWidth = 115
        try { $clearWidth = [Math]::Max(60, [Console]::WindowWidth - 2) } catch {}
        Write-Host ("`r" + (' ' * $clearWidth) + "`r") -NoNewline
    }

    if ($proc.ExitCode -ne 0) {
        Write-Host "$StepTag [ОШИБКА за $elapsedFinal] $Title (код $($proc.ExitCode))" -ForegroundColor Red
        $tail = $outputLines.ToArray() | Select-Object -Last 40
        foreach ($l in $tail) { Write-Host "  $l" -ForegroundColor DarkRed }
        throw "Step failed ($($proc.ExitCode)): $Title"
    }

    Write-Host "$StepTag [OK за $elapsedFinal] $Title" -ForegroundColor Green
}

Push-Location $repoRoot
try {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host "  OpenDeck Music v$appVersion — Сборка Android APK" -ForegroundColor White
    Write-Host '============================================================' -ForegroundColor Cyan

    if (Get-Command 'cargo-ndk' -ErrorAction SilentlyContinue) {
        Invoke-TimedStep -StepTag '[1/3]' -Title 'Сборка Rust DSP JNI (ARM64 + ARMv7)' -FilePath 'cargo' -Arguments 'ndk -t arm64-v8a -t armeabi-v7a -o android\app\src\main\jniLibs build --release --manifest-path native\rust_audio_engine\Cargo.toml' -Percent 25
    } else {
        Write-Host '[1/3] [ИНФО] cargo-ndk не найден — используется встроенный Dart DSP fallback (работает без падений)' -ForegroundColor Yellow
    }

    $apkArgs = if ($SplitPerAbi) { 'build apk --release --split-per-abi' } else { 'build apk --release' }
    Invoke-TimedStep -StepTag '[2/3]' -Title 'Сборка Flutter Android APK (Gradle Release)' -FilePath 'flutter.bat' -Arguments $apkArgs -Percent 75

    $outDir = Join-Path $repoRoot 'Release\android'
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null

    if ($SplitPerAbi) {
        $apks = Get-ChildItem -Path 'build\app\outputs\flutter-apk' -Filter 'app-*-release.apk' -ErrorAction SilentlyContinue
        foreach ($a in $apks) {
            $dst = Join-Path $outDir ($a.Name -replace '^app-', "OpenDeckMusic-$appVersion-")
            Copy-Item -Path $a.FullName -Destination $dst -Force
            $mb = [Math]::Round($a.Length / 1MB, 1)
            Write-Host "[3/3] [OK] APK готов ($mb MB): $dst" -ForegroundColor Green
        }
    } else {
        $srcApk = Join-Path $repoRoot 'build\app\outputs\flutter-apk\app-release.apk'
        $dstApk = Join-Path $outDir "OpenDeckMusic-$appVersion-Android.apk"
        Copy-Item -Path $srcApk -Destination $dstApk -Force
        $mb = [Math]::Round((Get-Item $dstApk).Length / 1MB, 1)
        Write-Host "[3/3] [OK] Android APK готов ($mb MB): $dstApk" -ForegroundColor Green
    }

    if ($BuildAab) {
        Invoke-TimedStep -StepTag '[4/4]' -Title 'Сборка Google Play App Bundle (.aab)' -FilePath 'flutter.bat' -Arguments 'build appbundle --release' -Percent 95
        $srcAab = Join-Path $repoRoot 'build\app\outputs\bundle\release\app-release.aab'
        $dstAab = Join-Path $outDir "OpenDeckMusic-$appVersion-Android.aab"
        Copy-Item -Path $srcAab -Destination $dstAab -Force
        Write-Host "[OK] AAB готов: $dstAab" -ForegroundColor Green
    }

    if (-not [Console]::IsOutputRedirected) {
        Write-Progress -Activity "OpenDeck Music v$appVersion — Сборка Android" -Completed
    }
    $totalStopwatch.Stop()
    Write-Host ''
    Write-Host "[ГОТОВО за $(Format-Elapsed $totalStopwatch.Elapsed)] Android сборка завершена!" -ForegroundColor Green
} finally {
    Pop-Location
}
