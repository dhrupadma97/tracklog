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
- The bottom bar under 900 px (9 Dec 2026, the owner: "admin apk is very
  cluttered ... I dont want all options"):
  - **TrackLog Admin app (Android):** Projects, Approvals (writers only,
    amber count), Muster, Settings, and nothing else: no More
    (`_appBarBranches`). Other screens are reached only from the Projects
    page (a card opens the Analyser, the PO tile and fold open the PO
    Tracker). The old live session screen is no longer on the app's menu.
  - **Website in a narrow window:** Projects, Approvals, Muster, Analyser and
    More (`_webBarBranches`). More lists every other tab in
    `app_navigation.dart`'s `_tabs`, in order, with the same role rules.
  - Both open on Projects (splash and login). Goodyear SightLine is in the
    Projects header and the website's More sheet. `AppNavigation(web:)` and
    `loadRole` are test seams (`kIsWeb` is always false in a test).
- **The Admin app is light; the website stays dark** (9 Dec 2026, "make it
  light the admin app"). main.dart: `themeMode: kIsWeb ? dark : light`, with
  `adminLightTheme()` (lib/theme/admin_tone.dart, built on
  `AppTheme.lightTheme` with primary teal 006A72; `AppTheme.lightTheme`
  itself is unchanged because TrackLog Field builds on it).
  - A screen asks `context.isLight` and uses `context.tone(dark, light)` /
    `LightTone`. The dark value must be the exact old one, so the web is
    unchanged; this was checked pixel for pixel on Projects, the narrow bar,
    Settings, login and splash.
  - On light, text is ≥4.5:1, the web cyan 00F3FF is a fill only (accent text
    is `LightTone.teal`), `readableOnLight()` darkens a programme's colour,
    and the logo is the black `LightTone.logo`.
  - Light so far: Projects + dashboard_panels, the bar and frame
    (app_scaffold.dart), Settings, login, splash, and Muster and Approvals
    (their own palettes, by brightness). Every other page is still drawn
    dark, so `AppScaffold._lightPages` gives it the dark theme and wallpaper
    in the app (the Analyser, the PO Tracker). Add a page there once it reads
    well on light.
  - Still dark on light: the PIN pad (pin_pad.dart), the invoice
    scan-and-upload sheet, and the Projects page's dialogs (status, new
    project, spend detail). They draw their own dark panels, so they are
    readable.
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
| `hyundai bayon poc` | Hyundai Bayon PoC | Hyundai Bayon | Upcoming |
| `tata harrier ev poc` | Tata Harrier EV PoC | Harrier.ev QWD | Active |
| `tata sierra ev poc` | Tata Sierra EV PoC | Tata Sierra.ev QWD | Upcoming |

The Kia Sonet slot became the **Hyundai Bayon** on 8 Dec 2026, and the
**Tata Sierra.ev** (electric) was added the same day. Nothing had been logged
against the Sonet, so its key moved with its name (no alias); the seeded
`kia sonet poc` row in `project_status` is orphaned and never read. Both new
cards carry placeholder specs until the vehicles arrive, and Wikimedia Commons
photos (CC BY-SA 4.0) whose credit is printed on the card — the licence needs
it (`_ProjectMeta.imageCredit`).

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
screen and by both nav frames. `ProjectCatalog.builtIn` holds the five compiled
programmes; an app-added row with the same key is ignored. "Look up online"
(`VehicleLookupService`) reads Wikipedia's summary and infobox — a starting
point the user edits, not a source of record.

Empty/General `project_name` in DB → treated as Mahindra EV PoC.

The selection screen partitions this list by status rather than showing it
verbatim (`_partition`, re-run when a status is edited): running programmes
lead the rail, then **idle** ones, then paused, then upcoming, and completed
programmes sit behind their own COMPLETED tab. Their spend and sessions still
count towards the headline totals — Mahindra EV is most of both.

**Idle** (the owner, 9 Dec 2026: "not run more than 3 weeks consider that is
idle"): status Active, has run, and no session for more than 21 days
(`kIdleAfterDays`, `isIdleProgramme` in `dashboard_insights.dart` — one rule
for the cards and the timeline). It is not a stored status: nothing to edit,
and it clears itself once a session is logged. The card shows an
"IDLE · N DAYS" badge and LAST ACTIVE in amber; the timeline row reads
"Idle Nd" and its line stops at the last session instead of running to today;
the ACTIVE PoCs tile says "1 idle". Mahindra ICE (last run 15 Oct 2026) was
the first.

The Sierra.ev is **QWD** (dual motor; the owner, 9 Dec 2026). Battery and tyre
size are still placeholders.

The Kia Sonet's confirmed 215/60 R16 does NOT carry over to the Bayon: the
Bayon's tyre size, engine and output are unconfirmed placeholders. Photos that
carry their own scenery use `imageHasBackdrop: true`.

## Projects dashboard (8 Dec 2026)
Restyled (glass cards, taller photos, six KPI tiles) and three additions, all
computed in `lib/services/dashboard_insights.dart` (pure, tested by
`test/dashboard_insights_test.dart`; layout by `test/dashboard_panels_test.dart`)
and drawn by `dashboard_panels.dart`:
- **Spend trend per card** — six months from `SpendRow.byMonth`, filled by the
  same lines as the kind totals, so months + `unsplit` == `total` (EV's pinned
  accessories 2,15,219 and its 40,000 workshop extra have no month). Live
  programmes caption the last COMPLETE month vs the one before, plus "so far";
  a closed one ends at its last month with ≥5% of its peak (EV has stray
  ₹1,150 lines in Sep/Oct and 4 man-days in Nov 2026) and captions its peak.
- **Programme timeline** — one row per programme, a block per month with
  sessions (first to last worked day), a thin line across quiet months, live
  rows running to today. Sessions are counted exactly as the card's SESSIONS
  (MISC days included) so the two never disagree. The axis reaches back at
  most 11 months before the current one (`monthsBack`), so it never fills up;
  the count sits under the name, and the end date only after the line where
  it fits — never moved back over today's marks.
- **NATRAX PO budget** — open track & workshop POs, value minus invoices, the
  PO Tracker's own rule (`PoBudget.isClosedStatus` / `groupOf` are shared with
  it), and the tracker's "left" figure shown as is. Plus "logged, not billed
  yet" = `natraxByMonth` for every month NO track-PO invoice covers (a set,
  not "after the last billed month", so a month invoiced late still counts),
  named on screen ("Nov–Dec 2026"), and a run-out date at the average NATRAX
  spend of the last three complete months. The muster's workshop days inside
  it are said separately as worst case (`workshopAccrualByMonth`), per the
  billing rule. Invoices are not split by programme in the records, so a
  month with one of several bills recorded reads as billed. Shown only when
  the spend breakdown loaded.
- **Next PO** (9 Dec 2026, asked for by the owner) — `PoForecast` in the same
  file: running work for 6 months at the budget's burn rate, plus one vehicle
  campaign (`kVehicleCampaign` = ₹24,91,800, the owner's own PO sizing basis:
  PO 8242390552 line for line) per programme still Upcoming, less what is
  free; asked rounded up to the next ₹5 lakh. Raise-by = run-out at today's
  rate less 3 weeks (the owner, 9 Dec 2026: a PO "will take minimum 2-3
  weeks"), now if already short. Each open PO's balance is listed under
  "Left on open POs" (`PoBudget.openPoBalances`) and in the copied working.
  **No PO expiry/validity dates** (the owner, 10 Dec 2026): these POs have
  no end date; the SAP "Delivery Date" (`po_trackers.delivery_date`) is NOT
  an expiry, only a date to check. "so dont add validity dates": a PO
  expiry tile/panel was built and removed the same day; don't bring it back
  unasked (kept as build/po-validity-feature.patch, not committed).
  "Copy" puts the working on the clipboard for a PO request email
  (`nextPoRequestText`); the PO tile names the next PO once one is needed.
- `SpendBreakdownService.load()` calls `then` on the dynamic `_db`: give it its
  type argument. Untyped it returns `Future<dynamic>`, which a typed list
  rejects at run time — hidden by release dart2js (-O4 drops the check), fatal
  in debug and the VM. Build with `-O1` to see such checks in a release build.
- **Cards and motion** (9 Dec 2026, the owner found the cards too big and
  asked for "more animated styling … not disturbing the current information"):
  cards 384 → 320 px (photo 170 → 120), four to a row from 1180 px. Motion
  only adds, never hides or moves a figure for good: sections and cards rise
  in one after another (`EntranceReveal`), figures count up to the exact text
  they showed before (`CountUp`), the timeline sweeps in, sparklines draw,
  the PO meter fills, cards lift on hover, and only a running programme's
  dot pulses (`PulseDot`, the one repeating animation, in a RepaintBoundary).
  All of it is instant under the system's reduced-motion setting. Widget
  tests must not `pumpAndSettle` while a `PulseDot` is pulsing — it never
  settles. Headless screenshots catch counters mid-count at random; that is
  the capture, not the app.
- **On a phone** (9 Dec 2026; page narrower than `_kPhoneWidth` = 600 px,
  which a window of 900 px or more never gives): the header scrolls with the
  page (brand, then LIVE count and POWERED BY Goodyear SightLine), the
  headline tiles go two to a row, the rail tabs wrap, the rail shows one card
  that a swipe settles on (`_CardSnapPhysics`, no arrows), and the timeline
  puts each name above its own full-width row below 480 px of panel
  (`ProgrammeTimelinePanel._stackBelow`), an end date that does not fit after
  its line going beside the name. Layout only: no figure moved. The desktop
  page was compared pixel for pixel before and after at 680–1700 px: no
  difference. The page's reads go through `ProjectsPageReads`, so
  `test/projects_phone_layout_test.dart` lays the real page out with sample
  rows; `test/phone_menu_test.dart` covers the bar and More.
  - **In the light Admin app, the phone page is folded.** The timeline, the
    NATRAX PO budget and the Next PO are each a `FoldPanel`: one tappable
    line with the main figure in words, worded as the tiles word it, which
    opens in place. Examples: "2 active · 2 upcoming · 1 closed", "₹50.8L
    free to book", "₹55.0L by ~4 May 2027". Inside the folds are the panels'
    `bare:` forms plus `NextPoPanel`.
  - The website, at any width, keeps the full panels.
  - Tests: `test/app_frame_light_test.dart` covers the frame.
Performance: the page's reads run in parallel (and `SpendBreakdownService.load`'s
muster reads), the background is static (it was three blurred circles redrawn
every frame), cards have no BackdropFilter, and rail scrolling rebuilds only the
arrows and dots.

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

## Field apps: TrackLog Field + TrackLog Admin (9 Dec 2026)
Two Android apps from this codebase (`android/app/build.gradle.kts` flavors,
installable side by side): **field** = `lib/main_field.dart`, the main
technician's app; **admin** = `lib/main.dart`, the full app with Approvals.
- The technician logs a day: attendance (names, in/out; usually 1–2 people,
  head count = people ticked), Bisleri jars (S16), EV charging kWh (S10),
  dead weight (MOICARS block = muster kind `deadweight` ₹450/day, or NATRAX
  S11 per ton — two different things, flagged if both on one day), rims
  rental (a record, never a cost), workshop bay, other NATRAX services,
  other records. **No money is shown in the field app**; English and Hindi.
  Entries wait on the phone (outbox) until there is signal.
- Nothing he sends touches the records. It waits in `field_submissions`
  until a writer approves it (Approvals tab, web + admin app).
  `FieldMergePlan` (`lib/services/field_submission.dart`, tested) turns it
  into exactly the rows the web app writes; `approve_field_submission()`
  (migration `20261209120000_field_apps.sql`) writes them in ONE
  transaction (dry run available) and marks it approved. Muster rows upsert
  on (muster_date, po_number, kind) and the plan says "replaces N".
- New accounts ask for access (`field_users`); the owner approves them.
- Owner's rework (9 Dec 2026):
  - Text is drawn at 0.75× (`kFieldTextScale`; 0.85 first, still too big), and the phone's own text size counts up to 1.1×.
  - Every date bar opens a calendar.
  - **Kuldeep** is the main technician (`kMainTechnician`, or the roster's spelling via `mainTechnicianIn`). He is filled in at sign-in, listed first, and ticked on a new day, so head count 1 is the default. He is not ticked if the day is already sent.
  - A **Week** tab (`field_week.dart`, pure logic in `field_week_plan.dart`) sends Mon–Sun at once: head count 1 a day, Sunday off. Tap a name to add a 2nd or 3rd person. Send asks "Was anyone else there?" first.
    - A waiting day on the same programme is corrected, keeping its id, other lines and times.
    - Approved days, and days sent under another programme, are shown but never changed.
- **Trial vs production:** `FIELD_TRIAL` in `.github/workflows/android.yml`.
  - `'true'` (the owner's trial): every field entry carries `payload.trial`. Approving it runs the dry run, then only marks the entry approved, so nothing reaches the muster, sessions or attendance (`FieldSubmissionService._approveTrial`). The APK is `TrackLog-Field-TRIAL.apk` and is never published.
  - **Production since v1.72.0 (9 Dec 2026, the owner's "ok"): `'false'`.** The trial rows are deleted with `DELETE FROM field_submissions WHERE payload->>'trial' = 'true';` (the owner runs it). An entry still carrying `payload.trial` is handled as a trial whatever the build.
- The rate card is `lib/services/natrax_service_catalog.dart`;
  `test/field_submission_test.dart` fails if it drifts from Manual Entry's.
- App icons (9 Dec 2026): the Goodyear Wingfoot, lifted from
  `assets/images/goodyear_sightline_logo.png` (its shapes between the D and
  the Y), as adaptive icons: Admin = yellow on Goodyear blue #00489B in
  `main/res`, Field = blue on yellow #FFD100 in `field/res`.
- APKs are built by `.github/workflows/android.yml` (no Android SDK on the
  owner's PC) and published to the `android-latest` release only when
  signed with the release key (secrets `ANDROID_KEYSTORE_BASE64`,
  `ANDROID_KEYSTORE_PASSWORD`; the key lives in
  `%LOCALAPPDATA%\TrackLog\android-signing`, never in the repo).

## Cancelled POs and "Waiting for PO" (10 Dec 2026)

The owner cancelled MOICARS manpower PO 8242443273 ("cancel the running
manpower PO moi cars - and put comments"; "dont book the days consider as a
pending and waiting for PO"). Data change: `supabase/migrations/
20261210120000_cancel_moicars_8242443273.sql`, to apply only once v1.73.0 is
live on the website AND the phone apps (older versions ignore po_status when
picking the next manpower PO).
- **"Cancelled" status** (`cancelled`) in the PO Tracker's status lists.
  `isClosedPoStatus` (muster_service.dart) is the one check for closed
  (used / closed / exhausted / cancelled); `PoBudget.isClosedStatus` and the
  manager report use it. A cancelled PO card says "Cancelled: nothing more is
  booked on it", not "Used up".
- **`nextManpowerPo` skips closed POs** (`ManpowerPosition.status`, read in
  `positions()`); before, it ignored status entirely.
  `activeManpowerPos()` drops closed and cancelled, and appends
  `MusterService.waitingPoRow`.
- **`kWaitingForPo` = 'WAITING-FOR-PO'**: the stand-in a manpower or dead
  weight day books on when no manpower PO has days left
  (manpower_muster.po_number is NOT NULL; the row key still dedupes). It
  matches no po_trackers row, so no position counts it; spend prices it at
  the latest manpower PO's day rate (`waitingDayRate`, ₹1,800). The Muster
  defaults to it, offers "rest waiting for PO" when a PO runs out, and shows
  a "N man-days waiting for a PO" card with "Move onto PO X"
  (`MusterService.moveDays`, which leaves a date the target already has).
  Phone approvals book on it with a warning instead of refusing.
  `musterPoLabel` says "Waiting for PO" wherever a PO is named.
- The PO Tracker's old "PO Documents & Attachments" card is gone (fixed demo
  entries; opening failed on the website: getTemporaryDirectory has no web
  version). `assets/documents/` is no longer bundled; the files stay for
  `natrax_invoice_parser_test.dart`.

## Approvals details, look, and updates by themselves (11 Dec 2026, v1.75.0)
The owner, after approving Kuldeep's phone: "why he sent approval and its
description for what - it should be there"; "make the screen more beautiful
and easy to use"; "even after rejecting or approval im not getting any update
on the app"; "why im not getting any push notification".
- **A phone's request says what it is for**: asked date and time, chips for
  what it would send (`kAccessAsks`), and what approving means
  (`kAccessNote`). Once decided it is in **Decided** too
  (`_DecidedAccessRow`, from `field_users.decided_at/by`, last 30 days).
  Technicians shows who approved and when (`fieldUserDecision`) and what
  each phone has sent (`fieldActivityText`, from
  `FieldSubmissionService.fieldActivity()`: days sent, waiting, items).
- Look: avatars, status chips, icon lines (`apAvatar`, `apInfoLine`), a soft
  card shadow on light only (`apCard`; the website's dark is unchanged),
  "All caught up" when nothing waits, Block as a quiet text button.
- **Updates by themselves, no server:** Approvals reads again every 30 s
  and on return to the app. Cards are keyed by content (`_cardKey`), so a
  card being worked on keeps its ticks; a corrected entry gets a new card.
  The Admin app runs the notification check every minute while open and
  on every return (`ApprovalsWatch._startForeground`, only after WorkManager
  registered, so never in tests), plus the 15-min background check. The
  Field app's waiting/blocked page checks every 10 s and moves on with
  "Approved!"; its home reads every 30 s and shows a banner for days
  decided since the last look, also across restarts
  (`fieldNewsSince`, prefs key `tracklog_field_known_status_v1`). The Field
  app still never runs in the background (its manifest).
- **Real push with the app shut needs Firebase Cloud Messaging**: the owner's
  Firebase console (google-services.json for both package names), a
  service account as a Supabase secret, an Edge Function and a database
  webhook. Not set up; no Firebase/Supabase CLI on this PC.

## Item register: tyres, vehicles, tools in / out (10 Dec 2026)
The owner: "since its a tire company we get tire entries so many … vehicle
entries … whatever the new items we are receiving we need to log … remarks if
possible pic". Their answers:
- Technician (Field app, **Items** tab): tyres, vehicles, tools. The owner
  (Admin app **Items** tab, website Items under More) logs those plus
  **Other**, which takes any name.
- **No approval**: a save goes straight into `item_register`. A technician
  can delete their own entry for 24 h (RLS); the owner can delete anything.
- Tyres are logged **per lot**: size, brand/pattern, spec/test code, quantity,
  and optional serial/DOT numbers (a mismatch with the quantity is warned,
  not blocked).
- **In and Out** both. "On site" = In − Out per item (`onSite()` in
  `lib/services/item_register.dart`). Items are matched however they were
  typed (235/55R19 = 235/55 R19; MH 12 AB = MH12AB). A vehicle always counts
  as one. Out with no In is flagged.
- Photos (up to 6) go in the private `item-photos` bucket at
  `yyyy-mm/client_id/n.ext`, scaled to 1600 px. They are shown through
  1-hour signed links. Camera via `image_picker` (Android); a file picker on
  the web.
- No prices anywhere. Migration `20261210150000_item_register.sql` (the owner
  runs it in the SQL editor). Until it runs, the screens say the register is
  not set up.
- This overrides "no photos" from the 9 Dec field-app brief.

## Instruments → Schematic (8 Dec 2026; reviewer's rework 9 Dec 2026)
Reads left → right: Vehicle → Vehicle Buses → Sensors → Loggers & ECU →
Display & Power. Wiring geometry lives in `schematic_router.dart` (pure
dart:ui, tested by `test/schematic_router_test.dart`): each wire has its own
port and lane, a feed into both loggers (PT CAN, Body CAN and the HUF's
TMS_CAN — HUF goes to the Raptor and the GL2000) is one wire with a ● split,
a crossing is a break in the line, and wire labels show only where they add
to the card names. Card heights come from the template's `y` values. CAN 3 ·
ADAS, CANoe, the Kvaser and the IMU are off the schematic (they stay on the
OBD pinout / in the instrument list). Unlocked saved configs re-sync to the
template on open, bus names included; an `adas_can` bus with a DBC attached
is kept (`_retiredBusIds`).

A reviewer's notes (9 Dec 2026), all done:
- The vehicle side reads **PT CAN / Body CAN**, never CAN 1 / CAN 2 (cards,
  bus list, legend).
- **Channels inside the box** (`PortBlock`): a card whose wires name a
  channel (`SchematicConnection.fromPort` / `toPort`) lists them as rows,
  power last, and each wire ends on the border at its row. Raptor (owner,
  8 Dec 2026): CAN 1 = PT CAN in + its output CAN, CAN 2 = TMS_CAN, CAN 3 =
  Display, CAN 4 = Body CAN. **GL2000: CAN 1 = PT CAN, CAN 2 = Body CAN,
  CAN 3 = TMS_CAN, CAN 4 = VBOX (confirmed by the owner, 9 Dec 2026).**
  The Display and the VBOX are moved level with their row (`layoutSchematic`
  with `connections:`), so those wires are straight.
- **Power is wires** (the owner, 9 Dec 2026: "a common power distributor
  12V from car except vbox. vbox has seperate battery"): Car 12 V → the
  distribution box (top right) → the HUF (one straight line over the
  Raptor), the Display (below it) and the Raptor's and GL2000's "12 V in"
  rows; the VBOX has its own battery (`vbox_power`, under it).
- **One 120 Ω per CAN line, at the end it starts from** (the owner, 9 Dec
  2026 "starting from vehicle OBD"; 10 Dec 2026 "only one side 120 ohms is
  enough"), as a chip (`Termination`): the OBD's two pin rows (7/15 PT CAN,
  8/9 Body CAN), the HUF (TMS_CAN, even though it splits), Raptor CAN 3
  (Display CAN), Raptor CAN 1 (Output · CAN 1) and the VBOX. None on the
  GL2000 or the Display (far ends). A bus card is the bus itself: none.
  The flashing note says ~120 Ω across CAN H/L to match (one terminator).
- **Before flashing the Raptor**: three points in a box at the foot of the
  two left columns (`schematicNotesRect`), kept clear of cards and wires.
- Crossings: 5 — one per pair of feeds into both loggers, one more because
  the Raptor takes TMS_CAN above Body CAN and the GL2000 below it, and the
  loggers' power crossing the Raptor → Display line. Labels keep clear of
  other wires. Minimum canvas 1000 × 520.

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
