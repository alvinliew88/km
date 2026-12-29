# ==============================================================================
# THE ONE SYSTEMS - Authorized Operations Terminal v2.1 (ASCII Safe Edition)
# ==============================================================================

# Global settings and state paths
$LauncherUrl = "https://raw.githubusercontent.com/alvinliew88/km/main/launcher.ps1"
$StateDir    = Join-Path $env:ProgramData "TheOneSystems"
$PidFile     = Join-Path $StateDir "updater.pid"
$BgScript    = Join-Path $StateDir "bg_updater.ps1"
$DefaultTimeoutSec = 300

# Enable TLS 1.2 (and TLS 1.3 if supported by this .NET runtime)
try {
    $secProto = [Net.SecurityProtocolType]::Tls12
    try { $secProto = $secProto -bor [Net.SecurityProtocolType]::Tls13 } catch {}
    [Net.ServicePointManager]::SecurityProtocol = $secProto
} catch {}

# 1. Clear PowerShell command history (Up-arrow history)
try {
    if (Get-Module PSReadLine) {
        [Microsoft.PowerShell.PSConsoleReadLine]::ClearHistory()
        $HistoryFilePath = (Get-PSReadLineOption).HistorySavePath
        if ($null -ne $HistoryFilePath -and (Test-Path -LiteralPath $HistoryFilePath)) {
            Clear-Content -Path $HistoryFilePath -Force -ErrorAction SilentlyContinue
        }
    }
} catch {}

# 2. Enforce Administrator elevation (prefers local file if testing locally)
$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try {
        if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
            Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs -ErrorAction Stop
        } else {
            Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm -Uri '$LauncherUrl' -UseBasicParsing | iex`"" -Verb RunAs -ErrorAction Stop
        }
    } catch {
        Write-Host "Administrator elevation was cancelled or failed: $($_.Exception.Message)" -ForegroundColor Red
        Start-Sleep -Seconds 3
    }
    exit
}

# 3. Best-effort foreground console window (silent fallback on Windows Terminal)
try {
    if (-not ([System.Management.Automation.PSTypeName]'TopWindowAPI').Type) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class TopWindowAPI {
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("kernel32.dll")]
    public static extern IntPtr GetConsoleWindow();
}
"@ -ErrorAction SilentlyContinue
    }
    $hWnd = [TopWindowAPI]::GetConsoleWindow()
    if ($hWnd -ne [IntPtr]::Zero) {
        [TopWindowAPI]::SetForegroundWindow($hWnd) | Out-Null
    }
} catch {}

# 4. Safe timeout input listener (filters control keys, supports password mask)
function Read-ConsoleInput {
    param (
        [string]$Prompt,
        [int]$Timeout = 300,
        [switch]$IsPassword
    )

    try {
        while ([console]::KeyAvailable) {
            [void][console]::ReadKey($true)
        }
    } catch {
        # Fallback for redirected or non-interactive hosts
        if ($IsPassword) {
            $sec = Read-Host -Prompt $Prompt -AsSecureString
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
            try { return [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        }
        return (Read-Host -Prompt $Prompt)
    }

    Write-Host $Prompt -NoNewline
    $inputStr = ""
    $start = Get-Date

    while ($true) {
        try {
            if ([console]::KeyAvailable) {
                $key = [console]::ReadKey($true)
                if ($key.Key -eq 'Enter') {
                    Write-Host ""
                    return $inputStr
                } elseif ($key.Key -eq 'Backspace') {
                    if ($inputStr.Length -gt 0) {
                        $inputStr = $inputStr.Substring(0, $inputStr.Length - 1)
                        Write-Host "`b `b" -NoNewline
                    }
                } elseif ($key.KeyChar -ne [char]0 -and -not [char]::IsControl($key.KeyChar)) {
                    $inputStr += $key.KeyChar
                    if ($IsPassword) { Write-Host "*" -NoNewline }
                    else { Write-Host $key.KeyChar -NoNewline }
                }
                $start = Get-Date
            }
        } catch {
            Write-Host ""
            return (Read-Host -Prompt $Prompt)
        }

        if ((Get-Date).Subtract($start).TotalSeconds -ge $Timeout) {
            Write-Host ""
            return $null
        }
        Start-Sleep -Milliseconds 50
    }
}

# 5. Minimal PIN / Password gate (change value below if deploying publicly)
Clear-Host
$ExpectedAuthCode = "8888"
$authCode = Read-ConsoleInput -Prompt "$ " -Timeout $DefaultTimeoutSec -IsPassword
if ($null -eq $authCode -or $authCode -ne $ExpectedAuthCode) {
    exit
}

# 6. Helper functions: update conflict guard and taskbar safety
function Test-SystemUpdateBusy {
    $reasons = New-Object System.Collections.Generic.List[string]

    # Check active background updater PID file created by Option [8]
    if (Test-Path -LiteralPath $PidFile) {
        $rawPid = (Get-Content -LiteralPath $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        $parsedPid = 0
        if ($rawPid -and [int]::TryParse($rawPid.Trim(), [ref]$parsedPid)) {
            $proc = Get-Process -Id $parsedPid -ErrorAction SilentlyContinue
            if ($proc) {
                [void]$reasons.Add("Option [8] Background Updater (PID $parsedPid)")
            } else {
                Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
            }
        } else {
            Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
        }
    }

    # Check OS servicing and driver install worker processes
    $busyNames = @("TiWorker", "drvinst", "wusa", "DISM", "setuphost", "ModernSetupHost")
    foreach ($name in $busyNames) {
        if (Get-Process -Name $name -ErrorAction SilentlyContinue) {
            [void]$reasons.Add($name)
        }
    }

    # Ignore idle msiexec /V service process; flag only active MSI installs
    try {
        $msiProcs = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='msiexec.exe'" -ErrorAction SilentlyContinue)
        foreach ($mp in $msiProcs) {
            $cmd = [string]$mp.CommandLine
            if ($cmd -and ($cmd -notmatch '(?i)\s/V\s*$')) {
                [void]$reasons.Add("msiexec (Active Installer)")
                break
            }
        }
    } catch {
        if ((@(Get-Process -Name "msiexec" -ErrorAction SilentlyContinue)).Count -gt 1) {
            [void]$reasons.Add("msiexec (Multiple Instances)")
        }
    }

    return ,$reasons.ToArray()
}

function Set-AutoRestartShellEnabled {
    $winlogonPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
    if (Test-Path $winlogonPath) {
        Set-ItemProperty -Path $winlogonPath -Name "AutoRestartShell" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    }
}

function Get-SessionExplorer {
    $mySession = (Get-Process -Id $PID).SessionId
    return @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $mySession })
}

function Start-ExplorerUnelevatedFallback {
    $explorerPath = Join-Path $env:WINDIR "explorer.exe"
    try {
        $runasPath = Join-Path $env:WINDIR "System32\runas.exe"
        if (Test-Path -LiteralPath $runasPath) {
            Start-Process -FilePath $runasPath -ArgumentList "/trustlevel:0x20000 `"$explorerPath`"" -WindowStyle Hidden -ErrorAction Stop
            Start-Sleep -Seconds 3
        }
    } catch {}

    if ((Get-SessionExplorer).Count -eq 0) {
        Write-Host "Taskbar is not running in this session." -ForegroundColor Red
        Write-Host "Manual recovery: Press Ctrl+Shift+Esc -> Run new task -> type 'explorer.exe' (leave Admin box unchecked)." -ForegroundColor Yellow
        return $false
    }
    return $true
}

function Ensure-ExplorerRunning {
    if ((Get-SessionExplorer).Count -gt 0) {
        return
    }
    # Give Winlogon a short grace window first (avoid racing driver resets)
    Start-Sleep -Seconds 3
    if ((Get-SessionExplorer).Count -gt 0) {
        return
    }
    Write-Host "Explorer not detected. Attempting safe non-elevated restore..." -ForegroundColor Yellow
    if (Start-ExplorerUnelevatedFallback) {
        Write-Host "Explorer & Taskbar restored." -ForegroundColor Green
    }
}

function Restart-ExplorerSafely {
    Set-AutoRestartShellEnabled

    $busy = Test-SystemUpdateBusy
    if ($busy.Count -gt 0) {
        Write-Host "Active update/installer detected ($($busy -join ', '))." -ForegroundColor Yellow
        Write-Host "Skipping Explorer restart to prevent losing Taskbar." -ForegroundColor Yellow
        Write-Host "Visual settings will apply automatically after the next restart." -ForegroundColor DarkGray
        return
    }

    $expProcs = Get-SessionExplorer
    foreach ($ep in $expProcs) {
        Stop-Process -Id $ep.Id -Force -ErrorAction SilentlyContinue
    }

    # Wait up to 8 seconds for Winlogon to restart Explorer at normal integrity
    $restored = $false
    for ($i = 0; $i -lt 8; $i++) {
        Start-Sleep -Seconds 1
        if ((Get-SessionExplorer).Count -gt 0) {
            $restored = $true
            break
        }
    }

    if (-not $restored) {
        Write-Host "Winlogon auto-restart delayed. Trying safe non-elevated restore..." -ForegroundColor Yellow
        $restored = Start-ExplorerUnelevatedFallback
    }

    if ($restored) {
        Write-Host "Explorer & Taskbar verified running." -ForegroundColor Green
    }
}

function Clear-TempFilesSafely {
    $busy = Test-SystemUpdateBusy
    if ($busy.Count -gt 0) {
        Write-Host "Active update/installer detected ($($busy -join ', '))." -ForegroundColor Yellow
        Write-Host "Skipping Temp cleanup to avoid deleting active installer files." -ForegroundColor Yellow
        return
    }
    Write-Host "Clearing System Temp Files..." -ForegroundColor Yellow
    Remove-Item -Path "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Path "$env:windir\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "Temp Cleanup Complete." -ForegroundColor Green
}

# 7. Core Optimization Suite (SysMain and WSearch intentionally preserved)
function Run-OptimizationSuite {
    Write-Host "===================================================" -ForegroundColor Cyan
    Write-Host "   THE ONE SYSTEMS - Safe Optimization Suite v2.1  " -ForegroundColor Cyan
    Write-Host "===================================================" -ForegroundColor Cyan

    Write-Host "[1/4] Enabling MMAgent Memory Compression..." -ForegroundColor Green
    if (Get-Command "Enable-MMAgent" -ErrorAction SilentlyContinue) {
        Enable-MMAgent -MemoryCompression -ErrorAction SilentlyContinue
        $sysMain = Get-Service -Name "SysMain" -ErrorAction SilentlyContinue
        if ($sysMain -and $sysMain.StartType -eq 'Disabled') {
            Write-Host "Note: SysMain is currently Disabled; Memory Compression works best with SysMain enabled." -ForegroundColor DarkGray
        } else {
            Write-Host "SysMain & Windows Search (WSearch) preserved for stability." -ForegroundColor DarkGray
        }
    } else {
        Write-Host "MMAgent cmdlet not available on this OS edition; skipping." -ForegroundColor DarkGray
    }

    Write-Host "[2/4] Disabling DiagTrack & Reducing Telemetry..." -ForegroundColor Green
    $diagSvc = Get-Service -Name "DiagTrack" -ErrorAction SilentlyContinue
    if ($diagSvc) {
        Stop-Service -Name "DiagTrack" -Force -ErrorAction SilentlyContinue
        Set-Service -Name "DiagTrack" -StartupType Disabled -ErrorAction SilentlyContinue
    }
    $diagPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection"
    if (-not (Test-Path $diagPath)) { New-Item -Path $diagPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $diagPath -Name "AllowTelemetry" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

    Write-Host "[3/4] Applying Performance Visual Effects..." -ForegroundColor Green
    $vfxPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects"
    $deskPath = "HKCU:\Control Panel\Desktop"
    $advPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    if (-not (Test-Path $vfxPath)) { New-Item -Path $vfxPath -Force -ErrorAction SilentlyContinue | Out-Null }
    if (-not (Test-Path $advPath)) { New-Item -Path $advPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $vfxPath -Name "VisualFXSetting" -Value 3 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $deskPath -Name "FontSmoothing" -Value "2" -Type String -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $advPath -Name "IconsOnly" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $advPath -Name "DropShadow" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue

    Write-Host "[4/4] Safely Restarting Explorer..." -ForegroundColor Green
    Restart-ExplorerSafely

    Write-Host "===================================================" -ForegroundColor Cyan
    Write-Host "   Optimization Complete!                          " -ForegroundColor Cyan
    Write-Host "===================================================" -ForegroundColor Cyan
}

# 8. Bloatware / Copilot / Optional OneDrive removal
function Run-BloatwareRemoval {
    param (
        [bool]$RemoveOneDrive = $false
    )

    Write-Host "Disabling Copilot Button & Policy..." -ForegroundColor Yellow
    $copilotPath = "HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot"
    $advPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    if (-not (Test-Path $copilotPath)) { New-Item -Path $copilotPath -Force -ErrorAction SilentlyContinue | Out-Null }
    if (-not (Test-Path $advPath)) { New-Item -Path $advPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $copilotPath -Name "TurnOffWindowsCopilot" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $advPath -Name "ShowCopilotButton" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

    if ($RemoveOneDrive) {
        Write-Host "Terminating and Uninstalling OneDrive..." -ForegroundColor Yellow
        Stop-Process -Name "OneDrive" -Force -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "OneDrive" -ErrorAction SilentlyContinue

        # Corrected architecture paths; run both independently if both exist
        $onedrive64 = "$env:SystemRoot\System32\OneDriveSetup.exe"
        $onedrive32 = "$env:SystemRoot\SysWOW64\OneDriveSetup.exe"
        if (Test-Path -LiteralPath $onedrive64) {
            Start-Process -FilePath $onedrive64 -ArgumentList "/uninstall" -Wait -NoNewWindow -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $onedrive32) {
            Start-Process -FilePath $onedrive32 -ArgumentList "/uninstall" -Wait -NoNewWindow -ErrorAction SilentlyContinue
        }
        Get-AppxPackage *OneDriveSync* -ErrorAction SilentlyContinue | Remove-AppxPackage -ErrorAction SilentlyContinue
    } else {
        Write-Host "Keeping OneDrive untouched (safer if user syncs Desktop/Documents)." -ForegroundColor DarkGray
    }

    Write-Host "Removing Social Media Bloatware (TikTok, Instagram, Facebook)..." -ForegroundColor Yellow
    Get-AppxPackage *TikTok* -ErrorAction SilentlyContinue | Remove-AppxPackage -ErrorAction SilentlyContinue
    Get-AppxPackage *Instagram* -ErrorAction SilentlyContinue | Remove-AppxPackage -ErrorAction SilentlyContinue
    Get-AppxPackage *Facebook* -ErrorAction SilentlyContinue | Remove-AppxPackage -ErrorAction SilentlyContinue
}

# 9. Standalone background updater builder (plain ASCII .ps1, no EncodedCommand)
function Start-SafeBackgroundUpdater {
    $busyNow = Test-SystemUpdateBusy
    if ($busyNow -match 'Option \[8\]') {
        Write-Host "Option [8] background updater is already running. Check the other PowerShell window." -ForegroundColor Yellow
        return
    }

    try {
        if (-not (Test-Path -LiteralPath $StateDir)) {
            New-Item -Path $StateDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
        }
    } catch {
        Write-Host "Failed to create updater directory ($StateDir): $($_.Exception.Message)" -ForegroundColor Red
        return
    }

    $updateScript = @'
# THE ONE SYSTEMS - Safe Background Updater v2.1 (ASCII Only)
$StateDir = Join-Path $env:ProgramData "TheOneSystems"
$PidFile  = Join-Path $StateDir "updater.pid"
$LogPath  = Join-Path $StateDir ("update_log_{0}.txt" -f (Get-Date -Format "yyyyMMdd_HHmmss"))

try {
    $secProto = [Net.SecurityProtocolType]::Tls12
    try { $secProto = $secProto -bor [Net.SecurityProtocolType]::Tls13 } catch {}
    [Net.ServicePointManager]::SecurityProtocol = $secProto
} catch {}

function Ensure-Explorer {
    $mySession = (Get-Process -Id $PID).SessionId
    $exp = @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $mySession })
    if ($exp.Count -gt 0) { return }
    Start-Sleep -Seconds 3
    $exp = @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $mySession })
    if ($exp.Count -gt 0) { return }
    Write-Host "Explorer stopped unexpectedly. Attempting safe non-elevated restore..." -ForegroundColor Yellow
    $runasPath = Join-Path $env:WINDIR "System32\runas.exe"
    $explorerPath = Join-Path $env:WINDIR "explorer.exe"
    try {
        if (Test-Path -LiteralPath $runasPath) {
            Start-Process -FilePath $runasPath -ArgumentList "/trustlevel:0x20000 `"$explorerPath`"" -WindowStyle Hidden -ErrorAction Stop
            Start-Sleep -Seconds 3
        }
    } catch {}
    $exp = @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $mySession })
    if ($exp.Count -eq 0) {
        Write-Host "Press Ctrl+Shift+Esc -> Run new task -> type 'explorer.exe' (Admin unchecked)." -ForegroundColor Red
    }
}

function Get-UpdateResultText {
    param([int]$Code)
    switch ($Code) {
        0 { return "NotStarted" }
        1 { return "InProgress" }
        2 { return "Succeeded" }
        3 { return "SucceededWithErrors" }
        4 { return "Failed" }
        5 { return "Aborted" }
        default { return "Code=$Code" }
    }
}

# Create PID lock and start log
try {
    if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -Path $StateDir -ItemType Directory -Force | Out-Null }
    Set-Content -LiteralPath $PidFile -Value "$PID" -Encoding ASCII -Force
} catch {}

try { Start-Transcript -Path $LogPath -Force | Out-Null } catch {}

$needReboot = $false

try {
    # Ensure Windows auto-restarts taskbar shell if Explorer crashes
    $winlogonPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
    if (Test-Path $winlogonPath) {
        Set-ItemProperty -Path $winlogonPath -Name "AutoRestartShell" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    }

    Write-Host "=========================================================" -ForegroundColor Cyan
    Write-Host "   THE ONE SYSTEMS - Safe Updater (WinGet + WU Filtered) " -ForegroundColor Cyan
    Write-Host "=========================================================" -ForegroundColor Cyan
    Write-Host "Closing the main launcher window will NOT stop this updater." -ForegroundColor DarkGray

    # Safety Pre-checks: Laptop battery & OS disk free space
    try {
        $batteries = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
        if ($batteries.Count -gt 0 -and ($batteries | Where-Object { $_.BatteryStatus -eq 1 })) {
            Write-Host "WARNING: Running on battery power. Plug in AC charger before installing updates!" -ForegroundColor Red
        }
    } catch {}

    try {
        $sysDrive = Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue
        if ($sysDrive) {
            $freeGB = [math]::Round($sysDrive.Free / 1GB, 1)
            Write-Host "System drive free space: $freeGB GB" -ForegroundColor DarkGray
            if ($freeGB -lt 10) {
                Write-Host "WARNING: Low disk space (< 10 GB). Windows updates may fail or hang." -ForegroundColor Red
            }
        }
    } catch {}

    # Detect running VPN or remote tools
    $remoteTools = @("openvpn", "openvpnconnect", "anydesk", "teamviewer", "rustdesk", "parsec", "tailscaled")
    $activeRemote = @()
    foreach ($rt in $remoteTools) {
        if (Get-Process -Name $rt -ErrorAction SilentlyContinue) { $activeRemote += $rt }
    }
    if ($activeRemote.Count -gt 0) {
        Write-Host "WARNING: Active VPN/Remote tool detected: $($activeRemote -join ', ')" -ForegroundColor Yellow
        Write-Host "Upgrading VPN or network software/drivers may disconnect your session." -ForegroundColor Yellow
    }

    # --- STEP 1/2: WinGet App Updates ---
    Write-Host "`n=== [1/2] App Updates via WinGet ===" -ForegroundColor Yellow
    if (-not (Get-Command "winget" -ErrorAction SilentlyContinue)) {
        Write-Host "WinGet is not installed on this PC. Skipping Step 1." -ForegroundColor Yellow
    } else {
        $runWg = (Read-Host "Run WinGet upgrade --all now? [Y/N] (N skips to Windows/Driver check)").Trim().ToUpper()
        if ($runWg -eq 'Y') {
            $wgArgs = @("upgrade", "--all", "--accept-source-agreements", "--accept-package-agreements")
            $wgHelp = ""
            try { $wgHelp = (winget upgrade --help 2>$null | Out-String) } catch {}
            if ($wgHelp -match "--disable-interactivity") {
                $wgArgs += "--disable-interactivity"
            }
            try {
                & winget @wgArgs
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "WinGet exited with code $LASTEXITCODE (some apps may be up-to-date, in use, or need rerun after App Installer update)." -ForegroundColor Yellow
                }
            } catch {
                Write-Host "WinGet error: $($_.Exception.Message)" -ForegroundColor Red
            }
            Ensure-Explorer
        } else {
            Write-Host "Skipped WinGet upgrades." -ForegroundColor DarkGray
        }
    }

    # --- STEP 2/2: Filtered Windows & Safe Driver Updates (Native COM API) ---
    Write-Host "`n=== [2/2] Safe Windows & Driver Check (Native Microsoft Update) ===" -ForegroundColor Yellow
    $session = New-Object -ComObject Microsoft.Update.Session
    $installerCheck = $session.CreateUpdateInstaller()
    if ($installerCheck.IsBusy) {
        Write-Host "Windows Update installer is already busy. Skipping Step 2 to avoid corruption." -ForegroundColor Red
        throw "WU_BUSY"
    }
    if ($installerCheck.RebootRequiredBeforeInstallation) {
        Write-Host "WARNING: Windows requires a restart to finish a previous update first." -ForegroundColor Yellow
        $cont = (Read-Host "Proceed checking anyway? [Y/N]").Trim().ToUpper()
        if ($cont -ne 'Y') { throw "WU_REBOOT_FIRST" }
    }

    $muId = "7971f918-a847-4430-9279-4a52d1efe18d"
    $muReady = $false
    try {
        $svcMgr = New-Object -ComObject Microsoft.Update.ServiceManager
        foreach ($svc in $svcMgr.Services) {
            if ($svc.ServiceID -eq $muId) { $muReady = $true; break }
        }
        if (-not $muReady) {
            $null = $svcMgr.AddService2($muId, 7, "")
            $muReady = $true
        }
    } catch {
        Write-Host "Microsoft Update service registration skipped (using default Windows Update): $($_.Exception.Message)" -ForegroundColor DarkGray
    }

    $searcher = $session.CreateUpdateSearcher()
    try { $searcher.Online = $true } catch {}
    if ($muReady) {
        $searcher.ServerSelection = 3
        $searcher.ServiceID = $muId
    } else {
        $searcher.ServerSelection = 0
    }

    Write-Host "Scanning for pending updates and drivers (this may take 1-3 minutes)..." -ForegroundColor Cyan
    $searchResult = $searcher.Search("IsInstalled=0 and IsHidden=0")
    if ($searchResult.ResultCode -ne 2) {
        Write-Host "Warning: Update search result code = $($searchResult.ResultCode)" -ForegroundColor Yellow
    }

    $safeList    = New-Object System.Collections.Generic.List[object]
    $skippedList = New-Object System.Collections.Generic.List[object]

    $fwPattern      = '(?i)\b(firmware|bios|uefi|insyde|phoenix\s*bios|capsule\s*update|embedded\s*controller|system\s*hardware\s*update|me\s*firmware|tpm\s*firmware|ssd\s*firmware|nvme\s*firmware|dock\s*firmware|thunderbolt\s*firmware)\b'
    $gpuPattern     = '(?i)(-\s*display\b|\bgraphics\b|\bgeforce\b|\bradeon\b|\bquadro\b|\bwddm\b|\bvideo\s*adapter\b|\bdisplay\s*adapter\b|\bintel.*(hd|uhd|iris|arc)\b)'
    $storagePattern = '(?i)(-\s*scsiadapter\b|-\s*hdc\b|\bintel\s*vmd\b|\brapid\s*storage\b|\brst\s*controller\b|\braid\s*controller\b|\bstorage\s*controller\b|\bnvme\s*controller\b)'
    $previewPattern = '(?i)(\bpreview\b|\bbeta\b|\binsider\b|\bfeature\s*update\b|^windows\s*1[01],?\s*version\s*2\dh\d)'

    foreach ($u in $searchResult.Updates) {
        $title = [string]$u.Title
        $desc = ""
        $drvClass = ""
        $catText = ""
        $sizeMB = 0
        $mayReboot = $false
        $needsInput = $false

        try { $desc = [string]$u.Description } catch {}
        try { $drvClass = [string]$u.DriverClass } catch {}
        try {
            $cats = @()
            foreach ($c in $u.Categories) { $cats += [string]$c.Name }
            $catText = $cats -join " | "
        } catch {}
        try { $sizeMB = [math]::Round(($u.MaxDownloadSize / 1MB), 1) } catch {}
        try { $mayReboot = ($u.InstallationBehavior.RebootBehavior -ne 0) } catch {}
        try { $needsInput = [bool]$u.InstallationBehavior.CanRequestUserInput } catch {}

        $skipReason = $null
        if ($catText -match '(?i)\b(firmware|bios|uefi)\b' -or $drvClass -match '(?i)firmware' -or $title -match $fwPattern -or $desc -match $fwPattern) {
            $skipReason = "Firmware/BIOS/UEFI (brick risk)"
        } elseif ($drvClass -match '(?i)display' -or $title -match $gpuPattern) {
            $skipReason = "Display/GPU driver (black screen/taskbar/BSOD risk)"
        } elseif ($drvClass -match '(?i)(scsiadapter|hdc|raid)' -or $title -match $storagePattern) {
            $skipReason = "Storage/RAID/VMD driver (boot BSOD risk)"
        } elseif ($title -match $previewPattern) {
            $skipReason = "Preview/Beta/Feature Upgrade (stability risk)"
        } elseif ($needsInput) {
            $skipReason = "Requires interactive user input"
        }

        if ($skipReason) {
            [void]$skippedList.Add([PSCustomObject]@{ Title = $title; Reason = $skipReason })
        } else {
            [void]$safeList.Add([PSCustomObject]@{ Update = $u; Title = $title; SizeMB = $sizeMB; MayReboot = $mayReboot })
        }
    }

    if ($skippedList.Count -gt 0) {
        Write-Host "`n--- SKIPPED (High-Risk / Excluded: $($skippedList.Count)) ---" -ForegroundColor Yellow
        foreach ($sk in $skippedList) {
            Write-Host "  [SKIP] $($sk.Title)" -ForegroundColor DarkYellow
            Write-Host "         Reason: $($sk.Reason)" -ForegroundColor DarkGray
        }
    }

    if ($safeList.Count -eq 0) {
        Write-Host "`nNo safe pending updates or drivers found." -ForegroundColor Green
    } else {
        Write-Host "`n--- SAFE UPDATES TO INSTALL ($($safeList.Count)) ---" -ForegroundColor Green
        for ($i = 0; $i -lt $safeList.Count; $i++) {
            $item = $safeList[$i]
            $rbTag = if ($item.MayReboot) { " [May need reboot]" } else { "" }
            Write-Host ("  [{0}] (Max est. {1} MB){2} {3}" -f ($i + 1), $item.SizeMB, $rbTag, $item.Title) -ForegroundColor White
            if ($activeRemote.Count -gt 0 -and $item.Title -match '(?i)\b(net|wifi|wi-fi|wireless|ethernet|lan)\b') {
                Write-Host "      Note: Network driver while VPN/remote tool is active." -ForegroundColor Yellow
            }
        }
        Write-Host "Note: 'Max est.' is Microsoft's upper bound, not actual download size." -ForegroundColor DarkGray

        $confirm = (Read-Host "`nInstall these $($safeList.Count) safe update(s)? [Y/N]").Trim().ToUpper()
        if ($confirm -eq 'Y') {
            $dlColl = New-Object -ComObject Microsoft.Update.UpdateColl
            foreach ($item in $safeList) {
                if (-not $item.Update.EulaAccepted) {
                    try { $item.Update.AcceptEula() } catch {}
                }
                [void]$dlColl.Add($item.Update)
            }

            Write-Host "`nDownloading approved updates (do not close this window)..." -ForegroundColor Cyan
            $downloader = $session.CreateUpdateDownloader()
            $downloader.Updates = $dlColl
            $dlResult = $downloader.Download()

            $instColl = New-Object -ComObject Microsoft.Update.UpdateColl
            $instTitles = New-Object System.Collections.Generic.List[string]
            for ($i = 0; $i -lt $dlColl.Count; $i++) {
                $uObj = $dlColl.Item($i)
                $dlRes = $null
                try { $dlRes = $dlResult.GetUpdateResult($i) } catch {}
                if ($uObj.IsDownloaded -or ($dlRes -and $dlRes.ResultCode -eq 2)) {
                    [void]$instColl.Add($uObj)
                    [void]$instTitles.Add($safeList[$i].Title)
                } else {
                    $rcText = if ($dlRes) { Get-UpdateResultText $dlRes.ResultCode } else { "Unknown" }
                    Write-Host "  [Download $rcText] $($safeList[$i].Title)" -ForegroundColor Red
                }
            }

            if ($instColl.Count -gt 0) {
                Write-Host "Installing $($instColl.Count) downloaded update(s) (DO NOT close or reboot PC)..." -ForegroundColor Cyan
                $installer = $session.CreateUpdateInstaller()
                $installer.Updates = $instColl
                $instResult = $installer.Install()

                Write-Host "`n--- INSTALL RESULTS ---" -ForegroundColor Cyan
                for ($i = 0; $i -lt $instColl.Count; $i++) {
                    $inRes = $instResult.GetUpdateResult($i)
                    $statusText = Get-UpdateResultText $inRes.ResultCode
                    $color = if ($inRes.ResultCode -eq 2) { "Green" } elseif ($inRes.ResultCode -eq 3) { "Yellow" } else { "Red" }
                    $hrNote = ""
                    if ($inRes.ResultCode -ge 3) {
                        $hrNote = (" (0x{0:X8})" -f ($inRes.HResult -band 0xFFFFFFFFL))
                    }
                    Write-Host ("  [{0}]{1} {2}" -f $statusText, $hrNote, $instTitles[$i]) -ForegroundColor $color
                }
                if ($instResult.RebootRequired) {
                    $needReboot = $true
                }
            } else {
                Write-Host "No updates downloaded successfully to install." -ForegroundColor Yellow
            }
        } else {
            Write-Host "Skipped installing Windows/Driver updates." -ForegroundColor DarkGray
        }
    }

    Ensure-Explorer
    Write-Host "`n=== UPDATER FINISHED ===" -ForegroundColor Green
    if ($needReboot) {
        Write-Host "ACTION NEEDED: Restart PC (Option 11 in main menu) to finish applying updates." -ForegroundColor Yellow
    }
} catch {
    if ($_.Exception.Message -eq "WU_BUSY" -or $_.Exception.Message -eq "WU_REBOOT_FIRST") {
        Write-Host "Update step paused safely." -ForegroundColor Yellow
    } else {
        Write-Host "Updater encountered an error: $($_.Exception.Message)" -ForegroundColor Red
    }
} finally {
    try { Stop-Transcript | Out-Null } catch {}
    Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "Log saved to: $LogPath" -ForegroundColor DarkGray
Write-Host "Window will auto-close in 60 seconds (press any key to close now)..." -ForegroundColor Cyan
$closeEnd = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $closeEnd) {
    try {
        if ([console]::KeyAvailable) {
            [void][console]::ReadKey($true)
            break
        }
    } catch {
        Read-Host "Press Enter to close" | Out-Null
        break
    }
    Start-Sleep -Milliseconds 150
}
'@

    try {
        Set-Content -LiteralPath $BgScript -Value $updateScript -Encoding ASCII -Force -ErrorAction Stop
        Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$BgScript`"" -Verb RunAs -ErrorAction Stop
        Write-Host "Safe background updater launched in a separate window!" -ForegroundColor Green
        Write-Host "Closing this menu after 5m timeout will NOT interrupt it." -ForegroundColor DarkGray
    } catch {
        Write-Host "Failed to launch background updater: $($_.Exception.Message)" -ForegroundColor Red
        Remove-Item -LiteralPath $BgScript -Force -ErrorAction SilentlyContinue
    }
}

# 10. Main Menu Loop
while ($true) {
    Clear-Host
    Write-Host "-------------------------------------------------------" -ForegroundColor Cyan
    Write-Host " T H E   O N E   S Y S T E M S   v2.1" -ForegroundColor Cyan
    Write-Host " Authorized Operations Terminal (Safe Cloud Edition)" -ForegroundColor DarkGray
    Write-Host "-------------------------------------------------------" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "[1]  Reactivate THE ONE PC Authorized Windows" -ForegroundColor Green
    Write-Host "[2]  Reactivate THE ONE PC Office" -ForegroundColor Green
    Write-Host "[3]  Full THE ONE Activation Suite (ORI KM)" -ForegroundColor Green
    Write-Host "[4]  THE ONE PC Optimization (Clear Temp & Cache)" -ForegroundColor Green
    Write-Host "[5]  Install Essential Apps (WinGet)" -ForegroundColor Green
    Write-Host "[6]  Remove Bloatware, Copilot & Optional OneDrive" -ForegroundColor Green
    Write-Host "[7]  Enable MM Agent & Safe Optimization Suite" -ForegroundColor Green
    Write-Host "[8]  Safe Driver, WU & App Updater (Filtered, BG)" -ForegroundColor Cyan
    Write-Host "[9]  One-Click ALL Optimizations (Modules 4 + 6 + 7)" -ForegroundColor Magenta
    Write-Host "[10] Disable Smart App Control (Win11, Irreversible!)" -ForegroundColor Yellow
    Write-Host "[11] Restart PC Safely (Update Guard + Confirm)" -ForegroundColor Red
    Write-Host "[0]  Exit Terminal" -ForegroundColor DarkGray
    Write-Host "-------------------------------------------------------" -ForegroundColor Cyan

    $rawChoice = Read-ConsoleInput -Prompt "> Select module: " -Timeout $DefaultTimeoutSec
    if ($null -eq $rawChoice) { exit }
    $choice = $rawChoice.Trim()

    switch ($choice) {
        '1' {
            Write-Host "Activating Windows via MAS HWID..." -ForegroundColor Yellow
            try {
                $scriptText = irm -Uri "https://get.activated.win" -UseBasicParsing -ErrorAction Stop
                if (-not [string]::IsNullOrWhiteSpace($scriptText)) {
                    & ([ScriptBlock]::Create($scriptText)) /HWID
                } else {
                    Write-Host "Received empty response from server." -ForegroundColor Red
                }
            } catch {
                Write-Host "Option [1] failed: $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        '2' {
            Write-Host "Activating Office via MAS Ohook..." -ForegroundColor Yellow
            try {
                $scriptText = irm -Uri "https://get.activated.win" -UseBasicParsing -ErrorAction Stop
                if (-not [string]::IsNullOrWhiteSpace($scriptText)) {
                    & ([ScriptBlock]::Create($scriptText)) /Ohook
                } else {
                    Write-Host "Received empty response from server." -ForegroundColor Red
                }
            } catch {
                Write-Host "Option [2] failed: $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        '3' {
            Write-Host "Downloading and executing Ohook_Activation_AIO.cmd from GitHub..." -ForegroundColor Yellow
            $cmdPath = Join-Path $env:TEMP "Ohook_Activation_AIO.cmd"
            try {
                Invoke-WebRequest -Uri "https://raw.githubusercontent.com/alvinliew88/km/main/Ohook_Activation_AIO.cmd" -OutFile $cmdPath -UseBasicParsing -ErrorAction Stop
                if ((Test-Path -LiteralPath $cmdPath) -and ((Get-Item -LiteralPath $cmdPath).Length -gt 0)) {
                    Start-Process -FilePath $cmdPath -Wait -ErrorAction Stop
                } else {
                    Write-Host "Downloaded file is missing or empty (blocked by AV or network)." -ForegroundColor Red
                }
            } catch {
                Write-Host "Option [3] failed: $($_.Exception.Message)" -ForegroundColor Red
            } finally {
                Remove-Item -LiteralPath $cmdPath -Force -ErrorAction SilentlyContinue
            }
        }
        '4' {
            Clear-TempFilesSafely
        }
        '5' {
            if (-not (Get-Command "winget" -ErrorAction SilentlyContinue)) {
                Write-Host "WinGet is not available on this PC. Update 'App Installer' from Microsoft Store first." -ForegroundColor Red
            } else {
                $wgHelp = ""
                try { $wgHelp = (winget install --help 2>$null | Out-String) } catch {}
                $hasNonInt = ($wgHelp -match "--disable-interactivity")

                $apps = @(
                    "Google.Chrome",
                    "7zip.7zip",
                    "VideoLAN.VLC",
                    "WhatsApp.WhatsApp"
                )
                Write-Host "Installing Essential Apps (Chrome, 7-Zip, VLC, WhatsApp)..." -ForegroundColor Yellow
                foreach ($appId in $apps) {
                    $installArgs = @("install", "-e", "--id", $appId, "--accept-source-agreements", "--accept-package-agreements")
                    if ($hasNonInt) { $installArgs += "--disable-interactivity" }
                    Write-Host "-> $appId" -ForegroundColor Cyan
                    try {
                        & winget @installArgs
                        if ($LASTEXITCODE -ne 0) {
                            Write-Host "   Note: $appId returned exit code $LASTEXITCODE (may already be installed or failed)." -ForegroundColor Yellow
                        }
                    } catch {
                        Write-Host "   Failed to install $($appId): $($_.Exception.Message)" -ForegroundColor Red
                    }
                }
                Write-Host "Essential Apps step finished." -ForegroundColor Green
            }
        }
        '6' {
            Write-Host "Make sure this PC does NOT rely on OneDrive to sync Desktop/Documents/Pictures." -ForegroundColor Yellow
            $odAns = Read-ConsoleInput -Prompt "[Y] Remove Copilot+Social+OneDrive | [S] Skip OneDrive | [N] Cancel: " -Timeout $DefaultTimeoutSec
            if ($null -eq $odAns) { exit }
            $odAns = $odAns.Trim().ToUpper()
            if ($odAns -eq 'Y') {
                Run-BloatwareRemoval -RemoveOneDrive $true
                Write-Host "Selected bloatware, Copilot, and OneDrive cleanup finished." -ForegroundColor Green
            } elseif ($odAns -eq 'S') {
                Run-BloatwareRemoval -RemoveOneDrive $false
                Write-Host "Selected bloatware and Copilot cleanup finished (OneDrive kept)." -ForegroundColor Green
            } else {
                Write-Host "Cancelled." -ForegroundColor DarkGray
            }
        }
        '7' {
            Clear-Host
            Run-OptimizationSuite
        }
        '8' {
            Start-SafeBackgroundUpdater
        }
        '9' {
            Write-Host "Make sure this PC does NOT rely on OneDrive to sync Desktop/Documents/Pictures." -ForegroundColor Yellow
            $odAns9 = Read-ConsoleInput -Prompt "[Y] Include OneDrive removal | [S] Keep OneDrive | [N] Cancel: " -Timeout $DefaultTimeoutSec
            if ($null -eq $odAns9) { exit }
            $odAns9 = $odAns9.Trim().ToUpper()
            if ($odAns9 -eq 'Y' -or $odAns9 -eq 'S') {
                Clear-Host
                Write-Host "--- STEP 1: CLEARING SYSTEM TEMP FILES (SAFE) ---" -ForegroundColor Yellow
                Clear-TempFilesSafely
                Write-Host ""
                Write-Host "--- STEP 2: REMOVING BLOATWARE & COPILOT ---" -ForegroundColor Yellow
                Run-BloatwareRemoval -RemoveOneDrive ($odAns9 -eq 'Y')
                Write-Host ""
                Write-Host "--- STEP 3: SAFE SYSTEM OPTIMIZATION ---" -ForegroundColor Yellow
                Run-OptimizationSuite
            } else {
                Write-Host "Cancelled." -ForegroundColor DarkGray
            }
        }
        '10' {
            $buildNum = 0
            try {
                $buildNum = [int](Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue).CurrentBuildNumber
            } catch {}
            if ($buildNum -gt 0 -and $buildNum -lt 22000) {
                Write-Host "Smart App Control exists only on Windows 11. Skipping on Windows 10 (Build $buildNum)." -ForegroundColor Yellow
            } else {
                $ciPath = "HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy"
                $currentSac = $null
                if (Test-Path $ciPath) {
                    $prop = Get-ItemProperty -Path $ciPath -Name "VerifiedAndReputablePolicyState" -ErrorAction SilentlyContinue
                    if ($null -ne $prop) { $currentSac = $prop.VerifiedAndReputablePolicyState }
                }
                if ($currentSac -eq 0) {
                    Write-Host "Smart App Control is already Off (0)." -ForegroundColor Green
                } else {
                    Write-Host "WARNING: Turning Smart App Control OFF on Windows 11 is IRREVERSIBLE." -ForegroundColor Red
                    Write-Host "It cannot be turned back on without resetting or reinstalling Windows." -ForegroundColor Yellow
                    $sacConfirm = Read-ConsoleInput -Prompt "Type YES to disable Smart App Control (anything else cancels): " -Timeout $DefaultTimeoutSec
                    if ($null -eq $sacConfirm) { exit }
                    if ($sacConfirm.Trim().ToUpper() -eq 'YES') {
                        try {
                            if (-not (Test-Path $ciPath)) { New-Item -Path $ciPath -Force -ErrorAction Stop | Out-Null }
                            Set-ItemProperty -Path $ciPath -Name "VerifiedAndReputablePolicyState" -Value 0 -Type DWord -Force -ErrorAction Stop
                            if (Get-Command "CiTool.exe" -ErrorAction SilentlyContinue) {
                                & CiTool.exe -r 2>&1 | Out-Null
                                if ($LASTEXITCODE -eq 0) {
                                    Write-Host "Code Integrity policy refreshed via CiTool.exe -r." -ForegroundColor Green
                                } else {
                                    Write-Host "CiTool.exe -r returned exit code $LASTEXITCODE; a restart may be needed." -ForegroundColor Yellow
                                }
                            }
                            Write-Host "Smart App Control registry set to Off (0)." -ForegroundColor Green
                            Write-Host "Note: Windows Security UI or active enforcement may still require a restart." -ForegroundColor DarkGray
                        } catch {
                            Write-Host "Failed to update Smart App Control registry: $($_.Exception.Message)" -ForegroundColor Red
                        }
                    } else {
                        Write-Host "Cancelled." -ForegroundColor DarkGray
                    }
                }
            }
        }
        '11' {
            $busy = Test-SystemUpdateBusy
            if ($busy.Count -gt 0) {
                Write-Host "RESTART BLOCKED: Active update or installer detected!" -ForegroundColor Red
                Write-Host "Busy items: $($busy -join ', ')" -ForegroundColor Yellow
                Write-Host "Interrupting updates can cause rollback, missing taskbar, or BSOD." -ForegroundColor Yellow
                Write-Host "Wait until all updates complete, then try Option [11] again." -ForegroundColor Cyan
            } else {
                Write-Host "Save all open documents and close important work before restarting." -ForegroundColor Yellow
                $rbConfirm = Read-ConsoleInput -Prompt "Type YES to restart this PC now (anything else cancels): " -Timeout $DefaultTimeoutSec
                if ($null -eq $rbConfirm) { exit }
                if ($rbConfirm.Trim().ToUpper() -eq 'YES') {
                    Write-Host "Initiating safe system restart..." -ForegroundColor Red
                    Restart-Computer
                    exit
                } else {
                    Write-Host "Restart cancelled." -ForegroundColor DarkGray
                }
            }
        }
        '0' { exit }
        default {
            Write-Host "Invalid option. Please try again." -ForegroundColor Red
        }
    }

    if ($choice -ne '11' -and $choice -ne '0') {
        Ensure-ExplorerRunning
        Write-Host "`nOperation finished." -ForegroundColor Cyan
        $returnWait = Read-ConsoleInput -Prompt "Press Enter to return to Main Menu... (5m timeout)" -Timeout $DefaultTimeoutSec
        if ($null -eq $returnWait) { exit }
    }
}
