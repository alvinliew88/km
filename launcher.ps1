# 1. 物理清空键盘向上方向键的历史记录
if (Get-Module PSReadLine) {
    [Microsoft.PowerShell.PSConsoleReadLine]::ClearHistory()
    $HistoryFilePath = (Get-PSReadLineOption).HistorySavePath
    if ($null -ne $HistoryFilePath -and (Test-Path $HistoryFilePath)) {
        Clear-Content -Path $HistoryFilePath -Force -ErrorAction SilentlyContinue
    }
}

# 2. 强制管理员提权
if (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm https://raw.githubusercontent.com/alvinliew88/km/main/launcher.ps1 | iex`"" -Verb RunAs
    exit
}

# 3. 强制窗口顶层显示 (带静默容错)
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
    [TopWindowAPI]::SetForegroundWindow([TopWindowAPI]::GetConsoleWindow()) | Out-Null
} catch {}

# 4. 倒计时输入监听器 (带星号掩码，默认超时 300 秒 / 5 分钟)
function Read-ConsoleInput {
    param (
        [string]$Prompt,
        [int]$Timeout = 300,
        [switch]$IsPassword
    )
    Write-Host $Prompt -NoNewline
    $inputStr = ""
    $start = Get-Date

    while ($true) {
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
            } else {
                $inputStr += $key.KeyChar
                if ($IsPassword) { Write-Host "*" -NoNewline }
                else { Write-Host $key.KeyChar -NoNewline }
            }
            $start = Get-Date
        }

        if ((Get-Date).Subtract($start).TotalSeconds -ge $Timeout) {
            return $null
        }
        Start-Sleep -Milliseconds 50
    }
}

# 5. 极简密码锁验证 (超时 300 秒 / 5 分钟)
Clear-Host
$authCode = Read-ConsoleInput -Prompt "$ " -Timeout 300 -IsPassword

if ($null -eq $authCode -or $authCode -ne "8888") {
    exit
}

# 6. 任务栏防丢失保护函数 (安全重启 & 兜底检测)
function Ensure-ExplorerRunning {
    if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) {
        Write-Host "Explorer not running. Restoring Taskbar..." -ForegroundColor Yellow
        try {
            Start-Process -FilePath "$env:WINDIR\explorer.exe" -ErrorAction Stop
            Start-Sleep -Seconds 2
        } catch {
            Write-Host "Auto-restore failed. Open Task Manager (Ctrl+Shift+Esc) -> Run new task -> explorer.exe" -ForegroundColor Red
        }
    }
}

function Restart-ExplorerSafely {
    # 确保 Windows 允许在 Explorer 崩溃后自动拉起任务栏
    $winlogonPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
    if (Test-Path $winlogonPath) {
        Set-ItemProperty -Path $winlogonPath -Name "AutoRestartShell" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    }

    # 若后台正在安装驱动、系统更新或 MSI 安装包，则跳过强杀 Explorer 以保护任务栏
    $busyProcs = Get-Process -Name "TiWorker", "TrustedInstaller", "drvinst", "msiexec" -ErrorAction SilentlyContinue
    if ($busyProcs) {
        Write-Host "Active update/driver installer detected. Skipping Explorer restart to protect Taskbar." -ForegroundColor Yellow
        Write-Host "Visual effects will apply automatically after the next PC restart." -ForegroundColor DarkGray
        return
    }

    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue

    # 最多等待 6 秒，优先让 Windows (Winlogon) 自动以普通用户权限恢复任务栏
    $restored = $false
    for ($i = 0; $i -lt 6; $i++) {
        Start-Sleep -Seconds 1
        if (Get-Process -Name explorer -ErrorAction SilentlyContinue) {
            $restored = $true
            break
        }
    }

    # 若超过 6 秒仍未自动拉起，则手动启动 explorer.exe 兜底
    if (-not $restored) {
        Write-Host "Auto-restart delayed. Manually restoring Windows Explorer..." -ForegroundColor Yellow
        try {
            Start-Process -FilePath "$env:WINDIR\explorer.exe" -ErrorAction Stop
            Start-Sleep -Seconds 2
        } catch {
            Write-Host "Could not start explorer.exe automatically: $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    if (Get-Process -Name explorer -ErrorAction SilentlyContinue) {
        Write-Host "Explorer & Taskbar verified running." -ForegroundColor Green
    } else {
        Write-Host "Warning: Explorer not detected. Press Ctrl+Shift+Esc -> Run new task -> explorer.exe" -ForegroundColor Red
    }
}

# 7. 核心优化函数 (已移除禁用 WSearch，并启用安全重启 Explorer)
function Run-OptimizationSuite {
    Write-Host "===================================================" -ForegroundColor Cyan
    Write-Host "   THE ONE SYSTEMS - Ultimate Optimization Suite   " -ForegroundColor Cyan
    Write-Host "===================================================" -ForegroundColor Cyan

    Write-Host "[1/5] Enabling MMAgent Memory Compression..." -ForegroundColor Green
    Enable-MMAgent -MemoryCompression -ErrorAction SilentlyContinue

    Write-Host "[2/5] Disabling SysMain (Superfetch)..." -ForegroundColor Green
    Stop-Service -Name "SysMain" -Force -ErrorAction SilentlyContinue
    Set-Service -Name "SysMain" -StartupType Disabled -ErrorAction SilentlyContinue

    Write-Host "[3/5] Disabling DiagTrack & Telemetry..." -ForegroundColor Green
    Stop-Service -Name "DiagTrack" -Force -ErrorAction SilentlyContinue
    Set-Service -Name "DiagTrack" -StartupType Disabled -ErrorAction SilentlyContinue
    $DiagPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection"
    if (!(Test-Path $DiagPath)) { New-Item -Path $DiagPath -Force | Out-Null }
    Set-ItemProperty -Path $DiagPath -Name "AllowTelemetry" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

    Write-Host "[4/5] Applying Performance Visual Effects..." -ForegroundColor Green
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" -Name "VisualFXSetting" -Value 3 -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "FontSmoothing" -Value "2" -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "IconsOnly" -Value 0 -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "DropShadow" -Value 1 -Force -ErrorAction SilentlyContinue

    Write-Host "[5/5] Safely restarting Explorer for visual application..." -ForegroundColor Green
    Restart-ExplorerSafely

    Write-Host "===================================================" -ForegroundColor Cyan
    Write-Host "   Optimization Complete!                          " -ForegroundColor Cyan
    Write-Host "===================================================" -ForegroundColor Cyan
}

# 8. 卸载无用软件及 Copilot/OneDrive 核心逻辑块
function Run-BloatwareRemoval {
    Write-Host "Disabling Copilot & Telemetry..." -ForegroundColor Yellow
    $CopilotPath = "HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot"
    if (!(Test-Path $CopilotPath)) { New-Item -Path $CopilotPath -Force | Out-Null }
    Set-ItemProperty -Path $CopilotPath -Name "TurnOffWindowsCopilot" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "ShowCopilotButton" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

    Write-Host "Terminating and Uninstalling OneDrive..." -ForegroundColor Yellow
    Stop-Process -Name "OneDrive" -Force -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "OneDrive" -ErrorAction SilentlyContinue
    $onedrive32 = "$env:SystemRoot\System32\OneDriveSetup.exe"
    $onedrive64 = "$env:SystemRoot\SysWOW64\OneDriveSetup.exe"
    if (Test-Path $onedrive64) { Start-Process $onedrive64 -ArgumentList "/uninstall" -Wait -NoNewWindow -ErrorAction SilentlyContinue }
    elseif (Test-Path $onedrive32) { Start-Process $onedrive32 -ArgumentList "/uninstall" -Wait -NoNewWindow -ErrorAction SilentlyContinue }
    Get-AppxPackage *OneDriveSync* | Remove-AppxPackage -ErrorAction SilentlyContinue

    Write-Host "Removing Social Media Bloatware..." -ForegroundColor Yellow
    Get-AppxPackage *TikTok* | Remove-AppxPackage -ErrorAction SilentlyContinue
    Get-AppxPackage *Instagram* | Remove-AppxPackage -ErrorAction SilentlyContinue
    Get-AppxPackage *Facebook* | Remove-AppxPackage -ErrorAction SilentlyContinue
}

# 9. 主菜单循环
while ($true) {
    Clear-Host
    Write-Host "---------------------------------------------------" -ForegroundColor Cyan
    Write-Host " T H E   O N E   S Y S T E M S   v2.0" -ForegroundColor Cyan
    Write-Host " Authorized Operations Terminal (Cloud Edition)" -ForegroundColor DarkGray
    Write-Host "---------------------------------------------------" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "[1]  Reactivate THE ONE PC Authorized Windows" -ForegroundColor Green
    Write-Host "[2]  Reactivate THE ONE PC Office" -ForegroundColor Green
    Write-Host "[3]  Full THE ONE Activation Suite (ORI KM)" -ForegroundColor Green
    Write-Host "[4]  THE ONE PC Optimization (Clear Temp & Cache)" -ForegroundColor Green
    Write-Host "[5]  Install Essential Apps (WinGet)" -ForegroundColor Green
    Write-Host "[6]  Remove Bloatware, OneDrive & Copilot (Speed Up)" -ForegroundColor Green
    Write-Host "[7]  Enable MM Agent & Full Optimization Suite" -ForegroundColor Green
    Write-Host "[8]  Detect & Update ALL Drivers + WinGet (Background)" -ForegroundColor Cyan
    Write-Host "[9]  One-Click ALL Optimizations (Modules 4 + 6 + 7)" -ForegroundColor Magenta
    Write-Host "[10] Disable / Turn Off Smart App Control (Instant)" -ForegroundColor Yellow
    Write-Host "[11] Restart PC Immediately" -ForegroundColor Red
    Write-Host "[0]  Exit Terminal" -ForegroundColor DarkGray
    Write-Host "---------------------------------------------------" -ForegroundColor Cyan

    $choice = Read-ConsoleInput -Prompt "> Select module: " -Timeout 300

    if ($null -eq $choice) { exit }

    switch ($choice) {
        '1' {
            Write-Host "Activating Windows via MAS HWID..." -ForegroundColor Yellow
            & ([ScriptBlock]::Create((irm https://get.activated.win))) /HWID
        }
        '2' {
            Write-Host "Activating Office via MAS Ohook..." -ForegroundColor Yellow
            & ([ScriptBlock]::Create((irm https://get.activated.win))) /Ohook
        }
        '3' {
            Write-Host "Downloading and executing Ohook_Activation_AIO.cmd from GitHub..." -ForegroundColor Yellow
            $cmdPath = "$env:TEMP\Ohook_Activation_AIO.cmd"
            Invoke-WebRequest -Uri "https://raw.githubusercontent.com/alvinliew88/km/main/Ohook_Activation_AIO.cmd" -OutFile $cmdPath -UseBasicParsing
            Start-Process -FilePath $cmdPath -Wait
            Remove-Item $cmdPath -Force -ErrorAction SilentlyContinue
        }
        '4' {
            Write-Host "Clearing System Temp Files..." -ForegroundColor Yellow
            Remove-Item -Path "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "$env:windir\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host "Cleanup Complete." -ForegroundColor Green
        }
        '5' {
            Write-Host "Installing Essential Apps (Google Chrome, 7-Zip, VLC, WhatsApp)..." -ForegroundColor Yellow
            winget install -e --id Google.Chrome --accept-source-agreements --accept-package-agreements
            winget install -e --id 7zip.7zip --accept-source-agreements --accept-package-agreements
            winget install -e --id VideoLAN.VLC --accept-source-agreements --accept-package-agreements
            winget install -e --id WhatsApp.WhatsApp --accept-source-agreements --accept-package-agreements
            Write-Host "Installation Complete." -ForegroundColor Green
        }
        '6' {
            Run-BloatwareRemoval
            Write-Host "Bloatware & Background Services removed safely." -ForegroundColor Green
        }
        '7' {
            Clear-Host
            Run-OptimizationSuite
        }
        '8' {
            Write-Host "Launching independent background updater window..." -ForegroundColor Cyan
            $updateScript = @'
function Ensure-Explorer {
    if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) {
        Write-Host "Explorer stopped unexpectedly. Restoring Taskbar..." -ForegroundColor Yellow
        Start-Process -FilePath "$env:WINDIR\explorer.exe" -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
}

$winlogonPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
if (Test-Path $winlogonPath) {
    Set-ItemProperty -Path $winlogonPath -Name "AutoRestartShell" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
}

Write-Host "Note: Your screen may flash briefly if a display driver is updated." -ForegroundColor DarkGray
Write-Host "=== [1/2] Updating All Apps via WinGet ===" -ForegroundColor Yellow
winget upgrade --all --accept-source-agreements --accept-package-agreements
Ensure-Explorer

Write-Host "`n=== [2/2] Detecting & Installing All Windows Drivers (PSWindowsUpdate) ===" -ForegroundColor Yellow
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
if (-not (Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue)) {
    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
}
if (-not (Get-Module -ListAvailable -Name PSWindowsUpdate)) {
    Install-Module -Name PSWindowsUpdate -Force -Confirm:$false
}
Import-Module PSWindowsUpdate
Get-WindowsUpdate -MicrosoftUpdate -AcceptAll -Install -IgnoreReboot
Ensure-Explorer

Write-Host "`n=== ALL DRIVER & APP UPDATES COMPLETE ===" -ForegroundColor Green
Write-Host "You can close this window now (restart PC via Option 11 if drivers were updated)." -ForegroundColor Cyan
Read-Host "Press Enter to close"
'@
            $encodedCmd = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($updateScript))
            Start-Process powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encodedCmd" -Verb RunAs
            Write-Host "Background updater started in a separate window! Closing this menu after 5m timeout will NOT stop it." -ForegroundColor Green
        }
        '9' {
            Clear-Host
            Write-Host "--- STEP 1: CLEARING SYSTEM TEMP FILES ---" -ForegroundColor Yellow
            Remove-Item -Path "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "$env:windir\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host "Cleanup Complete.`n" -ForegroundColor Green

            Write-Host "--- STEP 2: REMOVING BLOATWARE & COPILOT/ONEDRIVE ---" -ForegroundColor Yellow
            Run-BloatwareRemoval
            Write-Host "Bloatware removed.`n" -ForegroundColor Green

            Write-Host "--- STEP 3: SYSTEM OPTIMIZATION ---" -ForegroundColor Yellow
            Run-OptimizationSuite
        }
        '10' {
            Write-Host "Disabling Smart App Control (No Restart Mode)..." -ForegroundColor Yellow
            $ciPath = "HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy"
            if (!(Test-Path $ciPath)) { New-Item -Path $ciPath -Force | Out-Null }
            Set-ItemProperty -Path $ciPath -Name "VerifiedAndReputablePolicyState" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
            if (Get-Command "CiTool.exe" -ErrorAction SilentlyContinue) {
                & CiTool.exe -r | Out-Null
                Write-Host "Code Integrity policy refreshed via CiTool.exe -r." -ForegroundColor Green
            }
            Write-Host "Smart App Control registry set to Off (0) without closing terminal." -ForegroundColor Green
        }
        '11' {
            Clear-Host
            Write-Host "Initiating Immediate System Restart..." -ForegroundColor Red
            Restart-Computer -Force
        }
        '0' { exit }
        default {
            Write-Host "Invalid option. Please try again." -ForegroundColor Red
        }
    }

    if ($choice -ne '11' -and $choice -ne '0') {
        Ensure-ExplorerRunning
        Write-Host "`nOperation finished." -ForegroundColor Cyan
        $returnWait = Read-ConsoleInput -Prompt "Press Enter to return to Main Menu... (5m timeout)" -Timeout 300
        if ($null -eq $returnWait) { exit }
    }
}
