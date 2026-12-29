param(
    [string]$CommitMessage = '',
    [switch]$PublishRelease,
    [string]$ReleaseTag = '',
    [string]$ReleaseNotes = '',
    [ValidateSet('', 'code', 'mini', 'minor', 'major', 'beta', 'custom')]
    [string]$ReleaseType = '',
    [switch]$PreRelease,
    [switch]$RebuildZip,
    [switch]$BuildAndroidLocal,
    [switch]$BuildAllCloud,
    [switch]$Interactive,
    [switch]$DryRun,
    [switch]$RunChecks
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$totalStopwatch = [System.Diagnostics.Stopwatch]::StartNew()

$pushDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $pushDir
$configPath = Join-Path $pushDir 'push_config.json'
$logsDir = Join-Path $pushDir 'logs'

if (-not (Test-Path $logsDir)) {
    New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
}

$stamp = (Get-Date).ToString('yyyyMMdd_HHmmss')
$logFile = Join-Path $logsDir "push_$stamp.log"

function Format-Elapsed {
    param([TimeSpan]$Span)
    return ('{0:00}:{1:00}' -f [int][Math]::Floor($Span.TotalMinutes), $Span.Seconds)
}

function Write-Step {
    param([string]$Message, [string]$Color = 'Cyan', [int]$Percent = -1)
    $elapsed = Format-Elapsed $totalStopwatch.Elapsed
    $line = "[$(Get-Date -Format 'HH:mm:ss') | +$elapsed] $Message"
    Write-Host $line -ForegroundColor $Color
    Add-Content -Path $logFile -Value $line -Encoding UTF8
    if ($Percent -ge 0 -and -not [Console]::IsOutputRedirected) {
        Write-Progress -Activity 'OpenDeck Music — Публикация в GitHub' -Status $Message -PercentComplete $Percent
    }
}

function Invoke-Native {
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [switch]$AllowFailure,
        [string]$ActivityLabel = ''
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $isRedirected = [Console]::IsOutputRedirected
    $resolvedExe = $FilePath
    $cmdInfo = Get-Command $FilePath -ErrorAction SilentlyContinue
    if ($cmdInfo) { $resolvedExe = $cmdInfo.Source }

    $quotedArgs = ($Arguments | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' '

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $resolvedExe
    $psi.Arguments = $quotedArgs
    $psi.WorkingDirectory = (Get-Location).Path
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
        if ($null -ne $e.Data) {
            $Event.MessageData.Queue.Enqueue($e.Data)
            if (-not [string]::IsNullOrWhiteSpace($e.Data)) {
                $Event.MessageData.Last.Value = $e.Data.Trim()
            }
        }
    }

    $stateObj = [PSCustomObject]@{ Queue = $outputLines; Last = $lastLineRef }
    $outSub = Register-ObjectEvent -InputObject $proc -EventName OutputDataReceived -Action $onData -MessageData $stateObj
    $errSub = Register-ObjectEvent -InputObject $proc -EventName ErrorDataReceived -Action $onData -MessageData $stateObj

    $label = if ($ActivityLabel) { $ActivityLabel } else { "$FilePath $($Arguments -join ' ')" }
    if ($label.Length -gt 48) { $label = $label.Substring(0, 45) + '...' }

    try {
        [void]$proc.Start()
        $proc.BeginOutputReadLine()
        $proc.BeginErrorReadLine()

        $frames = @('|', '/', '-', '\')
        $frameIdx = 0
        $showedSpinner = $false
        $lastHeartbeat = -1

        while (-not $proc.HasExited) {
            $el = Format-Elapsed $sw.Elapsed
            if (-not $isRedirected -and $sw.ElapsedMilliseconds -ge 350) {
                $showedSpinner = $true
                $spin = $frames[$frameIdx % $frames.Length]
                $frameIdx++
                $detail = $lastLineRef.Value
                if ($detail.Length -gt 45) { $detail = $detail.Substring(0, 42) + '...' }
                $statusLine = "  [$el] [$spin] $label"
                if ($detail) { $statusLine += "  |  $detail" }
                $maxWidth = 112
                try { $maxWidth = [Math]::Max(60, [Console]::WindowWidth - 2) } catch {}
                if ($statusLine.Length -gt $maxWidth) { $statusLine = $statusLine.Substring(0, $maxWidth) }
                Write-Host ("`r" + $statusLine.PadRight($maxWidth)) -NoNewline -ForegroundColor DarkCyan
            } elseif ($isRedirected) {
                $sec = [int]$sw.Elapsed.TotalSeconds
                if ($sec -ge 10 -and ($sec % 10 -eq 0) -and $sec -ne $lastHeartbeat) {
                    $lastHeartbeat = $sec
                    Write-Host "  ... [$el] $label" -ForegroundColor DarkGray
                }
            }
            Start-Sleep -Milliseconds 140
        }
        $proc.WaitForExit()
    } finally {
        Unregister-Event -SourceIdentifier $outSub.Name -ErrorAction SilentlyContinue
        Unregister-Event -SourceIdentifier $errSub.Name -ErrorAction SilentlyContinue
        Remove-Job -Id $outSub.Id -Force -ErrorAction SilentlyContinue
        Remove-Job -Id $errSub.Id -Force -ErrorAction SilentlyContinue
    }

    if ($showedSpinner) {
        $clearWidth = 112
        try { $clearWidth = [Math]::Max(60, [Console]::WindowWidth - 2) } catch {}
        Write-Host ("`r" + (' ' * $clearWidth) + "`r") -NoNewline
    }

    $lines = $outputLines.ToArray()
    $code = $proc.ExitCode
    foreach ($text in $lines) {
        Add-Content -Path $logFile -Value $text -Encoding UTF8
        if (-not $AllowFailure -and -not [string]::IsNullOrWhiteSpace($text)) {
            Write-Host "  $text"
        }
    }
    if (-not $AllowFailure -and $code -ne 0) {
        throw "Command failed (exit $code): $FilePath $($Arguments -join ' ')"
    }
    return [PSCustomObject]@{
        ExitCode = $code
        Output   = ($lines -join "`n")
    }
}

function Get-CurrentVersionInfo {
    $pubspec = Join-Path $repoRoot 'pubspec.yaml'
    $m = Select-String -Path $pubspec -Pattern '^\s*version:\s*(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?' | Select-Object -First 1
    if ($m) {
        return [PSCustomObject]@{
            Major = [int]$m.Matches[0].Groups[1].Value
            Minor = [int]$m.Matches[0].Groups[2].Value
            Patch = [int]$m.Matches[0].Groups[3].Value
            Build = if ($m.Matches[0].Groups[4].Success) { [int]$m.Matches[0].Groups[4].Value } else { 1 }
        }
    }
    return [PSCustomObject]@{ Major = 1; Minor = 5; Patch = 0; Build = 15 }
}

function Set-ProjectVersion {
    param([int]$Major, [int]$Minor, [int]$Patch, [int]$Build)
    $semver = "$Major.$Minor.$Patch"
    if ($DryRun) {
        Write-Step "[DryRun] Would bump version -> $semver+$Build" 'Yellow'
        return
    }
    Write-Step "Updating project version -> $semver+$Build..." 'Yellow'

    $pubspec = Join-Path $repoRoot 'pubspec.yaml'
    $pubText = [System.IO.File]::ReadAllText($pubspec, [System.Text.Encoding]::UTF8)
    $pubText = [regex]::Replace($pubText, '(?m)^version:\s*[^\r\n]+', "version: $semver+$Build", 1)
    [System.IO.File]::WriteAllText($pubspec, $pubText, (New-Object System.Text.UTF8Encoding($false)))

    $checker = Join-Path $repoRoot 'lib\core\update\update_checker.dart'
    if (Test-Path $checker) {
        $chkText = [System.IO.File]::ReadAllText($checker, [System.Text.Encoding]::UTF8)
        $replacement = "static const currentAppVersion = AppVersion(`n    major: $Major,`n    minor: $Minor,`n    patch: $Patch,`n    buildNumber: $Build,`n  );"
        $chkText = [regex]::Replace($chkText, 'static const currentAppVersion = AppVersion\([\s\S]*?\);', $replacement, 1)
        [System.IO.File]::WriteAllText($checker, $chkText, (New-Object System.Text.UTF8Encoding($false)))
    }

    $helper = Join-Path $repoRoot 'Release\installers\install_helper.ps1'
    if (Test-Path $helper) {
        $hText = [System.IO.File]::ReadAllText($helper, [System.Text.Encoding]::UTF8)
        $hText = [regex]::Replace($hText, "\`$appVersion\s*=\s*'[^']+'", "`$appVersion = '$semver'", 1)
        [System.IO.File]::WriteAllText($helper, $hText, (New-Object System.Text.UTF8Encoding($true)))
    }
}

if (-not (Test-Path $configPath)) {
    throw "Config file not found: $configPath"
}

$config = Get-Content -Path $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$owner = $config.owner
$repo = $config.repo
$visibility = if ($config.visibility) { $config.visibility } else { 'public' }
$branch = if ($config.branch) { $config.branch } else { 'main' }
$description = $config.description
$slug = "$owner/$repo"
$remoteUrl = "https://github.com/$slug.git"

$curVer = Get-CurrentVersionInfo
$curSemver = "$($curVer.Major).$($curVer.Minor).$($curVer.Patch)"
$nextPatch = "$($curVer.Major).$($curVer.Minor).$($curVer.Patch + 1)"
$nextMinor = "$($curVer.Major).$($curVer.Minor + 1).0"
$nextMajor = "$($curVer.Major + 1).0.0"

if ($Interactive) {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host "  OpenDeck Music -> GitHub (текущая версия: v$curSemver+$($curVer.Build))" -ForegroundColor White
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host '  [1] Только отправить код в main (без релиза)'
    Write-Host "  [2] Мини-обновление / Patch  (v$curSemver -> v$nextPatch) + GitHub Release" -ForegroundColor Green
    Write-Host "  [3] Минорный релиз / Minor   (v$curSemver -> v$nextMinor) + GitHub Release" -ForegroundColor Yellow
    Write-Host "  [4] Крупный релиз / Major    (v$curSemver -> v$nextMajor) + GitHub Release" -ForegroundColor Magenta
    Write-Host "  [5] Пре-релиз / Бета         (v$nextPatch-beta.1) + GitHub Pre-release" -ForegroundColor DarkCyan
    Write-Host '  [6] Указать версию/тег вручную + GitHub Release'
    Write-Host ''
    $choice = Read-Host 'Выберите режим [1-6] (по умолчанию 1)'
    switch ($choice.Trim()) {
        '2' { $ReleaseType = 'mini';  $PublishRelease = $true }
        '3' { $ReleaseType = 'minor'; $PublishRelease = $true }
        '4' { $ReleaseType = 'major'; $PublishRelease = $true }
        '5' { $ReleaseType = 'beta';  $PublishRelease = $true; $PreRelease = $true }
        '6' {
            $ReleaseType = 'custom'
            $PublishRelease = $true
            $ReleaseTag = Read-Host "Введите тег релиза (например v$nextPatch)"
            $isPre = Read-Host 'Пометить как Pre-release (бета)? (y/N)'
            if ($isPre -match '^[yYдД]') { $PreRelease = $true }
        }
        default { $ReleaseType = 'code'; $PublishRelease = $false }
    }

    if ($PublishRelease) {
        $ansWin = Read-Host 'Пересобрать локальный Windows Portable ZIP? (Y/n)'
        if ([string]::IsNullOrWhiteSpace($ansWin) -or $ansWin -match '^[yYдД]') {
            $RebuildZip = $true
        }
        $ansAnd = Read-Host 'Попробовать собрать Android APK локально на этом ПК? (y/N)'
        if ($ansAnd -match '^[yYдД]') {
            $BuildAndroidLocal = $true
        }
        $ansCloud = Read-Host 'Запустить авто-сборку Android / Linux / macOS / iOS в GitHub Actions и прикрепить к релизу? (Y/n)'
        if ([string]::IsNullOrWhiteSpace($ansCloud) -or $ansCloud -match '^[yYдД]') {
            $BuildAllCloud = $true
        }
        if ([string]::IsNullOrWhiteSpace($ReleaseNotes)) {
            $ReleaseNotes = Read-Host 'Краткое описание изменений (Enter — авто)'
        }
    }
    if ([string]::IsNullOrWhiteSpace($CommitMessage)) {
        $CommitMessage = Read-Host 'Сообщение коммита (Enter — авто)'
    }
}

$targetSemver = $curSemver
if ($ReleaseType -eq 'mini') {
    $newMaj = $curVer.Major; $newMin = $curVer.Minor; $newPat = $curVer.Patch + 1; $newBld = $curVer.Build + 1
    Set-ProjectVersion -Major $newMaj -Minor $newMin -Patch $newPat -Build $newBld
    $targetSemver = "$newMaj.$newMin.$newPat"
    if ([string]::IsNullOrWhiteSpace($ReleaseTag)) { $ReleaseTag = "v$targetSemver" }
    if ([string]::IsNullOrWhiteSpace($CommitMessage)) { $CommitMessage = "Mini-update v$targetSemver" }
} elseif ($ReleaseType -eq 'minor') {
    $newMaj = $curVer.Major; $newMin = $curVer.Minor + 1; $newPat = 0; $newBld = $curVer.Build + 1
    Set-ProjectVersion -Major $newMaj -Minor $newMin -Patch $newPat -Build $newBld
    $targetSemver = "$newMaj.$newMin.$newPat"
    if ([string]::IsNullOrWhiteSpace($ReleaseTag)) { $ReleaseTag = "v$targetSemver" }
    if ([string]::IsNullOrWhiteSpace($CommitMessage)) { $CommitMessage = "Release v$targetSemver" }
} elseif ($ReleaseType -eq 'major') {
    $newMaj = $curVer.Major + 1; $newMin = 0; $newPat = 0; $newBld = $curVer.Build + 1
    Set-ProjectVersion -Major $newMaj -Minor $newMin -Patch $newPat -Build $newBld
    $targetSemver = "$newMaj.$newMin.$newPat"
    if ([string]::IsNullOrWhiteSpace($ReleaseTag)) { $ReleaseTag = "v$targetSemver" }
    if ([string]::IsNullOrWhiteSpace($CommitMessage)) { $CommitMessage = "Major Release v$targetSemver" }
} elseif ($ReleaseType -eq 'beta') {
    $newMaj = $curVer.Major; $newMin = $curVer.Minor; $newPat = $curVer.Patch + 1; $newBld = $curVer.Build + 1
    Set-ProjectVersion -Major $newMaj -Minor $newMin -Patch $newPat -Build $newBld
    $targetSemver = "$newMaj.$newMin.$newPat"
    $PreRelease = $true
    if ([string]::IsNullOrWhiteSpace($ReleaseTag)) { $ReleaseTag = "v$targetSemver-beta.1" }
    if ([string]::IsNullOrWhiteSpace($CommitMessage)) { $CommitMessage = "Pre-release $ReleaseTag" }
} elseif ($ReleaseType -eq 'custom' -and -not [string]::IsNullOrWhiteSpace($ReleaseTag)) {
    $cleanVer = $ReleaseTag.Trim().TrimStart('v', 'V').Split('-')[0]
    $parts = $cleanVer.Split('.')
    if ($parts.Length -eq 3 -and ($parts[0] -match '^\d+$') -and ($parts[1] -match '^\d+$') -and ($parts[2] -match '^\d+$')) {
        Set-ProjectVersion -Major ([int]$parts[0]) -Minor ([int]$parts[1]) -Patch ([int]$parts[2]) -Build ($curVer.Build + 1)
        $targetSemver = $cleanVer
    }
}

$env:PATH = "C:\Users\root\.cargo\bin;C:\Users\root\flutter\bin;$env:PATH"

if ($RebuildZip -and -not $DryRun) {
    Write-Step "Rebuilding Windows Release ZIP for v$targetSemver..." 'Cyan'
    $global:LASTEXITCODE = 0
    & (Join-Path $repoRoot 'Release\installers\Rebuild_Release_Folder.ps1')
    if ($LASTEXITCODE -ne 0) { throw "Release ZIP rebuild failed!" }
}

$localAndroidApk = $null
if ($BuildAndroidLocal -and -not $DryRun) {
    Write-Step "Building Android APK locally..." 'Cyan' 20
    try {
        & (Join-Path $repoRoot 'android\build_android.ps1')
        $candidateApk = Join-Path $repoRoot "Release\android\OpenDeckMusic-$targetSemver-Android.apk"
        if (Test-Path $candidateApk) {
            $localAndroidApk = $candidateApk
            Write-Step "Local Android APK ready: $localAndroidApk" 'Green'
        } else {
            Write-Step "Local Android APK build skipped/failed — GitHub Actions will build Android automatically." 'Yellow'
        }
    } catch {
        Write-Step "Local Android APK build failed ($($_.Exception.Message)) — GitHub Actions will build Android automatically." 'Yellow'
    }
}

Write-Step "OpenDeck Music -> GitHub Push Tool" 'Green'
Write-Step "Repository: $slug ($visibility, branch: $branch)"
Write-Step "Log file:   $logFile"

Push-Location $repoRoot
try {
    Write-Step "[1/6] Checking git and GitHub CLI (gh) authentication..."
    $null = Invoke-Native -FilePath 'git' -Arguments @('--version')
    $auth = Invoke-Native -FilePath 'gh' -Arguments @('auth', 'status') -AllowFailure
    if ($auth.ExitCode -ne 0) {
        Write-Step "GitHub CLI is not logged in. Run: gh auth login" 'Yellow'
        throw "GitHub authentication required before pushing."
    }
    Write-Step "GitHub CLI auth OK." 'Green'

    if ($RunChecks -or $config.runChecksBeforePush) {
        Write-Step "[2/6] Running flutter analyze before push..."
        $flutterCmd = 'flutter'
        if (-not (Get-Command $flutterCmd -ErrorAction SilentlyContinue)) {
            $flutterCmd = 'C:\Users\root\flutter\bin\flutter.bat'
        }
        $null = Invoke-Native -FilePath $flutterCmd -Arguments @('analyze')
    } else {
        Write-Step "[2/6] Skipping pre-push flutter analyze (enable via -RunChecks or push_config.json)." 'DarkGray'
    }

    Write-Step "[3/6] Preparing local git repository..."
    $gitDir = Join-Path $repoRoot '.git'
    if (-not (Test-Path $gitDir)) {
        if (-not $DryRun) {
            $null = Invoke-Native -FilePath 'git' -Arguments @('init', '-b', $branch)
        }
    } elseif (-not $DryRun) {
        $currentBranchRes = Invoke-Native -FilePath 'git' -Arguments @('rev-parse', '--abbrev-ref', 'HEAD') -AllowFailure
        $currentBranch = $currentBranchRes.Output.Trim()
        if ($currentBranch -and $currentBranch -ne 'HEAD' -and $currentBranch -ne $branch) {
            $null = Invoke-Native -FilePath 'git' -Arguments @('branch', '-M', $branch)
        }
    }

    Write-Step "[4/6] Running safety scan (secrets & large files > 50 MB)..."
    $blockedPatterns = @(
        '^\.env($|\.)',
        '(^|/)music_backup_.*\.zip$',
        '(^|/)opendeck_logs_.*\.log$',
        '(^|/)native/rust_audio_engine/target/',
        '(^|/)Release/',
        '(^|/)build/'
    )

    $candidatePaths = @()
    if (Test-Path $gitDir) {
        $statusFiles = Invoke-Native -FilePath 'git' -Arguments @('status', '--porcelain', '-uall') -AllowFailure
        foreach ($line in ($statusFiles.Output -split "`r?`n")) {
            if ($line.Length -ge 4) {
                $relPath = $line.Substring(3).Trim().Trim('"')
                if ($relPath -like '* -> *') {
                    $relPath = ($relPath -split ' -> ')[-1].Trim('"')
                }
                if ($relPath) { $candidatePaths += $relPath }
            }
        }
    }

    $unsafeFiles = @()
    $largeFiles = @()
    foreach ($rel in $candidatePaths) {
        $norm = $rel.Replace('\', '/')
        foreach ($pat in $blockedPatterns) {
            if ($norm -match $pat) { $unsafeFiles += $norm }
        }
        $absPath = Join-Path $repoRoot ($norm.Replace('/', '\'))
        if (Test-Path $absPath -PathType Leaf) {
            $sizeMb = [Math]::Round((Get-Item $absPath).Length / 1MB, 2)
            if ($sizeMb -gt 50) { $largeFiles += "$norm (${sizeMb} MB)" }
        }
    }

    if ($unsafeFiles.Count -gt 0) {
        throw "Blocked unsafe/ignored path detected: $($unsafeFiles -join ', ')"
    }
    if ($largeFiles.Count -gt 0) {
        throw "Blocked file(s) larger than 50 MB: $($largeFiles -join ', ')"
    }
    Write-Step "Safety scan passed (files checked: $($candidatePaths.Count), 0 secrets/oversized files)." 'Green'

    Write-Step "[5/6] Checking GitHub repository $slug..."
    $repoCheck = Invoke-Native -FilePath 'gh' -Arguments @('repo', 'view', $slug, '--json', 'url,visibility') -AllowFailure
    $repoExists = ($repoCheck.ExitCode -eq 0)

    if ($DryRun) {
        Write-Step "[DryRun] Mode: $ReleaseType, Tag: $ReleaseTag, PreRelease: $PreRelease, CloudAllPlatforms: $BuildAllCloud" 'Yellow'
        Write-Step "Dry-run completed successfully! No changes were pushed." 'Green'
        return
    }

    if (-not $repoExists) {
        Write-Step "Creating PUBLIC GitHub repository: $slug..." 'Yellow'
        $createArgs = @('repo', 'create', $slug, "--$visibility")
        if ($description) { $createArgs += @('--description', $description) }
        $null = Invoke-Native -FilePath 'gh' -Arguments $createArgs
    }

    $originCheck = Invoke-Native -FilePath 'git' -Arguments @('remote', 'get-url', 'origin') -AllowFailure
    if ($originCheck.ExitCode -ne 0) {
        $null = Invoke-Native -FilePath 'git' -Arguments @('remote', 'add', 'origin', $remoteUrl)
    } elseif ($originCheck.Output.Trim() -ne $remoteUrl) {
        $null = Invoke-Native -FilePath 'git' -Arguments @('remote', 'set-url', 'origin', $remoteUrl)
    }

    Write-Step "[6/6] Staging, committing, and pushing to origin/$branch..."
    $null = Invoke-Native -FilePath 'gh' -Arguments @('auth', 'setup-git') -AllowFailure
    $null = Invoke-Native -FilePath 'git' -Arguments @('add', '-A')
    $stagedDiff = Invoke-Native -FilePath 'git' -Arguments @('diff', '--cached', '--stat') -AllowFailure

    if ([string]::IsNullOrWhiteSpace($stagedDiff.Output)) {
        Write-Step "No new file changes to commit." 'Yellow'
    } else {
        if ([string]::IsNullOrWhiteSpace($CommitMessage)) {
            $CommitMessage = "Update OpenDeck Music ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))"
        }
        $null = Invoke-Native -FilePath 'git' -Arguments @('commit', '-m', $CommitMessage)
    }

    $null = Invoke-Native -FilePath 'git' -Arguments @('push', '-u', 'origin', $branch)
    Write-Step "Successfully pushed to https://github.com/$slug !" 'Green'

    if ($PublishRelease) {
        $latestVer = Get-CurrentVersionInfo
        $appVersion = "$($latestVer.Major).$($latestVer.Minor).$($latestVer.Patch)"
        if ([string]::IsNullOrWhiteSpace($ReleaseTag)) {
            $ReleaseTag = "v$appVersion"
        }

        $uploadFiles = @()
        $zipFile = Join-Path $repoRoot "Release\installers\OpenDeckMusic-$appVersion-Windows-x64-Portable.zip"
        if (-not (Test-Path $zipFile)) {
            $anyZip = Get-ChildItem -Path (Join-Path $repoRoot 'Release\installers') -Filter 'OpenDeckMusic-*-Windows-x64-Portable.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($anyZip) { $zipFile = $anyZip.FullName }
        }
        if (Test-Path $zipFile) { $uploadFiles += $zipFile }
        if ($localAndroidApk -and (Test-Path $localAndroidApk)) { $uploadFiles += $localAndroidApk }

        $kindLabel = switch ($ReleaseType) {
            'mini'  { 'Мини-обновление' }
            'minor' { 'Обновление' }
            'major' { 'Крупный релиз' }
            'beta'  { 'Бета-версия (Pre-release)' }
            default { 'Релиз' }
        }
        $notesText = if (-not [string]::IsNullOrWhiteSpace($ReleaseNotes)) {
            $ReleaseNotes
        } else {
            "OpenDeck Music $ReleaseTag ($kindLabel) — мультиплатформенный релиз (Windows, Android, Linux, macOS, iOS)."
        }

        # Push Git tag so GitHub Actions automatically builds Android, Linux, macOS, iOS & Windows and attaches them!
        if ($BuildAllCloud) {
            Write-Step "Creating & pushing Git tag $ReleaseTag to trigger GitHub Actions (Windows + Android + Linux + macOS + iOS)..." 'Cyan'
            $null = Invoke-Native -FilePath 'git' -Arguments @('tag', '-f', $ReleaseTag)
            $null = Invoke-Native -FilePath 'git' -Arguments @('push', 'origin', $ReleaseTag, '--force')
        }

        Write-Step "Publishing GitHub Release $ReleaseTag ($kindLabel)..." 'Cyan'
        $relCheck = Invoke-Native -FilePath 'gh' -Arguments @('release', 'view', $ReleaseTag, '--repo', $slug) -AllowFailure
        if ($relCheck.ExitCode -eq 0) {
            if ($uploadFiles.Count -gt 0) {
                $upArgs = @('release', 'upload', $ReleaseTag) + $uploadFiles + @('--repo', $slug, '--clobber')
                $null = Invoke-Native -FilePath 'gh' -Arguments $upArgs
            }
            if (-not [string]::IsNullOrWhiteSpace($ReleaseNotes)) {
                $null = Invoke-Native -FilePath 'gh' -Arguments @('release', 'edit', $ReleaseTag, '--repo', $slug, '--notes', $notesText)
            }
        } else {
            $ghArgs = @('release', 'create', $ReleaseTag) + $uploadFiles + @(
                '--repo', $slug,
                '--title', "OpenDeck Music $ReleaseTag ($kindLabel)",
                '--notes', $notesText
            )
            if ($PreRelease) { $ghArgs += '--prerelease' }
            $null = Invoke-Native -FilePath 'gh' -Arguments $ghArgs
        }

        Write-Step "Release published: https://github.com/$slug/releases/tag/$ReleaseTag" 'Green'
        if ($BuildAllCloud) {
            Write-Step "GitHub Actions запущен для сборки Android APK, Linux tar.gz, macOS ZIP и iOS IPA:" 'Yellow'
            Write-Step "  https://github.com/$slug/actions" 'Yellow'
            Write-Step "Все готовые файлы автоматически добавятся в релиз $ReleaseTag через несколько минут!" 'Green'
        }
    }
    if (-not [Console]::IsOutputRedirected) {
        Write-Progress -Activity 'OpenDeck Music — Публикация в GitHub' -Completed
    }
    $totalStopwatch.Stop()
    Write-Step "Готово за $(Format-Elapsed $totalStopwatch.Elapsed)!" 'Green'
} finally {
    Pop-Location
}