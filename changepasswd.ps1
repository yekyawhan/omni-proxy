# OmniProxy password rotation utility for Windows PowerShell 5.1+
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$TaskName = 'OmniProxy'
$DataDir = Join-Path $env:ProgramData 'OmniProxy'
$ConfigPath = Join-Path $DataDir 'config.json'

function Stop-Change([string]$Message) { throw $Message }

try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Stop-Change 'Run PowerShell as Administrator.'
    }
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        Stop-Change "OmniProxy configuration not found: $ConfigPath"
    }
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $task) { Stop-Change "Scheduled Task '$TaskName' was not found." }

    $config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
    if (-not $config.services -or -not $config.services[0].handler.auth.username) {
        Stop-Change 'Invalid OmniProxy authentication configuration.'
    }
    Write-Host "Proxy username: $($config.services[0].handler.auth.username)" -ForegroundColor Cyan

    $secure1 = Read-Host 'New password (minimum 16 characters)' -AsSecureString
    $secure2 = Read-Host 'Confirm new password' -AsSecureString
    $bstr1 = [IntPtr]::Zero
    $bstr2 = [IntPtr]::Zero
    try {
        $bstr1 = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure1)
        $bstr2 = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure2)
        $password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr1)
        $confirmation = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr2)
    }
    finally {
        if ($bstr1 -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr1) }
        if ($bstr2 -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr2) }
        $secure1.Dispose()
        $secure2.Dispose()
    }

    if ($password -cne $confirmation) { Stop-Change 'Passwords do not match.' }
    if ($password.Length -lt 16) { Stop-Change 'Password must contain at least 16 characters.' }
    if ($password -match '[\r\n]') { Stop-Change 'Password must be a single line.' }

    $backupPath = "$ConfigPath.bak.$((Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ'))"
    Copy-Item -LiteralPath $ConfigPath -Destination $backupPath
    $originalAcl = Get-Acl -LiteralPath $ConfigPath
    $config.services[0].handler.auth.password = $password
    $json = $config | ConvertTo-Json -Depth 20
    $tempPath = Join-Path $DataDir ('.config-' + [Guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($tempPath, $json + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
        Set-Acl -LiteralPath $tempPath -AclObject $originalAcl
        Move-Item -LiteralPath $tempPath -Destination $ConfigPath -Force
    }
    finally {
        Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
    }

    try {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        Start-ScheduledTask -TaskName $TaskName
        $listenAddress = [string]$config.services[0].addr
        if ($listenAddress -match ':(\\d+)
    }
    catch {
        Copy-Item -LiteralPath $backupPath -Destination $ConfigPath -Force
        Set-Acl -LiteralPath $ConfigPath -AclObject $originalAcl
        Start-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        throw "Password change rolled back because the task failed to restart. $($_.Exception.Message)"
    }
    finally {
        $password = $null
        $confirmation = $null
        [GC]::Collect()
    }

    Write-Host "Backup: $backupPath"
    Write-Host 'Update the saved credential in OmniRouter / your secret manager.'
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
) { $listenPort = [int]$Matches[1] }
        elseif ($listenAddress -match ':([0-9]+)
    }
    catch {
        Copy-Item -LiteralPath $backupPath -Destination $ConfigPath -Force
        Set-Acl -LiteralPath $ConfigPath -AclObject $originalAcl
        Start-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        throw "Password change rolled back because the task failed to restart. $($_.Exception.Message)"
    }
    finally {
        $password = $null
        $confirmation = $null
        [GC]::Collect()
    }

    Write-Host "Backup: $backupPath"
    Write-Host 'Update the saved credential in OmniRouter / your secret manager.'
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
) { $listenPort = [int]$Matches[1] }
        else { throw "Could not determine the proxy listener port from '$listenAddress'." }

        $listener = $null
        for ($attempt = 0; $attempt -lt 10; $attempt++) {
            Start-Sleep -Seconds 1
            $listener = Get-NetTCPConnection -State Listen -LocalPort $listenPort -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($listener) { break }
        }
        if (-not $listener) {
            $taskInfo = Get-ScheduledTaskInfo -TaskName $TaskName
            throw "Proxy is not listening on TCP/$listenPort. Scheduled Task result: $($taskInfo.LastTaskResult)."
        }
        Write-Host "Password updated; OmniProxy is listening on TCP/$listenPort." -ForegroundColor Green
    }
    catch {
        Copy-Item -LiteralPath $backupPath -Destination $ConfigPath -Force
        Set-Acl -LiteralPath $ConfigPath -AclObject $originalAcl
        Start-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        throw "Password change rolled back because the task failed to restart. $($_.Exception.Message)"
    }
    finally {
        $password = $null
        $confirmation = $null
        [GC]::Collect()
    }

    Write-Host "Backup: $backupPath"
    Write-Host 'Update the saved credential in OmniRouter / your secret manager.'
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
