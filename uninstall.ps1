#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding()]
param([switch]$Purge)
$ErrorActionPreference = 'Stop'
$TaskName = 'OmniProxy'
$ProgramDir = Join-Path $env:ProgramFiles 'OmniProxy'
$DataDir = Join-Path $env:ProgramData 'OmniProxy'
$rule = Get-NetFirewallRule -DisplayName 'OmniProxy TCP *' -ErrorAction SilentlyContinue
if ($rule) { $rule | Remove-NetFirewallRule }
Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
if ($Purge) {
    Remove-Item -LiteralPath $ProgramDir,$DataDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host 'OmniProxy removed, including credentials and TLS material.'
} else {
    Remove-Item -LiteralPath (Join-Path $ProgramDir 'gost.exe') -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $DataDir 'run.ps1') -Force -ErrorAction SilentlyContinue
    Write-Host "OmniProxy task and binary removed. Configuration/TLS material retained in $DataDir."
    Write-Host 'Run with -Purge to remove the retained credentials and TLS material.'
}
