<#
.SYNOPSIS
  Non-destructively update an existing Hermes Angel USB stick with newer Hermes Light
  binaries, launchers, diagnostics, vault scripts, and pre-staged tools - while strictly
  preserving saved logins (data\hermes-home\), user-device permissions, and reports!
#>
[CmdletBinding()]
param(
    [string]$DriveLetter = "",
    [int]$DiskNumber = -1,
    [switch]$Latest,
    [ValidateSet("", "canary", "stable")]
    [string]$Channel = "",
    [switch]$UpdateVersionsJson,
    [switch]$IncludeRescueOS,
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent

try {
    if (($Channel -or $UpdateVersionsJson) -and -not $Latest) {
        throw "-Channel and -UpdateVersionsJson require -Latest."
    }

    # Auto-detect HERMESANGEL volume if DriveLetter was not passed
    if (-not $DriveLetter) {
        $autoVol = Get-Volume -ErrorAction SilentlyContinue |
            Where-Object { $_.FileSystemLabel -in @("HERMESANGEL", "HERMES_ANGEL") -and $_.DriveLetter } |
            Select-Object -First 1
        if ($autoVol) {
            $DriveLetter = [string]$autoVol.DriveLetter
        } else {
            throw "Could not auto-detect a connected HERMESANGEL USB drive. Plug it in or pass -DriveLetter <X>."
        }
    }

    $drive = $DriveLetter.TrimEnd('\', ':').ToUpperInvariant()
    $usbRoot = "${drive}:\"
    $usbAngel = Join-Path $usbRoot "HermesAngel"

    if (-not (Test-Path -LiteralPath (Join-Path $usbAngel "data\hermes-home"))) {
        throw "Target drive $usbRoot does not look like an initialized Hermes Angel USB (missing $usbAngel\data\hermes-home)."
    }

    # Derive actual DiskNumber from the target drive letter so -IncludeRescueOS never hits the wrong disk!
    if ($DiskNumber -lt 0) {
        $part = Get-Partition -DriveLetter $drive -ErrorAction Stop
        $DiskNumber = $part.DiskNumber
    }

    # Guard against locked executables still running off the USB drive
    $usbPrefix = $usbRoot.ToLowerInvariant()
    $runningFromUsb = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.ToLowerInvariant().StartsWith($usbPrefix) } catch { $false }
    })
    if ($runningFromUsb.Count -gt 0) {
        $names = ($runningFromUsb | Select-Object -ExpandProperty ProcessName -Unique) -join ", "
        throw "Close running Hermes Angel app(s) on $usbRoot first ($names), then re-run this updater."
    }

    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host "  HERMES ANGEL - NON-DESTRUCTIVE USB UPDATER" -ForegroundColor Cyan
    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host "  Target USB:      $usbRoot (Disk $DiskNumber)"
    Write-Host "  Preserved data:  HermesAngel\data\hermes-home\ (logins/vault), reports\, Chromium profiles" -ForegroundColor Green

    # 1. Download verified binaries (pinned versions.json or live --latest)
    $dlArgs = @((Join-Path $root "scripts\download-assets.py"))
    if ($Latest) {
        $dlArgs += "--latest"
        if ($Channel) { $dlArgs += @("--channel", $Channel) }
        if ($UpdateVersionsJson) { $dlArgs += "--update-versions" }
    }
    if ($IncludeRescueOS) {
        $dlArgs += "--with-ubuntu-iso"
    }
    Write-Host "`n[1/3] Downloading & verifying Hermes Light assets..." -ForegroundColor Cyan
    & python @dlArgs
    if ($LASTEXITCODE -ne 0) { throw "download-assets.py failed ($LASTEXITCODE)" }

    $manifestPath = if ($Latest) {
        Join-Path $root "build\resolved-versions.json"
    } else {
        Join-Path $root "versions.json"
    }

    # 2. Build fresh portable stage
    Write-Host "`n[2/3] Staging portable binaries, launchers & pre-staged tools..." -ForegroundColor Cyan
    & python (Join-Path $root "scripts\build-portable.py") --manifest $manifestPath
    if ($LASTEXITCODE -ne 0) { throw "build-portable.py failed ($LASTEXITCODE)" }

    $stage = Join-Path $root "build\portable-stage"
    $stageAngel = Join-Path $stage "HermesAngel"

    function Sync-Mirror([string]$srcDir, [string]$dstDir) {
        New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
        & robocopy $srcDir $dstDir /MIR /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy failed ($LASTEXITCODE): $srcDir -> $dstDir" }
    }

    # 3. Sync ONLY code/binaries/tools onto USB - NEVER touch data\hermes-home\, reports\, or user settings!
    Write-Host "`n[3/3] Syncing updated files onto $usbRoot (preserving logins & settings)..." -ForegroundColor Cyan

    foreach ($rootLauncher in @("Hermes-Angel-Windows.bat", "Hermes-Angel-macOS.command", "Hermes-Angel-Linux.sh")) {
        Copy-Item -Force (Join-Path $stage $rootLauncher) (Join-Path $usbRoot $rootLauncher)
    }
    foreach ($topFile in @("launch-win.ps1", "manifest.json", "README.md")) {
        Copy-Item -Force (Join-Path $stageAngel $topFile) (Join-Path $usbAngel $topFile)
    }

    foreach ($dir in @("bin", "tools", "diagnostics", "skills", "Advanced", "vault")) {
        Write-Host "  -> Mirroring HermesAngel\$dir ..."
        Sync-Mirror (Join-Path $stageAngel $dir) (Join-Path $usbAngel $dir)
    }

    foreach ($plat in @("win-x64", "win-arm64", "linux-x64", "linux-arm64", "mac-arm64")) {
        $srcUD = Join-Path $stageAngel "data\user-data\$plat"
        $dstUD = Join-Path $usbAngel "data\user-data\$plat"
        New-Item -ItemType Directory -Force -Path $dstUD | Out-Null

        $srcLT = Join-Path $srcUD "light-tools"
        if (Test-Path -LiteralPath $srcLT) {
            Write-Host "  -> Syncing pre-staged light-tools ($plat) ..."
            Sync-Mirror $srcLT (Join-Path $dstUD "light-tools")
        }
        $srcRG = Join-Path $srcUD "light-ripgrep"
        if (Test-Path -LiteralPath $srcRG) {
            Write-Host "  -> Syncing pre-staged light-ripgrep ($plat) ..."
            Sync-Mirror $srcRG (Join-Path $dstUD "light-ripgrep")
        }
        $dstPolicy = Join-Path $dstUD "secure-token-storage.json"
        if (-not (Test-Path -LiteralPath $dstPolicy) -and (Test-Path -LiteralPath (Join-Path $srcUD "secure-token-storage.json"))) {
            Copy-Item (Join-Path $srcUD "secure-token-storage.json") $dstPolicy
        }
    }

    $m = Get-Content (Join-Path $usbAngel "manifest.json") -Raw | ConvertFrom-Json
    Write-Host "`n[OK] Portable USB ($usbRoot) updated cleanly to Hermes Light $($m.tag)!" -ForegroundColor Green
    if (Test-Path -LiteralPath (Join-Path $usbAngel "data\hermes-home\gateway-connection-tokens.json.vault")) {
        Write-Host "[OK] Verified encrypted Hermes Cloud credential vault (.vault) preserved intact." -ForegroundColor Green
    } elseif (Test-Path -LiteralPath (Join-Path $usbAngel "data\hermes-home\gateway-connection-tokens.json")) {
        Write-Host "[OK] Verified saved Hermes Cloud login preserved intact." -ForegroundColor Green
    }

    # Optional: Rebuild & flash hidden Rescue OS Partition 3 (ANGEL_LIVE) via UAC
    if ($IncludeRescueOS) {
        Write-Host "`n=== Ensuring Docker image & branding, then rebuilding Rescue OS (ANGEL_LIVE) ===" -ForegroundColor Cyan
        & docker build --platform linux/amd64 -t hermes-angel-builder -f (Join-Path $root "Dockerfile.iso-builder") $root
        if ($LASTEXITCODE -ne 0) { throw "docker build failed ($LASTEXITCODE)" }

        $relManifest = "/work/" + ($manifestPath.Substring($root.Length).TrimStart('\', '/').Replace('\', '/'))
        & docker run --rm --platform linux/amd64 -e "VERSIONS_FILE=$relManifest" -v "${root}:/work" hermes-angel-builder bash -c "set -euo pipefail; python3 /work/scripts/generate-branding.py; bash /work/scripts/build-live-iso.sh; bash /work/scripts/build-native-usb-images.sh --reuse-iso"
        if ($LASTEXITCODE -ne 0) { throw "Docker Rescue OS rebuild failed ($LASTEXITCODE)" }

        Write-Host "`nRequesting UAC elevation to update hidden Partition 3 (ANGEL_LIVE) on Disk $DiskNumber..." -ForegroundColor Cyan
        $py = (Get-Command python).Source
        $uacArgs = @(
            "-NoProfile", "-ExecutionPolicy", "Bypass",
            "-File", "`"$(Join-Path $root 'scripts\Update-RescueOS-Only.ps1')`"",
            "-DiskNumber", "$DiskNumber",
            "-PythonExe", "`"$py`"",
            "-Confirm:`$false"
        )
        if ($NoPause) { $uacArgs += "-NoPause" }
        $proc = Start-Process -FilePath "powershell.exe" -ArgumentList $uacArgs -Verb RunAs -Wait -PassThru
        if ($proc.ExitCode -ne 0) { throw "Update-RescueOS-Only.ps1 exited with code $($proc.ExitCode)" }
        Write-Host "[OK] Hidden Partition 3 (ANGEL_LIVE) updated cleanly!" -ForegroundColor Green
    }
} catch {
    Write-Host "`n[ERROR] USB update failed: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "`nPress Enter to close" }
    exit 1
}

if (-not $NoPause) { Read-Host "`nAll done! Press Enter to close" }
