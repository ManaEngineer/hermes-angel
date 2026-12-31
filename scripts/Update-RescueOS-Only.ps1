<#
.SYNOPSIS
  Non-destructively update ONLY hidden Partition 3 (ANGEL_LIVE) on an already-flashed
  Hermes Angel USB stick — preserves D:\ (HERMESANGEL), saved logins, reports, and 'writable' persistence!
#>
[CmdletBinding()]
param(
    [int]$DiskNumber = 1,
    [string]$PythonExe = "python",
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw "Run as Administrator (or use Start-Process powershell -Verb RunAs to trigger UAC)."
}

$root    = Split-Path $PSScriptRoot -Parent
$logFile = Join-Path $root "build\update-rescue-os.log"
New-Item -ItemType Directory -Force -Path (Split-Path $logFile -Parent) | Out-Null
Start-Transcript -Path $logFile -Force | Out-Null

try {
$liveImg = Join-Path $root "build\native-usb\angel-live.ext4.img"
if (-not (Test-Path $liveImg)) { throw "Missing updated image: $liveImg" }

$disk = Get-Disk -Number $DiskNumber -ErrorAction Stop
if ($disk.BusType -ne "USB" -or $disk.IsSystem -or $disk.IsBoot) {
    throw "SAFETY ABORT: Disk $DiskNumber is not a removable non-system USB disk!"
}

$parts = Get-Partition -DiskNumber $DiskNumber | Sort-Object PartitionNumber
if ($parts.Count -ne 4 -or $parts[2].GptType -ne "{0fc63daf-8483-4772-8e79-3d69d8477de4}") {
    throw "SAFETY ABORT: Disk $DiskNumber does not match the expected 4-partition Hermes Angel layout!"
}

$p3 = $parts[2]
$imgSize = (Get-Item $liveImg).Length
if ($p3.Size -lt $imgSize) {
    throw "Partition 3 size ($($p3.Size)) is smaller than angel-live.ext4.img ($imgSize)!"
}

Write-Host "Updating hidden Partition 3 (ANGEL_LIVE) on Disk $DiskNumber (offset=$($p3.Offset), size=$([math]::Round($imgSize/1MB,1)) MiB)..." -ForegroundColor Cyan
Write-Host "Partition 1 (HERMESANGEL / saved logins) and Partition 4 (writable) are NOT touched!" -ForegroundColor Green

$writerPy = @"
import os, sys, ctypes, time
disk_num, img_path, offset = int(sys.argv[1]), sys.argv[2], int(sys.argv[3])
total_sz = os.path.getsize(img_path)
kernel32 = ctypes.WinDLL('kernel32', use_last_error=True)
kernel32.CreateFileW.restype = ctypes.c_void_p
kernel32.SetFilePointerEx.argtypes = [ctypes.c_void_p, ctypes.c_longlong, ctypes.POINTER(ctypes.c_longlong), ctypes.c_uint32]
kernel32.WriteFile.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32), ctypes.c_void_p]
kernel32.ReadFile.argtypes  = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32), ctypes.c_void_p]
kernel32.FlushFileBuffers.argtypes = [ctypes.c_void_p]
kernel32.CloseHandle.argtypes = [ctypes.c_void_p]
h = kernel32.CreateFileW(f"\\\\.\\PhysicalDrive{disk_num}", 0xC0000000, 3, None, 3, 0x80000000, None)
if h in (None, ctypes.c_void_p(-1).value):
    raise OSError(f"CreateFileW failed: winerr={ctypes.get_last_error()}")
try:
    pos = ctypes.c_longlong(0)
    if not kernel32.SetFilePointerEx(h, offset, ctypes.byref(pos), 0):
        raise OSError(f"SetFilePointerEx failed: winerr={ctypes.get_last_error()}")
    t0 = time.time(); written = 0; first = b""; last_block = b""; next_log = 512 * 1024 * 1024
    with open(img_path, "rb") as f:
        while buf := f.read(4 * 1024 * 1024):
            if not first: first = buf[:4096]
            rem = len(buf) % 512
            if rem: buf += b"\x00" * (512 - rem)
            if len(buf) >= 4096: last_block = buf[-4096:]
            w = ctypes.c_uint32(0)
            if not kernel32.WriteFile(h, buf, len(buf), ctypes.byref(w), None) or w.value != len(buf):
                raise OSError(f"WriteFile failed at +{written}: winerr={ctypes.get_last_error()}")
            written += w.value
            if written >= next_log:
                dt = max(0.1, time.time() - t0)
                print(f"  ... {written/1048576:.0f} / {total_sz/1048576:.0f} MiB ({(written/1048576)/dt:.1f} MiB/s)", flush=True)
                next_log += 512 * 1024 * 1024
    kernel32.FlushFileBuffers(h)
    kernel32.SetFilePointerEx(h, offset, ctypes.byref(pos), 0)
    rb = ctypes.create_string_buffer(4096); r = ctypes.c_uint32(0)
    if not kernel32.ReadFile(h, rb, 4096, ctypes.byref(r), None) or rb.raw != first:
        raise OSError("Header read-back verification FAILED!")
    if last_block and written >= 4096:
        kernel32.SetFilePointerEx(h, offset + written - 4096, ctypes.byref(pos), 0)
        rb2 = ctypes.create_string_buffer(4096); r2 = ctypes.c_uint32(0)
        if not kernel32.ReadFile(h, rb2, 4096, ctypes.byref(r2), None) or rb2.raw != last_block:
            raise OSError("Tail read-back verification FAILED!")
    dt = max(0.1, time.time() - t0)
    print(f"[OK] ANGEL_LIVE updated & header+tail verified in {dt:.1f}s ({(written/1048576)/dt:.1f} MiB/s)", flush=True)
finally:
    kernel32.CloseHandle(h)
"@
$tmpPy = Join-Path $root "build\raw-update-live.py"
Set-Content -Path $tmpPy -Value $writerPy -Encoding UTF8
try {
    & $PythonExe $tmpPy $DiskNumber $liveImg $p3.Offset
    if ($LASTEXITCODE -ne 0) { throw "Raw update failed ($LASTEXITCODE)" }
} finally {
    Remove-Item -Force -ErrorAction SilentlyContinue $tmpPy
}
} finally {
    Stop-Transcript | Out-Null
}
if (-not $NoPause) { Read-Host "`nDone! Press Enter to close" }
