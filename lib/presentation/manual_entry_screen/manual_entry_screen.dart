import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/app_export.dart';
import '../../services/billing_baseline.dart';
import '../../services/day_entries_service.dart';
import '../../services/engineer_auth_service.dart';
import '../../services/excel_backup_downloader.dart';
import '../../services/offline_queue_service.dart';
import '../../services/track_cost_rules.dart';
import '../../services/project_catalog.dart';
import '../../services/natrax_rate_card.dart';
import '../../services/project_manager.dart';
import '../../services/session_log_service.dart';
import '../../services/supabase_service.dart';
import '../../services/track_venue_catalog.dart';
import '../../services/venue_manager.dart';
import '../../theme/app_theme.dart';
import 'manual_entry_display.dart';

// ─── NATRAX Other Service model ───────────────────────────────────────────────

enum ServiceInputType {
  perDay,    // in/out date → days × rate
  perQty,    // simple quantity field
  evCharger, // kWh input → kWh × rate
  deadWeight // in/out date + weight (tons) + bags count
}

class _NatraxService {
  final String code;
  final String name;
  final String unit;
  final double rate;
  final ServiceInputType inputType;
  const _NatraxService(this.code, this.name, this.unit, this.rate, this.inputType);
}

/// A charge NATRAX have billed that is not on the S01-S16 rate card.
///
/// [_ManualEntryScreenState._services] is a `const` list compiled into the
/// bundle, so the first time NATRAX bill something new there is no way to log
/// it until the app ships again. Bisleri water was the last one: it sat on the
/// utilisation sheets with no rate against it until an invoice line settled
/// what it cost, and it then needed a code change, a release and a version
/// bump to become enterable.
///
/// A custom charge is the SAME row in `session_additional_services` - name,
/// quantity and rate - with those three typed by hand instead of read off the
/// card. Nothing downstream needs teaching about it: the fifteen screens and
/// reports that read that table already treat `service_name` as free text.
///
/// Deliberately not written to `additional_services_catalog`. That table
/// exists and is seeded, but nothing in the app reads it and `authenticated`
/// holds SELECT on it only, so a write would be refused. Making the catalogue
/// live is a separate piece of work.
class _CustomCharge {
  final nameCtrl = TextEditingController();
  final qtyCtrl  = TextEditingController();
  final rateCtrl = TextEditingController();
  final noteCtrl = TextEditingController();

  String get name => nameCtrl.text.trim();
  String get note => noteCtrl.text.trim();
  double get qty  => double.tryParse(qtyCtrl.text.replaceAll(',', '').trim()) ?? 0;
  double get rate => double.tryParse(rateCtrl.text.replaceAll(',', '').trim()) ?? 0;

  /// What the screen shows. `total_cost` on the row is
  /// `GENERATED ALWAYS AS (quantity * rate) STORED`, so the database works the
  /// figure out itself - this has to be that same product and nothing else, or
  /// the receipt and the invoice disagree.
  double get total => qty * rate;

  /// Ready to save. A charge with no name cannot be matched to an invoice
  /// line months later, and one at zero quantity or zero rate adds nothing.
  bool get isComplete => name.isNotEmpty && qty > 0 && rate > 0;

  /// Typed into, but not finished. The save is blocked on these rather than
  /// quietly dropping them: a half-filled row is money somebody meant to log,
  /// and silently losing it is how a month comes up short.
  bool get isStarted =>
      name.isNotEmpty ||
      qtyCtrl.text.trim().isNotEmpty ||
      rateCtrl.text.trim().isNotEmpty;

  void dispose() {
    nameCtrl.dispose();
    qtyCtrl.dispose();
    rateCtrl.dispose();
    noteCtrl.dispose();
  }
}

// ─── Screen ───────────────────────────────────────────────────────────────────

/// Stands in for the database in a widget test: the sessions the screen reads,
/// and a record of what Save would have inserted. Never set by the app, which
/// constructs the screen with no hooks and reads and writes Supabase as before.
@visibleForTesting
class ManualEntryTestHooks {
  ManualEntryTestHooks({List<Map<String, dynamic>>? sessions, this.engineerId = 'test-engineer'})
      : sessions = sessions ?? [];

  /// Every session "in the database". Saved rows are added here too, so the
  /// next same-day lookup sees them exactly as it would see a real insert.
  final List<Map<String, dynamic>> sessions;
  final String engineerId;

  /// One list of rows per Save, in the order saved.
  final List<List<Map<String, dynamic>>> inserted = [];
}

class ManualEntryScreen extends StatefulWidget {
  const ManualEntryScreen({super.key, this.testHooks});

  /// Tests only. See [ManualEntryTestHooks].
  final ManualEntryTestHooks? testHooks;

  @override
  State<ManualEntryScreen> createState() => _ManualEntryScreenState();
}

class _ManualEntryScreenState extends State<ManualEntryScreen>
    with TickerProviderStateMixin {
  // Tab: 0 = Track Session, 1 = Other Services
  int _activeTab = 0;

  // ── Track Session fields ─────────────────────────────────────────────────
  final _formKey    = GlobalKey<FormState>();
  final _notesCtrl  = TextEditingController();
  final _hrsCtrl    = TextEditingController();
  final _minsCtrl   = TextEditingController();
  final _costCtrl   = TextEditingController();

  /// True once the engineer has typed into the cost box themselves.
  ///
  /// Without this the box is write-only from the app's side: [_recalcCost]
  /// assigns to it unconditionally, so a typed figure lasted only until the
  /// next recalculation — a keystroke in Hours, a time pick, a change of
  /// track or date, or, worst of all, the same-day lookup landing from the
  /// server a second later with nobody touching the screen. A charge NATRAX
  /// billed outside the rate card (T7 Curve, a one-off trial) therefore
  /// sometimes saved and sometimes silently reverted to the computed price.
  ///
  /// Set from the field's `onChanged`, which only fires for real keystrokes —
  /// assigning to a TextEditingController does not trigger it, so the app
  /// cannot mistake its own writes for the engineer's.
  bool _costEdited = false;

  String _trackCode = 'T3W';
  String _trackName = 'T3 Wet Braking Track';
  DateTime _date    = DateTime.now();
  // Start and end open equal, so the slot on screen (none) matches the empty
  // Hours / Minutes boxes. They used to open an hour apart with the boxes
  // still empty, so the summary showed a 1-hour slot beside "0h 0m". Opening
  // at a real hour instead would make one press of Save log an hour nobody
  // ran; at zero, Save asks for a duration first.
  TimeOfDay _start  = TimeOfDay.now();
  TimeOfDay _end    = TimeOfDay.now();
  String _status    = 'completed';
  bool _savingTrack = false;

  /// Runs after the first on the same track and date, each with its own in
  /// and out time (27 Nov 2026: "multiple entry option for the same track
  /// for the same date"). Run 1 stays the start / end / hours fields above,
  /// so a single run is entered exactly as before. Each run saves as its own
  /// session, so it can be set against NATRAX's gate log run for run; the
  /// day is priced as a whole either way.
  final List<({TimeOfDay start, TimeOfDay end})> _moreRuns = [];

  static int _minsOf(TimeOfDay s, TimeOfDay e) =>
      TrackCostRules.minutesBetween(s.hour * 60 + s.minute, e.hour * 60 + e.minute);

  /// Run 1's minutes: the hours and minutes boxes, which the start / end
  /// pickers fill but which can also be typed.
  int get _run1Mins =>
      (int.tryParse(_hrsCtrl.text) ?? 0) * 60 + (int.tryParse(_minsCtrl.text) ?? 0);

  /// Every run's minutes, run 1 first.
  List<int> get _allRunMins =>
      [_run1Mins, for (final r in _moreRuns) _minsOf(r.start, r.end)];

  /// The whole entry: every run added up.
  int get _entryMins => _allRunMins.fold(0, (a, b) => a + b);

  /// What each run costs, in order, against what the day already carries.
  /// Their sum is exactly what the whole entry costs, because each run's
  /// price is the day's cost with it less the day's cost without it.
  List<double> _runCosts() {
    final track = _tracks.firstWhere((t) => t['code'] == _trackCode, orElse: () => _tracks.first);
    final rate = track['rate'] as double;
    final minHrs = track['minHrs'] as double;
    final blockHrs = track['blockHrs'] as double?;
    var sameM = _sameDayMinutes;
    var sameC = _sameDayCost;
    final out = <double>[];
    for (final m in _allRunMins) {
      double c;
      if (m <= 0) {
        c = 0;
      } else if (blockHrs != null) {
        c = TrackCostRules.exclusiveCost(
              totalMinutes: sameM + m, blockPrice: rate, blockHours: blockHrs) -
            sameC;
        if (c < 0) c = 0;
      } else {
        c = TrackCostRules.marginalCost(
          entryMinutes: m,
          sameDayMinutes: sameM,
          sameDayCost: sameC,
          rate: rate,
          minHours: minHrs,
          siblingCeilHours: _siblingCeilHours,
        );
      }
      out.add(c);
      sameM += m;
      sameC += c;
    }
    return out;
  }

  void _addRun() {
    final last = _moreRuns.isEmpty ? _end : _moreRuns.last.end;
    final startMin = (last.hour * 60 + last.minute + 15) % TrackCostRules.minutesInDay;
    final endMin = (startMin + 30) % TrackCostRules.minutesInDay;
    setState(() => _moreRuns.add((
          start: TimeOfDay(hour: startMin ~/ 60, minute: startMin % 60),
          end: TimeOfDay(hour: endMin ~/ 60, minute: endMin % 60),
        )));
    _recalcCost();
  }

  Future<void> _pickRunTime(int i, bool isStart) async {
    final r = _moreRuns[i];
    final p = await _askTime(isStart ? r.start : r.end);
    if (p == null) return;
    setState(() => _moreRuns[i] =
        isStart ? (start: p, end: r.end) : (start: r.start, end: p));
    _recalcCost();
  }

  /// Two runs that overlap cannot both have happened on one track: the gate
  /// logs one at a time. Returns a message naming them, or null.
  String? _overlapProblem() {
    final runs = <(int, int, int)>[
      (1, _start.hour * 60 + _start.minute, _run1Mins),
      for (var i = 0; i < _moreRuns.length; i++)
        (i + 2, _moreRuns[i].start.hour * 60 + _moreRuns[i].start.minute,
            _allRunMins[i + 1]),
    ];
    for (var a = 0; a < runs.length; a++) {
      for (var b = a + 1; b < runs.length; b++) {
        final (na, sa, ma) = runs[a];
        final (nb, sb, mb) = runs[b];
        if (sa < sb + mb && sb < sa + ma) return 'Run $na and run $nb overlap — check their times.';
      }
    }
    return null;
  }

  /// Already-booked minutes on the same track + date in the DB.
  /// Used to apply the minimum booking charge correctly across multiple entries.
  int _sameDayMinutes = 0;

  /// Already-booked cost (excl. GST) on the same track + date in the DB.
  /// Used to compute the incremental cost of a new entry.
  double _sameDayCost = 0.0;

  /// Whole billable hours already taken on the OTHER surface of the same
  /// track on this date - see [_minGroups]. Each surface rounds up on its
  /// own; this is the part of the day's minimum they have already covered
  /// between them, so it is counted in hours, not minutes.
  double _siblingCeilHours = 0.0;

  /// Display only: the sibling surface's minutes that day, so the line
  /// beside the duration can say what is on it. Never used in the price.
  int _siblingMinutes = 0;

  /// True while fetching the same-day total from Supabase.
  bool _loadingDayTotal = false;

  /// The programme this track session bills to.
  ///
  /// It used to be read straight off ProjectManager at save time with nothing
  /// on screen to say so, which meant an entry could be booked to whichever
  /// project happened to be selected elsewhere without the person entering it
  /// ever seeing which. It is now shown, and can be changed here.
  String _trackProject = 'Mahindra EV PoC';

  // ── Other Services fields ────────────────────────────────────────────────
  final Map<String, int>      _svcQty     = {}; // perQty → count/units
  final Map<String, DateTime> _svcInDate  = {}; // perDay → in date
  final Map<String, DateTime> _svcOutDate = {}; // perDay → out date
  final Map<String, double>   _svcKwh     = {}; // evCharger → kWh
  final Map<String, double>   _svcTons    = {}; // deadWeight → tons
  final Map<String, int>      _svcBags    = {}; // deadWeight → no. of bags
  final Map<String, TextEditingController> _qtyControllers = {};
  final Map<String, TextEditingController> _kwhControllers = {};
  final Map<String, TextEditingController> _tonsControllers = {};
  final Map<String, TextEditingController> _bagsControllers = {};
  DateTime _svcDate = DateTime.now();
  String _svcProject = 'Mahindra EV PoC';
  bool _savingSvc = false;

  /// Charges typed by hand because they are not on the rate card. See
  /// [_CustomCharge]. Empty until somebody adds one, so the tab looks exactly
  /// as it did before for anyone who never needs this.
  final List<_CustomCharge> _customCharges = [];

  // ── Offline / connectivity ────────────────────────────────────────────────
  bool _isOnline = true;
  int _pendingCount = 0;
  StreamSubscription<List<QueuedEntry>>? _queueSub;

  // ── Recent entries ────────────────────────────────────────────────────────
  List<Map<String, dynamic>> _recentEntries = [];
  bool _loadingEntries = true;

  // ── Today's entries (all sessions on the selected date) ───────────────────
  /// All sessions saved for the current _date, shown in the sidebar so the
  /// user can see exactly what's been logged while making a new entry.
  List<Map<String, dynamic>> _todayEntries = [];
  bool _loadingTodayEntries = false;

  // ── NATRAX tracks ─────────────────────────────────────────────────────────
  // Which proving ground the entry is for. Defaults to NATRAX, where every
  // session logged so far ran.
  String _venueKey = TrackVenueCatalog.defaultVenueKey;

  TrackVenue get _venue => TrackVenueCatalog.resolve(_venueKey);

  /// Layouts for the selected venue.
  List<Map<String, dynamic>> get _tracks =>
      _venueKey == 'coastt' ? _coasttTracks : _natraxTracks;

  /// NATRAX rate card. Held in [NatraxRateCard] so the reconciliation reads
  /// the very same figures as this form — a second copy of a rate card is
  /// how T8 and T11 once held each other's rate. Where every rate and every
  /// minimum comes from is documented there.
  static const _natraxTracks = NatraxRateCard.tracks;

  /// Every track code sharing this entry's day minimum, itself included.
  ///
  /// The grouping and the whole cost rule live in [TrackCostRules], which is
  /// pure and covered by test/track_cost_rules_test.dart. They used to sit
  /// here inside the widget, where no test could reach them.
  List<String> get _minGroupCodes => TrackCostRules.groupFor(_trackCode);

  // CoASTT Coimbatore. Specs come from the CoASTT deck; rates are 0 because
  // that deck states none, and the summary reads "not recorded" rather than
  // printing the zero as though it were a price.
  static const _coasttTracks = [
    {'code': 'CO-INT', 'name': 'International Circuit',  'rate': 0.0, 'minHrs': 1.0},
    {'code': 'CO-NAT', 'name': 'National Circuit',       'rate': 0.0, 'minHrs': 1.0},
    {'code': 'CO-HND', 'name': 'Handling Circuit',       'rate': 0.0, 'minHrs': 1.0},
    {'code': 'CO-EV',  'name': 'EV Testing Track',       'rate': 0.0, 'minHrs': 1.0},
  ];

  // ── NATRAX Other Services (from rate card) ────────────────────────────────
  static const _services = [
    _NatraxService('WORKSHOP', 'Continuous Workshop Flat Rate', 'Per Day',     5000,  ServiceInputType.perDay),
    _NatraxService('S01',  'Weigh Bridge',                      'Per Test',    1100,  ServiceInputType.perQty),
    _NatraxService('S02',  'Weighing Pads',                     'Per Test',     600,  ServiceInputType.perQty),
    _NatraxService('S03',  'Small Workshop 2-9',                'Per Day',     9000,  ServiceInputType.perDay),
    _NatraxService('S04',  'FAT.3 Workshop',                    'Per Day',     6000,  ServiceInputType.perDay),
    _NatraxService('S05',  'Dust Tunnel Test DTT-001',          'Per Test',   26000,  ServiceInputType.perQty),
    _NatraxService('S06',  'Big Conference Hall',               'Per Day',    11000,  ServiceInputType.perDay),
    _NatraxService('S07',  'Unskilled Labour',                  'Per Day',     1100,  ServiceInputType.perDay),
    _NatraxService('S08',  'Refreshment / Lunch',               'Per Nos',      125,  ServiceInputType.perQty),
    _NatraxService('S09',  'Electricity Charges',               'Per Unit',      15,  ServiceInputType.perQty),
    _NatraxService('S10',  'Universal EV Charger',              'Per kWh',       25,  ServiceInputType.evCharger),
    _NatraxService('S11',  'Dead Weight',                       'Per Ton/Day',  200,  ServiceInputType.deadWeight),
    _NatraxService('S12',  'JCB Hiring',                        'Per Hour',    1200,  ServiceInputType.perQty),
    _NatraxService('S13',  'Sand Bags 20/50kg',                 'Per Nos/Day',  150,  ServiceInputType.perDay),
    _NatraxService('S14',  'Vbox Battery Hiring',               'Per Day',     1000,  ServiceInputType.perDay),
    _NatraxService('S15',  'Vbox 3i Hiring',                    'Per Day',    27000,  ServiceInputType.perDay),
    // Not on the original S01-S15 quotation. It appeared on the utilisation
    // sheets as "Bisleri Jar" with no rate against it, so there was nothing to
    // check the charge with; the invoice line "Other Support Services (Bisleri
    // Water 20L), 7 Unt at 67.80" settles it. Rounds to about 70 a jar.
    _NatraxService('S16',  'Bisleri Water 20L',                 'Per Unit',   67.80, ServiceInputType.perQty),
  ];


  @override
  void initState() {
    super.initState();
    _svcProject = ProjectManager.instance.activeProject;
    _trackProject = ProjectManager.instance.activeProject;
    // The booking summary reads these three boxes. Nothing used to listen to
    // them, and _recalcCost runs from onChanged without a setState, so the
    // summary kept the figures of the last rebuild while the boxes moved on.
    // Rebuilding on every change makes the summary match the fields always,
    // whoever changed them - a keystroke, a time pick, or the same-day lookup.
    _hrsCtrl.addListener(_onFieldChanged);
    _minsCtrl.addListener(_onFieldChanged);
    _costCtrl.addListener(_onFieldChanged);
    _initOffline();
    _loadRecentEntries();
    // Seed the day total for today + default track so the cost field is
    // correct from the moment the screen opens.
    WidgetsBinding.instance.addPostFrameCallback((_) => _fetchSameDayMinutes());
  }

  @override
  void dispose() {
    _queueSub?.cancel();
    _notesCtrl.dispose(); _hrsCtrl.dispose();
    _minsCtrl.dispose();  _costCtrl.dispose();
    for (final c in _qtyControllers.values)  c.dispose();
    for (final c in _kwhControllers.values)  c.dispose();
    for (final c in _tonsControllers.values) c.dispose();
    for (final c in _bagsControllers.values) c.dispose();
    for (final c in _customCharges) c.dispose();
    super.dispose();
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _initOffline() async {
    await OfflineQueueService.instance.initialize();
    _isOnline     = OfflineQueueService.instance.isOnline;
    _pendingCount = await OfflineQueueService.instance.getPendingCount();
    if (mounted) setState(() {});
    _queueSub = OfflineQueueService.instance.queueStream.listen((entries) async {
      if (mounted) {
        setState(() {
          _pendingCount = entries.length;
          _isOnline = OfflineQueueService.instance.isOnline;
        });
        if (entries.isEmpty) _loadRecentEntries();
      }
    });
  }

  Future<void> _loadRecentEntries() async {
    setState(() => _loadingEntries = true);
    final hooks = widget.testHooks;
    if (hooks != null) {
      final rows = hooks.sessions
          .where((r) =>
              (r['notes'] as String? ?? '').toLowerCase().startsWith('manual entry') ||
              r['track_code'] == 'MISC')
          .toList()
        ..sort((a, b) => (b['started_at'] as String).compareTo(a['started_at'] as String));
      setState(() {
        _recentEntries = rows.take(10).toList();
        _loadingEntries = false;
      });
      return;
    }
    try {
      // Other Services containers belong here too.
      //
      // They were reachable from nowhere: this list matched on notes starting
      // "Manual entry" and a container's notes read "Other Services Log —
      // Manual Entry", while Today's Entries drops MISC outright. So a service
      // logged against the wrong programme, or for the wrong amount, could not
      // be removed in the app at all — it took a hand-written DELETE against
      // the database. Listing them here gives them the same delete every other
      // entry has.
      final data = await SupabaseService.instance.client
          .from('engineer_sessions')
          .select()
          .or('notes.ilike.Manual entry%,track_code.eq.MISC')
          .order('started_at', ascending: false)
          .limit(10);
      if (mounted) setState(() {
        _recentEntries = List<Map<String, dynamic>>.from(data as List);
        _loadingEntries = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingEntries = false);
    }
  }

  /// Loads every track session saved for [_date], regardless of track or
  /// whether it was a manual entry. Shown in the "Today's Entries" panel
  /// so the user can see the full picture at a glance while at the track.
  /// Remove a logged session, after confirming.
  ///
  /// Deleting changes what the rest of that day costs — the day's minutes drop,
  /// so it may round down to fewer billable hours and the remaining sessions
  /// are then over-charged between them. The app cannot silently rewrite rows
  /// the user did not ask it to touch, so this says plainly what is left and
  /// what it now ought to cost, and the user re-enters to settle it.
  Future<void> _confirmDeleteEntry(Map<String, dynamic> entry) async {
    final id = entry['id'] as String?;
    if (id == null) return;
    final code = entry['track_code'] as String? ?? '';
    final mins = entry['duration_minutes'] as int? ?? 0;
    final cost = (entry['total_cost'] as num? ?? 0).toDouble();
    final started = DateTime.tryParse(entry['started_at'] as String? ?? '');
    final slot = started == null ? '' : DateFormat('HH:mm').format(started);

    // An Other Services container carries no track time, so none of the
    // day-recosting below applies to it: there is no rate to look up, and
    // firstWhere would fall through to whatever track happens to be first and
    // quote its rate at the user. Its service lines go with it on the database's
    // own cascade, so deleting the container is the whole job.
    final isServices = code == 'MISC';

    // What the day looks like once this one is gone: that track, that
    // programme, that venue, priced by the same rules as a new entry.
    final venue = TrackVenueCatalog.resolve(entry['venue'] as String?);
    final venueTracks = venue.key == 'coastt' ? _coasttTracks : _natraxTracks;
    final track = venueTracks.cast<Map<String, dynamic>?>().firstWhere(
        (t) => t!['code'] == code,
        orElse: () => null);
    final remainder = (isServices || track == null)
        ? null
        : deleteRemainderText(
            dayEntries: _todayEntries,
            removed: entry,
            track: track,
            venueDb: venue.dbValue,
          );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        // Scrolls rather than overflowing: a long list or a small laptop
        // screen otherwise pushes the buttons off the bottom, out of reach.
        scrollable: true,
        backgroundColor: const Color(0xFF0A1025),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
            isServices ? 'Delete this services entry?' : 'Delete this session?',
            style: GoogleFonts.spaceGrotesk(
                color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
        content: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              isServices
                  // No cost quoted: the container carries 0 and the money sits
                  // on its service lines, so printing its total_cost would show
                  // a confident Rs 0 for an entry that is worth something.
                  ? 'Other Services  ·  '
                      '${started == null ? '' : DateFormat('d MMM yyyy').format(started)}'
                  : '$code  ·  $slot  ·  ${fmtMins(mins)}  ·  '
                      '${inrMoney(cost)}',
              style: GoogleFonts.spaceGrotesk(
                  color: Colors.white70, fontSize: 12)),
          const SizedBox(height: 12),
          if (isServices)
            Text(
                'Every service line on this entry goes with it. Nothing else '
                'is affected — services carry no track time, so no other '
                'entry is recosted.',
                style: GoogleFonts.spaceGrotesk(
                    color: _kInkMuted, fontSize: 11, height: 1.4))
          else if (remainder != null)
            Text(remainder,
                style: GoogleFonts.spaceGrotesk(
                    color: const Color(0xFFFFB547), fontSize: 11, height: 1.4))
          else
            Text('Nothing else is logged on $code that day for this programme.',
                style: GoogleFonts.spaceGrotesk(
                    color: _kInkMuted, fontSize: 11)),
          const SizedBox(height: 8),
          Text('This cannot be undone.',
              style: GoogleFonts.spaceGrotesk(
                  color: _kInkMuted, fontSize: 10)),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: GoogleFonts.spaceGrotesk(
                    color: _kInkMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Delete',
                style: GoogleFonts.spaceGrotesk(
                    color: AppTheme.error, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true) return;

    try {
      await SupabaseService.instance.client
          .from('engineer_sessions')
          .delete()
          .eq('id', id);
      _snack('Session deleted');
      SessionLogService.instance.changed();
      // Refetch the day so the next entry's cost is computed against what is
      // actually left, not against the row just removed.
      await _fetchSameDayMinutes();
      _loadRecentEntries();
      _backUpAfterEntry();
    } catch (e) {
      _snack('Could not delete: $e', error: true);
    }
  }

  Future<void> _loadTodayEntries() async {
    setState(() => _loadingTodayEntries = true);
    final hooks = widget.testHooks;
    if (hooks != null) {
      final rows = _hookRowsOnDate(hooks)
          .where((r) => r['track_code'] != 'MISC')
          .toList()
        ..sort((a, b) => (a['started_at'] as String).compareTo(b['started_at'] as String));
      setState(() {
        _todayEntries = rows;
        _loadingTodayEntries = false;
      });
      return;
    }
    try {
      final dayStart = DateTime(_date.year, _date.month, _date.day);
      final dayEnd   = dayStart.add(const Duration(days: 1));
      final data = await SupabaseService.instance.client
          .from('engineer_sessions')
          .select()
          .gte('started_at', dayStart.toIso8601String())
          .lt('started_at',  dayEnd.toIso8601String())
          .neq('track_code', 'MISC')   // exclude Other Services containers
          .order('started_at', ascending: true);
      if (mounted) setState(() {
        _todayEntries = List<Map<String, dynamic>>.from(data as List);
        _loadingTodayEntries = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingTodayEntries = false);
    }
  }

  // ── Track session helpers ─────────────────────────────────────────────────

  /// Fetches already-booked minutes and cost on this track + date and then
  /// recomputes the cost for the current entry. Called whenever _date or
  /// _trackCode changes so the minimum-hours rule is applied per day, not
  /// per individual entry.
  /// Test hook rows started on [_date], as the date-range queries select.
  List<Map<String, dynamic>> _hookRowsOnDate(ManualEntryTestHooks hooks) {
    final dayStart = DateTime(_date.year, _date.month, _date.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    return hooks.sessions.where((r) {
      final t = DateTime.tryParse(r['started_at'] as String? ?? '');
      return t != null && !t.isBefore(dayStart) && t.isBefore(dayEnd);
    }).toList();
  }

  Future<void> _fetchSameDayMinutes() async {
    setState(() => _loadingDayTotal = true);
    try {
      final dayStart = DateTime(_date.year, _date.month, _date.day);
      final dayEnd   = dayStart.add(const Duration(days: 1));
      final hooks = widget.testHooks;
      final list = hooks != null
          ? _hookRowsOnDate(hooks)
              .where((r) => _minGroupCodes.contains(r['track_code']))
              .toList()
          : List<Map<String, dynamic>>.from(await SupabaseService.instance.client
              .from('engineer_sessions')
              .select('track_code, duration_minutes, total_cost, project_name, venue')
              .inFilter('track_code', _minGroupCodes)
              .gte('started_at', dayStart.toIso8601String())
              .lt('started_at', dayEnd.toIso8601String()) as List);
      // The minimum is charged once per programme per track per day, not
      // once per track. Each PoC is invoiced separately, so letting one
      // programme's session satisfy another's minimum would make one invoice
      // quietly subsidise the other and neither would reconcile. track_code
      // is unique per venue, not globally, so an unscoped match would let a
      // CoASTT layout sharing a code count towards a NATRAX day. Minutes on
      // the OTHER surface of the same track are kept per code so each rounds
      // up on its own before the day's shared minimum is tested.
      //
      // That loop lived here; it is sameDayTotals now, unchanged, so the
      // delete dialog can price what is left by the very same rules
      // (test/manual_entry_display_test.dart).
      final totals = sameDayTotals(list,
          trackCode: _trackCode, project: _trackProject, venueDb: _venue.dbValue);
      if (mounted) {
        setState(() {
          _sameDayMinutes   = totals.minutes;
          _sameDayCost      = totals.cost;
          _siblingCeilHours = totals.siblingCeilHours;
          _siblingMinutes   = totals.siblingMinutesTotal;
          _loadingDayTotal  = false;
        });
        _recalcCost();
        // Refresh the Today's Entries panel at the same time.
        _loadTodayEntries();
      }
    } catch (_) {
      if (mounted) setState(() => _loadingDayTotal = false);
    }
  }

  /// Computes the incremental cost for THIS entry, respecting the per-day
  /// minimum-hours rule across all sessions already saved for the same track
  /// and date.
  ///
  /// Logic:
  ///   dayTotal = _sameDayMinutes + thisEntryMins
  ///   billableDay = max(dayTotal, minHrs × 60)
  ///   thisCost = billableDay × rate/60 − _sameDayCost
  ///
  /// This ensures the minimum is only charged once per track per day.
  void _recalcCost() {
    // A typed cost belongs to the engineer, not to this function. Bail out
    // before touching the box, including the clear below — losing a typed
    // figure because the duration was briefly empty is the same bug.
    if (_costEdited) return;

    // Every run on the entry, priced together as one addition to the day.
    final entryMins = _entryMins;
    if (entryMins <= 0) { _costCtrl.text = ''; return; }

    final track   = _tracks.firstWhere((t) => t['code'] == _trackCode, orElse: () => _tracks.first);
    final rate    = (track['rate'] as double);
    final minHrs  = (track['minHrs'] as double);
    final blockHrs = (track['blockHrs'] as double?);

    // EXCLUSIVE is a block booking, so hours and minimums do not apply: the
    // block is charged whether thirty minutes of it are used or the lot, and
    // running past one buys another. Priced against the whole day so a second
    // entry on the same block does not charge it twice.
    if (blockHrs != null) {
      final dayTotal = _sameDayMinutes + entryMins;
      final cost = TrackCostRules.exclusiveCost(
            totalMinutes: dayTotal,
            blockPrice: rate,
            blockHours: blockHrs,
          ) -
          _sameDayCost;
      // Grouped the Indian way (1,80,000). Save and the summary both strip
      // the commas before parsing, so the value read back is unchanged.
      _costCtrl.text = groupedRupees(cost < 0 ? 0 : cost);
      return;
    }

    // NATRAX bills WHOLE HOURS, rounded up, per track per day. Verified
    // against invoice INV/26-27/205 (April 2026): 30.75 h of wet braking
    // across nine days invoiced as 34 Hrs, the sum of each day rounded up.
    //
    // Billing the fraction under-charged every part-hour day - 2.35 h was
    // quoted as Rs 49,350 where NATRAX will invoice 3 Hrs at Rs 63,000.
    //
    // The MINIMUM belongs to the group, not to this surface (see [_minGroups]).
    // Each surface rounds up on its own, and only the shortfall the group has
    // not already covered between them is added here. For a track with no
    // sibling this reduces to max(ceil(day), minHrs) - unchanged behaviour.
    //
    // Order caveat: if the sibling surface is entered AFTER this one, this
    // entry has already absorbed the shortfall and the day can come out an
    // hour long. The day total is what NATRAX invoices, so on a wet+dry day
    // enter whichever surface ran first, first.
    // All of this lives in TrackCostRules, which is pure and under test in
    // test/track_cost_rules_test.dart. It used to be inline here, where no
    // test could reach it - which is how a flat 25,000 rate, fraction
    // billing and a per-entry minimum all shipped unnoticed.
    final cost = TrackCostRules.marginalCost(
      entryMinutes: entryMins,
      sameDayMinutes: _sameDayMinutes,
      sameDayCost: _sameDayCost,
      rate: rate,
      minHours: minHrs,
      siblingCeilHours: _siblingCeilHours,
    );
    _costCtrl.text = groupedRupees(cost);
  }

  void _recalcFromTime() {
    final s = _start.hour * 60 + _start.minute;
    final e = _end.hour   * 60 + _end.minute;
    final diff = TrackCostRules.minutesBetween(s, e);
    if (diff > 0) {
      _hrsCtrl.text  = (diff ~/ 60).toString();
      _minsCtrl.text = (diff % 60).toString();
    } else {
      // Start == end is no time at all. Leaving the boxes as they were kept
      // an old duration under a slot that no longer has one.
      _hrsCtrl.clear();
      _minsCtrl.clear();
    }
    _recalcCost();
  }

  /// Hours or Minutes typed: run 1's end follows, so the slot on screen is
  /// the one that saves (`ended_at` is start + the typed duration).
  void _onDurationTyped() {
    final endMin = (_start.hour * 60 + _start.minute + _run1Mins) % TrackCostRules.minutesInDay;
    setState(() => _end = TimeOfDay(hour: endMin ~/ 60, minute: endMin % 60));
    _recalcCost();
  }

  /// Time pickers open on the keyboard entry, not the clock face: the times
  /// come off a gate log, and typing 09:41 is quicker than dragging to it.
  Future<TimeOfDay?> _askTime(TimeOfDay initial) => showTimePicker(
        context: context,
        initialTime: initial,
        initialEntryMode: TimePickerEntryMode.input,
        builder: (ctx, child) => Theme(
          data: Theme.of(ctx).copyWith(colorScheme: const ColorScheme.dark(
              primary: Color(0xFF00F3FF), surface: Color(0xFF0A1025))),
          child: child!,
        ),
      );

  Future<void> _pickDate() async {
    final p = await showDatePicker(
      context: context, initialDate: _date,
      firstDate: DateTime(2020), lastDate: DateTime.now(),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(colorScheme: const ColorScheme.dark(
            primary: Color(0xFFFF9500), surface: Color(0xFF0A1025))),
        child: child!,
      ),
    );
    if (p != null) {
      setState(() => _date = p);
      _fetchSameDayMinutes();
    }
  }

  Future<void> _pickSvcDate() async {
    final p = await showDatePicker(
      context: context, initialDate: _svcDate,
      firstDate: DateTime(2020), lastDate: DateTime.now(),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(colorScheme: const ColorScheme.dark(
            primary: Color(0xFFFF9500), surface: Color(0xFF0A1025))),
        child: child!,
      ),
    );
    if (p != null) setState(() => _svcDate = p);
  }

  Future<void> _pickTime(bool isStart) async {
    final p = await _askTime(isStart ? _start : _end);
    if (p == null) return;
    setState(() {
      if (isStart) {
        _start = p;
      } else {
        _end = p;
      }
    });
    _recalcFromTime();
  }

  Future<void> _saveTrackEntry() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final runMins = _allRunMins;
    for (var i = 0; i < runMins.length; i++) {
      if (runMins[i] <= 0) {
        _snack(runMins.length == 1 ? 'Enter the start and end times first' : 'Run ${i + 1} has no duration',
            error: true);
        return;
      }
      // A typo in the hours box could otherwise bill a 99-hour session. The
      // time pickers cannot produce this - it only comes from typing.
      if (runMins[i] > TrackCostRules.minutesInDay) {
        _snack('That is longer than a day - check the hours', error: true);
        return;
      }
    }
    final overlap = runMins.length > 1 ? _overlapProblem() : null;
    if (overlap != null) {
      _snack(overlap, error: true);
      return;
    }
    // Each run's own price, in order; if the total was typed over, it is
    // shared out in the same proportions so the runs still add up to it.
    final computed = _runCosts();
    final computedTotal = computed.fold<double>(0, (a, b) => a + b);
    final entered = double.tryParse(_costCtrl.text.replaceAll(',', '')) ?? computedTotal;
    // Typed AND different. Typing the card's own figure back in changes no
    // money, so marking that row would only stop future repricing for nothing.
    final costTyped = _costEdited && (entered - computedTotal).abs() >= 0.5;
    final costs = <double>[
      for (var i = 0; i < computed.length; i++)
        (entered - computedTotal).abs() < 0.5
            ? computed[i]
            : (computedTotal > 0
                ? computed[i] * entered / computedTotal
                : (i == 0 ? entered : 0)),
    ];
    setState(() => _savingTrack = true);
    final hooks = widget.testHooks;
    try {
      final engineerId = hooks != null
          ? hooks.engineerId
          : EngineerAuthService.instance.currentUser?.id;
      if (engineerId == null) throw Exception('Not signed in');
      final track     = _tracks.firstWhere((t) => t['code'] == _trackCode);
      final starts = [_start, for (final r in _moreRuns) r.start];
      final cardRate = track['rate'] as double;
      // The marker has to sit between the prefix and the comment: Manual
      // Entry finds its own rows by `notes ILIKE 'Manual entry%'`, and
      // DayEntriesService.commentOf/notesWith hide and restore this segment.
      final typedMark = costTyped
          ? ' — ${DayEntriesService.typedCostMark} '
              '(card ₹${cardRate.toStringAsFixed(0)}/hr)'
          : '';
      final note = 'Manual entry$typedMark'
          '${_notesCtrl.text.isNotEmpty ? ' — ${_notesCtrl.text}' : ''}';
      final payloads = <Map<String, dynamic>>[
        for (var i = 0; i < runMins.length; i++)
          () {
            final startedAt = DateTime(
                _date.year, _date.month, _date.day, starts[i].hour, starts[i].minute);
            return <String, dynamic>{
              'engineer_id':    engineerId,
              'track_code':     _trackCode,
              'track_name':     _trackName,
              'venue':          _venue.dbValue,
              'vehicle_category':'below_3_5t',
              'booking_type':   'standard',
              'session_status': _status,
              'started_at':     startedAt.toIso8601String(),
              'ended_at':       startedAt.add(Duration(minutes: runMins[i])).toIso8601String(),
              'duration_minutes': runMins[i],
              // A typed total gets the rate that reproduces it from this run's
              // own duration, so the row is consistent with itself. The card
              // rate is kept in the note instead. Otherwise the Excel backup
              // and the month export print 3 h at ₹15,000 beside a total of
              // ₹1,15,798, and whoever checks it against the invoice calls it
              // an error. runMins[i] > 0 is enforced above.
              'hourly_rate': costTyped
                  ? double.parse(
                      (costs[i] / (runMins[i] / 60.0)).toStringAsFixed(2))
                  : cardRate,
              'total_cost':     double.parse(costs[i].toStringAsFixed(2)),
              'project_name':   _trackProject,
              'notes': note,
            };
          }(),
      ];
      if (_isOnline) {
        // One insert for every run, so the day is never left half-entered.
        if (hooks != null) {
          hooks.inserted.add(payloads);
          hooks.sessions.addAll([
            for (final p in payloads) {...p, 'id': 'test-${hooks.sessions.length}-${p['started_at']}'},
          ]);
        } else {
          await SupabaseService.instance.client.from('engineer_sessions').insert(payloads);
        }
        _snack(payloads.length == 1
            ? 'Track session saved to $_trackProject ✓'
            : '${payloads.length} runs on $_trackCode saved to $_trackProject ✓');
        // History holds whatever it read when it opened, so tell it to look
        // again. Fired after the insert returns, never before.
        SessionLogService.instance.changed();
        _backUpAfterEntry();
        _loadRecentEntries();
        _resetTrackForm();
      } else {
        for (final p in payloads) {
          await OfflineQueueService.instance.enqueue(p);
        }
        _pendingCount = await OfflineQueueService.instance.getPendingCount();
        setState(() {});
        _snack(payloads.length == 1
            ? 'Queued — will sync when online'
            : '${payloads.length} runs queued — will sync when online', warning: true);
      }
    } catch (_) {
      _snack('Failed to save. Try again.', error: true);
    } finally {
      if (mounted) setState(() => _savingTrack = false);
    }
  }

  /// After a save: keep the date, programme, venue and track, clear the rest.
  ///
  /// It used to go back to today and T3W, so logging several tracks for a
  /// past day meant picking the date and the track again for every one.
  /// The times start where the saved entry ended, with no duration yet, so
  /// the next entry cannot be saved by accident with the last one's time.
  void _resetTrackForm() {
    final lastEnd = _moreRuns.isEmpty ? _end : _moreRuns.last.end;
    _notesCtrl.clear(); _hrsCtrl.clear(); _minsCtrl.clear(); _costCtrl.clear();
    setState(() {
      // The next entry starts on the rate card again. Carrying the flag over
      // would freeze the cost box at the figure the last entry happened to
      // leave in it.
      _costEdited = false;
      _moreRuns.clear();
      // A Warning is about one session; the next starts as Completed.
      _status = 'completed';
      _start = lastEnd;
      _end   = lastEnd;
    });
    // Re-fetch the day total so the next entry already accounts for what was
    // just saved — the cost calculation must reflect the updated DB state.
    _fetchSameDayMinutes();
  }

  // ── Other Services save ───────────────────────────────────────────────────

  double _calcServiceTotal(_NatraxService s) {
    switch (s.inputType) {
      case ServiceInputType.perQty:
        return (_svcQty[s.code] ?? 0) * s.rate;
      case ServiceInputType.perDay:
        final inD  = _svcInDate[s.code];
        final outD = _svcOutDate[s.code];
        if (inD == null || outD == null) return 0;
        final days = outD.difference(inD).inDays + 1;
        if (days <= 0) return 0;
        // For sand bags: qty (nos) × days × rate
        if (s.code == 'S13') {
          return (_svcQty[s.code] ?? 1) * days * s.rate;
        }
        return days * s.rate;
      case ServiceInputType.evCharger:
        return (_svcKwh[s.code] ?? 0) * s.rate;
      case ServiceInputType.deadWeight:
        final inD  = _svcInDate[s.code];
        final outD = _svcOutDate[s.code];
        if (inD == null || outD == null) return 0;
        final days = outD.difference(inD).inDays + 1;
        final tons = _svcTons[s.code] ?? 0;
        return tons * days * s.rate;
    }
  }

  bool _isServiceSelected(_NatraxService s) {
    switch (s.inputType) {
      case ServiceInputType.perQty:   return (_svcQty[s.code] ?? 0) > 0;
      case ServiceInputType.perDay:   return _svcInDate[s.code] != null && _svcOutDate[s.code] != null;
      case ServiceInputType.evCharger: return (_svcKwh[s.code] ?? 0) > 0;
      case ServiceInputType.deadWeight: return _svcInDate[s.code] != null && _svcOutDate[s.code] != null && (_svcTons[s.code] ?? 0) > 0;
    }
  }

  /// Every custom charge that is ready to save.
  List<_CustomCharge> get _readyCustomCharges =>
      _customCharges.where((c) => c.isComplete).toList();

  /// True while any custom charge has been typed into but not finished. The
  /// save button refuses on this instead of dropping the row.
  bool get _hasUnfinishedCustomCharge =>
      _customCharges.any((c) => c.isStarted && !c.isComplete);

  double get _customChargesTotal =>
      _readyCustomCharges.fold(0.0, (sum, c) => sum + c.total);

  /// Rate-card services plus hand-typed charges. Every figure on the tab -
  /// the header summary, the receipt subtotal, the grand total and the amount
  /// on the save button - reads this one getter, so a custom charge counts
  /// everywhere the moment it is complete.
  double get _svcGrandTotal =>
      _services.fold(0.0, (sum, s) => sum + _calcServiceTotal(s)) +
      _customChargesTotal;

  List<_NatraxService> get _selectedServices =>
      _services.where((s) => _isServiceSelected(s)).toList();

  /// How many lines will be saved, of both kinds.
  int get _selectedLineCount =>
      _selectedServices.length + _readyCustomCharges.length;

  /// Both kinds of line reduced to what the receipt prints.
  List<({String name, String qtyDesc, double total, bool custom})>
      get _receiptLines => [
            for (final s in _selectedServices)
              (
                name: s.name,
                qtyDesc: _serviceQtyDesc(s),
                total: _calcServiceTotal(s),
                custom: false,
              ),
            for (final c in _readyCustomCharges)
              (
                name: c.name,
                qtyDesc: '${_qtyText(c.qty)} × ${inrMoney(c.rate)}',
                total: c.total,
                custom: true,
              ),
          ];

  /// Drops a trailing `.0` so 3 reads as "3" and 7.5 still reads as "7.5".
  String _qtyText(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  /// How a rate-card service's quantity reads on the receipt.
  String _serviceQtyDesc(_NatraxService s) {
    switch (s.inputType) {
      case ServiceInputType.perQty:
        return 'Qty: ${_svcQty[s.code]}';
      case ServiceInputType.perDay:
        final days = _svcOutDate[s.code]!
                .difference(_svcInDate[s.code]!)
                .inDays +
            1;
        if (s.code == 'S13') return '${_svcQty[s.code] ?? 1} bags × $days days';
        return '$days Days';
      case ServiceInputType.evCharger:
        return '${_svcKwh[s.code]?.toStringAsFixed(1)} kWh';
      case ServiceInputType.deadWeight:
        final days = _svcOutDate[s.code]!
                .difference(_svcInDate[s.code]!)
                .inDays +
            1;
        return '${_svcTons[s.code]}T × $days days';
    }
  }

  /// Refresh the Excel backup as soon as an entry is saved.
  ///
  /// A manual entry is often the only record that the work happened, and the
  /// backup previously only moved when somebody remembered to open Settings —
  /// so the spreadsheet was routinely older than the entries it was supposed
  /// to protect.
  ///
  /// Deliberately not awaited by the save, and its failure is reported
  /// separately: the entry is already committed by the time this runs, and a
  /// failed download must never make a saved entry look unsaved.
  ///
  /// Web only. The download path hands bytes to the browser, which has no
  /// meaning on mobile; there the entry saves exactly as before.
  Future<void> _backUpAfterEntry() async {
    if (!kIsWeb) return;
    try {
      final name = await ExcelBackupDownloader.runAndSave();
      if (mounted) _snack('Backed up to $name');
    } catch (e) {
      if (mounted) {
        _snack('Entry saved. The backup did not download: $e', error: true);
      }
    }
  }

  Future<void> _saveServices() async {
    // Checked before the empty test: a part-typed charge with nothing else on
    // the tab would otherwise report "select at least one service", which is
    // not what is wrong with it.
    if (_hasUnfinishedCustomCharge) {
      _snack('Finish the custom charge — it needs a name, a quantity and a rate',
          error: true);
      return;
    }
    if (_selectedLineCount == 0) { _snack('Select at least one service', error: true); return; }
    setState(() => _savingSvc = true);
    try {
      final user = EngineerAuthService.instance.currentUser;
      if (user == null) throw Exception('Not signed in');
      // Create a container session for these services
      final startedAt = DateTime(_svcDate.year, _svcDate.month, _svcDate.day, 8, 0);
      final sessionResp = await SupabaseService.instance.client
          .from('engineer_sessions')
          .insert({
            'engineer_id':     user.id,
            'track_code':      'MISC',
            'venue':           _venue.dbValue,
            'track_name':      'Other Services',
            'vehicle_category':'below_3_5t',
            'booking_type':    'standard',
            'session_status':  'completed',
            'started_at':      startedAt.toIso8601String(),
            'ended_at':        startedAt.toIso8601String(),
            'duration_minutes': 0,
            'hourly_rate':     0.0,
            'total_cost':      0.0,
            'project_name':    _svcProject,
            'notes':           'Other Services Log — Manual Entry',
          })
          .select('id')
          .single();
      final sessionId = sessionResp['id'] as String;
      // Insert each selected service with correct quantity & notes
      final svcRows = _selectedServices.map((s) {
        double qty = 0;
        String notes = '';
        switch (s.inputType) {
          case ServiceInputType.perQty:
            qty = (_svcQty[s.code] ?? 0).toDouble();
            break;
          case ServiceInputType.perDay:
            final inD = _svcInDate[s.code]!;
            final outD = _svcOutDate[s.code]!;
            final days = outD.difference(inD).inDays + 1;
            qty = days.toDouble();
            notes = '${DateFormat('dd MMM').format(inD)} – ${DateFormat('dd MMM yyyy').format(outD)}';
            if (s.code == 'S13') {
              // NATRAX bills sand bags as BAG-DAYS, not days. INV/26-27/205
              // reads "Sand Bag Charges (Per Day), 75 Nos at 150" for the
              // 36 and 39 bags logged on 6 and 16 April. quantity must carry
              // that product, because total_cost is generated as
              // quantity * rate: leaving qty as the day count would have
              // billed 2 days x 150 = 300 where NATRAX charged 11,250.
              qty = ((_svcQty[s.code] ?? 1) * days).toDouble();
              notes = '${_svcQty[s.code] ?? 1} bags/day · $notes';
            }
            break;
          case ServiceInputType.evCharger:
            qty = _svcKwh[s.code] ?? 0;
            notes = '${qty.toStringAsFixed(1)} kWh × ₹${s.rate.toStringAsFixed(0)}/unit';
            break;
          case ServiceInputType.deadWeight:
            final inD = _svcInDate[s.code]!;
            final outD = _svcOutDate[s.code]!;
            final days = outD.difference(inD).inDays + 1;
            final tons = _svcTons[s.code] ?? 0;
            qty = tons * days;
            final bags = _svcBags[s.code] ?? 0;
            notes = '${tons.toStringAsFixed(1)} tons × $days days${bags > 0 ? ' · $bags bags' : ''}';
            break;
        }
        // total_cost is NOT sent. It is a GENERATED column --
        // `GENERATED ALWAYS AS (quantity * rate) STORED` -- and Postgres
        // rejects any insert that names it: 428C9, "cannot insert a
        // non-DEFAULT value into column total_cost". That killed every
        // service line at the last step, after the rate/unit_rate fix had
        // already got it past PGRST204.
        //
        // Because the database multiplies, `quantity` has to be the full
        // billable quantity for every service, not a day count with the
        // real measure hidden in notes. Sand bags were the one case that
        // broke that rule; see the S13 branch above.
        return {
          'session_id':   sessionId,
          'service_name': s.name,
          'quantity':     qty,
          'rate':         s.rate,
          'notes':        notes,
        };
      }).toList();
      // Hand-typed charges go in as ordinary service lines. `quantity` carries
      // the full billable amount exactly as above, because the database is
      // what multiplies -- the sand bag rule applies to these too.
      //
      // The note is stamped "Custom charge" so a reconciliation can tell a
      // typed line from a rate-card one without guessing from the name.
      svcRows.addAll(_readyCustomCharges.map((c) => {
            'session_id':   sessionId,
            'service_name': c.name,
            'quantity':     c.qty,
            'rate':         c.rate,
            'notes':        c.note.isEmpty
                ? 'Custom charge'
                : 'Custom charge · ${c.note}',
          }));
      // The container session is created BEFORE the lines that give it
      // meaning, so a failed insert leaves an empty MISC session behind. It
      // then counts as a session on History for ever, at zero cost, with
      // nothing hanging off it. That is how Mahindra EV PoC came to show 47
      // sessions for 46 days of testing: one service save failed earlier
      // today and left its container.
      //
      // Deleted here rather than hidden on the screens. A MISC row that DOES
      // carry service lines is the only record of that accessory spend, and
      // both History and the PO Tracker read their costs through it -- filter
      // MISC out of those and the money disappears with it.
      try {
        await SupabaseService.instance.client
            .from('session_additional_services')
            .insert(svcRows);
      } catch (_) {
        try {
          await SupabaseService.instance.client
              .from('engineer_sessions')
              .delete()
              .eq('id', sessionId);
        } catch (_) {
          // Swallowed: the outer catch reports the failure that matters, and
          // a stray empty container is better than masking it.
        }
        rethrow;
      }
      final savedCount = _selectedLineCount;
      _snack('$savedCount ${savedCount == 1 ? 'line' : 'lines'} saved ✓ · ${inrMoney(_svcGrandTotal)}');
      SessionLogService.instance.changed();
      _loadRecentEntries();
      _backUpAfterEntry();
      setState(() {
        _svcQty.clear(); _svcInDate.clear(); _svcOutDate.clear();
        _svcKwh.clear(); _svcTons.clear(); _svcBags.clear();
        for (final c in _qtyControllers.values)  c.clear();
        for (final c in _kwhControllers.values)  c.clear();
        for (final c in _tonsControllers.values) c.clear();
        for (final c in _bagsControllers.values) c.clear();
        for (final c in _customCharges) c.dispose();
        _customCharges.clear();
      });
    } catch (e) {
      _snack('Failed: ${e.toString()}', error: true);
    } finally {
      if (mounted) setState(() => _savingSvc = false);
    }
  }

  void _snack(String msg, {bool error = false, bool warning = false}) {
    if (!mounted) return;
    Color bg = AppTheme.success;
    if (error)   bg = AppTheme.error;
    if (warning) bg = const Color(0xFFFF9500);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: GoogleFonts.spaceGrotesk(
          color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
      backgroundColor: bg,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.all(16),
      duration: const Duration(seconds: 4),
    ));
  }

  Color _getTrackColor(String code) {
    if (code.startsWith('T1') && code == 'T1') return const Color(0xFF00F3FF); // Cyan
    if (code.startsWith('T2')) return const Color(0xFFFFB547); // Amber
    if (code.startsWith('T3')) return const Color(0xFFFF4D6A); // Crimson
    if (code.startsWith('T7')) return const Color(0xFFA855F7); // Purple
    if (code.startsWith('T8')) return const Color(0xFF10B981); // Emerald
    if (code.startsWith('T10')) return const Color(0xFF3B82F6); // Blue
    return const Color(0xFFFF9500); // Default orange
  }

  // ─── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // Painted once, on its own layer, so typing in a box no longer
          // repaints three gradient circles behind the whole form.
          const Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(child: CustomPaint(painter: _GlowPainter())),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Column(children: [
              _buildTopBar(),
              _buildTabSwitcher(),
              _buildConnBanner(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth >= 1000;
                    return _activeTab == 0
                        ? _buildTrackTab(isWide)
                        : _buildServicesTab(isWide);
                  },
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }

  // ── Top bar ────────────────────────────────────────────────────────────────

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
      child: Row(children: [
        Container(
          width: 40, height: 40,
          decoration: BoxDecoration(
            color: const Color(0xFFFF9500).withAlpha(25),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFF9500).withAlpha(70)),
          ),
          child: const Icon(Icons.edit_note_rounded, color: Color(0xFFFF9500), size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Manual Entry', style: GoogleFonts.spaceGrotesk(
              fontSize: 20, fontWeight: FontWeight.w800, color: const Color(0xFFdfe2f0))),
          Text('Log track sessions & NATRAX services',
              style: GoogleFonts.spaceGrotesk(fontSize: 12, color: _kInkMuted)),
        ])),
        Image.asset(
          'assets/images/goodyear_sightline_logo.png',
          height: 18,
          color: Colors.white70,
          fit: BoxFit.contain,
        ),
        const SizedBox(width: 12),
        // Connectivity dot
        Container(
          width: 8, height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _isOnline ? AppTheme.success : const Color(0xFFFF9500),
          ),
        ),
      ]),
    );
  }

  // ── Tab switcher ───────────────────────────────────────────────────────────

  /// Pill tabs in the look of the Projects page's RUNNING / COMPLETED rail
  /// tabs: a dot, small capitals, a faint fill when selected. They replace a
  /// full-width bar of bright cyan and amber gradients.
  Widget _buildTabSwitcher() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Row(children: [
        _tabBtn(0, 'TRACK SESSION'),
        const SizedBox(width: 10),
        _tabBtn(1, 'OTHER SERVICES'),
      ]),
    );
  }

  Widget _tabBtn(int idx, String label) {
    final selected = _activeTab == idx;
    const color = _kTeal;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => setState(() => _activeTab = idx),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? color.withAlpha(31) : Colors.white.withAlpha(8),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? color.withAlpha(140) : Colors.white.withAlpha(20),
            ),
            boxShadow: selected
                ? [BoxShadow(color: color.withAlpha(46), blurRadius: 14)]
                : null,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 6, height: 6,
              decoration: BoxDecoration(
                color: selected ? color : const Color(0xFF5A6480),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(label,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.8,
                    color: selected ? color : const Color(0xFF8892B0))),
          ]),
        ),
      ),
    );
  }

  // ── Connectivity banner ───────────────────────────────────────────────────

  Widget _buildConnBanner() {
    if (_isOnline && _pendingCount == 0) return const SizedBox.shrink();
    final color = _isOnline ? const Color(0xFFFF9500) : const Color(0xFFFF3B30);
    final msg   = !_isOnline
        ? 'Offline — entries will be queued'
        : '$_pendingCount entr${_pendingCount == 1 ? 'y' : 'ies'} pending sync';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: color.withAlpha(20), borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withAlpha(80)),
        ),
        child: Row(children: [
          Icon(!_isOnline ? Icons.wifi_off_rounded : Icons.cloud_upload_outlined,
              color: color, size: 15),
          const SizedBox(width: 8),
          Expanded(child: Text(msg,
              style: GoogleFonts.spaceGrotesk(fontSize: 11, color: color))),
        ]),
      ),
    );
  }

  // ── Track Session tab ─────────────────────────────────────────────────────

  double get _trackBaseCost => double.tryParse(_costCtrl.text.replaceAll(',', '')) ?? 0.0;

  /// What the rate card makes of this entry, ignoring anything typed.
  double get _computedTrackCost =>
      _runCosts().fold<double>(0, (a, b) => a + b);

  /// Hand the cost box back to the rate card.
  void _useCalculatedCost() {
    setState(() => _costEdited = false);
    _recalcCost();
  }

  /// Left: one entry card, then the track grid. Right: the booking summary
  /// with Save, then the day's entries — sized so Save sits above the fold at
  /// 900 px and the day's entries start on the same screen.
  Widget _buildTrackTab(bool isWide) {
    if (isWide) {
      return LayoutBuilder(builder: (context, c) {
        final side = c.maxWidth >= 1200 ? 380.0 : 340.0;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 40),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildEntryCard(),
                        const SizedBox(height: 12),
                        _buildTrackSelectionCard(),
                        if (!_loadingEntries && _recentEntries.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          _buildRecentEntriesCard(),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: side,
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 40),
                  child: Column(
                    children: [
                      _buildTrackCheckoutCard(),
                      const SizedBox(height: 12),
                      _buildTodayEntriesCard(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      });
    } else {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 650),
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildEntryCard(),
                  const SizedBox(height: 12),
                  _buildTrackSelectionCard(),
                  const SizedBox(height: 16),
                  _buildTrackSaveButton(),
                  const SizedBox(height: 20),
                  _buildTodayEntriesCard(),
                  if (!_loadingEntries && _recentEntries.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    _buildRecentEntriesCard(),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }
  }

  Widget _buildServicesTab(bool isWide) {
    if (isWide) {
      return LayoutBuilder(builder: (context, c) {
        final side = c.maxWidth >= 1200 ? 380.0 : 340.0;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    _buildServicesHeaderCard(false),
                    const SizedBox(height: 12),
                    Expanded(child: _buildServicesTable()),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: side,
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: _buildServicesCheckoutCard(),
                ),
              ),
            ],
          ),
        );
      });
    } else {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 650),
          child: Column(children: [
            _buildServicesHeaderCard(true),
            const SizedBox(height: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _buildServicesTable(),
              ),
            ),
            _buildServicesSubmitButton(inCard: false),
          ]),
        ),
      );
    }
  }

  /// The rate card as a table, one compact row per service. These were
  /// seventeen tall cards, so the list scrolled for several screens to reach
  /// the last of them.
  Widget _buildServicesTable() {
    Text head(String t, {TextAlign align = TextAlign.start}) => Text(t,
        textAlign: align,
        style: GoogleFonts.spaceGrotesk(
            fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 1.4, color: _kInkSecondary));
    return _card(
      padding: EdgeInsets.zero,
      child: Column(children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 9),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white.withAlpha(22))),
          ),
          child: Row(children: [
            Expanded(flex: 4, child: head('SERVICE · RATE')),
            const SizedBox(width: 10),
            Expanded(flex: 6, child: head('HOW MUCH')),
            const SizedBox(width: 10),
            SizedBox(width: _amountWidth, child: head('AMOUNT', align: TextAlign.end)),
          ]),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 12),
            physics: const BouncingScrollPhysics(),
            itemCount: _serviceListCount,
            itemBuilder: (_, i) => _buildServiceListItem(i),
          ),
        ),
      ]),
    );
  }

  static const double _amountWidth = 96;

  Widget _buildServiceRow(_NatraxService s) {
    final selected = _isServiceSelected(s);
    final total    = _calcServiceTotal(s);
    final accent   = s.inputType == ServiceInputType.evCharger
        ? const Color(0xFF4CAF50)
        : s.inputType == ServiceInputType.deadWeight
            ? const Color(0xFFA855F7)
            : const Color(0xFFFF9500);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: selected ? accent.withAlpha(16) : Colors.transparent,
        border: Border(bottom: BorderSide(color: Colors.white.withAlpha(12))),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          flex: 4,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 12, fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : Colors.white70)),
            const SizedBox(height: 1),
            // Paise kept: Bisleri is ₹67.80 a jar, not ₹68.
            Text.rich(
              TextSpan(children: [
                TextSpan(text: inrMoney(s.rate), style: TextStyle(color: accent)),
                TextSpan(text: ' · ${s.unit} · ${s.code}'),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(fontSize: 10, color: _kInkMuted),
            ),
          ]),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 6,
          child: switch (s.inputType) {
            ServiceInputType.perQty    => _buildQtyInput(s, accent),
            ServiceInputType.perDay    => _buildDateRangeInput(s, accent),
            ServiceInputType.evCharger => _buildEvChargerInput(s),
            ServiceInputType.deadWeight=> _buildDeadWeightInput(s),
          },
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: _amountWidth,
          child: Text(selected && total > 0 ? inrMoney(total) : '—',
              textAlign: TextAlign.end,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 12, fontWeight: FontWeight.w800,
                  color: selected && total > 0 ? const Color(0xFF4CAF50) : _kInkFaint)),
        ),
      ]),
    );
  }

  // ── The services list: rate card, then custom charges, then "add" ─────────

  int get _serviceListCount =>
      _services.length + _customCharges.length + 1;

  Widget _buildServiceListItem(int i) {
    if (i < _services.length) return _buildServiceRow(_services[i]);
    final ci = i - _services.length;
    if (ci < _customCharges.length) return _buildCustomChargeRow(ci);
    return _buildAddCustomChargeButton();
  }

  // ── Custom charge rows ────────────────────────────────────────────────────

  /// Blue, so a typed charge is never mistaken at a glance for a rate-card
  /// line. Orange is the card, green the EV charger, purple dead weight.
  static const _customAccent = Color(0xFF38BDF8);

  void _addCustomCharge() {
    setState(() => _customCharges.add(_CustomCharge()));
  }

  void _removeCustomCharge(int index) {
    final c = _customCharges.removeAt(index);
    setState(() {});
    // Disposed after the frame that takes its fields out of the tree. Doing it
    // inline pulls the controller out from under a TextField that is still
    // mounted for this build, which throws.
    WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
  }

  Widget _buildCustomChargeRow(int index) {
    final c = _customCharges[index];
    final complete = c.isComplete;
    final started  = c.isStarted;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: complete
              ? _customAccent.withAlpha(15)
              : const Color(0xFF0A1025).withAlpha(180),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: complete
                ? _customAccent.withAlpha(120)
                : started
                    ? const Color(0xFFFF9500).withAlpha(120)
                    : Colors.white.withAlpha(10),
            width: complete || started ? 1.5 : 1,
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.edit_note_rounded, size: 16, color: _customAccent),
            const SizedBox(width: 6),
            Expanded(
              child: Text('Custom charge ${index + 1}',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: complete ? Colors.white : Colors.white70)),
            ),
            if (complete)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF4CAF50).withAlpha(25),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF4CAF50).withAlpha(60)),
                ),
                child: Text(inrMoney(c.total),
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF4CAF50))),
              ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () => _removeCustomCharge(index),
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: Colors.white.withAlpha(10),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white.withAlpha(20)),
                ),
                child: const Icon(Icons.delete_outline_rounded,
                    size: 16, color: Colors.white54),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          _customField(c.nameCtrl, 'What NATRAX call it',
              hint: 'e.g. Bisleri Water 20L'),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: _customField(c.qtyCtrl, 'Quantity', number: true)),
            const SizedBox(width: 10),
            Expanded(
                child: _customField(c.rateCtrl, 'Rate each',
                    number: true, prefix: '₹')),
          ]),
          const SizedBox(height: 10),
          _customField(c.noteCtrl, 'Note (optional)',
              hint: 'invoice number, dates, anything to find it by'),
          if (started && !complete) ...[
            const SizedBox(height: 10),
            Row(children: [
              const Icon(Icons.info_outline_rounded,
                  size: 13, color: Color(0xFFFF9500)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Needs a name, a quantity and a rate before it can be saved',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 10, color: const Color(0xFFFF9500)),
                ),
              ),
            ]),
          ],
          if (complete) ...[
            const SizedBox(height: 10),
            Text(
              '${_qtyText(c.qty)} × ${inrMoney(c.rate)} = ${inrMoney(c.total)}',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 10, color: _kInkMuted),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _customField(TextEditingController ctrl, String label,
      {bool number = false, String? prefix, String? hint}) {
    return TextField(
      controller: ctrl,
      keyboardType:
          number ? const TextInputType.numberWithOptions(decimal: true) : null,
      style: GoogleFonts.spaceGrotesk(
          fontSize: 13, color: const Color(0xFFdfe2f0)),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        prefixText: prefix,
        prefixStyle: GoogleFonts.spaceGrotesk(
            fontSize: 13, color: const Color(0xFFdfe2f0)),
        labelStyle: GoogleFonts.spaceGrotesk(
            color: _kInkMuted, fontSize: 12),
        hintStyle: GoogleFonts.spaceGrotesk(
            color: _kInkFaint, fontSize: 11),
        filled: true,
        fillColor: Colors.white.withAlpha(5),
        isDense: true,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.white.withAlpha(15))),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.white.withAlpha(15))),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _customAccent, width: 1.5)),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }

  Widget _buildAddCustomChargeButton() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      child: GestureDetector(
        onTap: _addCustomCharge,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF0A1025).withAlpha(120),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _customAccent.withAlpha(70)),
          ),
          child: Row(children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: _customAccent.withAlpha(30),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _customAccent.withAlpha(80)),
              ),
              child: const Icon(Icons.add_rounded, size: 16, color: _customAccent),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Add a custom charge',
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _customAccent)),
                  const SizedBox(height: 2),
                  Text('For anything NATRAX bill that is not on the list above',
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 10, color: _kInkMuted)),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // ── Per-Qty input (stepper + typed quantity) ───────────────────────────────

  /// Sets a per-quantity service's count from a stepper and keeps its box in
  /// step. Zero takes the service off the receipt, as the stepper always did.
  void _setQty(String code, int q) {
    setState(() {
      if (q > 0) {
        _svcQty[code] = q;
      } else {
        _svcQty.remove(code);
      }
    });
    final ctrl = _qtyControllers[code];
    final t = q > 0 ? '$q' : '';
    if (ctrl != null && ctrl.text != t) {
      ctrl.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
    }
  }

  /// Small boxes inside a service row.
  InputDecoration _compactField(Color accent, {String? hint, String? suffix}) {
    final edge = OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: Colors.white.withAlpha(22)));
    return InputDecoration(
      hintText: hint,
      hintStyle: GoogleFonts.spaceGrotesk(color: const Color(0xFF68738F), fontSize: 12),
      suffixText: suffix,
      suffixStyle: GoogleFonts.spaceGrotesk(color: _kInkMuted, fontSize: 10),
      isDense: true,
      filled: true,
      fillColor: _kWell,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      border: edge,
      enabledBorder: edge,
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: accent, width: 1.5)),
    );
  }

  /// The count can be typed as well as stepped: sixty lunch coupons used to
  /// be sixty clicks.
  Widget _buildQtyInput(_NatraxService s, Color accent) {
    final qty = _svcQty[s.code] ?? 0;
    final ctrl = _qtyControllers.putIfAbsent(
        s.code, () => TextEditingController(text: qty > 0 ? '$qty' : ''));
    return Row(children: [
      _stepBtn(Icons.remove_rounded, qty > 0 ? () => _setQty(s.code, qty - 1) : null),
      const SizedBox(width: 6),
      SizedBox(
        width: 62,
        child: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          style: GoogleFonts.spaceGrotesk(
              fontSize: 13, fontWeight: FontWeight.w800,
              color: qty > 0 ? accent : const Color(0xFFdfe2f0)),
          decoration: _compactField(accent, hint: '0'),
          onChanged: (v) {
            final n = int.tryParse(v.trim()) ?? 0;
            setState(() {
              if (n > 0) {
                _svcQty[s.code] = n;
              } else {
                _svcQty.remove(s.code);
              }
            });
          },
        ),
      ),
      const SizedBox(width: 6),
      _stepBtn(Icons.add_rounded, () => _setQty(s.code, qty + 1), isPrimary: true, accent: accent),
      const SizedBox(width: 10),
      Flexible(
        child: Text(s.unit.toLowerCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: _kInkMuted)),
      ),
    ]);
  }

  /// Takes a dated service back off the receipt. Once both dates were picked
  /// there used to be no way to undo it short of leaving the page.
  void _clearDatedService(_NatraxService s) {
    setState(() {
      _svcInDate.remove(s.code);
      _svcOutDate.remove(s.code);
      _svcTons.remove(s.code);
      _svcBags.remove(s.code);
      if (s.code == 'S13') _svcQty.remove(s.code);
    });
    _tonsControllers[s.code]?.clear();
    _bagsControllers[s.code]?.clear();
  }

  Widget _daysChip(int days, Color accent) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: accent.withAlpha(25),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text('$days day${days == 1 ? '' : 's'}',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 10.5, fontWeight: FontWeight.w700, color: accent)),
      );

  List<Widget> _inOutTaps(_NatraxService s) {
    final inD = _svcInDate[s.code];
    final outD = _svcOutDate[s.code];
    return [
      SizedBox(
        width: 108,
        child: _dateTap(
          label: inD != null ? 'In: ${DateFormat('dd MMM').format(inD)}' : 'In date',
          icon: Icons.login_rounded,
          onTap: () async {
            final p = await _pickSvcDate2();
            if (p != null) setState(() => _svcInDate[s.code] = p);
          },
          selected: inD != null,
        ),
      ),
      SizedBox(
        width: 108,
        child: _dateTap(
          label: outD != null ? 'Out: ${DateFormat('dd MMM').format(outD)}' : 'Out date',
          icon: Icons.logout_rounded,
          onTap: () async {
            final p = await _pickSvcDate2(first: inD);
            if (p != null) setState(() => _svcOutDate[s.code] = p);
          },
          selected: outD != null,
        ),
      ),
    ];
  }

  // ── Per-Day input (in/out date) ────────────────────────────────────────────

  Widget _buildDateRangeInput(_NatraxService s, Color accent) {
    final inD  = _svcInDate[s.code];
    final outD = _svcOutDate[s.code];
    int days = 0;
    if (inD != null && outD != null) {
      days = outD.difference(inD).inDays + 1;
    }
    final showNos = s.code == 'S13'; // Sand Bags: also ask for Nos/Day
    final nos = _svcQty[s.code] ?? 1;

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ..._inOutTaps(s),
        if (days > 0) _daysChip(days, accent),
        if (showNos)
          Row(mainAxisSize: MainAxisSize.min, children: [
            _stepBtn(Icons.remove_rounded,
                nos > 1 ? () => setState(() => _svcQty[s.code] = nos - 1) : null),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text('$nos', style: GoogleFonts.spaceGrotesk(
                  fontSize: 13, fontWeight: FontWeight.w800, color: accent)),
            ),
            _stepBtn(Icons.add_rounded, () => setState(() => _svcQty[s.code] = nos + 1),
                isPrimary: true, accent: accent),
            const SizedBox(width: 6),
            Text('bags a day', style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: _kInkMuted)),
          ]),
        if (inD != null || outD != null)
          Tooltip(
            message: 'Clear',
            child: _stepBtn(Icons.close_rounded, () => _clearDatedService(s)),
          ),
      ],
    );
  }

  // ── EV Charger input (kWh) ────────────────────────────────────────────────

  Widget _buildEvChargerInput(_NatraxService s) {
    _kwhControllers.putIfAbsent(s.code, () => TextEditingController());
    final ctrl = _kwhControllers[s.code]!;
    const green = Color(0xFF4CAF50);
    return Row(children: [
      SizedBox(
        width: 112,
        child: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: GoogleFonts.spaceGrotesk(fontSize: 13, fontWeight: FontWeight.w700, color: green),
          decoration: _compactField(green, hint: '0.0', suffix: 'kWh'),
          onChanged: (v) => setState(() {
            final d = double.tryParse(v) ?? 0;
            if (d > 0) {
              _svcKwh[s.code] = d;
            } else {
              _svcKwh.remove(s.code);
            }
          }),
        ),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Text('× ${inrMoney(s.rate)}/kWh',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: _kInkMuted)),
      ),
    ]);
  }

  // ── Dead Weight input ─────────────────────────────────────────────────────

  Widget _buildDeadWeightInput(_NatraxService s) {
    _tonsControllers.putIfAbsent(s.code, () => TextEditingController());
    _bagsControllers.putIfAbsent(s.code, () => TextEditingController());
    final inD  = _svcInDate[s.code];
    final outD = _svcOutDate[s.code];
    int days = 0;
    if (inD != null && outD != null) days = outD.difference(inD).inDays + 1;
    const purple = Color(0xFFA855F7);

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ..._inOutTaps(s),
        if (days > 0) _daysChip(days, purple),
        SizedBox(
          width: 96,
          child: TextField(
            controller: _tonsControllers[s.code],
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: GoogleFonts.spaceGrotesk(fontSize: 13, color: purple),
            decoration: _compactField(purple, hint: '0.0', suffix: 'tons'),
            onChanged: (v) => setState(() {
              final d = double.tryParse(v) ?? 0;
              if (d > 0) {
                _svcTons[s.code] = d;
              } else {
                _svcTons.remove(s.code);
              }
            }),
          ),
        ),
        SizedBox(
          width: 96,
          child: TextField(
            controller: _bagsControllers[s.code],
            keyboardType: TextInputType.number,
            style: GoogleFonts.spaceGrotesk(fontSize: 13, color: const Color(0xFF94A3B8)),
            decoration: _compactField(purple, hint: '0', suffix: 'bags'),
            onChanged: (v) => setState(() {
              final n = int.tryParse(v) ?? 0;
              if (n > 0) {
                _svcBags[s.code] = n;
              } else {
                _svcBags.remove(s.code);
              }
            }),
          ),
        ),
        if (inD != null || outD != null || (_svcTons[s.code] ?? 0) > 0)
          Tooltip(
            message: 'Clear',
            child: _stepBtn(Icons.close_rounded, () => _clearDatedService(s)),
          ),
      ],
    );
  }

  // ── Date picker helper ────────────────────────────────────────────────────

  Future<DateTime?> _pickSvcDate2({DateTime? first}) async {
    return showDatePicker(
      context: context,
      initialDate: first ?? _svcDate,
      firstDate: first ?? DateTime(2020),
      lastDate: DateTime.now(),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(colorScheme: const ColorScheme.dark(
            primary: Color(0xFFFF9500), surface: Color(0xFF0A1025))),
        child: child!,
      ),
    );
  }

  Widget _dateTap({required String label, required IconData icon,
      required VoidCallback onTap, bool selected = false}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFFF9500).withAlpha(18) : Colors.white.withAlpha(5),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? const Color(0xFFFF9500).withAlpha(100) : Colors.white.withAlpha(12)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 13,
              color: selected ? const Color(0xFFFF9500) : _kInkMuted),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: GoogleFonts.spaceGrotesk(
              fontSize: 10, fontWeight: FontWeight.w600,
              color: selected ? Colors.white : _kInkMuted),
              overflow: TextOverflow.ellipsis)),
        ]),
      ),
    );
  }

  Widget _stepBtn(IconData icon, VoidCallback? onTap,
      {bool isPrimary = false, Color? accent}) {
    final c = accent ?? const Color(0xFFFF9500);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedOpacity(
        opacity: onTap == null ? 0.3 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: Container(
          width: 30, height: 30,
          decoration: BoxDecoration(
            color: isPrimary ? c.withAlpha(30) : Colors.white.withAlpha(10),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: isPrimary ? c.withAlpha(80) : Colors.white.withAlpha(20)),
          ),
          child: Icon(icon, size: 16, color: isPrimary ? c : Colors.white54),
        ),
      ),
    );
  }

  // ── Shared helpers ─────────────────────────────────────────────────────────

  /// The panel every section sits on.
  ///
  /// No BackdropFilter. The blur put one extra compositing layer per card on
  /// every rebuild — and this page rebuilds on each keystroke — to blur a
  /// background that sits under an almost opaque teal wash anyway. A gradient
  /// gives the same glass look, as the Projects page did on 8 Dec 2026.
  Widget _card({required Widget child, EdgeInsets? margin, Color? accentColor,
      EdgeInsets padding = const EdgeInsets.all(16)}) {
    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [_kPanelTop, _kPanelBottom],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: accentColor != null ? accentColor.withAlpha(120) : _kTeal.withAlpha(38)),
          boxShadow: [
            BoxShadow(color: Colors.black.withAlpha(80), blurRadius: 18, offset: const Offset(0, 4)),
            if (accentColor != null) BoxShadow(color: accentColor.withAlpha(34), blurRadius: 24),
          ],
        ),
        child: child,
      ),
    );
  }

  /// Small capitals naming a part of a card: BOOKED TO, STATUS, RECENT.
  Widget _fieldLabel(String text, {String? caption}) {
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: text),
        if (caption != null)
          TextSpan(
              text: '   $caption',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 10, letterSpacing: 0, fontWeight: FontWeight.w500, color: _kInkMuted)),
      ]),
      style: GoogleFonts.spaceGrotesk(
          fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: _kTeal.withAlpha(215)),
    );
  }

  /// One pill to click: a programme, a venue, a status.
  Widget _choiceChip({
    required String label,
    required bool selected,
    required Color color,
    required VoidCallback onTap,
    String? tooltip,
  }) {
    final chip = MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? color.withAlpha(48) : _kWell,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
                color: selected ? color.withAlpha(210) : Colors.white.withAlpha(34),
                width: selected ? 1.4 : 1),
            boxShadow: selected
                ? [BoxShadow(color: color.withAlpha(60), blurRadius: 12)]
                : null,
          ),
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? color : const Color(0xFFD9DFEA))),
        ),
      ),
    );
    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
  }

  /// The look every box on the entry card shares, typed or tapped.
  InputDecoration _boxDecoration(String label,
      {String? suffix, String? prefix, String? hint, Color? accent, IconData? icon}) {
    final edge = accent ?? Colors.white.withAlpha(36);
    return InputDecoration(
      labelText: label,
      labelStyle: GoogleFonts.spaceGrotesk(color: accent ?? _kInkMuted, fontSize: 12),
      floatingLabelStyle: GoogleFonts.spaceGrotesk(color: accent ?? _kInkSecondary, fontSize: 12),
      hintText: hint,
      hintStyle: GoogleFonts.spaceGrotesk(color: const Color(0xFF68738F), fontSize: 12),
      suffixText: suffix,
      suffixStyle: GoogleFonts.spaceGrotesk(color: _kInkMuted, fontSize: 11),
      prefixText: prefix,
      prefixStyle: GoogleFonts.spaceGrotesk(
          fontSize: 14, color: accent ?? Colors.white, fontWeight: FontWeight.w700),
      prefixIcon: icon == null ? null : Icon(icon, size: 16, color: _kTeal),
      prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 20),
      isDense: true,
      filled: true,
      fillColor: _kWell,
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: edge)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: edge)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accent ?? _kTeal, width: 1.5)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
    );
  }

  /// A date or a time: looks like the typed boxes beside it, opens a picker.
  Widget _pickTile(String label, IconData icon, String value, VoidCallback onTap) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: InputDecorator(
          decoration: _boxDecoration(label, icon: icon),
          child: Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 13, fontWeight: FontWeight.w700, color: const Color(0xFFdfe2f0))),
        ),
      ),
    );
  }

  Widget _cardTitle(IconData icon, String title, Color color) {
    return Row(children: [
      Container(
        width: 30, height: 30,
        decoration: BoxDecoration(
          color: color.withAlpha(25), borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withAlpha(60)),
        ),
        child: Icon(icon, color: color, size: 14),
      ),
      const SizedBox(width: 10),
      Text(title, style: GoogleFonts.spaceGrotesk(
          fontSize: 13, fontWeight: FontWeight.w800, color: const Color(0xFFdfe2f0))),
    ]);
  }

  Widget _numField(TextEditingController ctrl, String label, String suffix, void Function(String) onChange) {
    return TextFormField(
      controller: ctrl, keyboardType: TextInputType.number,
      style: GoogleFonts.spaceGrotesk(fontSize: 13, fontWeight: FontWeight.w700, color: const Color(0xFFdfe2f0)),
      onChanged: onChange,
      decoration: _boxDecoration(label, suffix: suffix),
    );
  }

  // ── Modular card components ───────────────────────────────────────────────

  static const _kProgrammeAccent = Color(0xFF9C88FF);

  /// Programme, date, times, duration, cost, status and notes in one card.
  ///
  /// These were four cards with a header each (Booked To, Date & Time,
  /// Duration & Cost, Status & Notes), and the form scrolled before it reached
  /// the status. The programme still comes first: track time is charged to a
  /// PoC, and an entry filed against the wrong one is only ever found later,
  /// in a reconciliation — so it is stated up front, one click to change,
  /// rather than inherited silently from another screen.
  Widget _buildEntryCard() {
    final globalProject = ProjectManager.instance.activeProject;
    final differsFromGlobal = _trackProject != globalProject;
    final names = ProjectCatalog.displayNames;

    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _fieldLabel('BOOKED TO'),
        const SizedBox(height: 7),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final p in [...names, if (!names.contains(_trackProject)) _trackProject])
            _choiceChip(
              label: p,
              selected: p == _trackProject,
              color: _kProgrammeAccent,
              tooltip: ProjectCatalog.byKey(p)?.vehicle,
              onTap: () {
                if (p == _trackProject) return;
                // The day total is scoped to the programme, so changing the
                // programme changes which sessions count towards the minimum
                // — the cost has to be recomputed, not just relabelled.
                setState(() => _trackProject = p);
                _fetchSameDayMinutes();
              },
            ),
        ]),
        if (differsFromGlobal) ...[
          const SizedBox(height: 7),
          Row(children: [
            const Icon(Icons.info_outline_rounded, size: 13, color: Color(0xFFFFB547)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Not the project you have open ($globalProject). This entry '
                'goes to the one picked here.',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10.5, color: const Color(0xFFFFB547), height: 1.35),
              ),
            ),
          ]),
        ],
        const SizedBox(height: 16),
        _buildTimeRow(),
        for (var i = 0; i < _moreRuns.length; i++) ...[
          const SizedBox(height: 8),
          _buildRunRow(i),
        ],
        const SizedBox(height: 8),
        _buildAlreadyLogged(),
        const SizedBox(height: 6),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 4, children: [
          TextButton.icon(
            onPressed: _addRun,
            style: TextButton.styleFrom(
              foregroundColor: _kTeal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 30),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.add_rounded, size: 15),
            label: Text('Add another run on $_trackCode this day',
                style: GoogleFonts.spaceGrotesk(fontSize: 11.5, fontWeight: FontWeight.w700)),
          ),
          if (_moreRuns.isNotEmpty)
            Text(
                '${_moreRuns.length + 1} runs, ${fmtMins(_entryMins)} in all. Each '
                'saves as its own entry; the day is priced as a whole.',
                style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: _kInkMuted)),
        ]),
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 4, child: _buildCostField()),
          const SizedBox(width: 14),
          Expanded(
            flex: 6,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _fieldLabel('STATUS'),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final s in const [
                  ('completed', 'Completed', Color(0xFF4CAF50)),
                  ('warning', 'Warning', Color(0xFFFFB547)),
                  ('active', 'Active', _kTeal),
                ])
                  _choiceChip(
                    label: s.$2,
                    selected: _status == s.$1,
                    color: s.$3,
                    onTap: () => setState(() => _status = s.$1),
                  ),
              ]),
              if (_status == 'active')
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text('Active means still running — it is not billed until marked Completed.',
                      style: GoogleFonts.spaceGrotesk(fontSize: 10, color: _kInkMuted, height: 1.35)),
                ),
            ]),
          ),
        ]),
        if (_costEdited) _buildTypedCostNotice(),
        const SizedBox(height: 12),
        TextFormField(
          controller: _notesCtrl,
          minLines: 1,
          maxLines: 2,
          style: GoogleFonts.spaceGrotesk(fontSize: 13, color: const Color(0xFFdfe2f0)),
          decoration: _boxDecoration('Notes (optional)',
              hint: 'e.g. system failure, GPS lost, correction reason'),
        ),
      ]),
    );
  }

  /// Date, start, end and duration on one line.
  Widget _buildTimeRow() {
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
          flex: 4,
          child: _pickTile('Date', Icons.calendar_month_outlined,
              DateFormat('d MMM yyyy').format(_date), _pickDate)),
      const SizedBox(width: 8),
      Expanded(
          flex: 3,
          child: _pickTile(_moreRuns.isEmpty ? 'Start' : 'Run 1 start',
              Icons.play_arrow_rounded, _start.format(context), () => _pickTime(true))),
      const SizedBox(width: 8),
      Expanded(
          flex: 3,
          child: _pickTile('End', Icons.stop_rounded, _end.format(context),
              () => _pickTime(false))),
      const SizedBox(width: 8),
      Expanded(flex: 2, child: _numField(_hrsCtrl, 'Hours', 'h', (_) => _onDurationTyped())),
      const SizedBox(width: 8),
      Expanded(flex: 2, child: _numField(_minsCtrl, 'Min', 'm', (_) => _onDurationTyped())),
    ]);
  }

  /// A further run on the same track and date, lined up under run 1.
  Widget _buildRunRow(int i) {
    final r = _moreRuns[i];
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(
        flex: 4,
        child: Container(
          height: 44,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _kTeal.withAlpha(12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _kTeal.withAlpha(50)),
          ),
          child: Text('Run ${i + 2} · ${fmtMins(_minsOf(r.start, r.end))}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 11.5, fontWeight: FontWeight.w700, color: _kTeal)),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
          flex: 3,
          child: _pickTile('Start', Icons.play_arrow_rounded, r.start.format(context),
              () => _pickRunTime(i, true))),
      const SizedBox(width: 8),
      Expanded(
          flex: 3,
          child: _pickTile('End', Icons.stop_rounded, r.end.format(context),
              () => _pickRunTime(i, false))),
      const SizedBox(width: 8),
      Expanded(
        flex: 4,
        child: Align(
          alignment: Alignment.centerLeft,
          child: IconButton(
            tooltip: 'Remove run ${i + 2}',
            onPressed: () {
              setState(() => _moreRuns.removeAt(i));
              _recalcCost();
            },
            icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFFFF6B6B)),
          ),
        ),
      ),
    ]);
  }

  /// The other surface sharing this track's minimum (T3D for T3W), if any.
  String? get _siblingCode {
    for (final c in _minGroupCodes) {
      if (c != _trackCode) return c;
    }
    return null;
  }

  /// What the chosen track already carries that day for this programme, and
  /// what this entry adds to it — the figures behind the 2-hour minimum.
  Widget _buildAlreadyLogged() {
    final text = _loadingDayTotal
        ? 'Checking what is already on $_trackCode that day…'
        : alreadyLoggedLine(
            code: _trackCode,
            when: dayWord(_date, DateTime.now()),
            sameDayMinutes: _sameDayMinutes,
            sameDayCost: _sameDayCost,
            entryMinutes: _entryMins,
            entryCost: _trackBaseCost,
            siblingCode: _siblingCode,
            siblingMinutes: _siblingMinutes,
            ratesPending: _venue.ratesPending,
          );
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(
        padding: EdgeInsets.only(top: 1),
        child: Icon(Icons.today_rounded, size: 13, color: _kInkMuted),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(text,
            style: GoogleFonts.spaceGrotesk(fontSize: 11, color: _kInkSecondary, height: 1.4)),
      ),
    ]);
  }

  /// The cost box. Amber once typed: the figure is the engineer's, not
  /// NATRAX's rate card, and at reconciliation that difference is the point.
  Widget _buildCostField() {
    final c = _costEdited ? _typedCostAccent : null;
    return TextFormField(
      controller: _costCtrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      // Only a real keystroke reaches here; assigning to the controller in
      // _recalcCost does not. That is what makes the flag trustworthy.
      onChanged: (_) {
        if (!_costEdited) setState(() => _costEdited = true);
      },
      style: GoogleFonts.spaceGrotesk(
          fontSize: 14, fontWeight: FontWeight.w700, color: c ?? const Color(0xFF4CAF50)),
      decoration: _boxDecoration(
        _costEdited
            ? 'Cost — typed in'
            : (_moreRuns.isEmpty ? 'Cost' : 'Cost — all ${_moreRuns.length + 1} runs'),
        prefix: '₹ ',
        hint: 'Worked out from the times',
        accent: c,
      ),
      validator: (v) => (v == null || v.isEmpty) ? 'Enter the times first' : null,
    );
  }

  /// Track tiles are one width so the grid reads as columns.
  static const double _tileWidth = 158;
  static const double _tileHeight = 60;

  /// Venue, then the tracks: recently used first, then grouped by how NATRAX
  /// charge them — by the hour, or with a minimum / as a block — each tile
  /// carrying its own price and minimum.
  Widget _buildTrackSelectionCard() {
    final tracks = _tracks;
    final recent = recentTrackCodes(_recentEntries, tracks.map((t) => t['code'] as String));
    final byCode = {for (final t in tracks) t['code'] as String: t};
    final rest = tracks.where((t) => !recent.contains(t['code'])).toList();
    final hourly = rest.where((t) => billingOf(t) == TrackBilling.hourly).toList();
    // Minimum tracks before blocks; the rate card order is kept inside each.
    final fixed = [
      ...rest.where((t) => billingOf(t) == TrackBilling.minimum),
      ...rest.where((t) => billingOf(t) == TrackBilling.block),
    ];

    // Said from the data, not assumed: which minimums there are, whether a
    // pair shares one, whether any track is sold in blocks.
    final mins = {
      for (final t in tracks)
        if (billingOf(t) == TrackBilling.minimum) (t['minHrs'] as num).toDouble()
    }.toList()
      ..sort();
    final blocks = {
      for (final t in tracks)
        if (billingOf(t) == TrackBilling.block) (t['blockHrs'] as num).toDouble()
    }.toList()
      ..sort();
    final shared = TrackCostRules.minimumGroups.keys.where(byCode.containsKey).toList();
    final fixedCaption = [
      if (mins.isNotEmpty)
        '${mins.map((m) => m.toStringAsFixed(0)).join(' or ')}-hour minimum a day'
            '${shared.length > 1 ? ' (${shared.join(' and ')} share one)' : ''}',
      if (blocks.isNotEmpty)
        'exclusive is sold in ${blocks.map((b) => b.toStringAsFixed(0)).join(' or ')}-hour blocks',
    ].join(' · ');

    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _fieldLabel('TRACK'),
          const SizedBox(width: 10),
          Expanded(
            child: Text('${_venue.displayName} · ${_venue.location}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: Colors.white38)),
          ),
          const SizedBox(width: 8),
          // Venue first in meaning: the track list depends on it, so a track
          // picked before the venue would come from the wrong proving ground.
          for (final v in TrackVenueCatalog.bookable) ...[
            const SizedBox(width: 6),
            _choiceChip(
              label: v.ratesPending ? '${v.shortName} · rates pending' : v.shortName,
              selected: _venueKey == v.key,
              color: _kTeal,
              tooltip: v.displayName,
              onTap: () {
                if (_venueKey == v.key) return;
                setState(() {
                  _venueKey = v.key;
                  VenueManager.instance.setVenue(v.key);
                  // The old code belongs to the old venue, so reset to this
                  // one's first layout rather than leaving a NATRAX code
                  // selected under CoASTT.
                  final first = _tracks.first;
                  _trackCode = first['code'] as String;
                  _trackName = first['name'] as String;
                });
                _fetchSameDayMinutes();
              },
            ),
          ],
        ]),
        if (recent.isNotEmpty) ...[
          const SizedBox(height: 14),
          _fieldLabel('RECENT'),
          const SizedBox(height: 7),
          _tileWrap([for (final c in recent) byCode[c]!]),
        ],
        if (hourly.isNotEmpty) ...[
          const SizedBox(height: 14),
          _fieldLabel('BY THE HOUR', caption: 'whole hours, rounded up'),
          const SizedBox(height: 7),
          _tileWrap(hourly),
        ],
        if (fixed.isNotEmpty) ...[
          const SizedBox(height: 14),
          _fieldLabel('MINIMUM OR BLOCK', caption: fixedCaption.isEmpty ? null : fixedCaption),
          const SizedBox(height: 7),
          _tileWrap(fixed),
        ],
      ]),
    );
  }

  Widget _tileWrap(List<Map<String, dynamic>> tracks) =>
      Wrap(spacing: 8, runSpacing: 8, children: [for (final t in tracks) _trackTile(t)]);

  Widget _trackTile(Map<String, dynamic> t) {
    final code = t['code'] as String;
    final name = t['name'] as String;
    final sel = _trackCode == code;
    final c = _getTrackColor(code);
    return Tooltip(
      message: name,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () {
            setState(() {
              _trackCode = code;
              _trackName = name;
            });
            _fetchSameDayMinutes();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: _tileWidth,
            height: _tileHeight,
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
            // Each tile carries its track's colour as a wash from the left,
            // so the grid reads at a glance; the picked one glows.
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                stops: const [0, 0.7],
                colors: sel
                    ? [c.withAlpha(96), c.withAlpha(30)]
                    : [c.withAlpha(40), _kWell],
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: sel ? c : c.withAlpha(60), width: sel ? 1.5 : 1),
              boxShadow: sel ? [BoxShadow(color: c.withAlpha(80), blurRadius: 14)] : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(code,
                    maxLines: 1,
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 12, fontWeight: FontWeight.w800,
                        color: sel ? Colors.white : c)),
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 9.5, color: sel ? Colors.white.withAlpha(225) : _kInkSecondary)),
                // Scaled down rather than cut: a price must never lose digits.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(trackTileRate(t, ratesPending: _venue.ratesPending),
                      maxLines: 1,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: sel ? Colors.white : _kInkSecondary)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const _typedCostAccent = Color(0xFFFFB547);

  /// Says plainly that the number on screen is the engineer's, and offers the
  /// rate card back in one tap. Shown only once the box has been typed in.
  Widget _buildTypedCostNotice() {
    final card = _computedTrackCost;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: _typedCostAccent.withAlpha(20),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _typedCostAccent.withAlpha(70)),
        ),
        child: Row(children: [
          const Icon(Icons.edit_note_rounded, color: _typedCostAccent, size: 15),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
                'Your figure — it will be saved as it stands and will not be '
                'recalculated. $_trackCode on the rate card comes to '
                '${inrMoney(card)}.',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10, height: 1.4, color: _typedCostAccent)),
          ),
          const SizedBox(width: 6),
          TextButton(
            onPressed: _useCalculatedCost,
            style: TextButton.styleFrom(
              foregroundColor: _typedCostAccent,
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              side: BorderSide(color: _typedCostAccent.withAlpha(110)),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            child: Text('Use rate card',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10.5, fontWeight: FontWeight.w700)),
          ),
        ]),
      ),
    );
  }

  Widget _buildRecentEntriesCard() {
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _fieldLabel('RECENT MANUAL ENTRIES'),
        const SizedBox(height: 12),
      ..._recentEntries.take(5).map((e) {
        final dt   = DateTime.tryParse(e['started_at'] as String? ?? '');
        final mins = e['duration_minutes'] as int? ?? 0;
        final cost = (e['total_cost'] as num?)?.toDouble() ?? 0.0;
        final code = e['track_code'] as String? ?? '';
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            Container(
              width: 38, height: 38,
              decoration: BoxDecoration(
                color: const Color(0xFFFF9500).withAlpha(25),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Center(child: Text(code,
                  style: GoogleFonts.spaceGrotesk(fontSize: 10,
                      fontWeight: FontWeight.w800, color: const Color(0xFFFF9500)))),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e['track_name'] as String? ?? '',
                  style: GoogleFonts.spaceGrotesk(fontSize: 12, fontWeight: FontWeight.w600,
                      color: Colors.white), overflow: TextOverflow.ellipsis),
              // Which programme it went to. Without this the list cannot answer
              // the one question worth asking of a past entry — whether it was
              // booked to the right project.
              Text(
                  '${dt != null ? DateFormat('dd MMM yyyy').format(dt) : '—'}'
                  ' · ${ProjectCatalog.displayName(e['project_name'] as String?)}',
                  style: GoogleFonts.spaceGrotesk(fontSize: 11, color: _kInkMuted),
                  overflow: TextOverflow.ellipsis),
            ])),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              // A services container carries 0 itself; its money is on its
              // service lines, so no figure rather than a confident ₹0.
              Text(code == 'MISC' ? 'Services' : inrMoney(cost),
                  style: GoogleFonts.spaceGrotesk(fontSize: 13, fontWeight: FontWeight.w700,
                      color: AppTheme.primary)),
              if (code != 'MISC')
                Text(fmtMins(mins),
                    style: GoogleFonts.spaceGrotesk(fontSize: 11, color: _kInkMuted)),
            ]),
          ]),
        );
      }),
    ]));
  }

  Widget _buildTodayEntriesCard() {
    final dateLabel = DateFormat('dd MMM yyyy').format(_date);
    final isToday = _date.year == DateTime.now().year &&
        _date.month == DateTime.now().month &&
        _date.day == DateTime.now().day;
    final title = isToday ? "Today's Entries" : 'Entries on $dateLabel';

    // Running totals across all sessions that day.
    int totalMins  = 0;
    double totalCost = 0.0;
    for (final e in _todayEntries) {
      totalMins  += (e['duration_minutes'] as int?  ?? 0);
      totalCost  += (e['total_cost']       as num? ?? 0).toDouble();
    }

    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Header row with refresh button
        Row(children: [
          const Icon(Icons.list_alt_rounded, color: _kTeal, size: 15),
          const SizedBox(width: 8),
          Expanded(
            child: Text(title,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 12.5, fontWeight: FontWeight.w800,
                    color: _kTeal)),
          ),
          if (_loadingTodayEntries)
            const SizedBox(
              width: 14, height: 14,
              child: CircularProgressIndicator(
                  strokeWidth: 1.5, color: Color(0xFF00F3FF)),
            )
          else
            GestureDetector(
              onTap: _loadTodayEntries,
              child: const Icon(Icons.refresh_rounded,
                  color: Color(0xFF00F3FF), size: 16),
            ),
        ]),
        const SizedBox(height: 10),

        if (_loadingTodayEntries && _todayEntries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: Text('Loading…',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 11, color: _kInkMuted)),
            ),
          )
        else if (_todayEntries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: Column(children: [
                Icon(Icons.inbox_rounded,
                    color: _kInkFaint, size: 28),
                const SizedBox(height: 6),
                Text('No sessions logged for this date',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 11, color: _kInkFaint)),
              ]),
            ),
          )
        else ...[
          // One row per session
          ..._todayEntries.map((e) {
            final code     = e['track_code']  as String? ?? '';
            final name     = e['track_name']  as String? ?? '';
            final mins     = e['duration_minutes'] as int? ?? 0;
            final cost     = (e['total_cost'] as num? ?? 0).toDouble();
            final project  = e['project_name'] as String? ?? '';
            final startedAt = DateTime.tryParse(e['started_at'] as String? ?? '');
            final endedAt   = DateTime.tryParse(e['ended_at']   as String? ?? '');
            final timeSlot  = (startedAt != null && endedAt != null)
                ? '${DateFormat('HH:mm').format(startedAt)} – ${DateFormat('HH:mm').format(endedAt)}'
                : '—';
            final trackColor = _getTrackColor(code);

            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withAlpha(6),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: trackColor.withAlpha(60)),
                ),
                child: Row(children: [
                  Container(
                    width: 36, height: 36,
                    decoration: BoxDecoration(
                      color: trackColor.withAlpha(28),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Center(
                      child: Text(code,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 9, fontWeight: FontWeight.w900,
                              color: trackColor)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 11, fontWeight: FontWeight.w700,
                              color: Colors.white),
                          overflow: TextOverflow.ellipsis),
                      Text('$timeSlot  ·  ${fmtMins(mins)}',
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 10, color: _kInkMuted)),
                      if (project.isNotEmpty)
                        Text(ProjectCatalog.displayName(project),
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 9, color: _kInkFaint),
                            overflow: TextOverflow.ellipsis),
                    ],
                  )),
                  Text(inrMoney(cost),
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 12, fontWeight: FontWeight.w800,
                          color: _kTeal)),
                  // Delete, so a wrong entry can be removed and logged again.
                  // There is no edit: changing one session's duration changes
                  // how the whole day rounds, and therefore what every other
                  // session that day should carry. Deleting and re-entering
                  // makes the app recompute all of them from scratch, which
                  // an in-place edit would have to do by hand and could get
                  // subtly wrong.
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: () => _confirmDeleteEntry(e),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.delete_outline_rounded,
                          size: 16, color: Colors.white.withAlpha(90)),
                    ),
                  ),
                ]),
              ),
            );
          }),

          // Day running total
          const DottedLine(color: Colors.white12, height: 1),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Flexible(
              child: Text(
                'Day total  ${fmtMins(totalMins)} · ${_todayEntries.length} session${_todayEntries.length == 1 ? '' : 's'}',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10, fontWeight: FontWeight.w700,
                    color: _kInkMuted),
              ),
            ),
            Text(
              inrMoney(totalCost),
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 13, fontWeight: FontWeight.w900,
                  color: _kTeal),
            ),
          ]),
        ],
      ]),
    );
  }

  /// The receipt beside the form: what will be saved, the rate, the hours
  /// NATRAX will actually bill, one total, and Save.
  ///
  /// Venue, track name and status are on the form right beside it, so they
  /// are not repeated here. With GST nil there is one total; the subtotal and
  /// tax rows come back by themselves if the current rate is ever above zero.
  Widget _buildTrackCheckoutCard() {
    final track = _tracks.firstWhere((t) => t['code'] == _trackCode, orElse: () => _tracks.first);
    final entryMins = _entryMins;
    final dayTotalMins = _sameDayMinutes + entryMins;
    final baseCost = _trackBaseCost;
    final hasCost = _costCtrl.text.trim().isNotEmpty;

    // Nil-rated: NATRAX bill this SEZ unit under Bond / LUT without IGST, so
    // the total a session carries is its cost.
    final gstRate = BillingBaseline.currentGstRate;
    final gst = baseCost * gstRate;
    final totalCost = baseCost * (1 + gstRate);

    // The hours actually charged for the day, from the same rules as the
    // cost (minimum, wet/dry pairing, blocks). Shown whenever they differ
    // from the time logged. The old note rounded on its own and ignored the
    // minimum: 45 min on T3W read "1 billable hr" and was charged two.
    final note = entryMins <= 0
        ? null
        : billedNote(
            code: _trackCode,
            dayMinutes: dayTotalMins,
            minHours: (track['minHrs'] as num).toDouble(),
            blockHours: (track['blockHrs'] as num?)?.toDouble(),
            siblingCeilHours: _siblingCeilHours,
            siblingCode: _siblingCode,
          );

    // With a typed total the card rate is no longer what this session works
    // out at, and showing it alone makes the receipt contradict its own
    // total. Both are shown, each labelled.
    final rate = _venue.ratesPending
        ? '— not recorded'
        : (_costEdited && entryMins > 0
            ? '${inrMoney((baseCost / (entryMins / 60.0)).roundToDouble())}/h'
                '  ·  card ${rateText(track)}'
            : rateText(track));

    return _card(
      accentColor: _kTeal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _summaryHeader('BOOKING SUMMARY'),
          const SizedBox(height: 12),
          const DottedLine(color: Colors.white24, height: 1),
          const SizedBox(height: 12),
          _receiptRow('Project', _trackProject, valueBold: true),
          const SizedBox(height: 7),
          _receiptRow('Track', _trackCode, valueBold: true),
          const SizedBox(height: 7),
          _receiptRow('Date', DateFormat('d MMM yyyy').format(_date)),
          const SizedBox(height: 7),
          _receiptRow(
              _moreRuns.isEmpty ? 'Time' : 'Times',
              [
                '${_start.format(context)} – ${_end.format(context)}',
                for (final r in _moreRuns) '${r.start.format(context)} – ${r.end.format(context)}',
              ].join('\n')),
          const SizedBox(height: 7),
          _receiptRow(
              'Duration',
              _moreRuns.isEmpty
                  ? fmtMins(entryMins)
                  : '${fmtMins(entryMins)} (${_moreRuns.length + 1} runs)'),
          const SizedBox(height: 7),
          _receiptRow(_costEdited ? 'Rate (your figure)' : 'Rate', rate),
          if (note != null) ...[
            const SizedBox(height: 10),
            _summaryNotice(Icons.info_outline_rounded, note, const Color(0xFFFFB547)),
          ],
          // A venue with no rate card would otherwise price every session at
          // zero, which reads as billed rather than unpriced.
          if (_venue.ratesPending) ...[
            const SizedBox(height: 10),
            _summaryNotice(
                Icons.warning_amber_rounded,
                '${_venue.shortName} has no rate card loaded. This session saves '
                    'with zero cost and will not appear in billing totals until '
                    'rates are entered.',
                const Color(0xFFF59E0B)),
          ],
          const SizedBox(height: 12),
          const DottedLine(color: Colors.white24, height: 1),
          const SizedBox(height: 12),
          if (gstRate > 0) ...[
            _receiptRow('Before tax', inrMoney(baseCost)),
            const SizedBox(height: 6),
            _receiptRow('GST (${(gstRate * 100).toStringAsFixed(0)}%)', inrMoney(gst)),
            const SizedBox(height: 10),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF042D2A), Color(0xFF021E20)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kTeal.withAlpha(77)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Total cost',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 13, fontWeight: FontWeight.w800, color: _kTeal)),
                const SizedBox(width: 10),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(hasCost ? inrMoney(totalCost) : '—',
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 17, fontWeight: FontWeight.w900, color: _kTeal)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _buildTrackSaveButton(),
          if (gstRate > 0) ...[
            const SizedBox(height: 6),
            Center(
              child: Text('Saved before tax',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 9, color: _kInkFaint, fontStyle: FontStyle.italic)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _summaryHeader(String title) {
    return Row(children: [
      Expanded(
        child: Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.5, color: _kTeal)),
      ),
      const SizedBox(width: 8),
      Text('${_venue.shortName} estimate',
          maxLines: 1,
          style: GoogleFonts.spaceGrotesk(fontSize: 10, color: _kInkMuted)),
    ]);
  }

  Widget _summaryNotice(IconData icon, String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withAlpha(60)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, color: color, size: 13),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(text,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 10.5, height: 1.35, color: color, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }

  Widget _buildTrackSaveButton() {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: _savingTrack ? null : _saveTrackEntry,
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFFFF9500),
          foregroundColor: Colors.black,
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          elevation: 0,
        ),
        icon: _savingTrack
            ? const SizedBox(width: 16, height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
            : const Icon(Icons.save_rounded, size: 18),
        label: Text(
          _savingTrack ? 'Saving...' : 'Save Track Session',
          style: GoogleFonts.spaceGrotesk(fontSize: 13, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }

  Widget _receiptRow(String label, String value, {bool valueBold = false, TextStyle? valueStyle}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 11,
            color: _kInkMuted,
          ),
        ),
        const SizedBox(width: 16),
        Flexible(
          child: Text(
            value,
            style: valueStyle ?? GoogleFonts.spaceGrotesk(
              fontSize: 11,
              fontWeight: valueBold ? FontWeight.w800 : FontWeight.w600,
              color: Colors.white,
            ),
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }

  Widget _buildServicesHeaderCard(bool showSelectedSummary) {
    return _card(
      accentColor: const Color(0xFFFF9500),
      margin: showSelectedSummary ? const EdgeInsets.fromLTRB(16, 4, 16, 0) : EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _cardTitle(Icons.receipt_long_rounded, 'NATRAX Other Services', const Color(0xFFFF9500)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: GestureDetector(
            onTap: _pickSvcDate,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(5), borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white.withAlpha(15)),
              ),
              child: Row(children: [
                const Icon(Icons.calendar_month_outlined, color: Color(0xFFFF9500), size: 15),
                const SizedBox(width: 8),
                Text(DateFormat('dd MMM yyyy').format(_svcDate),
                    style: GoogleFonts.spaceGrotesk(fontSize: 12, color: Colors.white70)),
              ]),
            ),
          )),
          const SizedBox(width: 10),
          Expanded(child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withAlpha(5), borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withAlpha(15)),
            ),
            child: DropdownButtonHideUnderline(child: DropdownButton<String>(
              value: _svcProject,
              isExpanded: true,
              dropdownColor: const Color(0xFF0A1025),
              style: GoogleFonts.spaceGrotesk(fontSize: 11, color: Colors.white70),
              items: ProjectCatalog.displayNames
                  .map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
              onChanged: (v) { if (v != null) setState(() => _svcProject = v); },
            )),
          )),
        ]),
        if (showSelectedSummary && _selectedLineCount > 0) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF4CAF50).withAlpha(20),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF4CAF50).withAlpha(60)),
            ),
            child: Row(children: [
              Text('$_selectedLineCount ${_selectedLineCount == 1 ? 'line' : 'lines'} selected',
                  style: GoogleFonts.spaceGrotesk(color: const Color(0xFF4CAF50), fontSize: 11)),
              const Spacer(),
              Text(inrMoney(_svcGrandTotal),
                  style: GoogleFonts.spaceGrotesk(
                      color: const Color(0xFF4CAF50), fontSize: 14, fontWeight: FontWeight.w800)),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _buildServicesCheckoutCard() {
    final grandTotal = _svcGrandTotal;
    // Nil-rated — see the note on the single-entry receipt above.
    final gst = grandTotal * BillingBaseline.currentGstRate;
    final totalCost = grandTotal * (1 + BillingBaseline.currentGstRate);
    final lines = _receiptLines;

    return _card(
      accentColor: _kTeal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _summaryHeader('SERVICES SUMMARY'),
          const SizedBox(height: 12),
          const DottedLine(color: Colors.white24, height: 1),
          const SizedBox(height: 12),

          _receiptRow('Project', _svcProject, valueBold: true),
          const SizedBox(height: 6),
          _receiptRow('Date', DateFormat('d MMM yyyy').format(_svcDate)),
          const SizedBox(height: 12),
          const DottedLine(color: Colors.white24, height: 1),
          const SizedBox(height: 12),
          
          Text(
            'SELECTED ITEMS',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: const Color(0xFFFF9500),
            ),
          ),
          const SizedBox(height: 8),
          
          if (lines.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'No services selected.\nSelect items from the left list,\nor add a custom charge.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    color: _kInkFaint,
                  ),
                ),
              ),
            ),
          ] else ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: lines.length,
                physics: const BouncingScrollPhysics(),
                itemBuilder: (context, idx) {
                  final line = lines[idx];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: Text(
                                      line.name,
                                      style: GoogleFonts.spaceGrotesk(fontSize: 10, color: Colors.white70, fontWeight: FontWeight.w600),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  // Marks the line as hand-typed rather than
                                  // off the rate card, matching the "Custom
                                  // charge" stamp the note carries into the
                                  // database.
                                  if (line.custom) ...[
                                    const SizedBox(width: 5),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: _customAccent.withAlpha(30),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: _customAccent.withAlpha(70)),
                                      ),
                                      child: Text(
                                        'CUSTOM',
                                        style: GoogleFonts.spaceGrotesk(fontSize: 7, fontWeight: FontWeight.w800, color: _customAccent),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              Text(
                                line.qtyDesc,
                                style: GoogleFonts.spaceGrotesk(fontSize: 9, color: _kInkMuted),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          inrMoney(line.total),
                          style: GoogleFonts.spaceGrotesk(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
          
          const SizedBox(height: 12),
          const DottedLine(color: Colors.white24, height: 1),
          const SizedBox(height: 12),
          
          // One total while GST is nil; the tax rows return by themselves if
          // the current rate is ever above zero.
          if (BillingBaseline.currentGstRate > 0) ...[
            _receiptRow('Before tax', inrMoney(grandTotal)),
            const SizedBox(height: 6),
            _receiptRow(
                'GST (${(BillingBaseline.currentGstRate * 100).toStringAsFixed(0)}%)',
                inrMoney(gst)),
            const SizedBox(height: 10),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF042D2A), Color(0xFF021E20)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kTeal.withAlpha(77)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Total cost',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 13, fontWeight: FontWeight.w800, color: _kTeal)),
                const SizedBox(width: 10),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(inrMoney(totalCost),
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 17, fontWeight: FontWeight.w900, color: _kTeal)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _buildServicesSubmitButton(inCard: true),
          if (BillingBaseline.currentGstRate > 0) ...[
            const SizedBox(height: 6),
            Center(
              child: Text('Saved before tax',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 9, color: _kInkFaint, fontStyle: FontStyle.italic)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildServicesSubmitButton({bool inCard = false}) {
    // A half-typed custom charge blocks the save. Said on the button rather
    // than only in a snack after the press, so the reason is on screen while
    // the row that needs finishing is still in front of them.
    final blocked = _hasUnfinishedCustomCharge;
    final nothingToSave = _selectedLineCount == 0;
    final btn = ElevatedButton.icon(
      onPressed:
          (_savingSvc || blocked || nothingToSave) ? null : _saveServices,
      style: ElevatedButton.styleFrom(
        backgroundColor: (blocked || nothingToSave)
            ? Colors.white.withAlpha(15) : const Color(0xFFFF9500),
        foregroundColor: Colors.black,
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        elevation: 0,
      ),
      icon: _savingSvc
          ? const SizedBox(width: 16, height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
          : const Icon(Icons.save_rounded, size: 18),
      label: Text(
        _savingSvc
            ? 'Saving...'
            : blocked
                ? 'Finish the custom charge'
                : nothingToSave
                    ? 'Select services above'
                    : 'Save $_selectedLineCount Line${_selectedLineCount == 1 ? '' : 's'} · ${inrMoney(_svcGrandTotal)}',
        style: GoogleFonts.spaceGrotesk(fontSize: 13, fontWeight: FontWeight.w800),
      ),
    );

    if (inCard) {
      return SizedBox(width: double.infinity, child: btn);
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      decoration: BoxDecoration(
        color: const Color(0xFF050811).withAlpha(230),
        border: Border(top: BorderSide(color: Colors.white.withAlpha(10))),
      ),
      child: SizedBox(
        width: double.infinity,
        child: btn,
      ),
    );
  }
}

// ─── Page colours and background ─────────────────────────────────────────────

const _kTeal = Color(0xFF00F3FF);
// Lifted on 10 Dec 2026 ("too light ... make it more appealing"): on the
// deeper panels the old slate (0xFF94A3B8 / 0xFF6B7490) read as faded.
const _kInkSecondary = Color(0xFFB8C3D6);
const _kInkMuted = Color(0xFF8C97B2);

/// The dimmest text: footnotes, empty states (was 0xFF4A5470).
const _kInkFaint = Color(0xFF6E7896);

/// The panel fill: deep navy, nearly opaque, so the wallpaper no longer
/// washes the page grey (10 Dec 2026).
const _kPanelTop = Color(0xF2131D33);
const _kPanelBottom = Color(0xF8070B17);

/// The fill of a box, chip or tile sitting on a panel: darker than the panel.
const _kWell = Color(0xFF0A1122);

/// The page's soft colour glows, painted once. They were three gradient
/// circles rebuilt with every setState of the form; the same look, now on a
/// layer of its own that nothing in front of it repaints.
class _GlowPainter extends CustomPainter {
  const _GlowPainter();

  void _glow(Canvas canvas, Offset c, double r, Color color, double alpha) {
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(colors: [
          color.withValues(alpha: alpha),
          color.withValues(alpha: 0),
        ]).createShader(Rect.fromCircle(center: c, radius: r)),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Where the three glows sat before: amber top-left, cyan bottom-right,
    // purple on the right a little down.
    _glow(canvas, const Offset(160, 70), 190, const Color(0xFFFFB547), 0.12);
    _glow(canvas, Offset(size.width - 140, size.height - 80), 160, _kTeal, 0.12);
    _glow(canvas, Offset(size.width - 75, 400), 150, const Color(0xFFA855F7), 0.10);
  }

  @override
  bool shouldRepaint(_GlowPainter old) => false;
}

// ─── Dotted Line widget for receipt layout ───────────────────────────────────

class DottedLine extends StatelessWidget {
  final Color color;
  final double height;
  const DottedLine({super.key, this.color = Colors.white24, this.height = 1});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final boxWidth = constraints.constrainWidth();
        const dashWidth = 4.0;
        const dashSpace = 3.0;
        final dashCount = (boxWidth / (dashWidth + dashSpace)).floor();
        return Flex(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          direction: Axis.horizontal,
          children: List.generate(dashCount, (_) {
            return SizedBox(
              width: dashWidth,
              height: height,
              child: DecoratedBox(
                decoration: BoxDecoration(color: color),
              ),
            );
          }),
        );
      },
    );
  }
}
