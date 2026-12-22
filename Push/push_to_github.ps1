param(
    [string]$CommitMessage = '',
    [switch]$PublishRelease,
    [string]$ReleaseTag = '',
    [string]$ReleaseNotes = '',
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

Write-Step "OpenDeck Music -> GitHub Push Tool" 'Green'
Write-Step "Repository: $slug ($visibility, branch: $branch)"
Write-Step "Log file:   $logFile"

Push-Location $repoRoot
try {
    # 1. Verify git and gh CLI availability and login
    Write-Step "[1/6] Checking git and GitHub CLI (gh) authentication..."
    $null = Invoke-Native -FilePath 'git' -Arguments @('--version')
    $auth = Invoke-Native -FilePath 'gh' -Arguments @('auth', 'status') -AllowFailure
    if ($auth.ExitCode -ne 0) {
        Write-Step "GitHub CLI is not logged in. Run: gh auth login" 'Yellow'
        throw "GitHub authentication required before pushing."
    }
    Write-Step "GitHub CLI auth OK." 'Green'

    # 2. Optional flutter analyze + test gate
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

    # 3. Ensure local git repository exists on desired branch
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

    # 4. Security & large-file pre-flight guard (never push secrets or >50MB binaries)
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
        $candidatePaths = Get-ChildItem -Path $repoRoot -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object {
                $_.FullName -notmatch '\\(\.git|\.dart_tool|build|Release|target|\.idea|ephemeral)\\' -and
                $_.FullName -notmatch '\\Push\\logs\\'
            } |
            ForEach-Object { $_.FullName.Substring($repoRoot.Length + 1).Replace('\', '/') }
    }

    $unsafeFiles = @()
    $largeFiles = @()
    foreach ($rel in $candidatePaths) {
        $norm = $rel.Replace('\', '/')
        foreach ($pat in $blockedPatterns) {
            if ($norm -match $pat) {
                $unsafeFiles += $norm
            }
        }
        $absPath = Join-Path $repoRoot ($norm.Replace('/', '\'))
        if (Test-Path $absPath -PathType Leaf) {
            $sizeMb = [Math]::Round((Get-Item $absPath).Length / 1MB, 2)
            if ($sizeMb -gt 50) {
                $largeFiles += "$norm (${sizeMb} MB)"
            }
        }
    }

    if ($unsafeFiles.Count -gt 0) {
        throw "Blocked unsafe/ignored path detected: $($unsafeFiles -join ', ')"
    }
    if ($largeFiles.Count -gt 0) {
        throw "Blocked file(s) larger than 50 MB: $($largeFiles -join ', ')"
    }
    Write-Step "Safety scan passed (files checked: $($candidatePaths.Count), 0 secrets/oversized files)." 'Green'

    # 5. Ensure GitHub public repository exists & remote origin is configured
    Write-Step "[5/6] Checking GitHub repository $slug..."
    $repoCheck = Invoke-Native -FilePath 'gh' -Arguments @('repo', 'view', $slug, '--json', 'url,visibility') -AllowFailure
    $repoExists = ($repoCheck.ExitCode -eq 0)

    if ($DryRun) {
        if ($repoExists) {
            Write-Step "[DryRun] Repository already exists on GitHub: https://github.com/$slug" 'Yellow'
        } else {
            Write-Step "[DryRun] Would create PUBLIC repository on GitHub: https://github.com/$slug" 'Yellow'
        }
        Write-Step "[DryRun] Would stage changes, commit, and push to $remoteUrl ($branch)." 'Yellow'
        Write-Step "Dry-run completed successfully! No changes were pushed." 'Green'
        return
    }

    if (-not $repoExists) {
        Write-Step "Creating PUBLIC GitHub repository: $slug..." 'Yellow'
        $createArgs = @('repo', 'create', $slug, "--$visibility")
        if ($description) {
            $createArgs += @('--description', $description)
        }
        $null = Invoke-Native -FilePath 'gh' -Arguments $createArgs
        Write-Step "Created: https://github.com/$slug" 'Green'
    } else {
        Write-Step "Repository exists: https://github.com/$slug" 'Green'
    }

    $originCheck = Invoke-Native -FilePath 'git' -Arguments @('remote', 'get-url', 'origin') -AllowFailure
    if ($originCheck.ExitCode -ne 0) {
        $null = Invoke-Native -FilePath 'git' -Arguments @('remote', 'add', 'origin', $remoteUrl)
    } elseif ($originCheck.Output.Trim() -ne $remoteUrl) {
        $null = Invoke-Native -FilePath 'git' -Arguments @('remote', 'set-url', 'origin', $remoteUrl)
    }

    # 6. Configure gh git credential helper, stage, commit, and push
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

    # Optional: Publish Windows Portable ZIP to GitHub Releases
    if ($PublishRelease) {
        $appVersion = '1.5.0'
        $pubspecPath = Join-Path $repoRoot 'pubspec.yaml'
        if (Test-Path $pubspecPath) {
            $verMatch = Select-String -Path $pubspecPath -Pattern '^\s*version:\s*([0-9]+\.[0-9]+\.[0-9]+)' | Select-Object -First 1
            if ($verMatch) { $appVersion = $verMatch.Matches[0].Groups[1].Value }
        }
        if ([string]::IsNullOrWhiteSpace($ReleaseTag)) {
            $ReleaseTag = "v$appVersion"
        }
        $zipFile = Join-Path $repoRoot "Release\installers\OpenDeckMusic-$appVersion-Windows-x64-Portable.zip"
        if (-not (Test-Path $zipFile)) {
            throw "Release ZIP not found: $zipFile. Run Release\installers\Rebuild_Release_Folder.ps1 first."
        }
        $notesText = if (-not [string]::IsNullOrWhiteSpace($ReleaseNotes)) {
            $ReleaseNotes
        } else {
            "OpenDeck Music $ReleaseTag Windows x64 Portable Release (Flutter + Pure-Rust DSP)."
        }
        Write-Step "Publishing GitHub Release $ReleaseTag with $zipFile..." 'Cyan'
        $relCheck = Invoke-Native -FilePath 'gh' -Arguments @('release', 'view', $ReleaseTag, '--repo', $slug) -AllowFailure
        if ($relCheck.ExitCode -eq 0) {
            $null = Invoke-Native -FilePath 'gh' -Arguments @('release', 'upload', $ReleaseTag, $zipFile, '--repo', $slug, '--clobber')
            if (-not [string]::IsNullOrWhiteSpace($ReleaseNotes)) {
                $null = Invoke-Native -FilePath 'gh' -Arguments @('release', 'edit', $ReleaseTag, '--repo', $slug, '--notes', $notesText)
            }
        } else {
            $null = Invoke-Native -FilePath 'gh' -Arguments @(
                'release', 'create', $ReleaseTag, $zipFile,
                '--repo', $slug,
                '--title', "OpenDeck Music $ReleaseTag",
                '--notes', $notesText
            )
        }
        Write-Step "Release published: https://github.com/$slug/releases/tag/$ReleaseTag" 'Green'
    }
} finally {
    Pop-Location
}
