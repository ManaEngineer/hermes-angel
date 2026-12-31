<#
.SYNOPSIS
  Hermes Angel — Portable Windows Launcher for Nous Hermes Light
.DESCRIPTION
  Runs Nous Hermes Light directly from USB with zero host installation:
  - Auto-detects x64 vs ARM64 and canary vs stable executable name
  - Supports passphrase-locked Credential Vault (gateway-connection-tokens.json.vault):
    prompts once on launch, auto-re-encrypts refreshed OAuth tokens on exit, and wipes plaintext
  - Supports -Ephemeral (zero-login disposable session; never unlocks or modifies saved logins)
  - Isolates Electron userData per architecture on USB (with pre-staged Git Bash, cua-driver, ripgrep)
  - Shares portable HERMES_HOME across Windows, Linux, macOS, and Live Rescue OS
  - Exposes Hermes Angel diagnostic CLI (angel-diag) on PATH for remote agent troubleshooting
#>
[CmdletBinding()]
param(
    [switch]$SafeGpu,
    [switch]$TriageFirst,
    [switch]$Ephemeral,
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

$baseHermesHome = Join-Path $angelDir "data\hermes-home"
$baseUserData   = Join-Path $angelDir "data\user-data\$arch"
$tmpDir         = Join-Path $angelDir "data\tmp"
$reportsDir     = Join-Path $angelDir "reports"
$diagBin        = Join-Path $angelDir "diagnostics\bin-win"
$vaultScript    = Join-Path $angelDir "vault\vault.ps1"

New-Item -ItemType Directory -Force -Path $baseHermesHome, $baseUserData, $tmpDir, $reportsDir | Out-Null

# Prepend Hermes Angel diagnostic tools + pre-staged PortableGit/cua-driver/ripgrep to PATH
# (Resolved from $baseUserData so even Ephemeral mode gets zero-download Device Bridge tools!)
$pathAdditions = New-Object System.Collections.Generic.List[string]
if (Test-Path $diagBin) { $pathAdditions.Add($diagBin) }

$lightTools = Join-Path $baseUserData "light-tools"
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
$rgRoot = Join-Path $baseUserData "light-ripgrep"
if (Test-Path (Join-Path $rgRoot "rg.exe")) {
    $pathAdditions.Add($rgRoot)
}
if ($pathAdditions.Count -gt 0) {
    $env:PATH = ($pathAdditions -join ";") + ";" + $env:PATH
}

if ($TriageFirst) {
    & (Join-Path $angelDir "diagnostics\angel-diag.ps1")
}

# Resolve active HERMES_HOME / userData (Ephemeral vs Standard/Vault)
$ephemeralRoot = $null
$vaultUnlocked = $false
$vaultSecPass  = $null
$plainToken    = Join-Path $baseHermesHome "gateway-connection-tokens.json"
$vaultToken    = Join-Path $baseHermesHome "gateway-connection-tokens.json.vault"
$initialHash   = $null

if ($Ephemeral) {
    $ephemeralRoot = Join-Path $tmpDir ("ephemeral-" + [Guid]::NewGuid().ToString("N").Substring(0, 10))
    $hermesHome    = Join-Path $ephemeralRoot "hermes-home"
    $userData      = Join-Path $ephemeralRoot "user-data"
    New-Item -ItemType Directory -Force -Path $hermesHome, $userData | Out-Null
    '{"on":false,"migrated":true}' | Set-Content -Path (Join-Path $userData "secure-token-storage.json") -Encoding UTF8
    # Copy lightweight verified ripgrep dir so Light detects it natively in Ephemeral mode
    if (Test-Path $rgRoot) {
        Copy-Item -Recurse -Force $rgRoot (Join-Path $userData "light-ripgrep")
    }
    $Wait = $true
} else {
    $hermesHome = $baseHermesHome
    $userData   = $baseUserData

    # Passphrase-Locked Token Vault unlock flow (only activates when .vault file is present)
    if ((Test-Path $vaultToken) -and (Test-Path $vaultScript)) {
        Write-Host "=====================================================" -ForegroundColor Cyan
        Write-Host "  HERMES ANGEL  |  Credential Vault Locked" -ForegroundColor Cyan
        Write-Host "=====================================================" -ForegroundColor Cyan
        if (Test-Path $plainToken) {
            Write-Host "  [NOTE] Found leftover plaintext token from an unclean exit; will re-lock cleanly on close." -ForegroundColor Yellow
        }
        $unlocked = $false
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            $sec = Read-Host "Enter vault passphrase (attempt $attempt/3, or Ctrl+C to cancel)" -AsSecureString
            try {
                Write-Host "  Unlocking AES-256 vault..." -ForegroundColor DarkCyan
                & $vaultScript -Action decrypt -HermesHome $hermesHome -PassphraseSecure $sec
                $vaultSecPass  = $sec
                $vaultUnlocked = $true
                $unlocked      = $true
                $initialHash   = (Get-FileHash -Algorithm SHA256 -Path $plainToken).Hash
                break
            } catch {
                if ($_.Exception.Message -eq "INVALID_PASSPHRASE") {
                    Write-Host "  Wrong passphrase. Try again." -ForegroundColor Red
                } else {
                    Write-Host "  Vault error: $($_.Exception.Message)" -ForegroundColor Red
                    Read-Host "Press Enter to exit"
                    exit 1
                }
            }
        }
        if (-not $unlocked) {
            Write-Host "[Hermes Angel] Too many failed passphrase attempts. Tip: use HermesAngel\Advanced\Launch-Ephemeral.bat for no-login mode." -ForegroundColor Red
            Read-Host "Press Enter to exit"
            exit 1
        }
        $Wait = $true
    }
}

# Portable environment isolation (zero host profile clutter)
$env:HERMES_HOME                  = $hermesHome
$env:HERMES_DESKTOP_USER_DATA_DIR = $userData
$env:HERMES_DESKTOP_TMPDIR        = $tmpDir
$env:ANGEL_USB_ROOT               = $usbRoot
$env:ANGEL_REPORTS_DIR            = $reportsDir
$env:ANGEL_MODE                   = if ($Ephemeral) { "ephemeral-windows-$arch" } else { "portable-windows-$arch" }

if ($SafeGpu) {
    $env:HERMES_DESKTOP_DISABLE_GPU = "1"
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
Write-Host "  Vault Mode:   $(if ($Ephemeral) { 'EPHEMERAL (no saved login)' } elseif ($vaultUnlocked) { 'UNLOCKED (auto-relocks on exit)' } else { 'Standard' })"
Write-Host "-----------------------------------------------------" -ForegroundColor DarkCyan
if ($vaultUnlocked) {
    Write-Host "  Keep this window open while using Hermes Light." -ForegroundColor Yellow
    Write-Host "  Your login will automatically re-encrypt & wipe plaintext when Hermes Light closes." -ForegroundColor Yellow
} elseif ($Ephemeral) {
    Write-Host "  Ephemeral session active — temporary state will be wiped when Hermes Light closes." -ForegroundColor Yellow
}

$exitCode = 0
try {
    $p = Start-Process -FilePath $exe -ArgumentList $launchArgs -WorkingDirectory (Split-Path $exe -Parent) -PassThru
    if ($Wait) {
        $p.WaitForExit()
        $exitCode = $p.ExitCode
    }
} finally {
    if ($vaultUnlocked) {
        Write-Host "`n[Hermes Angel Vault] Hermes Light closed — re-locking credential vault..." -ForegroundColor Cyan
        try {
            if (Test-Path $plainToken) {
                $afterHash = (Get-FileHash -Algorithm SHA256 -Path $plainToken).Hash
                if ($afterHash -ne $initialHash) {
                    Write-Host "[Hermes Angel Vault] Saved login refreshed during session — updating encrypted vault..." -ForegroundColor Cyan
                    & $vaultScript -Action lock -HermesHome $hermesHome -PassphraseSecure $vaultSecPass
                } else {
                    # Unchanged: just zero-overwrite and remove plaintext, keeping original vault intact
                    $len = (Get-Item $plainToken).Length
                    if ($len -gt 0) {
                        $zeros = New-Object byte[] ([Math]::Min($len, 65536))
                        $fs = [System.IO.File]::Open($plainToken, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write)
                        try {
                            $rem = $len
                            while ($rem -gt 0) { $c = [Math]::Min($rem, $zeros.Length); $fs.Write($zeros, 0, $c); $rem -= $c }
                            $fs.Flush()
                        } finally { $fs.Dispose() }
                    }
                    Remove-Item -Force -ErrorAction SilentlyContinue $plainToken
                    Write-Host "[Hermes Angel Vault] Plaintext wiped; encrypted vault locked." -ForegroundColor Green
                }
            }
        } catch {
            Write-Host "[Hermes Angel Vault] WARNING during re-lock: $($_.Exception.Message)" -ForegroundColor Red
            Write-Host "Run HermesAngel\Advanced\Manage-Vault.bat to verify vault state." -ForegroundColor Yellow
        }
    }
    if ($ephemeralRoot -and (Test-Path $ephemeralRoot)) {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $ephemeralRoot
        Write-Host "[Hermes Angel] Ephemeral session wiped cleanly." -ForegroundColor Green
    }
}

if ($Wait) { exit $exitCode }
