<#
.SYNOPSIS
  Hermes Angel — One-Command Full Build (Windows)
.DESCRIPTION
  Builds everything needed to flash a standalone, Ventoy-free Hermes Angel USB stick:
    1. Downloads & cryptographically verifies official Nous Hermes Light binaries + tools
       (and base Ubuntu 24.04.5 Desktop ISO unless -SkipRescueOS is specified)
    2. Builds the Docker packaging image (hermes-angel-builder)
    3. Generates branding artwork & stages the 5-platform Portable Host Mode tree
    4. Builds the 4-layer Secure Boot Rescue OS & native USB partition images
    5. Optionally runs the real QEMU + OVMF Microsoft Secure Boot test (-RunQemuTest)
.EXAMPLE
  .\scripts\Build-Hermes-Angel.ps1
  .\scripts\Build-Hermes-Angel.ps1 -Latest
  .\scripts\Build-Hermes-Angel.ps1 -Latest -RunQemuTest
  .\scripts\Build-Hermes-Angel.ps1 -SkipRescueOS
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

Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host "  HERMES ANGEL — ONE-COMMAND FULL BUILD" -ForegroundColor Cyan
Write-Host "=================================================================" -ForegroundColor Cyan

# Check prerequisites
if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
    throw "Python 3.10+ is required on PATH."
}
$needDocker = (-not $SkipRescueOS) -or (-not (Test-Path (Join-Path $root "build\branding\hermes-angel-wallpaper.png")))
if ($needDocker -and -not (Get-Command docker -ErrorAction SilentlyContinue)) {
    throw "Docker Desktop is required (or pass -SkipRescueOS for Portable-only builds if ARM64 Git is already unpacked)."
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

# 2. Build Docker builder image & branding artwork
Write-Host "`n[2/4] Ensuring Docker builder image & generating branding artwork..." -ForegroundColor Cyan
& docker build -t hermes-angel-builder -f (Join-Path $root "Dockerfile.iso-builder") $root
if ($LASTEXITCODE -ne 0) { throw "docker build failed ($LASTEXITCODE)" }

& docker run --rm -v "${root}:/work" hermes-angel-builder python3 /work/scripts/generate-branding.py
if ($LASTEXITCODE -ne 0) { throw "generate-branding.py failed ($LASTEXITCODE)" }

# 3. Stage cross-platform Portable Host Mode tree
Write-Host "`n[3/4] Building 5-platform Portable Host Mode staging tree..." -ForegroundColor Cyan
& python (Join-Path $root "scripts\build-portable.py") --manifest $manifestPath
if ($LASTEXITCODE -ne 0) { throw "build-portable.py failed ($LASTEXITCODE)" }

# 4. Build Rescue OS & native USB partition images
if (-not $SkipRescueOS) {
    Write-Host "`n[4/4] Building 4-layer Secure Boot Rescue OS & native USB partition images..." -ForegroundColor Cyan
    & docker run --rm -e "VERSIONS_FILE=$relManifest" -v "${root}:/work" hermes-angel-builder bash -c "set -euo pipefail; bash /work/scripts/build-live-iso.sh; bash /work/scripts/build-native-usb-images.sh --reuse-iso; bash /work/scripts/verify-linux-and-iso.sh"
    if ($LASTEXITCODE -ne 0) { throw "Rescue OS build/verify failed ($LASTEXITCODE)" }

    if ($RunQemuTest) {
        Write-Host "`n[Bonus] Running real QEMU + OVMF Microsoft Secure Boot test..." -ForegroundColor Cyan
        & docker run --rm -v "${root}:/work" hermes-angel-builder bash /work/scripts/test-qemu-uefi-boot.sh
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

if (-not $NoPause) { Read-Host "`nPress Enter to close" }
