param(
    [string]$CommitMessage = '',
    [switch]$PublishRelease,
    [string]$ReleaseTag = '',
    [string]$ReleaseNotes = '',
    [ValidateSet('', 'code', 'mini', 'minor', 'major', 'beta', 'custom')]
    [string]$ReleaseType = '',
    [switch]$PreRelease,
    [switch]$RebuildZip,
    [switch]$Interactive,
    [switch]$DryRun,
    [switch]$RunChecks
)

$ErrorActionPreference = 'Stop'

$pushDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $pushDir
$configPath = Join-Path $pushDir 'push_config.json'
$logsDir = Join-Path $pushDir 'logs'

if (-not (Test-Path $logsDir)) {
    New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
}

$stamp = (Get-Date).ToString('yyyyMMdd_HHmmss')
$logFile = Join-Path $logsDir "push_$stamp.log"

function Write-Step {
    param([string]$Message, [string]$Color = 'Cyan')
    $line = "[$(Get-Date -Format 'HH:mm:ss')] $Message"
    Write-Host $line -ForegroundColor $Color
    Add-Content -Path $logFile -Value $line -Encoding UTF8
}

function Invoke-Native {
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [switch]$AllowFailure
    )
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $FilePath @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($output) {
        foreach ($item in $output) {
            $text = $item.ToString()
            Add-Content -Path $logFile -Value $text -Encoding UTF8
            if (-not $AllowFailure) {
                Write-Host "  $text"
            }
        }
    }
    if (-not $AllowFailure -and $code -ne 0) {
        throw "Command failed (exit $code): $FilePath $($Arguments -join ' ')"
    }
    return [PSCustomObject]@{
        ExitCode = $code
        Output   = ($output | ForEach-Object { $_.ToString() }) -join "`n"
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
    if ($DryRun) { Write-Step "[DryRun] Would bump version -> $semver+$Build" 'Yellow'; return }
    Write-Step "Updating project version -> $semver+$Build..." 'Yellow'

    # 1. pubspec.yaml
    $pubspec = Join-Path $repoRoot 'pubspec.yaml'
    $pubText = Get-Content -Path $pubspec -Raw -Encoding UTF8
    $pubText = [regex]::Replace($pubText, '(?m)^version:\s*[^\r\n]+', "version: $semver+$Build", 1)
    Set-Content -Path $pubspec -Value $pubText -NoNewline -Encoding UTF8

    # 2. lib/core/update/update_checker.dart
    $checker = Join-Path $repoRoot 'lib\core\update\update_checker.dart'
    if (Test-Path $checker) {
        $chkText = Get-Content -Path $checker -Raw -Encoding UTF8
        $replacement = "static const currentAppVersion = AppVersion(`n    major: $Major,`n    minor: $Minor,`n    patch: $Patch,`n    buildNumber: $Build,`n  );"
        $chkText = [regex]::Replace($chkText, 'static const currentAppVersion = AppVersion\([\s\S]*?\);', $replacement, 1)
        Set-Content -Path $checker -Value $chkText -NoNewline -Encoding UTF8
    }

    # 3. Release/installers/install_helper.ps1
    $helper = Join-Path $repoRoot 'Release\installers\install_helper.ps1'
    if (Test-Path $helper) {
        $hText = Get-Content -Path $helper -Raw -Encoding UTF8
        $hText = [regex]::Replace($hText, "\`$appVersion\s*=\s*'[^']+'", "`$appVersion = '$semver'", 1)
        Set-Content -Path $helper -Value $hText -NoNewline -Encoding UTF8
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

# Interactive release-type menu
if ($Interactive) {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host "  OpenDeck Music -> GitHub (текущая версия: v$curSemver+$($curVer.Build))" -ForegroundColor White
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host '  [1] Только отправить код в main (без публикации релиза)'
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
        $ansRebuild = Read-Host 'Пересобрать свежий Windows Release ZIP перед публикацией? (Y/n)'
        if ([string]::IsNullOrWhiteSpace($ansRebuild) -or $ansRebuild -match '^[yYдД]') {
            $RebuildZip = $true
        }
        if ([string]::IsNullOrWhiteSpace($ReleaseNotes)) {
            $ReleaseNotes = Read-Host 'Краткое описание изменений (Enter — авто)'
        }
    }
    if ([string]::IsNullOrWhiteSpace($CommitMessage)) {
        $CommitMessage = Read-Host 'Сообщение коммита (Enter — авто)'
    }
}

# Apply automatic version bump according to ReleaseType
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

if ($RebuildZip -and -not $DryRun) {
    Write-Step "Rebuilding Windows Release ZIP for v$targetSemver..." 'Cyan'
    $env:PATH = "C:\Users\root\.cargo\bin;C:\Users\root\flutter\bin;$env:PATH"
    & (Join-Path $repoRoot 'Release\installers\Rebuild_Release_Folder.ps1')
    if ($LASTEXITCODE -ne 0) { throw "Release ZIP rebuild failed!" }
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
        if ($DryRun) {
            Write-Step "[DryRun] Would run: git init -b $branch" 'Yellow'
        } else {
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

    if (Test-Path $gitDir) {
        $statusFiles = Invoke-Native -FilePath 'git' -Arguments @('status', '--porcelain', '-uall') -AllowFailure
        $candidatePaths = @()
        foreach ($line in ($statusFiles.Output -split "`r?`n")) {
            if ($line.Length -ge 4) {
                $relPath = $line.Substring(3).Trim().Trim('"')
                if ($relPath -like '* -> *') {
                    $relPath = ($relPath -split ' -> ')[-1].Trim('"')
                }
                if ($relPath) { $candidatePaths += $relPath }
            }
        }
    } else {
        $candidatePaths = @()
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
        Write-Step "[DryRun] Mode: $ReleaseType, Tag: $ReleaseTag, PreRelease: $PreRelease" 'Yellow'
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
        $zipFile = Join-Path $repoRoot "Release\installers\OpenDeckMusic-$appVersion-Windows-x64-Portable.zip"
        if (-not (Test-Path $zipFile)) {
            $anyZip = Get-ChildItem -Path (Join-Path $repoRoot 'Release\installers') -Filter 'OpenDeckMusic-*-Windows-x64-Portable.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($anyZip) {
                $zipFile = $anyZip.FullName
            } else {
                throw "Release ZIP not found: $zipFile. Run windows\Build_Windows.bat or Release\installers\Rebuild_Release_Folder.ps1 first."
            }
        }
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
            "OpenDeck Music $ReleaseTag ($kindLabel) — Windows x64 Portable Release (Flutter + Pure-Rust DSP)."
        }

        Write-Step "Publishing GitHub Release $ReleaseTag ($kindLabel) with $zipFile..." 'Cyan'
        $relCheck = Invoke-Native -FilePath 'gh' -Arguments @('release', 'view', $ReleaseTag, '--repo', $slug) -AllowFailure
        if ($relCheck.ExitCode -eq 0) {
            $null = Invoke-Native -FilePath 'gh' -Arguments @('release', 'upload', $ReleaseTag, $zipFile, '--repo', $slug, '--clobber')
            if (-not [string]::IsNullOrWhiteSpace($ReleaseNotes)) {
                $null = Invoke-Native -FilePath 'gh' -Arguments @('release', 'edit', $ReleaseTag, '--repo', $slug, '--notes', $notesText)
            }
        } else {
            $ghArgs = @(
                'release', 'create', $ReleaseTag, $zipFile,
                '--repo', $slug,
                '--title', "OpenDeck Music $ReleaseTag ($kindLabel)",
                '--notes', $notesText
            )
            if ($PreRelease) { $ghArgs += '--prerelease' }
            $null = Invoke-Native -FilePath 'gh' -Arguments $ghArgs
        }
        Write-Step "Release published: https://github.com/$slug/releases/tag/$ReleaseTag" 'Green'
    }
} finally {
    Pop-Location
}
