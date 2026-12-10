import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/app_export.dart';
import '../../services/day_note_service.dart';
import '../../services/engineer_auth_service.dart';
import '../../services/invoice_service.dart';
import '../../services/muster_service.dart';
import '../../services/project_catalog.dart';
import '../../services/project_manager.dart';
import '../../services/session_status.dart';
import '../../services/supabase_service.dart';
import '../../routes/app_routes.dart';
import '../session_history_screen/dashboard_panels.dart' show EntranceReveal;
import 'muster_calendar.dart';
import 'muster_fill.dart';
import 'muster_fill_dialog.dart';
import 'muster_month.dart';
import 'muster_month_strip.dart';
import 'muster_palette.dart';
import 'muster_prefs.dart';

/// Daily manpower muster — headcount per day against a manpower PO.
///
/// Contract manpower bills in man-days, so the headcount recorded here is what
/// draws the PO down. Kept as an interim register until a permanent technician
/// is in place.
class MusterScreen extends StatelessWidget {
  const MusterScreen({super.key, this.debugWritable = false});

  /// Tests only: open as a writer without reading the profile from the
  /// database (test/muster_entry_sheet_test.dart).
  @visibleForTesting
  final bool debugWritable;

  // The light-theme fix sits above the screen's state, so the sheets and
  // dialogs it opens (from the state's own context) get it too.
  @override
  Widget build(BuildContext context) =>
      musterTheme(context, _MusterScreenBody(debugWritable: debugWritable));
}

class _MusterScreenBody extends StatefulWidget {
  final bool debugWritable;
  const _MusterScreenBody({this.debugWritable = false});

  @override
  State<_MusterScreenBody> createState() => _MusterScreenState();
}

class _MusterScreenState extends State<_MusterScreenBody> {
  /// Only the first read swaps the page for a spinner. Every later one —
  /// after a save, or a day marked on another screen — refreshes in place
  /// behind a thin bar, so the page keeps its scroll position. A save used to
  /// blank the whole register and jump back to the top.
  bool _loading = true;
  bool _loaded = false;
  bool _refreshing = false;
  bool _readOnly = true;
  String? _error;
  final _scroll = ScrollController();

  /// A reload asked for while one is running is run once, afterwards:
  /// a fill writes manpower and workshop in two saves, each of which
  /// announces itself.
  Future<void>? _inFlight;
  bool _reloadQueued = false;
  bool _sessionsQueued = false;

  /// Billable track sessions since 1 Aug 2026, for "Fill from sessions".
  /// Null until read; [_sessionsError] says why when the read failed.
  List<SessionDay>? _sessionDays;
  String? _sessionsError;
  List<DayNote> _dayNotes = const [];
  bool _fillOpening = false;

  /// Months the user has opened or closed. Null until the first toggle; the
  /// default is the current month and the newest one open, older ones shut.
  Set<String>? _expanded;

  /// Remembered on this machine between visits (SharedPreferences).
  int? _lastHeadCount;
  String? _lastProject;

  List<MusterDay> _days = [];

  /// "Other" daily entries, from public.muster_entries — the office, the
  /// conference hall, food coupons. Kept apart from [_days] because nothing
  /// that counts man-days or workshop days may ever see them.
  List<MusterDay> _entries = [];

  /// Both, newest first: what the register shows.
  List<MusterDay> get _all =>
      [..._days, ..._entries]..sort((a, b) => b.date.compareTo(a.date));

  List<ManpowerPosition> _positions = [];
  List<Map<String, dynamic>> _pos = [];
  // Workshop is billed on the NATRAX track PO, a different pool from the
  // MOICARS manpower POs, so the sheet offers a different list per kind.
  List<Map<String, dynamic>> _workshopPos = [];
  List<WorkshopPosition> _workshopPositions = [];

  /// Which kinds the register is showing. Null means both, which is the point
  /// of the view — manpower and workshop in one chronology. The filter narrows
  /// it for a question about one of them, it does not define the default.
  MusterKind? _kindFilter;

  // One palette for the screen and its panels (muster_palette.dart).
  MusterColours get _mc => MusterColours.of(context);
  Color get _teal => _mc.teal;
  Color get _amber => _mc.amber;
  Color get _red => _mc.red;
  Color get _green => _mc.green;
  Color get _muted => _mc.muted;
  Color get _deadColour => _mc.dead;
  Color get _otherColour => _mc.other;

  final _inr = NumberFormat.currency(
      locale: 'en_IN', symbol: '₹ ', decimalDigits: 0);

  @override
  void initState() {
    super.initState();
    if (widget.debugWritable) _readOnly = false;
    // A day recorded anywhere — this screen, or any future caller of the
    // service — reloads the register and the PO positions that hang off it,
    // so what is on screen is never behind what is in the table.
    MusterService.instance.addListener(_onMusterChanged);
    _load(withSessions: true);
    _loadPrefs();
  }

  @override
  void dispose() {
    MusterService.instance.removeListener(_onMusterChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _onMusterChanged() {
    if (mounted) _load();
  }

  Future<void> _loadPrefs() async {
    final heads = await MusterPrefs.headCount();
    final project = await MusterPrefs.project();
    if (!mounted) return;
    setState(() {
      _lastHeadCount = heads;
      _lastProject = project;
    });
  }

  /// The remembered programme, while it is still one the picker offers.
  String? get _rememberedProject {
    final p = _lastProject;
    return p != null && ProjectCatalog.displayNames.contains(p) ? p : null;
  }

  void _rememberDefaults({int? headCount, String? project}) {
    if (headCount != null && headCount >= 1) _lastHeadCount = headCount;
    if ((project ?? '').trim().isNotEmpty) _lastProject = project!.trim();
    MusterPrefs.remember(headCount: headCount, project: project);
  }

  /// Reloads the register. [withSessions] also re-reads the track sessions
  /// and day notes behind "Fill from sessions"; a muster write does not
  /// change those, so the reload a save triggers leaves them alone.
  Future<void> _load({bool withSessions = false}) {
    if (_inFlight != null) {
      _reloadQueued = true;
      _sessionsQueued |= withSessions;
      return _inFlight!;
    }
    final run = _read(withSessions: withSessions);
    _inFlight = run;
    return run.whenComplete(() {
      _inFlight = null;
      if (_reloadQueued && mounted) {
        final again = _sessionsQueued;
        _reloadQueued = false;
        _sessionsQueued = false;
        _load(withSessions: again);
      }
    });
  }

  Future<void> _read({required bool withSessions}) async {
    setState(() {
      if (_loaded) {
        _refreshing = true;
      } else {
        _loading = true;
        _error = null;
      }
    });
    try {
      // The reads do not depend on one another, so they go out together —
      // they used to run one after another. Only the two position reads need
      // the invoice totals, so they start as soon as those arrive.
      final invoices = _invoicedByPo();
      final register = Future.wait<Object?>([
        EngineerAuthService.instance.getCurrentProfile(),
        MusterService.instance.list(),
        MusterService.instance.listEntries(),
        MusterService.instance.activeManpowerPos(),
        MusterService.instance.workshopPos(),
      ], eagerError: true);
      final positions = invoices.then((inv) => Future.wait<Object?>([
            MusterService.instance.positions(invoicedExclGstByPo: inv),
            MusterService.instance.workshopPositions(invoicedExclGstByPo: inv),
          ], eagerError: true));
      final fill = withSessions ? _readFillInputs() : Future<_FillInputs?>.value(null);
      final got = await Future.wait<Object?>([register, positions, fill], eagerError: true);
      final r = got[0] as List<Object?>;
      final p = got[1] as List<Object?>;
      final f = got[2] as _FillInputs?;

      if (!mounted) return;
      setState(() {
        _readOnly = (r[0] as EngineerProfile?)?.isReadOnly ?? true;
        _days = r[1] as List<MusterDay>;
        _entries = r[2] as List<MusterDay>;
        _pos = r[3] as List<Map<String, dynamic>>;
        _workshopPos = r[4] as List<Map<String, dynamic>>;
        _positions = p[0] as List<ManpowerPosition>;
        _workshopPositions = p[1] as List<WorkshopPosition>;
        if (f != null) {
          _sessionDays = f.sessions ?? _sessionDays;
          _sessionsError = f.error;
          _dayNotes = f.notes;
        }
        _loading = false;
        _refreshing = false;
        _loaded = true;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      final firstTime = !_loaded;
      setState(() {
        _loading = false;
        _refreshing = false;
        // A failed refresh keeps what is on screen rather than blanking it.
        if (firstTime) _error = e.toString();
      });
      if (!firstTime) _snack("Couldn't refresh the muster: $e", error: true);
    }
  }

  /// Invoiced-per-PO, read here and handed to the service, so the muster
  /// and the PO tracker cannot disagree about what has been billed.
  Future<Map<String, double>> _invoicedByPo() async {
    final out = <String, double>{};
    try {
      for (final i in await InvoiceService.instance.list()) {
        final po = (i.poNumber ?? '').trim();
        if (po.isEmpty) continue;
        out[po] = (out[po] ?? 0) + i.amountExclGst;
      }
    } catch (_) {
      // An unreadable invoice list must not take the muster down with it.
    }
    return out;
  }

  /// The sessions and day notes "Fill from sessions" works from. Never
  /// throws: a failed read is carried as [_FillInputs.error] so the muster
  /// itself still loads.
  Future<_FillInputs> _readFillInputs() async {
    final notes = DayNoteService.instance.byDay(); // empty, not thrown, on failure
    try {
      final sessions = await _readSessionDays();
      return _FillInputs(sessions: sessions, notes: (await notes).values.toList());
    } catch (e) {
      return _FillInputs(error: e.toString(), notes: (await notes).values.toList());
    }
  }

  /// Billable track sessions from 1 Aug 2026, five columns only, paged.
  ///
  /// A read, not a write — the screen writes only through MusterService.
  /// Status is filtered here and again in [SessionDay.isBillableTrackDay],
  /// which also drops MISC containers and other venues.
  Future<List<SessionDay>> _readSessionDays() async {
    final client = SupabaseService.instance.client;
    final from = fillDayKey(MusterService.kCurrentTrackPoFrom);
    const page = 1000;
    final out = <SessionDay>[];
    for (var i = 0;; i += page) {
      final rows = await client
          .from('engineer_sessions')
          .select(SessionDay.columns)
          .gte('started_at', from)
          .inFilter('session_status', kBillableSessionStatuses)
          .order('started_at', ascending: false)
          .order('id', ascending: false)
          .range(i, i + page - 1);
      final batch = (rows as List).cast<Map<String, dynamic>>();
      for (final r in batch) {
        final s = SessionDay.fromRow(r);
        if (s != null) out.add(s);
      }
      if (batch.length < page) break;
    }
    return out;
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg,
          style: GoogleFonts.spaceGrotesk(
              color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
      backgroundColor: error ? _mc.errorFill : _mc.okFill,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.all(16),
    ));
  }

  String get _defaultPo => _defaultPoFor(MusterKind.manpower);

  List<Map<String, dynamic>> _posFor(MusterKind kind) =>
      kind == MusterKind.workshop ? _workshopPos : _pos;

  String _defaultPoFor(MusterKind kind) {
    final list = _posFor(kind);
    if (list.isEmpty) return '';
    if (kind == MusterKind.manpower) {
      // Roll onto the next PO once the one in use is out of days, rather than
      // defaulting to whichever active PO happens to come first. Booking past
      // a PO's contracted days is an overrun with no budget behind it.
      final next = MusterService.instance.nextManpowerPo(_positions);
      if (next != null && next.isNotEmpty) {
        final stillOffered = list.any(
            (p) => (p['po_number'] as String? ?? '').trim() == next);
        if (stillOffered) return next;
      }
      // The positions are read, and no PO has days left (or all are closed
      // or cancelled): the day waits for a PO rather than overrunning a
      // full one (the owner, 10 Dec 2026).
      if (_positions.isNotEmpty && next == null) return kWaitingForPo;
    }
    final active = list.firstWhere(
      (p) => (p['po_status'] as String? ?? '') == 'active',
      orElse: () => list.first,
    );
    return (active['po_number'] as String? ?? '').trim();
  }

  /// The position for a PO number, when it is a manpower one.
  ManpowerPosition? _positionFor(String po) {
    for (final p in _positions) {
      if (p.poNumber == po) return p;
    }
    return null;
  }

  // ─── Fill from sessions ────────────────────────────────────────────────────

  /// One scan per programme that ran on the track, from the muster's start.
  /// Null while the sessions have not been read.
  Map<String, FillScan>? get _fillScans {
    final sessions = _sessionDays;
    if (sessions == null) return null;
    final from = fillWindowStart(_days);
    return {
      for (final p in fillProgrammes(sessions))
        p: findUnmusteredDays(
          programme: p,
          sessions: sessions,
          muster: _days,
          notes: _dayNotes,
          from: from,
          today: _today,
        ),
    };
  }

  Future<void> _openFill() async {
    if (_fillOpening) return;
    setState(() => _fillOpening = true);
    // Re-read the sessions first: this screen stays alive while another tab
    // logs a session, and a day logged since must be on the list.
    final fresh = await _readFillInputs();
    if (!mounted) return;
    setState(() {
      _fillOpening = false;
      _sessionDays = fresh.sessions ?? _sessionDays;
      _sessionsError = fresh.error;
      _dayNotes = fresh.notes;
    });
    final scans = _fillScans ?? const <String, FillScan>{};
    DateTime? start(Map<String, dynamic> p) =>
        DateTime.tryParse((p['valid_from'] ?? '').toString());
    List<FillPoOption> options(List<Map<String, dynamic>> list) => [
          for (final p in list)
            if ((p['po_number'] as String? ?? '').trim().isNotEmpty)
              FillPoOption(
                number: (p['po_number'] as String).trim(),
                status: p['po_status'] as String? ?? '',
                validFrom: start(p),
              ),
        ];

    final req = await showDialog<FillRequest>(
      context: context,
      builder: (_) => FillFromSessionsDialog(
        scans: scans,
        from: fillWindowStart(_days),
        initialProgramme: _rememberedProject ?? ProjectManager.instance.activeProject,
        initialHeadCount: _lastHeadCount ?? 1,
        manpowerPos: options(_pos),
        defaultManpowerPo: _defaultPoFor(MusterKind.manpower),
        workshopPos: options(_workshopPos),
        defaultWorkshopPo: _defaultPoFor(MusterKind.workshop),
        manpowerPoStanding: (po) {
          if (po == kWaitingForPo) {
            return 'No manpower PO has days left: these days wait for the next PO.';
          }
          final p = _positionFor(po);
          if (p == null || !p.isComplete) return 'Days not set on PO $po yet.';
          final left = p.daysLeft;
          return left <= 0
              ? 'PO $po has no days left.'
              : '${left.toStringAsFixed(0)} of ${p.daysContracted.toStringAsFixed(0)} '
                  'days left on PO $po.';
        },
        manpowerDaysLeft: (po) {
          final p = _positionFor(po);
          return p == null || !p.isComplete ? null : p.daysLeft;
        },
        loadError: _sessionsError,
      ),
    );
    if (req == null || !mounted) return;
    await _bookFill(req);
  }

  /// Books a confirmed fill, through the same save the manual form uses.
  ///
  /// Manpower first goes through the manual booking's PO check: if the days
  /// run past the PO's last day the user is asked, exactly as when marking a
  /// stretch by hand, and cancelling there books nothing at all.
  Future<void> _bookFill(FillRequest req) async {
    // Checked again against the register as it is now, not as it was when
    // the dialog opened: one row per day, PO and kind, so a day somebody
    // booked in the meantime must be skipped, not overwritten.
    final takenM = {
      for (final d in _days)
        if (d.kind == MusterKind.manpower) d.dateKey,
    };
    final takenW = {
      for (final d in _days)
        if (d.kind == MusterKind.workshop) d.dateKey,
    };
    final mDays = req.plan.manpowerDays.where((k) => !takenM.contains(k)).toList();
    final wDays = req.plan.workshopDays.where((k) => !takenW.contains(k)).toList();
    final skipped = req.plan.manpowerDays.length + req.plan.workshopDays.length -
        mDays.length - wDays.length;
    final plan = FillPlan(manpowerDays: mDays, workshopDays: wDays);
    if (plan.isEmpty) {
      _snack('Nothing booked — those days are already on the muster.');
      return;
    }
    var manpower = const <(String, Set<String>)>[];
    if (plan.manpowerDays.isNotEmpty) {
      final split = await _planRollover(
          req.manpowerPo, plan.manpowerDays.toSet(), req.headCount);
      if (split == null) {
        _snack('Nothing booked.');
        return;
      }
      manpower = split;
    }
    _rememberDefaults(headCount: req.headCount, project: req.programme);

    String days(int n, String what) => '$n $what${n == 1 ? '' : 's'}';
    final done = <String>[];
    try {
      for (final (po, set) in manpower) {
        if (set.isEmpty) continue;
        final sorted = set.toList()..sort();
        final n = await MusterService.instance.saveRange(
          from: DateTime.parse(sorted.first),
          to: DateTime.parse(sorted.last),
          headCount: req.headCount,
          poNumber: po,
          projectName: req.programme,
          kind: MusterKind.manpower,
          onlyDays: set,
        );
        done.add('${days(n * req.headCount, 'man-day')} on PO $po');
      }
      if (plan.workshopDays.isNotEmpty) {
        final set = plan.workshopDays.toSet();
        final n = await MusterService.instance.saveRange(
          from: DateTime.parse(plan.workshopDays.first),
          to: DateTime.parse(plan.workshopDays.last),
          headCount: 0,
          poNumber: req.workshopPo,
          projectName: req.programme,
          kind: MusterKind.workshop,
          onlyDays: set,
        );
        done.add('${days(n, 'workshop day')} on PO ${req.workshopPo}');
      }
      _snack(done.isEmpty
          ? 'Nothing booked.'
          : 'Booked for ${req.programme}: ${done.join(' and ')}'
              '${skipped > 0 ? ' ($skipped already on the muster, left as they were)' : ''}');
    } catch (e) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _mc.panel,
          title: Text('Not saved',
              style: GoogleFonts.spaceGrotesk(
                  color: _red, fontSize: 16, fontWeight: FontWeight.w800)),
          content: Text(
              '${done.isEmpty ? 'Nothing was booked.' : 'Booked ${done.join(' and ')}, then it stopped.'}\n\n'
              'The database said: $e',
              style: GoogleFonts.spaceGrotesk(
                  color: _mc.textSoft, fontSize: 12.5, height: 1.5)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('OK', style: GoogleFonts.spaceGrotesk(color: _teal))),
          ],
        ),
      );
    }
  }

  // ─── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _mc.field,
      // Shown even with no manpower PO loaded: an "other" entry needs none.
      // Lifted clear of the app's floating bottom bar, which the frame
      // reports as bottom padding (extendBody); it covered the button on a
      // phone (9 Dec 2026). Zero on a wide window, which has no bar.
      floatingActionButton: _readOnly
          ? null
          : Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
              child: FloatingActionButton.extended(
                onPressed: () => _entrySheet(),
                backgroundColor: _teal,
                icon: const Icon(Icons.how_to_reg, color: Colors.white, size: 18),
                label: Text('Mark a day',
                    style: GoogleFonts.spaceGrotesk(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13)),
              ),
            ),
      body: Stack(children: [
        Positioned.fill(
          child: Image.asset(
            'assets/images/GYRacing_DesktopTeamsWallpaper_5-1779284234231.png',
            fit: BoxFit.cover,
          ),
        ),
        Positioned.fill(
            child: Container(color: _mc.field.withAlpha(_mc.isDark ? 215 : 242))),
        SafeArea(
          // Only the very first read shows a spinner. After that the page
          // stays put while it refreshes, at the same scroll position.
          child: _loading && !_loaded
              ? Center(child: CircularProgressIndicator(color: _teal))
              : _error != null && !_loaded
                  ? _errorView()
                  : RefreshIndicator(
                      onRefresh: () => _load(withSessions: true),
                      color: _teal,
                      backgroundColor: _mc.panel,
                      child: _page(),
                    ),
        ),
        if (_refreshing)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: LinearProgressIndicator(
                  minHeight: 2, color: _teal, backgroundColor: Colors.transparent),
            ),
          ),
      ]),
    );
  }

  /// The page, built lazily: the months are a sliver list, so only the ones
  /// on screen are laid out.
  Widget _page() {
    final all = _all;
    final shown = _kindFilter == null
        ? all
        : all.where((d) => d.kind == _kindFilter).toList();

    // Grouped by month, newest first — the register is read by month. The
    // current month is always there, so a day can be marked on its calendar
    // before anything is recorded in it.
    final byMonth = <String, List<MusterDay>>{};
    for (final d in shown) {
      byMonth.putIfAbsent(d.monthKey, () => []).add(d);
    }
    final current = musterMonthKey(_today);
    if (all.isNotEmpty) byMonth.putIfAbsent(current, () => []);
    final months = byMonth.keys.toList()..sort((a, b) => b.compareTo(a));
    final expanded = _expanded ?? defaultExpandedMonths(months, _today);

    final scans = _fillScans;
    final sessionKeys = <String>{
      for (final s in _sessionDays ?? const <SessionDay>[])
        if (s.isBillableTrackDay) s.dateKey,
    };
    final owed = <String>{
      for (final scan in (scans ?? const <String, FillScan>{}).values)
        for (final d in scan.days)
          if (d.startsTicked) d.dateKey,
    };

    final head = <Widget>[
      _header(),
      const SizedBox(height: 16),
      // PO balances moved to the PO Tracker (13 Nov 2026): the muster is the
      // day record, the tracker is the money. The strip keeps only the one
      // PO figure the next booking needs — days left on the manpower PO it
      // draws — with the way to the tracker beside it.
      EntranceReveal(child: _monthStrip(scans)),
      if (_waitingDays.isNotEmpty) _waitingCard(),
      if (MusterService.instance.entriesTableMissing) _entriesMissingNote(),
      const SizedBox(height: 8),
      if (all.isEmpty) _emptyRegister() else _registerSummary(all),
      if (all.isNotEmpty && shown.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 22, bottom: 6),
          child: Center(
            child: Text(
                'No ${(_kindFilter?.label ?? 'manpower').toLowerCase()} '
                'entries in the register yet.',
                style: GoogleFonts.spaceGrotesk(color: _muted, fontSize: 12)),
          ),
        ),
    ];

    return CustomScrollView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        // One box, not a list: a box sliver keeps its child built while it is
        // scrolled away, so the strip's entrance plays once, not again each
        // time the page scrolls back to the top.
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          sliver: SliverToBoxAdapter(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: head),
          ),
        ),
        if (all.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 110),
            sliver: SliverList.builder(
              itemCount: months.length,
              itemBuilder: (_, i) {
                final m = months[i];
                return MusterMonthSection(
                  key: ValueKey('month-$m'),
                  monthKey: m,
                  entries: byMonth[m]!,
                  expanded: expanded.contains(m),
                  onToggle: () => setState(() {
                    final next = {...expanded};
                    next.contains(m) ? next.remove(m) : next.add(m);
                    _expanded = next;
                  }),
                  today: _today,
                  onDayTap: _onDayTap,
                  sessionDays: sessionKeys,
                  owedDays: owed,
                );
              },
            ),
          )
        else
          const SliverPadding(padding: EdgeInsets.only(bottom: 110)),
      ],
    );
  }

  /// Manpower and dead-weight days booked while no PO had days left
  /// ([kWaitingForPo]), oldest first.
  List<MusterDay> get _waitingDays => [
        for (final d in _days)
          if (d.poNumber.trim() == kWaitingForPo) d,
      ]..sort((a, b) => a.date.compareTo(b.date));

  bool _movingWaiting = false;

  /// The days waiting for a PO, said plainly, with the way to put them on
  /// the new PO once it is in the PO Tracker (the owner, 10 Dec 2026: "dont
  /// book the days consider as a pending and waiting for PO").
  Widget _waitingCard() {
    final days = _waitingDays;
    final manDays = days
        .where((d) => d.kind == MusterKind.manpower)
        .fold<int>(0, (s, d) => s + d.headCount);
    final d = DateFormat('d MMM yyyy');
    final span = days.length == 1
        ? d.format(days.first.date)
        : '${d.format(days.first.date)} – ${d.format(days.last.date)}';
    final next = MusterService.instance.nextManpowerPo(_positions);
    final nextPos = next == null ? null : _positionFor(next);
    return Container(
      key: const ValueKey('muster-waiting-card'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: _amber.withAlpha(18),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _amber.withAlpha(110)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.hourglass_top_rounded, size: 18, color: _amber),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$manDays man-day${manDays == 1 ? '' : 's'} waiting for a PO',
                style: GoogleFonts.spaceGrotesk(
                    color: _mc.text, fontSize: 13.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text(
                '$span. Kept in the muster, not booked on any PO. '
                '${next == null ? 'Add the new manpower PO in the PO Tracker, then move them onto it here.' : 'PO $next has days left now.'}',
                style: GoogleFonts.spaceGrotesk(
                    color: _mc.textSoft, fontSize: 11.5, height: 1.4)),
          ]),
        ),
        if (next != null) ...[
          const SizedBox(width: 10),
          TextButton(
            onPressed: _movingWaiting
                ? null
                : () => _moveWaitingOnto(next, nextPos, manDays),
            style: TextButton.styleFrom(foregroundColor: _teal),
            child: Text(_movingWaiting ? 'Moving…' : 'Move onto PO $next',
                style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w800, fontSize: 12.5)),
          ),
        ],
      ]),
    );
  }

  Future<void> _moveWaitingOnto(String po, ManpowerPosition? p, int manDays) async {
    final left = p == null || !p.isComplete ? null : p.daysLeft;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _mc.panel,
        title: Text('Move $manDays man-day${manDays == 1 ? '' : 's'} onto PO $po?',
            style: GoogleFonts.spaceGrotesk(
                color: _mc.text, fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
            '${left == null ? 'Its contracted days are not set yet.' : 'It has ${left.toStringAsFixed(0)} day${left.round() == 1 ? '' : 's'} left'
                '${left < manDays ? ', fewer than these: it will go over by ${(manDays - left).toStringAsFixed(0)}.' : '.'}'}'
            ' A day it already has is left where it is.',
            style: GoogleFonts.spaceGrotesk(color: _mc.textSoft, fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Cancel', style: GoogleFonts.spaceGrotesk(color: _muted))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Move',
                  style: GoogleFonts.spaceGrotesk(color: _teal, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _movingWaiting = true);
    String message;
    try {
      var moved = 0;
      final skipped = <String>[];
      for (final kind in const [MusterKind.manpower, MusterKind.deadweight]) {
        final r = await MusterService.instance
            .moveDays(from: kWaitingForPo, to: po, kind: kind);
        moved += r.moved;
        skipped.addAll(r.skipped);
      }
      message = 'Moved $moved day${moved == 1 ? '' : 's'} onto PO $po.'
          '${skipped.isEmpty ? '' : ' ${skipped.length} left waiting: PO $po already has those dates.'}';
    } catch (e) {
      message = "Couldn't move the days. Check the connection and try again.";
    }
    if (!mounted) return;
    setState(() => _movingWaiting = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    await _load();
  }

  Widget _monthStrip(Map<String, FillScan>? scans) {
    final next = MusterService.instance.nextManpowerPo(_positions);
    final toCheck = scans?.values.fold<int>(0, (s, x) => s + x.toCheck);
    return MusterMonthStrip(
      month: MonthFigures.of(_all, musterMonthKey(_today)),
      monthLabel: DateFormat('MMMM yyyy').format(_today),
      nextPo: next,
      nextPosition: next == null ? null : _positionFor(next),
      onOpenPoTracker: () => context.go(AppRoutes.poTracker),
      // While the sessions are re-read for the dialog the count shows "…".
      toCheck: _fillOpening ? null : toCheck,
      onFill: _readOnly ? null : _openFill,
    );
  }

  /// A calendar day was tapped. One entry opens it; several list first; an
  /// empty past day opens "Mark a day" on that date.
  Future<void> _onDayTap(DateTime day, List<MusterDay> entries) async {
    final canAdd = !_readOnly && !day.isAfter(_today) && !day.isBefore(DateTime(2026, 1, 1));
    if (entries.isEmpty) {
      if (canAdd) await _entrySheet(initialDate: day);
      return;
    }
    if (entries.length == 1 && !_readOnly) {
      await _entrySheet(existing: entries.first);
      return;
    }
    final picked = await showDialog<Object>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _mc.panel,
        title: Text(DateFormat('EEEE, d MMMM yyyy').format(day),
            style: GoogleFonts.spaceGrotesk(
                color: _mc.text, fontSize: 16, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final e in entries)
                _dayTile(e, onTap: _readOnly ? null : () => Navigator.pop(ctx, e)),
            ]),
          ),
        ),
        actions: [
          if (canAdd)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'add'),
              child: Text('Add to this day',
                  style: GoogleFonts.spaceGrotesk(color: _teal, fontWeight: FontWeight.w700)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Close', style: GoogleFonts.spaceGrotesk(color: _muted)),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (picked is MusterDay) {
      await _entrySheet(existing: picked);
    } else if (picked == 'add') {
      await _entrySheet(initialDate: day);
    }
  }

  Widget _errorView() => Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.error_outline, color: _mc.errorIcon, size: 44),
          const SizedBox(height: 10),
          Text('Could not load the muster',
              style: GoogleFonts.spaceGrotesk(
                  color: _mc.textSoft,
                  fontSize: 15,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(_error ?? '',
                textAlign: TextAlign.center,
                style: GoogleFonts.spaceGrotesk(color: _muted, fontSize: 11)),
          ),
          TextButton(
              onPressed: () => _load(withSessions: true),
              child:
                  Text('Retry', style: GoogleFonts.spaceGrotesk(color: _teal))),
        ]),
      );

  Widget _header() => Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: _teal.withAlpha(26),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _teal.withAlpha(77)),
          ),
          child: Icon(Icons.how_to_reg, color: _teal, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Muster',
                style: GoogleFonts.spaceGrotesk(
                    color: _mc.text,
                    fontSize: 20,
                    fontWeight: FontWeight.w800)),
            Text(
                'Attendance, workshop, dead weight and other daily entries',
                style: GoogleFonts.spaceGrotesk(
                    color: _muted, fontSize: 12, fontWeight: FontWeight.w500)),
          ]),
        ),
        GestureDetector(
          onTap: () => _load(withSessions: true),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _mc.panel.withAlpha(180),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _mc.edge.withAlpha(120)),
            ),
            child: Icon(Icons.refresh, color: _muted, size: 18),
          ),
        ),
      ]);

  /// The "other" entries table has not been created yet.
  Widget _entriesMissingNote() => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _amber.withAlpha(18),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _amber.withAlpha(80)),
        ),
        child: Text(
            'Other entries need one setup step: paste '
            '20261113090000_muster_entries.sql into the Supabase SQL editor '
            'and run it. Manpower, workshop and dead weight work as before.',
            style: GoogleFonts.spaceGrotesk(
                color: _amber, fontSize: 11.5, height: 1.4)),
      );

  /// A headline figure. With [kind], its picture beside it where there is
  /// room (a window 700 px or wider); a phone keeps the four figures only.
  Widget _stat(String label, String value, String unit, Color colour, [MusterKind? kind]) {
    final figure = _statFigure(label, value, unit, colour);
    if (kind == null || MediaQuery.sizeOf(context).width < 700) return Expanded(child: figure);
    return Expanded(
      child: Row(children: [
        MusterKindArt(kind: kind, colour: colour, size: 46),
        const SizedBox(width: 12),
        Expanded(child: figure),
      ]),
    );
  }

  Widget _statFigure(String label, String value, String unit, Color colour) =>
      Builder(
        builder: (context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label.toUpperCase(),
              style: GoogleFonts.spaceGrotesk(
                  color: _muted,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .6)),
          const SizedBox(height: 3),
          Row(crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(value,
                    style: GoogleFonts.spaceGrotesk(
                        color: colour,
                        fontSize: 22,
                        fontWeight: FontWeight.w800)),
                const SizedBox(width: 4),
                Text(unit,
                    style:
                        GoogleFonts.spaceGrotesk(color: _muted, fontSize: 10)),
              ]),
        ]),
      );

  // ─── Register ──────────────────────────────────────────────────────────────

  Widget _emptyRegister() => Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: _mc.panel.withAlpha(160),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _mc.edge.withAlpha(60)),
        ),
        child: Column(children: [
          Icon(Icons.event_busy, color: _muted, size: 32),
          const SizedBox(height: 10),
          Text('No days recorded yet',
              style: GoogleFonts.spaceGrotesk(
                  color: _mc.textSoft,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
              'Mark a day to start the register.',
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceGrotesk(color: _muted, fontSize: 11)),
        ]),
      );

  // The months themselves are MusterMonthSection (muster_calendar.dart), one
  // calendar each, built lazily by _page(). Their header tally keeps the rule
  // the old per-day list had: man-days and workshop days counted apart,
  // because they ARE apart — a sum of heads on a MOICARS PO against a count
  // of rows accruing rupees on the NATRAX track PO.

  /// The whole register at a glance: both kinds, every month, and the span
  /// they cover — so the totals can be read without scrolling the history,
  /// and the filter that narrows the history sits with them.
  Widget _registerSummary(List<MusterDay> all) {
    final manDays = _days
        .where((d) => d.kind == MusterKind.manpower)
        .fold<int>(0, (s, d) => s + d.headCount);
    final manRows = _days.where((d) => d.kind == MusterKind.manpower).length;
    final shopDays = _days.where((d) => d.kind == MusterKind.workshop).length;
    final deadRows =
        _days.where((d) => d.kind == MusterKind.deadweight).length;
    final otherRows = _entries.length;

    // _all is ordered newest first.
    final newest = all.first.date;
    final oldest = all.last.date;
    final fmt = DateFormat('d MMM yyyy');

    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: _mc.panel.withAlpha(200),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _mc.edge.withAlpha(60)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.history, color: _muted, size: 16),
          const SizedBox(width: 8),
          Text('Full register',
              style: GoogleFonts.spaceGrotesk(
                  color: _mc.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w700)),
          const Spacer(),
          Flexible(
            child: Text('${fmt.format(oldest)} — ${fmt.format(newest)}',
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    GoogleFonts.spaceGrotesk(color: _muted, fontSize: 11)),
          ),
        ]),
        const SizedBox(height: 14),
        // _stat already returns an Expanded, so these are not wrapped again —
        // an Expanded inside an Expanded is not a Flex child and throws.
        Row(children: [
          _stat('MAN-DAYS', '$manDays',
              'in $manRows day${manRows == 1 ? '' : 's'}', _teal, MusterKind.manpower),
          _stat('WORKSHOP', '$shopDays', shopDays == 1 ? 'day' : 'days', _amber, MusterKind.workshop),
          _stat('DEAD WT', '$deadRows', deadRows == 1 ? 'day' : 'days',
              _deadColour, MusterKind.deadweight),
          _stat('OTHER', '$otherRows',
              otherRows == 1 ? 'entry' : 'entries', _otherColour, MusterKind.other),
        ]),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _kindChip('All', null, all.length),
          _kindChip('Manpower', MusterKind.manpower, manRows),
          _kindChip('Workshop', MusterKind.workshop, shopDays),
          _kindChip('Dead wt', MusterKind.deadweight, deadRows),
          _kindChip('Other', MusterKind.other, otherRows),
        ]),
        const SizedBox(height: 12),
        // The calendar's key. Each mark is also named in the day's tooltip,
        // so no kind is told apart by colour alone.
        Wrap(spacing: 16, runSpacing: 6, children: [
          _legend(_mc.teal, Icons.person, 'Manpower (one figure per person on site)'),
          _legend(_mc.amber, Icons.garage, 'Workshop'),
          _legend(_mc.dead, Icons.fitness_center, 'Dead weight'),
          _legend(_mc.other, Icons.playlist_add_check, 'Other'),
          _legend(_mc.muted, Icons.flag_rounded, 'Track session'),
          _legend(_mc.amber, Icons.flag_rounded, 'Track session, muster not filled in'),
        ]),
      ]),
    );
  }

  Widget _legend(Color colour, IconData icon, String label) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 12, color: colour),
        const SizedBox(width: 5),
        Text(label, style: GoogleFonts.spaceGrotesk(color: _muted, fontSize: 10.5)),
      ]);

  Widget _kindChip(String label, MusterKind? kind, int count) {
    final on = _kindFilter == kind;
    final accent = switch (kind) {
      MusterKind.workshop => _amber,
      MusterKind.deadweight => _deadColour,
      MusterKind.other => _otherColour,
      _ => _teal,
    };
    return GestureDetector(
      onTap: () => setState(() => _kindFilter = kind),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: on ? accent.withAlpha(38) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
              color: on
                  ? accent.withAlpha(130)
                  : _mc.edge.withAlpha(70)),
        ),
        child: Text('$label  $count',
            style: GoogleFonts.spaceGrotesk(
                color: on ? accent : _muted,
                fontSize: 11,
                fontWeight: on ? FontWeight.w700 : FontWeight.w600)),
      ),
    );
  }

  String _qty(double v) =>
      v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  /// One entry as a tile — now used in the list a calendar day opens.
  Widget _dayTile(MusterDay d, {VoidCallback? onTap}) {
    final isWorkshop = d.kind == MusterKind.workshop;
    final isDead = d.kind == MusterKind.deadweight;
    final isOther = d.kind == MusterKind.other;
    // Amber zero means "day checked, nobody on site". Workshop, dead weight
    // and other entries legitimately carry head_count 0, so they must not
    // borrow that colour or they read as an empty manpower day.
    final emptyManpowerDay =
        d.kind == MusterKind.manpower && d.headCount == 0;
    final accent = isWorkshop
        ? _amber
        : isDead
            ? _deadColour
            : isOther
                ? _otherColour
                : (emptyManpowerDay ? _amber : _teal);
    final what = switch (d.kind) {
      MusterKind.workshop => 'Workshop · PO ${d.poNumber}',
      MusterKind.deadweight => 'Dead weight 250 kg · ${musterPoLabel(d.poNumber)}',
      MusterKind.other => '${d.item}'
          '${d.quantity == 1 ? '' : ' × ${_qty(d.quantity)}'}'
          '${d.amount == null ? '' : ' · ${_inr.format(d.amount)}'}'
          '${d.poNumber.isEmpty ? '' : ' · ${musterPoLabel(d.poNumber)}'}',
      _ => '${d.headCount} on site · ${musterPoLabel(d.poNumber)}',
    };
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: _mc.panel.withAlpha(170),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: d.kind != MusterKind.manpower || emptyManpowerDay
                  ? accent.withAlpha(60)
                  : _mc.edge.withAlpha(60)),
        ),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent.withAlpha(26),
              borderRadius: BorderRadius.circular(10),
            ),
            child: d.kind != MusterKind.manpower
                ? Icon(
                    isWorkshop
                        ? Icons.garage
                        : isDead
                            ? Icons.fitness_center
                            : Icons.playlist_add_check,
                    color: accent,
                    size: 17)
                : Text('${d.headCount}',
                    style: GoogleFonts.spaceGrotesk(
                        color: accent,
                        fontSize: 15,
                        fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(DateFormat('EEE, d MMM yyyy').format(d.date),
                  style: GoogleFonts.spaceGrotesk(
                      color: _mc.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              Text(
                  '$what'
                  ' · ${ProjectCatalog.displayName(d.projectName)}'
                  '${(d.notes ?? '').isEmpty ? '' : ' · ${d.notes}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      GoogleFonts.spaceGrotesk(color: _muted, fontSize: 11)),
            ]),
          ),
          if (!_readOnly)
            Icon(Icons.chevron_right, color: _muted, size: 18),
        ]),
      ),
    );
  }

  // ─── Entry ─────────────────────────────────────────────────────────────────

  /// Opens the entry form: a centred dialog on a desktop-width window, the
  /// bottom sheet it always was on a narrow one. The form is the same either
  /// way; only the frame differs.
  Future<void> _showEntryForm(WidgetBuilder builder) {
    if (MediaQuery.of(context).size.width >= 900) {
      return showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: _mc.panel,
          insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: _teal.withAlpha(60)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: builder(ctx),
          ),
        ),
      );
    }
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: _mc.panel,
      isScrollControlled: true,
      // Over the app's floating bottom bar, not under it: on the branch's
      // own navigator the bar covered the Save button (9 Dec 2026).
      useRootNavigator: true,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: builder,
    );
  }

  Future<void> _entrySheet({MusterDay? existing, DateTime? initialDate}) async {
    var date = existing?.date ?? initialDate ?? DateTime.now();
    // Null means a single day. Manpower is booked in stretches, so the
    // sheet takes a range and writes one row per day in it.
    DateTime? endDate;
    // An open stretch: a start date with no known end, filled up to today.
    // Never into the future - a day nobody has worked yet cannot be
    // recorded as worked, and testing pauses between vehicles anyway, so
    // the gap is filled by re-saving rather than run on automatically.
    var stillRunning = false;
    // Saturdays in the range that were actually worked, as date keys.
    // Sunday is never offered - a one-off Sunday is saved as a single date.
    var saturdaysWorked = <String>{};
    /// The days actually ticked, and whether anybody has touched them.
    ///
    /// Until [daysTouched], the calendar is re-seeded from the rule whenever
    /// the range or the kind changes, so it always opens on the sensible
    /// answer. After the first tap it is the user's list and is left alone.
    final chosenDays = <String>{};
    var daysTouched = false;
    // A new day starts from the last head count and programme used on this
    // machine (SharedPreferences), so a daily booking is one click.
    var count = existing?.headCount ?? _lastHeadCount ?? 1;
    var kind = existing?.kind ?? MusterKind.manpower;
    var po = existing?.poNumber ?? _defaultPo;
    // Which programme the day is worked against. Recorded on the row already,
    // but previously taken silently from whatever project was open elsewhere —
    // so a day could be attributed without the person marking it ever seeing
    // to what. Shown and editable, like the track entry form.
    var project = existing?.projectName ??
        _rememberedProject ??
        ProjectManager.instance.activeProject;
    final notes = TextEditingController(text: existing?.notes ?? '');
    // "Other" entries: what, how many, and at what rate if known.
    final item = TextEditingController(text: existing?.item ?? '');
    final qty = TextEditingController(
        text: existing == null ? '1' : _qty(existing.quantity));
    final rate = TextEditingController(
        text: existing?.rate == null ? '' : _qty(existing!.rate!));

    await _showEntryForm(
      (ctx) => StatefulBuilder(
        // The sheet grew past the screen: on a laptop the Save button sat
        // below the fold with nothing to scroll, so a day could be filled in
        // and never recorded. A bottom sheet does not scroll on its own -
        // isScrollControlled only lets it exceed half the screen.
        //
        // Capped at 92% so the sheet never covers the whole screen, and the
        // keyboard inset stays inside the scroll view so the focused field
        // is reachable when the keyboard is up.
        //
        // The title and the Save row are pinned; only the form between them
        // scrolls (9 Dec 2026, the owner on the Admin app: "save button
        // option is not there" and text cut off at the sheet's top edge).
        // The Save row sits above the keyboard and the phone's gesture bar.
        builder: (ctx, setSheet) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.92,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: Text(existing == null ? 'Mark a day' : 'Edit day',
                key: const Key('entry-sheet-title'),
                textAlign: TextAlign.center,
                style: GoogleFonts.spaceGrotesk(
                    color: _mc.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w800)),
          ),
          Flexible(
            child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [

            // What is being recorded. Manpower is per head per day and
            // draws a MOICARS PO; workshop is flat per day and is billed
            // on the NATRAX track PO. Locked once a day is recorded -
            // switching kind would move the row to a different PO pool.
            if (existing == null)
              Row(children: [
                Expanded(
                  child: _kindTab(
                    label: 'MANPOWER',
                    icon: Icons.groups,
                    selected: kind == MusterKind.manpower,
                    onTap: () => setSheet(() {
                      kind = MusterKind.manpower;
                      po = _defaultPoFor(kind);
                    }),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _kindTab(
                    label: 'WORKSHOP',
                    icon: Icons.garage,
                    selected: kind == MusterKind.workshop,
                    onTap: () => setSheet(() {
                      kind = MusterKind.workshop;
                      po = _defaultPoFor(kind);
                    }),
                  ),
                ),
                const SizedBox(width: 10),
                // Hired by the day from MOICARS alongside the assistant, and
                // billed on their invoice — but it is not a man-day, so it
                // gets its own kind rather than being folded into the head
                // count the way MOI/TV-2331 folded it.
                Expanded(
                  child: _kindTab(
                    label: 'DEAD WT',
                    icon: Icons.fitness_center,
                    selected: kind == MusterKind.deadweight,
                    onTap: () => setSheet(() {
                      kind = MusterKind.deadweight;
                      po = _defaultPoFor(kind);
                    }),
                  ),
                ),
                const SizedBox(width: 10),
                // Anything else worth a line on the day: the office, the
                // conference hall, food coupons. Drawn on no PO.
                Expanded(
                  child: _kindTab(
                    label: 'OTHER',
                    icon: Icons.playlist_add,
                    selected: kind == MusterKind.other,
                    onTap: () => setSheet(() {
                      kind = MusterKind.other;
                      po = '';
                    }),
                  ),
                ),
              ]),
            if (existing == null) const SizedBox(height: 14),

            // What is already on the books for this kind and PO.
            if (existing == null)
              ..._runBanner(
                kind: kind,
                po: po,
                // From the day after the stretch ended, not its first day:
                // starting at the first day re-saved days already recorded
                // (and could overwrite their programme with the sheet's).
                onExtend: (dayAfter) => setSheet(() {
                  date = dayAfter;
                  stillRunning = true;
                  endDate = null;
                }),
              ),

            // Date
            GestureDetector(
              onTap: existing != null
                  // The date is what identifies a recorded day, so an
                  // edit corrects the headcount, not which day it was.
                  ? null
                  : () async {
                      // An open stretch has no end to pick, so offering a
                      // range picker would take an end date and then ignore
                      // it. Ask for the start only.
                      if (stillRunning) {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: date,
                          firstDate: DateTime(2026, 1, 1),
                          lastDate: _today,
                          helpText: 'Started on',
                        );
                        if (picked == null) return;
                        setSheet(() => date = picked);
                        return;
                      }
                      final picked = await showDateRangePicker(
                        context: ctx,
                        firstDate: DateTime(2026, 1, 1),
                        lastDate: DateTime.now().add(const Duration(days: 1)),
                        initialDateRange: DateTimeRange(
                            start: date, end: endDate ?? date),
                        helpText: 'Days worked',
                        saveText: 'Done',
                      );
                      if (picked == null) return;
                      setSheet(() {
                        date = picked.start;
                        endDate = picked.end.difference(picked.start).inDays < 1
                            ? null
                            : picked.end;
                      });
                    },
              child: _field(
                  stillRunning
                      ? Icons.play_circle_outline
                      : (endDate == null
                          ? Icons.calendar_today
                          : Icons.date_range),
                  stillRunning
                      ? _openStretchLabel(date, saturdaysWorked, kind)
                      : _dateLabel(date, endDate, saturdaysWorked, kind),
                  enabled: existing == null),
            ),
            if (existing == null) ...[
              const SizedBox(height: 10),
              _sheetToggle(
                icon: Icons.all_inclusive,
                label: 'Still running',
                hint: 'Open-ended - records up to today',
                value: stillRunning,
                onChanged: (v) => setSheet(() {
                  stillRunning = v;
                  // An end date and an open stretch are contradictory.
                  if (v) endDate = null;
                }),
              ),
              ..._dayPickers(
                from: date,
                to: stillRunning ? _today : endDate,
                selected: _seedDays(
                    from: date,
                    to: stillRunning ? _today : endDate,
                    kind: kind,
                    chosen: chosenDays,
                    touched: daysTouched),
                onChange: (next) => setSheet(() {
                  chosenDays
                    ..clear()
                    ..addAll(next);
                  // Once anything is ticked by hand the selection stands on
                  // its own. Re-seeding from the rule after that would undo
                  // the edit the moment the range or kind changed.
                  daysTouched = true;
                }),
                kind: kind,
              ),
            ],
            const SizedBox(height: 12),

            // Other: what it was, how many, and the rate if known.
            if (kind == MusterKind.other)
              ..._otherFields(item, qty, rate, setSheet)
            // Headcount - manpower only. Workshop rental is flat per
            // operational day whoever is in it, so a head count on a
            // workshop day would be a number that bills nothing.
            else if (!kind.isHeadCounted)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: _mc.field.withAlpha(160),
                  borderRadius: BorderRadius.circular(12),
                  border:
                      Border.all(color: _mc.edge.withAlpha(90)),
                ),
                child: Row(children: [
                  Icon(Icons.currency_rupee, color: _muted, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                        kind == MusterKind.deadweight
                            ? 'Flat ${_inr.format(kDeadWeightRatePerDay)} per day of hire  ·  250 kg'
                            : 'Flat ${_inr.format(kWorkshopRatePerDay)} per operational day',
                        style: GoogleFonts.spaceGrotesk(
                            color: _mc.textSoft, fontSize: 13)),
                  ),
                ]),
              )
            else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: _mc.field.withAlpha(160),
                borderRadius: BorderRadius.circular(12),
                border:
                    Border.all(color: _mc.edge.withAlpha(90)),
              ),
              child: Row(children: [
                Icon(Icons.groups, color: _muted, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('People on site',
                      style: GoogleFonts.spaceGrotesk(
                          color: _mc.textSoft, fontSize: 13)),
                ),
                _stepBtn(Icons.remove,
                    () => setSheet(() => count = count > 0 ? count - 1 : 0)),
                Container(
                  width: 44,
                  alignment: Alignment.center,
                  child: Text('$count',
                      style: GoogleFonts.spaceGrotesk(
                          color: _mc.text,
                          fontSize: 19,
                          fontWeight: FontWeight.w800)),
                ),
                _stepBtn(Icons.add,
                    () => setSheet(() => count = count < 50 ? count + 1 : 50)),
              ]),
            ),
            if (endDate != null || stillRunning) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                    // Counts the days actually ticked, not what the rule would
                    // have picked. The two differ the moment a day is
                    // unticked, and this line is the one people read back
                    // before saving.
                    'Recorded against each of the '
                    '${_seedDays(from: date, to: stillRunning ? _today : endDate, kind: kind, chosen: chosenDays, touched: daysTouched).length} '
                    'day(s) ticked above.',
                    style: GoogleFonts.spaceGrotesk(
                        color: _muted, fontSize: 11)),
              ),
            ],
            const SizedBox(height: 12),

            // PO — not for an "other" entry, which draws on none.
            if (kind != MusterKind.other) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: _mc.field.withAlpha(160),
                borderRadius: BorderRadius.circular(12),
                border:
                    Border.all(color: _mc.edge.withAlpha(90)),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: po.isEmpty ? null : po,
                  isExpanded: true,
                  dropdownColor: _mc.panel,
                  hint: Text('${kind.label} PO',
                      style: GoogleFonts.spaceGrotesk(
                          color: _muted, fontSize: 13)),
                  icon: Icon(Icons.arrow_drop_down, color: _muted),
                  items: _posFor(kind).map((p) {
                    final n = (p['po_number'] as String? ?? '').trim();
                    final st = (p['po_status'] as String? ?? '');
                    return DropdownMenuItem(
                      value: n,
                      child: Text(
                          n == kWaitingForPo
                              ? 'Waiting for PO'
                              : 'PO $n${st == 'active' ? '' : ' ($st)'}',
                          style: GoogleFonts.spaceGrotesk(
                              color: _mc.text, fontSize: 13)),
                    );
                  }).toList(),
                  onChanged: (v) => setSheet(() => po = v ?? ''),
                ),
              ),
            ),
            _destinationHint(kind, po),
            _poCapacityBar(kind, po),
            const SizedBox(height: 12),
            ],

            // Project the day is booked to
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              decoration: BoxDecoration(
                color: _mc.field.withAlpha(160),
                borderRadius: BorderRadius.circular(12),
                border:
                    Border.all(color: _mc.edge.withAlpha(90)),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: ProjectCatalog.displayNames.contains(project)
                      ? project
                      : null,
                  isExpanded: true,
                  dropdownColor: _mc.panel,
                  hint: Text('Project',
                      style: GoogleFonts.spaceGrotesk(
                          color: _muted, fontSize: 13)),
                  icon: Icon(Icons.arrow_drop_down, color: _muted),
                  items: ProjectCatalog.displayNames
                      .map((p) => DropdownMenuItem(
                            value: p,
                            child: Text(p,
                                style: GoogleFonts.spaceGrotesk(
                                    color: _mc.text, fontSize: 13)),
                          ))
                      .toList(),
                  onChanged: (v) => setSheet(() => project = v ?? project),
                ),
              ),
            ),
            const SizedBox(height: 12),

            TextField(
              controller: notes,
              style: GoogleFonts.spaceGrotesk(
                  color: _mc.text, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Note (optional)',
                hintStyle:
                    GoogleFonts.spaceGrotesk(color: _muted, fontSize: 13),
                filled: true,
                fillColor: _mc.field.withAlpha(160),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                        color: _mc.edge.withAlpha(90))),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                        color: _mc.edge.withAlpha(90))),
              ),
            ),
            ]),
            ),
          ),

          Padding(
            key: const Key('entry-sheet-actions'),
            padding: EdgeInsets.fromLTRB(
                20,
                10,
                20,
                MediaQuery.of(ctx).viewInsets.bottom +
                    MediaQuery.of(ctx).padding.bottom +
                    16),
            child: Row(children: [
              if (existing?.id != null) ...[
                Expanded(
                  child: TextButton(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _delete(existing!);
                    },
                    child: Text('Delete',
                        style: GoogleFonts.spaceGrotesk(
                            color: _red, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                flex: 2,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _teal,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: (kind == MusterKind.other
                          ? item.text.trim().isEmpty
                          : po.isEmpty)
                      ? null
                      : () async {
                          Navigator.pop(ctx);
                          if (existing == null) {
                            _rememberDefaults(
                                headCount: kind == MusterKind.manpower ? count : null,
                                project: project);
                          }
                          final note = notes.text.trim().isEmpty
                              ? null
                              : notes.text.trim();
                          final rangeEnd =
                              stillRunning ? _today : endDate;
                          if (kind == MusterKind.other) {
                            final entry = MusterDay(
                              id: existing?.id,
                              date: DateTime(date.year, date.month, date.day),
                              headCount: 0,
                              poNumber: '',
                              projectName: project,
                              notes: note,
                              kind: MusterKind.other,
                              item: item.text.trim(),
                              quantity: double.tryParse(qty.text.trim()) ?? 1,
                              rate: double.tryParse(
                                  rate.text.trim().replaceAll(',', '')),
                            );
                            await _saveOther(
                              entry,
                              rangeEnd == null
                                  ? null
                                  : _seedDays(
                                      from: date,
                                      to: rangeEnd,
                                      kind: kind,
                                      chosen: chosenDays,
                                      touched: daysTouched),
                            );
                            return;
                          }
                          // New manpower days: if they run past the PO's last
                          // day, the rest rolls onto the next PO (30 Nov 2026,
                          // "if PO is done need to update upcoming PO").
                          if (existing == null && kind == MusterKind.manpower) {
                            final days = rangeEnd == null
                                ? <String>{_key(DateTime(date.year, date.month, date.day))}
                                : _seedDays(
                                    from: date,
                                    to: rangeEnd,
                                    kind: kind,
                                    chosen: chosenDays,
                                    touched: daysTouched);
                            final plan = await _planRollover(po, days, count);
                            if (plan == null) return; // cancelled
                            await _saveManpowerPlan(plan,
                                headCount: count, projectName: project, notes: note);
                            return;
                          }
                          if (rangeEnd == null) {
                            await _save(MusterDay(
                              id: existing?.id,
                              date:
                                  DateTime(date.year, date.month, date.day),
                              headCount: count,
                              poNumber: po,
                              projectName: project,
                              notes: note,
                              kind: kind,
                            ));
                          } else {
                            await _saveRange(
                              from: date,
                              to: rangeEnd,
                              headCount: count,
                              poNumber: po,
                              projectName: project,
                              notes: note,
                              kind: kind,
                              saturdaysWorked: saturdaysWorked,
                              onlyDays: _seedDays(
                                  from: date,
                                  to: rangeEnd,
                                  kind: kind,
                                  chosen: chosenDays,
                                  touched: daysTouched),
                            );
                          }
                        },
                  child: Text('Save',
                      style: GoogleFonts.spaceGrotesk(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w800)),
                ),
              ),
            ]),
          ),
          ]),
        ),
      ),
    );
  }

  Widget _field(IconData icon, String text, {bool enabled = true}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: _mc.field.withAlpha(160),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _mc.edge.withAlpha(90)),
        ),
        child: Row(children: [
          Icon(icon, color: _muted, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: GoogleFonts.spaceGrotesk(
                    color: enabled ? _mc.text : _mc.textFaint,
                    fontSize: 13)),
          ),
          if (enabled) Icon(Icons.edit, color: _muted, size: 15),
        ]),
      );

  Widget _kindTab({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              color: selected
                  ? _teal.withAlpha(30)
                  : _mc.field.withAlpha(160),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? _teal.withAlpha(150)
                    : _mc.edge.withAlpha(90),
                width: selected ? 1.4 : 1,
              ),
            ),
            // Icon above the label: four side by side on a phone left about
            // 75 px each, and "MANPOWER" ran into the next tab's icon (9 Dec
            // 2026). The label shrinks to fit rather than overlap.
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 18, color: selected ? _teal : _muted),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label,
                    maxLines: 1,
                    style: GoogleFonts.spaceGrotesk(
                        color: selected ? _teal : _muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8)),
              ),
            ]),
          ),
        ),
      );

  Widget _stepBtn(IconData icon, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: _teal.withAlpha(26),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: _teal.withAlpha(70)),
          ),
          child: Icon(icon, color: _teal, size: 17),
        ),
      );

  /// What the calendar should show before anybody edits it.
  ///
  /// The rule for the kind — Mon-Fri for manpower, every day for a hire —
  /// so the common case needs no clicks. Once [chosen] has been touched it is
  /// returned untouched, because re-deriving it would wipe the correction the
  /// user came here to make.
  Set<String> _seedDays({
    required DateTime from,
    required DateTime? to,
    required MusterKind kind,
    required Set<String> chosen,
    bool touched = false,
  }) {
    if (touched || to == null) return chosen;
    if (chosen.isNotEmpty) return chosen;
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day);
    final out = <String>{};
    for (var d = start; !d.isAfter(end); d = DateTime(d.year, d.month, d.day + 1)) {
      if (MusterService.booksADay(d, kind, const {})) {
        out.add(d.toIso8601String().split('T').first);
      }
    }
    return out;
  }

  /// Every day in the stretch, as a calendar you tick.
  ///
  /// The Saturday chips could only answer "was Saturday worked". The
  /// assistant is not on site every working day — leave, a day off, a week
  /// with no testing — and a range plus a weekday rule has no way to say "not
  /// that Tuesday". October was recorded as a clean 1–15 run for exactly this
  /// reason and then stopped, leaving ten days MOICARS had billed and the
  /// register had not.
  ///
  /// Seeded from the rule rather than left blank: the common case is still
  /// Mon–Fri for manpower and every day for a hire, so the calendar opens on
  /// the right answer and is corrected rather than filled in.
  List<Widget> _dayPickers({
    required DateTime from,
    required DateTime? to,
    required Set<String> selected,
    required void Function(Set<String> next) onChange,
    required MusterKind kind,
  }) {
    if (to == null) return const [];
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day);
    if (end.isBefore(start)) return const [];

    final days = <DateTime>[];
    for (var d = start; !d.isAfter(end); d = DateTime(d.year, d.month, d.day + 1)) {
      days.add(d);
    }
    // A very long stretch is a scrolling wall of boxes with no way to see a
    // month at a time; the rule still covers it and the register can be
    // corrected per day afterwards.
    if (days.length > 70) return const [];

    String k(DateTime d) => d.toIso8601String().split('T').first;
    final accent = switch (kind) {
      MusterKind.workshop => _amber,
      MusterKind.deadweight => _deadColour,
      MusterKind.other => _otherColour,
      _ => _teal,
    };

    // Grouped by month so a stretch crossing a month boundary reads as two
    // calendars rather than one run-on strip.
    final months = <String, List<DateTime>>{};
    for (final d in days) {
      months.putIfAbsent(DateFormat('MMMM yyyy').format(d), () => []).add(d);
    }

    return [
      const SizedBox(height: 14),
      Row(children: [
        Expanded(
          child: Text('Which days?',
              style: GoogleFonts.spaceGrotesk(
                  color: _mc.textSoft,
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
        ),
        _miniBtn('All', () {
          onChange({for (final d in days) k(d)});
        }),
        const SizedBox(width: 6),
        _miniBtn('Weekdays', () {
          onChange({
            for (final d in days)
              if (d.weekday != DateTime.saturday && d.weekday != DateTime.sunday)
                k(d)
          });
        }),
        const SizedBox(width: 6),
        _miniBtn('None', () => onChange(<String>{})),
      ]),
      const SizedBox(height: 2),
      Align(
        alignment: Alignment.centerLeft,
        child: Text(
            '${selected.length} day${selected.length == 1 ? '' : 's'} selected'
            '  ·  tap to add or remove',
            style: GoogleFonts.spaceGrotesk(color: _muted, fontSize: 10)),
      ),
      const SizedBox(height: 10),
      for (final entry in months.entries) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(entry.key.toUpperCase(),
                style: GoogleFonts.spaceGrotesk(
                    color: _muted,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2)),
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: entry.value.map((d) {
            final key = k(d);
            final on = selected.contains(key);
            final weekend = d.weekday == DateTime.saturday ||
                d.weekday == DateTime.sunday;
            return GestureDetector(
              onTap: () {
                final next = Set<String>.from(selected);
                on ? next.remove(key) : next.add(key);
                onChange(next);
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 42,
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  decoration: BoxDecoration(
                    color: on
                        ? accent.withAlpha(38)
                        : _mc.field.withAlpha(160),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                        color: on
                            ? accent.withAlpha(150)
                            : _mc.edge.withAlpha(60)),
                  ),
                  child: Column(children: [
                    Text(DateFormat('E').format(d).substring(0, 2),
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 8,
                            fontWeight: FontWeight.w700,
                            // Weekends stay legible but read as the exception,
                            // so an unticked Saturday does not look like a bug.
                            color: on
                                ? accent
                                : (weekend ? (_mc.isDark ? _amber.withAlpha(140) : _amber) : _muted))),
                    Text('${d.day}',
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: on ? _mc.text : _muted)),
                  ]),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
      ],
    ];
  }

  Widget _miniBtn(String label, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: _mc.edge.withAlpha(80)),
            ),
            child: Text(label,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: _mc.textSoft)),
          ),
        ),
      );

  // _saturdayPickers (one chip per Saturday) was removed on 9 Dec 2026: the
  // per-day calendar above replaced it and nothing called it any more.

  Widget _sheetToggle({
    required IconData icon,
    required String label,
    required String hint,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) =>
      GestureDetector(
        onTap: () => onChanged(!value),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: value
                  ? _teal.withAlpha(22)
                  : _mc.field.withAlpha(160),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: value
                      ? _teal.withAlpha(120)
                      : _mc.edge.withAlpha(90)),
            ),
            child: Row(children: [
              Icon(icon, size: 17, color: value ? _teal : _muted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(label,
                          style: GoogleFonts.spaceGrotesk(
                              color: value ? _mc.text : _mc.textSoft,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                      Text(hint,
                          style: GoogleFonts.spaceGrotesk(
                              color: _muted, fontSize: 10)),
                    ]),
              ),
              Switch(
                value: value,
                onChanged: onChanged,
                activeThumbColor: Colors.white,
                activeTrackColor: _teal,
              ),
            ]),
          ),
        ),
      );

  /// Days in an inclusive range that will actually be recorded.
  ///
  /// Mirrors the rule in [MusterService.saveRange] rather than restating it:
  /// manpower keeps the Mon-Fri week with named Saturdays, workshop books
  /// every calendar day because the bay is rented continuously and is payable
  /// whether or not anybody is in it.
  ///
  /// The weekday rule used to be applied to both. The save was right and only
  /// the screen was wrong, which is the worst way round — a workshop sheet
  /// read "22 working days" and then wrote 31 rows, and offered a Saturday
  /// picker that changed nothing.
  int _workingDays(DateTime from, DateTime to, Set<String> saturdays,
      [MusterKind kind = MusterKind.manpower]) {
    var d = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day);
    if (end.isBefore(d)) return 0;
    var n = 0;
    while (!d.isAfter(end)) {
      if (MusterService.booksADay(d, kind, saturdays)) n++;
      d = DateTime(d.year, d.month, d.day + 1);
    }
    return n;
  }

  /// Today, as the end of an open stretch.
  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  String _openStretchLabel(DateTime from, Set<String> saturdays,
      [MusterKind kind = MusterKind.manpower]) {
    final n = _workingDays(from, _today, saturdays, kind);
    final left = DateFormat('d MMM yyyy').format(from);
    if (_today.isBefore(from)) return '$left  -  still running';
    // "working days" would be a lie on a workshop stretch, where weekends
    // count too.
    final unit = kind == MusterKind.workshop ? 'days' : 'working days';
    return '$left  -  today   ·   $n $unit so far';
  }

  /// The most recent unbroken run of recorded days for one kind and PO.
  ///
  /// There is no stored "this stretch is open" flag - the rows are the record,
  /// so the run is derived from them. Weekends are stepped over rather than
  /// treated as breaks, since Mon-Fri work leaves a two-day hole every week
  /// that is not a pause in the stretch.
  ///
  /// Returns null when nothing is recorded for that kind and PO.
  ({DateTime from, DateTime to, int days})? _currentRun(
      MusterKind kind, String po) {
    final keys = _days
        .where((d) => d.kind == kind && d.poNumber == po)
        .map((d) => DateTime(d.date.year, d.date.month, d.date.day))
        .toSet()
        .toList()
      ..sort();
    if (keys.isEmpty) return null;

    final last = keys.last;
    var start = last;
    var count = 1;
    // Walk backwards while the previous recorded day is the previous working
    // day. Anything further back is a separate stretch.
    //
    // A workshop stretch has no weekend hole to step over, so a missing
    // Saturday there is a real break in the hire and must not be bridged.
    for (var i = keys.length - 2; i >= 0; i--) {
      var probe = DateTime(start.year, start.month, start.day - 1);
      while (kind != MusterKind.workshop &&
          (probe.weekday == DateTime.saturday ||
              probe.weekday == DateTime.sunday)) {
        probe = DateTime(probe.year, probe.month, probe.day - 1);
      }
      if (keys[i] == probe || keys[i] == DateTime(start.year, start.month, start.day - 1)) {
        start = keys[i];
        count++;
      } else {
        break;
      }
    }
    return (from: start, to: last, days: count);
  }

  /// Days between the end of a run and today that are still unrecorded.
  ///
  /// Counted on the same rule the save uses, so the banner cannot promise a
  /// smaller catch-up than "Extend to today" will actually write.
  int _gapToToday(DateTime lastRecorded,
      [MusterKind kind = MusterKind.manpower]) {
    var d = DateTime(lastRecorded.year, lastRecorded.month, lastRecorded.day + 1);
    var n = 0;
    while (d.isBefore(_today) || d.isAtSameMomentAs(_today)) {
      if (kind == MusterKind.workshop ||
          (d.weekday != DateTime.saturday && d.weekday != DateTime.sunday)) {
        n++;
      }
      d = DateTime(d.year, d.month, d.day + 1);
    }
    return n;
  }

  /// Shows what is already recorded for the selected kind and PO, so opening
  /// the sheet tells you where the stretch stands instead of presenting a
  /// blank form. "Still running" only ever affected writing - it filled rows up
  /// to that day and left nothing behind saying a run was open, which is why
  /// a reopened sheet looked empty.
  List<Widget> _runBanner({
    required MusterKind kind,
    required String po,
    required void Function(DateTime from) onExtend,
  }) {
    if (po.isEmpty) return const [];
    final run = _currentRun(kind, po);
    if (run == null) return const [];

    final gap = _gapToToday(run.to, kind);
    final upToDate = gap == 0;
    final colour = upToDate ? _green : _amber;
    final label = kind == MusterKind.workshop ? 'Workshop' : 'Manpower';

    return [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colour.withAlpha(20),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colour.withAlpha(90)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(upToDate ? Icons.check_circle : Icons.pending_actions,
                size: 15, color: colour),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                  '$label recorded '
                  '${DateFormat('d MMM').format(run.from)} - '
                  '${DateFormat('d MMM').format(run.to)}'
                  '   ${run.days} day${run.days == 1 ? '' : 's'}',
                  style: GoogleFonts.spaceGrotesk(
                      color: _mc.text,
                      fontSize: 12,
                      fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 4),
          Text(
              upToDate
                  ? 'Up to date. Nothing further to record for this stretch.'
                  : '$gap ${kind == MusterKind.workshop ? 'day' : 'working day'}'
                      '${gap == 1 ? '' : 's'} since, not yet '
                      'recorded. Extend if the stretch ran on; leave it if it '
                      'stopped on ${DateFormat('d MMM').format(run.to)}.',
              style: GoogleFonts.spaceGrotesk(
                  color: _muted, fontSize: 10.5, height: 1.4)),
          if (!upToDate) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => onExtend(
                    DateTime(run.to.year, run.to.month, run.to.day + 1)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: colour.withAlpha(140)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                icon: Icon(Icons.fast_forward_rounded, size: 15, color: colour),
                label: Text('Extend to today',
                    style: GoogleFonts.spaceGrotesk(
                        color: colour,
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ]),
      ),
      const SizedBox(height: 12),
    ];
  }

  /// Names the card this entry will land on, and what is already sitting
  /// there.
  ///
  /// Cards are grouped by PO number alone, so the PO picked above is the
  /// whole answer to where a saved day turns up. The two drift apart easily:
  /// workshop defaults to the current track PO while the historical one is
  /// usually the card on screen, so a day saved against 8242390552 looks like
  /// it went nowhere when the 8242348442 card is the one being watched.
  ///
  /// Unlike [_runBanner] this shows even when nothing is recorded yet - a PO
  /// with no days is exactly the case that needs telling where to look.
  /// How full the destination PO is, live, as the day is being booked.
  ///
  /// Manpower POs are contracted in days, so they can genuinely run out — and
  /// 8242356330 did, at exactly its 38 days, while the sheet was still
  /// defaulting to it. Nothing said so: days kept being accepted against a PO
  /// with no budget left, and the overrun would only have surfaced when
  /// somebody tried to invoice it.
  ///
  /// Workshop draws a lumpsum track PO billed on actuals, which has no
  /// contracted day count to exhaust, so it gets no bar rather than an
  /// invented one.
  Widget _poCapacityBar(MusterKind kind, String po) {
    if (kind != MusterKind.manpower || po.isEmpty) {
      return const SizedBox.shrink();
    }
    final p = _positionFor(po);
    if (p == null || p.daysContracted <= 0) return const SizedBox.shrink();

    final left = p.daysLeft;
    final over = p.isOverrun;
    final colour = over || p.isExhausted
        ? _red
        : (p.isNearlyExhausted ? _amber : _green);
    final next = MusterService.instance.nextManpowerPo(_positions);
    final rollover = (p.isExhausted || over) && next != null && next != po;

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(
              over || p.isExhausted
                  ? Icons.error_outline
                  : (p.isNearlyExhausted
                      ? Icons.warning_amber_rounded
                      : Icons.check_circle_outline),
              size: 13,
              color: colour),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
                over
                    ? 'PO $po is over by ${(-left).toStringAsFixed(0)} day'
                        '${-left == 1 ? '' : 's'}'
                    : p.isExhausted
                        ? 'PO $po has no days left'
                        : '${left.toStringAsFixed(0)} of '
                            '${p.daysContracted.toStringAsFixed(0)} days left '
                            'on PO $po',
                style: GoogleFonts.spaceGrotesk(
                    color: colour,
                    fontSize: 11,
                    fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: p.fractionUsed,
            minHeight: 5,
            backgroundColor: _mc.track,
            valueColor: AlwaysStoppedAnimation(colour),
          ),
        ),
        if (rollover) ...[
          const SizedBox(height: 6),
          Text(
              'New days should go to PO $next — it is the next one in force '
              'with days remaining.',
              style: GoogleFonts.spaceGrotesk(
                  color: _amber, fontSize: 10, height: 1.4)),
        ],
        if (p.isNearlyExhausted && !rollover) ...[
          const SizedBox(height: 6),
          Text(
              'Booking a stretch longer than ${left.toStringAsFixed(0)} day'
              '${left == 1 ? '' : 's'} will overrun this PO.',
              style: GoogleFonts.spaceGrotesk(
                  color: _amber, fontSize: 10, height: 1.4)),
        ],
      ]),
    );
  }

  Widget _destinationHint(MusterKind kind, String po) {
    if (po.isEmpty) return const SizedBox.shrink();
    final isWorkshop = kind == MusterKind.workshop;
    final colour = isWorkshop ? _amber : _teal;
    // Matches the card headings verbatim, so the hint names something the
    // eye can actually find on the page behind the sheet.
    final waiting = po == kWaitingForPo;
    final title = isWorkshop
        ? 'Workshop · PO $po'
        : (waiting ? 'Waiting for PO' : 'PO $po');

    // Read off the same position lists the cards are built from, so this
    // cannot disagree with the number the card shows.
    String standing = 'Nothing recorded there yet — this starts its count.';
    if (waiting) {
      standing = 'No manpower PO has days left. The day is kept, and moves '
          'onto the new PO once it is added.';
    } else if (isWorkshop) {
      for (final w in _workshopPositions) {
        if (w.poNumber != po) continue;
        if (w.daysRecorded > 0) {
          standing = '${w.daysRecorded} day'
              '${w.daysRecorded == 1 ? '' : 's'} already recorded there.';
        }
        break;
      }
    } else {
      for (final m in _positions) {
        if (m.poNumber != po) continue;
        if (m.manDaysUsed > 0) {
          standing = '${m.manDaysUsed.toStringAsFixed(0)} man-days '
              'already used there.';
        }
        break;
      }
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colour.withAlpha(16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colour.withAlpha(70)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.subdirectory_arrow_right_rounded, size: 15, color: colour),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Goes on the "$title" card',
                style: GoogleFonts.spaceGrotesk(
                    color: _mc.text,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(standing,
                style: GoogleFonts.spaceGrotesk(
                    color: _muted, fontSize: 10.5, height: 1.4)),
          ]),
        ),
      ]),
    );
  }

  /// Days in an inclusive range - 19th to 19th is one day, not zero.
  int _daysInclusive(DateTime from, DateTime to) =>
      DateTime(to.year, to.month, to.day)
          .difference(DateTime(from.year, from.month, from.day))
          .inDays +
      1;

  String _dateLabel(DateTime from, DateTime? to,
      [Set<String> saturdays = const {},
      MusterKind kind = MusterKind.manpower]) {
    if (to == null) return DateFormat('EEE, d MMM yyyy').format(from);
    final n = _workingDays(from, to, saturdays, kind);
    final span = _daysInclusive(from, to);
    final sameYear = from.year == to.year;
    final left = DateFormat(sameYear ? 'd MMM' : 'd MMM yyyy').format(from);
    final right = DateFormat('d MMM yyyy').format(to);
    // Show both when a weekend is being skipped, so the difference between
    // the range dragged and the days actually booked is visible up front.
    final tail = (n != span)
        ? '$n working days (of $span)'
        : '$n days';
    return '$left  -  $right   ·   $tail';
  }

  Future<void> _saveRange({
    required DateTime from,
    required DateTime to,
    required int headCount,
    required String poNumber,
    String? projectName,
    String? notes,
    MusterKind kind = MusterKind.manpower,
    Set<String> saturdaysWorked = const {},
    Set<String>? onlyDays,
  }) async {
    try {
      final n = await MusterService.instance.saveRange(
        from: from,
        to: to,
        headCount: headCount,
        poNumber: poNumber,
        projectName: projectName,
        notes: notes,
        kind: kind,
        saturdaysWorked: saturdaysWorked,
        onlyDays: onlyDays,
      );
      // Zero is a real outcome, and now usually means the calendar was
      // cleared rather than that the range fell on a weekend.
      if (n == 0) {
        _snack('Nothing recorded - no days are ticked. '
            'Pick the days on the calendar, then save.');
        return;
      }
      _snack('$n ${n == 1 ? 'day' : 'days'} recorded');
      // No _load() here, or anywhere below: the service notified on write and
      // _onMusterChanged is already reloading. Calling it again just fetches
      // the same rows twice.
    } catch (e) {
      _snack('Could not save: $e', error: true);
    }
  }

  Future<void> _save(MusterDay day) async {
    try {
      await MusterService.instance.save(day);
      _snack('Day recorded');
    } catch (e) {
      _snack('Could not save: $e', error: true);
    }
  }

  Future<void> _delete(MusterDay day) async {
    if (day.id == null) return;
    try {
      if (day.kind == MusterKind.other) {
        await MusterService.instance.deleteEntry(day.id!);
        _snack('Entry removed');
      } else {
        await MusterService.instance.delete(day.id!);
        _snack('Day removed');
      }
    } catch (e) {
      _snack('Could not remove: $e', error: true);
    }
  }

  static String _key(DateTime d) => d.toIso8601String().split('T').first;

  /// Head count already recorded per day on [po], manpower only.
  Map<String, int> _recordedOn(String po) => {
        for (final d in _days)
          if (d.kind == MusterKind.manpower && d.poNumber.trim() == po.trim())
            _key(d.date): d.headCount,
      };

  /// '18 Nov' or '18 Nov – 23 Nov' for a sorted list of 'YYYY-MM-DD' days.
  static String _span(List<String> days) {
    if (days.isEmpty) return 'none';
    String f(String k) => DateFormat('d MMM').format(DateTime.parse(k));
    return days.length == 1 ? f(days.first) : '${f(days.first)} – ${f(days.last)}';
  }

  /// The PO to roll onto once [po] is used up: the next manpower PO in force
  /// with days left, other than [po].
  String? _nextAfter(String po) => MusterService.instance
      .nextManpowerPo(_positions.where((p) => p.poNumber != po).toList());

  /// Which days go on which PO. When the booking fits, all on [po]. When it
  /// runs past the PO's last day, asks: put the rest on the next PO, put
  /// everything on this one anyway, or stop. Null when cancelled.
  Future<List<(String, Set<String>)>?> _planRollover(
      String po, Set<String> days, int headCount) async {
    final p = _positionFor(po);
    if (p == null || !p.isComplete || headCount <= 0) return [(po, days)];
    final split = MusterService.splitBooking(
      days: days,
      headCount: headCount,
      daysLeft: p.daysLeft,
      recordedOnPo: _recordedOn(po),
    );
    if (split.rest.isEmpty) return [(po, days)];
    final fit = split.fits.length;
    final first = {...split.again, ...split.fits};
    final rest = split.rest.toSet();
    final left = p.daysLeft < 0 ? 0 : p.daysLeft;
    // No next PO: the rest wait for one ([kWaitingForPo]) rather than
    // overrunning this one (the owner, 10 Dec 2026).
    final realNext = _nextAfter(po);
    final next = realNext ?? kWaitingForPo;
    final nextPos = realNext == null ? null : _positionFor(realNext);
    final nextUnset = nextPos != null && !nextPos.isComplete;
    String d(int n) => '$n day${n == 1 ? '' : 's'}';

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _mc.panel,
        title: Text('PO $po has ${d(left.round())} left',
            style: GoogleFonts.spaceGrotesk(
                color: _mc.text, fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
            'You are booking ${d(fit + rest.length)} not yet recorded'
            '${headCount > 1 ? ' × $headCount people' : ''}.\n'
            '${fit == 0 ? 'None fit on PO $po.' : 'Fit on PO $po: ${_span(split.fits)} (${d(fit)}).'}\n'
            'Past its last day: ${_span(split.rest)} (${d(rest.length)}).\n\n'
            '${realNext == null ? 'There is no next manpower PO with days left. The rest can wait for a PO: they stay in the muster, and move onto the new PO once it is added.' : 'The rest can go on PO $next, the next one in force.${nextUnset ? ' Its contracted days are not set yet: set them in the PO Tracker (Edit on its card).' : ''}'}',
            style: GoogleFonts.spaceGrotesk(color: _mc.textSoft, fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel', style: GoogleFonts.spaceGrotesk(color: _muted))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'all'),
              child: Text('All on $po anyway',
                  style: GoogleFonts.spaceGrotesk(color: _amber))),
          if (realNext == null && fit > 0)
            TextButton(
                onPressed: () => Navigator.pop(ctx, 'fit'),
                child: Text('Only the ${d(fit)} that fit',
                    style: GoogleFonts.spaceGrotesk(color: _muted))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'split'),
              child: Text(
                  realNext == null
                      ? '${fit == 0 ? 'All' : '${d(fit)} on $po, rest'} waiting for PO'
                      : '${fit == 0 ? 'All' : '${d(fit)} on $po, rest'} on $next',
                  style: GoogleFonts.spaceGrotesk(
                      color: _teal, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    return switch (choice) {
      'all' => [(po, days)],
      'split' => [(po, first), (next, rest)],
      'fit' => [(po, first)],
      _ => null,
    };
  }

  /// Saves manpower days PO by PO, then says plainly what was recorded where
  /// — or, if it failed, shows the reason in a box that stays until read.
  Future<void> _saveManpowerPlan(
    List<(String, Set<String>)> plan, {
    required int headCount,
    String? projectName,
    String? notes,
  }) async {
    final done = <String>[];
    // Counted before saving: the save reloads the register underneath us.
    final already = {
      for (final (po, days) in plan)
        po: days.where(_recordedOn(po).containsKey).length,
    };
    try {
      for (final (po, days) in plan) {
        if (days.isEmpty) continue;
        final sorted = days.toList()..sort();
        final n = await MusterService.instance.saveRange(
          from: DateTime.parse(sorted.first),
          to: DateTime.parse(sorted.last),
          headCount: headCount,
          poNumber: po,
          projectName: projectName,
          notes: notes,
          kind: MusterKind.manpower,
          onlyDays: days,
        );
        // A day already on the PO was corrected, not added — say so, or a
        // re-save reads as new days that the PO count then fails to show.
        final again = already[po] ?? 0;
        final fresh = n - again;
        done.add('$fresh new day${fresh == 1 ? '' : 's'}'
            '${again > 0 ? ' ($again already there, updated)' : ''} on PO $po');
      }
      _snack(done.isEmpty
          ? 'Nothing recorded - no days are ticked.'
          : 'Recorded ${done.join(' and ')}');
    } catch (e) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _mc.panel,
          title: Text('Not saved',
              style: GoogleFonts.spaceGrotesk(
                  color: _red, fontSize: 16, fontWeight: FontWeight.w800)),
          content: Text(
              '${done.isEmpty ? 'Nothing was recorded.' : 'Recorded ${done.join(' and ')}, then it stopped.'}\n\n'
              'The database said: $e',
              style: GoogleFonts.spaceGrotesk(color: _mc.textSoft, fontSize: 12.5, height: 1.5)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('OK', style: GoogleFonts.spaceGrotesk(color: _teal))),
          ],
        ),
      );
    }
  }

  /// Saves an "other" entry — one row, or one per ticked day of a range.
  Future<void> _saveOther(MusterDay entry, Set<String>? days) async {
    try {
      if (days == null || entry.id != null) {
        await MusterService.instance.saveEntry(entry);
        _snack('${entry.item} recorded');
      } else {
        final n = await MusterService.instance.saveEntries(entry, days);
        _snack(n == 0
            ? 'Nothing recorded - no days are ticked.'
            : '${entry.item} recorded on $n day${n == 1 ? '' : 's'}');
      }
    } catch (e) {
      final msg = e.toString();
      _snack(
          msg.contains('PGRST205') || msg.contains('does not exist')
              ? 'Other entries need the setup step first: run '
                  '20261113090000_muster_entries.sql in Supabase.'
              : 'Could not save: $e',
          error: true);
    }
  }

  /// Item, quantity and rate for an "other" entry, with the usual items one
  /// tap away.
  List<Widget> _otherFields(
    TextEditingController item,
    TextEditingController qty,
    TextEditingController rate,
    void Function(void Function()) setSheet,
  ) {
    const suggestions = [
      'Office / porta cabin',
      'Conference hall',
      'Food coupons',
      'Bisleri water 20L',
      'Weigh bridge',
      'Visitor',
      'Fuel',
    ];
    InputDecoration deco(String hint, {String? prefix}) => InputDecoration(
          hintText: hint,
          prefixText: prefix,
          prefixStyle: GoogleFonts.spaceGrotesk(color: _muted, fontSize: 13),
          hintStyle: GoogleFonts.spaceGrotesk(color: _muted, fontSize: 13),
          filled: true,
          isDense: true,
          fillColor: _mc.field.withAlpha(160),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide:
                  BorderSide(color: _mc.edge.withAlpha(90))),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide:
                  BorderSide(color: _mc.edge.withAlpha(90))),
        );
    final style = GoogleFonts.spaceGrotesk(color: _mc.text, fontSize: 13);
    final q = double.tryParse(qty.text.trim()) ?? 0;
    final r = double.tryParse(rate.text.trim().replaceAll(',', ''));
    return [
      TextField(
        controller: item,
        style: style,
        decoration: deco('What was it? e.g. Conference hall'),
        onChanged: (_) => setSheet(() {}),
      ),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in suggestions)
            GestureDetector(
              onTap: () => setSheet(() => item.text = s),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: item.text == s
                      ? _otherColour.withAlpha(40)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: item.text == s
                          ? _otherColour
                          : _mc.edge.withAlpha(70)),
                ),
                child: Text(s,
                    style: GoogleFonts.spaceGrotesk(
                        color: item.text == s ? _otherColour : _mc.textSoft,
                        fontSize: 11,
                        fontWeight: FontWeight.w600)),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: TextField(
            controller: qty,
            style: style,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: deco('Quantity', prefix: 'Qty  '),
            onChanged: (_) => setSheet(() {}),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: rate,
            style: style,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: deco('Rate (optional)', prefix: '₹  '),
            onChanged: (_) => setSheet(() {}),
          ),
        ),
      ]),
      const SizedBox(height: 6),
      Align(
        alignment: Alignment.centerLeft,
        child: Text(
            r == null
                ? 'A record of the day. Not added to any programme cost — '
                    'NATRAX charges go in Manual Entry → Other Services.'
                : '${_qty(q)} × ${_inr.format(r)} = ${_inr.format(q * r)} per day. '
                    'A record only; not added to programme cost.',
            style: GoogleFonts.spaceGrotesk(
                color: _muted, fontSize: 11, height: 1.4)),
      ),
    ];
  }
}

/// What "Fill from sessions" reads besides the register: the track sessions
/// (null with [error] set when they could not be read) and the day notes.
class _FillInputs {
  final List<SessionDay>? sessions;
  final String? error;
  final List<DayNote> notes;
  const _FillInputs({this.sessions, this.error, this.notes = const []});
}
