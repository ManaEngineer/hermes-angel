<#
.SYNOPSIS
  Hermes Angel - Portable Windows Launcher for Nous Hermes Light
.DESCRIPTION
  Runs Nous Hermes Light directly from USB with zero host installation:
  - Auto-detects x64 vs ARM64 and canary vs stable executable name
  - Native Windows GUI dialogs (zero lingering black console windows!):
      * One-time friendly offer to passphrase-lock saved login after first sign-in
      * Sleek Unlock dialog with built-in "Continue Without Login (Guest)" button
      * Silent background watcher auto-relocks refreshed tokens & wipes plaintext on exit
  - Supports -Ephemeral (zero-login disposable session; never unlocks or modifies saved logins)
  - Isolates Electron userData per architecture on USB (with pre-staged Git Bash, cua-driver, ripgrep)
  - Shares portable HERMES_HOME across Windows, Linux, macOS, and Live Rescue OS
#>
[CmdletBinding()]
param(
    [switch]$SafeGpu,
    [switch]$TriageFirst,
    [switch]$Ephemeral,
    [switch]$Wait,
    [switch]$Console,
    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = "Stop"

$angelDir = $PSScriptRoot
$usbRoot  = Split-Path $angelDir -Parent

# Load optional native GUI helpers
$vaultDir      = Join-Path $angelDir "vault"
$vaultScript   = Join-Path $vaultDir "vault.ps1"
$vaultUiScript = Join-Path $vaultDir "vault-ui.ps1"
$watcherScript = Join-Path $vaultDir "relock-watcher.ps1"
$useGui = $false
if ((-not $Console) -and (Test-Path -LiteralPath $vaultUiScript)) {
    . $vaultUiScript
    $useGui = Test-AngelGuiAvailable
}

function Format-WinArg([string]$a) {
    if ($a -match '[\s"]') {
        return '"' + ($a -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
    }
    return $a
}

try {
    # Detect native architecture reliably even under WOW64
    $rawArch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    $arch = switch -Regex ($rawArch) {
        "ARM64" { "win-arm64" }
        default { "win-x64" }
    }

    $appDir = Join-Path $angelDir "bin\$arch\app"
    $exeItem = Get-ChildItem -LiteralPath $appDir -Filter "*.exe" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^(hermes[- ]?light.*\.exe)$' } |
        Select-Object -First 1
    if (-not $exeItem) {
        throw "Could not find the Hermes Light app in:`r`n$appDir"
    }
    $exe = $exeItem.FullName

    $baseHermesHome = Join-Path $angelDir "data\hermes-home"
    $baseUserData   = Join-Path $angelDir "data\user-data\$arch"
    $tmpDir         = Join-Path $angelDir "data\tmp"
    $reportsDir     = Join-Path $angelDir "reports"
    $diagBin        = Join-Path $angelDir "diagnostics\bin-win"

    New-Item -ItemType Directory -Force -Path $baseHermesHome, $baseUserData, $tmpDir, $reportsDir | Out-Null

    # Prepend Hermes Angel diagnostic tools + pre-staged PortableGit/cua-driver/ripgrep to PATH
    $pathAdditions = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $diagBin) { $pathAdditions.Add($diagBin) }

    $lightTools = Join-Path $baseUserData "light-tools"
    $gitRoot = Get-ChildItem -LiteralPath $lightTools -Directory -Filter "git-*" -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
    if ($gitRoot -and (Test-Path -LiteralPath (Join-Path $gitRoot "cmd\git.exe"))) {
        $pathAdditions.Add((Join-Path $gitRoot "cmd"))
        $pathAdditions.Add((Join-Path $gitRoot "usr\bin"))
    }
    $cuaRoot = Get-ChildItem -LiteralPath $lightTools -Directory -Filter "cua-driver-*" -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
    if ($cuaRoot -and (Test-Path -LiteralPath (Join-Path $cuaRoot "cua-driver.exe"))) {
        $pathAdditions.Add($cuaRoot)
    }
    $rgRoot = Join-Path $baseUserData "light-ripgrep"
    if (Test-Path -LiteralPath (Join-Path $rgRoot "rg.exe")) {
        $pathAdditions.Add($rgRoot)
    }
    if ($pathAdditions.Count -gt 0) {
        $env:PATH = ($pathAdditions -join ";") + ";" + $env:PATH
    }

    if ($TriageFirst) {
        & (Join-Path $angelDir "diagnostics\angel-diag.ps1")
    }

    $ephemeralRoot = $null
    $vaultUnlocked = $false
    $vaultSecPass  = $null
    $plainToken    = Join-Path $baseHermesHome "gateway-connection-tokens.json"
    $vaultToken    = Join-Path $baseHermesHome "gateway-connection-tokens.json.vault"
    $dismissMarker = Join-Path $baseHermesHome ".vault-prompt-dismissed"
    $initialHash   = $null

    if (-not $Ephemeral) {
        if ((Test-Path -LiteralPath $vaultToken) -and (Test-Path -LiteralPath $vaultScript)) {
            if ($useGui) {
                $res = Show-AngelUnlockDialog -VaultScript $vaultScript -HermesHome $baseHermesHome -HasLeftoverPlaintext:(Test-Path -LiteralPath $plainToken)
                if (-not $res -or $res.Action -eq "Cancel") {
                    exit 0
                } elseif ($res.Action -eq "Guest") {
                    $Ephemeral = $true
                } elseif ($res.Action -eq "Unlocked") {
                    $vaultSecPass  = $res.PassphraseSecure
                    $vaultUnlocked = $true
                    $initialHash   = (Get-FileHash -Algorithm SHA256 -Path $plainToken).Hash
                }
            } else {
                Write-Host "=====================================================" -ForegroundColor Cyan
                Write-Host "  HERMES ANGEL  |  Unlock Saved Login" -ForegroundColor Cyan
                Write-Host "=====================================================" -ForegroundColor Cyan
                $unlocked = $false
                for ($attempt = 1; $attempt -le 3; $attempt++) {
                    $sec = Read-Host "Enter passphrase (attempt $attempt/3, or press Enter for Guest mode)" -AsSecureString
                    if ($sec.Length -eq 0) {
                        $Ephemeral = $true
                        $unlocked = $true
                        break
                    }
                    try {
                        & $vaultScript -Action decrypt -HermesHome $baseHermesHome -PassphraseSecure $sec
                        $vaultSecPass  = $sec
                        $vaultUnlocked = $true
                        $unlocked      = $true
                        $initialHash   = (Get-FileHash -Algorithm SHA256 -Path $plainToken).Hash
                        break
                    } catch {
                        if ($_.Exception.Message -eq "INVALID_PASSPHRASE") {
                            Write-Host "  Wrong passphrase - try again." -ForegroundColor Red
                        } else {
                            throw
                        }
                    }
                }
                if (-not $unlocked) { exit 1 }
            }
        } elseif ((Test-Path -LiteralPath $plainToken) -and (-not (Test-Path -LiteralPath $dismissMarker)) -and (Test-Path -LiteralPath $vaultScript) -and $useGui) {
            $choice = Show-AngelFirstProtectDialog
            if ($choice -eq "Dismiss") {
                [System.IO.File]::WriteAllText($dismissMarker, "dismissed`n", (New-Object System.Text.UTF8Encoding($false)))
            } elseif ($choice -eq "Lock") {
                $newSec = Show-AngelSetPassphraseDialog
                if ($newSec) {
                    & $vaultScript -Action encrypt -HermesHome $baseHermesHome -PassphraseSecure $newSec | Out-Null
                    $vaultSecPass  = $newSec
                    $vaultUnlocked = $true
                    $initialHash   = (Get-FileHash -Algorithm SHA256 -Path $plainToken).Hash
                }
            }
        }
    }

    if ($Ephemeral) {
        $ephemeralRoot = Join-Path $tmpDir ("ephemeral-" + [Guid]::NewGuid().ToString("N").Substring(0, 10))
        $hermesHome    = Join-Path $ephemeralRoot "hermes-home"
        $userData      = Join-Path $ephemeralRoot "user-data"
        New-Item -ItemType Directory -Force -Path $hermesHome, $userData | Out-Null
        # Write UTF-8 WITHOUT BOM so Electron/Node JSON.parse() reads it cleanly
        [System.IO.File]::WriteAllText(
            (Join-Path $userData "secure-token-storage.json"),
            '{"on":false,"migrated":true}',
            (New-Object System.Text.UTF8Encoding($false))
        )
        if (Test-Path -LiteralPath $rgRoot) {
            Copy-Item -LiteralPath $rgRoot -Destination (Join-Path $userData "light-ripgrep") -Recurse -Force
        }
    } else {
        $hermesHome = $baseHermesHome
        $userData   = $baseUserData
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

    # Explicitly quote --user-data-dir (and any ExtraArgs with spaces) so PowerShell 5.1 Start-Process
    # never splits paths containing spaces (e.g. C:\HERMES ANGEL\...).
    $launchArgs = New-Object System.Collections.Generic.List[string]
    $launchArgs.Add("--no-sandbox")
    $launchArgs.Add((Format-WinArg "--user-data-dir=$userData"))
    if ($SafeGpu) {
        $launchArgs.Add("--disable-gpu")
    }
    foreach ($a in $ExtraArgs) {
        if ($a) { $launchArgs.Add((Format-WinArg $a)) }
    }

    $p = Start-Process -FilePath $exe -ArgumentList ($launchArgs -join " ") -WorkingDirectory (Split-Path $exe -Parent) -PassThru

    function Start-SilentRelockWatcher {
        param(
            [int]$TargetPid,
            [string]$TargetExe,
            [bool]$DoRelock,
            [System.Security.SecureString]$SecPass,
            [string]$HomePath,
            [string]$InitHash,
            [string]$EphemDir
        )
        $wArgs = @(
            "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", (Format-WinArg $watcherScript),
            "-TargetPid", "$TargetPid",
            "-ExePath", (Format-WinArg $TargetExe)
        )
        if ($DoRelock) {
            $wArgs += @(
                "-RelockVault",
                "-HermesHome", (Format-WinArg $HomePath),
                "-VaultScript", (Format-WinArg $vaultScript),
                "-InitialHash", (Format-WinArg $InitHash)
            )
        }
        if ($EphemDir) {
            $wArgs += @("-EphemeralRoot", (Format-WinArg $EphemDir))
        }

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "powershell.exe"
        $psi.Arguments = ($wArgs -join " ")
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $DoRelock

        $wp = [System.Diagnostics.Process]::Start($psi)
        if ($DoRelock -and $SecPass) {
            $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecPass)
            try {
                $plainPw = [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
                $pwBytes = [System.Text.Encoding]::UTF8.GetBytes($plainPw)
                try {
                    # Send ASCII Base64 of UTF-8 bytes directly on BaseStream (immune to CP437 & UTF-8 BOM!)
                    $b64 = [Convert]::ToBase64String($pwBytes)
                    $sw = New-Object System.IO.StreamWriter($wp.StandardInput.BaseStream, [System.Text.Encoding]::ASCII)
                    try {
                        $sw.WriteLine($b64)
                        $sw.Flush()
                    } finally {
                        $sw.Dispose()
                    }
                    $b64 = ""
                } finally {
                    [Array]::Clear($pwBytes, 0, $pwBytes.Length)
                }
                $plainPw = ""
            } finally {
                [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
            }
        }
    }

    if (($vaultUnlocked -or $ephemeralRoot) -and (-not $Wait) -and (Test-Path -LiteralPath $watcherScript)) {
        Start-SilentRelockWatcher -TargetPid $p.Id -TargetExe $exe -DoRelock:$vaultUnlocked -SecPass $vaultSecPass `
            -HomePath $hermesHome -InitHash $initialHash -EphemDir $ephemeralRoot
        exit 0
    }

    if ($Wait -or $vaultUnlocked -or $ephemeralRoot) {
        $exitCode = 0
        try {
            $p.WaitForExit()
            $exitCode = $p.ExitCode
            Start-Sleep -Milliseconds 1200
        } finally {
            if ($vaultUnlocked -and (Test-Path -LiteralPath $plainToken)) {
                $afterHash = (Get-FileHash -Algorithm SHA256 -Path $plainToken).Hash
                if ($afterHash -ne $initialHash) {
                    & $vaultScript -Action lock -HermesHome $hermesHome -PassphraseSecure $vaultSecPass | Out-Null
                } else {
                    $len = (Get-Item -LiteralPath $plainToken).Length
                    if ($len -gt 0) {
                        $zeros = New-Object byte[] ([Math]::Min($len, 65536))
                        $fs = [System.IO.File]::Open($plainToken, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write)
                        try {
                            $rem = $len
                            while ($rem -gt 0) { $c = [Math]::Min($rem, $zeros.Length); $fs.Write($zeros, 0, $c); $rem -= $c }
                            $fs.Flush($true)
                        } finally { $fs.Dispose() }
                    }
                    Remove-Item -LiteralPath $plainToken -Force -ErrorAction SilentlyContinue
                }
            }
            if ($ephemeralRoot -and (Test-Path -LiteralPath $ephemeralRoot)) {
                for ($i = 0; $i -lt 5; $i++) {
                    Remove-Item -LiteralPath $ephemeralRoot -Recurse -Force -ErrorAction SilentlyContinue
                    if (-not (Test-Path -LiteralPath $ephemeralRoot)) { break }
                    Start-Sleep -Milliseconds 400
                }
            }
        }
        exit $exitCode
    }
} catch {
    $msg = "Hermes Angel could not start:`r`n`r`n$($_.Exception.Message)"
    if ($useGui) {
        Show-AngelErrorDialog "Hermes Angel" $msg
    } else {
        Write-Host "[Hermes Angel] ERROR: $($_.Exception.Message)" -ForegroundColor Red
    }
    exit 1
}
