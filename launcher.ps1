# ===============================================================
# THE ONE SYSTEMS - launcher.ps1 v2.2 (Final)
# ===============================================================

# 0. 确保中文输出与输入正常显示 (UTF-8)
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    [Console]::InputEncoding  = [System.Text.Encoding]::UTF8
} catch {}

# 1. 清空历史记录与安全退出函数 (含未加载 PSReadLine 时的路径兜底)
function Clear-SessionInputHistory {
    try {
        Clear-History -ErrorAction SilentlyContinue
    } catch {}

    $historyPaths = @()
    try {
        if (Get-Module PSReadLine) {
            [Microsoft.PowerShell.PSConsoleReadLine]::ClearHistory()
            $optPath = (Get-PSReadLineOption).HistorySavePath
            if (-not [string]::IsNullOrWhiteSpace($optPath)) {
                $historyPaths += $optPath
            }
        }
    } catch {}

    if (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
        $defaultHistory = Join-Path $env:APPDATA "Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt"
        if ($historyPaths -notcontains $defaultHistory) {
            $historyPaths += $defaultHistory
        }
    }

    foreach ($path in $historyPaths) {
        try {
            if (Test-Path -LiteralPath $path) {
                Clear-Content -LiteralPath $path -Force -ErrorAction SilentlyContinue
            }
        } catch {}
    }
}

function Invoke-CleanExit {
    Clear-SessionInputHistory
    Clear-Host
    exit
}

Clear-SessionInputHistory

# 2. 强制管理员提权 (带取消 UAC 容错)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    try {
        Start-Process powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm https://raw.githubusercontent.com/alvinliew88/km/main/launcher.ps1 | iex`"" -Verb RunAs -ErrorAction Stop
    } catch {
        Write-Host "Elevation cancelled or failed / 已取消管理员提权或提权失败。" -ForegroundColor Red
        Start-Sleep -Seconds 2
    }
    Invoke-CleanExit
}

# 3. 倒计时输入监听器 (带星号掩码，过滤 Shift/Ctrl/Alt/Esc/方向键)
function Read-ConsoleInput {
    param (
        [string]$Prompt,
        [int]$Timeout = 30,
        [switch]$IsPassword
    )
    Write-Host $Prompt -NoNewline
    $inputStr = ""
    $start = Get-Date

    while ($true) {
        if ([console]::KeyAvailable) {
            $key = [console]::ReadKey($true)
            if ($key.Key -eq [ConsoleKey]::Enter) {
                Write-Host ""
                return $inputStr
            } elseif ($key.Key -eq [ConsoleKey]::Backspace) {
                if ($inputStr.Length -gt 0) {
                    $inputStr = $inputStr.Substring(0, $inputStr.Length - 1)
                    Write-Host "`b `b" -NoNewline
                    $start = Get-Date
                }
            } elseif ($key.KeyChar -ne [char]0 -and -not [char]::IsControl($key.KeyChar)) {
                $inputStr += $key.KeyChar
                if ($IsPassword) { Write-Host "*" -NoNewline }
                else { Write-Host $key.KeyChar -NoNewline }
                $start = Get-Date
            }
        }

        if (((Get-Date) - $start).TotalSeconds -ge $Timeout) {
            Write-Host ""
            return $null
        }
        Start-Sleep -Milliseconds 50
    }
}

# 4. SHA-256 哈希密码校验 (避免在脚本中直接明文写密码)
function Get-Sha256Hash {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
        $hash  = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash)).Replace("-", "")
    } finally {
        $sha.Dispose()
    }
}

$PasswordSalt = "THEONE-SALT-2026"
# 请先在本机生成哈希，把 64 位十六进制字符串替换到下方引号内
$ExpectedPasswordHash = "REPLACE_WITH_YOUR_SHA256_HASH"

Clear-Host
if ($ExpectedPasswordHash -eq "REPLACE_WITH_YOUR_SHA256_HASH" -or $ExpectedPasswordHash -notmatch '^[0-9A-Fa-f]{64}$') {
    Write-Host "[!] Password hash not configured / 尚未配置密码哈希，请先替换 `$ExpectedPasswordHash。" -ForegroundColor Red
    Start-Sleep -Seconds 3
    Invoke-CleanExit
}

$authCode = Read-ConsoleInput -Prompt "Password / 密码 $ " -Timeout 30 -IsPassword
if ($null -eq $authCode -or (Get-Sha256Hash "${PasswordSalt}:$authCode") -ne $ExpectedPasswordHash) {
    Invoke-CleanExit
}

# 5. 核心优化函数 (保留 WSearch Windows 搜索服务)
function Run-OptimizationSuite {
    Write-Host "===================================================" -ForegroundColor Cyan
    Write-Host "   THE ONE SYSTEMS - Optimization Suite / 系统优化 " -ForegroundColor Cyan
    Write-Host "===================================================" -ForegroundColor Cyan

    Write-Host "[1/5] Enabling MMAgent Memory Compression / 开启内存压缩..." -ForegroundColor Green
    Enable-MMAgent -MemoryCompression -ErrorAction SilentlyContinue

    Write-Host "[2/5] Disabling SysMain (Superfetch) / 关闭 SysMain..." -ForegroundColor Green
    Stop-Service -Name "SysMain" -Force -ErrorAction SilentlyContinue
    Set-Service -Name "SysMain" -StartupType Disabled -ErrorAction SilentlyContinue

    Write-Host "[3/5] Disabling DiagTrack & Telemetry / 关闭遥测诊断..." -ForegroundColor Green
    Stop-Service -Name "DiagTrack" -Force -ErrorAction SilentlyContinue
    Set-Service -Name "DiagTrack" -StartupType Disabled -ErrorAction SilentlyContinue
    $DiagPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection"
    if (-not (Test-Path $DiagPath)) { New-Item -Path $DiagPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $DiagPath -Name "AllowTelemetry" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

    Write-Host "[4/5] Applying Performance Visual Effects / 优化视觉效果..." -ForegroundColor Green
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" -Name "VisualFXSetting" -Value 3 -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "FontSmoothing" -Value "2" -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "IconsOnly" -Value 0 -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "DropShadow" -Value 1 -Force -ErrorAction SilentlyContinue

    Write-Host "[5/5] Restarting Explorer / 重启资源管理器应用效果..." -ForegroundColor Green
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue

    Write-Host "===================================================" -ForegroundColor Cyan
    Write-Host "   Optimization Complete / 优化完成 (已保留 WSearch)" -ForegroundColor Cyan
    Write-Host "===================================================" -ForegroundColor Cyan
}

# 6. 卸载冗余软件及 Copilot / OneDrive
function Run-BloatwareRemoval {
    Write-Host "Disabling Copilot / 关闭 Copilot..." -ForegroundColor Yellow
    $CopilotPath = "HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot"
    if (-not (Test-Path $CopilotPath)) { New-Item -Path $CopilotPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $CopilotPath -Name "TurnOffWindowsCopilot" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "ShowCopilotButton" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

    Write-Host "Terminating and Uninstalling OneDrive / 卸载 OneDrive..." -ForegroundColor Yellow
    Stop-Process -Name "OneDrive" -Force -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "OneDrive" -ErrorAction SilentlyContinue
    $onedrive32 = "$env:SystemRoot\System32\OneDriveSetup.exe"
    $onedrive64 = "$env:SystemRoot\SysWOW64\OneDriveSetup.exe"
    if (Test-Path $onedrive64) { Start-Process $onedrive64 -ArgumentList "/uninstall" -Wait -NoNewWindow -ErrorAction SilentlyContinue }
    elseif (Test-Path $onedrive32) { Start-Process $onedrive32 -ArgumentList "/uninstall" -Wait -NoNewWindow -ErrorAction SilentlyContinue }
    Get-AppxPackage *OneDriveSync* | Remove-AppxPackage -ErrorAction SilentlyContinue

    Write-Host "Removing Social Media Bloatware / 移除内置社交应用..." -ForegroundColor Yellow
    Get-AppxPackage *TikTok* | Remove-AppxPackage -ErrorAction SilentlyContinue
    Get-AppxPackage *Instagram* | Remove-AppxPackage -ErrorAction SilentlyContinue
    Get-AppxPackage *Facebook* | Remove-AppxPackage -ErrorAction SilentlyContinue
}

# 7. 全自动检查、下载并安装驱动 (PSWindowsUpdate, 带 -IgnoreReboot 与结果汇总)
function Install-AllDrivers {
    Write-Host "===================================================" -ForegroundColor Cyan
    Write-Host "   Automated Driver Update / 自动检查并安装驱动    " -ForegroundColor Cyan
    Write-Host "===================================================" -ForegroundColor Cyan
    Write-Host "[!] 更新网卡/显卡驱动时 AnyDesk 可能短暂黑屏或重连；已加 -IgnoreReboot，不会自动重启。" -ForegroundColor Yellow

    try {
        Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force -ErrorAction SilentlyContinue
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

        Write-Host "[1/3] Checking NuGet Provider / 检查 NuGet 组件..." -ForegroundColor Green
        $nuget = Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue |
            Where-Object { $_.Version -ge [version]'2.8.5.201' }
        if (-not $nuget) {
            Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -ErrorAction Stop | Out-Null
        }

        Write-Host "[2/3] Checking PSWindowsUpdate Module / 检查驱动更新模块..." -ForegroundColor Green
        if (-not (Get-Module -ListAvailable -Name PSWindowsUpdate)) {
            Set-PSRepository -Name 'PSGallery' -InstallationPolicy Trusted -ErrorAction Stop
            Install-Module -Name PSWindowsUpdate -Force -Confirm:$false -ErrorAction Stop
        }

        Write-Host "[3/3] Scanning & Installing Drivers / 扫描、下载并安装驱动..." -ForegroundColor Green
        Import-Module PSWindowsUpdate -Force -ErrorAction Stop
        $results = @(Get-WindowsUpdate -Category "Drivers" -AcceptAll -Install -IgnoreReboot -ErrorAction Stop)

        if ($results.Count -eq 0) {
            Write-Host "`nNo driver updates found. All drivers are up to date / 未发现可更新的驱动，当前已是最新。" -ForegroundColor Green
        } else {
            Write-Host ""
            $results | Format-Table -AutoSize | Out-Host

            $installedCount = @($results | Where-Object { $_.Result -eq 'Installed' } | ForEach-Object { $_.Title } | Select-Object -Unique).Count
            $failedCount    = @($results | Where-Object { $_.Result -eq 'Failed' }    | ForEach-Object { $_.Title } | Select-Object -Unique).Count
            $needReboot     = @($results | Where-Object { $_.RebootRequired -eq $true }).Count -gt 0

            if ($failedCount -gt 0) {
                Write-Host "`nDriver Update Finished with Errors / 驱动更新完成（部分失败）: Installed / 已安装 $installedCount, Failed / 失败 $failedCount" -ForegroundColor Yellow
            } elseif ($installedCount -gt 0) {
                Write-Host "`nDriver Update Complete / 驱动安装完成: $installedCount 个驱动已安装。" -ForegroundColor Green
            } else {
                $totalFound = @($results | ForEach-Object { $_.Title } | Select-Object -Unique).Count
                Write-Host "`nScan returned $totalFound driver item(s) / 扫描到 $totalFound 项驱动记录，请查看上方状态。" -ForegroundColor Yellow
            }

            if ($needReboot) {
                Write-Host "[!] Some drivers need a restart. Press [R] in Main Menu when ready / 部分驱动需重启生效，请在主菜单按 [R] 重启。" -ForegroundColor Yellow
            }
        }
    } catch {
        Write-Host "`nDriver Update Error / 驱动更新出错: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host "Hint / 提示: 请检查网络连接及 Windows Update 服务 (wuauserv) 是否正常。" -ForegroundColor DarkYellow
    }
}

# 8. 带 10 秒可取消倒计时的安全重启
function Invoke-SafeRestart {
    Clear-Host
    Write-Host "Restarting PC in 10 seconds... Press any key to cancel." -ForegroundColor Red
    Write-Host "10 秒后重启电脑... 按任意键可取消重启。" -ForegroundColor Red

    for ($i = 10; $i -ge 1; $i--) {
        Write-Host "`rCountdown / 倒计时: $i s  " -NoNewline -ForegroundColor Yellow
        $waitStart = Get-Date
        while (((Get-Date) - $waitStart).TotalSeconds -lt 1) {
            if ([console]::KeyAvailable) {
                [console]::ReadKey($true) | Out-Null
                Write-Host "`nRestart cancelled / 已取消重启。" -ForegroundColor Green
                return
            }
            Start-Sleep -Milliseconds 100
        }
    }

    Clear-SessionInputHistory
    Write-Host "`nInitiating Restart / 正在重启电脑..." -ForegroundColor Red
    Restart-Computer -Force
}

# 9. 主菜单循环 (闲置 6 分钟 / 360 秒自动清历史并退出)
while ($true) {
    Clear-Host
    Write-Host "---------------------------------------------------------------" -ForegroundColor Cyan
    Write-Host " T H E   O N E   S Y S T E M S   v2.2" -ForegroundColor Cyan
    Write-Host " Authorized Operations Terminal / 授权维护终端 (Cloud Edition)" -ForegroundColor DarkGray
    Write-Host " Idle Auto-Exit: 6 min / 闲置 6 分钟自动清历史并关闭" -ForegroundColor DarkGray
    Write-Host "---------------------------------------------------------------" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "[1] Windows Activation (Slot)       / Windows 激活（保留位）" -ForegroundColor DarkGray
    Write-Host "[2] Office Activation (Slot)        / Office 激活（保留位）" -ForegroundColor DarkGray
    Write-Host "[3] Clear Temp & Cache              / 清理系统临时文件与缓存" -ForegroundColor Green
    Write-Host "[4] Custom Remote Script (Slot)     / 自定义远程脚本（保留位）" -ForegroundColor DarkGray
    Write-Host "[5] Install Essential Apps (WinGet) / 安装常用软件 (Chrome/7-Zip/VLC/WhatsApp)" -ForegroundColor Green
    Write-Host "[6] Remove Bloatware/Copilot/1Drive / 卸载冗余应用、Copilot 与 OneDrive" -ForegroundColor Green
    Write-Host "[7] Optimization Suite (Keep Search)/ 系统优化（保留 WSearch 搜索服务）" -ForegroundColor Green
    Write-Host "[8] Auto Check & Install Drivers    / 全自动检查并安装驱动 (不自动重启)" -ForegroundColor Cyan
    Write-Host "[9] One-Click ALL Optimizations     / 一键全部优化 (模块 3 + 6 + 7)" -ForegroundColor Magenta
    Write-Host "[R] Restart PC (10s Cancelable)     / 重启电脑 (10秒倒计时可取消)" -ForegroundColor Red
    Write-Host "[0] Exit & Clear History            / 退出并清空输入记录" -ForegroundColor DarkGray
    Write-Host "---------------------------------------------------------------" -ForegroundColor Cyan

    $choice = Read-ConsoleInput -Prompt "> Select module / 请选择功能编号: " -Timeout 360

    if ($null -eq $choice) { Invoke-CleanExit }
    $choice = $choice.Trim().ToUpper()

    switch ($choice) {
        '1' {
            Write-Host "Slot reserved / 保留位：请按需填入官方授权方式。" -ForegroundColor Yellow
        }
        '2' {
            Write-Host "Slot reserved / 保留位：请按需填入官方授权方式。" -ForegroundColor Yellow
        }
        '3' {
            Write-Host "Clearing System Temp Files / 正在清理系统临时文件..." -ForegroundColor Yellow
            Remove-Item -Path "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "$env:windir\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host "Cleanup Complete / 清理完成。" -ForegroundColor Green
        }
        '4' {
            Write-Host "Slot reserved / 保留位：请按需填入你的合法脚本链接。" -ForegroundColor Yellow
        }
        '5' {
            Write-Host "Installing Essential Apps / 正在安装常用软件..." -ForegroundColor Yellow
            winget install -e --id Google.Chrome --accept-source-agreements --accept-package-agreements
            winget install -e --id 7zip.7zip --accept-source-agreements --accept-package-agreements
            winget install -e --id VideoLAN.VLC --accept-source-agreements --accept-package-agreements
            winget install -e --id WhatsApp.WhatsApp --accept-source-agreements --accept-package-agreements
            Write-Host "Installation Complete / 安装完成。" -ForegroundColor Green
        }
        '6' {
            Run-BloatwareRemoval
            Write-Host "Bloatware removed / 冗余应用清理完成。" -ForegroundColor Green
        }
        '7' {
            Clear-Host
            Run-OptimizationSuite
        }
        '8' {
            Clear-Host
            Install-AllDrivers
        }
        '9' {
            Clear-Host
            Write-Host "--- STEP 1: CLEARING SYSTEM TEMP FILES / 清理临时文件 ---" -ForegroundColor Yellow
            Remove-Item -Path "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "$env:windir\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host "Cleanup Complete / 清理完成。`n" -ForegroundColor Green

            Write-Host "--- STEP 2: REMOVING BLOATWARE / 移除冗余应用 ---" -ForegroundColor Yellow
            Run-BloatwareRemoval
            Write-Host "Bloatware removed / 移除完成。`n" -ForegroundColor Green

            Write-Host "--- STEP 3: SYSTEM OPTIMIZATION / 系统优化 (保留 WSearch) ---" -ForegroundColor Yellow
            Run-OptimizationSuite
        }
        'R' {
            Invoke-SafeRestart
        }
        '0' {
            Invoke-CleanExit
        }
        default {
            Write-Host "Invalid option / 无效选项，请重试。" -ForegroundColor Red
        }
    }

    if ($choice -ne '0') {
        Write-Host "`nOperation finished / 操作已完成。" -ForegroundColor Cyan
        $returnWait = Read-ConsoleInput -Prompt "Press Enter to return (30s timeout) / 按回车返回主菜单 (30秒超时): " -Timeout 30
        if ($null -eq $returnWait) { Invoke-CleanExit }
    }
}
