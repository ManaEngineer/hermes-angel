<#
.SYNOPSIS
  Convert the plugged-in USB drive into a standalone, Ventoy-free, direct-booting
  Hermes Angel plug-and-play USB stick (requires Administrator / UAC).
.DESCRIPTION
  Creates a clean 4-partition GPT layout on the target removable USB disk:
    Part 1: HERMESANGEL (exFAT, visible in Windows/macOS/Linux — Portable Host Mode + shared data + reports)
    Part 2: ANGEL_EFI   (128 MB FAT32 EFI System Partition — hidden, Microsoft-signed Ubuntu Secure Boot)
    Part 3: ANGEL_LIVE  (4352 MB ext4 — hidden, 4-layer Hermes Angel Rescue OS)
    Part 4: writable    (~6 GB ext4 — hidden, native Ubuntu casper persistence)
#>
[CmdletBinding()]
param(
    [int]$DiskNumber = -1,
    [string]$DriveLetter = "D",
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"

$root       = Split-Path $PSScriptRoot -Parent
$logFile    = Join-Path $root "build\flash-native-usb.log"
$statusFile = Join-Path $root "build\flash-native-usb.status"
Remove-Item -Force -ErrorAction SilentlyContinue $logFile, $statusFile
Start-Transcript -Path $logFile -Force | Out-Null

$exitCode = 0
try {
    # Ensure elevated Administrator privileges
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        throw "This script must be run as Administrator (double-click Flash-Hermes-Angel-USB.bat to trigger UAC)."
    }

    $imgDir  = Join-Path $root "build\native-usb"
    $stage   = Join-Path $root "build\portable-stage"
    $efiImg  = Join-Path $imgDir "angel-efi.img"
    $liveImg = Join-Path $imgDir "angel-live.ext4.img"
    $writImg = Join-Path $imgDir "angel-writable.ext4.img"

    foreach ($f in @($efiImg, $liveImg, $writImg)) {
        if (-not (Test-Path $f)) { throw "Missing native USB image: $f" }
    }

    # Interactive safe USB disk picker when -DiskNumber is not explicitly passed
    $interactive = ($DiskNumber -lt 0)
    if ($interactive) {
        $usbDisks = Get-Disk | Where-Object { $_.BusType -eq "USB" -and (-not $_.IsSystem) -and (-not $_.IsBoot) }
        if (-not $usbDisks) {
            throw "No removable USB disks found. Plug in a 16+ GB USB flash drive and try again."
        }
        Write-Host "`nDetected Removable USB Disks:" -ForegroundColor Cyan
        $usbDisks | Format-Table Number, FriendlyName, @{N='SizeGB';E={[math]::Round($_.Size/1GB,2)}}, PartitionStyle, OperationalStatus -AutoSize
        $picked = Read-Host "Enter the Disk Number to ERASE and flash with Hermes Angel"
        if ($picked -notmatch '^\d+$') { throw "Invalid disk number: '$picked'" }
        $DiskNumber = [int]$picked
        $letterIn = Read-Host "Drive letter for the visible HERMESANGEL partition [default: $DriveLetter]"
        if ($letterIn -and $letterIn -match '^[A-Za-z]$') { $DriveLetter = $letterIn.ToUpper() }
    }

    # Strict safety gates — NEVER touch internal NVMe/OS disks!
    $disk = Get-Disk -Number $DiskNumber -ErrorAction Stop
    if ($disk.BusType -ne "USB") {
        throw "SAFETY ABORT: Disk $DiskNumber BusType is '$($disk.BusType)', NOT 'USB'!"
    }
    if ($disk.IsSystem -or $disk.IsBoot) {
        throw "SAFETY ABORT: Disk $DiskNumber is marked System/Boot!"
    }
    if ($disk.Size -lt 14GB -or $disk.Size -gt 128GB) {
        throw "SAFETY ABORT: Disk $DiskNumber size ($([math]::Round($disk.Size/1GB,2)) GB) is outside expected 14-128 GB USB stick range!"
    }
    if ($interactive) {
        Write-Host ("`nWARNING: ALL DATA ON DISK {0} ({1}, {2:N2} GB) WILL BE PERMANENTLY ERASED!" -f $disk.Number, $disk.FriendlyName, ($disk.Size/1GB)) -ForegroundColor Yellow
        $confirm = Read-Host "Type YES to confirm"
        if ($confirm -cne "YES") { throw "Cancelled by user." }
    }

    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host "  HERMES ANGEL — NATIVE VENTOY-FREE USB FLASHER" -ForegroundColor Cyan
    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host ("  Target Disk:  Disk {0} - {1} ({2:N2} GB, BusType={3})" -f $disk.Number, $disk.FriendlyName, ($disk.Size/1GB), $disk.BusType)

    # Calculate partition sizes cleanly
    $efiSizeBytes  = 128MB
    $liveSizeBytes = 4352MB
    $writSizeBytes = 6144MB
    $usableBytes   = $disk.Size - 16MB
    $dataSizeBytes = $usableBytes - $efiSizeBytes - $liveSizeBytes - $writSizeBytes
    if ($dataSizeBytes -lt 4GB) {
        $writSizeBytes = 2048MB
        $dataSizeBytes = $usableBytes - $efiSizeBytes - $liveSizeBytes - $writSizeBytes
    }
    $dataSizeMB = [int64][math]::Floor($dataSizeBytes / 1MB)

    Write-Host ("  Part 1 (HERMESANGEL exFAT): {0:N2} GB (visible as {1}:)" -f ($dataSizeMB / 1024), $DriveLetter)
    Write-Host ("  Part 2 (ANGEL_EFI FAT32):   128 MB (hidden UEFI Secure Boot ESP)")
    Write-Host ("  Part 3 (ANGEL_LIVE ext4):   4.25 GB (hidden Rescue OS)")
    Write-Host ("  Part 4 (writable ext4):     ~{0:N2} GB (hidden native persistence)" -f ($writSizeBytes / 1GB))
    Write-Host "-----------------------------------------------------------------" -ForegroundColor DarkCyan

    Write-Host "`n[1/6] Wiping Ventoy and creating clean 4-partition GPT table on Disk $DiskNumber ..." -ForegroundColor Cyan
    $existingParts = Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue
    if ($existingParts) {
        Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:$false
        Start-Sleep -Seconds 2
    }
    $dAfter = Get-Disk -Number $DiskNumber
    if ($dAfter.PartitionStyle -eq "RAW") {
        Initialize-Disk -Number $DiskNumber -PartitionStyle GPT
    } elseif ($dAfter.PartitionStyle -ne "GPT") {
        Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:$false
        Start-Sleep -Seconds 2
        if ((Get-Disk -Number $DiskNumber).PartitionStyle -eq "RAW") {
            Initialize-Disk -Number $DiskNumber -PartitionStyle GPT
        }
    }
    Start-Sleep -Seconds 1

    # Create ALL 4 unformatted partitions FIRST (zero mounted volumes -> guarantees raw WriteFile succeeds cleanly!)
    $p1 = New-Partition -DiskNumber $DiskNumber -Size ($dataSizeMB * 1MB)
    $p2 = New-Partition -DiskNumber $DiskNumber -Size $efiSizeBytes  -GptType "{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}"
    $p3 = New-Partition -DiskNumber $DiskNumber -Size $liveSizeBytes -GptType "{0fc63daf-8483-4772-8e79-3d69d8477de4}"
    $p4 = New-Partition -DiskNumber $DiskNumber -UseMaximumSize      -GptType "{0fc63daf-8483-4772-8e79-3d69d8477de4}"

    Start-Sleep -Seconds 2
    # Ensure Part 1 has no auto-mounted letter during raw disk writes
    $p1Check = Get-Partition -DiskNumber $DiskNumber -PartitionNumber 1
    if ($p1Check.DriveLetter) {
        $p1Check | Remove-PartitionAccessPath -AccessPath "$($p1Check.DriveLetter):\" -ErrorAction SilentlyContinue
    }
    $parts = Get-Partition -DiskNumber $DiskNumber | Sort-Object PartitionNumber
    $parts | Format-Table PartitionNumber, DriveLetter, GptType, Offset, @{N='SizeMB';E={[math]::Round($_.Size/1MB,1)}} -AutoSize

    $p2Off = ($parts | Where-Object PartitionNumber -eq 2).Offset
    $p3Off = ($parts | Where-Object PartitionNumber -eq 3).Offset
    $p4Off = ($parts | Where-Object PartitionNumber -eq 4).Offset

    Write-Host "`n[2/6] Raw-writing ANGEL_EFI, ANGEL_LIVE, and writable partition images to Disk $DiskNumber ..." -ForegroundColor Cyan
    $writerPy = @"
import os, sys, ctypes, time

disk_num = int(sys.argv[1])
jobs = [
    ("ANGEL_EFI",  sys.argv[2], int(sys.argv[3])),
    ("ANGEL_LIVE", sys.argv[4], int(sys.argv[5])),
    ("writable",   sys.argv[6], int(sys.argv[7])),
]

GENERIC_READ  = 0x80000000
GENERIC_WRITE = 0x40000000
FILE_SHARE_READ  = 1
FILE_SHARE_WRITE = 2
OPEN_EXISTING = 3
FILE_FLAG_WRITE_THROUGH = 0x80000000
INVALID_HANDLE = ctypes.c_void_p(-1).value

kernel32 = ctypes.WinDLL('kernel32', use_last_error=True)
kernel32.CreateFileW.restype = ctypes.c_void_p
kernel32.SetFilePointerEx.argtypes = [ctypes.c_void_p, ctypes.c_longlong, ctypes.POINTER(ctypes.c_longlong), ctypes.c_uint32]
kernel32.WriteFile.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32), ctypes.c_void_p]
kernel32.ReadFile.argtypes  = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32), ctypes.c_void_p]
kernel32.FlushFileBuffers.argtypes = [ctypes.c_void_p]
kernel32.CloseHandle.argtypes = [ctypes.c_void_p]

path = f"\\\\.\\PhysicalDrive{disk_num}"
h = kernel32.CreateFileW(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, None, OPEN_EXISTING, FILE_FLAG_WRITE_THROUGH, None)
if h == INVALID_HANDLE or h is None:
    raise OSError(f"CreateFileW({path}) failed: winerr={ctypes.get_last_error()}")

try:
    CHUNK = 4 * 1024 * 1024
    for name, img_path, offset in jobs:
        sz = os.path.getsize(img_path)
        print(f"  -> Writing {name} ({sz/1048576:.1f} MiB) at byte offset {offset} ...", flush=True)
        new_pos = ctypes.c_longlong(0)
        if not kernel32.SetFilePointerEx(h, offset, ctypes.byref(new_pos), 0):
            raise OSError(f"SetFilePointerEx failed for {name}: winerr={ctypes.get_last_error()}")
        t0 = time.time()
        written_total = 0
        first_sector = b""
        with open(img_path, "rb") as f:
            while True:
                buf = f.read(CHUNK)
                if not buf:
                    break
                if not first_sector:
                    first_sector = buf[:4096]
                rem = len(buf) % 512
                if rem:
                    buf += b"\x00" * (512 - rem)
                w = ctypes.c_uint32(0)
                if not kernel32.WriteFile(h, buf, len(buf), ctypes.byref(w), None) or w.value != len(buf):
                    raise OSError(f"WriteFile failed for {name} at +{written_total}: winerr={ctypes.get_last_error()}")
                written_total += w.value
        kernel32.FlushFileBuffers(h)
        kernel32.SetFilePointerEx(h, offset, ctypes.byref(new_pos), 0)
        rb = ctypes.create_string_buffer(4096)
        r = ctypes.c_uint32(0)
        if not kernel32.ReadFile(h, rb, 4096, ctypes.byref(r), None) or rb.raw != first_sector:
            raise OSError(f"Read-back verification FAILED for {name}!")
        dt = max(0.1, time.time() - t0)
        print(f"  [OK] {name} written & header verified in {dt:.1f}s ({(written_total/1048576)/dt:.1f} MiB/s)", flush=True)
finally:
    kernel32.CloseHandle(h)
"@

    $tmpPy = Join-Path $root "build\raw-write-usb.py"
    Set-Content -Path $tmpPy -Value $writerPy -Encoding UTF8
    try {
        & python $tmpPy $DiskNumber $efiImg $p2Off $liveImg $p3Off $writImg $p4Off
        if ($LASTEXITCODE -ne 0) { throw "Raw partition write failed with exit code $LASTEXITCODE" }
    } finally {
        Remove-Item -Force -ErrorAction SilentlyContinue $tmpPy
    }

    Write-Host "`n[3/6] Formatting Partition 1 as HERMESANGEL (exFAT) and assigning ${DriveLetter}: ..." -ForegroundColor Cyan
    $p1Fresh = Get-Partition -DiskNumber $DiskNumber -PartitionNumber 1
    if ($p1Fresh.DriveLetter -ne $DriveLetter) {
        if ($p1Fresh.DriveLetter) {
            $p1Fresh | Remove-PartitionAccessPath -AccessPath "$($p1Fresh.DriveLetter):\" -ErrorAction SilentlyContinue
        }
        $p1Fresh | Set-Partition -NewDriveLetter $DriveLetter
    }
    Start-Sleep -Seconds 1
    Format-Volume -DriveLetter $DriveLetter -FileSystem exFAT -NewFileSystemLabel "HERMESANGEL" -Confirm:$false | Out-Null

    Write-Host "`n[4/6] Updating staged README-HERMES-ANGEL.md & angel-rescue.sh ..." -ForegroundColor Cyan
    Copy-Item -Path (Join-Path $root "src\README-USB.md") -Destination (Join-Path $stage "README-HERMES-ANGEL.md") -Force
    $arSrc = (Get-Content (Join-Path $root "src\diagnostics\angel-rescue.sh") -Raw) -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText((Join-Path $stage "HermesAngel\diagnostics\angel-rescue.sh"), $arSrc, (New-Object System.Text.UTF8Encoding($false)))

    Write-Host "`n[5/6] Syncing Hermes Angel Portable Host Suite onto ${DriveLetter}:\ (HERMESANGEL)..." -ForegroundColor Cyan
    $usb = "${DriveLetter}:\"
    foreach ($f in @(
        "Launch-Hermes-Angel.bat",
        "Launch-Hermes-Angel-Admin.bat",
        "Launch-Hermes-Angel-SafeGPU.bat",
        "Run-Quick-Triage.bat",
        "Launch-Hermes-Angel.sh",
        "Launch-Hermes-Angel.command",
        "README-HERMES-ANGEL.md"
    )) {
        Copy-Item -Path (Join-Path $stage $f) -Destination (Join-Path $usb $f) -Force
    }

    & robocopy (Join-Path $stage "HermesAngel") (Join-Path $usb "HermesAngel") /E /MT:16 /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed (exit $LASTEXITCODE)" }
    New-Item -ItemType Directory -Force -Path (Join-Path $usb "HermesAngel\reports") | Out-Null

    Write-Host "`n[6/6] Running End-to-End Native USB Verification Suite..." -ForegroundColor Cyan
    & (Join-Path $root "scripts\verify-usb-native.ps1") -DiskNumber $DiskNumber -UsbDrive "${DriveLetter}:"
    if ($LASTEXITCODE -ne 0) { throw "Post-flash verification reported failures (exit $LASTEXITCODE)" }

    $vol = Get-Volume -DriveLetter $DriveLetter
    Write-Host ("`n  Visible Drive: {0}: ({1}, {2}) - Used: {3:N2} GB | Free: {4:N2} GB | Total: {5:N2} GB" -f $vol.DriveLetter, $vol.FileSystemLabel, $vol.FileSystem, (($vol.Size - $vol.SizeRemaining)/1GB), ($vol.SizeRemaining/1GB), ($vol.Size/1GB)) -ForegroundColor Green
    Write-Host "`n=== NATIVE VENTOY-FREE HERMES ANGEL USB FLASH & VERIFICATION COMPLETE! ===" -ForegroundColor Green
    Set-Content -Path $statusFile -Value "OK" -Encoding UTF8
} catch {
    $exitCode = 1
    Set-Content -Path $statusFile -Value "FAILED: $_" -Encoding UTF8
    Write-Host "`n[ERROR] $_" -ForegroundColor Red
} finally {
    Stop-Transcript | Out-Null
    if (-not $NoPause) {
        Write-Host ""
        Read-Host "Press Enter to close this window"
    }
    exit $exitCode
}
