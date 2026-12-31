<#
.SYNOPSIS
  End-to-end verification suite for the standalone, Ventoy-free Hermes Angel USB stick.
#>
[CmdletBinding()]
param(
    [int]$DiskNumber = 1,
    [string]$UsbDrive = "D:"
)

$ErrorActionPreference = "Stop"
$driveLetter = $UsbDrive.TrimEnd('\', ':')
$usb = "${driveLetter}:\"
$failures = New-Object System.Collections.Generic.List[string]

function Check($label, [bool]$cond, $detail = "") {
    if ($cond) {
        Write-Host "[PASS] $label $(if($detail){"($detail)"})" -ForegroundColor Green
    } else {
        Write-Host "[FAIL] $label $(if($detail){"($detail)"})" -ForegroundColor Red
        $failures.Add("$label $detail")
    }
}

Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host "  HERMES ANGEL — NATIVE VENTOY-FREE USB VERIFICATION SUITE" -ForegroundColor Cyan
Write-Host "=================================================================" -ForegroundColor Cyan

# 1. Verify clean 4-partition native GPT layout (ZERO Ventoy!)
$disk = Get-Disk -Number $DiskNumber
$parts = Get-Partition -DiskNumber $DiskNumber | Sort-Object PartitionNumber
$vol = Get-Volume -DriveLetter $driveLetter

Check "Disk $DiskNumber is GPT Removable USB" ($disk.BusType -eq "USB" -and $disk.PartitionStyle -eq "GPT") "$($disk.FriendlyName)"
Check "Exactly 4 native partitions (HERMES_ANGEL + ANGEL_EFI + ANGEL_LIVE + writable)" ($parts.Count -eq 4) "count=$($parts.Count)"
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
foreach ($rel in @(
    "HermesAngel\README.md",
    "HermesAngel\Advanced\Launch-Admin.bat",
    "HermesAngel\Advanced\Launch-SafeGPU.bat",
    "HermesAngel\Advanced\Run-Quick-Triage.bat",
    "HermesAngel\bin\win-x64\app\hermes-light-canary.exe",
    "HermesAngel\bin\win-x64\app\resources\install-stamp.json",
    "HermesAngel\bin\win-arm64\app\hermes-light-canary.exe",
    "HermesAngel\bin\linux-x64\HermesLight-x86_64.AppImage",
    "HermesAngel\bin\linux-arm64\HermesLight-arm64.AppImage",
    "HermesAngel\bin\mac-arm64\HermesLight-mac-arm64.zip",
    "HermesAngel\data\user-data\win-x64\light-tools\git-2.56.1+1\bin\bash.exe",
    "HermesAngel\data\user-data\win-x64\light-tools\git-2.56.1+1\cmd\git.exe",
    "HermesAngel\data\user-data\win-x64\light-tools\cua-driver-0.82.1\cua-driver.exe",
    "HermesAngel\data\user-data\win-x64\light-ripgrep\rg.exe",
    "HermesAngel\data\user-data\win-x64\light-ripgrep\archive",
    "HermesAngel\data\user-data\win-arm64\light-tools\git-2.56.1+1\bin\bash.exe",
    "HermesAngel\data\user-data\win-arm64\light-tools\cua-driver-0.82.1\cua-driver.exe",
    "HermesAngel\tools\linux-x64\cua-driver-0.82.1\cua-driver",
    "HermesAngel\tools\linux-x64\ripgrep-15.2.0\rg",
    "HermesAngel\tools\linux-arm64\cua-driver-0.82.1\cua-driver",
    "HermesAngel\tools\mac-arm64\cua-driver-rs-0.82.1-darwin-universal.tar.gz",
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
    "HermesAngel\diagnostics\bin-win\angel-diag"
)) {
    $bytes = [System.IO.File]::ReadAllBytes((Join-Path $usb $rel))
    Check "LF line endings: $rel" (-not ($bytes -contains 13))
}

# 5. Live Diagnostics Triage straight off USB
$repoRoot = Split-Path $PSScriptRoot -Parent
$diagTestOut = Join-Path $repoRoot "build\verify-diag-out"
if (Test-Path $diagTestOut) { Remove-Item -Recurse -Force $diagTestOut }
& (Join-Path $usb "HermesAngel\diagnostics\angel-diag.ps1") -OutputRoot $diagTestOut
$mdReport = Get-ChildItem -Recurse -Filter "triage-report.md" $diagTestOut | Select-Object -First 1
$jsReport = Get-ChildItem -Recurse -Filter "triage-report.json" $diagTestOut | Select-Object -First 1
Check "Diagnostics Markdown report generated" ($null -ne $mdReport -and $mdReport.Length -gt 500)
Check "Diagnostics JSON report valid" ($null -ne $jsReport -and ($null -ne (Get-Content $jsReport.FullName -Raw | ConvertFrom-Json)))
Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $diagTestOut

# 6. Live Portable Launch Smoke Test directly off exFAT HERMES_ANGEL USB!
$exe = Join-Path $usb "HermesAngel\bin\win-x64\app\hermes-light-canary.exe"
$ud  = Join-Path $usb "HermesAngel\data\user-data\win-x64"
$hh  = Join-Path $usb "HermesAngel\data\hermes-home"
$tmp = Join-Path $usb "HermesAngel\data\tmp"

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $exe
$psi.Arguments = "--no-sandbox `"--user-data-dir=$ud`""
$psi.WorkingDirectory = Split-Path $exe -Parent
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.EnvironmentVariables["HERMES_HOME"] = $hh
$psi.EnvironmentVariables["HERMES_DESKTOP_USER_DATA_DIR"] = $ud
$psi.EnvironmentVariables["HERMES_DESKTOP_TMPDIR"] = $tmp

$proc = [System.Diagnostics.Process]::Start($psi)
$logPath = Join-Path $hh "logs\desktop.log"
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

Check "Hermes Light booted cleanly directly off HERMES_ANGEL exFAT USB" $alive
Check "Desktop log reached bootstrap.choice on USB" $bootedChoice
Check "Shared gateway-connections.json created in USB HERMES_HOME" (Test-Path (Join-Path $hh "gateway-connections.json"))
Check "Zero host AppData/LocalAppData footprint" (
    (-not (Test-Path "$env:APPDATA\Hermes Light Canary")) -and
    (-not (Test-Path "$env:APPDATA\HermesLight")) -and
    (-not (Test-Path "$env:LOCALAPPDATA\hermes"))
)

$bashVer = & (Join-Path $ud "light-tools\git-2.56.1+1\bin\bash.exe") --version 2>&1 | Select-Object -First 1
$rgVer   = & (Join-Path $ud "light-ripgrep\rg.exe") --version 2>&1 | Select-Object -First 1
$cuaVer  = & (Join-Path $ud "light-tools\cua-driver-0.82.1\cua-driver.exe") --version 2>&1 | Select-Object -First 1
Check "USB Portable Git Bash executes cleanly" ($bashVer -match "GNU bash") "$bashVer"
Check "USB Pre-staged ripgrep executes cleanly" ($rgVer -match "ripgrep 15\.2\.0") "$rgVer"
Check "USB Pre-staged cua-driver executes cleanly" ($cuaVer -match "cua-driver") "$cuaVer"

# Clean temporary smoke logs so USB ships spotless
Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $hh "logs"), (Join-Path $hh "gateway-connections.json"), (Join-Path $tmp "*")

Write-Host "`n=================================================================" -ForegroundColor Cyan
if ($failures.Count -eq 0) {
    Write-Host "  ALL NATIVE VENTOY-FREE VERIFICATION CHECKS PASSED (0 FAILURES)!" -ForegroundColor Green
    exit 0
} else {
    Write-Host "  VERIFICATION FAILED ($($failures.Count) FAILURE(S)):" -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "   - $f" -ForegroundColor Red }
    exit 1
}
