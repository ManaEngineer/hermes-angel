<#
.SYNOPSIS
  Hermes Angel - Cross-Platform Passphrase-Locked Token Vault (Windows / .NET)
.DESCRIPTION
  Encrypts/decrypts HermesAngel\data\hermes-home\gateway-connection-tokens.json
  using the cross-platform HAVAULT1 format:
    - KDF:    PBKDF2-HMAC-SHA256 (600,000 iterations, 32-byte random salt -> 64-byte key split)
    - Cipher: AES-256-CBC (PKCS7, 16-byte random IV)
    - Auth:   HMAC-SHA256 (Encrypt-then-MAC, strict field-length & constant-time verification)
  Bit-for-bit interoperable with HermesAngel\vault\vault.sh on Linux, macOS, and Rescue OS.
  Zero external dependencies (uses built-in Windows .NET System.Security.Cryptography).
#>
[CmdletBinding()]
param(
    [ValidateSet("menu", "status", "lock", "unlock", "decrypt", "encrypt", "verify", "change-passphrase", "wipe")]
    [string]$Action = "menu",
    [string]$HermesHome = "",
    [string]$InFile = "",
    [string]$OutFile = "",
    [System.Security.SecureString]$PassphraseSecure = $null,
    [System.Security.SecureString]$OldPassphraseSecure = $null,
    [switch]$RemoveVault,
    [switch]$Force,
    [switch]$Console
)

$ErrorActionPreference = "Stop"

if (-not $HermesHome) {
    if ($env:HERMES_HOME) {
        $HermesHome = $env:HERMES_HOME
    } else {
        $vaultDir = $PSScriptRoot
        $angelDir = Split-Path $vaultDir -Parent
        $HermesHome = Join-Path $angelDir "data\hermes-home"
    }
}

$PlainPath = Join-Path $HermesHome "gateway-connection-tokens.json"
$VaultPath = Join-Path $HermesHome "gateway-connection-tokens.json.vault"
$DefaultIterations = 600000

function ConvertFrom-SecureStringToBytes([System.Security.SecureString]$sec) {
    $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try {
        $str = [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
        return [System.Text.Encoding]::UTF8.GetBytes($str)
    } finally {
        [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

function Get-SecureStringCharLength([System.Security.SecureString]$sec) {
    if ($null -eq $sec) { return 0 }
    return $sec.Length
}

function Get-RandomBytes([int]$count) {
    $buf = New-Object byte[] $count
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($buf) } finally { $rng.Dispose() }
    return $buf
}

function Test-ConstantTimeEquals([byte[]]$a, [byte[]]$b) {
    if ($null -eq $a -or $null -eq $b -or $a.Length -ne $b.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $a.Length; $i++) {
        $diff = $diff -bor ($a[$i] -bxor $b[$i])
    }
    return ($diff -eq 0)
}

function Get-DerivedKeys([byte[]]$pwBytes, [byte[]]$salt, [int]$iterations) {
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes(
        $pwBytes, $salt, $iterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256
    )
    try {
        $dk = $kdf.GetBytes(64)
        $encKey = New-Object byte[] 32
        $macKey = New-Object byte[] 32
        [Array]::Copy($dk, 0, $encKey, 0, 32)
        [Array]::Copy($dk, 32, $macKey, 0, 32)
        [Array]::Clear($dk, 0, $dk.Length)
        return @{ EncKey = $encKey; MacKey = $macKey }
    } finally {
        $kdf.Dispose()
    }
}

function Compute-VaultMac([byte[]]$macKey, [int]$iterations, [byte[]]$salt, [byte[]]$iv, [byte[]]$ct) {
    $header = [System.Text.Encoding]::ASCII.GetBytes("HAVAULT1|$iterations|")
    $buf = New-Object byte[] ($header.Length + $salt.Length + $iv.Length + $ct.Length)
    $pos = 0
    [Array]::Copy($header, 0, $buf, $pos, $header.Length); $pos += $header.Length
    [Array]::Copy($salt,   0, $buf, $pos, $salt.Length);   $pos += $salt.Length
    [Array]::Copy($iv,     0, $buf, $pos, $iv.Length);     $pos += $iv.Length
    [Array]::Copy($ct,     0, $buf, $pos, $ct.Length)
    $hmac = New-Object System.Security.Cryptography.HMACSHA256(,$macKey)
    try {
        return $hmac.ComputeHash($buf)
    } finally {
        $hmac.Dispose()
        [Array]::Clear($buf, 0, $buf.Length)
    }
}

function Protect-VaultBytes([byte[]]$plainBytes, [byte[]]$pwBytes, [int]$iterations = $DefaultIterations) {
    $salt = Get-RandomBytes 32
    $iv   = Get-RandomBytes 16
    $keys = Get-DerivedKeys -pwBytes $pwBytes -salt $salt -iterations $iterations
    $aes  = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.KeySize = 256
        $aes.Mode    = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $aes.Key     = $keys.EncKey
        $aes.IV      = $iv
        $enc = $aes.CreateEncryptor()
        try {
            $ct = $enc.TransformFinalBlock($plainBytes, 0, $plainBytes.Length)
        } finally {
            $enc.Dispose()
        }
        $mac = Compute-VaultMac -macKey $keys.MacKey -iterations $iterations -salt $salt -iv $iv -ct $ct
        $envObj = [ordered]@{
            format         = "HAVAULT1"
            kdf            = "pbkdf2-hmac-sha256"
            iterations     = $iterations
            cipher         = "aes-256-cbc-hmac-sha256"
            salt_b64       = [Convert]::ToBase64String($salt)
            iv_b64         = [Convert]::ToBase64String($iv)
            ciphertext_b64 = [Convert]::ToBase64String($ct)
            mac_b64        = [Convert]::ToBase64String($mac)
        }
        return ($envObj | ConvertTo-Json -Depth 4) + "`n"
    } finally {
        $aes.Dispose()
        [Array]::Clear($keys.EncKey, 0, $keys.EncKey.Length)
        [Array]::Clear($keys.MacKey, 0, $keys.MacKey.Length)
    }
}

function Unprotect-VaultJson([string]$jsonText, [byte[]]$pwBytes) {
    $obj = $jsonText | ConvertFrom-Json
    if ($obj.format -ne "HAVAULT1" -or $obj.kdf -ne "pbkdf2-hmac-sha256" -or $obj.cipher -ne "aes-256-cbc-hmac-sha256") {
        throw "Unsupported or corrupted vault format."
    }
    $iterations = [int]$obj.iterations
    if ($iterations -lt 100000 -or $iterations -gt 5000000) {
        throw "Vault KDF iteration count out of safe bounds: $iterations"
    }
    $salt = [Convert]::FromBase64String($obj.salt_b64)
    $iv   = [Convert]::FromBase64String($obj.iv_b64)
    $ct   = [Convert]::FromBase64String($obj.ciphertext_b64)
    $mac  = [Convert]::FromBase64String($obj.mac_b64)

    # Strict field-length validation BEFORE key derivation, MAC, or AES (prevents IV/salt boundary shifting)
    if ($salt.Length -ne 32 -or $iv.Length -ne 16 -or $mac.Length -ne 32 -or $ct.Length -lt 16 -or ($ct.Length % 16) -ne 0) {
        throw "Corrupted vault field lengths."
    }

    $keys = Get-DerivedKeys -pwBytes $pwBytes -salt $salt -iterations $iterations
    try {
        $expectedMac = Compute-VaultMac -macKey $keys.MacKey -iterations $iterations -salt $salt -iv $iv -ct $ct
        if (-not (Test-ConstantTimeEquals $mac $expectedMac)) {
            throw "INVALID_PASSPHRASE"
        }
        $aes = [System.Security.Cryptography.Aes]::Create()
        try {
            $aes.KeySize = 256
            $aes.Mode    = [System.Security.Cryptography.CipherMode]::CBC
            $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
            $aes.Key     = $keys.EncKey
            $aes.IV      = $iv
            $dec = $aes.CreateDecryptor()
            try {
                return $dec.TransformFinalBlock($ct, 0, $ct.Length)
            } finally {
                $dec.Dispose()
            }
        } finally {
            $aes.Dispose()
        }
    } finally {
        [Array]::Clear($keys.EncKey, 0, $keys.EncKey.Length)
        [Array]::Clear($keys.MacKey, 0, $keys.MacKey.Length)
    }
}

function Write-AtomicFile([string]$path, [byte[]]$bytes) {
    $fullPath = [System.IO.Path]::GetFullPath($path)
    $dir = [System.IO.Path]::GetDirectoryName($fullPath)
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $tag = [Guid]::NewGuid().ToString("N").Substring(0, 8)
    $tmp = "$fullPath.tmp.$tag"
    $bak = "$fullPath.bak.$tag"

    # Write & flush temp file to physical media before swapping
    $fs = New-Object System.IO.FileStream(
        $tmp,
        [System.IO.FileMode]::CreateNew,
        [System.IO.FileAccess]::Write,
        [System.IO.FileShare]::None,
        65536,
        [System.IO.FileOptions]::WriteThrough
    )
    try {
        $fs.Write($bytes, 0, $bytes.Length)
        $fs.Flush($true)
    } finally {
        $fs.Dispose()
    }

    $movedOrig = $false
    try {
        if (Test-Path -LiteralPath $fullPath) {
            [System.IO.File]::Move($fullPath, $bak)
            $movedOrig = $true
        }
        [System.IO.File]::Move($tmp, $fullPath)
        if ($movedOrig -and (Test-Path -LiteralPath $bak)) {
            Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue
        }
    } catch {
        # Restore original file if it was moved aside and swap failed
        if ($movedOrig -and (Test-Path -LiteralPath $bak) -and -not (Test-Path -LiteralPath $fullPath)) {
            try { [System.IO.File]::Move($bak, $fullPath) } catch {}
        }
        if ((Test-Path -LiteralPath $tmp) -and (Test-Path -LiteralPath $fullPath)) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
        throw
    }
}

function Remove-FileSecure([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    try {
        $len = (Get-Item -LiteralPath $path).Length
        if ($len -gt 0) {
            $zeros = New-Object byte[] ([Math]::Min($len, 65536))
            $fs = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write)
            try {
                $rem = $len
                while ($rem -gt 0) {
                    $chunk = [Math]::Min($rem, $zeros.Length)
                    $fs.Write($zeros, 0, $chunk)
                    $rem -= $chunk
                }
                $fs.Flush($true)
            } finally {
                $fs.Dispose()
            }
        }
    } catch {}
    Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
}

function Read-NewPassphraseSecure() {
    while ($true) {
        $p1 = Read-Host "Enter NEW vault passphrase (min 6 chars)" -AsSecureString
        if ((Get-SecureStringCharLength $p1) -lt 6) {
            Write-Host "Passphrase must be at least 6 characters. Try again." -ForegroundColor Yellow
            continue
        }
        $p2 = Read-Host "Confirm NEW vault passphrase" -AsSecureString
        $b1 = ConvertFrom-SecureStringToBytes $p1
        $b2 = ConvertFrom-SecureStringToBytes $p2
        $match = Test-ConstantTimeEquals $b1 $b2
        [Array]::Clear($b1, 0, $b1.Length)
        [Array]::Clear($b2, 0, $b2.Length)
        if ($match) { return $p1 }
        Write-Host "Passphrases did not match. Try again." -ForegroundColor Yellow
    }
}

function Get-VaultState() {
    $hasPlain = Test-Path -LiteralPath $PlainPath
    $hasVault = Test-Path -LiteralPath $VaultPath
    if ($hasVault -and $hasPlain) { return "MIXED" }
    if ($hasVault)                { return "LOCKED" }
    if ($hasPlain)                { return "PLAINTEXT" }
    return "EMPTY"
}

function Invoke-Lock([System.Security.SecureString]$secPass, [string]$srcPath, [string]$dstPath, [bool]$deleteSrc) {
    if (-not (Test-Path -LiteralPath $srcPath)) {
        throw "No saved token file found to encrypt at: $srcPath"
    }
    $pwBytes = ConvertFrom-SecureStringToBytes $secPass
    try {
        if ($pwBytes.Length -eq 0) { throw "Passphrase cannot be empty." }
        $plain = [System.IO.File]::ReadAllBytes($srcPath)
        try {
            $json = Protect-VaultBytes -plainBytes $plain -pwBytes $pwBytes
            Write-AtomicFile -path $dstPath -bytes ([System.Text.Encoding]::UTF8.GetBytes($json))
        } finally {
            [Array]::Clear($plain, 0, $plain.Length)
        }
    } finally {
        [Array]::Clear($pwBytes, 0, $pwBytes.Length)
    }
    if ($deleteSrc) {
        Remove-FileSecure $srcPath
    }
}

function Invoke-Decrypt([System.Security.SecureString]$secPass, [string]$srcVault, [string]$dstPlain, [bool]$removeVaultAfter) {
    if (-not (Test-Path -LiteralPath $srcVault)) {
        throw "Vault file not found: $srcVault"
    }
    $pwBytes = ConvertFrom-SecureStringToBytes $secPass
    try {
        $vaultJson = [System.IO.File]::ReadAllText($srcVault, [System.Text.Encoding]::UTF8)
        $plain = Unprotect-VaultJson -jsonText $vaultJson -pwBytes $pwBytes
        try {
            Write-AtomicFile -path $dstPlain -bytes $plain
        } finally {
            [Array]::Clear($plain, 0, $plain.Length)
        }
    } finally {
        [Array]::Clear($pwBytes, 0, $pwBytes.Length)
    }
    if ($removeVaultAfter) {
        Remove-FileSecure $srcVault
    }
}

switch ($Action) {
    "status" {
        # Emit on Success stream (Write-Output), NEVER Write-Host, so GUI & callers capture it cleanly!
        Write-Output (Get-VaultState)
        exit 0
    }
    "verify" {
        $src = if ($InFile) { $InFile } else { $VaultPath }
        if (-not (Test-Path -LiteralPath $src)) { throw "Vault file not found: $src" }
        $sec = if ($PassphraseSecure) { $PassphraseSecure } else { Read-Host "Enter vault passphrase" -AsSecureString }
        $pwBytes = ConvertFrom-SecureStringToBytes $sec
        try {
            $plain = Unprotect-VaultJson -jsonText ([System.IO.File]::ReadAllText($src, [System.Text.Encoding]::UTF8)) -pwBytes $pwBytes
            [Array]::Clear($plain, 0, $plain.Length)
        } finally {
            [Array]::Clear($pwBytes, 0, $pwBytes.Length)
        }
        exit 0
    }
    "encrypt" {
        $src = if ($InFile)  { $InFile }  else { $PlainPath }
        $dst = if ($OutFile) { $OutFile } else { $VaultPath }
        $sec = if ($PassphraseSecure) { $PassphraseSecure } else { Read-NewPassphraseSecure }
        Invoke-Lock -secPass $sec -srcPath $src -dstPath $dst -deleteSrc:$false
        Write-Host "[Hermes Angel Vault] Encrypted token saved to $dst" -ForegroundColor Green
        exit 0
    }
    "lock" {
        $src = if ($InFile)  { $InFile }  else { $PlainPath }
        $dst = if ($OutFile) { $OutFile } else { $VaultPath }
        $sec = if ($PassphraseSecure) { $PassphraseSecure } else { Read-NewPassphraseSecure }
        Write-Host "[Hermes Angel Vault] Deriving AES-256 key (PBKDF2-SHA256 x600k)..." -ForegroundColor Cyan
        Invoke-Lock -secPass $sec -srcPath $src -dstPath $dst -deleteSrc:$true
        Write-Host "[Hermes Angel Vault] LOCKED! Plaintext token wiped; vault saved at $dst" -ForegroundColor Green
        exit 0
    }
    "decrypt" {
        $src = if ($InFile)  { $InFile }  else { $VaultPath }
        $dst = if ($OutFile) { $OutFile } else { $PlainPath }
        $sec = if ($PassphraseSecure) { $PassphraseSecure } else { Read-Host "Enter Hermes Angel vault passphrase" -AsSecureString }
        Invoke-Decrypt -secPass $sec -srcVault $src -dstPlain $dst -removeVaultAfter:$RemoveVault
        exit 0
    }
    "unlock" {
        $src = if ($InFile)  { $InFile }  else { $VaultPath }
        $dst = if ($OutFile) { $OutFile } else { $PlainPath }
        $sec = if ($PassphraseSecure) { $PassphraseSecure } else { Read-Host "Enter vault passphrase to remove encryption" -AsSecureString }
        Write-Host "[Hermes Angel Vault] Verifying passphrase & decrypting..." -ForegroundColor Cyan
        Invoke-Decrypt -secPass $sec -srcVault $src -dstPlain $dst -removeVaultAfter:$true
        Write-Host "[Hermes Angel Vault] Vault removed; saved login restored to plaintext." -ForegroundColor Yellow
        exit 0
    }
    "change-passphrase" {
        if (-not (Test-Path -LiteralPath $VaultPath)) { throw "No vault exists at $VaultPath" }
        $oldSec = if ($OldPassphraseSecure) { $OldPassphraseSecure } else { Read-Host "Enter CURRENT vault passphrase" -AsSecureString }
        $oldBytes = ConvertFrom-SecureStringToBytes $oldSec
        try {
            Write-Host "[Hermes Angel Vault] Verifying current passphrase..." -ForegroundColor Cyan
            $plain = Unprotect-VaultJson -jsonText ([System.IO.File]::ReadAllText($VaultPath, [System.Text.Encoding]::UTF8)) -pwBytes $oldBytes
            try {
                $newSec = if ($PassphraseSecure) { $PassphraseSecure } else { Read-NewPassphraseSecure }
                $newBytes = ConvertFrom-SecureStringToBytes $newSec
                try {
                    if ($newBytes.Length -eq 0) { throw "New passphrase cannot be empty." }
                    Write-Host "[Hermes Angel Vault] Re-encrypting vault with new passphrase..." -ForegroundColor Cyan
                    $newJson = Protect-VaultBytes -plainBytes $plain -pwBytes $newBytes
                    Write-AtomicFile -path $VaultPath -bytes ([System.Text.Encoding]::UTF8.GetBytes($newJson))
                } finally {
                    [Array]::Clear($newBytes, 0, $newBytes.Length)
                }
            } finally {
                [Array]::Clear($plain, 0, $plain.Length)
            }
        } finally {
            [Array]::Clear($oldBytes, 0, $oldBytes.Length)
        }
        Write-Host "[Hermes Angel Vault] Vault passphrase updated cleanly!" -ForegroundColor Green
        exit 0
    }
    "wipe" {
        if (-not $Force) {
            Write-Host "WARNING: This permanently deletes your saved Hermes Cloud login tokens from this USB." -ForegroundColor Red
            $confirm = Read-Host "Type WIPE to confirm"
            if ($confirm -cne "WIPE") {
                Write-Host "Cancelled." -ForegroundColor Yellow
                exit 0
            }
        }
        Remove-FileSecure $PlainPath
        Remove-FileSecure $VaultPath
        Write-Host "[Hermes Angel Vault] Saved login tokens securely wiped from USB." -ForegroundColor Green
        exit 0
    }
    "menu" {
        $uiScript = Join-Path $PSScriptRoot "vault-ui.ps1"
        if ((-not $Console) -and (Test-Path -LiteralPath $uiScript)) {
            . $uiScript
            if (Show-AngelVaultManagerDialog -VaultScript $PSCommandPath -HermesHome $HermesHome) {
                exit 0
            }
        }
        $state = Get-VaultState
        Write-Host "=====================================================" -ForegroundColor Cyan
        Write-Host "  HERMES ANGEL  |  Portable Credential Vault Manager" -ForegroundColor Cyan
        Write-Host "=====================================================" -ForegroundColor Cyan
        Write-Host "  HERMES_HOME: $HermesHome"
        switch ($state) {
            "LOCKED"    { Write-Host "  Status:      LOCKED (AES-256 + HMAC-SHA256 encrypted at rest)" -ForegroundColor Green }
            "PLAINTEXT" { Write-Host "  Status:      UNENCRYPTED (plaintext login saved on USB)" -ForegroundColor Yellow }
            "MIXED"     { Write-Host "  Status:      WARNING - Both vault and plaintext token exist!" -ForegroundColor Red }
            "EMPTY"     { Write-Host "  Status:      NO SAVED LOGIN YET (sign into Hermes Light first)" -ForegroundColor DarkGray }
        }
        Write-Host "-----------------------------------------------------" -ForegroundColor DarkCyan
        Write-Host "  [1] Lock / Encrypt saved login with a passphrase"
        Write-Host "  [2] Change vault passphrase"
        Write-Host "  [3] Unlock / Remove vault encryption (instant launch)"
        Write-Host "  [4] Wipe saved login tokens completely from USB"
        Write-Host "  [Q] Quit"
        Write-Host ""
        $choice = Read-Host "Choose an option"
        try {
            switch ($choice.Trim().ToUpperInvariant()) {
                "1" {
                    if ($state -eq "EMPTY") {
                        Write-Host "Sign into Hermes Light first so a saved login exists to lock." -ForegroundColor Yellow
                    } elseif ($state -eq "LOCKED") {
                        Write-Host "Vault is already locked! Choose [2] to change the passphrase." -ForegroundColor Green
                    } else {
                        $sec = Read-NewPassphraseSecure
                        Write-Host "Encrypting with PBKDF2-HMAC-SHA256 (600,000 iterations) + AES-256..." -ForegroundColor Cyan
                        Invoke-Lock -secPass $sec -srcPath $PlainPath -dstPath $VaultPath -deleteSrc:$true
                        Write-Host "SUCCESS: Your Hermes Cloud login is now passphrase-locked on this USB!" -ForegroundColor Green
                    }
                }
                "2" { & $PSCommandPath -Action change-passphrase -HermesHome $HermesHome }
                "3" {
                    if ($state -ne "LOCKED" -and $state -ne "MIXED") {
                        Write-Host "No encrypted vault found." -ForegroundColor Yellow
                    } else {
                        & $PSCommandPath -Action unlock -HermesHome $HermesHome
                    }
                }
                "4" { & $PSCommandPath -Action wipe -HermesHome $HermesHome }
                default { Write-Host "Exiting." }
            }
        } catch {
            if ($_.Exception.Message -eq "INVALID_PASSPHRASE") {
                Write-Host "ERROR: Wrong passphrase (or vault file was modified)." -ForegroundColor Red
            } else {
                Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        Read-Host "`nPress Enter to close"
        exit 0
    }
}
