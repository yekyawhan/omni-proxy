#Requires -Version 5.1
#Requires -RunAsAdministrator
# OmniProxy installer for Windows Server / Windows 10+ (64-bit).
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$GostVersion = '3.3.3'
$ChecksumsSha256 = 'a702a17e5fad408cea238db930f2973ca5ffb34bda982425aeb924ae4e12433a'
$ReleaseUrl = "https://github.com/go-gost/gost/releases/download/v$GostVersion"
$TaskName = 'OmniProxy'
$ProgramDir = Join-Path $env:ProgramFiles 'OmniProxy'
$DataDir = Join-Path $env:ProgramData 'OmniProxy'
$ConfigPath = Join-Path $DataDir 'config.json'
$GostPath = Join-Path $ProgramDir 'gost.exe'

function Write-Info([string]$Message) { Write-Host "[INFO] $Message" -ForegroundColor Cyan }
function Stop-Install([string]$Message) { throw $Message }
function Read-Value([string]$Label, [string]$Default = '') {
    if ($Default) { $raw = Read-Host "$Label [$Default]" } else { $raw = Read-Host $Label }
    if ([string]::IsNullOrWhiteSpace($raw)) { return $Default }
    return $raw.Trim()
}
function Read-Secret([string]$Label) {
    $secure = Read-Host "$Label (press Enter to generate a random password)" -AsSecureString
    if ($secure.Length -eq 0) { return '' }
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}
function New-RandomPassword {
    $bytes = New-Object byte[] 24
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return ([BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
}
function Normalize-Cidrs([string]$InputText, [string]$Family) {
    $result = New-Object System.Collections.Generic.List[string]
    foreach ($item in ($InputText -split ',')) {
        $entry = $item.Trim()
        if (-not $entry) { continue }
        $parts = $entry -split '/', 2
        $ip = $null
        if (-not [Net.IPAddress]::TryParse($parts[0], [ref]$ip)) { Stop-Install "Invalid source IP/CIDR: $entry" }
        $bits = if ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) { 32 } else { 128 }
        if ($parts.Count -gt 2) { Stop-Install "Invalid source CIDR: $entry" }
        if ($parts.Count -eq 2) {
            $prefix = 0
            if (-not [int]::TryParse($parts[1], [ref]$prefix) -or $prefix -lt 0 -or $prefix -gt $bits) { Stop-Install "Invalid prefix length in $entry" }
        } else { $prefix = $bits }
        if ($Family -eq 'ipv4' -and $bits -ne 32) { Stop-Install "$entry is IPv6 but IP family is ipv4" }
        if ($Family -eq 'ipv6' -and $bits -ne 128) { Stop-Install "$entry is IPv4 but IP family is ipv6" }
        $normalized = "$($ip.ToString())/$prefix"
        if (-not $result.Contains($normalized)) { $result.Add($normalized) }
    }
    if ($result.Count -eq 0) { Stop-Install 'At least one allowed source CIDR is required.' }
    return ,$result.ToArray()
}

try {
    if (-not [Environment]::Is64BitOperatingSystem) { Stop-Install '64-bit Windows is required.' }
    Write-Host "`n=== OmniProxy | Cloud proxy setup for OmniRouter ===" -ForegroundColor White
    Write-Host "GOST version: $GostVersion`n"

    $proxyName = Read-Value 'Proxy display name' 'omni-cloud-proxy'
    $proxyType = (Read-Value 'Proxy type (http / https / socks5)' 'http').ToLowerInvariant()
    if ($proxyType -notin @('http', 'https', 'socks5')) { Stop-Install 'Proxy type must be http, https, or socks5.' }
    $ipFamily = (Read-Value 'IP family (auto / ipv4 / ipv6)' 'auto').ToLowerInvariant()
    if ($ipFamily -notin @('auto', 'ipv4', 'ipv6')) { Stop-Install 'IP family must be auto, ipv4, or ipv6.' }

    $portText = Read-Value 'TCP listening port (1-65535)' '8080'
    $port = 0
    if (-not [int]::TryParse($portText, [ref]$port) -or $port -lt 1 -or $port -gt 65535) { Stop-Install "Invalid TCP port: $portText" }

    $publicIp = ''
    $ipCheckUrl = if ($ipFamily -eq 'ipv6') { 'https://api64.ipify.org' } else { 'https://api.ipify.org' }
    try { $publicIp = (Invoke-RestMethod -Uri $ipCheckUrl -TimeoutSec 4).ToString().Trim() } catch { }
    $hostDefault = if ($publicIp) { $publicIp } else { '' }
    $publicHost = Read-Value 'Public host/IP for the OmniRouter Host field' $hostDefault
    if (-not $publicHost -or $publicHost -match '\s') { Stop-Install 'Enter a public IP address or DNS name.' }

    $proxyUser = Read-Value 'Proxy username (letters, digits, dot, underscore, hyphen)' 'omni'
    if ($proxyUser -notmatch '^[A-Za-z0-9._-]{3,64}$') { Stop-Install 'Username must be 3-64 characters: letters, digits, dot, underscore, hyphen only.' }
    $proxyPassword = Read-Secret 'Proxy password'
    $allowedInput = Read-Value 'Allowed client source CIDRs (comma-separated; e.g. 203.0.113.10/32)'
    if (-not $allowedInput) { Stop-Install 'A source CIDR allowlist is mandatory. Use 0.0.0.0/0 only if you intentionally allow all IPv4 sources.' }
    $allowedCidrs = Normalize-Cidrs $allowedInput $ipFamily
    $region = Read-Value 'Region label (optional)'
    $notes = Read-Value 'Notes (optional)'

    $tlsCertSource = $null
    $tlsKeySource = $null
    if ($proxyType -eq 'https') {
        $tlsCertSource = Read-Value 'Full-chain TLS certificate path'
        $tlsKeySource = Read-Value 'TLS private key path'
        if (-not (Test-Path -LiteralPath $tlsCertSource -PathType Leaf) -or -not (Test-Path -LiteralPath $tlsKeySource -PathType Leaf)) {
            Stop-Install 'HTTPS requires existing certificate and private-key files. Use a valid certificate for the Host DNS name.'
        }
    }

    # Check port occupancy before downloading files or changing firewall/settings.
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue)
    if ($listeners.Count -gt 0) {
        Write-Host "`nPort $port is already listening:" -ForegroundColor Red
        foreach ($listener in ($listeners | Sort-Object OwningProcess -Unique)) {
            $procId = $listener.OwningProcess
            $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
            Write-Host "  PID=$procId Process=$($proc.ProcessName) Address=$($listener.LocalAddress)"
        }
        Stop-Install "Port collision detected. Choose another port and rerun. Nothing has been installed."
    }

    Write-Host "`nThe installer will now make these changes:"
    Write-Host "  Type: $proxyType | Bind family: $ipFamily | TCP port: $port"
    Write-Host "  Allowed sources: $($allowedCidrs -join ', ')"
    Write-Host "  Install GOST $GostVersion, register a startup task, and add Windows Firewall rules."
    Write-Host '  Existing firewall defaults will not be changed.'
    $confirmation = Read-Host "`nContinue? [y/N]"
    if ($confirmation -notmatch '^[Yy]$') { Write-Info 'Cancelled. No changes made.'; return }

    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { $asset = "gost_${GostVersion}_windows_arm64.zip" }
    else { $asset = "gost_${GostVersion}_windows_amd64.zip" }

    $tempDir = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
    try {
        Write-Info "Downloading GOST $GostVersion ($asset)..."
        $checksumsPath = Join-Path $tempDir 'checksums.txt'
        $archivePath = Join-Path $tempDir $asset
        Invoke-WebRequest -Uri "$ReleaseUrl/checksums.txt" -OutFile $checksumsPath -UseBasicParsing
        $actualChecksumsSha = (Get-FileHash -LiteralPath $checksumsPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualChecksumsSha -ne $ChecksumsSha256) { Stop-Install 'Upstream checksums.txt SHA-256 did not match the pinned value.' }
        Invoke-WebRequest -Uri "$ReleaseUrl/$asset" -OutFile $archivePath -UseBasicParsing
        $assetPattern = '\s\*?' + [Regex]::Escape($asset) + '$'
        $checksumLine = Get-Content -LiteralPath $checksumsPath | Where-Object { $_ -match $assetPattern } | Select-Object -First 1
        if (-not $checksumLine) { Stop-Install "No checksum found for $asset" }
        $expectedSha = (($checksumLine -split '\s+')[0]).ToLowerInvariant()
        $actualSha = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualSha -ne $expectedSha) { Stop-Install "SHA-256 verification failed for $asset" }

        $extractDir = Join-Path $tempDir 'extract'
        Expand-Archive -LiteralPath $archivePath -DestinationPath $extractDir -Force
        $gostSource = Get-ChildItem -LiteralPath $extractDir -Filter 'gost.exe' -File -Recurse | Select-Object -First 1
        if (-not $gostSource) { Stop-Install 'The GOST archive did not contain gost.exe.' }

        New-Item -ItemType Directory -Path $ProgramDir -Force | Out-Null
        New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
        Copy-Item -LiteralPath $gostSource.FullName -Destination $GostPath -Force
    }
    finally {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    if (-not $proxyPassword) { $proxyPassword = New-RandomPassword }
    if ($ipFamily -eq 'ipv4') { $bindAddress = "0.0.0.0:$port" }
    elseif ($ipFamily -eq 'ipv6') { $bindAddress = "[::]:$port" }
    else { $bindAddress = ":$port" }

    $handlerType = if ($proxyType -eq 'socks5') { 'socks5' } else { 'http' }
    $listenerType = if ($proxyType -eq 'https') { 'tls' } else { 'tcp' }
    $listener = @{ type = $listenerType }
    if ($proxyType -eq 'https') {
        $tlsDir = Join-Path $DataDir 'tls'
        New-Item -ItemType Directory -Path $tlsDir -Force | Out-Null
        $tlsCert = Join-Path $tlsDir 'fullchain.pem'
        $tlsKey = Join-Path $tlsDir 'privkey.pem'
        Copy-Item -LiteralPath $tlsCertSource -Destination $tlsCert -Force
        Copy-Item -LiteralPath $tlsKeySource -Destination $tlsKey -Force
        $listener.tls = @{ certFile = $tlsCert; keyFile = $tlsKey }
    }

    $config = @{
        services = @(@{
            name = 'omni-proxy'
            addr = $bindAddress
            handler = @{ type = $handlerType; auth = @{ username = $proxyUser; password = $proxyPassword } }
            listener = $listener
        })
    }
    $json = $config | ConvertTo-Json -Depth 12
    [IO.File]::WriteAllText($ConfigPath, $json + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))
    & icacls.exe $DataDir /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' | Out-Null
    & icacls.exe $ConfigPath /inheritance:r /grant:r 'SYSTEM:F' 'Administrators:F' | Out-Null
    if ($proxyType -eq 'https') {
        & icacls.exe (Join-Path $DataDir 'tls') /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' | Out-Null
    }

    # Scheduled Task is used as a native boot service host; GOST itself is not a Windows SCM service.
    $runnerPath = Join-Path $DataDir 'run.ps1'
    $stdoutPath = Join-Path $DataDir 'omni-proxy.stdout.log'
    $stderrPath = Join-Path $DataDir 'omni-proxy.stderr.log'
    $escapedGostPath = $GostPath.Replace("'", "''")
    $escapedConfigPath = $ConfigPath.Replace("'", "''")
    $escapedDataDir = $DataDir.Replace("'", "''")
    $escapedStdoutPath = $stdoutPath.Replace("'", "''")
    $escapedStderrPath = $stderrPath.Replace("'", "''")
    $runner = @"
`$ErrorActionPreference = 'Stop'
`$arguments = '-C "' + '$escapedConfigPath' + '"'
`$process = Start-Process -FilePath '$escapedGostPath' -ArgumentList `$arguments -WorkingDirectory '$escapedDataDir' -PassThru -Wait -NoNewWindow -RedirectStandardOutput '$escapedStdoutPath' -RedirectStandardError '$escapedStderrPath'
exit `$process.ExitCode
"@
    [IO.File]::WriteAllText($runnerPath, $runner, [System.Text.UTF8Encoding]::new($false))
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $action = New-ScheduledTaskAction -Execute $psExe -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$runnerPath`"" -WorkingDirectory $DataDir
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero)
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'OmniProxy authenticated proxy endpoint for OmniRouter' -Force | Out-Null

    Get-NetFirewallRule -DisplayName 'OmniProxy TCP *' -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    $displayName = "OmniProxy TCP $port"
    New-NetFirewallRule -DisplayName $displayName -Direction Inbound -Action Allow -Protocol TCP -LocalPort $port -RemoteAddress $allowedCidrs -Profile Any | Out-Null
    Start-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 3
    $newListeners = @(Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue)
    if ($newListeners.Count -eq 0) {
        $taskInfo = Get-ScheduledTaskInfo -TaskName $TaskName -ErrorAction SilentlyContinue
        Write-Warning "Scheduled task last result: $($taskInfo.LastTaskResult). Logs: $stdoutPath and $stderrPath"
        Stop-Install "OmniProxy did not start listening. Review $stdoutPath / $stderrPath and Task Scheduler task '$TaskName'."
    }

    Write-Host "`n=== OmniProxy installation complete ===" -ForegroundColor Green
    Write-Host "Task:         $TaskName (runs at Windows startup)"
    Write-Host "Logs:         $stdoutPath and $stderrPath"
    Write-Host "Name:         $proxyName"
    Write-Host "Proxy type:   $($proxyType.ToUpperInvariant())"
    Write-Host "Host:         $publicHost"
    Write-Host "Port:         $port"
    Write-Host "Username:     $proxyUser"
    Write-Host "Password:     $proxyPassword"
    Write-Host "Allowed from: $($allowedCidrs -join ', ')"
    Write-Host "Region:       $(if ($region) { $region } else { 'not set' })"
    Write-Host "Notes:        $(if ($notes) { $notes } else { 'not set' })"
    switch ($proxyType) {
        http { Write-Host "OmniRouter URI: http://${publicHost}:$port" }
        https { Write-Host "OmniRouter URI: https://${publicHost}:$port" }
        socks5 { Write-Host "OmniRouter URI: socks5://${publicHost}:$port" }
    }
    if ($proxyType -in @('http', 'socks5')) { Write-Warning "$($proxyType.ToUpperInvariant()) transport is not TLS-encrypted. Use HTTPS for internet-facing deployments whenever possible." }
    Write-Warning "Also allow TCP/$port from the same source CIDRs in your cloud provider security group/firewall."
    Write-Host 'Store the password securely and copy the values into OmniRouter.'
}
catch {
    Write-Host "`n[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
