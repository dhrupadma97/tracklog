<#
.SYNOPSIS
  The whole NATRAX automation, start to finish. Task Scheduler runs this.

.DESCRIPTION
  1. Get-NatraxMail.ps1     saves new @natrax.in emails and attachments
  2. natrax_ingest.dart     logs every email on TrackLog's Updates tab;
                            reconciles any utilisation / service sheet against
                            what the team entered; reads invoices
  3. here                   for each newly processed sheet or invoice, emails
                            YOU the report (to your own mailbox only). When a
                            sheet has concerns, also leaves a ready reply to
                            NATRAX in your Outlook Drafts. It is never sent
                            automatically: you read it and press Send.

  Needs, once: Set-TrackLogLogin.ps1 (encrypted TrackLog login).

.EXAMPLE
  .\Invoke-NatraxAutomation.ps1            # normal run
  .\Invoke-NatraxAutomation.ps1 -DaysBack 60   # back-fill
#>
[CmdletBinding()]
param(
  [int]$DaysBack = 7,
  [string]$OutDir = '',
  # Back-fill quietly: log everything to TrackLog, send no report emails and
  # leave no drafts, and mark those emails as handled so a later run does not
  # mail them either. For history the team has already dealt with.
  [switch]$NoNotify
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
if (-not $OutDir) { $OutDir = Join-Path $repo '..\NATRAX Inbox' }
$OutDir = [IO.Path]::GetFullPath($OutDir)
$logFile = Join-Path $OutDir 'run.log'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

function Write-Log([string]$msg) {
  $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $msg
  Write-Host $line
  Add-Content -Path $logFile -Value $line -Encoding UTF8
}

# ── 1. Collect mail ─────────────────────────────────────────────────────────
& (Join-Path $PSScriptRoot 'Get-NatraxMail.ps1') -DaysBack $DaysBack -OutDir $OutDir
if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) {
  Write-Log "Mail collection failed (exit $LASTEXITCODE); ingest skipped this run."
  exit $LASTEXITCODE
}

# ── 2. Ingest into TrackLog ─────────────────────────────────────────────────
$loginPath = Join-Path $env:LOCALAPPDATA 'TrackLog\natrax-login.xml'
if (-not (Test-Path $loginPath)) {
  Write-Log 'No TrackLog login stored. Run tools\outlook\Set-TrackLogLogin.ps1 once.'
  exit 4
}
$cred = Import-Clixml $loginPath
$dart = @('C:\flutter\bin\dart.bat', (Join-Path $env:LOCALAPPDATA 'flutter\bin\dart.bat')) |
  Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $dart) { Write-Log 'Dart (Flutter SDK) not found at C:\flutter.'; exit 5 }

$env:TRACKLOG_EMAIL = $cred.UserName
$env:TRACKLOG_PASSWORD = $cred.GetNetworkCredential().Password
try {
  Push-Location $repo
  # PowerShell 5.1 turns a native program's stderr into errors, and 'Stop'
  # would abort on the first one. Collect it as text instead.
  $ErrorActionPreference = 'Continue'
  $out = & $dart run tool\natrax_ingest.dart --inbox $OutDir 2>&1 | ForEach-Object { "$_" }
  $ingestExit = $LASTEXITCODE
  # Field-app entries waiting for the owner's approval (read-only); mailed in
  # step 3. A failure here never affects the NATRAX ingest above.
  $fieldPendingPath = Join-Path $OutDir 'field-pending.json'
  Remove-Item -LiteralPath $fieldPendingPath -ErrorAction SilentlyContinue
  & $dart run tool\field_pending.dart --out $fieldPendingPath 2>&1 | ForEach-Object { "$_" } | Out-Null
} finally {
  $ErrorActionPreference = 'Stop'
  Pop-Location
  Remove-Item Env:TRACKLOG_PASSWORD, Env:TRACKLOG_EMAIL -ErrorAction SilentlyContinue
}
$out | ForEach-Object { Write-Log "ingest: $_" }
if ($ingestExit -ne 0) { Write-Log "Ingest finished with errors (exit $ingestExit)." }

if ($NoNotify) {
  $quiet = 0
  Get-ChildItem -LiteralPath $OutDir -Recurse -Filter processed.json | ForEach-Object {
    $marker = Join-Path $_.DirectoryName 'notified.json'
    if (Test-Path -LiteralPath $marker) { return }
    @{ at = (Get-Date).ToString('s'); emailed = $false; backlog = $true } | ConvertTo-Json |
      Set-Content -LiteralPath $marker -Encoding UTF8
    $quiet++
  }
  Write-Log "Quiet back-fill: $quiet email(s) logged to TrackLog, none mailed."
  exit $ingestExit
}

# ── 3. Tell you: report email to yourself, draft reply to NATRAX ───────────
$outlook = New-Object -ComObject Outlook.Application
$ns = $outlook.GetNamespace('MAPI'); $ns.Logon('', '', $false, $false)
# Your own address, for the report. GetExchangeUser() asks the server, and on
# the scheduled runs of 8 Dec 2026 (10:28, 11:00) it came back empty with
# Outlook connected and mail already collected. The profile's account list is
# held locally, so it is the fallback. No marker is written before this point,
# so a run that still cannot tell sends the reports on a later run.
$me = try { $ns.CurrentUser.AddressEntry.GetExchangeUser().PrimarySmtpAddress } catch { $null }
if (-not $me) {
  $me = try {
    @($ns.Accounts) | ForEach-Object { [string]$_.SmtpAddress } |
      Where-Object { $_ -match '@' } | Select-Object -First 1
  } catch { $null }
  if ($me) { Write-Log "Own address taken from the Outlook account list: $me" }
}
if (-not $me) { Write-Log 'Could not tell your own address; no report email sent.'; exit $ingestExit }

function ConvertTo-Html([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) -replace "`n", '<br>' }
function Format-Inr([double]$v) { [string][char]0x20B9 + $v.ToString('N0', [Globalization.CultureInfo]'en-IN') }

# Field-app entries waiting for approval: one email listing every entry not
# mailed before. field-notified.json keeps the ids still waiting, so each
# entry is mailed once however long it waits. No prices in the email: they
# are worked out in TrackLog → Approvals, from the PO in force that day.
try {
  $fp = if (Test-Path -LiteralPath $fieldPendingPath) {
    Get-Content -LiteralPath $fieldPendingPath -Raw -Encoding UTF8 | ConvertFrom-Json
  } else { $null }
  if (-not $fp) {
    Write-Log 'Field entries: not checked this run.'
  } elseif (-not $fp.ok) {
    Write-Log "Field entries: could not check ($($fp.error))."
  } else {
    $seenPath = Join-Path $OutDir 'field-notified.json'
    # Stored as {"ids": [...]}: PowerShell 5.1 hands a bare JSON array to the
    # pipeline as one object, which @() would nest and -notcontains miss.
    $seen = @(if (Test-Path -LiteralPath $seenPath) {
      (Get-Content -LiteralPath $seenPath -Raw -Encoding UTF8 | ConvertFrom-Json).ids })
    $pending = @($fp.pending)
    $new = @($pending | Where-Object { $seen -notcontains $_.id })
    if ($new.Count -gt 0) {
      $rows = ($new | ForEach-Object {
        "<tr><td style='padding:4px 10px'>$(ConvertTo-Html $_.date)</td>" +
        "<td style='padding:4px 10px'>$(ConvertTo-Html $_.project)</td>" +
        "<td style='padding:4px 10px'>$(ConvertTo-Html $_.who)</td>" +
        "<td style='padding:4px 10px'>$(ConvertTo-Html $_.summary)</td></tr>" }) -join ''
      $word = if ($new.Count -eq 1) { 'entry' } else { 'entries' }
      $m = $outlook.CreateItem(0)
      $m.To = $me
      $m.Subject = "[TrackLog] $($new.Count) field $word waiting for your approval"
      $m.HTMLBody = "<div style='font-family:Segoe UI,Arial;font-size:14px'>" +
        "<p>Your technician sent $($new.Count) $word from TrackLog Field. Nothing is in the muster until you approve.</p>" +
        "<table style='border-collapse:collapse' border='1'><tr style='background:#f1f5f9'>" +
        "<th style='padding:4px 10px'>Day</th><th style='padding:4px 10px'>Programme</th>" +
        "<th style='padding:4px 10px'>From</th><th style='padding:4px 10px'>What</th></tr>$rows</table>" +
        "<p>Open TrackLog &rarr; <b>Approvals</b> to see the cost and approve or reject: " +
        "<a href='https://sightlinevalidation.web.app'>sightlinevalidation.web.app</a>, or the TrackLog Admin app.</p></div>"
      $m.Send()
      Write-Log "Field entries: emailed you about $($new.Count) new waiting $word."
    }
    @{ at = (Get-Date).ToString('s'); ids = @($pending | ForEach-Object { $_.id }) } |
      ConvertTo-Json | Set-Content -LiteralPath $seenPath -Encoding UTF8
  }
} catch {
  Write-Log "Field entries: email failed ($($_.Exception.Message))."
}

$notified = 0
Get-ChildItem -LiteralPath $OutDir -Recurse -Filter processed.json | ForEach-Object {
  $dir = $_.DirectoryName
  $marker = Join-Path $dir 'notified.json'
  if (Test-Path -LiteralPath $marker) { return }

  $p = Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
  $mail = Get-Content -LiteralPath (Join-Path $dir 'mail.json') -Raw -Encoding UTF8 | ConvertFrom-Json

  # Plain correspondence is on the Updates tab; only sheets and invoices mail you.
  if ($p.kind -eq 'general') {
    @{ at = (Get-Date).ToString('s'); emailed = $false } | ConvertTo-Json |
      Set-Content -LiteralPath $marker -Encoding UTF8
    return
  }

  $concerns = @($p.concerns)
  $tag = switch ($p.status) {
    'concerns' { "CONCERNS ($($concerns.Count))" }
    'clear'    { 'No concerns' }
    'invoice'  { 'Invoice received' }
    default    { 'Check' }
  }
  $reportPath = Join-Path $dir 'report.html'
  $body = if (Test-Path -LiteralPath $reportPath) {
    Get-Content -LiteralPath $reportPath -Raw -Encoding UTF8
  } else {
    "<div style='font-family:Segoe UI,Arial'><p>$(ConvertTo-Html $p.summary)</p></div>"
  }
  $intro = "<p style='font-family:Segoe UI,Arial;color:#475569'>From <b>$(ConvertTo-Html $mail.from_name)</b> " +
           "&lt;$($mail.from_email)&gt;, received $($mail.received_at.Replace('T', ' ')). " +
           "Subject: $(ConvertTo-Html $mail.subject)</p><hr>"

  $m = $outlook.CreateItem(0)
  $m.To = $me
  $m.Subject = "[TrackLog] NATRAX $tag - $($mail.subject)"
  $m.HTMLBody = $intro + $body
  $m.Send()
  Write-Log "Report emailed to you: $tag - $($mail.subject)"

  # Concerns: a reply to NATRAX, waiting in Drafts. Never sent from here.
  $drafted = $false
  if ($p.status -eq 'concerns') {
    try {
      $orig = $ns.GetItemFromID($mail.entry_id)
      $reply = $orig.ReplyAll()
      $rows = ($concerns | ForEach-Object {
        "<tr><td style='padding:4px 8px'>$($_.date)</td><td style='padding:4px 8px'>$(ConvertTo-Html $_.title)</td>" +
        "<td style='padding:4px 8px' align='right'>$(Format-Inr $_.theirs)</td>" +
        "<td style='padding:4px 8px' align='right'>$(Format-Inr $_.ours)</td>" +
        "<td style='padding:4px 8px'>$(ConvertTo-Html $_.why)</td></tr>"
      }) -join ''
      $reply.HTMLBody = "<div style='font-family:Segoe UI,Arial;font-size:14px'>" +
        "<p>Dear NATRAX team,</p><p>Thank you for the utilisation sheet. Checking it against our own " +
        "record, we would like to clarify the following line(s) before the invoice is processed:</p>" +
        "<table style='border-collapse:collapse;font-size:13px' border='1' cellspacing='0'>" +
        "<tr style='background:#f1f5f9'><th>Date</th><th>Line</th><th>Your sheet</th><th>Our record</th><th>Query</th></tr>" +
        "$rows</table><p>Kindly review and confirm.</p><p>Regards</p></div>" + $reply.HTMLBody
      $reply.Save()          # -> Drafts. Deliberately not .Send().
      $drafted = $true
      Write-Log "Draft reply to NATRAX saved in Drafts ($($concerns.Count) concern(s)). Review and send it yourself."
    } catch {
      Write-Log "Could not prepare the draft reply: $($_.Exception.Message)"
    }
  }

  @{ at = (Get-Date).ToString('s'); emailed = $true; draft = $drafted } | ConvertTo-Json |
    Set-Content -LiteralPath $marker -Encoding UTF8
  $notified++
}
Write-Log "Notify: $notified report email(s) sent to $me."
exit $ingestExit
