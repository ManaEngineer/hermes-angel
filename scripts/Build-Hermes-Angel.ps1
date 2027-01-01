<#
.SYNOPSIS
  Hermes Angel - One-Command Full Build (Windows)
.DESCRIPTION
  Builds everything needed to flash a standalone, Ventoy-free Hermes Angel USB stick:
    1. Downloads & cryptographically verifies official Nous Hermes Light binaries + tools
       (and base Ubuntu Desktop ISO unless -SkipRescueOS is specified)
    2. Builds the linux/amd64 Docker packaging image (hermes-angel-builder) & branding artwork
    3. Stages the 5-platform Portable Host Mode tree
    4. Builds the 4-layer Secure Boot Rescue OS & native USB partition images
    5. Optionally runs the real QEMU + OVMF Microsoft Secure Boot test (-RunQemuTest)
#>
[CmdletBinding()]
param(
    [switch]$Latest,
    [ValidateSet("", "canary", "stable")]
    [string]$Channel = "",
    [switch]$SkipRescueOS,
    [switch]$RunQemuTest,
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent

try {
    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host "  HERMES ANGEL - ONE-COMMAND FULL BUILD" -ForegroundColor Cyan
    Write-Host "=================================================================" -ForegroundColor Cyan

    if ($Channel -and -not $Latest) {
        throw "-Channel requires -Latest."
    }

    # Verify real Python 3.10+ (not Microsoft Store WindowsApps stub!)
    $pyOk = $false
    try {
        $pyVer = & python -c "import sys; print(sys.version_info >= (3,10))" 2>$null
        if ($LASTEXITCODE -eq 0 -and ($pyVer | Out-String).Trim() -eq "True") { $pyOk = $true }
    } catch {}
    if (-not $pyOk) {
        throw "Python 3.10+ is required on PATH (Microsoft Store python.exe alias is not a real Python install)."
    }

    $has7z = ($null -ne (Get-Command 7z -ErrorAction SilentlyContinue)) -or (Test-Path "C:\Program Files\7-Zip\7z.exe")
    $needDocker = (-not $SkipRescueOS) -or (-not $has7z) -or (-not (Test-Path (Join-Path $root "build\branding\hermes-angel-wallpaper.png")))
    if ($needDocker -and -not (Get-Command docker -ErrorAction SilentlyContinue)) {
        throw "Docker Desktop is required (or install 7-Zip and pass -SkipRescueOS for Portable-only builds)."
    }

    # 1. Download verified upstream assets
    $dlArgs = @((Join-Path $root "scripts\download-assets.py"))
    if ($Latest) {
        $dlArgs += "--latest"
        if ($Channel) { $dlArgs += @("--channel", $Channel) }
    }
    if (-not $SkipRescueOS) {
        $dlArgs += "--with-ubuntu-iso"
    }
    Write-Host "`n[1/4] Downloading & verifying upstream assets..." -ForegroundColor Cyan
    & python @dlArgs
    if ($LASTEXITCODE -ne 0) { throw "download-assets.py failed ($LASTEXITCODE)" }

    $manifestPath = if ($Latest) {
        Join-Path $root "build\resolved-versions.json"
    } else {
        Join-Path $root "versions.json"
    }
    $relManifest = "/work/" + ($manifestPath.Substring($root.Length).TrimStart('\', '/').Replace('\', '/'))

    # 2. Build linux/amd64 Docker builder image & branding artwork (only when Docker is needed)
    if ($needDocker) {
        Write-Host "`n[2/4] Ensuring linux/amd64 Docker builder image & generating branding artwork..." -ForegroundColor Cyan
        & docker build --platform linux/amd64 -t hermes-angel-builder -f (Join-Path $root "Dockerfile.iso-builder") $root
        if ($LASTEXITCODE -ne 0) { throw "docker build failed ($LASTEXITCODE)" }

        & docker run --rm --platform linux/amd64 -v "${root}:/work" hermes-angel-builder python3 /work/scripts/generate-branding.py
        if ($LASTEXITCODE -ne 0) { throw "generate-branding.py failed ($LASTEXITCODE)" }
    } else {
        Write-Host "`n[2/4] Docker not needed for Portable-only build (local 7z available)." -ForegroundColor Yellow
    }

    # 3. Stage cross-platform Portable Host Mode tree
    Write-Host "`n[3/4] Building 5-platform Portable Host Mode staging tree..." -ForegroundColor Cyan
    & python (Join-Path $root "scripts\build-portable.py") --manifest $manifestPath
    if ($LASTEXITCODE -ne 0) { throw "build-portable.py failed ($LASTEXITCODE)" }

    # 4. Build Rescue OS & native USB partition images
    if (-not $SkipRescueOS) {
        Write-Host "`n[4/4] Building 4-layer Secure Boot Rescue OS & native USB partition images..." -ForegroundColor Cyan
        & docker run --rm --platform linux/amd64 -e "VERSIONS_FILE=$relManifest" -v "${root}:/work" hermes-angel-builder bash -c "set -euo pipefail; bash /work/scripts/build-live-iso.sh; bash /work/scripts/build-native-usb-images.sh --reuse-iso; bash /work/scripts/verify-linux-and-iso.sh"
        if ($LASTEXITCODE -ne 0) { throw "Rescue OS build/verify failed ($LASTEXITCODE)" }

        if ($RunQemuTest) {
            Write-Host "`n[Bonus] Running real QEMU + OVMF Microsoft Secure Boot test..." -ForegroundColor Cyan
            & docker run --rm --platform linux/amd64 -v "${root}:/work" hermes-angel-builder bash /work/scripts/test-qemu-uefi-boot.sh
            if ($LASTEXITCODE -ne 0) { throw "QEMU UEFI Secure Boot test failed ($LASTEXITCODE)" }
        }
    } else {
        Write-Host "`n[4/4] Skipped Rescue OS build (-SkipRescueOS)." -ForegroundColor Yellow
    }

    Write-Host "`n=================================================================" -ForegroundColor Green
    Write-Host "  BUILD COMPLETE!" -ForegroundColor Green
    Write-Host "  Next step: double-click Flash-Hermes-Angel-USB.bat to flash a USB," -ForegroundColor Green
    Write-Host "  or Update-Hermes-Angel-USB.bat to refresh an existing USB stick." -ForegroundColor Green
    Write-Host "=================================================================" -ForegroundColor Green
} catch {
    Write-Host "`n[ERROR] Build failed: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "`nPress Enter to close" }
    exit 1
}

if (-not $NoPause) { Read-Host "`nPress Enter to close" }
