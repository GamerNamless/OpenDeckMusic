param(
    [string]$Tag = '',
    [string]$CommitMessage = '',
    [string]$ReleaseNotes = '',
    [switch]$BumpMini,
    [switch]$BumpMinor,
    [switch]$Watch,
    [switch]$DownloadArtifacts,
    [switch]$SkipAnalyze,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$pushDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $pushDir
$configPath = Join-Path $pushDir 'push_config.json'
$logsDir = Join-Path $pushDir 'logs'
if (-not (Test-Path $logsDir)) {
    New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
}
$stamp = (Get-Date).ToString('yyyyMMdd_HHmmss')
$logFile = Join-Path $logsDir "cloud_build_$stamp.log"

function Write-Log {
    param([string]$Message, [string]$Color = 'Cyan')
    $line = "[$(Get-Date -Format 'HH:mm:ss')] $Message"
    Write-Host $line -ForegroundColor $Color
    Add-Content -Path $logFile -Value $line -Encoding UTF8
}

if (-not (Test-Path $configPath)) {
    throw "Не найден конфиг: $configPath"
}

$config = Get-Content -Path $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$owner = $config.owner
$repo = $config.repo
$branch = if ($config.branch) { $config.branch } else { 'main' }
$slug = "$owner/$repo"

$env:PATH = "C:\Users\root\.cargo\bin;C:\Users\root\flutter\bin;$env:PATH"

Push-Location $repoRoot
try {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host "  OpenDeck Music -> Облачная сборка GitHub Actions ($slug)" -ForegroundColor White
    Write-Host '  Платформы: Windows, Android APK, Linux, macOS, iOS' -ForegroundColor DarkCyan
    Write-Host '============================================================' -ForegroundColor Cyan

    Write-Log '[1/5] Проверка git и GitHub CLI (gh)...'
    $null = & git --version
    if ($LASTEXITCODE -ne 0) { throw 'git не найден в PATH.' }
    $null = & gh auth status 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'GitHub CLI не авторизован. Выполните: gh auth login' }

    if (-not $SkipAnalyze) {
        Write-Log '[2/5] Проверка кода (flutter analyze)...'
        $flutterCmd = 'flutter.bat'
        if (-not (Get-Command $flutterCmd -ErrorAction SilentlyContinue)) {
            $flutterCmd = 'C:\Users\root\flutter\bin\flutter.bat'
        }
        & $flutterCmd analyze
        if ($LASTEXITCODE -ne 0) { throw 'flutter analyze завершился с ошибкой.' }
    } else {
        Write-Log '[2/5] Локальный flutter analyze пропущен (-SkipAnalyze).' 'DarkGray'
    }

    # Optional version bump before tagging
    if ($BumpMini -or $BumpMinor) {
        $pubspec = Join-Path $repoRoot 'pubspec.yaml'
        $m = Select-String -Path $pubspec -Pattern '^\s*version:\s*(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?' | Select-Object -First 1
        if ($m) {
            $maj = [int]$m.Matches[0].Groups[1].Value
            $min = [int]$m.Matches[0].Groups[2].Value
            $pat = [int]$m.Matches[0].Groups[3].Value
            $bld = if ($m.Matches[0].Groups[4].Success) { [int]$m.Matches[0].Groups[4].Value } else { 1 }
            if ($BumpMinor) {
                $min += 1
                $pat = 0
            } else {
                $pat += 1
            }
            $bld += 1
            $newSemver = "$maj.$min.$pat"
            if (-not $DryRun) {
                Write-Log "Поднятие версии -> $newSemver+$bld..." 'Yellow'
                $pubText = [System.IO.File]::ReadAllText($pubspec, [System.Text.Encoding]::UTF8)
                $pubText = [regex]::Replace($pubText, '(?m)^version:\s*[^\r\n]+', "version: $newSemver+$bld", 1)
                [System.IO.File]::WriteAllText($pubspec, $pubText, (New-Object System.Text.UTF8Encoding($false)))

                $checker = Join-Path $repoRoot 'lib\core\update\update_checker.dart'
                if (Test-Path $checker) {
                    $chkText = [System.IO.File]::ReadAllText($checker, [System.Text.Encoding]::UTF8)
                    $replacement = "static const currentAppVersion = AppVersion(`n    major: $maj,`n    minor: $min,`n    patch: $pat,`n    buildNumber: $bld,`n  );"
                    $chkText = [regex]::Replace($chkText, 'static const currentAppVersion = AppVersion\([\s\S]*?\);', $replacement, 1)
                    [System.IO.File]::WriteAllText($checker, $chkText, (New-Object System.Text.UTF8Encoding($false)))
                }

                $helper = Join-Path $repoRoot 'Release\installers\install_helper.ps1'
                if (Test-Path $helper) {
                    $hText = [System.IO.File]::ReadAllText($helper, [System.Text.Encoding]::UTF8)
                    $hText = [regex]::Replace($hText, "\`$appVersion\s*=\s*'[^']+'", "`$appVersion = '$newSemver'", 1)
                    [System.IO.File]::WriteAllText($helper, $hText, (New-Object System.Text.UTF8Encoding($true)))
                }
            } else {
                Write-Log "[DryRun] Поднял бы версию -> $newSemver+$bld" 'Yellow'
            }
        }
    }

    $pubspecPath = Join-Path $repoRoot 'pubspec.yaml'
    $verMatch = Select-String -Path $pubspecPath -Pattern '^\s*version:\s*(\d+\.\d+\.\d+)' | Select-Object -First 1
    $currentSemver = if ($verMatch) { $verMatch.Matches[0].Groups[1].Value } else { '1.0.0' }
    if ([string]::IsNullOrWhiteSpace($Tag)) {
        $Tag = "v$currentSemver"
    }
    if (-not $Tag.StartsWith('v')) {
        $Tag = "v$Tag"
    }

    Write-Log "[3/5] Отправка актуального кода в origin/$branch..."
    if (-not $DryRun) {
        $null = & gh auth setup-git 2>&1
        $status = (& git status --porcelain) | Out-String
        if (-not [string]::IsNullOrWhiteSpace($status)) {
            if ([string]::IsNullOrWhiteSpace($CommitMessage)) {
                $CommitMessage = "Cloud build $Tag ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))"
            }
            & git add -A
            if ($LASTEXITCODE -ne 0) { throw 'git add завершился с ошибкой.' }
            & git commit -m $CommitMessage
            if ($LASTEXITCODE -ne 0) { throw 'git commit завершился с ошибкой.' }
        } else {
            Write-Log 'Локальных незакоммиченных изменений нет — используем текущий HEAD.' 'DarkGray'
        }
        & git push origin $branch
        if ($LASTEXITCODE -ne 0) { throw "git push origin $branch завершился с ошибкой." }
    } else {
        Write-Log "[DryRun] Отправил бы ветку $branch и тег $Tag в $slug" 'Yellow'
        return
    }

    Write-Log "[4/5] Запуск облачной сборки по тегу $Tag..." 'Cyan'
    & git tag -f $Tag
    if ($LASTEXITCODE -ne 0) { throw "Не удалось создать тег $Tag." }
    & git push origin $Tag --force
    if ($LASTEXITCODE -ne 0) { throw "Не удалось отправить тег $Tag в origin." }

    # Ensure GitHub Release exists so workflow artifacts attach cleanly
    $null = & gh release view $Tag --repo $slug 2>&1
    if ($LASTEXITCODE -ne 0) {
        $notes = if ([string]::IsNullOrWhiteSpace($ReleaseNotes)) {
            "OpenDeck Music $Tag — мультиплатформенная сборка (Windows, Android, Linux, macOS, iOS)."
        } else {
            $ReleaseNotes
        }
        & gh release create $Tag --repo $slug --title "OpenDeck Music $Tag" --notes $notes
        if ($LASTEXITCODE -ne 0) {
            Write-Log "Предупреждение: не удалось заранее создать релиз $Tag — его создаст GitHub Actions." 'Yellow'
        }
    }

    Write-Log '[5/5] Поиск запущенного GitHub Actions workflow...' 'Cyan'
    $runId = $null
    for ($attempt = 0; $attempt -lt 10; $attempt++) {
        Start-Sleep -Seconds 3
        $json = & gh run list --repo $slug --workflow release.yml --limit 5 --json databaseId,headBranch,status,url 2>$null
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($json)) {
            $runs = $json | ConvertFrom-Json
            $match = $runs | Where-Object { $_.headBranch -eq $Tag } | Select-Object -First 1
            if ($match) {
                $runId = $match.databaseId
                Write-Log "Сборка запущена! Run ID: $runId" 'Green'
                Write-Log "Actions: $($match.url)" 'Yellow'
                break
            }
        }
    }

    Write-Log "Релиз: https://github.com/$slug/releases/tag/$Tag" 'Green'

    if ($Watch -and $runId) {
        Write-Log 'Отслеживание прогресса сборки (можно закрыть окно — в облаке сборка продолжится)...' 'Cyan'
        & gh run watch $runId --repo $slug --exit-status
        if ($LASTEXITCODE -ne 0) {
            throw "Облачная сборка #$runId завершилась с ошибкой. Подробности: https://github.com/$slug/actions/runs/$runId"
        }
        Write-Log "Все платформы собраны и добавлены в релиз $Tag!" 'Green'

        if ($DownloadArtifacts) {
            $cloudDir = Join-Path $repoRoot "Release\cloud\$Tag"
            New-Item -ItemType Directory -Path $cloudDir -Force | Out-Null
            Write-Log "Скачивание всех собранных файлов релиза в $cloudDir..." 'Cyan'
            & gh release download $Tag --repo $slug --dir $cloudDir --clobber
            if ($LASTEXITCODE -eq 0) {
                Write-Log "Готово! Файлы сохранены в $cloudDir" 'Green'
            }
        }
    } elseif ($runId) {
        Write-Log "Сборка выполняется в фоне на GitHub. Через ~15-20 минут файлы появятся в релизе $Tag." 'Green'
    } else {
        Write-Log "Тег $Tag отправлен. Проверьте статус на https://github.com/$slug/actions" 'Yellow'
    }
} finally {
    Pop-Location
}
