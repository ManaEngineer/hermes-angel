<#
.SYNOPSIS
  Hermes Angel - Silent Background Auto-Relocker & Ephemeral Cleaner (Windows)
.DESCRIPTION
  Runs completely hidden after Hermes Light launches so no black console window lingers
  in the user's taskbar and clicking X cannot accidentally abort vault re-locking.
  - Receives vault passphrase as ASCII Base64 of UTF-8 bytes over an anonymous in-memory
    stdin pipe (immune to OEM/CP437 and UTF-8 BOM corruption; NEVER CLI args or disk).
  - Waits for Hermes Light (and any sibling instances using the same executable) to exit,
    re-encrypts any refreshed OAuth tokens into .vault, and securely zero-overwrites + deletes
    the plaintext token file.
  - Also cleans up temporary Ephemeral session directories on exit.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][int]$TargetPid,
    [string]$ExePath = "",
    [string]$HermesHome = "",
    [string]$VaultScript = "",
    [string]$InitialHash = "",
    [string]$EphemeralRoot = "",
    [switch]$RelockVault
)

$ErrorActionPreference = "Stop"

$secPass = $null
if ($RelockVault) {
    try {
        $sr = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), [System.Text.Encoding]::ASCII)
        try {
            $b64 = $sr.ReadLine()
        } finally {
            $sr.Dispose()
        }
        if ($null -ne $b64 -and $b64.Trim().Length -gt 0) {
            $pwBytes = [Convert]::FromBase64String($b64.Trim())
            try {
                $pwStr = [System.Text.Encoding]::UTF8.GetString($pwBytes)
                $secPass = ConvertTo-SecureString $pwStr -AsPlainText -Force
                $pwStr = ""
            } finally {
                [Array]::Clear($pwBytes, 0, $pwBytes.Length)
            }
            $b64 = ""
        }
    } catch {
        $secPass = $null
    }
}

# Wait for the target Hermes Light process to exit
try {
    $proc = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
    if ($proc) {
        $proc.WaitForExit()
    }
} catch {}

# If another Hermes Light instance is still running from the exact same USB executable
# (e.g. Electron single-instance handoff), wait until all matching processes exit!
if ($ExePath) {
    $exeNorm = $ExePath.ToLowerInvariant()
    while ($true) {
        Start-Sleep -Milliseconds 1200
        $others = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Path -and ($_.Path.ToLowerInvariant() -eq $exeNorm) } catch { $false }
        })
        if ($others.Count -eq 0) { break }
        try { $others[0].WaitForExit(3000) | Out-Null } catch {}
    }
} else {
    Start-Sleep -Milliseconds 1200
}

function Show-RelockWarning([string]$msg) {
    try {
        if ([Environment]::UserInteractive) {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
            [System.Windows.Forms.MessageBox]::Show(
                $msg, "Hermes Angel - Vault Warning",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
        }
    } catch {}
}

if ($RelockVault -and $HermesHome) {
    $plainToken = Join-Path $HermesHome "gateway-connection-tokens.json"
    if (Test-Path -LiteralPath $plainToken) {
        try {
            $afterHash = (Get-FileHash -Algorithm SHA256 -Path $plainToken).Hash
            if ($afterHash -ne $InitialHash) {
                if (-not $secPass -or -not $VaultScript -or -not (Test-Path -LiteralPath $VaultScript)) {
                    Show-RelockWarning "Hermes Light updated your login during the session, but the background relocker could not re-encrypt it.`r`n`r`nPlease open HermesAngel\Advanced\Manage-Vault.bat to re-lock your login."
                } else {
                    & $VaultScript -Action lock -HermesHome $HermesHome -PassphraseSecure $secPass | Out-Null
                }
            } else {
                # Unchanged: zero-overwrite and delete plaintext, preserving original encrypted .vault
                $len = (Get-Item -LiteralPath $plainToken).Length
                if ($len -gt 0) {
                    $zeros = New-Object byte[] ([Math]::Min($len, 65536))
                    $fs = [System.IO.File]::Open($plainToken, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write)
                    try {
                        $rem = $len
                        while ($rem -gt 0) {
                            $c = [Math]::Min($rem, $zeros.Length)
                            $fs.Write($zeros, 0, $c)
                            $rem -= $c
                        }
                        $fs.Flush($true)
                    } finally {
                        $fs.Dispose()
                    }
                }
                Remove-Item -LiteralPath $plainToken -Force -ErrorAction Stop
            }
        } catch {
            Show-RelockWarning "Could not automatically re-lock your USB vault ($($_.Exception.Message)).`r`n`r`nPlease open HermesAngel\Advanced\Manage-Vault.bat to re-lock your login."
        }
    }
}

if ($EphemeralRoot -and (Test-Path -LiteralPath $EphemeralRoot)) {
    for ($i = 0; $i -lt 10; $i++) {
        Remove-Item -LiteralPath $EphemeralRoot -Recurse -Force -ErrorAction SilentlyContinue
        if (-not (Test-Path -LiteralPath $EphemeralRoot)) { break }
        Start-Sleep -Milliseconds 500
    }
}
