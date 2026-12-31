<#
.SYNOPSIS
  Hermes Angel — Portable Windows Launcher for Nous Hermes Light
.DESCRIPTION
  Runs Nous Hermes Light directly from USB with zero host installation:
  - Auto-detects x64 vs ARM64
  - Isolates Electron userData per architecture on USB (with pre-staged Git Bash, cua-driver, ripgrep)
  - Shares portable HERMES_HOME across Windows, Linux, macOS, and Live Rescue OS
  - Exposes Hermes Angel diagnostic CLI (angel-diag) on PATH for remote agent troubleshooting
#>
[CmdletBinding()]
param(
    [switch]$SafeGpu,
    [switch]$TriageFirst,
    [switch]$Wait,
    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = "Stop"

$angelDir = $PSScriptRoot
$usbRoot  = Split-Path $angelDir -Parent

# Detect native architecture reliably even under WOW64
$rawArch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
$arch = switch -Regex ($rawArch) {
    "ARM64" { "win-arm64" }
    default { "win-x64" }
}

$appDir = Join-Path $angelDir "bin\$arch\app"
$exeItem = Get-ChildItem -Path $appDir -Filter "*.exe" -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^(hermes[- ]?light.*\.exe)$' } |
    Select-Object -First 1
if (-not $exeItem) {
    Write-Host "[Hermes Angel] ERROR: Could not find Hermes Light executable in: $appDir" -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit 1
}
$exe = $exeItem.FullName

$hermesHome = Join-Path $angelDir "data\hermes-home"
$userData   = Join-Path $angelDir "data\user-data\$arch"
$tmpDir     = Join-Path $angelDir "data\tmp"
$reportsDir = Join-Path $angelDir "reports"
$diagBin    = Join-Path $angelDir "diagnostics\bin-win"

New-Item -ItemType Directory -Force -Path $hermesHome, $userData, $tmpDir, $reportsDir | Out-Null

# Portable environment isolation (zero host profile clutter)
$env:HERMES_HOME                 = $hermesHome
$env:HERMES_DESKTOP_USER_DATA_DIR = $userData
$env:HERMES_DESKTOP_TMPDIR       = $tmpDir
$env:ANGEL_USB_ROOT              = $usbRoot
$env:ANGEL_REPORTS_DIR           = $reportsDir
$env:ANGEL_MODE                  = "portable-windows-$arch"

if ($SafeGpu) {
    $env:HERMES_DESKTOP_DISABLE_GPU = "1"
}

# Prepend Hermes Angel diagnostic tools + pre-staged PortableGit/cua-driver/ripgrep to PATH
$pathAdditions = New-Object System.Collections.Generic.List[string]
if (Test-Path $diagBin) { $pathAdditions.Add($diagBin) }

$lightTools = Join-Path $userData "light-tools"
$gitRoot = Get-ChildItem -Path $lightTools -Directory -Filter "git-*" -ErrorAction SilentlyContinue |
    Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
if ($gitRoot -and (Test-Path (Join-Path $gitRoot "cmd\git.exe"))) {
    $pathAdditions.Add((Join-Path $gitRoot "cmd"))
    $pathAdditions.Add((Join-Path $gitRoot "usr\bin"))
}
$cuaRoot = Get-ChildItem -Path $lightTools -Directory -Filter "cua-driver-*" -ErrorAction SilentlyContinue |
    Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
if ($cuaRoot -and (Test-Path (Join-Path $cuaRoot "cua-driver.exe"))) {
    $pathAdditions.Add($cuaRoot)
}
$rgRoot = Join-Path $userData "light-ripgrep"
if (Test-Path (Join-Path $rgRoot "rg.exe")) {
    $pathAdditions.Add($rgRoot)
}
if ($pathAdditions.Count -gt 0) {
    $env:PATH = ($pathAdditions -join ";") + ";" + $env:PATH
}

if ($TriageFirst) {
    & (Join-Path $angelDir "diagnostics\angel-diag.ps1")
}

# exFAT removable drives do not support NTFS AppContainer ACLs; --no-sandbox prevents Chromium sandbox errors on USB.
# --user-data-dir prevents Electron from creating even an empty stub dir under %APPDATA% before JS boot.
$launchArgs = New-Object System.Collections.Generic.List[string]
$launchArgs.Add("--no-sandbox")
$launchArgs.Add("--user-data-dir=$userData")
if ($SafeGpu) {
    $launchArgs.Add("--disable-gpu")
}
foreach ($a in $ExtraArgs) {
    if ($a) { $launchArgs.Add($a) }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "  HERMES ANGEL  |  Portable Nous Hermes Light ($arch)" -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "  USB Root:     $usbRoot"
Write-Host "  HERMES_HOME:  $hermesHome"
Write-Host "  UserData:     $userData"
Write-Host "  Reports Dir:  $reportsDir"
Write-Host "  Admin Mode:   $isAdmin"
Write-Host "  Safe GPU:     $SafeGpu"
Write-Host "-----------------------------------------------------" -ForegroundColor DarkCyan

$p = Start-Process -FilePath $exe -ArgumentList $launchArgs -WorkingDirectory (Split-Path $exe -Parent) -PassThru
if ($Wait) {
    $p.WaitForExit()
    exit $p.ExitCode
}
