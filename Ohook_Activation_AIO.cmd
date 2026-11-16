'4' { 
            Write-Host "Opening new Admin PowerShell window..." -ForegroundColor Yellow
            Start-Process powershell.exe -ArgumentList "-NoExit -NoProfile -ExecutionPolicy Bypass -Command `"irm 'irm https://get.activated.win | iex' | iex`"" -Verb RunAs
        }
