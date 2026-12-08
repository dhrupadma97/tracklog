---
name: natrax-automation
description: How the unattended NATRAX mail automation works and how to change, run, debug or extend it — Outlook collection of @natrax.in mail, the Dart ingest that saves utilisation/service sheets to Reconcile and reconciles them against what the team entered, the concerns report and Drafts reply, the natrax_mails log on the Updates tab, and the scheduled task. Use for anything touching tools/outlook/, tool/natrax_ingest.dart, natrax_mails, the Updates tab's NATRAX Mail view, or "why didn't a NATRAX email show up". Includes the owner's rule that EVERYTHING IS CHECKED TWICE.
---

# NATRAX mail automation

The owner wants this fully hands-off: **never design a step that needs them to
click, open or upload something on a normal day.** One-time setup steps are
fine if they are named as one-time.

## The rule: everything is checked twice

The owner's standing instruction (7 Dec 2026). Every change, every run, every
figure gets two independent checks before it is called done. Not the same
check run twice — two different ways of knowing.

| What | First check | Second check |
|---|---|---|
| PowerShell change | PowerShell parser: 0 errors (`[Parser]::ParseFile`) | a real run with `-DryRun`, then a real run, log read end to end |
| Dart / Flutter change | `flutter analyze` on the touched files, no new warnings | `flutter build web --release` succeeds (app) or `dart run` on real data (tool) |
| Anything that writes to Supabase | `natrax_ingest.dart --no-write` and read the output | the real run, then read the rows back (select) and compare to the dry output |
| A figure (₹, days, hours) | from the source document (sheet, invoice, PO) | re-derived another way: rate × days = value, sheet hours vs reconciler hours, invoice excl + GST = total |
| Mail matching | the dry run lists the expected emails | spot-check one in Outlook by sender / date; count agrees |
| A deploy | CI run green | open https://sightlinevalidation.web.app/ and look at the changed screen (hard refresh) |

If the two checks disagree, stop and find out why before going on — the
disagreement IS the finding. Say plainly in the report which checks ran and
what each showed; never report a check that was skipped as passed.

## The pipeline

```
Task Scheduler (hourly, while signed in)        Register-NatraxTask.ps1
  └─ tools/outlook/Invoke-NatraxAutomation.ps1
       1. Get-NatraxMail.ps1       classic Outlook COM -> GYProjects\NATRAX Inbox\
       2. tool/natrax_ingest.dart  -> natrax_mails, recon_months (+notes/history)
       3. report email to the owner; concerns -> reply to NATRAX in Drafts
```

- **Outlook**: the owner uses NEW Outlook (olk.exe) daily; it has no COM. The
  script starts CLASSIC Outlook in the background (`New-Object -ComObject`,
  then `Logon('', '', $false, $false)`) and waits for
  `ExchangeConnectionMode >= 700` before reading, or the inbox reads empty.
- **Matching**: sender address ends in `@natrax.in` (subdomains too). Inbox
  and all subfolders. Internal (`EX`) senders are skipped before any Exchange
  lookup — that is what keeps a run to seconds.
- **Folder sync**: background classic Outlook downloads the Inbox and little
  else. Every scanned folder (and Sent Items) is flagged
  `InAppFolderSyncObject = $true` and `SyncObjects.AppFolders.Start()` runs
  before the scan. Before 8 Dec 2026 the rule-filled "NATRAX updates"
  subfolder never came down on hourly runs — 7 NATRAX emails, the October
  sheet and a bill among them, were missed. The offline cache holds
  about two months, so nothing older than that can be collected.
- **Your own emails**: Sent Items items with a `@natrax.in` address in To/CC
  are saved too (`direction = 'sent'` in mail.json, folder prefix `SENT_`,
  log prefix `SENT`; `-NoSent` turns it off). The ingest logs them as
  `general` and never reads their attachments, so a sheet sent back to
  NATRAX is never saved over theirs. The page tells them apart by the sender
  domain (`NatraxMail.isSent`); `natrax_mails` has no direction column.
- **Saved per email**: `<yyyy-MM>\<yyyyMMdd-HHmm>_<subject>\mail.json`,
  `mail.msg`, attachments; `.state.json` (EntryIDs) stops repeats;
  `processed.json` / `notified.json` mark the later stages done. Square
  brackets in names are replaced with ( ) — PowerShell path cmdlets treat
  `[EXT]` as a wildcard. Use `-LiteralPath`.
- **Ingest** (pure Dart, `C:\flutter\bin\dart.bat run tool\natrax_ingest.dart
  --inbox <dir> [--no-write] [--reprocess]`): reuses the app's
  `NatraxUtilisationSheet`, `NatraxReconciler`, `NatraxInvoiceParser`. Its
  Supabase calls mirror `ReconciliationService` (saveSheet, load, vehicles,
  ourMonth) — that service imports supabase_flutter so it cannot be used
  here. **Change one, change the other.**
- **Concerns** = `kind == notOurs` or (`isOpen && !bulkOk`): NATRAX bill
  more, only on their sheet, overcharge vs their gate log, unplaced vehicle.
  NATRAX billing LESS is counted, not raised (rule of 12 Nov 2026, see
  natrax_reconciler.dart).
- **Never**: overwrite a settled month's sheet; send anything to NATRAX
  (replies are saved to Drafts only); store the TrackLog password anywhere
  but the DPAPI file from `Set-TrackLogLogin.ps1`; commit `NATRAX Inbox\`.

## Not done yet (owner's call)

Invoices are read and reported, not filed into `natrax_invoices`:
`project_name` is NOT NULL and one NATRAX invoice spans programmes.

## Debugging "an email didn't show up"

1. `GYProjects\NATRAX Inbox\run.log` — did the collector see it? Sender
   really `@natrax.in`? Older than `-DaysBack` (7)? In a folder outside the
   Inbox (only Inbox + subfolders and Sent Items are scanned)?
2. Its folder: `processed.json` present? `status` / `summary` say why.
3. Updates → NATRAX Mail empty with "not set up yet" = migration
   `20261207090000_natrax_mails.sql` not run.
4. `Get-ScheduledTask 'TrackLog NATRAX mail' | Get-ScheduledTaskInfo` —
   LastTaskResult 0? 4 = no login stored, 2/3 = Outlook would not start or
   connect. 2 with `0x80080005` in run.log = another script held classic
   Outlook open at that moment (seen 8 Dec 2026, 14:00); the next run
   recovers on its own.
