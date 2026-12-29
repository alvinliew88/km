# ==============================================================================
# THE ONE SYSTEMS - Authorized Operations Terminal v2.5 (Monochrome Final ASCII)
# Updated: 2026-12-29 20:49 +08
# ==============================================================================

# Global settings and paths (update $BuildUpdatedAt each time you push changes)
$ScriptVersion     = "v2.5"
$BuildUpdatedAt    = "2026-12-29 20:49 +08"
$LauncherUrl       = "https://raw.githubusercontent.com/alvinliew88/km/main/launcher.ps1"
$StateDir          = Join-Path $env:ProgramData "TheOneSystems"
$PidFile           = Join-Path $StateDir "updater.pid"
$DefaultTimeoutSec = 300
$ExpectedAuthCode  = "8888"
$script:LogoState  = $null

# Enable TLS 1.2 only (avoids PS 5.1 / .NET 4.8 TLS 1.3 handshake hangs)
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {}

# 1. Clear current session history ONLY (never deletes saved disk history file)
try {
    Clear-History -ErrorAction SilentlyContinue
} catch {}
try {
    if (Get-Module PSReadLine) {
        [Microsoft.PowerShell.PSConsoleReadLine]::ClearHistory()
        $setOptCmd = Get-Command "Set-PSReadLineOption" -ErrorAction SilentlyContinue
        if ($setOptCmd -and $setOptCmd.Parameters.ContainsKey("HistorySaveStyle")) {
            Set-PSReadLineOption -HistorySaveStyle SaveNothing -ErrorAction SilentlyContinue
        }
    }
} catch {}

# 2. Enforce Administrator elevation (cache-busted remote launch + error guard)
$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try {
        if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
            Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs -ErrorAction Stop
        } else {
            $cb = [DateTime]::UtcNow.Ticks
            $remoteCmd = "try { [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; irm -Uri '${LauncherUrl}?cb=$cb' -UseBasicParsing -ErrorAction Stop | iex } catch { Write-Host ('Launch failed: ' + `$_.Exception.Message) -ForegroundColor Red; Start-Sleep -Seconds 5 }"
            Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$remoteCmd`"" -Verb RunAs -ErrorAction Stop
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

# 4. Safe monotonic-timer input listener (filters control keys, password mask)
function Read-FallbackInput {
    param (
        [string]$Prompt,
        [switch]$IsPassword
    )
    if ($IsPassword) {
        try {
            $sec = Read-Host -Prompt $Prompt -AsSecureString
            if ($null -eq $sec) { return $null }
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
            try { return [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        } catch { return $null }
    }
    try { return (Read-Host -Prompt $Prompt) } catch { return $null }
}

function Read-ConsoleInput {
    param (
        [string]$Prompt,
        [int]$Timeout = 300,
        [switch]$IsPassword,
        [ConsoleColor]$PromptColor = [ConsoleColor]::White
    )

    try {
        while ([console]::KeyAvailable) {
            [void][console]::ReadKey($true)
        }
    } catch {
        return (Read-FallbackInput -Prompt $Prompt -IsPassword:$IsPassword)
    }

    Write-Host $Prompt -ForegroundColor $PromptColor -NoNewline
    $inputStr = ""
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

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
                    if ($inputStr.Length -lt 64) {
                        $inputStr += $key.KeyChar
                        if ($IsPassword) { Write-Host "*" -NoNewline }
                        else { Write-Host $key.KeyChar -NoNewline }
                    }
                }
                $sw.Restart()
            }
        } catch {
            Write-Host ""
            return (Read-FallbackInput -Prompt $Prompt -IsPassword:$IsPassword)
        }

        if ($sw.Elapsed.TotalSeconds -ge $Timeout) {
            Write-Host ""
            return $null
        }
        Start-Sleep -Milliseconds 50
    }
}

function Write-MenuItem {
    param (
        [string]$Key,
        [string]$Label,
        [ConsoleColor]$KeyColor   = [ConsoleColor]::Gray,
        [ConsoleColor]$LabelColor = [ConsoleColor]::White
    )
    Write-Host ("{0,-5}" -f "[$Key]") -ForegroundColor $KeyColor -NoNewline
    Write-Host $Label -ForegroundColor $LabelColor
}

# 5. Minimal PIN / Password gate (change $ExpectedAuthCode above if desired)
Clear-Host
$authCode = Read-ConsoleInput -Prompt "$ " -Timeout $DefaultTimeoutSec -IsPassword -PromptColor Gray
if ($null -eq $authCode -or $authCode -ne $ExpectedAuthCode) {
    exit
}

# 6. Safety helpers: state dir ACL, update busy guard, taskbar & temp safety
function Ensure-SafeStateDir {
    if (Test-Path -LiteralPath $StateDir) {
        if (-not (Test-Path -LiteralPath $StateDir -PathType Container)) {
            throw "State path exists as a file instead of a directory: $StateDir"
        }
    } else {
        New-Item -Path $StateDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
    }

    $dirItem = Get-Item -LiteralPath $StateDir -Force -ErrorAction Stop
    if ($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "State directory is a symlink/junction; aborting for safety: $StateDir"
    }

    # Restrict write access to SYSTEM and Administrators (language-independent SIDs)
    try {
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true, $false)
        $sidSys   = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-18")
        $sidAdmin = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")
        $sidUsers = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-545")
        $inh      = [System.Security.AccessControl.InheritanceFlags]"ContainerInherit,ObjectInherit"
        $prop     = [System.Security.AccessControl.PropagationFlags]::None
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sidSys, "FullControl", $inh, $prop, "Allow")))
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sidAdmin, "FullControl", $inh, $prop, "Allow")))
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sidUsers, "ReadAndExecute", $inh, $prop, "Allow")))
        [System.IO.Directory]::SetAccessControl($StateDir, $acl)
    } catch {}
}

function Test-SystemUpdateBusy {
    param (
        [switch]$IncludeWU
    )

    $reasons = New-Object System.Collections.Generic.List[string]

    # Check active Option [8] background updater mutex
    $chkMutex = $null
    try {
        if ([System.Threading.Mutex]::TryOpenExisting("Global\TheOneSystems_UpdaterLock", [ref]$chkMutex)) {
            [void]$reasons.Add("Option [8] Background Updater (Active Lock)")
        }
    } catch [System.UnauthorizedAccessException] {
        [void]$reasons.Add("Option [8] Background Updater (Active Lock)")
    } catch {} finally {
        if ($null -ne $chkMutex) { $chkMutex.Dispose() }
    }

    # Check PID file as secondary guard
    if (($reasons.Count -eq 0) -and (Test-Path -LiteralPath $PidFile)) {
        $rawPid = (Get-Content -LiteralPath $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        $parsedPid = 0
        if ($rawPid -and [int]::TryParse($rawPid.Trim(), [ref]$parsedPid)) {
            $proc = Get-Process -Id $parsedPid -ErrorAction SilentlyContinue
            if ($proc -and $proc.ProcessName -match '(?i)^powershell|^pwsh') {
                [void]$reasons.Add("Option [8] Background Updater (PID $parsedPid)")
            } else {
                Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
            }
        } else {
            Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
        }
    }

    # Check OS servicing and driver install worker processes
    $busyNames = @("TiWorker", "drvinst", "wusa", "DISM", "dismhost", "setuphost", "ModernSetupHost")
    foreach ($name in $busyNames) {
        if (Get-Process -Name $name -ErrorAction SilentlyContinue) {
            [void]$reasons.Add($name)
        }
    }

    # Check active MSI execution mutex (exact signal for running MSI transaction)
    $msiMutex = $null
    $msiBusy  = $false
    try {
        if ([System.Threading.Mutex]::TryOpenExisting("Global\_MSIExecute", [ref]$msiMutex)) {
            $msiBusy = $true
        }
    } catch [System.UnauthorizedAccessException] {
        $msiBusy = $true
    } catch {} finally {
        if ($null -ne $msiMutex) { $msiMutex.Dispose() }
    }

    if (-not $msiBusy) {
        try {
            $msiProcs = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='msiexec.exe'" -ErrorAction SilentlyContinue)
            foreach ($mp in $msiProcs) {
                $cmd = [string]$mp.CommandLine
                if ($cmd -and ($cmd -match '(?i)(?:^|\s)[/\-](?:i|x|p|update|uninstall|package|a|f[pomesdcvau]*)(?:\s|$|:|")')) {
                    $msiBusy = $true
                    break
                }
            }
        } catch {}
    }
    if ($msiBusy) {
        [void]$reasons.Add("msiexec (Active Installer)")
    }

    # Optional authoritative check against Windows Update installer
    if ($IncludeWU) {
        try {
            $wuSvc = Get-Service -Name "wuauserv" -ErrorAction SilentlyContinue
            if ($wuSvc -and $wuSvc.Status -eq 'Running') {
                $wuSession = New-Object -ComObject Microsoft.Update.Session
                $wuInst = $wuSession.CreateUpdateInstaller()
                if ($wuInst.IsBusy) {
                    [void]$reasons.Add("Windows Update Installer (IsBusy)")
                }
            }
        } catch {}
    }

    return ,$reasons.ToArray()
}

function Set-AutoRestartShellEnabled {
    $winlogonPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
    if (Test-Path -Path $winlogonPath) {
        Set-ItemProperty -Path $winlogonPath -Name "AutoRestartShell" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    }
}

function Get-SessionExplorer {
    $mySession = (Get-Process -Id $PID).SessionId
    return @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $mySession })
}

function Start-ExplorerUnelevatedFallback {
    $explorerPath = Join-Path $env:WINDIR "explorer.exe"
    $runasPath = Join-Path $env:WINDIR "System32\runas.exe"
    try {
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
    Start-Sleep -Seconds 3
    if ((Get-SessionExplorer).Count -gt 0) {
        return
    }
    Write-Host "Explorer not detected. Attempting safe non-elevated restore..." -ForegroundColor Yellow
    if (Start-ExplorerUnelevatedFallback) {
        Write-Host "Explorer & Taskbar restored." -ForegroundColor White
    }
}

function Restart-ExplorerSafely {
    Set-AutoRestartShellEnabled

    $busy = Test-SystemUpdateBusy -IncludeWU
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
        Write-Host "Explorer & Taskbar verified running." -ForegroundColor White
    }
}

function Test-SafeTempDir {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    try { $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { return $false }
    if ($full.Length -lt 6) { return $false }
    if ($full -match '^[A-Za-z]:$') { return $false }
    if ($full -notmatch '(?i)\\temp($|\\)') { return $false }
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { return $false }
    $dirItem = Get-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue
    if (-not $dirItem -or ($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    return $true
}

function Clear-TempFilesSafely {
    $busy = Test-SystemUpdateBusy -IncludeWU
    if ($busy.Count -gt 0) {
        Write-Host "Active update/installer detected ($($busy -join ', '))." -ForegroundColor Yellow
        Write-Host "Skipping Temp cleanup to avoid deleting active installer files." -ForegroundColor Yellow
        return
    }

    Write-Host "Clearing System Temp Files (safe mode)..." -ForegroundColor Gray
    $targets = @($env:TEMP, (Join-Path $env:windir "Temp"))
    $removed = 0
    $skipped = 0
    foreach ($dir in $targets) {
        if (-not (Test-SafeTempDir -Path $dir)) {
            Write-Host "Skipped invalid or unsafe temp path: $dir" -ForegroundColor DarkGray
            continue
        }
        $items = @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)
        foreach ($it in $items) {
            if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                $skipped++
                continue
            }
            try {
                Remove-Item -LiteralPath $it.FullName -Recurse -Force -ErrorAction Stop
                $removed++
            } catch {
                $skipped++
            }
        }
    }
    Write-Host "Temp cleanup complete. (Removed: $removed, Locked/Skipped: $skipped)" -ForegroundColor White
}

# Adaptive white bottom logo (works in fullscreen, 80x25 CMD, and tiny windows)
function Show-BottomLogo {
    $script:LogoState = $null

    $tier1 = @(
        '#####  #   #  #####      ###   #   #  #####',
        '  #    #   #  #         #   #  ##  #  #    ',
        '  #    #####  ####      #   #  # # #  #### ',
        '  #    #   #  #         #   #  #  ##  #    ',
        '  #    #   #  #####      ###   #   #  #####'
    )
    $tier2 = @(
        '_____  |   |  _____      ___   |\  |  _____',
        '  |    |---|  |__       |   |  | \ |  |__  ',
        '  |    |   |  |____     |___|  |  \|  |____'
    )
    $tier3 = @(
        'T  H  E   O  N  E'
    )

    try {
        $promptLeft  = [Console]::CursorLeft
        $promptTop   = [Console]::CursorTop
        $winTop      = [Console]::WindowTop
        $winHeight   = [Console]::WindowHeight
        $winWidth    = [Console]::WindowWidth
        $bufWidth    = [Console]::BufferWidth
        $bufHeight   = [Console]::BufferHeight
        $usableWidth = [Math]::Min($winWidth, $bufWidth) - 1
        $winBottom   = $winTop + $winHeight - 1
        $spaceBelow  = $winBottom - $promptTop
        $menuWidth   = [Math]::Min(55, $usableWidth)

        if ($usableWidth -lt 18) { return }

        $selected  = $null
        $targetTop = -1

        if ($spaceBelow -ge 7 -and $usableWidth -ge 45) {
            $selected  = $tier1
            $bottomPad = if ($spaceBelow -ge 9) { 2 } else { 1 }
            $targetTop = $winBottom - $selected.Count - $bottomPad + 1
        } elseif ($spaceBelow -ge 5 -and $usableWidth -ge 44) {
            $selected  = $tier2
            $targetTop = $winBottom - $selected.Count
        } elseif ($spaceBelow -ge 2) {
            $selected  = $tier3
            $targetTop = if ($spaceBelow -ge 3) { $winBottom - 1 } else { $winBottom }
        } else {
            # Ultra-short window fallback: print inline right above prompt
            $inlinePad = [Math]::Max(0, [int][Math]::Floor(($menuWidth - $tier3[0].Length) / 2))
            Write-Host ((" " * $inlinePad) + $tier3[0]) -ForegroundColor White
            return
        }

        $maxLen  = $selected[0].Length
        $padLeft = [Math]::Max(0, [int][Math]::Floor(($menuWidth - $maxLen) / 2))

        if ($targetTop -ge ($promptTop + 1) -and ($targetTop + $selected.Count - 1) -lt $bufHeight -and ($padLeft + $maxLen) -lt $bufWidth) {
            for ($i = 0; $i -lt $selected.Count; $i++) {
                [Console]::SetCursorPosition($padLeft, ($targetTop + $i))
                Write-Host $selected[$i] -ForegroundColor White -NoNewline
            }
            $script:LogoState = @{
                Top    = $targetTop
                Count  = $selected.Count
                Left   = $padLeft
                Length = $maxLen
            }
            [Console]::SetCursorPosition($promptLeft, $promptTop)
        }
    } catch {}
}

function Clear-BottomLogo {
    if ($null -eq $script:LogoState) { return }
    try {
        $state = $script:LogoState
        $script:LogoState = $null
        $curLeft   = [Console]::CursorLeft
        $curTop    = [Console]::CursorTop
        $bufWidth  = [Console]::BufferWidth
        $bufHeight = [Console]::BufferHeight
        $blankLen  = [Math]::Min($state.Length, [Math]::Max(0, $bufWidth - $state.Left - 1))
        if ($blankLen -le 0) { return }
        $blankStr  = " " * $blankLen
        for ($i = 0; $i -lt $state.Count; $i++) {
            $y = $state.Top + $i
            if ($y -ge $curTop -and $y -lt $bufHeight -and $state.Left -ge 0) {
                [Console]::SetCursorPosition($state.Left, $y)
                Write-Host $blankStr -NoNewline
            }
        }
        if ($curTop -lt $bufHeight -and $curLeft -lt $bufWidth) {
            [Console]::SetCursorPosition($curLeft, $curTop)
        }
    } catch {}
}

# 7. Core Optimization Suite (SysMain and WSearch intentionally preserved)
function Run-OptimizationSuite {
    Write-Host "-------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host " THE ONE SYSTEMS - Safe Optimization Suite $ScriptVersion" -ForegroundColor White
    Write-Host "-------------------------------------------------------" -ForegroundColor DarkGray

    Write-Host "[1/4] Enabling MMAgent Memory Compression..." -ForegroundColor White
    if (Get-Command "Enable-MMAgent" -ErrorAction SilentlyContinue) {
        try {
            Enable-MMAgent -MemoryCompression -ErrorAction Stop
        } catch {
            Write-Host "MMAgent note: $($_.Exception.Message)" -ForegroundColor DarkGray
        }
        try {
            $mmState = Get-MMAgent -ErrorAction SilentlyContinue
            if ($null -ne $mmState) {
                Write-Host "MemoryCompression status: $($mmState.MemoryCompression)" -ForegroundColor Gray
            }
        } catch {}
        $sysMain = Get-Service -Name "SysMain" -ErrorAction SilentlyContinue
        if ($sysMain -and $sysMain.StartType -eq 'Disabled') {
            Write-Host "Note: SysMain is Disabled; Memory Compression works best with SysMain enabled." -ForegroundColor DarkGray
        } else {
            Write-Host "SysMain & Windows Search (WSearch) preserved for stability." -ForegroundColor DarkGray
        }
    } else {
        Write-Host "MMAgent cmdlet not available on this OS edition; skipping." -ForegroundColor DarkGray
    }

    Write-Host "[2/4] Disabling DiagTrack & Reducing Telemetry..." -ForegroundColor White
    $diagSvc = Get-Service -Name "DiagTrack" -ErrorAction SilentlyContinue
    if ($diagSvc) {
        Stop-Service -Name "DiagTrack" -Force -ErrorAction SilentlyContinue
        Set-Service -Name "DiagTrack" -StartupType Disabled -ErrorAction SilentlyContinue
    }
    $diagPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection"
    if (-not (Test-Path -Path $diagPath)) {
        New-Item -Path $diagPath -Force -ErrorAction SilentlyContinue | Out-Null
    }
    Set-ItemProperty -Path $diagPath -Name "AllowTelemetry" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

    Write-Host "[3/4] Applying Performance Visual Effects..." -ForegroundColor White
    $vfxPath  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects"
    $deskPath = "HKCU:\Control Panel\Desktop"
    $advPath  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    if (-not (Test-Path -Path $vfxPath))  { New-Item -Path $vfxPath -Force -ErrorAction SilentlyContinue | Out-Null }
    if (-not (Test-Path -Path $deskPath)) { New-Item -Path $deskPath -Force -ErrorAction SilentlyContinue | Out-Null }
    if (-not (Test-Path -Path $advPath))  { New-Item -Path $advPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $vfxPath -Name "VisualFXSetting" -Value 3 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $deskPath -Name "FontSmoothing" -Value "2" -Type String -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $advPath -Name "IconsOnly" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $advPath -Name "ListviewShadow" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue

    Write-Host "[4/4] Safely Restarting Explorer..." -ForegroundColor White
    Restart-ExplorerSafely

    Write-Host "-------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host " Optimization Complete." -ForegroundColor White
    Write-Host "-------------------------------------------------------" -ForegroundColor DarkGray
}

# 8. Bloatware / Copilot / Optional OneDrive removal
function Run-BloatwareRemoval {
    param (
        [bool]$RemoveOneDrive = $false
    )

    Write-Host "Disabling Copilot Button & Policy..." -ForegroundColor Gray
    $copilotPath = "HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot"
    $advPath     = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    if (-not (Test-Path -Path $copilotPath)) { New-Item -Path $copilotPath -Force -ErrorAction SilentlyContinue | Out-Null }
    if (-not (Test-Path -Path $advPath))     { New-Item -Path $advPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $copilotPath -Name "TurnOffWindowsCopilot" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $advPath -Name "ShowCopilotButton" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

    if ($RemoveOneDrive) {
        Write-Host "Terminating and Uninstalling OneDrive..." -ForegroundColor Gray
        Stop-Process -Name "OneDrive" -Force -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "OneDrive" -ErrorAction SilentlyContinue

        $onedrive64 = Join-Path $env:SystemRoot "System32\OneDriveSetup.exe"
        $onedrive32 = Join-Path $env:SystemRoot "SysWOW64\OneDriveSetup.exe"
        foreach ($odExe in @($onedrive64, $onedrive32)) {
            if (Test-Path -LiteralPath $odExe) {
                try {
                    $odProc = Start-Process -FilePath $odExe -ArgumentList "/uninstall" -PassThru -ErrorAction Stop
                    if (-not $odProc.WaitForExit(60000)) {
                        Write-Host "OneDrive uninstaller is still finishing in background: $odExe" -ForegroundColor Yellow
                    }
                } catch {}
            }
        }
        try {
            Get-AppxPackage *OneDriveSync* -ErrorAction SilentlyContinue | Remove-AppxPackage -ErrorAction SilentlyContinue
        } catch {}
    } else {
        Write-Host "Keeping OneDrive untouched (safer if user syncs Desktop/Documents)." -ForegroundColor DarkGray
    }

    Write-Host "Removing Social Media Bloatware (TikTok, Instagram, Facebook)..." -ForegroundColor Gray
    foreach ($pattern in @("*TikTok*", "*Instagram*", "*Facebook*")) {
        try {
            Get-AppxPackage $pattern -ErrorAction SilentlyContinue | Remove-AppxPackage -ErrorAction SilentlyContinue
        } catch {}
    }
}

# 8b. Standalone external menu/runner window (live progress, timeout, DoH fallback)
function Start-ExternalToolWindow {
    param (
        [ValidateSet("HWID", "Ohook", "MENU")]
        [string]$Mode = "MENU",
        [string]$Url  = "https://get.activated.win"
    )

    try {
        Ensure-SafeStateDir
    } catch {
        Write-Host "Failed to prepare state dir ($StateDir): $($_.Exception.Message)" -ForegroundColor Red
        return
    }

    # Clean up stale runner files (>24h old)
    try {
        Get-ChildItem -LiteralPath $StateDir -Filter "ext_runner_*.ps1" -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    } catch {}

    $randId     = [guid]::NewGuid().ToString("N").Substring(0, 8)
    $runnerPath = Join-Path $StateDir ("ext_runner_{0}.ps1" -f $randId)

    $runnerScript = @'
param (
    [string]$Mode = "MENU",
    [string]$Url  = "https://get.activated.win"
)

try { $Host.UI.RawUI.WindowTitle = "THE ONE SYSTEMS - Runner [$Mode]" } catch {}
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
$ProgressPreference = 'Continue'

Write-Host "-------------------------------------------------------" -ForegroundColor DarkGray
Write-Host " THE ONE SYSTEMS - External Runner [$Mode]" -ForegroundColor White
Write-Host " Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor Gray
Write-Host "-------------------------------------------------------" -ForegroundColor DarkGray

$scriptText = $null
try {
    try {
        Write-Host "[1/3] Fetching script (TLS 1.2, 20s timeout)..." -ForegroundColor Gray
        Write-Host "      URL: $Url" -ForegroundColor DarkGray
        $resp = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        if ($resp.Content -is [byte[]]) {
            $scriptText = [System.Text.Encoding]::UTF8.GetString($resp.Content)
        } else {
            $scriptText = [string]$resp.Content
        }
        $scriptText = $scriptText.TrimStart([char]0xFEFF)
        if ([string]::IsNullOrWhiteSpace($scriptText)) {
            throw "Server returned an empty response."
        }
        if ($scriptText -match '(?i)^\s*(<!doctype|<html)') {
            throw "Firewall/proxy/ISP returned an HTML block page instead of a script."
        }
        Write-Host "[2/3] Download OK ($($scriptText.Length) chars)." -ForegroundColor White
    } catch {
        $scriptText = $null
        Write-Host "[WARN] Primary fetch failed: $($_.Exception.Message)" -ForegroundColor Yellow
        if (Get-Command "curl.exe" -ErrorAction SilentlyContinue) {
            Write-Host "       Trying curl.exe DoH fallback (1.1.1.1, 25s timeout)..." -ForegroundColor Gray
            $global:LASTEXITCODE = 0
            $curlLines = @(& curl.exe -sSL --fail --max-time 25 --doh-url https://1.1.1.1/dns-query $Url)
            $curlExit  = $LASTEXITCODE
            $curlOut   = ($curlLines -join "`n").TrimStart([char]0xFEFF)
            if ($curlExit -eq 0 -and -not [string]::IsNullOrWhiteSpace($curlOut) -and ($curlOut -notmatch '(?i)^\s*(<!doctype|<html)')) {
                $scriptText = $curlOut
                Write-Host "[2/3] DoH fallback OK ($($scriptText.Length) chars)." -ForegroundColor White
            } else {
                Write-Host "[ERROR] DoH fallback failed (curl exit code: $curlExit)." -ForegroundColor Red
            }
        } else {
            Write-Host "[ERROR] curl.exe is not available for DoH fallback." -ForegroundColor Red
        }
    }

    if ([string]::IsNullOrWhiteSpace($scriptText)) {
        Write-Host "`n[ABORTED] Unable to fetch script. Check ISP/DNS/proxy/antivirus." -ForegroundColor Red
    } else {
        Write-Host "[3/3] Launching mode [$Mode] (follow status/menu below)..." -ForegroundColor White
        if ($Mode -eq "HWID") {
            & ([ScriptBlock]::Create($scriptText)) /HWID
        } elseif ($Mode -eq "Ohook") {
            & ([ScriptBlock]::Create($scriptText)) /Ohook
        } else {
            & ([ScriptBlock]::Create($scriptText))
        }
        Write-Host "`n[DONE] Runner step finished at $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')." -ForegroundColor White
    }
} catch {
    Write-Host "`n[ERROR] Execution failed: $($_.Exception.Message)" -ForegroundColor Red
} finally {
    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ""
Write-Host "Status window kept open (-NoExit). Close this window (X or type exit) when done." -ForegroundColor DarkGray
'@

    try {
        Set-Content -LiteralPath $runnerPath -Value $runnerScript -Encoding ASCII -Force -ErrorAction Stop
        $argStr = "-NoExit -NoProfile -ExecutionPolicy Bypass -File `"$runnerPath`" -Mode $Mode -Url `"$Url`""
        Start-Process -FilePath "powershell.exe" -ArgumentList $argStr -WorkingDirectory $StateDir -ErrorAction Stop
        Write-Host "Opened new status window for [$Mode]. Watch progress in the new window." -ForegroundColor White
    } catch {
        Write-Host "Failed to open new window: $($_.Exception.Message)" -ForegroundColor Red
        Remove-Item -LiteralPath $runnerPath -Force -ErrorAction SilentlyContinue
    }
}

# 9. Standalone background updater launcher (unique ASCII .ps1, mutex-locked)
function Start-SafeBackgroundUpdater {
    $busyNow = Test-SystemUpdateBusy
    if (($busyNow -join '|') -match 'Option \[8\]') {
        Write-Host "Option [8] background updater is already running. Check the other PowerShell window." -ForegroundColor Yellow
        return
    }

    try {
        Ensure-SafeStateDir
    } catch {
        Write-Host "Failed to prepare secure updater directory ($StateDir): $($_.Exception.Message)" -ForegroundColor Red
        return
    }

    # Clean up stale temp updater scripts (>24h old) from force-closed runs
    try {
        Get-ChildItem -LiteralPath $StateDir -Filter "bg_updater_*.ps1" -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    } catch {}

    $randId   = [guid]::NewGuid().ToString("N").Substring(0, 8)
    $bgScript = Join-Path $StateDir ("bg_updater_{0}.ps1" -f $randId)

    $updateScript = @'
# THE ONE SYSTEMS - Safe Background Updater v2.5 (Monochrome ASCII Only)
$ScriptVersion    = "v2.5"
$BuildUpdatedAt   = "2026-12-29 20:49 +08"
$StateDir         = Join-Path $env:ProgramData "TheOneSystems"
$PidFile          = Join-Path $StateDir "updater.pid"
$LogPath          = Join-Path $StateDir ("update_log_{0}.txt" -f (Get-Date -Format "yyyyMMdd_HHmmss"))
$MutexName        = "Global\TheOneSystems_UpdaterLock"
$PromptTimeoutSec = 300

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {}

# 5-minute timed Y/N prompt; returns "__TIMEOUT__" so lock is released if abandoned
function Read-TimedYesNo {
    param (
        [string]$Prompt,
        [int]$TimeoutSec = 300
    )

    try {
        while ([console]::KeyAvailable) {
            [void][console]::ReadKey($true)
        }
    } catch {
        try {
            $ans = Read-Host -Prompt $Prompt
            if ($null -eq $ans) { return "" }
            return $ans.Trim().ToUpper()
        } catch {
            return ""
        }
    }

    Write-Host ($Prompt + " ") -ForegroundColor White -NoNewline
    $buf = ""
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        try {
            if ([console]::KeyAvailable) {
                $key = [console]::ReadKey($true)
                if ($key.Key -eq 'Enter') {
                    Write-Host ""
                    return $buf.Trim().ToUpper()
                } elseif ($key.Key -eq 'Backspace') {
                    if ($buf.Length -gt 0) {
                        $buf = $buf.Substring(0, $buf.Length - 1)
                        Write-Host "`b `b" -NoNewline
                    }
                } elseif ($key.KeyChar -ne [char]0 -and -not [char]::IsControl($key.KeyChar)) {
                    if ($buf.Length -lt 16) {
                        $buf += $key.KeyChar
                        Write-Host $key.KeyChar -NoNewline
                    }
                }
                $sw.Restart()
            }
        } catch {
            Write-Host ""
            return ""
        }
        Start-Sleep -Milliseconds 100
    }

    Write-Host "`n[TIMEOUT] No input for $TimeoutSec seconds. Auto-exiting to release lock." -ForegroundColor Yellow
    return "__TIMEOUT__"
}

function Test-ProtectedWinGetPackage {
    param (
        [string]$Id,
        [string]$Name
    )

    if ($Id.IndexOf([char]0x2026) -ge 0 -or $Id -match '\.\.\.$') {
        return "Truncated package ID in terminal width"
    }
    if ($Id -notmatch '^[A-Za-z0-9._+\-]+$') {
        return "Unsupported characters in package ID"
    }

    $combined = "$Id | $Name"
    $termPattern   = '(?i)(microsoft\.(windowsterminal|powershell|appinstaller|desktopappinstaller)|wez\.wezterm|alacritty\.alacritty|eugeny\.tabby|maximus5\.conemu|mobatek\.mobaxterm|putty\.putty|\bwindowsterminal\b|\bwindows\s*terminal\b|\bpowershell\b|\bapp\s*installer\b|\bwezterm\b|\balacritty\b|\bconemu\b|\bcmder\b|\bmobaxterm\b|\bputty\b|\bkitty\b|\bterminal\b)'
    $vpnPattern    = '(?i)(openvpn|wireguard|tailscale|zerotier|cloudflare\.warp|\bcloudflare\s*warp\b|nordvpn|expressvpn|proton\.?vpn|surfshark|mullvad|privateinternetaccess|softether|anyconnect|forticlient|globalprotect|paloalto|hamachi|clash|v2ray|nekoray|sing-?box|tunnelbear|windscribe|cyberghost|ivpn|hotspot\s*shield|\bvpn\b)'
    $remotePattern = '(?i)(rustdesk|anydesk|teamviewer|parsec|splashtop|ultraviewer|todesk|sunlogin|awesun|oray|nomachine|realvnc|tightvnc|ultravnc|tigervnc|\bvnc\b|remote\.?desktop|supremo|ammyy|aeroadmin|hoptodesk|moonlight|sunshine|logmein|screenconnect|connectwise|ninjarmm|dwservice|meshagent|radmin|openssh|\bmstsc\b|\brdp\b|\bssh\b)'

    if ($combined -match $termPattern)   { return "Terminal / Shell / App Installer (self-close risk)" }
    if ($combined -match $vpnPattern)    { return "VPN / Mesh Network (disconnect risk)" }
    if ($combined -match $remotePattern) { return "Remote Desktop / Access Tool (disconnect risk)" }
    return $null
}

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

# Acquire single-instance global mutex (handles abandoned lock after hard kill)
$createdNew       = $false
$mutex            = $null
$ownsLock         = $false
$transcriptActive = $false
$needReboot       = $false
$timedOut         = $false

try {
    $mutex = New-Object System.Threading.Mutex($false, $MutexName, [ref]$createdNew)
    try {
        $ownsLock = $mutex.WaitOne(0, $false)
    } catch [System.Threading.AbandonedMutexException] {
        $ownsLock = $true
    }

    if (-not $ownsLock) {
        Write-Host "Another instance of the Safe Updater is already running. Exiting duplicate window." -ForegroundColor Yellow
        Start-Sleep -Seconds 3
        return
    }

    try {
        Set-Content -LiteralPath $PidFile -Value "$PID" -Encoding ASCII -Force -ErrorAction SilentlyContinue
    } catch {}

    try {
        Start-Transcript -Path $LogPath -Force | Out-Null
        $transcriptActive = $true
    } catch {}

    # Ensure Windows auto-restarts taskbar shell if Explorer crashes
    $winlogonPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
    if (Test-Path -Path $winlogonPath) {
        Set-ItemProperty -Path $winlogonPath -Name "AutoRestartShell" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    }

    Write-Host "---------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host " THE ONE SYSTEMS - Safe Updater $ScriptVersion" -ForegroundColor White
    Write-Host " Updated: $BuildUpdatedAt" -ForegroundColor Gray
    Write-Host "---------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "Closing the main launcher window will NOT stop this updater." -ForegroundColor DarkGray
    Write-Host "Idle Y/N prompts auto-exit in 5 minutes to release locks." -ForegroundColor DarkGray

    # Safety Pre-check: AC power (laptops)
    try {
        $batteries = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
        if ($batteries.Count -gt 0 -and ($batteries | Where-Object { $_.BatteryStatus -eq 1 })) {
            Write-Host "WARNING: Running on battery power. Plug in AC charger before installing updates!" -ForegroundColor Red
        }
    } catch {}

    # Safety Pre-check: OS drive free space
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

    # Safety Pre-check: VPN / remote tools / incoming RDP session
    $remoteTools = @("openvpn", "openvpnconnect", "wireguard", "anydesk", "teamviewer", "rustdesk", "parsec", "tailscaled", "zerotier-one_x64")
    $activeRemote = @()
    foreach ($rt in $remoteTools) {
        if (Get-Process -Name $rt -ErrorAction SilentlyContinue) { $activeRemote += $rt }
    }
    if ($env:SESSIONNAME -and ($env:SESSIONNAME -match '^RDP-')) {
        $activeRemote += "RDP-Session"
    }
    if ($activeRemote.Count -gt 0) {
        Write-Host "WARNING: Active VPN/Remote session detected: $($activeRemote -join ', ')" -ForegroundColor Yellow
        Write-Host "Terminal, VPN, remote tools, and App Installer are excluded by default." -ForegroundColor Yellow
    }

    # --- STEP 1/2: WinGet App Updates (Preview + Default Exclusions) ---
    Write-Host "`n=== [1/2] App Updates via WinGet (Preview Mode) ===" -ForegroundColor White
    if (-not (Get-Command "winget" -ErrorAction SilentlyContinue)) {
        Write-Host "WinGet is not installed on this PC. Skipping Step 1." -ForegroundColor Yellow
    } else {
        $wgHelp = ""
        try { $wgHelp = (winget upgrade --help 2>$null | Out-String) } catch {}
        $hasNonInt = ($wgHelp -match "--disable-interactivity")

        $listArgs = @("upgrade", "--accept-source-agreements")
        if ($hasNonInt) { $listArgs += "--disable-interactivity" }

        Write-Host "Scanning installed apps via WinGet..." -ForegroundColor Gray
        $prevOutEnc = [Console]::OutputEncoding
        $wgLines = @()
        $wgListExit = 0
        try {
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
            $global:LASTEXITCODE = 0
            $wgLines = @(& winget @listArgs 2>&1)
            $wgListExit = $LASTEXITCODE
        } catch {
            Write-Host "WinGet scan error: $($_.Exception.Message)" -ForegroundColor Red
            $wgListExit = -1
        } finally {
            try { [Console]::OutputEncoding = $prevOutEnc } catch {}
        }

        $safeWg    = New-Object System.Collections.Generic.List[object]
        $skippedWg = New-Object System.Collections.Generic.List[object]
        $ellip     = [string][char]0x2026
        $rowRegex  = '^(?<name>.+?)\s+(?<id>(?:[A-Za-z0-9][A-Za-z0-9._+\-' + $ellip + ']*\.[A-Za-z0-9._+\-' + $ellip + ']+|[A-Za-z0-9]{12,14}))\s+(?<ver>(?:[<>]\s*)?\S+)\s+(?<avail>(?:Unknown|\d\S*|v\d\S*))\s+(?<src>winget|msstore)\s*$'

        $inTable       = $false
        $unparsedCount = 0
        foreach ($rawItem in $wgLines) {
            $rawStr = [string]$rawItem
            $clean  = [regex]::Replace($rawStr, '\x1B\[[0-9;?]*[ -/]*[@-~]', '')
            $parts  = @($clean -split "`r" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            if ($parts.Count -eq 0) { continue }
            $line = ([string]($parts | Select-Object -Last 1)).TrimEnd()

            if (-not $inTable) {
                if ($line -match '^\s*-{10,}\s*$') { $inTable = $true }
                continue
            }

            if ($line -match '^\s*\d+\s+upgrades?\s+available') { break }

            if ($line -match $rowRegex) {
                $pkgName  = $Matches['name'].Trim()
                $pkgId    = $Matches['id'].Trim()
                $pkgVer   = $Matches['ver'].Trim()
                $pkgAvail = $Matches['avail'].Trim()
                $pkgSrc   = $Matches['src'].Trim()

                $skipWhy = Test-ProtectedWinGetPackage -Id $pkgId -Name $pkgName
                $entry = [PSCustomObject]@{
                    Name   = $pkgName
                    Id     = $pkgId
                    Ver    = $pkgVer
                    Avail  = $pkgAvail
                    Source = $pkgSrc
                    Reason = $skipWhy
                }
                if ($skipWhy) {
                    [void]$skippedWg.Add($entry)
                } else {
                    [void]$safeWg.Add($entry)
                }
            } elseif ($line -match '\s+(?:winget|msstore)\s*$') {
                $unparsedCount++
            }
        }

        if ($skippedWg.Count -gt 0) {
            Write-Host "`n--- WINGET SKIPPED (Protected: $($skippedWg.Count)) ---" -ForegroundColor Yellow
            foreach ($sk in $skippedWg) {
                Write-Host ("  [SKIP] {0} [{1}] ({2} -> {3})" -f $sk.Name, $sk.Id, $sk.Ver, $sk.Avail) -ForegroundColor Gray
                Write-Host ("         Reason: {0}" -f $sk.Reason) -ForegroundColor DarkGray
            }
        }

        if ($unparsedCount -gt 0) {
            Write-Host "Note: $unparsedCount WinGet line(s) could not be parsed safely and were skipped." -ForegroundColor DarkGray
        }

        if ($safeWg.Count -eq 0) {
            if ($wgListExit -ne 0 -and $skippedWg.Count -eq 0) {
                $hexExit = ("0x{0:X8}" -f ($wgListExit -band 0xFFFFFFFFL))
                Write-Host "WinGet query returned code $wgListExit ($hexExit) with no parseable upgrades. Skipping Step 1." -ForegroundColor Yellow
            } else {
                Write-Host "`nNo safe WinGet app upgrades pending." -ForegroundColor Gray
            }
        } else {
            Write-Host "`n--- WINGET SAFE TO UPGRADE ($($safeWg.Count)) ---" -ForegroundColor White
            for ($i = 0; $i -lt $safeWg.Count; $i++) {
                $p = $safeWg[$i]
                Write-Host ("  [{0}] {1} [{2}] ({3} -> {4})" -f ($i + 1), $p.Name, $p.Id, $p.Ver, $p.Avail) -ForegroundColor Gray
            }

            $runWg = Read-TimedYesNo -Prompt "`nUpgrade these $($safeWg.Count) safe WinGet app(s)? [Y/N] (5m timeout)" -TimeoutSec $PromptTimeoutSec
            if ($runWg -eq '__TIMEOUT__') { throw "USER_TIMEOUT" }

            if ($runWg -eq 'Y') {
                $wgOk   = 0
                $wgFail = 0
                for ($i = 0; $i -lt $safeWg.Count; $i++) {
                    $p = $safeWg[$i]
                    Write-Host ("`n({0}/{1}) Upgrading {2} [{3}]..." -f ($i + 1), $safeWg.Count, $p.Name, $p.Id) -ForegroundColor White
                    $upArgs = @("upgrade", "--id", $p.Id, "-e", "--source", $p.Source, "--accept-source-agreements", "--accept-package-agreements")
                    if ($hasNonInt) { $upArgs += "--disable-interactivity" }
                    try {
                        $global:LASTEXITCODE = 0
                        & winget @upArgs
                        if ($LASTEXITCODE -eq 0) {
                            $wgOk++
                        } else {
                            $wgFail++
                            $hexCode = ("0x{0:X8}" -f ($LASTEXITCODE -band 0xFFFFFFFFL))
                            Write-Host ("  [NOTE] {0} exited with code {1} ({2}; app may be in use or unchanged)." -f $p.Id, $LASTEXITCODE, $hexCode) -ForegroundColor Yellow
                        }
                    } catch {
                        $wgFail++
                        Write-Host ("  [FAIL] {0}: {1}" -f $p.Id, $_.Exception.Message) -ForegroundColor Red
                    }
                }
                Write-Host ("`n--- WINGET SUMMARY --- OK: {0} | Failed/Skipped: {1} | Protected: {2}" -f $wgOk, $wgFail, $skippedWg.Count) -ForegroundColor White
                Ensure-Explorer
            } else {
                Write-Host "Skipped WinGet upgrades." -ForegroundColor DarkGray
            }
        }
    }

    # --- STEP 2/2: Filtered Windows & Safe Driver Updates (Native COM API) ---
    Write-Host "`n=== [2/2] Safe Windows & Driver Check (Native Microsoft Update) ===" -ForegroundColor White
    $wuSvc = Get-Service -Name "wuauserv" -ErrorAction SilentlyContinue
    if ($wuSvc -and $wuSvc.StartType -eq 'Disabled') {
        Write-Host "Windows Update service (wuauserv) is Disabled on this PC. Skipping Step 2." -ForegroundColor Red
        throw "WU_DISABLED"
    }

    $session = New-Object -ComObject Microsoft.Update.Session
    $installerCheck = $session.CreateUpdateInstaller()
    if ($installerCheck.IsBusy) {
        Write-Host "Windows Update installer is already busy. Skipping Step 2 to avoid corruption." -ForegroundColor Red
        throw "WU_BUSY"
    }
    if ($installerCheck.RebootRequiredBeforeInstallation) {
        Write-Host "WARNING: Windows requires a restart to finish a previous update first." -ForegroundColor Yellow
        $cont = Read-TimedYesNo -Prompt "Proceed checking anyway? [Y/N] (5m timeout)" -TimeoutSec $PromptTimeoutSec
        if ($cont -eq '__TIMEOUT__') { throw "USER_TIMEOUT" }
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
        Write-Host "Microsoft Update opt-in skipped (using default Windows Update): $($_.Exception.Message)" -ForegroundColor DarkGray
    }

    $searcher = $session.CreateUpdateSearcher()
    try { $searcher.Online = $true } catch {}
    if ($muReady) {
        $searcher.ServerSelection = 3
        $searcher.ServiceID = $muId
    } else {
        $searcher.ServerSelection = 0
    }

    Write-Host "Scanning for pending updates and drivers (this may take 1-3 minutes)..." -ForegroundColor Gray
    $searchResult = $searcher.Search("IsInstalled=0 and IsHidden=0")
    if ($searchResult.ResultCode -ne 2) {
        Write-Host "Warning: Update search result code = $($searchResult.ResultCode)" -ForegroundColor Yellow
    }

    $safeList    = New-Object System.Collections.Generic.List[object]
    $skippedList = New-Object System.Collections.Generic.List[object]

    $fwPattern      = '(?i)\b(firmware|bios|uefi|insyde|phoenix\s*bios|american\s*megatrends|ami\s*bios|capsule\s*update|embedded\s*controller|ec\s*firmware|pd\s*firmware|retimer|system\s*hardware\s*update|management\s*engine|mei|me\s*firmware|tpm\s*firmware|ftpm|microcode|ssd\s*firmware|nvme\s*firmware|dock\s*firmware|thunderbolt\s*firmware|rom\s*update|flash\s*update|bios\s*update)\b'
    $gpuPattern     = '(?i)(-\s*display\b|\bgraphics\b|\bgeforce\b|\bradeon\b|\bquadro\b|\bdisplaylink\b|\bwddm\b|\bvideo\s*adapter\b|\bdisplay\s*adapter\b|\bnvidia\b.*\b(display|graphics|geforce|quadro|rtx|gtx|wddm)\b|\bintel\s*(\(r\)\s*)?(hd|uhd|iris|arc)\b)'
    $storagePattern = '(?i)(-\s*scsiadapter\b|-\s*hdc\b|-\s*diskdrive\b|\bintel\s*vmd\b|\brapid\s*storage\b|\brst\s*controller\b|\braid\s*controller\b|\bstorage\s*controller\b|\bnvme\s*controller\b|\bahci\b|\bsata\s*controller\b|\biastor\b|\bstornvme\b|\bjmicron\b|\basmedia\b)'
    $previewPattern = '(?i)(\bpreview\b|\bbeta\b|\binsider\b|\bfeature\s*update\b|\bfeature\s*upgrade\b|\brelease\s*candidate\b|\bupgrade\s*to\s*windows\b|^windows\s*1[01],?\s*version\s*2\dh\d)'

    foreach ($u in $searchResult.Updates) {
        $title      = [string]$u.Title
        $uType      = 1
        $desc       = ""
        $drvClass   = ""
        $drvModel   = ""
        $catText    = ""
        $sizeMB     = 0
        $mayReboot  = $false
        $needsInput = $false

        try { $uType = [int]$u.Type } catch {}
        try { $desc = [string]$u.Description } catch {}
        try { $drvClass = [string]$u.DriverClass } catch {}
        try { $drvModel = [string]$u.DriverModel } catch {}
        try {
            $cats = @()
            foreach ($c in $u.Categories) { $cats += [string]$c.Name }
            $catText = $cats -join " | "
        } catch {}
        try { $sizeMB = [math]::Round(($u.MaxDownloadSize / 1MB), 1) } catch {}
        try { $mayReboot = ($u.InstallationBehavior.RebootBehavior -ne 0) } catch {}
        try { $needsInput = [bool]$u.InstallationBehavior.CanRequestUserInput } catch {}

        # Check description for firmware ONLY on Driver updates (prevents skipping OS security patches)
        $isFwMatch = ($catText -match '(?i)\b(firmware|bios|uefi)\b') -or
                     ($drvClass -match '(?i)firmware') -or
                     ($title -match $fwPattern) -or
                     ($drvModel -match $fwPattern) -or
                     (($uType -eq 2) -and ($desc -match $fwPattern))

        $skipReason = $null
        if ($isFwMatch) {
            $skipReason = "Firmware/BIOS/UEFI/ME (brick risk)"
        } elseif ($drvClass -match '(?i)display' -or $title -match $gpuPattern -or $drvModel -match $gpuPattern) {
            $skipReason = "Display/GPU/DisplayLink driver (black screen/taskbar/BSOD risk)"
        } elseif ($drvClass -match '(?i)(scsiadapter|hdc|raid|diskdrive)' -or $title -match $storagePattern -or $drvModel -match $storagePattern) {
            $skipReason = "Storage/RAID/VMD/Disk driver (boot BSOD risk)"
        } elseif ($catText -match '(?i)\b(upgrades|feature\s*packs)\b' -or $title -match $previewPattern) {
            $skipReason = "Preview/Beta/Feature Upgrade (stability risk)"
        } elseif ($needsInput) {
            $skipReason = "Requires interactive user input"
        }

        if ($skipReason) {
            [void]$skippedList.Add([PSCustomObject]@{ Title = $title; Reason = $skipReason })
        } else {
            $kindTag = if ($uType -eq 2) { "Driver" } else { "Windows/Software" }
            [void]$safeList.Add([PSCustomObject]@{ Update = $u; Title = $title; Kind = $kindTag; SizeMB = $sizeMB; MayReboot = $mayReboot })
        }
    }

    if ($skippedList.Count -gt 0) {
        Write-Host "`n--- SKIPPED (High-Risk / Excluded: $($skippedList.Count)) ---" -ForegroundColor Yellow
        foreach ($sk in $skippedList) {
            Write-Host "  [SKIP] $($sk.Title)" -ForegroundColor Gray
            Write-Host "         Reason: $($sk.Reason)" -ForegroundColor DarkGray
        }
    }

    if ($safeList.Count -eq 0) {
        Write-Host "`nNo safe pending updates or drivers found." -ForegroundColor Gray
    } else {
        Write-Host "`n--- SAFE UPDATES TO INSTALL ($($safeList.Count)) ---" -ForegroundColor White
        for ($i = 0; $i -lt $safeList.Count; $i++) {
            $item = $safeList[$i]
            $rbTag = if ($item.MayReboot) { " [May need reboot]" } else { "" }
            Write-Host ("  [{0}] [{1}] (Max est. {2} MB){3} {4}" -f ($i + 1), $item.Kind, $item.SizeMB, $rbTag, $item.Title) -ForegroundColor Gray
            if ($activeRemote.Count -gt 0 -and $item.Title -match '(?i)\b(net|wifi|wi-fi|wireless|ethernet|lan)\b') {
                Write-Host "      Note: Network driver while VPN/remote session is active." -ForegroundColor Yellow
            }
        }
        Write-Host "Note: 'Max est.' is Microsoft's upper bound, not actual download size." -ForegroundColor DarkGray
        Write-Host "Large Windows cumulative updates can take 15-30+ minutes to install." -ForegroundColor DarkGray

        $confirm = Read-TimedYesNo -Prompt "`nInstall these $($safeList.Count) safe update(s)? [Y/N] (5m timeout)" -TimeoutSec $PromptTimeoutSec
        if ($confirm -eq '__TIMEOUT__') { throw "USER_TIMEOUT" }

        if ($confirm -eq 'Y') {
            $dlColl = New-Object -ComObject Microsoft.Update.UpdateColl
            foreach ($item in $safeList) {
                if (-not $item.Update.EulaAccepted) {
                    try { $item.Update.AcceptEula() } catch {}
                }
                [void]$dlColl.Add($item.Update)
            }

            Write-Host "`nDownloading approved updates (do not close this window)..." -ForegroundColor Gray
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
                Write-Host "Installing $($instColl.Count) downloaded update(s) (DO NOT close or reboot PC)..." -ForegroundColor White
                $installer = $session.CreateUpdateInstaller()
                $installer.Updates = $instColl
                $instResult = $installer.Install()

                Write-Host "`n--- INSTALL RESULTS ---" -ForegroundColor White
                for ($i = 0; $i -lt $instColl.Count; $i++) {
                    $inRes = $instResult.GetUpdateResult($i)
                    $statusText = Get-UpdateResultText $inRes.ResultCode
                    $color = if ($inRes.ResultCode -eq 2) { "White" } elseif ($inRes.ResultCode -eq 3) { "Yellow" } else { "Red" }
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
    Write-Host "`n=== UPDATER FINISHED ===" -ForegroundColor White
    if ($needReboot) {
        Write-Host "ACTION NEEDED: Restart PC (Option 11 in main menu) to finish applying updates." -ForegroundColor Yellow
    }
} catch {
    $msg = $_.Exception.Message
    if ($msg -eq "USER_TIMEOUT") {
        $timedOut = $true
        Write-Host "Updater exited due to 5-minute idle timeout. Releasing lock now." -ForegroundColor Yellow
    } elseif ($msg -eq "WU_BUSY" -or $msg -eq "WU_REBOOT_FIRST" -or $msg -eq "WU_DISABLED") {
        Write-Host "Update step stopped safely ($msg)." -ForegroundColor Yellow
    } else {
        Write-Host "Updater encountered an error: $msg" -ForegroundColor Red
    }
} finally {
    if ($ownsLock) {
        if ($transcriptActive) {
            try { Stop-Transcript | Out-Null } catch {}
        }
        if (Test-Path -LiteralPath $PidFile) {
            $storedPid = (Get-Content -LiteralPath $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($storedPid -and $storedPid.Trim() -eq "$PID") {
                Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
            }
        }
        try { $mutex.ReleaseMutex() } catch {}
    }
    if ($null -ne $mutex) { $mutex.Dispose() }
    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue
    }
}

$closeWaitSec = if ($timedOut) { 15 } else { 60 }
Write-Host "Log saved to: $LogPath" -ForegroundColor DarkGray
Write-Host "Lock released. Window will auto-close in $closeWaitSec seconds (press any key to close now)..." -ForegroundColor Gray
$closeSw = [System.Diagnostics.Stopwatch]::StartNew()
while ($closeSw.Elapsed.TotalSeconds -lt $closeWaitSec) {
    try {
        if ([console]::KeyAvailable) {
            [void][console]::ReadKey($true)
            break
        }
    } catch {
        try { Read-Host "Press Enter to close" | Out-Null } catch {}
        break
    }
    Start-Sleep -Milliseconds 150
}
'@

    try {
        Set-Content -LiteralPath $bgScript -Value $updateScript -Encoding ASCII -Force -ErrorAction Stop
        $child = Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$bgScript`"" -WorkingDirectory $StateDir -PassThru -ErrorAction Stop
        if ($child) {
            Set-Content -LiteralPath $PidFile -Value "$($child.Id)" -Encoding ASCII -Force -ErrorAction SilentlyContinue
        }
        Write-Host "Safe background updater launched in a separate window." -ForegroundColor White
        Write-Host "Closing this menu after 5m timeout will NOT interrupt it." -ForegroundColor DarkGray
    } catch {
        Write-Host "Failed to launch background updater: $($_.Exception.Message)" -ForegroundColor Red
        Remove-Item -LiteralPath $bgScript -Force -ErrorAction SilentlyContinue
    }
}

# 10. Main Menu Loop (Scheme B: Minimalist Monochrome Black/White/Gray)
while ($true) {
    Clear-Host
    $pcNow = Get-Date -Format "yyyy-MM-dd HH:mm"
    Write-Host "-------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host " T H E   O N E   S Y S T E M S   " -ForegroundColor White -NoNewline
    Write-Host $ScriptVersion -ForegroundColor Gray
    Write-Host " Authorized Operations Terminal      " -ForegroundColor DarkGray -NoNewline
    Write-Host $pcNow -ForegroundColor Gray
    Write-Host " Updated: $BuildUpdatedAt" -ForegroundColor DarkGray
    Write-Host "-------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host ""
    Write-MenuItem -Key "1"  -Label "Reactivate THE ONE PC Authorized Windows"
    Write-MenuItem -Key "2"  -Label "Reactivate THE ONE PC Office"
    Write-MenuItem -Key "3"  -Label "Full THE ONE Activation Suite (ORI KM)"
    Write-MenuItem -Key "4"  -Label "THE ONE PC Optimization (Clear Temp & Cache)"
    Write-MenuItem -Key "5"  -Label "Install Essential Apps (WinGet)"
    Write-MenuItem -Key "6"  -Label "Remove Bloatware, Copilot & Optional OneDrive"
    Write-MenuItem -Key "7"  -Label "Enable MM Agent & Safe Optimization Suite"
    Write-MenuItem -Key "8"  -Label "Safe Driver, WU & App Updater (Preview, BG)"
    Write-MenuItem -Key "9"  -Label "One-Click ALL Optimizations (Modules 4 + 6 + 7)"
    Write-MenuItem -Key "10" -Label "Disable Smart App Control (Win11 22H2+, Irreversible!)" -KeyColor Yellow -LabelColor Yellow
    Write-MenuItem -Key "11" -Label "Restart PC Safely (Update Guard + Confirm)" -KeyColor Red -LabelColor Red
    Write-MenuItem -Key "0"  -Label "Exit Terminal" -KeyColor DarkGray -LabelColor DarkGray
    Write-Host "-------------------------------------------------------" -ForegroundColor DarkGray

    Show-BottomLogo
    $rawChoice = Read-ConsoleInput -Prompt "> Select module: " -Timeout $DefaultTimeoutSec -PromptColor White
    Clear-BottomLogo
    if ($null -eq $rawChoice) { exit }
    $choice = $rawChoice.Trim()
    $ranAction = $false

    switch ($choice) {
        '1' {
            $ranAction = $true
            Start-ExternalToolWindow -Mode "HWID"
        }
        '2' {
            $ranAction = $true
            Start-ExternalToolWindow -Mode "Ohook"
        }
        '3' {
            $ranAction = $true
            Start-ExternalToolWindow -Mode "MENU"
        }
        '4' {
            $ranAction = $true
            Clear-TempFilesSafely
        }
        '5' {
            $ranAction = $true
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
                Write-Host "Installing Essential Apps (Chrome, 7-Zip, VLC, WhatsApp)..." -ForegroundColor Gray
                foreach ($appId in $apps) {
                    $installArgs = @("install", "-e", "--id", $appId, "--accept-source-agreements", "--accept-package-agreements")
                    if ($hasNonInt) { $installArgs += "--disable-interactivity" }
                    Write-Host "-> $appId" -ForegroundColor White
                    try {
                        $global:LASTEXITCODE = 0
                        & winget @installArgs
                        if ($LASTEXITCODE -ne 0) {
                            $hexCode = ("0x{0:X8}" -f ($LASTEXITCODE -band 0xFFFFFFFFL))
                            Write-Host "   Note: $appId returned exit code $LASTEXITCODE ($hexCode; may already be installed or failed)." -ForegroundColor Yellow
                        }
                    } catch {
                        Write-Host "   Failed to install $($appId): $($_.Exception.Message)" -ForegroundColor Red
                    }
                }
                Write-Host "Essential Apps step finished." -ForegroundColor White
            }
        }
        '6' {
            $ranAction = $true
            Write-Host "Make sure this PC does NOT rely on OneDrive to sync Desktop/Documents/Pictures." -ForegroundColor Yellow
            $odAns = Read-ConsoleInput -Prompt "[Y] Remove Copilot+Social+OneDrive | [S] Skip OneDrive | [N] Cancel: " -Timeout $DefaultTimeoutSec -PromptColor Gray
            if ($null -eq $odAns) { exit }
            $odAns = $odAns.Trim().ToUpper()
            if ($odAns -eq 'Y') {
                Run-BloatwareRemoval -RemoveOneDrive $true
                Write-Host "Selected bloatware, Copilot, and OneDrive cleanup finished." -ForegroundColor White
            } elseif ($odAns -eq 'S') {
                Run-BloatwareRemoval -RemoveOneDrive $false
                Write-Host "Selected bloatware and Copilot cleanup finished (OneDrive kept)." -ForegroundColor White
            } else {
                Write-Host "Cancelled." -ForegroundColor DarkGray
            }
        }
        '7' {
            $ranAction = $true
            Clear-Host
            Run-OptimizationSuite
        }
        '8' {
            $ranAction = $true
            Start-SafeBackgroundUpdater
        }
        '9' {
            $ranAction = $true
            Write-Host "Make sure this PC does NOT rely on OneDrive to sync Desktop/Documents/Pictures." -ForegroundColor Yellow
            $odAns9 = Read-ConsoleInput -Prompt "[Y] Include OneDrive removal | [S] Keep OneDrive | [N] Cancel: " -Timeout $DefaultTimeoutSec -PromptColor Gray
            if ($null -eq $odAns9) { exit }
            $odAns9 = $odAns9.Trim().ToUpper()
            if ($odAns9 -eq 'Y' -or $odAns9 -eq 'S') {
                Clear-Host
                Write-Host "--- STEP 1: CLEARING SYSTEM TEMP FILES (SAFE) ---" -ForegroundColor White
                Clear-TempFilesSafely
                Write-Host ""
                Write-Host "--- STEP 2: REMOVING BLOATWARE & COPILOT ---" -ForegroundColor White
                Run-BloatwareRemoval -RemoveOneDrive ($odAns9 -eq 'Y')
                Write-Host ""
                Write-Host "--- STEP 3: SAFE SYSTEM OPTIMIZATION ---" -ForegroundColor White
                Run-OptimizationSuite
            } else {
                Write-Host "Cancelled." -ForegroundColor DarkGray
            }
        }
        '10' {
            $ranAction = $true
            $buildNum = 0
            try {
                $buildNum = [int](Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue).CurrentBuildNumber
            } catch {}
            if ($buildNum -gt 0 -and $buildNum -lt 22621) {
                Write-Host "Smart App Control requires Windows 11 22H2 (Build 22621+). Skipping on Build $buildNum." -ForegroundColor Yellow
            } else {
                $ciPath = "HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy"
                $currentSac = $null
                if (Test-Path -Path $ciPath) {
                    $prop = Get-ItemProperty -Path $ciPath -Name "VerifiedAndReputablePolicyState" -ErrorAction SilentlyContinue
                    if ($null -ne $prop) { $currentSac = $prop.VerifiedAndReputablePolicyState }
                }
                if ($currentSac -eq 0) {
                    Write-Host "Smart App Control is already Off (0)." -ForegroundColor White
                } else {
                    Write-Host "WARNING: Turning Smart App Control OFF on Windows 11 is traditionally IRREVERSIBLE." -ForegroundColor Red
                    Write-Host "Re-enabling it may require resetting or reinstalling Windows." -ForegroundColor Yellow
                    $sacConfirm = Read-ConsoleInput -Prompt "Type YES to disable Smart App Control (anything else cancels): " -Timeout $DefaultTimeoutSec -PromptColor Gray
                    if ($null -eq $sacConfirm) { exit }
                    if ($sacConfirm.Trim().ToUpper() -eq 'YES') {
                        try {
                            if (-not (Test-Path -Path $ciPath)) { New-Item -Path $ciPath -Force -ErrorAction Stop | Out-Null }
                            Set-ItemProperty -Path $ciPath -Name "VerifiedAndReputablePolicyState" -Value 0 -Type DWord -Force -ErrorAction Stop
                            if (Get-Command "CiTool.exe" -ErrorAction SilentlyContinue) {
                                $global:LASTEXITCODE = 0
                                & CiTool.exe -r 2>&1 | Out-Null
                                if ($LASTEXITCODE -eq 0) {
                                    Write-Host "Code Integrity policy refreshed via CiTool.exe -r." -ForegroundColor White
                                } else {
                                    Write-Host "CiTool.exe -r returned exit code $LASTEXITCODE; a restart may be needed." -ForegroundColor Yellow
                                }
                            }
                            Write-Host "Smart App Control registry set to Off (0)." -ForegroundColor White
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
            $busy = Test-SystemUpdateBusy -IncludeWU
            if ($busy.Count -gt 0) {
                Write-Host "RESTART BLOCKED: Active update or installer detected!" -ForegroundColor Red
                Write-Host "Busy items: $($busy -join ', ')" -ForegroundColor Yellow
                Write-Host "Interrupting updates can cause rollback, missing taskbar, or BSOD." -ForegroundColor Yellow
                Write-Host "Wait until all updates complete, then try Option [11] again." -ForegroundColor Gray
            } else {
                Write-Host "Save all open documents and close important work before restarting." -ForegroundColor Yellow
                $rbConfirm = Read-ConsoleInput -Prompt "Type YES to restart this PC now (anything else cancels): " -Timeout $DefaultTimeoutSec -PromptColor Gray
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
        if ($ranAction) {
            Ensure-ExplorerRunning
            Write-Host "`nOperation finished." -ForegroundColor Gray
        }
        $returnWait = Read-ConsoleInput -Prompt "Press Enter to return to Main Menu... (5m timeout)" -Timeout $DefaultTimeoutSec -PromptColor DarkGray
        if ($null -eq $returnWait) { exit }
    }
}
