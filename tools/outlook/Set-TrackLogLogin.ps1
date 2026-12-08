<#
.SYNOPSIS
  Stores your TrackLog login for the NATRAX automation, encrypted.

.DESCRIPTION
  Run once (and again only if you change your TrackLog password). A Windows
  sign-in box asks for the email and password you use on
  sightlinevalidation.web.app. They are saved with Windows DPAPI to
  %LOCALAPPDATA%\TrackLog\natrax-login.xml: only your Windows account, on
  this PC, can decrypt the file. Nothing is written in plain text, and the
  password never appears on a command line or in a log.

  Invoke-NatraxAutomation.ps1 reads it to sign in to TrackLog.
#>
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:LOCALAPPDATA 'TrackLog'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$path = Join-Path $dir 'natrax-login.xml'

$cred = Get-Credential -Message 'TrackLog login (the one you use on sightlinevalidation.web.app)'
if (-not $cred -or -not $cred.UserName) { Write-Host 'Cancelled; nothing saved.'; exit 1 }

$cred | Export-Clixml -Path $path
Write-Host "Saved, encrypted for $env:USERNAME on $env:COMPUTERNAME -> $path"
