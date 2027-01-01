<#
.SYNOPSIS
  End-to-end verification suite for the standalone, Ventoy-free Hermes Angel USB stick.
  Reads expected versions dynamically from versions.json and runs a non-destructive smoke test
  (never deletes existing saved logins in HERMES_HOME).
#>
[CmdletBinding()]
param(
    [int]$DiskNumber = 1,
    [string]$UsbDrive = "D:"
)

$ErrorActionPreference = "Stop"
$driveLetter = $UsbDrive.TrimEnd('\', ':')
$usb = "${driveLetter}:\"
$repoRoot = Split-Path $PSScriptRoot -Parent
$versions = Get-Content (Join-Path $repoRoot "versions.json") -Raw | ConvertFrom-Json
$gitVer = $versions.tools.git.version
$cuaVer = $versions.tools.cua_driver.version
$rgVer  = $versions.tools.ripgrep.version
$cuaMacArchive = $versions.tools.cua_driver.artifacts.'mac-arm64'.filename
$failures = New-Object System.Collections.Generic.List[string]

function Check($label, [bool]$cond, $detail = "") {
    if ($cond) {
        Write-Host "[PASS] $label $(if($detail){"($detail)"})" -ForegroundColor Green
    } else {
        Write-Host "[FAIL] $label $(if($detail){"($detail)"})" -ForegroundColor Red
        $failures.Add("$label $detail")
    }
}

function Find-LightExe([string]$appDir) {
    return Get-ChildItem -Path $appDir -Filter "*.exe" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^(hermes[- ]?light.*\.exe)$' } |
        Select-Object -First 1
}

Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host "  HERMES ANGEL — NATIVE VENTOY-FREE USB VERIFICATION SUITE" -ForegroundColor Cyan
Write-Host "=================================================================" -ForegroundColor Cyan

# 1. Verify clean 4-partition native GPT layout (ZERO Ventoy!)
$disk = Get-Disk -Number $DiskNumber
$parts = Get-Partition -DiskNumber $DiskNumber | Sort-Object PartitionNumber
$vol = Get-Volume -DriveLetter $driveLetter

Check "Disk $DiskNumber is GPT Removable USB" ($disk.BusType -eq "USB" -and $disk.PartitionStyle -eq "GPT") "$($disk.FriendlyName)"
Check "Exactly 4 native partitions (HERMESANGEL + ANGEL_EFI + ANGEL_LIVE + writable)" ($parts.Count -eq 4) "count=$($parts.Count)"
Check "Partition 1 labeled HERMESANGEL (exFAT)" ($vol.FileSystemLabel -eq "HERMESANGEL" -and $vol.FileSystem -eq "exFAT") "$([math]::Round($vol.SizeRemaining/1GB,2)) GB free"
Check "Partition 2 is hidden GPT EFI System Partition" (($parts[1].GptType -eq "{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}") -and (-not $parts[1].DriveLetter))
Check "Partition 3 is hidden Linux ANGEL_LIVE partition" (($parts[2].GptType -eq "{0fc63daf-8483-4772-8e79-3d69d8477de4}") -and (-not $parts[2].DriveLetter))
Check "Partition 4 is hidden Linux writable persistence partition" (($parts[3].GptType -eq "{0fc63daf-8483-4772-8e79-3d69d8477de4}") -and (-not $parts[3].DriveLetter))
Check "No Ventoy directory or ISO clutter on $usb" ((-not (Test-Path (Join-Path $usb "ventoy"))) -and (-not (Test-Path (Join-Path $usb "ubuntu-24.04.5.1-desktop-amd64.iso"))))

# 2. Clean USB root (1 launcher per OS) & Advanced folder
foreach ($f in @(
    "Hermes-Angel-Windows.bat",
    "Hermes-Angel-macOS.command",
    "Hermes-Angel-Linux.sh"
)) {
    $p = Join-Path $usb $f
    Check "USB root launcher: $f" (Test-Path $p)
}
$rootItems = (Get-ChildItem $usb).Count
Check "USB root is clutter-free (<= 4 items)" ($rootItems -le 4) "count=$rootItems"

# 3. Portable platform binaries, advanced launchers & pre-staged Light tools
$win64Exe = Find-LightExe (Join-Path $usb "HermesAngel\bin\win-x64\app")
$winArmExe = Find-LightExe (Join-Path $usb "HermesAngel\bin\win-arm64\app")
Check "Staged Windows x64 Hermes Light executable" ($null -ne $win64Exe) $(if($win64Exe){$win64Exe.Name})
Check "Staged Windows ARM64 Hermes Light executable" ($null -ne $winArmExe) $(if($winArmExe){$winArmExe.Name})

foreach ($rel in @(
    "HermesAngel\README.md",
    "HermesAngel\Advanced\Launch-Admin.bat",
    "HermesAngel\Advanced\Launch-SafeGPU.bat",
    "HermesAngel\Advanced\Launch-Ephemeral.bat",
    "HermesAngel\Advanced\Manage-Vault.bat",
    "HermesAngel\Advanced\Run-Quick-Triage.bat",
    "HermesAngel\vault\vault.ps1",
    "HermesAngel\vault\vault-ui.ps1",
    "HermesAngel\vault\relock-watcher.ps1",
    "HermesAngel\vault\hermes-angel.ico",
    "HermesAngel\vault\vault.sh",
    "HermesAngel\bin\win-x64\app\resources\install-stamp.json",
    "HermesAngel\bin\linux-x64\HermesLight-x86_64.AppImage",
    "HermesAngel\bin\linux-arm64\HermesLight-arm64.AppImage",
    "HermesAngel\bin\mac-arm64\HermesLight-mac-arm64.zip",
    "HermesAngel\data\user-data\win-x64\light-tools\git-$gitVer\bin\bash.exe",
    "HermesAngel\data\user-data\win-x64\light-tools\git-$gitVer\cmd\git.exe",
    "HermesAngel\data\user-data\win-x64\light-tools\cua-driver-$cuaVer\cua-driver.exe",
    "HermesAngel\data\user-data\win-x64\light-ripgrep\rg.exe",
    "HermesAngel\data\user-data\win-x64\light-ripgrep\archive",
    "HermesAngel\data\user-data\win-arm64\light-tools\git-$gitVer\bin\bash.exe",
    "HermesAngel\data\user-data\win-arm64\light-tools\cua-driver-$cuaVer\cua-driver.exe",
    "HermesAngel\tools\linux-x64\cua-driver-$cuaVer\cua-driver",
    "HermesAngel\tools\linux-x64\ripgrep-$rgVer\rg",
    "HermesAngel\tools\linux-arm64\cua-driver-$cuaVer\cua-driver",
    "HermesAngel\tools\mac-arm64\$cuaMacArchive",
    "HermesAngel\diagnostics\angel-diag.ps1",
    "HermesAngel\diagnostics\angel-diag.sh",
    "HermesAngel\diagnostics\angel-rescue.sh",
    "HermesAngel\diagnostics\bin-win\angel-diag",
    "HermesAngel\diagnostics\bin-win\angel-diag.cmd",
    "HermesAngel\skills\hermes-angel-troubleshooter\SKILL.md",
    "HermesAngel\manifest.json"
)) {
    Check "Staged asset: $rel" (Test-Path (Join-Path $usb $rel))
}

# 4. Pure LF line endings on POSIX scripts
foreach ($rel in @(
    "Hermes-Angel-Linux.sh",
    "Hermes-Angel-macOS.command",
    "HermesAngel\diagnostics\angel-diag.sh",
    "HermesAngel\diagnostics\angel-rescue.sh",
    "HermesAngel\diagnostics\bin-win\angel-diag",
    "HermesAngel\vault\vault.sh"
)) {
    $bytes = [System.IO.File]::ReadAllBytes((Join-Path $usb $rel))
    Check "LF line endings: $rel" (-not ($bytes -contains 13))
}

# 5. Live Diagnostics Triage straight off USB
$diagTestOut = Join-Path $repoRoot "build\verify-diag-out"
if (Test-Path $diagTestOut) { Remove-Item -Recurse -Force $diagTestOut }
& (Join-Path $usb "HermesAngel\diagnostics\angel-diag.ps1") -OutputRoot $diagTestOut
$mdReport = Get-ChildItem -Recurse -Filter "triage-report.md" $diagTestOut | Select-Object -First 1
$jsReport = Get-ChildItem -Recurse -Filter "triage-report.json" $diagTestOut | Select-Object -First 1
Check "Diagnostics Markdown report generated" ($null -ne $mdReport -and $mdReport.Length -gt 500)
Check "Diagnostics JSON report valid" ($null -ne $jsReport -and ($null -ne (Get-Content $jsReport.FullName -Raw | ConvertFrom-Json)))
Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $diagTestOut

# 6. Non-destructive Live Portable Launch Smoke Test directly off exFAT HERMESANGEL USB!
# Uses a scratch HERMES_HOME + userData copy so any saved logins on the USB are NEVER touched.
$smokeRoot = Join-Path $repoRoot "build\verify-smoke-tmp"
if (Test-Path $smokeRoot) { Remove-Item -Recurse -Force $smokeRoot }
$smokeHH  = Join-Path $smokeRoot "hermes-home"
$smokeUD  = Join-Path $smokeRoot "user-data"
$smokeTmp = Join-Path $smokeRoot "tmp"
New-Item -ItemType Directory -Force -Path $smokeHH, $smokeUD, $smokeTmp | Out-Null

$exe = $win64Exe.FullName
$ud  = Join-Path $usb "HermesAngel\data\user-data\win-x64"

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $exe
$psi.Arguments = "--no-sandbox `"--user-data-dir=$smokeUD`""
$psi.WorkingDirectory = Split-Path $exe -Parent
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.EnvironmentVariables["HERMES_HOME"] = $smokeHH
$psi.EnvironmentVariables["HERMES_DESKTOP_USER_DATA_DIR"] = $smokeUD
$psi.EnvironmentVariables["HERMES_DESKTOP_TMPDIR"] = $smokeTmp

$proc = [System.Diagnostics.Process]::Start($psi)
$logPath = Join-Path $smokeHH "logs\desktop.log"
$bootedChoice = $false
for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep -Seconds 1
    if ($proc.HasExited) { break }
    if (Test-Path $logPath) {
        $lt = Get-Content $logPath -Raw -ErrorAction SilentlyContinue
        if ($lt -match "bootstrap\.choice") { $bootedChoice = $true; break }
    }
}
$alive = -not $proc.HasExited
if ($alive) {
    $proc.CloseMainWindow() | Out-Null
    Start-Sleep -Seconds 2
    if (-not $proc.HasExited) { $proc.Kill() }
}

Check "Hermes Light booted cleanly directly off HERMESANGEL exFAT USB" $alive
Check "Desktop log reached bootstrap.choice" $bootedChoice
Check "Shared gateway-connections.json created in isolated HERMES_HOME" (Test-Path (Join-Path $smokeHH "gateway-connections.json"))
Check "Zero host AppData/LocalAppData footprint" (
    (-not (Test-Path "$env:APPDATA\Hermes Light Canary")) -and
    (-not (Test-Path "$env:APPDATA\HermesLight")) -and
    (-not (Test-Path "$env:LOCALAPPDATA\hermes"))
)

$bashVer = & (Join-Path $ud "light-tools\git-$gitVer\bin\bash.exe") --version 2>&1 | Select-Object -First 1
$rgVerOut = & (Join-Path $ud "light-ripgrep\rg.exe") --version 2>&1 | Select-Object -First 1
$cuaVerOut = & (Join-Path $ud "light-tools\cua-driver-$cuaVer\cua-driver.exe") --version 2>&1 | Select-Object -First 1
Check "USB Portable Git Bash executes cleanly" ($bashVer -match "GNU bash") "$bashVer"
Check "USB Pre-staged ripgrep executes cleanly" ($rgVerOut -match ([regex]::Escape("ripgrep $rgVer"))) "$rgVerOut"
Check "USB Pre-staged cua-driver executes cleanly" ($cuaVerOut -match "cua-driver") "$cuaVerOut"

Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $smokeRoot

Write-Host "`n=================================================================" -ForegroundColor Cyan
if ($failures.Count -eq 0) {
    Write-Host "  ALL NATIVE VENTOY-FREE VERIFICATION CHECKS PASSED (0 FAILURES)!" -ForegroundColor Green
    exit 0
} else {
    Write-Host "  VERIFICATION FAILED ($($failures.Count) FAILURE(S)):" -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "   - $f" -ForegroundColor Red }
    exit 1
}
