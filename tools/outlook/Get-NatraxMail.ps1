<#
.SYNOPSIS
  Collects every email sent from a @natrax.in address, with full details and
  attachments, from Outlook.

.DESCRIPTION
  Reads the mailbox through classic Outlook's COM interface, so it needs no
  Azure app, no IT approval and no password: it runs as the signed-in Windows
  user. Classic Outlook does NOT need to be open; the script starts it in the
  background and signs in with the default profile (Windows single sign-on).
  New Outlook (olk.exe) can stay in daily use; it is not touched.

  An email counts as NATRAX when the sender's address ends in @natrax.in
  (subdomains such as @mail.natrax.in count too). Inbox and all its subfolders
  are searched, so mail moved by rules is still found; each is flagged for
  sync, as background Outlook would otherwise not download the subfolders.
  Your own emails TO a
  @natrax.in address are taken from Sent Items as well (direction = sent),
  unless -NoSent.

  For each NATRAX email received in the last -DaysBack days it writes:

      <OutDir>\<yyyy-MM>\<yyyyMMdd-HHmm>_<subject>\
          mail.json      from, to, cc, subject, dates, full body text,
                         attachment list with a kind for each
          mail.msg       the original email, opens in Outlook
          <attachments>  every real attachment (signature logos skipped)

  plus two running indexes in <OutDir>:
      mails.csv        one row per email
      attachments.csv  one row per attachment, kind = invoice | utilisation
                       | other, uploaded = no (for the TrackLog upload step)

  .state.json remembers which emails were saved, so repeat runs never save
  the same email twice. Keep OutDir OUTSIDE the git repo: these are billing
  documents (see "Do NOT commit" in CLAUDE.md).

.EXAMPLE
  # List what would be collected, without saving anything:
  .\Get-NatraxMail.ps1 -DaysBack 60 -DryRun

.EXAMPLE
  # Normal run (what Task Scheduler calls):
  .\Get-NatraxMail.ps1
#>
[CmdletBinding()]
param(
  # How far back to look. Scheduled runs only need a few days; .state.json
  # stops repeats. Use a large number once to back-fill history.
  [int]$DaysBack = 7,

  # Sender domain that marks an email as NATRAX.
  [string]$SenderDomain = 'natrax.in',

  # Also collect emails where a @natrax.in address is only in To/CC, such as
  # a Goodyear colleague writing to NATRAX with you copied.
  [switch]$IncludeRecipients,

  # Top-level folders to search (subfolders are included).
  [string[]]$Folders = @('Inbox'),

  # Leave out Sent Items. By default your own emails TO @natrax.in are saved
  # too (direction = sent in mail.json), so the Updates tab shows both sides
  # of a conversation and what you already told NATRAX. The ingest logs them
  # but never reads their attachments.
  [switch]$NoSent,

  # Default: GYProjects\NATRAX Inbox (outside the repo).
  [string]$OutDir = '',

  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8   # Hindi subjects, rupee sign
# $PSScriptRoot is empty inside param() defaults on Windows PowerShell 5.1.
if (-not $OutDir) { $OutDir = Join-Path $PSScriptRoot '..\..\..\NATRAX Inbox' }
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$logFile = Join-Path $OutDir 'run.log'

function Write-Log([string]$msg) {
  $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $msg
  Write-Host $line
  if (-not $DryRun) { Add-Content -Path $logFile -Value $line -Encoding UTF8 }
}

$domainRx = '@([a-z0-9-]+\.)*' + [regex]::Escape($SenderDomain) + '$'

# ── State: which emails were already saved (EntryID -> folder) ─────────────
$statePath = Join-Path $OutDir '.state.json'
$seen = @{}
if (Test-Path $statePath) {
  (Get-Content $statePath -Raw | ConvertFrom-Json).PSObject.Properties |
    ForEach-Object { $seen[$_.Name] = $_.Value }
}

# ── Outlook: start, sign in, wait for sync ─────────────────────────────────
try {
  $outlook = New-Object -ComObject Outlook.Application
  $ns = $outlook.GetNamespace('MAPI')
  $ns.Logon('', '', $false, $false)
} catch {
  Write-Log "ERROR: could not start or sign in to classic Outlook ($($_.Exception.Message))."
  exit 2
}

# 700 = olCachedConnectedFull, 800 = olOnline. A fresh start reports 400
# (disconnected) for a few seconds; reading then gives an empty or stale inbox.
try { $ns.SendAndReceive($false) } catch { }
$deadline = (Get-Date).AddMinutes(3)
while ($ns.ExchangeConnectionMode -lt 700 -and (Get-Date) -lt $deadline) { Start-Sleep 5 }
if ($ns.ExchangeConnectionMode -lt 700) {
  Write-Log "ERROR: Outlook did not connect to Exchange within 3 minutes (mode $($ns.ExchangeConnectionMode)). Will retry next run."
  exit 3
}
# Let mail that arrived since the last run come down: wait until the inbox
# count stops changing (max 2 minutes).
$inbox = $ns.GetDefaultFolder(6)             # olFolderInbox
$last = -1; $settle = (Get-Date).AddMinutes(2)
while ((Get-Date) -lt $settle) {
  $now = $inbox.Items.Count
  if ($now -eq $last) { break }
  $last = $now; Start-Sleep 15
}
$root = $inbox.Parent                        # mailbox root

# ── Helpers ────────────────────────────────────────────────────────────────
$PR_SMTP = 'http://schemas.microsoft.com/mapi/proptag/0x39FE001F'
$PR_CID  = 'http://schemas.microsoft.com/mapi/proptag/0x3712001F'

function Resolve-Folder([string]$path) {
  $f = $root
  foreach ($part in $path -split '\\') {
    $f = $f.Folders | Where-Object { $_.Name -eq $part } | Select-Object -First 1
    if (-not $f) { throw "Outlook folder not found: $path" }
  }
  $f
}

function Get-AllFolders($folder) {
  $folder
  foreach ($sub in $folder.Folders) { Get-AllFolders $sub }
}

function Get-SenderSmtp($mail) {
  # Exchange senders show an X500 path in SenderEmailAddress; ask for SMTP.
  try {
    if ($mail.SenderEmailType -eq 'EX') {
      $u = $mail.Sender.GetExchangeUser()
      if ($u) { return $u.PrimarySmtpAddress }
    }
  } catch { }
  return $mail.SenderEmailAddress
}

function Get-RecipientSmtp($r) {
  try { $a = $r.PropertyAccessor.GetProperty($PR_SMTP); if ($a) { return $a } } catch { }
  try { $u = $r.AddressEntry.GetExchangeUser(); if ($u) { return $u.PrimarySmtpAddress } } catch { }
  return $r.Address
}

function Get-Recipients($mail, [int]$type) {
  # type: 1 = To, 2 = CC
  foreach ($r in $mail.Recipients) {
    if ($r.Type -eq $type) { [ordered]@{ name = $r.Name; email = (Get-RecipientSmtp $r) } }
  }
}

function Get-Kind([string]$fileName, [string]$subject) {
  $ext = [IO.Path]::GetExtension($fileName).ToLowerInvariant()
  if ($ext -in '.xlsx', '.xls', '.xlsm', '.csv') { return 'utilisation' }
  if ($ext -eq '.pdf' -and "$fileName $subject" -match 'inv') { return 'invoice' }
  return 'other'
}

function Test-InlineImage($att) {
  # Signature logos and pasted screenshots arrive as attachments too.
  $ext = [IO.Path]::GetExtension($att.FileName).ToLowerInvariant()
  if ($ext -notin '.png', '.jpg', '.jpeg', '.gif', '.bmp') { return $false }
  try { if ($att.PropertyAccessor.GetProperty($PR_CID)) { return $true } } catch { }
  return ($att.Size -lt 50KB)
}

function Get-SafeName([string]$s, [int]$max) {
  # [ ] are wildcards to PowerShell's path cmdlets; "[EXT]" in a subject broke
  # Set-Content. Swap them for ( ) so no saved path ever contains one.
  $s = $s -replace '\[', '(' -replace '\]', ')'
  $s = ($s -replace '[\\/:*?"<>|\r\n\t]', '_').Trim(' .')
  if ($s.Length -gt $max) { $s = $s.Substring(0, $max).Trim(' .') }
  if (-not $s) { $s = 'no-subject' }
  $s
}

# ── Folder sync ────────────────────────────────────────────────────────────
# Classic Outlook running in the background downloads the Inbox and little
# else unless asked. On 8 Dec 2026 Sent Items held 0 emails, and the "NATRAX
# updates" subfolder (filled by a rule) had not come down on any hourly run:
# seven NATRAX emails in it, a usage sheet and a bill among
# them, were missed until a long session synced it. Flagging each folder for
# "application folder" sync (kept in the profile) and starting that sync
# brings them down, newest first; whatever has not arrived when the counts
# settle is picked up by a later run.
$scanFolders = @(foreach ($p in $Folders) { Get-AllFolders (Resolve-Folder $p) })
$sentFolder = if (-not $NoSent) { $ns.GetDefaultFolder(5) }   # olFolderSentMail
$syncFolders = @($scanFolders) + @($sentFolder | Where-Object { $_ })
try {
  foreach ($f in $syncFolders) { if (-not $f.InAppFolderSyncObject) { $f.InAppFolderSyncObject = $true } }
  $ns.SyncObjects.AppFolders.Start()
} catch { Write-Log "Note: could not start the folder sync ($($_.Exception.Message))." }
$last = -1; $settle = (Get-Date).AddMinutes(1)
while ((Get-Date) -lt $settle) {
  $now = ($syncFolders | ForEach-Object { $_.Items.Count } | Measure-Object -Sum).Sum
  if ($now -eq $last) { break }
  $last = $now; Start-Sleep 10
}
if (-not $NoSent) {
  # Your own address, from the profile's account list (local, no server
  # round trip — the Exchange lookup has come back empty on scheduled runs).
  $myAddress = try {
    @($ns.Accounts) | ForEach-Object { [string]$_.SmtpAddress } |
      Where-Object { $_ -match '@' } | Select-Object -First 1
  } catch { $null }
}

# ── Scan ───────────────────────────────────────────────────────────────────
$cutoff = (Get-Date).AddDays(-$DaysBack)
$mailsCsv = Join-Path $OutDir 'mails.csv'
$attCsv = Join-Path $OutDir 'attachments.csv'
$matched = 0; $savedMails = 0; $savedAtts = 0; $skippedSeen = 0

Write-Log ("Run start: sender @{0}{1}, last {2} day(s), folders: {3} (+subfolders){4}{5}" -f `
  $SenderDomain, $(if ($IncludeRecipients) { ' or in To/CC' }), $DaysBack,
  ($Folders -join ', '), $(if (-not $NoSent) { " + Sent Items (to @$SenderDomain, $($sentFolder.Items.Count) synced)" }),
  $(if ($DryRun) { '  [DRY RUN]' }))

$scan = @(foreach ($f in $scanFolders) { [pscustomobject]@{ Folder = $f; Sent = $false } })
if (-not $NoSent) { $scan += [pscustomobject]@{ Folder = $sentFolder; Sent = $true } }

foreach ($entry in $scan) {
  $folder = $entry.Folder
  $isSent = $entry.Sent
  $items = $folder.Items
  # Newest first, so we can stop early.
  $items.Sort($(if ($isSent) { '[SentOn]' } else { '[ReceivedTime]' }), $true)

  foreach ($mail in $items) {
    if ($mail.Class -ne 43) { continue }      # olMail only (skip invites, receipts)
    $when = if ($isSent) { [datetime]$mail.SentOn } else { [datetime]$mail.ReceivedTime }
    if ($when -lt $cutoff) { break }

    if ($isSent) {
      # Your own email: kept when a @natrax.in address is in To or CC.
      # External recipients resolve from the item itself, no server lookup.
      $from = if ($myAddress) { $myAddress } else { Get-SenderSmtp $mail }
      $to = @(Get-Recipients $mail 1)
      $cc = @(Get-Recipients $mail 2)
      if (-not (@($to + $cc) | Where-Object { $_.email -match $domainRx })) { continue }
    } else {
      # Cheapest test first: external senders carry their SMTP address directly,
      # so most non-NATRAX mail is rejected without any Exchange lookups.
      # Recipients are resolved only for mail that is kept (or might be).
      # Internal Goodyear senders are Exchange ('EX') entries; resolving each to
      # SMTP is a slow server round trip, and none of them is @natrax.in. Only
      # resolve one that at least mentions NATRAX.
      if ($mail.SenderEmailType -eq 'EX' -and -not $IncludeRecipients -and
          "$($mail.SenderEmailAddress) $($mail.SenderName)" -notmatch 'natrax') { continue }
      $from = Get-SenderSmtp $mail
      $isNatrax = ($from -match $domainRx)
      if (-not $isNatrax -and -not $IncludeRecipients) { continue }
      $to = @(Get-Recipients $mail 1)
      $cc = @(Get-Recipients $mail 2)
      if (-not $isNatrax) {
        $isNatrax = [bool](@($to + $cc) | Where-Object { $_.email -match $domainRx })
      }
      if (-not $isNatrax) { continue }
    }

    $matched++
    $received = $when
    $atts = @($mail.Attachments | Where-Object { -not (Test-InlineImage $_) })

    Write-Log ("{0}  {1:yyyy-MM-dd HH:mm}  [{2}]  from {3} <{4}>" -f `
      $(if ($isSent) { 'SENT' } else { 'MAIL' }), $received, $folder.Name, $mail.SenderName, $from)
    Write-Log ("      Subject: {0}" -f $mail.Subject)
    Write-Log ("      To: {0}" -f (($to | ForEach-Object { $_.email }) -join '; '))
    if ($cc.Count) { Write-Log ("      CC: {0}" -f (($cc | ForEach-Object { $_.email }) -join '; ')) }
    foreach ($a in $atts) {
      Write-Log ("      Attachment [{0}] {1} ({2:N0} KB)" -f (Get-Kind $a.FileName $mail.Subject), $a.FileName, ($a.Size / 1KB))
    }

    if ($seen.ContainsKey($mail.EntryID)) { $skippedSeen++; Write-Log '      (already saved)'; continue }
    if ($DryRun) { continue }

    # ── Save this email ──
    $dir = Join-Path $OutDir ('{0:yyyy-MM}\{0:yyyyMMdd-HHmm}_{1}{2}' -f $received,
      $(if ($isSent) { 'SENT_' } else { '' }), (Get-SafeName $mail.Subject 50))
    if (Test-Path -LiteralPath $dir) { $dir = "$dir-$(Get-Random -Maximum 9999)" }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null

    $mail.SaveAs((Join-Path $dir 'mail.msg'), 9)   # 9 = olMSGUnicode

    $attInfo = foreach ($a in $atts) {
      $name = Get-SafeName $a.FileName 80
      $path = Join-Path $dir $name
      $a.SaveAsFile($path)
      $kind = Get-Kind $a.FileName $mail.Subject
      $sha = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
      [pscustomobject]@{
        received_at = $received.ToString('s')
        from        = $from
        subject     = $mail.Subject
        kind        = $kind
        file        = $path
        size_bytes  = $a.Size
        sha256      = $sha
        uploaded    = 'no'
      } | Export-Csv -Path $attCsv -Append -NoTypeInformation -Encoding UTF8
      $savedAtts++
      [ordered]@{ file_name = $a.FileName; saved_as = $name; kind = $kind; size_bytes = $a.Size; sha256 = $sha }
    }

    [ordered]@{
      entry_id        = $mail.EntryID
      direction       = $(if ($isSent) { 'sent' } else { 'received' })
      conversation    = $mail.ConversationTopic
      folder          = $folder.FolderPath
      received_at     = $received.ToString('s')
      sent_at         = ([datetime]$mail.SentOn).ToString('s')
      from_name       = $mail.SenderName
      from_email      = $from
      to              = $to
      cc              = $cc
      subject         = $mail.Subject
      importance      = @('low', 'normal', 'high')[$mail.Importance]
      body            = $mail.Body
      attachments     = @($attInfo)
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $dir 'mail.json') -Encoding UTF8

    [pscustomobject]@{
      received_at = $received.ToString('s')
      from        = $from
      subject     = $mail.Subject
      to          = ($to | ForEach-Object { $_.email }) -join '; '
      cc          = ($cc | ForEach-Object { $_.email }) -join '; '
      attachments = $atts.Count
      folder      = $dir
    } | Export-Csv -Path $mailsCsv -Append -NoTypeInformation -Encoding UTF8

    $seen[$mail.EntryID] = $dir
    $savedMails++
    # Save state after each email so a crash mid-run never re-saves earlier ones.
    $seen | ConvertTo-Json -Depth 2 | Set-Content -Path $statePath -Encoding UTF8
  }
}

Write-Log "Run end: $matched NATRAX email(s) found, $savedMails saved ($savedAtts attachment(s)), $skippedSeen already saved earlier."
