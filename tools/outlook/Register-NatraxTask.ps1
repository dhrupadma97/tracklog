<#
.SYNOPSIS
  Schedules the NATRAX automation to run by itself.

.DESCRIPTION
  Creates (or replaces) the Windows scheduled task "TrackLog NATRAX mail",
  which runs Invoke-NatraxAutomation.ps1 every hour while you are signed in
  to Windows. "While signed in" is required: classic Outlook and the
  encrypted TrackLog login both belong to your Windows session.

  A run missed because the PC was off or asleep is caught up by the next one:
  each run looks back 7 days and skips anything already processed.

  Remove it with:  Unregister-ScheduledTask -TaskName 'TrackLog NATRAX mail'
#>
param([int]$EveryMinutes = 60)

$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot 'Invoke-NatraxAutomation.ps1'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
  -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`""
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).Date.AddHours(8) `
  -RepetitionInterval (New-TimeSpan -Minutes $EveryMinutes)
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopOnIdleEnd `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive

Register-ScheduledTask -TaskName 'TrackLog NATRAX mail' -Action $action -Trigger $trigger `
  -Settings $settings -Principal $principal -Force `
  -Description 'Collects @natrax.in mail, reconciles NATRAX sheets against TrackLog, emails the report. tools/outlook in the tracklog repo.' | Out-Null

Write-Host "Scheduled: 'TrackLog NATRAX mail' every $EveryMinutes min while you are signed in."
