<#
.SYNOPSIS
  Hermes Angel - Zero-Dependency Windows Diagnostic Triage Collector
.DESCRIPTION
  Collects read-only hardware, OS, disk/SMART, crash dump, event log, driver,
  network, process, and startup telemetry into a timestamped report directory
  (Markdown + BOM-free JSON) for rapid human or Hermes Agent analysis.
#>
[CmdletBinding()]
param(
    [string]$OutputRoot = "",
    [int]$EventHours = 48,
    [switch]$OpenReport
)

$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

function Safe-Run {
    param([scriptblock]$Block, $Fallback = $null)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Stop"
    try {
        $res = & $Block
        if ($null -eq $res) { return $Fallback }
        return $res
    } catch {
        return $Fallback
    } finally {
        $ErrorActionPreference = $prev
    }
}

# Resolve report root: explicit param > ANGEL_REPORTS_DIR > USB sibling > TEMP
if (-not $OutputRoot) {
    if ($env:ANGEL_REPORTS_DIR) {
        $OutputRoot = $env:ANGEL_REPORTS_DIR
    } elseif ($PSScriptRoot) {
        $OutputRoot = Join-Path (Split-Path $PSScriptRoot -Parent) "reports"
    } else {
        $OutputRoot = Join-Path $env:TEMP "hermes-angel-reports"
    }
}

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$hostName = $env:COMPUTERNAME
$reportDir = Join-Path $OutputRoot "$hostName-$timestamp"
try {
    New-Item -ItemType Directory -Force -Path $reportDir -ErrorAction Stop | Out-Null
} catch {
    Write-Host "[Hermes Angel] WARNING: Could not write to '$OutputRoot' (read-only?); falling back to TEMP." -ForegroundColor Yellow
    $OutputRoot = Join-Path $env:TEMP "hermes-angel-reports"
    $reportDir = Join-Path $OutputRoot "$hostName-$timestamp"
    New-Item -ItemType Directory -Force -Path $reportDir -ErrorAction Stop | Out-Null
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Host "[Hermes Angel] Collecting Windows diagnostics for $hostName (Admin=$isAdmin)..." -ForegroundColor Cyan

# 1. OS & System Info
$os   = Safe-Run { Get-CimInstance Win32_OperatingSystem }
$cs   = Safe-Run { Get-CimInstance Win32_ComputerSystem }
$bios = Safe-Run { Get-CimInstance Win32_BIOS }
$cpu  = Safe-Run { Get-CimInstance Win32_Processor | Select-Object -First 1 }
$gpus = @(Safe-Run { @(Get-CimInstance Win32_VideoController | Select-Object Name, DriverVersion, DriverDate, Status, AdapterRAM) } @())
$uptime = if ($os -and $os.LastBootUpTime) { (Get-Date) - $os.LastBootUpTime } else { $null }

$osSummary = [ordered]@{
    ComputerName     = $hostName
    UserName         = "$env:USERDOMAIN\$env:USERNAME"
    IsElevatedAdmin  = $isAdmin
    Caption          = if ($os) { $os.Caption } else { "" }
    Version          = if ($os) { $os.Version } else { "" }
    BuildNumber      = if ($os) { $os.BuildNumber } else { "" }
    Architecture     = if ($os) { $os.OSArchitecture } else { "" }
    InstallDate      = if ($os -and $os.InstallDate) { $os.InstallDate.ToString("s") } else { "" }
    LastBootUpTime   = if ($os -and $os.LastBootUpTime) { $os.LastBootUpTime.ToString("s") } else { "" }
    UptimeHours      = if ($uptime) { [math]::Round($uptime.TotalHours, 2) } else { $null }
    Manufacturer     = if ($cs) { $cs.Manufacturer } else { "" }
    Model            = if ($cs) { $cs.Model } else { "" }
    TotalRAM_GB      = if ($cs -and $cs.TotalPhysicalMemory) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 2) } else { $null }
    FreeRAM_GB       = if ($os -and $os.FreePhysicalMemory) { [math]::Round($os.FreePhysicalMemory / 1MB, 2) } else { $null }
    BIOSVersion      = if ($bios) { $bios.SMBIOSBIOSVersion } else { "" }
    BIOSReleaseDate  = if ($bios -and $bios.ReleaseDate) { $bios.ReleaseDate.ToString("yyyy-MM-dd") } else { "" }
    CPU              = if ($cpu) { $cpu.Name } else { "" }
    CPUCores         = if ($cpu) { $cpu.NumberOfCores } else { $null }
    CPULogical       = if ($cpu) { $cpu.NumberOfLogicalProcessors } else { $null }
    CPULoadPercent   = if ($cpu) { $cpu.LoadPercentage } else { $null }
}

# 2. Storage, Volumes & Physical Disk Health (always wrapped in @(...) so 1-item collections never unwrap!)
$volumes = @(Safe-Run {
    @(Get-Volume | Where-Object { $_.DriveLetter -or $_.Size -gt 0 } | ForEach-Object {
        $freePct = if ($_.Size -gt 0) { [math]::Round(($_.SizeRemaining / $_.Size) * 100, 1) } else { 0 }
        [ordered]@{
            DriveLetter   = [string]$_.DriveLetter
            Label         = $_.FileSystemLabel
            FileSystem    = $_.FileSystem
            DriveType     = [string]$_.DriveType
            HealthStatus  = [string]$_.HealthStatus
            Size_GB       = [math]::Round($_.Size / 1GB, 2)
            Free_GB       = [math]::Round($_.SizeRemaining / 1GB, 2)
            FreePercent   = $freePct
        }
    })
} @())

$smartUnavailable = $false
$physicalDisks = @(Safe-Run {
    @(Get-PhysicalDisk | ForEach-Object {
        $disk = $_
        $rel = Safe-Run { $disk | Get-StorageReliabilityCounter } $null
        if ($null -eq $rel) { $script:smartUnavailable = $true }
        [ordered]@{
            FriendlyName         = $disk.FriendlyName
            MediaType            = [string]$disk.MediaType
            BusType              = [string]$disk.BusType
            HealthStatus         = [string]$disk.HealthStatus
            OperationalStatus    = [string]$disk.OperationalStatus
            Size_GB              = [math]::Round($disk.Size / 1GB, 2)
            Temperature_C        = if ($rel) { $rel.Temperature } else { $null }
            Wear_Pct             = if ($rel) { $rel.Wear } else { $null }
            ReadErrorsTotal      = if ($rel) { $rel.ReadErrorsTotal } else { $null }
            WriteErrorsTotal     = if ($rel) { $rel.WriteErrorsTotal } else { $null }
            PowerOnHours         = if ($rel) { $rel.PowerOnHours } else { $null }
        }
    })
} @())

# 3. Failing Devices / Driver Errors
$problemDevices = @(Safe-Run {
    @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 } | Select-Object Name, DeviceID, ConfigManagerErrorCode, Status)
} @())

# 4. Recent BSOD Minidumps & Crash Files (explicitly distinguish Access Denied vs 0 dumps)
$minidumps = @()
$minidumpNote = ""
$minidumpDir = Join-Path $env:SystemRoot "Minidump"
if (Test-Path -LiteralPath $minidumpDir) {
    try {
        $minidumps = @(Get-ChildItem -LiteralPath $minidumpDir -Filter "*.dmp" -ErrorAction Stop |
            Sort-Object LastWriteTime -Descending | Select-Object -First 15 | ForEach-Object {
                [ordered]@{ Name = $_.Name; LastWriteTime = $_.LastWriteTime.ToString("s"); Size_KB = [math]::Round($_.Length / 1KB, 1) }
            })
    } catch {
        $minidumpNote = if (-not $isAdmin) { "Requires Administrator privileges to inspect $minidumpDir." } else { "Could not read ${minidumpDir}: $($_.Exception.Message)" }
    }
}

# 5. System & Application Critical/Error Event Logs
$cutoff = (Get-Date).AddHours(-$EventHours)
$sysEvents = @(Safe-Run {
    @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1,2; StartTime = $cutoff } -MaxEvents 40 | ForEach-Object {
        [ordered]@{
            Time     = $_.TimeCreated.ToString("s")
            Level    = $_.LevelDisplayName
            Provider = $_.ProviderName
            Id       = $_.Id
            Message  = (($_.Message -replace '\s+', ' ').Trim())
        }
    })
} @())

$appEvents = @(Safe-Run {
    @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Level = 1,2; StartTime = $cutoff } -MaxEvents 25 | ForEach-Object {
        [ordered]@{
            Time     = $_.TimeCreated.ToString("s")
            Level    = $_.LevelDisplayName
            Provider = $_.ProviderName
            Id       = $_.Id
            Message  = (($_.Message -replace '\s+', ' ').Trim())
        }
    })
} @())

# 6. Network & Connectivity
$netAdapters = @(Safe-Run {
    @(Get-NetAdapter | Select-Object Name, InterfaceDescription, Status, LinkSpeed, MacAddress)
} @())
$ipConfigs = @(Safe-Run {
    @(Get-NetIPConfiguration | ForEach-Object {
        [ordered]@{
            Interface  = $_.InterfaceAlias
            IPv4       = ($_.IPv4Address.IPAddress -join ', ')
            Gateway    = ($_.IPv4DefaultGateway.NextHop -join ', ')
            DNS        = ($_.DNSServer.ServerAddresses -join ', ')
        }
    })
} @())
$pingCloudflare = [bool](Safe-Run { Test-Connection -ComputerName 1.1.1.1 -Count 1 -Quiet } $false)
$dnsLookup      = [bool](Safe-Run { [bool](Resolve-DnsName -Name "nousresearch.com" -QuickTimeout -ErrorAction Stop) } $false)

# 7. Top Processes (CPU & Memory - names only, no CLI secrets)
$topMem = @(Safe-Run {
    @(Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 15 | ForEach-Object {
        [ordered]@{
            Name    = $_.ProcessName
            Id      = $_.Id
            Mem_MB  = [math]::Round($_.WorkingSet64 / 1MB, 1)
            CPU_s   = if ($_.CPU) { [math]::Round($_.CPU, 1) } else { 0 }
        }
    })
} @())

# 8. Startup Commands & Pending Reboot Check
$startupItems = @(Safe-Run {
    @(Get-CimInstance Win32_StartupCommand | Select-Object Name, Command, Location, User)
} @())
$pendingReboot = (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending") -or
                 (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired")

# 9. Quick Anomaly Flags
$flags = New-Object System.Collections.Generic.List[string]
foreach ($v in $volumes) {
    if ($v.DriveType -eq "Fixed" -and $v.Size_GB -gt 0 -and $v.FreePercent -lt 10) {
        $flags.Add("LOW DISK SPACE: Drive $($v.DriveLetter): has only $($v.Free_GB) GB free ($($v.FreePercent)%)")
    }
    if ($v.HealthStatus -and $v.HealthStatus -ne "Healthy") {
        $flags.Add("VOLUME HEALTH: Drive $($v.DriveLetter): status is $($v.HealthStatus)")
    }
}
foreach ($d in $physicalDisks) {
    if ($d.HealthStatus -and $d.HealthStatus -ne "Healthy") {
        $flags.Add("DISK HEALTH: $($d.FriendlyName) reports $($d.HealthStatus) / $($d.OperationalStatus)")
    }
    if ($null -ne $d.Wear_Pct -and $d.Wear_Pct -ge 85) {
        $flags.Add("SSD WEAR HIGH: $($d.FriendlyName) wear is $($d.Wear_Pct)%")
    }
    if ($null -ne $d.Temperature_C -and $d.Temperature_C -ge 65) {
        $flags.Add("DISK HOT: $($d.FriendlyName) temperature is $($d.Temperature_C) C")
    }
}
if ($problemDevices.Count -gt 0) {
    $flags.Add("DRIVER/DEVICE ERRORS: $($problemDevices.Count) device(s) have non-zero Device Manager error codes")
}
if ($minidumps.Count -gt 0) {
    $flags.Add("BSOD MINIDUMPS FOUND: $($minidumps.Count) crash dump(s); latest at $($minidumps[0].LastWriteTime)")
}
if (-not $pingCloudflare) {
    $flags.Add("NETWORK: Cannot reach 1.1.1.1 (no IPv4 internet connectivity)")
} elseif (-not $dnsLookup) {
    $flags.Add("DNS FAILURE: Can reach 1.1.1.1, but DNS resolution for nousresearch.com failed")
}
if ($pendingReboot) {
    $flags.Add("PENDING REBOOT: Windows Update / CBS has a pending reboot")
}

# Build structured BOM-free JSON
$reportObj = [ordered]@{
    generated_at    = (Get-Date).ToString("o")
    tool            = "hermes-angel-diag-win"
    anomalies       = @($flags)
    system          = $osSummary
    gpus            = $gpus
    volumes         = $volumes
    physical_disks  = $physicalDisks
    smart_note      = if ($smartUnavailable -and -not $isAdmin) { "Run as Administrator for full SMART/reliability counters." } else { "" }
    problem_devices = $problemDevices
    minidumps       = $minidumps
    minidump_note   = $minidumpNote
    network         = [ordered]@{
        ping_1_1_1_1 = $pingCloudflare
        dns_ok       = $dnsLookup
        adapters     = $netAdapters
        ip_configs   = $ipConfigs
    }
    top_memory_processes = $topMem
    startup_items        = $startupItems
    pending_reboot       = $pendingReboot
    system_errors        = $sysEvents
    application_errors   = $appEvents
}

$jsonPath = Join-Path $reportDir "triage-report.json"
$mdPath   = Join-Path $reportDir "triage-report.md"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

[System.IO.File]::WriteAllText($jsonPath, ($reportObj | ConvertTo-Json -Depth 6) + "`n", $utf8NoBom)

# Build crisp Markdown report
$md = New-Object System.Text.StringBuilder
[void]$md.AppendLine("# Hermes Angel Diagnostic Report - $hostName")
[void]$md.AppendLine("")
[void]$md.AppendLine("- **Generated:** $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')")
[void]$md.AppendLine("- **Platform:** $($osSummary.Caption) ($($osSummary.Version), Build $($osSummary.BuildNumber), $($osSummary.Architecture))")
[void]$md.AppendLine("- **Hardware:** $($osSummary.Manufacturer) $($osSummary.Model) | $($osSummary.CPU) ($($osSummary.CPUCores)C/$($osSummary.CPULogical)T) | RAM: $($osSummary.FreeRAM_GB) GB free / $($osSummary.TotalRAM_GB) GB total")
[void]$md.AppendLine("- **BIOS:** $($osSummary.BIOSVersion) ($($osSummary.BIOSReleaseDate)) | **Uptime:** $($osSummary.UptimeHours) hrs | **Admin:** $isAdmin | **Pending Reboot:** $pendingReboot")
[void]$md.AppendLine("")
[void]$md.AppendLine("## Quick Anomaly Flags")
if ($flags.Count -eq 0) {
    [void]$md.AppendLine("- No critical automatic anomaly flags triggered.")
} else {
    foreach ($f in $flags) { [void]$md.AppendLine("- **$f**") }
}
[void]$md.AppendLine("")
[void]$md.AppendLine("## GPUs")
foreach ($g in $gpus) {
    [void]$md.AppendLine("- $($g.Name) | Driver: $($g.DriverVersion) | Status: $($g.Status)")
}
[void]$md.AppendLine("")
[void]$md.AppendLine("## Physical Disks & SMART/Reliability")
if ($smartUnavailable -and -not $isAdmin) {
    [void]$md.AppendLine("_Note: Some SMART/reliability counters require Administrator privileges (`Launch-Admin.bat`)._")
    [void]$md.AppendLine("")
}
[void]$md.AppendLine("| Disk | Media | Bus | Size (GB) | Health | Temp (C) | Wear (%) | ReadErr | WriteErr | Hours |")
[void]$md.AppendLine("|---|---|---|---|---|---|---|---|---|---|")
foreach ($d in $physicalDisks) {
    [void]$md.AppendLine("| $($d.FriendlyName) | $($d.MediaType) | $($d.BusType) | $($d.Size_GB) | $($d.HealthStatus) | $($d.Temperature_C) | $($d.Wear_Pct) | $($d.ReadErrorsTotal) | $($d.WriteErrorsTotal) | $($d.PowerOnHours) |")
}
[void]$md.AppendLine("")
[void]$md.AppendLine("## Volumes")
[void]$md.AppendLine("| Drive | Label | FS | Type | Size (GB) | Free (GB) | Free % | Health |")
[void]$md.AppendLine("|---|---|---|---|---|---|---|---|")
foreach ($v in $volumes) {
    [void]$md.AppendLine("| $($v.DriveLetter) | $($v.Label) | $($v.FileSystem) | $($v.DriveType) | $($v.Size_GB) | $($v.Free_GB) | $($v.FreePercent)% | $($v.HealthStatus) |")
}
[void]$md.AppendLine("")
[void]$md.AppendLine("## Device Manager Errors ($($problemDevices.Count))")
if ($problemDevices.Count -eq 0) {
    [void]$md.AppendLine("- None.")
} else {
    foreach ($p in $problemDevices) {
        [void]$md.AppendLine("- **$($p.Name)** (Code $($p.ConfigManagerErrorCode), $($p.Status)) - ``$($p.DeviceID)``")
    }
}
[void]$md.AppendLine("")
[void]$md.AppendLine("## Recent BSOD Minidumps ($($minidumps.Count))")
if ($minidumpNote) {
    [void]$md.AppendLine("- $minidumpNote")
} elseif ($minidumps.Count -eq 0) {
    [void]$md.AppendLine("- None found in ``$minidumpDir``.")
} else {
    foreach ($m in $minidumps) {
        [void]$md.AppendLine("- ``$($m.Name)`` - $($m.LastWriteTime) ($($m.Size_KB) KB)")
    }
}
[void]$md.AppendLine("")
[void]$md.AppendLine("## Network Connectivity")
[void]$md.AppendLine("- **Internet Ping (1.1.1.1):** $pingCloudflare | **DNS (nousresearch.com):** $dnsLookup")
foreach ($ip in $ipConfigs) {
    [void]$md.AppendLine("- **$($ip.Interface)**: IPv4=``$($ip.IPv4)`` GW=``$($ip.Gateway)`` DNS=``$($ip.DNS)``")
}
[void]$md.AppendLine("")
[void]$md.AppendLine("## Top Memory Processes")
[void]$md.AppendLine("| Process | PID | Memory (MB) | CPU (s) |")
[void]$md.AppendLine("|---|---|---|---|")
foreach ($pr in $topMem) {
    [void]$md.AppendLine("| $($pr.Name) | $($pr.Id) | $($pr.Mem_MB) | $($pr.CPU_s) |")
}
[void]$md.AppendLine("")
[void]$md.AppendLine("## System Critical/Error Events (Last ${EventHours}h - showing up to 40)")
if ($sysEvents.Count -eq 0) {
    [void]$md.AppendLine("- None.")
} else {
    foreach ($e in $sysEvents) {
        $msg = if ($e.Message.Length -gt 240) { $e.Message.Substring(0, 240) + "..." } else { $e.Message }
        [void]$md.AppendLine("- ``$($e.Time)`` [$($e.Level)] **$($e.Provider)** (ID $($e.Id)): $msg")
    }
}
[void]$md.AppendLine("")
[void]$md.AppendLine("## Application Critical/Error Events (Last ${EventHours}h - showing up to 25)")
if ($appEvents.Count -eq 0) {
    [void]$md.AppendLine("- None.")
} else {
    foreach ($e in $appEvents) {
        $msg = if ($e.Message.Length -gt 240) { $e.Message.Substring(0, 240) + "..." } else { $e.Message }
        [void]$md.AppendLine("- ``$($e.Time)`` [$($e.Level)] **$($e.Provider)** (ID $($e.Id)): $msg")
    }
}

[System.IO.File]::WriteAllText($mdPath, $md.ToString(), $utf8NoBom)

Write-Host "[Hermes Angel] Report saved to:" -ForegroundColor Green
Write-Host "  Markdown: $mdPath"
Write-Host "  JSON:     $jsonPath"
if ($flags.Count -gt 0) {
    Write-Host "`n[Hermes Angel] Anomaly Summary:" -ForegroundColor Yellow
    foreach ($f in $flags) { Write-Host "  ! $f" -ForegroundColor Yellow }
} else {
    Write-Host "`n[Hermes Angel] No critical automatic anomaly flags detected." -ForegroundColor Green
}

if ($OpenReport) {
    Start-Process notepad.exe -ArgumentList "`"$mdPath`""
}
