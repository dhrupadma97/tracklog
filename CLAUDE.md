# TrackLog — Claude Code Project Context

## What this is
**NATRAX TrackLog** — a Flutter web + mobile app for Goodyear SightLine tire intelligence testing at NATRAX Proving Ground, Indore. Tracks session utilisation, billing, project analytics, and manager email reports.

## This is a standalone project
- **GitHub**: `https://github.com/dhrupadma97/tracklog.git` (separate from AntiGravity)
- **Firebase Hosting**: `sightlinevalidation.web.app`
- **Supabase**: `qmcsxfqizvjbzffbrakp.supabase.co` (shared infra — TrackLog uses these tables: `engineer_sessions`, `engineer_profiles`, `track_rates`, `po_trackers`, `email_report_subscriptions`, `email_send_log`, `session_additional_services`, `instrumentation_configs`, `dbc_files`)
- **Flutter SDK**: Must be added to PATH before rebuilding (`flutter build web --release`)

## Key decisions & constraints
- Background image: `GYRacing_DesktopTeamsWallpaper_5-1779284234231.png` — DO NOT REMOVE
- Goodyear SightLine logo in splash and project selection — DO NOT REMOVE
- Admin tab is shown ONLY to `userRole == 'manager'` (fixed from inverted bug)
- Web sidebar (`app_scaffold.dart`) and mobile bottom nav (`app_navigation.dart`)
  are two separate lists and drift apart easily — add a tab to both. Web shows:
  Projects, Analyser, Manual Entry, Settings, Admin (if manager), Updates,
  Instruments, Test Cases, PO Tracker, Muster, Reconcile. No Session, Gates,
  Tracks, History or Trends tabs on web — Tracks (12 Nov 2026) and History
  (13 Nov 2026) were hidden on request; their routes and the mobile tabs
  remain. Updates came back to the web rail on 7 Dec 2026 for the NATRAX mail
  log (below). The rail scrolls, so a long list is never cut off.
- PO Tracker is split into Manpower POs and Track & Workshop POs, and carries
  the days used / left per manpower PO (moved from the Muster, 13 Nov 2026).
  The Muster is the day record only: manpower, workshop, dead weight, and
  "other" entries in `muster_entries` (a record, never added to cost).
- Daily Log = `SessionHistoryScreen`, router branch 14 (`/daily-log-screen`).
  Branch 1 is still named `AppRoutes.sessionHistory` but renders `TracksScreen`;
  do not confuse the two.
- Mobile shows all tabs
- `ProjectManager` is the single source of truth for active project across all screens
- Workshop rental hardcoded: ₹5,000/operational day (matches VBA macro).
  Recorded in two places on purpose: as a WORKSHOP service line in Manual Entry
  (rupees on an invoice) and as `kind = 'workshop'` rows in the muster (which
  days). Workshop draws the NATRAX **track_booking** PO, not a manpower PO —
  8242390552 is "Track & Workshop Booking". Those POs are lumpsum on actuals,
  so workshop accrues rupees and has no days-remaining figure; manpower POs are
  contracted in days and do. Manpower days = SUM(head_count); workshop days =
  COUNT(rows), with head_count forced to 0.
- Email reports To: `praharshithkumar_komaragiri@goodyear.com`, CC: vimal, ashish,
  kartheek (yeswanth and niranjan removed 17 Sep 2026). The list is hardcoded in
  FOUR files — email_reports_screen, project_updates_screen, email_report_service
  and management_report_service — so a change means all four.

## Projects tracked
| Key | Display Name | Vehicle | Status |
|---|---|---|---|
| `mahindra ev poc` | Mahindra EV PoC | XEV 9e | Closed |
| `mahindra ice poc` | Mahindra ICE PoC | XUV 7XO | Active |
| `kia sonet poc` | Kia Sonet PoC | Kia Sonet | Upcoming |
| `tata harrier ev poc` | Tata Harrier EV PoC | Harrier.ev QWD | Active |

`lib/services/project_catalog.dart` is the single source of this list. Every
project picker reads `ProjectCatalog.displayNames` from it — add a programme
there and it appears in manual entry, the muster, the Analyser, resources,
invoice upload and the manager report without further edits. The selection
screen keeps a parallel `_knownProjects` map for hero image, accent colour and
vehicle specs only; add the matching entry there, keyed identically.

**New programmes are normally added from the app** (19 Nov 2026): Projects →
NEW PROJECT. They are stored in `public.projects` (key, name, vehicle,
powertrain, type, three spec chips, details, picture URL) and merged into
`ProjectCatalog.all` by `ProjectRegistry.load()` — called by the Projects
screen and by both nav frames. `ProjectCatalog.builtIn` holds the four compiled
programmes; an app-added row with the same key is ignored. "Look up online"
(`VehicleLookupService`) reads Wikipedia's summary and infobox — a starting
point the user edits, not a source of record.

Empty/General `project_name` in DB → treated as Mahindra EV PoC.

The selection screen partitions this list by status rather than showing it
verbatim: active programmes lead the rail, upcoming ones bring up the rear,
and completed programmes sit behind their own COMPLETED tab. Their spend and
sessions still count towards the headline totals — Mahindra EV is most of both.

Kia Sonet OEM tyre size is confirmed at 215/60 R16. Its engine, transmission and
output figures are still unconfirmed placeholders. The hero image carries its own
scenery, so it uses `imageHasBackdrop: true`.

**Flutter web does not render AVIF here.** An `<img>` tag decodes it and
`ImageDecoder.isTypeSupported('image/avif')` returns true, but neither is the path
Flutter takes to decode an asset — an AVIF `Image.asset` renders as nothing, with no
error. That is why `Mahindra XUV 7X0.avif` and `front-left-side-47.avif` sit unused
while the ICE card loads `mahindra_7xo.webp`. Use JPEG (opaque photos), WebP or PNG
(cutouts needing alpha). To convert an AVIF on this machine see
[[reference_machine_toolchain]] — Windows WIC reads it, GDI+ and ImageMagick are not
available.

Only Mahindra EV PoC has a hardcoded `BillingBaseline`. Every other programme
costs live from what is logged — sessions for track time, `session_additional_
services` for other costs, the muster for manpower days. POs are a shared pool
and are deliberately not project-scoped.

## NATRAX mail automation (7 Dec 2026)
Unattended, on the owner's PC, hourly via Task Scheduler. Nothing to click.
- `tools/outlook/Get-NatraxMail.ps1` — classic Outlook over COM (the owner
  uses NEW Outlook day to day, which has no COM; the script starts classic in
  the background and `Logon()`s with the default profile, no prompt). Takes
  every email whose sender is `@natrax.in` from Inbox + subfolders and saves
  `mail.json`, `mail.msg` and attachments to `GYProjects\NATRAX Inbox\` —
  OUTSIDE the repo; never commit it. Each scanned folder is flagged for
  sync first: background Outlook otherwise skipped the rule-filled
  "NATRAX updates" subfolder (7 emails missed until 8 Dec 2026).
- `tool/natrax_ingest.dart` — pure Dart, reuses `NatraxUtilisationSheet`,
  `NatraxReconciler`, `NatraxInvoiceParser`. A sheet is saved to
  `recon_months` exactly like the Reconcile upload, then reconciled against
  what the team entered; concerns = open lines NATRAX bill above us, lines
  only on their sheet, overcharge vs their gate log, not-ours/unplaced
  vehicles. Lines where NATRAX bill less are counted, not raised (standing
  rule). A SETTLED month's sheet is never overwritten. Every email gets a
  row in `natrax_mails`, shown on Updates → NATRAX Mail. Its Supabase
  reads/writes mirror `ReconciliationService` (which needs supabase_flutter
  and cannot be imported) — change both together.
- `tools/outlook/Invoke-NatraxAutomation.ps1` — runs both, then emails the
  owner (only) a report per sheet/invoice, and for concerns leaves a reply to
  NATRAX in Outlook **Drafts**. It never sends to NATRAX by itself. The
  owner's address comes from the Exchange lookup, falling back to Outlook's
  local account list — the lookup came back empty on scheduled runs
  (8 Dec 2026) and the reports were silently skipped.
- Updates → NATRAX Mail (`natrax_mail_feed.dart`, redesigned 8 Dec 2026):
  summary tiles, a "Needs your attention" panel, then emails folded into
  conversations by month. It reads the sentences the ingest writes
  ("NOT yet recorded in TrackLog", "NATRAX ₹x vs our record ₹y", "n matched,
  m in our favour") — `test/natrax_mail_feed_test.dart` fails if that wording
  drifts. Newest email wins: a re-sent sheet replaces an earlier one's
  concerns for that month. The panel is a snapshot from when each email
  arrived; it does not re-check Reconcile.
- The owner's own emails to NATRAX come from Sent Items (8 Dec 2026) and show
  in the conversations as "Sent by you". Under each attention item: "Your
  replies" (their emails in that item's conversation after NATRAX first
  wrote in it, once per conversation, under the item from its earliest
  email), any other sentence of theirs naming the item, and a comment box.
  Real replies name a bill or sheet in the subject, rarely by number in the
  body, so the conversation is the match — a text match alone found nothing.
  Comments are rows in `recon_notes` (`kind = 'note'`, text tagged
  `[item label] …`, month = the sheet's month), so they also show in that
  month's notes on Reconcile; no new table.
- Sign-in: the owner's TrackLog login, DPAPI-encrypted by
  `Set-TrackLogLogin.ps1` in `%LOCALAPPDATA%\TrackLog`. Never in the repo.
- `Register-NatraxTask.ps1` creates the scheduled task.
- Invoices are read and reported ("already recorded" / "NOT yet recorded")
  but not yet auto-recorded: `natrax_invoices.project_name` is NOT NULL and a
  NATRAX invoice spans programmes, so which project to file it under is
  still the owner's call.

## Instruments → Schematic (8 Dec 2026)
Redrawn to read left → right: Vehicle & Power → Vehicle Buses → Sensors →
Loggers & ECU → Software & Display. Wiring geometry lives in
`schematic_router.dart` (pure dart:ui, tested by `test/schematic_router_test.dart`):
each wire has its own port and lane, a feed into both loggers (CAN 1, CAN 2 and
the HUF's TMS_CAN — HUF goes to the Raptor and the GL2000) is one wire with
a ● split, a crossing is a break in the line, power feeds are ⚡ badges on the
powered cards rather than wires, and wire labels show only where they add to the
card names. Card heights come from the template's `y` values. CAN 3 · ADAS was
dropped from the TATA BETA setup on request — off the schematic and the bus
list, still on the OBD pinout. CANoe was dropped from the schematic too (it
stays in the instrument list and on the Compatibility tab). Unlocked saved
configs re-sync to the template on open; an `adas_can` bus with a DBC attached
is kept (`_retiredBusIds`).

Raptor CAN channels (owner, 8 Dec 2026), drawn as solid tags at the Raptor via
`SchematicConnection.fromPort` / `toPort`: CAN 1 = vehicle CAN 1 · PT in, and
also the Raptor's output CAN to the GL2000; CAN 2 = HUF TMS_CAN; CAN 3 =
Display; CAN 4 = vehicle CAN 2 · Body. The Kvaser's channel is not yet known,
so it has no tag. The GL2000's inputs are deliberately not numbered (only its
"CAN 4 · VBOX" wire label).

## Supabase Edge Functions needed
- `send-report-email` — must accept: `recipientEmail`, `recipientName`, `ccEmails[]`, `subject`, `htmlBody`, `reportType`

## Do NOT commit
- `NATRAX Invoices/`, `NATRAX PO/` — sensitive billing docs
- `*.js` utility scripts in root (fix_*.js, check_*.js, etc.)
- `*.py` scripts
- `stitch_tracklog_design_system (4)/`
- `.bak` files

## Testing venues
`lib/services/track_venue_catalog.dart` declares the proving grounds; `VenueManager`
holds the active one (mirrors `ProjectManager`, deliberately separate from it — one
programme can run at more than one venue).

| Key | Venue | Tracks | Rates |
|---|---|---|---|
| `natrax` | NATRAX Proving Ground, Indore | T1–T13, from `track_rates` | loaded |
| `coastt` | CoASTT HPC, Coimbatore | CO-INT / CO-NAT / CO-HND / CO-EV | **pending** |
| `mspt` | Mahindra SUV Proving Track, Chennai | none yet | pending |

NATRAX is the default and the DB default on both `track_rates.venue` and
`engineer_sessions.venue` — every session predating the column ran there, and NOT NULL
DEFAULT beats nullable because NULL can't be told apart from "venue not known".

`track_rates.rate_pending` separates "rate is zero" from "rate is not known". CoASTT
seeds with rate 0 + `rate_pending = true`; manual entry then shows "— not recorded" and
warns that the session saves with zero cost. CoASTT specs come from
`CoASTT High Performance Centre - Coimbatore.pptx` (slides 6/7/9) — that deck contains
**no rate card**. MSPT has no document at all, so it has no layouts; don't invent them.

`track_code` is unique per venue, not globally (`track_rates_code_per_venue`), so
`getTrackRate()` takes an optional `venue` — an unscoped lookup would throw on
`maybeSingle()` the first time two venues shared a code.

Still hardcoded to NATRAX: `tracks_screen.dart` (`_provingGroundName`, `_provingGroundLogo`).
