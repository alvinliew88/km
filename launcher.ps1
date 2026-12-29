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
        $argStr = "-NoExit -NoProfile -ExecutionPolicy Bypass -File `"$runnerPath`" -Mode $Mode"
        Start-Process -FilePath "powershell.exe" -ArgumentList $argStr -WorkingDirectory $StateDir -ErrorAction Stop
        Write-Host "Opened new status window for [$Mode]. Watch progress in the new window." -ForegroundColor White
    } catch {
        Write-Host "Failed to open new window: $($_.Exception.Message)" -ForegroundColor Red
        Remove-Item -LiteralPath $runnerPath -Force -ErrorAction SilentlyContinue
    }
}
