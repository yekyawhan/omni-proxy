#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$TaskName = 'OmniProxy'
$DataDir = Join-Path $env:ProgramData 'OmniProxy'
$ConfigPath = Join-Path $DataDir 'config.json'
$GostPath = Join-Path (Join-Path $env:ProgramFiles 'OmniProxy') 'gost.exe'
$GostVersion = '3.3.3'
$ChecksumsSha256 = 'a702a17e5fad408cea238db930f2973ca5ffb34bda982425aeb924ae4e12433a'
$ReleaseUrl = "https://github.com/go-gost/gost/releases/download/v$GostVersion"
if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "OmniProxy config not found: $ConfigPath" }
function Pause-Menu { Read-Host 'Press Enter to continue' | Out-Null }
function Get-Config { Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json }
function Save-Config($Config) { $json = $Config | ConvertTo-Json -Depth 20; [IO.File]::WriteAllText($ConfigPath,$json+[Environment]::NewLine,[Text.UTF8Encoding]::new($false)) }
function Get-Port { $addr=(Get-Config).services[0].addr; if($addr -match ':(\d+)$'){return [int]$Matches[1]}; throw "Cannot parse listener port: $addr" }
function Get-AllowedSources {
 $rule=Get-NetFirewallRule -DisplayName 'OmniProxy TCP *' -ErrorAction SilentlyContinue | Select-Object -First 1
 if($rule){return @(($rule | Get-NetFirewallAddressFilter).RemoteAddress)}
 $f=Join-Path $DataDir 'allowed-sources.txt'; if(Test-Path $f){return @(Get-Content $f)}; return @()
}
function Restart-Proxy {
 Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
 Start-ScheduledTask -TaskName $TaskName; Start-Sleep -Seconds 3
 return (@(Get-NetTCPConnection -State Listen -LocalPort (Get-Port) -ErrorAction SilentlyContinue).Count -gt 0)
}
function Backup-Config {
 $dir=Join-Path $DataDir 'backups'; New-Item -ItemType Directory -Path $dir -Force | Out-Null
 $stage=Join-Path $env:TEMP ([guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $stage | Out-Null
 Copy-Item $ConfigPath (Join-Path $stage 'config.json')
 [IO.File]::WriteAllLines((Join-Path $stage 'allowed-sources.txt'),[string[]](Get-AllowedSources))
 $tls=Join-Path $DataDir 'tls'; if(Test-Path $tls){Copy-Item $tls (Join-Path $stage 'tls') -Recurse}
 $out=Join-Path $dir ('omni-proxy-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.zip')
 Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $out -Force
 Remove-Item $stage -Recurse -Force; return $out
}
function Show-Status {
 Get-ScheduledTask -TaskName $TaskName | Format-List TaskName,State
 Get-ScheduledTaskInfo -TaskName $TaskName | Format-List LastRunTime,LastTaskResult
 $p=Get-Port; Get-NetTCPConnection -State Listen -LocalPort $p -ErrorAction SilentlyContinue | Format-Table LocalAddress,LocalPort,OwningProcess
 $c=Get-Config; Write-Host "Address: $($c.services[0].addr)"; Write-Host "Handler: $($c.services[0].handler.type)"
 Write-Host "Username: $($c.services[0].handler.auth.username)"; Write-Host "Allowed: $((Get-AllowedSources) -join ', ')"
 Get-NetFirewallRule -DisplayName 'OmniProxy TCP *' -ErrorAction SilentlyContinue | Format-Table DisplayName,Enabled,Profile
}
function Change-Password { $f=Join-Path $PSScriptRoot 'changepasswd.ps1'; if(-not(Test-Path $f)){throw 'changepasswd.ps1 must be beside manage.ps1.'}; & $f }
function Change-Username {
 $c=Get-Config; $u=Read-Host 'New proxy username (3-64 letters/digits/dot/underscore/hyphen)'
 if($u -notmatch '^[A-Za-z0-9._-]{3,64}$'){throw 'Invalid username.'}
 Copy-Item $ConfigPath "$ConfigPath.pre-manage" -Force; $c.services[0].handler.auth.username=$u; Save-Config $c
 if(Restart-Proxy){Write-Host 'Username updated.' -ForegroundColor Green}else{Copy-Item "$ConfigPath.pre-manage" $ConfigPath -Force; Restart-Proxy|Out-Null; throw 'Restart failed; config rolled back.'}
}
function Change-Port {
 $old=Get-Port; $ntext=Read-Host 'New TCP port (1-65535)'; $n=0
 if(-not[int]::TryParse($ntext,[ref]$n)-or $n-lt 1 -or $n-gt 65535){throw 'Invalid port.'}
 if($n-eq $old){return}; if(Get-NetTCPConnection -State Listen -LocalPort $n -ErrorAction SilentlyContinue){throw "Port $n is occupied."}
 $c=Get-Config; $sources=Get-AllowedSources; Copy-Item $ConfigPath "$ConfigPath.pre-manage" -Force
 $c.services[0].addr=[regex]::Replace($c.services[0].addr,':\d+$',":$n"); Save-Config $c
 if(Restart-Proxy){
  Get-NetFirewallRule -DisplayName 'OmniProxy TCP *' -ErrorAction SilentlyContinue|Remove-NetFirewallRule
  New-NetFirewallRule -DisplayName "OmniProxy TCP $n" -Direction Inbound -Action Allow -Protocol TCP -LocalPort $n -RemoteAddress $sources -Profile Any|Out-Null
  Write-Host 'Port changed. Update cloud firewall and OmniRouter.' -ForegroundColor Green
 }else{Copy-Item "$ConfigPath.pre-manage" $ConfigPath -Force; Restart-Proxy|Out-Null; throw 'Restart failed; config rolled back.'}
}
function Change-Allowlist {
 $raw=Read-Host 'Allowed source IP/CIDRs (comma-separated)'; $items=@()
 foreach($v0 in ($raw -split ',')){
  $v=$v0.Trim(); if(-not $v){continue}; $parts=$v.Split('/'); $ip=$null
  if(-not[Net.IPAddress]::TryParse($parts[0],[ref]$ip)){throw "Invalid IP: $v"}
  $bits=if($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork){32}else{128}; $prefix=$bits
  if($parts.Count -gt 2){throw "Invalid CIDR: $v"}
  if($parts.Count -eq 2){if(-not[int]::TryParse($parts[1],[ref]$prefix)-or $prefix-lt 0 -or $prefix-gt $bits){throw "Invalid prefix: $v"}}
  $normal="$($ip.ToString())/$prefix"; if($items -notcontains $normal){$items+=$normal}
 }
 if($items.Count -eq 0){throw 'At least one CIDR is required.'}
 $p=Get-Port; Get-NetFirewallRule -DisplayName 'OmniProxy TCP *' -ErrorAction SilentlyContinue|Remove-NetFirewallRule
 New-NetFirewallRule -DisplayName "OmniProxy TCP $p" -Direction Inbound -Action Allow -Protocol TCP -LocalPort $p -RemoteAddress $items -Profile Any|Out-Null
 [IO.File]::WriteAllLines((Join-Path $DataDir 'allowed-sources.txt'),[string[]]$items)
 if(Restart-Proxy){Write-Host 'Allowlist updated. Mirror it in cloud firewall.' -ForegroundColor Green}else{throw 'Restart failed; inspect task and firewall.'}
}
function View-Logs {
 $o=Join-Path $DataDir 'omni-proxy.stdout.log'; $e=Join-Path $DataDir 'omni-proxy.stderr.log'
 if(Test-Path $o){Get-Content $o -Tail 100}; if(Test-Path $e){Get-Content $e -Tail 100}
 if((Read-Host 'Follow stdout? [y/N]') -match '^[Yy]$' -and (Test-Path $o)){Get-Content $o -Tail 50 -Wait}
}
function Test-Connectivity {
 $p=Get-Port; if(Test-NetConnection 127.0.0.1 -Port $p -InformationLevel Quiet){Write-Host "PASS local TCP 127.0.0.1:$p" -ForegroundColor Green}else{throw "No listener on port $p"}
 Write-Host 'Also test from an allowlisted remote client.'
}
function Restore-Config {
 $file=Read-Host 'Backup ZIP path'
 if(-not(Test-Path -LiteralPath $file)){throw 'Backup not found.'}
 Add-Type -AssemblyName System.IO.Compression.FileSystem
 $stage=Join-Path $env:TEMP ([guid]::NewGuid().ToString('N'))
 New-Item -ItemType Directory -Path $stage | Out-Null
 $zip=[IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $file))
 try {
  $root=[IO.Path]::GetFullPath($stage)+[IO.Path]::DirectorySeparatorChar
  $allowed=@('config.json','allowed-sources.txt','tls','tls/fullchain.pem','tls/privkey.pem')
  foreach($entry in $zip.Entries){
   $name=$entry.FullName.Replace('\','/').TrimEnd('/')
   if($name -and $name -notin $allowed){throw "Unexpected path in backup archive: $name"}
   $target=[IO.Path]::GetFullPath((Join-Path $stage $entry.FullName))
   if(-not $target.StartsWith($root,[StringComparison]::OrdinalIgnoreCase)){throw 'Backup archive path traversal detected.'}
  }
 } finally {$zip.Dispose()}
 Expand-Archive -LiteralPath $file -DestinationPath $stage
 $candidate=Join-Path $stage 'config.json'
 if(-not(Test-Path $candidate)){Remove-Item $stage -Recurse -Force;throw 'Backup has no config.json.'}
 try{$test=Get-Content $candidate -Raw|ConvertFrom-Json;if(-not $test.services[0].handler){throw 'Bad schema'}}catch{Remove-Item $stage -Recurse -Force;throw 'Invalid backup config.'}
 Backup-Config|Out-Null
 Copy-Item $ConfigPath "$ConfigPath.pre-restore" -Force
 Copy-Item $candidate $ConfigPath -Force
 $sources=Join-Path $stage 'allowed-sources.txt'
 if(Test-Path $sources){
  Copy-Item $sources (Join-Path $DataDir 'allowed-sources.txt') -Force
  $items=@(Get-Content $sources)
  Get-NetFirewallRule -DisplayName 'OmniProxy TCP *' -ErrorAction SilentlyContinue|Remove-NetFirewallRule
  New-NetFirewallRule -DisplayName "OmniProxy TCP $(Get-Port)" -Direction Inbound -Action Allow -Protocol TCP -LocalPort (Get-Port) -RemoteAddress $items -Profile Any|Out-Null
 }
 $tls=Join-Path $stage 'tls'
 if(Test-Path $tls){$dest=Join-Path $DataDir 'tls';if(Test-Path $dest){Remove-Item $dest -Recurse -Force};Copy-Item $tls $dest -Recurse}
 Remove-Item $stage -Recurse -Force
 if(Restart-Proxy){Write-Host 'Configuration restored.' -ForegroundColor Green}else{Copy-Item "$ConfigPath.pre-restore" $ConfigPath -Force;throw 'Restart failed; previous config restored.'}
}
function Update-Gost {
 $arch=if($env:PROCESSOR_ARCHITECTURE -eq 'ARM64'){'arm64'}else{'amd64'}
 $asset='gost_'+$GostVersion+'_windows_'+$arch+'.zip';$tmp=Join-Path $env:TEMP ([guid]::NewGuid().ToString('N'));New-Item -ItemType Directory $tmp|Out-Null
 try{
  Invoke-WebRequest "$ReleaseUrl/checksums.txt" -OutFile (Join-Path $tmp 'checksums.txt') -UseBasicParsing
  if((Get-FileHash (Join-Path $tmp 'checksums.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -ne $ChecksumsSha256){throw 'Pinned manifest checksum mismatch.'}
  $archive=Join-Path $tmp $asset;Invoke-WebRequest "$ReleaseUrl/$asset" -OutFile $archive -UseBasicParsing
  $line=Get-Content (Join-Path $tmp 'checksums.txt')|Where-Object{$_ -match ('\s\*?'+[regex]::Escape($asset)+'$')}|Select-Object -First 1
  if(-not $line){throw 'Archive checksum entry missing.'};$expected=($line -split '\s+')[0].ToLowerInvariant()
  if((Get-FileHash $archive -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expected){throw 'GOST archive checksum mismatch.'}
  Expand-Archive $archive (Join-Path $tmp 'extract') -Force;$src=Get-ChildItem (Join-Path $tmp 'extract') -Filter gost.exe -Recurse -File|Select-Object -First 1
  if(-not $src){throw 'gost.exe missing from archive.'};Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue;Start-Sleep -Seconds 2;Copy-Item $GostPath "$GostPath.pre-manage" -Force;Copy-Item $src.FullName $GostPath -Force
  if(Restart-Proxy){Write-Host "Pinned GOST v$GostVersion installed." -ForegroundColor Green}else{Copy-Item "$GostPath.pre-manage" $GostPath -Force;Restart-Proxy|Out-Null;throw 'Restart failed; old binary restored.'}
 }finally{Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue}
}
function Uninstall-Proxy {
 if((Read-Host 'Type UNINSTALL to continue') -cne 'UNINSTALL'){return}
 $purge=(Read-Host 'Purge credentials/config/TLS too? [y/N]') -match '^[Yy]$';$f=Join-Path $PSScriptRoot 'uninstall.ps1'
 if($purge){& $f -Purge}else{& $f};exit
}
while($true){
 Clear-Host
 Write-Host @'
OmniProxy Management
===========================

1. Show Status
2. Change Password
3. Change Username
4. Change Listening Port
5. Update Allowed IP/CIDR
6. Restart Proxy
7. View Logs
8. Test Connectivity
9. Backup Configuration
10. Restore Configuration
11. Update GOST
12. Uninstall
0. Exit
'@
 $choice=Read-Host 'Select an option'
 try{
  switch($choice){
   '1'{Show-Status;Pause-Menu}
   '2'{Change-Password;Pause-Menu}
   '3'{Change-Username;Pause-Menu}
   '4'{Change-Port;Pause-Menu}
   '5'{Change-Allowlist;Pause-Menu}
   '6'{if(Restart-Proxy){'Proxy restarted.'}else{throw 'Restart failed.'};Pause-Menu}
   '7'{View-Logs;Pause-Menu}
   '8'{Test-Connectivity;Pause-Menu}
   '9'{Write-Host "Backup: $(Backup-Config)";Pause-Menu}
   '10'{Restore-Config;Pause-Menu}
   '11'{Update-Gost;Pause-Menu}
   '12'{Uninstall-Proxy}
   '0'{return}
   default{Write-Warning 'Invalid selection.';Pause-Menu}
  }
 }catch{Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red;Pause-Menu}
}
){throw "Unexpected path in backup archive: $name"}
  }
 } finally {$zip.Dispose()}
 $stage=Join-Path $env:TEMP ([guid]::NewGuid().ToString('N')); Expand-Archive -LiteralPath $file -DestinationPath $stage
 $candidate=Join-Path $stage 'config.json'; if(-not(Test-Path $candidate)){Remove-Item $stage -Recurse -Force;throw 'Backup has no config.json.'}
 try{$test=Get-Content $candidate -Raw|ConvertFrom-Json;if(-not $test.services[0].handler){throw 'Bad schema'}}catch{Remove-Item $stage -Recurse -Force;throw 'Invalid backup config.'}
 Backup-Config|Out-Null; Copy-Item $ConfigPath "$ConfigPath.pre-restore" -Force; Copy-Item $candidate $ConfigPath -Force
 $sources=Join-Path $stage 'allowed-sources.txt'
 if(Test-Path $sources){Copy-Item $sources (Join-Path $DataDir 'allowed-sources.txt') -Force;$items=@(Get-Content $sources);Get-NetFirewallRule -DisplayName 'OmniProxy TCP *' -ErrorAction SilentlyContinue|Remove-NetFirewallRule;New-NetFirewallRule -DisplayName "OmniProxy TCP $(Get-Port)" -Direction Inbound -Action Allow -Protocol TCP -LocalPort (Get-Port) -RemoteAddress $items -Profile Any|Out-Null}
 $tls=Join-Path $stage 'tls';if(Test-Path $tls){$dest=Join-Path $DataDir 'tls';if(Test-Path $dest){Remove-Item $dest -Recurse -Force};Copy-Item $tls $dest -Recurse}
 Remove-Item $stage -Recurse -Force
 if(Restart-Proxy){Write-Host 'Configuration restored.' -ForegroundColor Green}else{Copy-Item "$ConfigPath.pre-restore" $ConfigPath -Force;throw 'Restart failed; previous config restored.'}
}
function Update-Gost {
 $arch=if($env:PROCESSOR_ARCHITECTURE -eq 'ARM64'){'arm64'}else{'amd64'}
 $asset='gost_'+$GostVersion+'_windows_'+$arch+'.zip';$tmp=Join-Path $env:TEMP ([guid]::NewGuid().ToString('N'));New-Item -ItemType Directory $tmp|Out-Null
 try{
  Invoke-WebRequest "$ReleaseUrl/checksums.txt" -OutFile (Join-Path $tmp 'checksums.txt') -UseBasicParsing
  if((Get-FileHash (Join-Path $tmp 'checksums.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -ne $ChecksumsSha256){throw 'Pinned manifest checksum mismatch.'}
  $archive=Join-Path $tmp $asset;Invoke-WebRequest "$ReleaseUrl/$asset" -OutFile $archive -UseBasicParsing
  $line=Get-Content (Join-Path $tmp 'checksums.txt')|Where-Object{$_ -match ('\s\*?'+[regex]::Escape($asset)+'$')}|Select-Object -First 1
  if(-not $line){throw 'Archive checksum entry missing.'};$expected=($line -split '\s+')[0].ToLowerInvariant()
  if((Get-FileHash $archive -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expected){throw 'GOST archive checksum mismatch.'}
  Expand-Archive $archive (Join-Path $tmp 'extract') -Force;$src=Get-ChildItem (Join-Path $tmp 'extract') -Filter gost.exe -Recurse -File|Select-Object -First 1
  if(-not $src){throw 'gost.exe missing from archive.'};Copy-Item $GostPath "$GostPath.pre-manage" -Force;Copy-Item $src.FullName $GostPath -Force
  if(Restart-Proxy){Write-Host "Pinned GOST v$GostVersion installed." -ForegroundColor Green}else{Copy-Item "$GostPath.pre-manage" $GostPath -Force;Restart-Proxy|Out-Null;throw 'Restart failed; old binary restored.'}
 }finally{Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue}
}
function Uninstall-Proxy {
 if((Read-Host 'Type UNINSTALL to continue') -cne 'UNINSTALL'){return}
 $purge=(Read-Host 'Purge credentials/config/TLS too? [y/N]') -match '^[Yy]$';$f=Join-Path $PSScriptRoot 'uninstall.ps1'
 if($purge){& $f -Purge}else{& $f};exit
}
while($true){
 Clear-Host
 Write-Host @'
OmniProxy Management
===========================

1. Show Status
2. Change Password
3. Change Username
4. Change Listening Port
5. Update Allowed IP/CIDR
6. Restart Proxy
7. View Logs
8. Test Connectivity
9. Backup Configuration
10. Restore Configuration
11. Update GOST
12. Uninstall
0. Exit
'@
 $choice=Read-Host 'Select an option'
 try{
  switch($choice){
   '1'{Show-Status;Pause-Menu}
   '2'{Change-Password;Pause-Menu}
   '3'{Change-Username;Pause-Menu}
   '4'{Change-Port;Pause-Menu}
   '5'{Change-Allowlist;Pause-Menu}
   '6'{if(Restart-Proxy){'Proxy restarted.'}else{throw 'Restart failed.'};Pause-Menu}
   '7'{View-Logs;Pause-Menu}
   '8'{Test-Connectivity;Pause-Menu}
   '9'{Write-Host "Backup: $(Backup-Config)";Pause-Menu}
   '10'{Restore-Config;Pause-Menu}
   '11'{Update-Gost;Pause-Menu}
   '12'{Uninstall-Proxy}
   '0'{return}
   default{Write-Warning 'Invalid selection.';Pause-Menu}
  }
 }catch{Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red;Pause-Menu}
}
