import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/billing_baseline.dart';
import 'analyser_figures.dart';
import 'analyser_reads.dart';
import 'analyser_widgets.dart';
import 'day_entries_dialog.dart';
import '../../services/day_entries_service.dart';
import '../../services/muster_service.dart';
import '../../services/natrax_reconciler.dart' show ServiceCategory;
import '../../services/natrax_invoice_parser.dart';
import '../../services/project_catalog.dart';
import '../../services/month_utilisation_export.dart';
import '../../services/project_manager.dart';
import '../../theme/app_theme.dart';

// ─── Data models ──────────────────────────────────────────────────────────────
class _Session {
  final String id;
  final String trackName;
  final String trackCode;
  final DateTime date;
  final int durationMinutes;
  final double trackCostExcl;
  final double svcCostExcl;
  final String? projectName;
  final String? notes;

  /// `project_name` exactly as stored, for [ProjectManager.sessionBelongsTo].
  final String? rawProject;

  /// EV charging on this session's service lines, if any — units and rupees.
  final double evUnits;
  final double evCost;

  double get subtotalExcl => trackCostExcl + svcCostExcl;
  double get gst => subtotalExcl * 0.18;
  double get totalIncl => subtotalExcl * 1.18;

  const _Session({
    required this.id,
    required this.trackName,
    required this.trackCode,
    required this.date,
    required this.durationMinutes,
    required this.trackCostExcl,
    required this.svcCostExcl,
    this.projectName,
    this.notes,
    this.rawProject,
    this.evUnits = 0,
    this.evCost = 0,
  });

  /// This session as the track and day tables read it.
  TrackRun get asRun => TrackRun(
        date: date,
        code: trackCode.isNotEmpty ? trackCode : trackName,
        minutes: durationMinutes,
        cost: trackCostExcl,
        evUnits: evUnits,
        evCost: evCost,
        project: projectName ?? 'Mahindra EV PoC',
        hasComment: DayEntriesService.commentOf(notes).isNotEmpty,
      );
}

/// One `session_additional_services` row, kept whole.
///
/// Summing these into the session cost was enough while the panel showed a
/// single "Track Access + Accessories" line. An invoice names them one by one
/// — EV charger, weighment pad, refreshment, water — so the quantity and the
/// name have to survive the journey.
class _ServiceRow {
  final String name;
  final double quantity;
  final double cost;
  const _ServiceRow({
    required this.name,
    required this.quantity,
    required this.cost,
  });
}

/// What NATRAX invoiced for one line, beside what we recorded.
///
/// Neither side is edited into the other. Our register and the invoice
/// disagree in both directions — NATRAX under-billed High Speed in September
/// while our own record carried nearly 100 extra EV units and somebody else's
/// weighing pad — and correcting one to match the other destroys the evidence
/// of both.
class _InvoicedLine {
  final double invoiced;
  final String note;
  const _InvoicedLine({required this.invoiced, this.note = ''});
}

/// Figures read off a stored invoice, waiting in the NATRAX column for the
/// user to check and save. Never written by itself.
class _Draft {
  final String invoiceNumber;

  /// Line key → the invoice's figure and the note it would be saved with.
  final Map<String, _InvoicedLine> lines;

  /// Invoice lines left for the user, as "description — why".
  final List<String> skipped;
  const _Draft({
    required this.invoiceNumber,
    required this.lines,
    required this.skipped,
  });
}

/// Everything one full load read, kept so that picking another vehicle only
/// has to ask for that vehicle's muster charges.
class _Loaded {
  final List<_Session> sessions;
  final Map<String, List<_ServiceRow>> serviceRows;
  final List<_ProjectTally> tallies;
  final Map<String, _MonthGroup> monthsAll;

  /// Mahindra EV PoC's own charges, when a pinned month needs them.
  final ProjectCharges? evCharges;

  /// Null when the muster could not be read: man-days are then unknown,
  /// not zero.
  final List<MusterDay>? muster;
  const _Loaded({
    required this.sessions,
    required this.serviceRows,
    required this.tallies,
    required this.monthsAll,
    required this.evCharges,
    required this.muster,
  });
}

/// The figures for the selected month, worked out once per load or
/// selection rather than on every rebuild.
class _View {
  final _MonthGroup? vehicle;
  final _MonthGroup? account;
  final TrackTable byTrack;
  final DayTable byDate;
  final InvoiceCheck check;
  final List<KpiTile> accountTiles;
  final List<KpiTile> vehicleTiles;
  final List<double> ringValues;
  final List<Color> ringColors;
  const _View({
    required this.vehicle,
    required this.account,
    required this.byTrack,
    required this.byDate,
    required this.check,
    required this.accountTiles,
    required this.vehicleTiles,
    required this.ringValues,
    required this.ringColors,
  });
}

/// One entry behind a line, so a figure can be opened up and accounted for.
///
/// "278 units" is not a number anybody can check. The six dated entries that
/// add up to it are.
class _LineEntry {
  final DateTime date;
  final String detail;
  final double cost;
  const _LineEntry({
    required this.date,
    required this.detail,
    required this.cost,
  });
}

/// A service summed across a month, as it would appear on an invoice line.
class _ServiceLine {
  final String name;
  double quantity = 0;
  double cost = 0;
  final List<_LineEntry> entries = [];
  _ServiceLine({required this.name});
}

/// One track, summed across a month for a single programme.
class _TrackLine {
  final String code;
  final String name;
  int minutes = 0;
  double cost = 0;
  _TrackLine({required this.code, required this.name});

  /// The code, or the name when there is no code — as `invoice_lines` keys it.
  String get lineKey => code.isEmpty ? name : code;
}

/// Writes the selected month to a .xlsx, with the detail this panel cannot
/// carry: every day, every track, and the clock times of every run.
///
/// Disabled on "All Months", which is a running total rather than a billing
/// period — NATRAX issue one utilisation sheet per month and there is nothing
/// to reconcile a multi-month file against.
class _ExportMonthButton extends StatefulWidget {
  final _MonthGroup? month;
  final String project;
  const _ExportMonthButton({required this.month, required this.project});

  @override
  State<_ExportMonthButton> createState() => _ExportMonthButtonState();
}

class _ExportMonthButtonState extends State<_ExportMonthButton> {
  bool _busy = false;

  DateTime? get _monthDate {
    final key = widget.month?.monthKey ?? '';
    final p = key.split('-');
    if (p.length != 2) return null;
    final y = int.tryParse(p[0]), m = int.tryParse(p[1]);
    return (y == null || m == null) ? null : DateTime(y, m);
  }

  Future<void> _run() async {
    final month = _monthDate;
    if (month == null) return;
    setState(() => _busy = true);
    try {
      // Every programme, always. One NATRAX sheet covers the whole account,
      // so a file scoped to the vehicle on screen could not be held against
      // it without the reader doing the arithmetic again by hand.
      final name = await MonthUtilisationExport.run(month: month);
      if (mounted) _say('Downloaded $name');
    } catch (e) {
      if (mounted) _say('Could not export: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String text, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text,
          style: const TextStyle(fontFamily: 'Space Grotesk')),
      backgroundColor:
          error ? const Color(0xFF5A1A1A) : const Color(0xFF0A1025),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final can = _monthDate != null && !_busy;
    const c = Color(0xFF00F3FF);
    return Tooltip(
      message: _monthDate == null
          ? 'Pick a single month to export'
          : 'Day by day, track by track, with in and out times',
      child: GestureDetector(
        onTap: can ? _run : null,
        child: MouseRegion(
          cursor: can ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            opacity: can ? 1 : 0.4,
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: c.withOpacity(0.12),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: c.withOpacity(0.5)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                _busy
                    ? const SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(
                            strokeWidth: 1.6, color: c))
                    : const Icon(Icons.download_rounded, size: 11, color: c),
                const SizedBox(width: 5),
                Text(_busy ? 'Exporting...' : 'Export month',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 9, fontWeight: FontWeight.w700, color: c)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _MonthGroup {
  final String monthKey; // 'YYYY-MM'
  final String label;    // 'April 2026'
  final List<_Session> sessions;
  final double workshopRental;   // from BillingBaseline (pinned months only)
  final double? trackAccOverride;
  final double manpowerCost;      // sum of head_count × rate from manpower_muster (kind=manpower)
  final double workshopMusterCost; // sum of workshop days × ₹5,000 from manpower_muster (kind=workshop)

  /// Track + accessories split by the programme each session is filed under.
  /// Only filled on the all-programmes groups the invoice panel shows; the
  /// vehicle-scoped groups behind the charts leave it empty.
  final Map<String, double> programmeSplit;

  /// Every additional service in the month, summed by name, so each one gets
  /// its own invoice line.
  final List<_ServiceLine> serviceLines;

  // A group is built once per load and never changed after, so its derived
  // figures are worked out on first use and kept (`late final`) instead of
  // being folded again on every rebuild.
  late final double trackAcc =
      trackAccOverride ?? sessions.fold(0.0, (s, e) => s + e.subtotalExcl);

  /// Total ex-GST for the month: track + workshop rental (baseline) +
  /// manpower (muster) + workshop muster. Workshop rental and workshopMusterCost
  /// are never both non-zero for the same month — pinned months use the baseline
  /// rental, computed months use the muster.
  late final double subtotalExcl =
      trackAcc + workshopRental + manpowerCost + workshopMusterCost;
  double get gst => subtotalExcl * 0.18;
  double get totalIncl => subtotalExcl * 1.18;
  late final int totalMinutes =
      sessions.fold(0, (s, e) => s + e.durationMinutes);

  _MonthGroup({
    required this.monthKey,
    required this.label,
    required this.sessions,
    required this.workshopRental,
    this.trackAccOverride,
    this.manpowerCost = 0.0,
    this.workshopMusterCost = 0.0,
    this.programmeSplit = const {},
    this.serviceLines = const [],
  });

  /// Track time only — the services are listed separately on the invoice
  /// panel, so showing them inside the track figure would count them twice.
  double get trackOnly =>
      trackAcc - serviceLines.fold<double>(0.0, (s, e) => s + e.cost);

  /// Each programme's track lines for the month, summed per track.
  late final Map<String, List<_TrackLine>> trackLinesByProgramme = () {
    final out = <String, Map<String, _TrackLine>>{};
    for (final s in sessions) {
      final p = s.projectName ?? 'Mahindra EV PoC';
      final key = s.trackCode.isEmpty ? s.trackName : s.trackCode;
      final line = out
          .putIfAbsent(p, () => {})
          .putIfAbsent(key, () => _TrackLine(code: s.trackCode, name: s.trackName));
      line.minutes += s.durationMinutes;
      line.cost += s.trackCostExcl;
    }
    return {
      for (final e in out.entries)
        e.key: e.value.values.toList()
          ..sort((a, b) => b.cost.compareTo(a.cost)),
    };
  }();

  /// The runs behind each track line, by its `invoice_lines` key, so a line
  /// can be opened up without searching every session again.
  late final Map<String, List<_LineEntry>> trackEntries = () {
    final out = <String, List<_LineEntry>>{};
    for (final s in sessions) {
      final p = s.projectName ?? 'Mahindra EV PoC';
      final key = s.trackCode.isEmpty ? s.trackName : s.trackCode;
      out.putIfAbsent('track:$p:$key', () => []).add(_LineEntry(
            date: s.date,
            detail: '${s.durationMinutes} min',
            cost: s.trackCostExcl,
          ));
    }
    return out;
  }();

  /// Every line the invoice panel lists, keyed as `invoice_lines` saves it.
  /// One list, so the lines shown and the lines totalled cannot drift apart.
  late final List<ChargeLine> chargeLines = [
    for (final e in trackLinesByProgramme.entries)
      for (final l in e.value)
        ChargeLine('track:${e.key}:${l.lineKey}', l.cost, ChargeKind.track),
    for (final s in serviceLines)
      ChargeLine('service:${s.name}', s.cost, ChargeKind.service),
    if (workshopMusterCost > 0)
      ChargeLine('workshop', workshopMusterCost, ChargeKind.workshopAccrued),
    if (workshopRental > 0)
      ChargeLine('workshop_rental', workshopRental, ChargeKind.workshopPinned),
    if (manpowerCost > 0)
      ChargeLine('manpower', manpowerCost, ChargeKind.manpower),
  ];
}

/// A hand-entered correction putting a month onto the invoice that actually
/// arrived.
///
/// What the sessions compute and what NATRAX bills can differ by a few hundred
/// rupees — a part-hour rounded their way, a support line priced on the day, a
/// round-off at the foot of the invoice. The figure of record is the invoice,
/// so the month can be nudged onto it; [reason] is required so the nudge is
/// never an unexplained number.
class _MonthAdjustment {
  final String month; // 'YYYY-MM'
  final double amount; // signed — negative brings the total down
  final String reason;
  const _MonthAdjustment({
    required this.month,
    required this.amount,
    required this.reason,
  });
}

/// Where sessions are actually filed, as opposed to where they are being
/// looked for.
///
/// A session carries whichever `project_name` was globally selected when it was
/// entered — manual entry seeds its dropdown from [ProjectManager] — so work
/// done on one programme while another was selected is filed under the wrong
/// one. Nothing in the app said so: the Analyser simply showed fewer sessions
/// than expected, or none, and the reason was invisible without database
/// access the app's own users do not have.
///
/// Counted across every completed session BEFORE the project filter, so it
/// describes the table rather than the current view.
class _ProjectTally {
  final String label;
  int count = 0;
  double cost = 0;
  /// Rows with an empty or 'General' project_name, folded into Mahindra EV PoC
  /// by convention. Worth stating separately — they are filed by default, not
  /// by anybody's choice.
  int untagged = 0;
  DateTime? first;
  DateTime? last;
  _ProjectTally({required this.label});
}

// ─── Screen ───────────────────────────────────────────────────────────────────
class MonthlyInvoicesScreen extends StatefulWidget {
  const MonthlyInvoicesScreen({super.key, this.reads});

  /// Where the data comes from. Null in the app (Supabase); a test passes
  /// rows shaped like the real ones so the page can be laid out without it.
  final AnalyserReads? reads;

  @override
  State<MonthlyInvoicesScreen> createState() => _MonthlyInvoicesScreenState();
}

class _MonthlyInvoicesScreenState extends State<MonthlyInvoicesScreen> {
  AnalyserReads get _reads => widget.reads ?? const AnalyserReads();

  bool _isLoading = true;

  /// The last full load, so a vehicle switch re-reads only its own charges.
  _Loaded? _loaded;

  /// A vehicle picked whose figures are still being read. The chips show it
  /// as chosen at once; the page keeps the old vehicle's figures, under the
  /// old vehicle's name, until the new ones are in.
  String? _pendingProject;

  /// The selected month's figures, worked out once and kept until the data
  /// or the selection changes. See [_changed].
  _View? _cachedView;
  _View get _view => _cachedView ??= _computeView();

  /// Invoices whose lines are stored, by 'YYYY-MM' — what "Fill from
  /// invoice" can read from.
  Map<String, List<StoredInvoice>> _stored = {};

  /// Figures filled from an invoice and not saved yet, by 'YYYY-MM'.
  final Map<String, _Draft> _drafts = {};
  bool _savingDraft = false;
  bool _fillBusy = false;

  /// The banner over a filled-in invoice, scrolled into view once filled:
  /// the Fill button sits below the lines, the banner and its Save above.
  final _fillBannerKey = GlobalKey();

  /// Man-days per 'YYYY-MM' for the vehicle on screen; null when the muster
  /// could not be read.
  Map<String, int>? _manDaysByMonth;

  /// The All Months groups, built once per load (they were rebuilt on every
  /// call, several times per frame).
  _MonthGroup? _allMonthsVehicle;
  _MonthGroup? _allMonthsAccount;
  List<_MonthGroup> _months = [];
  /// The same months totalled across every programme, keyed by 'YYYY-MM'.
  /// The invoice panel reads these; the charts read [_months].
  Map<String, _MonthGroup> _monthsAll = {};
  /// Hand-entered corrections onto the real invoice, keyed by 'YYYY-MM'.
  Map<String, _MonthAdjustment> _adjustments = {};

  /// What NATRAX invoiced, per line, keyed 'YYYY-MM|line_key'. A line with no
  /// entry has not been checked against the invoice yet.
  Map<String, _InvoicedLine> _invoiced = {};

  String _lineKey(String month, String key) => '$month|$key';
  _InvoicedLine? _invoicedFor(String month, String key) =>
      _invoiced[_lineKey(month, key)];
  int _selectedMonthIdx = 0;
  String _activeProject = '';

  /// Every programme present in the session table, with what is filed to it.
  /// Independent of [_activeProject] — this is the ground truth the view is
  /// a filtered slice of.
  List<_ProjectTally> _tallies = [];

  /// Man-days worked against a PO that carries no day rate yet, so they price
  /// at nothing. Real days; shown rather than left to read as free.
  int _unpricedManDays = 0;

  // Formatters
  final _inr = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
  final _compact = NumberFormat.compactCurrency(locale: 'en_IN', symbol: '₹', decimalDigits: 1);

  /// Runs [fn] in setState and drops the kept figures, so the next build
  /// works them out again from what changed.
  void _changed(VoidCallback fn) => setState(() {
        fn();
        _cachedView = null;
      });

  Color get primaryColor => AppTheme.primary;

  Color _getTrackColor(String trackKey) {
    final key = trackKey.toUpperCase();
    if (key.contains('T1') || key.contains('HST')) {
      return const Color(0xFF00F3FF); // Cyan
    } else if (key.contains('T2') || key.contains('DYN')) {
      return const Color(0xFFFFB547); // Orange/Yellow
    } else if (key.contains('T3') || key.contains('BRK') || key.contains('WET')) {
      return const Color(0xFFFF4D6A); // Red
    } else if (key.contains('T7') || key.contains('HDL')) {
      return const Color(0xFFA855F7); // Purple
    } else if (key.contains('T8') || key.contains('CMF')) {
      return const Color(0xFF4ADE80); // Green
    } else if (key.contains('T11') || key.contains('WSP')) {
      return const Color(0xFF38BDF8); // Light Blue
    }
    return const Color(0xFFFF6B00); // Proving Ground Orange fallback
  }

  // ── Canonical Excel data: NATRAX_Comprehensive_Billing_Final_V15 ──────────
  // Single source of truth, shared with the PO Tracker so the two screens
  // cannot report different figures for the same month.
  Map<String, double> get _workshopByMonth => {
        for (final m in BillingBaseline.forProject(_activeProject))
          m.month: m.workshopRental,
      };

  /// Only months carrying a fixed figure. A month absent from this map falls
  /// through to the summed session costs, which is exactly what a
  /// session-costed month should do.
  Map<String, double> get _trackAccByMonth => {
        for (final m in BillingBaseline.forProject(_activeProject))
          if (m.trackAndAccessories != null)
            m.month: m.trackAndAccessories!,
      };

  @override
  void initState() {
    super.initState();
    // The Analyser is vehicle-scoped and INDEPENDENT of the globally selected
    // project — default to the active one. The choice is the row of chips in
    // the header, always in view, so nothing pops up asking for it on open.
    _activeProject = ProjectManager.instance.activeProject;
    // Workshop rental and manpower cost on this screen are priced off the
    // muster, so a day marked there changes figures here. Without this the
    // Analyser kept whatever it read when it opened.
    MusterService.instance.addListener(_onMusterChanged);
    _loadData();
  }

  @override
  void dispose() {
    MusterService.instance.removeListener(_onMusterChanged);
    super.dispose();
  }

  void _onMusterChanged() {
    if (mounted) _loadData();
  }

  // Vehicles the Analyser can scope to. Read from the catalogue so a new
  // programme appears here without a second edit, but still held separately
  // from ProjectManager so the Analyser selection stays independent of the
  // globally selected project.
  static List<Programme> get _analyserVehicles => ProjectCatalog.all;

  /// Show [name]'s figures.
  ///
  /// Everything but that vehicle's muster charges was already read and is
  /// the same whichever vehicle is on screen, so only those are asked for;
  /// the rest is rebuilt from what the last load kept. Never touches
  /// ProjectManager: this screen's choice is its own.
  Future<void> _selectVehicle(String name) async {
    if (name == (_pendingProject ?? _activeProject)) return;
    final loaded = _loaded;
    if (loaded == null || _isLoading || _refreshing) {
      // A load is under way (or failed): start again for this vehicle, on
      // its newest month.
      _changed(() {
        _activeProject = name;
        _pendingProject = null;
        _selectedMonthIdx = 0;
      });
      _loadData(stayOnMonth: false);
      return;
    }
    setState(() => _pendingProject = name);
    try {
      final charges = await _reads.charges(name);
      if (!mounted || _pendingProject != name) return;
      _changed(() {
        _activeProject = name;
        _pendingProject = null;
        _applyVehicle(loaded, charges);
        _selectedMonthIdx = 0;
      });
    } catch (_) {
      if (!mounted || _pendingProject != name) return;
      _changed(() {
        _activeProject = name;
        _pendingProject = null;
        _selectedMonthIdx = 0;
      });
      _loadData(stayOnMonth: false);
    }
  }

  static const _evLabel = 'Mahindra EV PoC';

  /// A pinned Mahindra EV month carries an invoice-backed workshop rental,
  /// so that programme's own mustered workshop has to come back out of it.
  static bool get _evRentalPinned =>
      BillingBaseline.forProject(_evLabel).any((b) => b.workshopRental > 0);

  /// [f], or [fallback] if it fails — for the reads the screen can open
  /// without.
  static Future<T> _optional<T>(Future<T> f, T fallback) =>
      f.then((v) => v, onError: (Object _) => fallback);

  /// A reload after the first load keeps the page on screen with a thin bar
  /// under the header, rather than swapping everything for a spinner.
  bool _refreshing = false;

  /// Counts loads, so only the latest one started is shown: two can overlap
  /// (the muster changes while a reload is reading).
  int _loadGen = 0;

  Future<void> _loadData({bool stayOnMonth = true}) async {
    final gen = ++_loadGen;
    setState(() {
      if (_loaded == null) {
        _isLoading = true;
      } else {
        _refreshing = true;
      }
    });
    final reads = _reads;
    final project = _activeProject;
    // The month on screen, so a reload (a day edited, the muster changed)
    // stays on it instead of jumping back to the newest month.
    final keepMonth = stayOnMonth ? _selected?.monthKey : null;
    try {
      // Every read that does not need another's answer starts now; they used
      // to run one after another. Only the service lines wait, because they
      // are asked for by session id.
      final sessionsF = reads.sessions();
      final servicesF = sessionsF.then(
          (rows) => reads.services([for (final s in rows) s['id'] as String]));
      final vehicleF = reads.charges(project);
      final allF = reads.charges(null);
      final Future<ProjectCharges?> evF = !_evRentalPinned
          ? Future.value(null)
          : BillingBaseline.isMahindraEv(project)
              ? vehicleF
              : reads.charges(_evLabel);
      // Optional: an older database has no `month_adjustments` or
      // `invoice_lines` table and the Analyser still has to open, so a
      // failure there means "none recorded", never a broken screen. An
      // unreadable muster leaves man-days unknown, not zero.
      final adjF = _optional(reads.adjustments(), const <Map<String, dynamic>>[]);
      final linesF =
          _optional(reads.invoiceLines(), const <Map<String, dynamic>>[]);
      final musterF = _optional<List<MusterDay>?>(reads.musterDays(), null);
      final storedF = _optional(
          reads.storedInvoices(), const <String, List<StoredInvoice>>{});
      await Future.wait<Object?>(
          [sessionsF, servicesF, vehicleF, allF, evF, adjF, linesF, musterF, storedF]);

      final loaded = _buildAccount(
        sessionsRaw: await sessionsF,
        svcsRaw: await servicesF,
        chargesAll: await allF,
        evCharges: await evF,
        muster: await musterF,
      );
      final adjustments = _parseAdjustments(await adjF);
      final invoiced = _parseInvoiced(await linesF);
      final vehicleCharges = await vehicleF;
      final stored = await storedF;

      // A newer load has started; it will finish.
      if (!mounted || gen != _loadGen) return;
      // The vehicle changed on a chip while this was reading: read again
      // for the one now on screen.
      if (project != _activeProject) {
        _loadData();
        return;
      }
      _changed(() {
        _loaded = loaded;
        _adjustments = adjustments;
        _invoiced = invoiced;
        _stored = stored;
        _tallies = loaded.tallies;
        _monthsAll = loaded.monthsAll;
        _allMonthsAccount = _sumAccount(loaded.monthsAll);
        _applyVehicle(loaded, vehicleCharges);
        final i = keepMonth == null
            ? -1
            : _months.indexWhere((m) => m.monthKey == keepMonth);
        _selectedMonthIdx = keepMonth == 'all'
            ? _months.length
            : (i < 0 ? 0 : i);
        _isLoading = false;
        _refreshing = false;
      });
    } catch (e) {
      if (mounted && gen == _loadGen) {
        setState(() {
          _isLoading = false;
          _refreshing = false;
        });
      }
    }
  }

  /// Everything that is the same whichever vehicle is picked: every session,
  /// the services on them, where sessions are filed, and the all-programmes
  /// months the invoice panel reads.
  static _Loaded _buildAccount({
    required List<Map<String, dynamic>> sessionsRaw,
    required List<Map<String, dynamic>> svcsRaw,
    required ProjectCharges chargesAll,
    required ProjectCharges? evCharges,
    required List<MusterDay>? muster,
  }) {
      final Map<String, double> svcMap = {};
      // The same rows again, kept whole rather than summed, so the invoice
      // panel can show "EV charger 181 units" and "Refreshment 46 Nos" as
      // their own lines instead of one lump called Accessories.
      final Map<String, List<_ServiceRow>> svcRowsBySession = {};
      for (final svc in svcsRaw) {
        final sid = svc['session_id'] as String;
        final c = (svc['total_cost'] as num?)?.toDouble() ?? 0.0;
        svcMap[sid] = (svcMap[sid] ?? 0) + c;
        svcRowsBySession.putIfAbsent(sid, () => []).add(_ServiceRow(
              name: (svc['service_name'] as String?)?.trim() ?? 'Other service',
              quantity: (svc['quantity'] as num?)?.toDouble() ?? 0.0,
              cost: c,
            ));
      }

      // Tally every session by the programme it is filed under, BEFORE the
      // scope filter below drops the ones this view is not showing. Costs
      // nothing extra — these are the rows already fetched.
      final tallyMap = <String, _ProjectTally>{};
      for (final s in sessionsRaw) {
        final raw = (s['project_name'] as String?)?.trim() ?? '';
        final defaulted = raw.isEmpty || raw.toLowerCase() == 'general';
        final label =
            defaulted ? 'Mahindra EV PoC' : ProjectCatalog.displayName(raw);
        final t = tallyMap.putIfAbsent(label, () => _ProjectTally(label: label));
        t.count++;
        t.cost += (s['total_cost'] as num?)?.toDouble() ?? 0.0;
        if (defaulted) t.untagged++;
        final d = DateTime.tryParse(s['started_at'] as String? ?? '');
        if (d != null) {
          if (t.first == null || d.isBefore(t.first!)) t.first = d;
          if (t.last == null || d.isAfter(t.last!)) t.last = d;
        }
      }
      final tallies = tallyMap.values.toList()
        ..sort((a, b) => b.count.compareTo(a.count));

      // Every session, whatever programme it is filed under. NATRAX invoices
      // the account, not one programme, so the invoice panel has to total them
      // all or it can never match the bill that arrives. The charts take the
      // vehicle being analysed out of these in [_applyVehicle].
      final everySession = <_Session>[];
      for (final s in sessionsRaw) {
        final rawProj = (s['project_name'] as String?)?.trim() ?? '';
        final projName = (rawProj.isEmpty || rawProj.toLowerCase() == 'general')
            ? 'Mahindra EV PoC'
            : rawProj;

        final date = DateTime.tryParse(s['started_at'] as String? ?? '') ?? DateTime.now();
        var evUnits = 0.0, evCost = 0.0;
        for (final r in (svcRowsBySession[s['id'] as String] ?? const <_ServiceRow>[])) {
          if (ServiceCategory.isEv(r.name)) {
            evUnits += r.quantity;
            evCost += r.cost;
          }
        }
        final session = _Session(
          id: s['id'] as String,
          trackName: s['track_name'] as String? ?? '—',
          trackCode: s['track_code'] as String? ?? '',
          date: date,
          durationMinutes: s['duration_minutes'] as int? ?? 0,
          trackCostExcl: (s['total_cost'] as num?)?.toDouble() ?? 0.0,
          svcCostExcl: svcMap[s['id'] as String] ?? 0.0,
          projectName: projName,
          notes: s['notes'] as String?,
          rawProject: rawProj,
          evUnits: evUnits,
          evCost: evCost,
        );
        everySession.add(session);
      }

      // ── All-programmes months, for the invoice panel ─────────────────────
      // One NATRAX invoice covers every programme on the account, so the panel
      // that is meant to read like that invoice totals every programme too.
      // [chargesAll] was asked for with null, which totals them in one call
      // instead of asking per programme and adding the answers up.
      const evLabel = _evLabel;
      final evBaseline = BillingBaseline.forProject(evLabel);
      final evTrackByMonth = <String, double>{
        for (final b in evBaseline)
          if (b.trackAndAccessories != null) b.month: b.trackAndAccessories!,
      };
      final evRentalByMonth = <String, double>{
        for (final b in evBaseline) b.month: b.workshopRental,
      };
      // [evCharges] is only needed to keep a pinned month honest: the rental
      // already carries Mahindra EV's workshop, so that programme's mustered
      // workshop has to come back out while every other programme's stays in.

      final Map<String, List<_Session>> everyByMonth = {};
      for (final s in everySession) {
        everyByMonth
            .putIfAbsent(s.date.toIso8601String().substring(0, 7), () => [])
            .add(s);
      }

      final monthsAll = <String, _MonthGroup>{};
      final everyKey = <String>{
        ...everyByMonth.keys,
        ...chargesAll.manpowerByMonth.keys,
        ...chargesAll.workshopByMonth.keys,
      };
      for (final mk in everyKey) {
        final rows = (everyByMonth[mk] ?? const <_Session>[]).toList()
          ..sort((a, b) => a.date.compareTo(b.date));
        final split = <String, double>{};
        for (final s in rows) {
          final p = s.projectName ?? evLabel;
          split[p] = (split[p] ?? 0) + s.subtotalExcl;
        }
        // A pinned Mahindra EV month is invoice-backed. It replaces that
        // programme's own sessions for the month; it is never added on top.
        final evPinned = evTrackByMonth[mk];
        if (evPinned != null) split[evLabel] = evPinned;

        final rental = evRentalByMonth[mk] ?? 0.0;
        final musterWorkshop = chargesAll.workshopByMonth[mk] ?? 0.0;
        final double workshopMuster;
        if (rental > 0) {
          final rest = musterWorkshop - (evCharges?.workshopByMonth[mk] ?? 0.0);
          workshopMuster = rest > 0 ? rest : 0.0;
        } else {
          workshopMuster = musterWorkshop;
        }

        // Services for the month, summed by name so each gets its own line.
        final svcByName = <String, _ServiceLine>{};
        for (final s in rows) {
          for (final r in (svcRowsBySession[s.id] ?? const <_ServiceRow>[])) {
            final line =
                svcByName.putIfAbsent(r.name, () => _ServiceLine(name: r.name));
            line.quantity += r.quantity;
            line.cost += r.cost;
            line.entries.add(_LineEntry(
              date: s.date,
              detail: r.quantity > 0
                  ? '${r.quantity % 1 == 0 ? r.quantity.toStringAsFixed(0) : r.quantity.toStringAsFixed(2)} x ${s.trackName}'
                  : s.trackName,
              cost: r.cost,
            ));
          }
        }

        monthsAll[mk] = _MonthGroup(
          monthKey: mk,
          label: DateFormat('MMMM yyyy').format(DateTime.parse('$mk-01')),
          sessions: rows,
          workshopRental: rental,
          trackAccOverride: split.values.fold<double>(0.0, (a, b) => a + b),
          manpowerCost: chargesAll.manpowerByMonth[mk] ?? 0.0,
          workshopMusterCost: workshopMuster,
          programmeSplit: split,
          serviceLines: svcByName.values.toList()
            ..sort((a, b) => b.cost.compareTo(a.cost)),
        );
      }

      return _Loaded(
        sessions: everySession,
        serviceRows: svcRowsBySession,
        tallies: tallies,
        monthsAll: monthsAll,
        evCharges: evCharges,
        muster: muster,
      );
  }

  static Map<String, _MonthAdjustment> _parseAdjustments(
      List<Map<String, dynamic>> rows) {
    final adjustments = <String, _MonthAdjustment>{};
    for (final a in rows) {
      final mk = (a['month'] as String?)?.trim();
      if (mk == null || mk.isEmpty) continue;
      adjustments[mk] = _MonthAdjustment(
        month: mk,
        amount: (a['amount'] as num?)?.toDouble() ?? 0.0,
        reason: (a['reason'] as String?)?.trim() ?? '',
      );
    }
    return adjustments;
  }

  static Map<String, _InvoicedLine> _parseInvoiced(
      List<Map<String, dynamic>> rows) {
    final invoiced = <String, _InvoicedLine>{};
    for (final r in rows) {
      final mk = (r['month'] as String?)?.trim();
      final lk = (r['line_key'] as String?)?.trim();
      if (mk == null || lk == null || mk.isEmpty || lk.isEmpty) continue;
      invoiced['$mk|$lk'] = _InvoicedLine(
        invoiced: (r['invoiced'] as num?)?.toDouble() ?? 0.0,
        note: (r['note'] as String?)?.trim() ?? '',
      );
    }
    return invoiced;
  }

  /// The vehicle on screen: its sessions, its months, its man-days.
  ///
  /// Scoped to the vehicle the Analyser is showing, NOT to the globally
  /// selected project. They are two independent selections by design —
  /// [_selectVehicle] deliberately never calls ProjectManager.setProject —
  /// and consulting the global one here put another programme's sessions
  /// under this heading, while the muster was correctly scoped to
  /// _activeProject. The screen reported one project's track time over
  /// another's manpower.
  void _applyVehicle(_Loaded loaded, ProjectCharges charges) {
    final project = _activeProject;
    final allSessions = [
      for (final s in loaded.sessions)
        if (ProjectManager.sessionBelongsTo(s.rawProject, project)) s,
    ];

    // ── Muster data: manpower + workshop charges ─────────────────────────
    // One shared call rather than a second copy of the rules here. This
    // used to fetch the muster itself and match project_name exactly in
    // SQL, which dropped every row with an empty or 'General' project — the
    // rows the session path folds into Mahindra EV PoC by convention —
    // so those days were invisible to every project, and the History panel,
    // which normalises them, reported different manpower for the same
    // programme.
    final Map<String, double> manpowerByMonth = charges.manpowerByMonth;
    final Map<String, double> workshopMusterByMonth = charges.workshopByMonth;
    // Days sitting on a PO with no rate yet are counted but not priced —
    // surfaced so they do not silently read as free.
    _unpricedManDays = charges.manpowerUnpricedDays;

    // Man-days are SUM(head_count) over manpower rows — counted here from
    // the same rows, by the same programme rule, because the charges above
    // carry them only as rupees.
    final muster = loaded.muster;
    _manDaysByMonth = muster == null
        ? null
        : () {
            final out = <String, int>{};
            for (final d in muster) {
              if (d.kind != MusterKind.manpower) continue;
              if (!ProjectManager.sessionBelongsTo(d.projectName, project)) {
                continue;
              }
              out[d.monthKey] = (out[d.monthKey] ?? 0) + d.headCount;
            }
            return out;
          }();

    final Map<String, List<_Session>> byMonth = {};
    for (final s in allSessions) {
      final mk = s.date.toIso8601String().substring(0, 7);
      byMonth.putIfAbsent(mk, () => []).add(s);
    }

    final isMahindraEV = BillingBaseline.isMahindraEv(project);

    final monthGroups = byMonth.entries.map((e) {
      final dt = DateTime.parse('${e.key}-01');
      final label = DateFormat('MMMM yyyy').format(dt);
      final rental = isMahindraEV ? (_workshopByMonth[e.key] ?? 0.0) : 0.0;
      final trackAccOverride = isMahindraEV ? _trackAccByMonth[e.key] : null;
      // Only use muster workshop cost for months not already pinned in
      // BillingBaseline — pinned months carry an invoice-backed workshop
      // rental and adding the muster on top would double-count it.
      final useBaselineWorkshop = rental > 0;
      return _MonthGroup(
        monthKey: e.key,
        label: label,
        sessions: e.value..sort((a, b) => a.date.compareTo(b.date)),
        workshopRental: rental,
        trackAccOverride: trackAccOverride,
        manpowerCost: manpowerByMonth[e.key] ?? 0.0,
        workshopMusterCost: useBaselineWorkshop
            ? 0.0
            : (workshopMusterByMonth[e.key] ?? 0.0),
      );
    }).toList()
      ..sort((a, b) => b.monthKey.compareTo(a.monthKey));

    // Also add months that have muster data but no track sessions yet.
    final existingKeys = monthGroups.map((m) => m.monthKey).toSet();
    final allMusterMonths = {
      ...manpowerByMonth.keys,
      ...workshopMusterByMonth.keys,
    };
    for (final mk in allMusterMonths) {
      if (existingKeys.contains(mk)) continue;
      final dt = DateTime.parse('$mk-01');
      final label = DateFormat('MMMM yyyy').format(dt);
      final rental = isMahindraEV ? (_workshopByMonth[mk] ?? 0.0) : 0.0;
      final useBaselineWorkshop = rental > 0;
      monthGroups.add(_MonthGroup(
        monthKey: mk,
        label: label,
        sessions: [],
        workshopRental: rental,
        manpowerCost: manpowerByMonth[mk] ?? 0.0,
        workshopMusterCost: useBaselineWorkshop
            ? 0.0
            : (workshopMusterByMonth[mk] ?? 0.0),
      ));
    }
    monthGroups.sort((a, b) => b.monthKey.compareTo(a.monthKey));
    _months = monthGroups;
    _allMonthsVehicle = _sumVehicle(monthGroups);
  }

  static _MonthGroup? _sumVehicle(List<_MonthGroup> months) {
    if (months.isEmpty) return null;
    final allSessions = months.expand((m) => m.sessions).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final totalWorkshop = months.fold(0.0, (s, m) => s + m.workshopRental);
    final totalManpower = months.fold(0.0, (s, m) => s + m.manpowerCost);
    final totalWorkshopMuster = months.fold(0.0, (s, m) => s + m.workshopMusterCost);
    final totalTrackAccOverride = months.any((m) => m.trackAccOverride != null)
        ? months.fold(0.0, (s, m) => s + (m.trackAccOverride ?? m.trackAcc))
        : null;
    return _MonthGroup(
      monthKey: 'all',
      label: 'All Months',
      sessions: allSessions,
      workshopRental: totalWorkshop,
      trackAccOverride: totalTrackAccOverride,
      manpowerCost: totalManpower,
      workshopMusterCost: totalWorkshopMuster,
    );
  }

  _MonthGroup? get _selected {
    if (_months.isEmpty) return null;
    if (_selectedMonthIdx == _months.length) {
      return _allMonthsVehicle;
    }
    return _months[_selectedMonthIdx.clamp(0, _months.length - 1)];
  }

  /// What the invoice panel shows for the selected month: every programme on
  /// the account, because that is what one NATRAX invoice covers. Falls back
  /// to the vehicle-scoped group if a month somehow has no all-programmes
  /// twin, so the panel shows a real figure rather than nothing.
  _MonthGroup? get _selectedAllProgrammes {
    final sel = _selected;
    if (sel == null) return null;
    if (sel.monthKey == 'all') return _allMonthsAccount ?? sel;
    return _monthsAll[sel.monthKey] ?? sel;
  }

  /// The selected month's figures. Called once per change (see [_view]).
  _View _computeView() {
    final vehicle = _selected;
    final account = _selectedAllProgrammes;
    final runs = [for (final s in vehicle?.sessions ?? const <_Session>[]) s.asRun];
    final byTrack = TrackTable.of(runs);
    final byDate = DayTable.of(runs);

    InvoiceCheck checkOf(_MonthGroup g) => InvoiceCheck.of(
        g.chargeLines, (k) => _invoicedFor(g.monthKey, k)?.invoiced);
    final InvoiceCheck check;
    if (account == null) {
      check = InvoiceCheck.none;
    } else if (account.monthKey == 'all') {
      // Lines are checked month by month; All Months adds those up.
      check = InvoiceCheck.sum(_monthsAll.values.map(checkOf));
    } else {
      check = checkOf(account);
    }
    final adjustment =
        account == null ? 0.0 : (_adjustments[account.monthKey]?.amount ?? 0.0);

    final int? manDays;
    final days = _manDaysByMonth;
    if (days == null || vehicle == null) {
      manDays = null;
    } else if (vehicle.monthKey == 'all') {
      manDays = days.values.fold<int>(0, (a, b) => a + b);
    } else {
      manDays = days[vehicle.monthKey] ?? 0;
    }

    final ring = byTrack.byHours;
    return _View(
      vehicle: vehicle,
      account: account,
      byTrack: byTrack,
      byDate: byDate,
      check: check,
      // The same figure as the Grand Total at the foot of the panel.
      accountTiles: accountTiles(
        ourTotal: (account?.subtotalExcl ?? 0) + adjustment,
        adjustment: adjustment,
        check: check,
      ),
      vehicleTiles: vehicleTiles(
        hours: byTrack.hours,
        billableHours: byTrack.billable,
        sessions: vehicle?.sessions.length ?? 0,
        trackDays: byDate.trackDays,
        manDays: manDays,
        workshopAccruedDays: (vehicle?.workshopMusterCost ?? 0) /
            BillingBaseline.workshopDayRate,
        workshopPinnedDays:
            (vehicle?.workshopRental ?? 0) / BillingBaseline.workshopDayRate,
      ),
      ringValues: [for (final r in ring) r.hours],
      ringColors: [for (final r in ring) _getTrackColor(r.code)],
    );
  }

  static _MonthGroup? _sumAccount(Map<String, _MonthGroup> monthsAll) {
    if (monthsAll.isEmpty) return null;
    final split = <String, double>{};
    final sessions = <_Session>[];
    final svc = <String, _ServiceLine>{};
    double rental = 0, manpower = 0, workshopMuster = 0, track = 0;
    for (final g in monthsAll.values) {
      sessions.addAll(g.sessions);
      rental += g.workshopRental;
      manpower += g.manpowerCost;
      workshopMuster += g.workshopMusterCost;
      track += g.trackAcc;
      g.programmeSplit.forEach((k, v) => split[k] = (split[k] ?? 0) + v);
      for (final l in g.serviceLines) {
        final line = svc.putIfAbsent(l.name, () => _ServiceLine(name: l.name));
        line.quantity += l.quantity;
        line.cost += l.cost;
        line.entries.addAll(l.entries);
      }
    }
    sessions.sort((a, b) => a.date.compareTo(b.date));
    return _MonthGroup(
      monthKey: 'all',
      label: 'All Months',
      sessions: sessions,
      workshopRental: rental,
      trackAccOverride: track,
      manpowerCost: manpower,
      workshopMusterCost: workshopMuster,
      programmeSplit: split,
      serviceLines: svc.values.toList()
        ..sort((a, b) => b.cost.compareTo(a.cost)),
    );
  }

  // ─── Build ─────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFF042024), // Premium deep teal-green gradient start
              const Color(0xFF030712), // Dark space black gradient end
            ],
            stops: const [0.0, 0.7],
          ),
        ),
        child: Stack(
          children: [
            // Ambient glows
            Positioned(
              top: -120, left: -100,
              child: Container(
                width: 480, height: 380,
                decoration: BoxDecoration(
                  gradient: RadialGradient(colors: [
                    primaryColor.withOpacity(0.07),
                    Colors.transparent,
                  ]),
                ),
              ),
            ),
            Positioned(
              bottom: -80, right: -60,
              child: Container(
                width: 360, height: 300,
                decoration: BoxDecoration(
                  gradient: RadialGradient(colors: [
                    const Color(0xFF4A9EFF).withOpacity(0.06),
                    Colors.transparent,
                  ]),
                ),
              ),
            ),
            SafeArea(
              bottom: false,
              child: _isLoading
                  ? Center(
                      child: CircularProgressIndicator(
                          color: primaryColor, strokeWidth: 1.5))
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final isWide = constraints.maxWidth >= 900;
                        if (isWide) {
                          return _buildWideLayout();
                        } else {
                          return _buildMobileLayout();
                        }
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// The month at a glance: money for the whole account, time and days for
  /// the vehicle picked.
  Widget _buildKpiStrip(_View v) => AnalyserKpiStrip(
        key: const Key('analyser-kpis'),
        monthLabel: (v.account ?? v.vehicle)?.label ?? '',
        vehicle: _activeProject,
        account: v.accountTiles,
        vehicleTiles: v.vehicleTiles,
      );

  Widget _buildMobileLayout() {
    final v = _view;
    final m = v.vehicle;
    final account = v.account;

    return Column(
      children: [
        _buildHeader(),
        _buildMonthTabs(),
        Expanded(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            child: Column(
              children: [
                if (account != null) ...[
                  _buildKpiStrip(v),
                  const SizedBox(height: 16),
                ],
                _buildAttributionCard(),
                if (_tallies.isNotEmpty) const SizedBox(height: 16),
                _buildTrackTableCard(v),
                const SizedBox(height: 16),
                _buildTrendChartCardOnly(),
                const SizedBox(height: 16),
                if (account != null) _buildInvoiceSummaryCard(account),
                const SizedBox(height: 16),
                if (m != null && m.sessions.isNotEmpty)
                  _buildSessionHistoryCardOnly(m),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWideLayout() {
    final v = _view;
    final m = v.vehicle;
    final account = v.account;

    return Column(
      children: [
        _buildHeader(),
        _buildMonthTabs(),
        if (account != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: _buildKpiStrip(v),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 30),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // LEFT COLUMN: the vehicle picked — its tracks, its months,
                // its sessions. The sessions log lives here because it is
                // scoped to the vehicle too, and it now grows with the month
                // instead of scrolling inside a 280 px box.
                Expanded(
                  flex: 11,
                  child: SingleChildScrollView(
                    key: const Key('analyser-left'),
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      children: [
                        _buildAttributionCard(),
                        if (_tallies.isNotEmpty) const SizedBox(height: 16),
                        _buildTrackTableCard(v),
                        const SizedBox(height: 16),
                        _buildTrendChartCardOnly(),
                        if (m != null && m.sessions.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          _buildSessionHistoryCardOnly(m),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 20),
                // RIGHT COLUMN: the whole NATRAX account, as the invoice
                // reads.
                Expanded(
                  flex: 9,
                  child: SingleChildScrollView(
                    key: const Key('analyser-right'),
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      children: [
                        if (account != null) _buildInvoiceSummaryCard(account),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Where every completed session is filed, regardless of what is being
  /// viewed.
  ///
  /// Shown whenever more than one programme carries sessions, and always when
  /// the programme on screen carries none — that second case is the one that
  /// used to look like a broken screen. A session is filed under whatever
  /// project was globally selected at entry time, so work logged while another
  /// programme was selected lands there and the Analyser, correctly scoped,
  /// shows nothing. Stating the distribution turns that from a mystery into a
  /// fact you can act on. Tapping a row switches the view to that programme.
  Widget _buildAttributionCard() {
    if (_tallies.isEmpty) return const SizedBox.shrink();
    final activeKey = _activeProject.toLowerCase().trim();
    final here = _tallies.where((t) => t.label.toLowerCase().trim() == activeKey);
    final hereCount = here.isEmpty ? 0 : here.first.count;
    // One programme holding everything, and it is the one being viewed, is
    // simply a correct screen. Nothing to explain.
    if (_tallies.length == 1 && hereCount > 0) return const SizedBox.shrink();

    final df = DateFormat('d MMM yyyy');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A).withValues(alpha: .85),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: hereCount == 0
                ? const Color(0xFFFFB547).withValues(alpha: .55)
                : primaryColor.withValues(alpha: .30)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(hereCount == 0 ? Icons.info_outline : Icons.folder_open,
              size: 14,
              color: hereCount == 0 ? const Color(0xFFFFB547) : primaryColor),
          const SizedBox(width: 8),
          Text('WHERE SESSIONS ARE FILED',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                  color: hereCount == 0
                      ? const Color(0xFFFFB547)
                      : primaryColor)),
        ]),
        const SizedBox(height: 6),
        Text(
            hereCount == 0
                ? 'No session is filed under $_activeProject. A session is '
                    'recorded against whichever project was selected when it '
                    'was entered, so the work is likely sitting under one of '
                    'these instead. Tap a row to view it there.'
                : 'Every completed session, by the programme recorded on it. '
                    'Tap a row to view that programme.',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 11, height: 1.45, color: const Color(0xFF94A3B8))),
        const SizedBox(height: 12),
        ..._tallies.map((t) {
          final isHere = t.label.toLowerCase().trim() == activeKey;
          return InkWell(
            onTap: t.label == _activeProject
                ? null
                : () => _selectVehicle(t.label),
            borderRadius: BorderRadius.circular(9),
            child: Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding:
                  const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: isHere
                    ? primaryColor.withValues(alpha: .13)
                    : const Color(0xFF1E293B).withValues(alpha: .55),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                    color: isHere
                        ? primaryColor.withValues(alpha: .55)
                        : Colors.transparent),
              ),
              child: Row(children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isHere
                                    ? primaryColor
                                    : const Color(0xFFdfe2f0))),
                        const SizedBox(height: 2),
                        Text(
                            [
                              if (t.first != null && t.last != null)
                                '${df.format(t.first!)} — ${df.format(t.last!)}',
                              if (t.untagged > 0)
                                '${t.untagged} with no project set',
                            ].join('  ·  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 10,
                                color: const Color(0xFF64748B))),
                      ]),
                ),
                const SizedBox(width: 10),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('${t.count}',
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: isHere
                              ? primaryColor
                              : const Color(0xFFdfe2f0))),
                  Text(t.count == 1 ? 'session' : 'sessions',
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 9, color: const Color(0xFF64748B))),
                ]),
              ]),
            ),
          );
        }),
      ]),
    );
  }

  Widget _buildHeader() {
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.06))),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // ── NATRAX banner ──────────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [
                const Color(0xFF021D20), // Deep green/teal matching theme background
                const Color(0xFF06101F), // Deep black-blue
              ],
            ),
          ),
          child: Row(children: [
            Container(
              width: 38, height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: primaryColor.withOpacity(0.5), width: 1.5),
              ),
              child: ClipOval(
                child: Image.asset(
                  'assets/images/NATRAX LOGO.png',
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Icon(Icons.business, color: primaryColor),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('PROVING GROUND BILLING',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 10, fontWeight: FontWeight.w800,
                      color: primaryColor, letterSpacing: 1.5)),
              Row(children: [
                Flexible(
                  child: Text(_activeProject,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 16, fontWeight: FontWeight.w800, color: const Color(0xFFdfe2f0))),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text('NATRAX',
                      style: GoogleFonts.spaceGrotesk(fontSize: 8, color: Colors.white70, fontWeight: FontWeight.w600)),
                ),
              ]),
              const SizedBox(height: 10),
              // Which vehicle to analyse, always in view. It used to be a
              // 9 px "Change" chip opening a sheet, and the sheet popped up
              // by itself every time the screen opened.
              AnalyserProgrammeChips(
                programmes: _chipProgrammes,
                selected: _pendingProject ?? _activeProject,
                onPick: _selectVehicle,
              ),
            ])),
            const SizedBox(width: 12),
            // Download the month the panel is showing.
            //
            // The panel reads the way the invoice reads — programme, then
            // track lines — which is right for checking a total and useless
            // for checking a NATRAX utilisation sheet. That is written a day
            // at a time with clock times against every run, so reconciling it
            // needs the dates, the tracks and the in/out times, and none of
            // them fit on this panel. They go in the file instead.
            _ExportMonthButton(
              month: _selected,
              project: _activeProject,
            ),
            const SizedBox(width: 10),
            Image.asset(
              'assets/images/goodyear_sightline_logo.png',
              height: 18,
              color: Colors.white70,
              fit: BoxFit.contain,
            ),
          ]),
        ),
        // A thin bar while another vehicle's figures, or a reload, are
        // being read; the page stays as it was until they arrive. Always
        // 2 px tall so nothing below it jumps.
        SizedBox(
          height: 2,
          child: (_refreshing || _pendingProject != null)
              ? LinearProgressIndicator(
                  minHeight: 2,
                  color: primaryColor,
                  backgroundColor: Colors.transparent)
              : null,
        ),
      ]),
    );
  }

  /// The catalogue's programmes, plus the one on screen if it is not in it
  /// (a session filed under a name the catalogue does not know, opened from
  /// "Where sessions are filed").
  List<Programme> get _chipProgrammes {
    final all = _analyserVehicles;
    final key = _activeProject.toLowerCase().trim();
    if (key.isEmpty || all.any((p) => p.displayName.toLowerCase().trim() == key)) {
      return all;
    }
    return [
      ...all,
      Programme(
        key: key,
        displayName: _activeProject,
        vehicle: _activeProject,
        powertrain: Powertrain.bev,
        status: ProgrammeStatus.active,
      ),
    ];
  }

  /// [i] indexes [_months]; [_months.length] is All Months.
  void _selectMonth(int i) {
    if (i == _selectedMonthIdx || i < 0 || i > _months.length) return;
    _changed(() => _selectedMonthIdx = i);
  }

  Widget _buildMonthTabs() {
    return Container(
      height: 50,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.05))),
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: _months.length + 1,
        itemBuilder: (_, i) {
          final isAllTab = i == _months.length;
          final isSelected = _selectedMonthIdx == i;
          final label = isAllTab ? 'All Months' : _months[i].label;

          return GestureDetector(
            onTap: () => _selectMonth(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: isSelected
                    ? primaryColor.withOpacity(0.15)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isSelected
                      ? primaryColor.withOpacity(0.5)
                      : Colors.white.withOpacity(0.1),
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    label,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? primaryColor : const Color(0xFF94A3B8),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _legendDot(Color c) =>
      Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: BoxShape.circle));

  Widget _badge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Text(label,
          style: GoogleFonts.spaceGrotesk(
              fontSize: 9, fontWeight: FontWeight.w600, color: color)),
    );
  }

  /// Whether the month table is grouped by day rather than by track.
  ///
  /// Two views of one month because the two questions are different. By track
  /// answers "what does T3 Wet cost us this month"; by day answers "does
  /// 21 September match their sheet", which is how a utilisation sheet is
  /// actually checked — NATRAX write theirs a day at a time.
  bool _tableByDate = false;

  /// One row per day: which tracks ran, and what the day bills.
  ///
  /// The day is the unit NATRAX round on, so a day is also the unit a dispute
  /// lands on. Billable hours here are the sum of each track's own rounding
  /// for that day, with the braking surfaces sharing one floor — worked out
  /// once per month in [DayTable], not on every rebuild.
  Widget _buildDateTableCard(DayTable t) {
    if (t.isEmpty) return const SizedBox.shrink();
    final hasEv = t.hasEv;
    final inr =
        NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
    String units(double u) =>
        u % 1 == 0 ? u.toStringAsFixed(0) : u.toStringAsFixed(1);

    TextStyle head() => GoogleFonts.spaceGrotesk(
        fontSize: 9,
        fontWeight: FontWeight.w800,
        color: const Color(0xFF6B7490),
        letterSpacing: 0.8);
    TextStyle cell({bool bold = false, Color? c, double size = 11.5}) =>
        GoogleFonts.spaceGrotesk(
            fontSize: size,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            color: c ?? Colors.white);
    Widget pad(Widget w, {Alignment a = Alignment.centerLeft, double v = 7}) =>
        Padding(
            padding: EdgeInsets.symmetric(vertical: v, horizontal: 8),
            child: Align(alignment: a, child: w));
    Widget chip(String c, {double size = 9.5}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: _getTrackColor(c).withOpacity(0.12),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: _getTrackColor(c).withOpacity(0.35)),
          ),
          child: Text(c,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: size,
                  fontWeight: FontWeight.w700,
                  color: _getTrackColor(c))),
        );
    // The whole row opens the day, wherever it is clicked.
    Widget tap(DayRow day, Widget w) => TableRowInkWell(
          onTap: () => _openDay(day.date, day.projects),
          child: w,
        );
    Widget evCell(double u, double c, {bool bold = false}) => u <= 0 && c <= 0
        ? Text('—', style: cell(c: const Color(0xFF3A4560)))
        : Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${units(u)} u',
                style: cell(bold: bold, c: const Color(0xFF22C55E))),
            Text(inr.format(c),
                style: cell(size: 9.5, c: const Color(0xFF6B7490))),
          ]);

    const sub = Color(0xFF94A3B8);
    final rows = <TableRow>[
      TableRow(
        decoration: const BoxDecoration(
            border: Border(
                bottom: BorderSide(color: Color(0xFF1E293B), width: 1))),
        children: [
          pad(Text('DATE', style: head())),
          pad(Text('TRACKS', style: head())),
          pad(Text('RUNS', style: head()), a: Alignment.centerRight),
          pad(Text('HOURS', style: head()), a: Alignment.centerRight),
          pad(Text('BILLABLE', style: head()), a: Alignment.centerRight),
          if (hasEv)
            pad(Text('EV CHARGING', style: head()), a: Alignment.centerRight),
          pad(Text('TRACK COST', style: head()), a: Alignment.centerRight),
        ],
      ),
    ];

    for (final d in t.days) {
      final tracks = d.minutes;
      final codes = d.codesByMinutes;
      final split = codes.length > 1;
      rows.add(TableRow(
        decoration: split
            ? BoxDecoration(color: const Color(0xFF00F3FF).withOpacity(0.025))
            : null,
        children: [
          // Scaled down rather than cut in a narrow column.
          tap(d, pad(FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(DateFormat('d MMM').format(d.date), style: cell(bold: true)),
              if (d.hasComment) ...[
                const SizedBox(width: 5),
                const Tooltip(
                  message: 'Has comments',
                  child: Icon(Icons.chat_bubble_outline,
                      size: 11, color: Color(0xFFFFB547)),
                ),
              ],
            ]),
          ))),
          tap(d, pad(codes.isEmpty
              ? Text('EV only', style: cell(c: const Color(0xFF6B7490)))
              : Wrap(spacing: 4, runSpacing: 3, children: [
                  for (final c in (List<String>.from(codes)..sort())) chip(c),
                ]))),
          tap(d, pad(Text(codes.isEmpty ? '—' : '${d.totalRuns}',
                  style: cell(c: sub)),
              a: Alignment.centerRight)),
          tap(d, pad(
              Text(codes.isEmpty ? '—' : (d.totalMinutes / 60.0).toStringAsFixed(1),
                  style: cell()),
              a: Alignment.centerRight)),
          tap(d, pad(
              Text(codes.isEmpty ? '—' : d.totalBillable.toStringAsFixed(0),
                  style: cell(bold: true, c: const Color(0xFF00F3FF))),
              a: Alignment.centerRight)),
          if (hasEv)
            tap(d, pad(evCell(d.evUnits, d.evCost),
                a: Alignment.centerRight)),
          tap(d, pad(Text(inr.format(d.totalCost), style: cell()),
              a: Alignment.centerRight)),
        ],
      ));

      // Two or more tracks in a day: each one on its own line underneath,
      // so a day can be set against NATRAX's sheet track by track.
      if (split) {
        for (final c in codes) {
          rows.add(TableRow(
            decoration: BoxDecoration(
                color: const Color(0xFF00F3FF).withOpacity(0.025)),
            children: [
              tap(d, pad(const SizedBox.shrink(), v: 4)),
              tap(d, pad(Row(mainAxisSize: MainAxisSize.min, children: [
                const Text('└ ', style: TextStyle(color: Color(0xFF3A4560), fontSize: 11)),
                chip(c, size: 9),
              ]), v: 4)),
              tap(d, pad(Text('${d.runs[c]}', style: cell(c: sub, size: 10.5)),
                  a: Alignment.centerRight, v: 4)),
              tap(d, pad(Text((tracks[c]! / 60.0).toStringAsFixed(1),
                      style: cell(c: sub, size: 10.5)),
                  a: Alignment.centerRight, v: 4)),
              tap(d, pad(Text(d.billable[c]!.toStringAsFixed(0),
                      style: cell(c: const Color(0xFF00F3FF), size: 10.5)),
                  a: Alignment.centerRight, v: 4)),
              if (hasEv) tap(d, pad(const SizedBox.shrink(), v: 4)),
              tap(d, pad(Text(inr.format(d.cost[c] ?? 0),
                      style: cell(c: sub, size: 10.5)),
                  a: Alignment.centerRight, v: 4)),
            ],
          ));
        }
      }
    }

    final dayCount = t.days.length;
    rows.add(TableRow(
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0xFF1E293B), width: 1))),
      children: [
        pad(Text('Total', style: cell(bold: true))),
        pad(Text('$dayCount day${dayCount == 1 ? '' : 's'}',
            style: cell(c: const Color(0xFF6B7490)))),
        pad(Text('${t.runs}', style: cell(bold: true, c: sub)),
            a: Alignment.centerRight),
        pad(Text((t.minutes / 60.0).toStringAsFixed(1), style: cell(bold: true)),
            a: Alignment.centerRight),
        pad(Text(t.billable.toStringAsFixed(0),
                style: cell(bold: true, c: const Color(0xFF00F3FF))),
            a: Alignment.centerRight),
        if (hasEv)
          pad(evCell(t.evUnits, t.evCost, bold: true),
              a: Alignment.centerRight),
        pad(Text(inr.format(t.cost), style: cell(bold: true)),
            a: Alignment.centerRight),
      ],
    ));

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Table(
        columnWidths: {
          0: const FlexColumnWidth(1.6),
          1: const FlexColumnWidth(2.4),
          2: const FlexColumnWidth(1),
          3: const FlexColumnWidth(1.2),
          4: const FlexColumnWidth(1.4),
          if (hasEv) 5: const FlexColumnWidth(1.6),
          hasEv ? 6 : 5: const FlexColumnWidth(1.9),
        },
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: rows,
      ),
      const SizedBox(height: 8),
      Row(children: [
        const Icon(Icons.touch_app_outlined, size: 12, color: Color(0xFF6B7490)),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
              'Click a day to see its runs with in/out times, and to edit a '
              'comment, change a run or delete it.',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 9.5, color: const Color(0xFF6B7490))),
        ),
      ]),
    ]);
  }

  /// Opens one day's runs; reloads the month if anything was changed.
  Future<void> _openDay(DateTime day, Set<String> projects) async {
    final changed = await DayEntriesDialog.show(context, day: day, projects: projects);
    if (changed == true && mounted) await _loadData();
  }

  /// A two-way switch between the by-track and by-day tables.
  Widget _tableModeToggle() {
    Widget tab(String label, bool byDate) {
      final on = _tableByDate == byDate;
      return GestureDetector(
        onTap: () => setState(() => _tableByDate = byDate),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: on
                ? const Color(0xFF00F3FF).withOpacity(0.15)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
                color: on
                    ? const Color(0xFF00F3FF).withOpacity(0.5)
                    : const Color(0xFF1E293B)),
          ),
          child: Text(label,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color:
                      on ? const Color(0xFF00F3FF) : const Color(0xFF6B7490))),
        ),
      );
    }

    return Row(mainAxisSize: MainAxisSize.min, children: [
      tab('BY TRACK', false),
      const SizedBox(width: 6),
      tab('BY DATE', true),
    ]);
  }

  /// The month as a table, per track, in the shape NATRAX bills.
  ///
  /// The doughnut answers "what did we mostly use" and nothing else. Checking
  /// a NATRAX utilisation sheet needs the number they charge on — whole hours
  /// per track per day — against the rupees we hold. Reading that off a
  /// doughnut is impossible, so September was reconciled by exporting a backup
  /// and grouping it by hand, which found 16 hours billed to us that belonged
  /// to another customer's booking.
  ///
  /// Billable hours are not session hours. NATRAX rounds each track up to the
  /// whole hour once a day and applies a floor — two hours on T1, T2 and both
  /// braking surfaces, one elsewhere — so 54 minutes on T1 bills as 2. The
  /// braking surfaces share one floor between them, which is why the shortfall
  /// is worked out per group rather than per track ([billableHoursForDay]).
  ///
  /// The share doughnut used to be a card of its own above this one, with a
  /// legend repeating these rows. It is now small, beside the table, and the
  /// table is its legend: same colour dot, hours and share on each row.
  Widget _buildTrackTableCard(_View v) {
    final m = v.vehicle;
    if (m == null) return const SizedBox.shrink();
    final t = v.byTrack;
    // The charts are scoped to the vehicle picker while the invoice panel
    // beside them covers the whole account, so a month with no track time
    // for THIS vehicle would otherwise show nothing next to a populated
    // invoice. Say which vehicle is being shown rather than leaving a blank
    // to be read as "nothing happened".
    if (t.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFFFFB547).withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFFFB547).withValues(alpha: 0.25)),
        ),
        child: Text(
          'No track time for $_activeProject '
          '${m.monthKey == 'all' ? 'yet' : 'in ${m.label}'}. The charts follow '
          'the vehicle you picked; the invoice panel covers every '
          'programme on the account.',
          style: GoogleFonts.spaceGrotesk(
            fontSize: 11,
            height: 1.45,
            color: const Color(0xFFFFD79A),
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }
    final inr = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

    TextStyle head() => GoogleFonts.spaceGrotesk(
        fontSize: 9,
        fontWeight: FontWeight.w800,
        color: const Color(0xFF6B7490),
        letterSpacing: 0.8);
    TextStyle cell({bool bold = false, Color? c}) => GoogleFonts.spaceGrotesk(
        fontSize: 11.5,
        fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
        color: c ?? Colors.white);

    TableRow row(List<Widget> cells, {BoxDecoration? d}) =>
        TableRow(decoration: d, children: cells);
    Widget pad(Widget w, {Alignment a = Alignment.centerLeft}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 8),
        child: Align(alignment: a, child: w));

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1520).withOpacity(0.9),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF00F3FF).withOpacity(0.2)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.table_rows_rounded,
              color: Color(0xFF00F3FF), size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_tableByDate ? 'MONTH BY DATE' : 'MONTH BY TRACK',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF94A3B8),
                    letterSpacing: 1.5)),
          ),
          _tableModeToggle(),
        ]),
        const SizedBox(height: 4),
        Text('Billable hours are whole hours per track per day, '
            'with the day minimum applied — what NATRAX charges on.',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 9.5, color: const Color(0xFF6B7490), height: 1.4)),
        const SizedBox(height: 14),
        if (_tableByDate)
          _buildDateTableCard(v.byDate)
        else
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            AnalyserDoughnut(
              values: v.ringValues,
              colors: v.ringColors,
              totalHours: t.hours,
              size: 96,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(2.0),
                  1: FlexColumnWidth(1.0),
                  2: FlexColumnWidth(1.2),
                  3: FlexColumnWidth(1.1),
                  4: FlexColumnWidth(1.5),
                  5: FlexColumnWidth(2),
                },
                children: [
                  row([
                    pad(Text('TRACK', style: head())),
                    pad(Text('RUNS', style: head()), a: Alignment.centerRight),
                    pad(Text('HOURS', style: head()), a: Alignment.centerRight),
                    pad(Text('SHARE', style: head()), a: Alignment.centerRight),
                    pad(Text('BILLABLE', style: head()), a: Alignment.centerRight),
                    pad(Text('COST', style: head()), a: Alignment.centerRight),
                  ], d: const BoxDecoration(
                      border: Border(
                          bottom: BorderSide(color: Color(0xFF1E293B), width: 1)))),
                  for (final r in t.rows)
                    row([
                      pad(Row(children: [
                        Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                                color: _getTrackColor(r.code),
                                shape: BoxShape.circle)),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(r.code,
                              overflow: TextOverflow.ellipsis,
                              style: cell(bold: true)),
                        ),
                      ])),
                      pad(Text('${r.runs}', style: cell(c: const Color(0xFF94A3B8))),
                          a: Alignment.centerRight),
                      pad(Text(r.hours.toStringAsFixed(1), style: cell()),
                          a: Alignment.centerRight),
                      pad(Text('${t.shareOf(r).toStringAsFixed(0)}%',
                              style: cell(c: const Color(0xFF94A3B8))),
                          a: Alignment.centerRight),
                      pad(
                          Text(r.billable.toStringAsFixed(0),
                              style: cell(bold: true, c: const Color(0xFF00F3FF))),
                          a: Alignment.centerRight),
                      pad(Text(inr.format(r.cost), style: cell()),
                          a: Alignment.centerRight),
                    ]),
                  row([
                    pad(Text('Total', style: cell(bold: true))),
                    pad(
                        Text('${t.runs}',
                            style: cell(bold: true, c: const Color(0xFF94A3B8))),
                        a: Alignment.centerRight),
                    pad(Text(t.hours.toStringAsFixed(1), style: cell(bold: true)),
                        a: Alignment.centerRight),
                    pad(Text('100%', style: cell(c: const Color(0xFF94A3B8))),
                        a: Alignment.centerRight),
                    pad(
                        Text(t.billable.toStringAsFixed(0),
                            style: cell(bold: true, c: const Color(0xFF00F3FF))),
                        a: Alignment.centerRight),
                    pad(Text(inr.format(t.cost), style: cell(bold: true)),
                        a: Alignment.centerRight),
                  ], d: const BoxDecoration(
                      border: Border(
                          top: BorderSide(color: Color(0xFF1E293B), width: 1)))),
                ],
              ),
            ),
          ]),
      ]),
    );
  }

  Widget _buildTrendChartCardOnly() {
    if (_months.isEmpty) return const SizedBox.shrink();
    final chartMonths = _months.reversed.toList();
    final maxVal = chartMonths.fold(0.0, (m, g) => g.subtotalExcl > m ? g.subtotalExcl : m);
    // The bar for the month on screen stands out; on All Months every bar
    // is shown alike.
    final selectedBar = _selectedMonthIdx < _months.length
        ? _months.length - 1 - _selectedMonthIdx
        : -1;

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            primaryColor.withOpacity(0.08),
            const Color(0xFF0D1520).withOpacity(0.9),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: primaryColor.withOpacity(0.25)),
        boxShadow: [
          BoxShadow(
            color: primaryColor.withOpacity(0.06),
            blurRadius: 24,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.bar_chart_rounded, color: primaryColor, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'TREND CHART — MONTHLY TOTALS',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF94A3B8),
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              Image.asset(
                'assets/images/goodyear_sightline_logo.png',
                height: 12,
                color: Colors.white70,
                fit: BoxFit.contain,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('Click a bar to open that month.',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 9.5, color: const Color(0xFF6B7490))),
          const SizedBox(height: 20),
          SizedBox(
            key: const Key('analyser-trend'),
            height: 240,
            child: BarChart(
              BarChartData(
                maxY: maxVal * 1.15,
                barGroups: chartMonths.asMap().entries.map((e) {
                  final dim = selectedBar >= 0 && e.key != selectedBar;
                  return BarChartGroupData(
                    x: e.key,
                    barRods: [
                      BarChartRodData(
                        toY: e.value.subtotalExcl,
                        width: 28,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: dim
                              ? [
                                  primaryColor.withValues(alpha: 0.22),
                                  primaryColor.withValues(alpha: 0.4),
                                ]
                              : [
                                  primaryColor.withOpacity(0.6),
                                  primaryColor,
                                ],
                        ),
                        // A faint full-height column behind each bar, so the
                        // whole column is the click target, not only the bar.
                        backDrawRodData: BackgroundBarChartRodData(
                          show: true,
                          toY: maxVal * 1.15,
                          color: Colors.white.withValues(
                              alpha: e.key == selectedBar ? 0.05 : 0.015),
                        ),
                      ),
                    ],
                  );
                }).toList(),
                titlesData: FlTitlesData(
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (val, meta) {
                        final idx = val.toInt();
                        if (idx < 0 || idx >= chartMonths.length) return const SizedBox.shrink();
                        final label = DateFormat('MMM yyyy').format(
                          DateTime.parse('${chartMonths[idx].monthKey}-01'),
                        );
                        return Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(label,
                              style: GoogleFonts.spaceGrotesk(
                                  fontSize: 10, color: const Color(0xFF94A3B8), fontWeight: FontWeight.w600)),
                        );
                      },
                    ),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 60,
                      getTitlesWidget: (val, meta) {
                        if (val == 0) return const SizedBox.shrink();
                        return Text(_compact.format(val),
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 9, color: const Color(0xFF6B7490)));
                      },
                    ),
                  ),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                ),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) =>
                      FlLine(color: Colors.white.withOpacity(0.05), strokeWidth: 1),
                ),
                borderData: FlBorderData(show: false),
                barTouchData: BarTouchData(
                  allowTouchBarBackDraw: true,
                  touchCallback: (event, response) {
                    final spot = response?.spot;
                    if (event is! FlTapUpEvent || spot == null) return;
                    _selectMonth(monthIndexForBar(
                        spot.touchedBarGroupIndex, _months.length));
                  },
                  mouseCursorResolver: (event, response) =>
                      response?.spot == null
                          ? MouseCursor.defer
                          : SystemMouseCursors.click,
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (group, _, rod, __) {
                      final m = chartMonths[group.x];
                      return BarTooltipItem(
                        '${m.label}\n',
                        GoogleFonts.spaceGrotesk(
                            fontSize: 10, color: Colors.white70, fontWeight: FontWeight.w700),
                        children: [
                          TextSpan(
                            text: _compact.format(rod.toY),
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 13, color: primaryColor, fontWeight: FontWeight.w800),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInvoiceSummaryCard(_MonthGroup m) {
    final subtotal = m.subtotalExcl;
    // Lines are checked month by month, so All Months has none of its own
    // (the KPI strip adds the months up instead).
    final check = m.monthKey == 'all' || !identical(m, _view.account)
        ? InvoiceCheck.none
        : _view.check;
    final draft = _drafts[m.monthKey];
    final stored = _stored[m.monthKey] ?? const <StoredInvoice>[];
    final adj = _adjustments[m.monthKey];
    final adjAmount = adj?.amount ?? 0.0;
    // No GST is added here. NATRAX bill Goodyear's SEZ unit under a Letter of
    // Undertaking, "WITHOUT PAYMENT OF IGST": the amount chargeable on the
    // invoice is the ex-GST figure, and the IGST line appears in the tax
    // analysis for information only. Adding 18% read about 18% high against
    // every invoice that actually arrives.
    final total = subtotal + adjAmount;

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            primaryColor.withOpacity(0.08),
            const Color(0xFF0D1520).withOpacity(0.9),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: primaryColor.withOpacity(0.25)),
        boxShadow: [
          BoxShadow(
            color: primaryColor.withOpacity(0.06),
            blurRadius: 24,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                m.label.toUpperCase(),
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  letterSpacing: 0.5,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: primaryColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: primaryColor.withOpacity(0.3)),
                ),
                child: Text(
                  '${m.sessions.length} sessions',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: primaryColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'ALL PROGRAMMES ON THE NATRAX ACCOUNT',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: primaryColor.withOpacity(0.8),
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 16),
          Container(height: 1, color: Colors.white.withOpacity(0.08)),
          const SizedBox(height: 20),
          if (draft != null)
            KeyedSubtree(
              key: _fillBannerKey,
              child: AnalyserFillBanner(
                key: const Key('analyser-fill-banner'),
                invoiceNumber: draft.invoiceNumber,
                filled: draft.lines.length,
                replacing: draft.lines.keys
                    .where((k) => _invoicedFor(m.monthKey, k) != null)
                    .length,
                skipped: draft.skipped,
                saving: _savingDraft,
                onSave: () => _saveDraft(m),
                onDiscard: () => setState(() => _drafts.remove(m.monthKey)),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(left: 10, bottom: 8),
            child: Row(
              children: [
                const Spacer(),
                SizedBox(
                  width: 76,
                  child: Text('OURS',
                      textAlign: TextAlign.right,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 8.5,
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF8A93AD))),
                ),
                SizedBox(
                  width: 76,
                  child: Text('NATRAX',
                      textAlign: TextAlign.right,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 8.5,
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF8A93AD))),
                ),
                SizedBox(
                  width: 72,
                  child: Text('DIFF',
                      textAlign: TextAlign.right,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 8.5,
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF8A93AD))),
                ),
              ],
            ),
          ),
          ..._buildItemisedLines(m),
          const SizedBox(height: 10),
          _invoiceRow('Subtotal (our record)', _inr.format(subtotal)),
          // Only checked lines are NATRAX's. This row used to total every
          // line, our own figure standing in for each one nobody had checked,
          // and call the lot "Invoiced by NATRAX".
          if (check.anyChecked) ...[
            const SizedBox(height: 10),
            _invoiceRow(
                'Invoiced by NATRAX · ${check.checked} of ${check.lines} '
                    'line${check.lines == 1 ? '' : 's'} checked',
                _inr.format(check.invoiced),
                accent: const Color(0xFF38BDF8)),
            if (check.unchecked > 0) ...[
              const SizedBox(height: 10),
              _invoiceRow(
                  'Our figure · not checked yet · ${check.unchecked} '
                      'line${check.unchecked == 1 ? '' : 's'}',
                  _inr.format(check.oursUnchecked),
                  accent: const Color(0xFF64748B),
                  muted: true),
            ],
            const SizedBox(height: 10),
            _invoiceRow(
              check.workshopChecked
                  ? 'Difference on checked lines (workshop left out)'
                  : 'Difference on checked lines',
              signedInr(check.difference),
              accent: check.difference.abs() < 0.01
                  ? const Color(0xFF22C55E)
                  : const Color(0xFFFF6B6B),
            ),
            // Workshop is booked for every working day at the full rate, as
            // a ceiling, so accrued above invoiced is the normal state. It is
            // never part of the difference and never shown as owed.
            if (check.workshopChecked) ...[
              const SizedBox(height: 10),
              _invoiceRow(
                'Workshop · accrued ${_inr.format(check.workshopAccrued ?? 0)}, '
                    'NATRAX billed ${_inr.format(check.workshopInvoiced ?? 0)}'
                    ' — accrued is a worst case, not money owed',
                signedInr(check.workshopAbove),
                accent: const Color(0xFF94A3B8),
                muted: true,
              ),
            ],
          ],
          if (adjAmount != 0) ...[
            const SizedBox(height: 10),
            _invoiceRow(
              'Invoice adjustment',
              '${adjAmount > 0 ? '+' : '-'}${_inr.format(adjAmount.abs())}',
              accent: const Color(0xFF38BDF8),
            ),
          ],
          const SizedBox(height: 20),
          Container(height: 1, color: Colors.white.withOpacity(0.08)),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Grand Total',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              // Scaled down rather than cut when the card is narrow.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _inr.format(total),
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          color: primaryColor,
                        ),
                      ),
                      // A fixed planning rate, so the rate is said with it.
                      Text(
                        usdText(total),
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF6B7490),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'SEZ supply under LUT - billed without payment of IGST.',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF6B7490),
            ),
          ),
          if (adj != null && adj.reason.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF38BDF8).withOpacity(0.06),
                borderRadius: BorderRadius.circular(10),
                border:
                    Border.all(color: const Color(0xFF38BDF8).withOpacity(0.2)),
              ),
              child: Text(
                adj.reason,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10.5,
                  height: 1.4,
                  color: const Color(0xFFBAE6FD),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          // Reads an invoice already stored — set on Reconcile, or recorded
          // with its PDF — into the NATRAX column for checking. Saves nothing.
          if (m.monthKey != 'all' && stored.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('analyser-fill'),
                onPressed: _fillBusy || _savingDraft
                    ? null
                    : () => _fillFromInvoice(m, stored),
                icon: _fillBusy
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 1.6))
                    : const Icon(Icons.playlist_add_check_rounded, size: 16),
                label: Text(stored.length == 1
                    ? 'Fill from invoice ${stored.first.number}'
                    : 'Fill from invoice…'),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF38BDF8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  textStyle: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _compareWithInvoice(m),
              icon: const Icon(Icons.description_outlined, size: 15),
              label: const Text('Attach NATRAX invoice'),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF38BDF8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                textStyle: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _editAdjustment(m),
              icon: const Icon(Icons.tune_rounded, size: 15),
              label: Text(
                  adjAmount == 0 ? 'Adjust to invoice' : 'Edit adjustment'),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF38BDF8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                textStyle: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Container(height: 1, color: Colors.white.withOpacity(0.08)),
          const SizedBox(height: 20),
          _buildCostBreakdownBarsOnly(m),
        ],
      ),
    );
  }

  /// Put a month onto the invoice that actually arrived.
  ///
  /// The amount is signed and the reason is required. An unexplained
  /// correction on a billing screen is worse than none at all: months later
  /// nobody can tell a real invoice difference from a typo, and this figure
  /// reaches the manager's report. Saved per month and shared by every
  /// programme, because one NATRAX invoice covers them all.
  Future<void> _editAdjustment(_MonthGroup m) async {
    if (m.monthKey == 'all') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pick a single month to adjust it.')),
      );
      return;
    }
    final existing = _adjustments[m.monthKey];
    final amountCtl = TextEditingController(
      text: existing == null || existing.amount == 0
          ? ''
          : existing.amount.toStringAsFixed(2),
    );
    final reasonCtl = TextEditingController(text: existing?.reason ?? '');
    final formKey = GlobalKey<FormState>();

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1520),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Adjust ${m.label}',
          style: GoogleFonts.spaceGrotesk(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 16,
          ),
        ),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Computed total ${_inr.format(m.subtotalExcl)}. Enter the '
                'difference to the invoice - negative brings it down.',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  height: 1.4,
                  color: const Color(0xFF94A3B8),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: amountCtl,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(signed: true, decimal: true),
                style: GoogleFonts.spaceGrotesk(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Adjustment (Rs)',
                  hintText: '-1000',
                ),
                validator: (v) {
                  final t = (v ?? '').trim();
                  if (t.isEmpty) return 'Enter an amount';
                  if (double.tryParse(t) == null) return 'Numbers only';
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: reasonCtl,
                minLines: 2,
                maxLines: 3,
                style: GoogleFonts.spaceGrotesk(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Why',
                  hintText: 'Round-off on INV/26-27/802',
                ),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'Say why - this is a billing figure' : null,
              ),
            ],
          ),
        ),
        actions: [
          if (existing != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'remove'),
              child: const Text('Remove'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(ctx, 'save');
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (!mounted || action == null || action == 'cancel') return;

    final client = Supabase.instance.client;
    try {
      if (action == 'remove') {
        await client
            .from('month_adjustments')
            .delete()
            .eq('month', m.monthKey);
        if (!mounted) return;
        _changed(() => _adjustments.remove(m.monthKey));
      } else {
        final amount = double.parse(amountCtl.text.trim());
        final reason = reasonCtl.text.trim();
        await client.from('month_adjustments').upsert({
          'month': m.monthKey,
          'amount': amount,
          'reason': reason,
        }, onConflict: 'month');
        if (!mounted) return;
        _changed(() => _adjustments[m.monthKey] = _MonthAdjustment(
              month: m.monthKey,
              amount: amount,
              reason: reason,
            ));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not save the adjustment. If this is the first one, the '
            'month_adjustments table may not exist yet. ($e)',
          ),
        ),
      );
    }
  }

  /// The month written out the way the invoice writes it: each programme with
  /// its own track lines, then the charges that belong to the account rather
  /// than to one programme — workshop, manpower, and every additional service
  /// by name.
  ///
  /// Track lines carry `trackCostExcl` only. The services are listed on their
  /// own below, so folding them into the track figure would count them twice.
  List<Widget> _buildItemisedLines(_MonthGroup m) {
    const manpowerColor = Color(0xFFA855F7);
    const workshopColor = Color(0xFFF59E0B);
    final out = <Widget>[];

    final byProgramme = m.trackLinesByProgramme;
    final programmes = byProgramme.keys.toList()
      ..sort((a, b) {
        final ta = byProgramme[a]!.fold<double>(0, (s, e) => s + e.cost);
        final tb = byProgramme[b]!.fold<double>(0, (s, e) => s + e.cost);
        return tb.compareTo(ta);
      });

    double listed = 0;

    for (final p in programmes) {
      final lines = byProgramme[p]!;
      final total = lines.fold<double>(0, (s, e) => s + e.cost);
      listed += total;
      if (out.isNotEmpty) out.add(const SizedBox(height: 14));
      out.add(_groupHeader(p, _inr.format(total)));
      for (final l in lines) {
        final key = 'track:$p:${l.lineKey}';
        out.add(_lineItem(
          l.name.isEmpty ? l.code : l.name,
          _hrs(l.minutes),
          l.cost,
          m,
          key,
          entries: m.trackEntries[key] ?? const [],
        ));
      }
    }

    final otherLines = <Widget>[];
    for (final s in m.serviceLines) {
      listed += s.cost;
      otherLines.add(_lineItem(
        s.name,
        s.quantity > 0 ? _qty(s.quantity) : '',
        s.cost,
        m,
        'service:${s.name}',
        entries: s.entries,
      ));
    }
    if (m.workshopMusterCost > 0) {
      listed += m.workshopMusterCost;
      // Booked for every working day at the full rate, as a ceiling — the
      // real charge is often lower — so it is labelled for what it is.
      otherLines.add(_lineItem(
        'Workshop · accrued, worst case',
        '${(m.workshopMusterCost / BillingBaseline.workshopDayRate).round()} days',
        m.workshopMusterCost,
        m,
        'workshop',
        accent: workshopColor,
        worstCase: true,
      ));
    }
    if (m.workshopRental > 0) {
      listed += m.workshopRental;
      otherLines.add(_lineItem('Workshop rental', '', m.workshopRental, m,
          'workshop_rental', accent: workshopColor));
    }
    if (m.manpowerCost > 0) {
      listed += m.manpowerCost;
      otherLines.add(_lineItem('Manpower', '', m.manpowerCost, m, 'manpower',
          accent: manpowerColor));
    }

    if (otherLines.isNotEmpty) {
      if (out.isNotEmpty) out.add(const SizedBox(height: 14));
      out.add(_groupHeader('OTHER CHARGES', ''));
      out.addAll(otherLines);
    }

    // A pinned Mahindra EV month replaces that programme's sessions with an
    // invoice-backed figure, so the lines above cannot add up to it. Show the
    // difference rather than letting the subtotal disagree with its own lines.
    final gap = m.subtotalExcl - listed;
    if (gap.abs() >= 1) {
      out.add(const SizedBox(height: 14));
      out.add(_groupHeader('PINNED TO INVOICE', _inr.format(gap)));
      out.add(Padding(
        padding: const EdgeInsets.only(left: 10, bottom: 6),
        child: Text(
          'Figure taken from the invoice, not from sessions',
          style: GoogleFonts.spaceGrotesk(
            fontSize: 10.5,
            color: const Color(0xFFDFE2F0).withOpacity(0.8),
            fontWeight: FontWeight.w600,
          ),
        ),
      ));
    }

    return out;
  }

  String _hrs(int minutes) {
    if (minutes <= 0) return '';
    final h = minutes / 60.0;
    return '${h.toStringAsFixed(h % 1 == 0 ? 0 : 1)} h';
  }

  String _qty(double q) =>
      q % 1 == 0 ? q.toStringAsFixed(0) : q.toStringAsFixed(2);

  Widget _maybeTip(String tip, Widget child) =>
      tip.isEmpty ? child : Tooltip(message: tip, child: child);

  Widget _groupHeader(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label.toUpperCase(),
              style: GoogleFonts.spaceGrotesk(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: primaryColor,
                letterSpacing: 1.1,
              ),
            ),
          ),
          if (value.isNotEmpty)
            Text(
              value,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
        ],
      ),
    );
  }

  /// One line, with our figure and — once it has been checked — what NATRAX
  /// invoiced for it and the difference between the two. Tapping the line sets
  /// the invoiced figure; nothing here ever edits the recorded sessions.
  Widget _lineItem(
    String label,
    String qty,
    double ours,
    _MonthGroup m,
    String lineKey, {
    Color? accent,
    List<_LineEntry> entries = const [],
    bool worstCase = false,
  }) {
    final saved = _invoicedFor(m.monthKey, lineKey);
    // A figure filled from an invoice and not saved yet shows in place of
    // the saved one, in amber, until it is saved or discarded.
    final draft = _drafts[m.monthKey]?.lines[lineKey];
    final inv = draft ?? saved;
    final diff = inv == null ? 0.0 : ours - inv.invoiced;
    final diffColor = diff.abs() < 0.01
        ? const Color(0xFF22C55E)
        : worstCase
            // Accrued workshop above the invoice is the normal state, not
            // money owed in either direction: plain grey, never red.
            ? const Color(0xFF94A3B8)
            : (diff > 0 ? const Color(0xFFFF6B6B) : const Color(0xFFFFB547));
    final natraxTip = draft != null
        ? '${draft.note} — not saved yet'
        : saved == null
            ? 'Not checked against the invoice yet'
            : (saved.note.isEmpty ? 'Checked against the invoice' : saved.note);

    return InkWell(
      onTap: () => _editInvoicedLine(m, lineKey, label, ours, entries),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.only(left: 10, bottom: 6, top: 2),
        child: Row(
          children: [
            if (accent != null) ...[
              Container(
                width: 5,
                height: 5,
                decoration:
                    BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10.5,
                  color: const Color(0xFFDFE2F0).withOpacity(0.8),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (qty.isNotEmpty) ...[
              Text(
                qty,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  color: const Color(0xFF8A93AD),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 12),
            ],
            SizedBox(
              width: 76,
              child: Text(
                _inr.format(ours),
                textAlign: TextAlign.right,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            SizedBox(
              width: 76,
              child: Tooltip(
                message: natraxTip,
                child: Text(
                  inv == null ? '—' : _inr.format(inv.invoiced),
                  textAlign: TextAlign.right,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    color: draft != null
                        ? const Color(0xFFFFB547)
                        : inv == null
                            ? const Color(0xFF4B5563)
                            : const Color(0xFFBAE6FD),
                    fontStyle:
                        draft != null ? FontStyle.italic : FontStyle.normal,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 72,
              child: _maybeTip(
                worstCase && inv != null && diff.abs() >= 0.01
                    ? 'Accrued is a worst case: a workshop day is booked for '
                        'every working day. NATRAX billing less is normal — '
                        'not money owed.'
                    : '',
                Text(
                  inv == null
                      ? ''
                      : (diff.abs() < 0.01
                          ? 'match'
                          : '${diff > 0 ? '+' : '-'}${_inr.format(diff.abs())}'),
                  textAlign: TextAlign.right,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    color: diffColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Record what NATRAX invoiced for one line.
  ///
  /// Deliberately NOT a correction to our own entry. Dhrupad's rule is that
  /// both records are kept and the difference is the thing worth looking at —
  /// editing the sessions to match the bill would lose which side was wrong.
  Future<void> _editInvoicedLine(_MonthGroup m, String lineKey, String label,
      double ours, List<_LineEntry> entries) async {
    if (m.monthKey == 'all') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pick a single month to reconcile it.')),
      );
      return;
    }
    final existing = _invoicedFor(m.monthKey, lineKey);
    // A figure filled from an invoice and not saved yet starts the form, so
    // checking one line and saving it is one click.
    final pending = _drafts[m.monthKey]?.lines[lineKey];
    final start = pending ?? existing;
    final amount = TextEditingController(
        text: start == null ? '' : start.invoiced.toStringAsFixed(2));
    final note = TextEditingController(text: start?.note ?? '');
    final formKey = GlobalKey<FormState>();

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1520),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          label,
          style: GoogleFonts.spaceGrotesk(
              color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
        ),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Our record says ${_inr.format(ours)}. Enter what NATRAX '
                'invoiced for this line. Our entry is left alone.',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 11, height: 1.4, color: const Color(0xFF94A3B8)),
              ),
              if (pending != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Filled from ${_drafts[m.monthKey]!.invoiceNumber} — not '
                  'saved yet. Save keeps it for this line.',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 10.5,
                      height: 1.4,
                      color: const Color(0xFFFFB547)),
                ),
              ],
              // The entries behind the figure. A total nobody can open up is a
              // total nobody can check — this is where "278 units" becomes six
              // dated rows that either add up or do not.
              if (entries.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  'MADE UP OF ${entries.length} ENTR${entries.length == 1 ? 'Y' : 'IES'}',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 9,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF8A93AD),
                  ),
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 170),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final e in entries
                          ..sort((a, b) => a.date.compareTo(b.date)))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 62,
                                  child: Text(
                                    DateFormat('d MMM').format(e.date),
                                    style: GoogleFonts.spaceGrotesk(
                                        fontSize: 10.5,
                                        color: const Color(0xFF94A3B8)),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    e.detail,
                                    style: GoogleFonts.spaceGrotesk(
                                        fontSize: 10.5,
                                        color: const Color(0xFFDFE2F0)),
                                  ),
                                ),
                                Text(
                                  _inr.format(e.cost),
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 10.5,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              TextFormField(
                controller: amount,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: GoogleFonts.spaceGrotesk(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Invoiced (Rs)'),
                validator: (v) {
                  final t = (v ?? '').trim();
                  if (t.isEmpty) return 'Enter the invoiced amount';
                  if (double.tryParse(t) == null) return 'Numbers only';
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: note,
                minLines: 2,
                maxLines: 3,
                style: GoogleFonts.spaceGrotesk(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  hintText: 'Billed 1 h, we logged 2 h minimum',
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (existing != null)
            TextButton(
                onPressed: () => Navigator.pop(ctx, 'remove'),
                child: const Text('Clear')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(ctx, 'save');
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (!mounted || action == null || action == 'cancel') return;
    final client = Supabase.instance.client;
    final key = _lineKey(m.monthKey, lineKey);
    try {
      if (action == 'remove') {
        await client
            .from('invoice_lines')
            .delete()
            .eq('month', m.monthKey)
            .eq('line_key', lineKey);
        if (!mounted) return;
        _changed(() {
          _invoiced.remove(key);
          _dropDraftLine(m.monthKey, lineKey);
        });
      } else {
        final value = double.parse(amount.text.trim());
        final text = note.text.trim();
        await client.from('invoice_lines').upsert({
          'month': m.monthKey,
          'line_key': lineKey,
          'invoiced': value,
          'note': text,
        }, onConflict: 'month,line_key');
        if (!mounted) return;
        _changed(() {
          _invoiced[key] = _InvoicedLine(invoiced: value, note: text);
          _dropDraftLine(m.monthKey, lineKey);
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not save. If this is the first one, the invoice_lines '
            'table may not exist yet. ($e)',
          ),
        ),
      );
    }
  }

  /// Read a NATRAX invoice and set it against the month, line by line.
  ///
  /// The invoice does not say which programme a line belongs to — one 28-hour
  /// wet braking line can cover two vehicles — so a track used by more than
  /// one programme is shown and NOT saved. Apportioning it would invent a
  /// split NATRAX never made. Those lines are entered by hand, which is the
  /// only honest way to do it.
  Future<void> _compareWithInvoice(_MonthGroup m) async {
    if (m.monthKey == 'all') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pick a single month to compare it.')),
      );
      return;
    }
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.first;
    if (file.bytes == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not read that file')));
      return;
    }

    final parsed = NatraxInvoiceParser.parse(file.bytes!);
    if (!mounted) return;
    if (parsed.lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(parsed.isUnreadable
            ? 'That PDF has no text layer — it is a scan, so nothing can be read from it.'
            : 'No charged lines could be read from that invoice.'),
      ));
      return;
    }

    final rows = _matchMonth(m, parsed.lines);

    final invTotal = rows.fold<double>(0, (s, r) => s + r.line.amount);
    final oursTotal = rows.fold<double>(0, (s, r) => s + r.ours);
    final savable = rows.where((r) => r.saveKey != null).length;

    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1520),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          '${parsed.invoiceNumber ?? 'Invoice'} against ${m.label}',
          style: GoogleFonts.spaceGrotesk(
              color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
        ),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final r in rows) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r.line.description,
                                  style: GoogleFonts.spaceGrotesk(
                                      fontSize: 10.5,
                                      color: const Color(0xFFDFE2F0))),
                              if (r.note.isNotEmpty)
                                Text(r.note,
                                    style: GoogleFonts.spaceGrotesk(
                                        fontSize: 9,
                                        color: const Color(0xFFFFB547)))
                              else if (r.line.matchKey == 'WORKSHOP')
                                Text('ours is accrued · worst case, not owed',
                                    style: GoogleFonts.spaceGrotesk(
                                        fontSize: 9,
                                        color: const Color(0xFF94A3B8))),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 78,
                          child: Text(_inr.format(r.ours),
                              textAlign: TextAlign.right,
                              style: GoogleFonts.spaceGrotesk(
                                  fontSize: 10.5, color: Colors.white)),
                        ),
                        SizedBox(
                          width: 78,
                          child: Text(_inr.format(r.line.amount),
                              textAlign: TextAlign.right,
                              style: GoogleFonts.spaceGrotesk(
                                  fontSize: 10.5,
                                  color: const Color(0xFFBAE6FD))),
                        ),
                        SizedBox(
                          width: 72,
                          child: Text(
                            (r.ours - r.line.amount).abs() < 0.01
                                ? 'match'
                                : '${r.ours - r.line.amount > 0 ? '+' : '-'}'
                                    '${_inr.format((r.ours - r.line.amount).abs())}',
                            textAlign: TextAlign.right,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: (r.ours - r.line.amount).abs() < 0.01
                                  ? const Color(0xFF22C55E)
                                  : r.line.matchKey == 'WORKSHOP'
                                      // Accrued above invoiced is normal.
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFFFF6B6B),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const Divider(color: Color(0xFF2A3C6C)),
                Row(children: [
                  Expanded(
                      child: Text('Totals on these lines',
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Colors.white))),
                  SizedBox(
                      width: 78,
                      child: Text(_inr.format(oursTotal),
                          textAlign: TextAlign.right,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Colors.white))),
                  SizedBox(
                      width: 78,
                      child: Text(_inr.format(invTotal),
                          textAlign: TextAlign.right,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFFBAE6FD)))),
                  SizedBox(
                      width: 72,
                      child: Text(
                          '${oursTotal - invTotal > 0 ? '+' : '-'}${_inr.format((oursTotal - invTotal).abs())}',
                          textAlign: TextAlign.right,
                          // Neutral: this sum includes any workshop accrual,
                          // which is a worst case and never money owed.
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFFDFE2F0)))),
                ]),
                const SizedBox(height: 10),
                Text(
                  '$savable of ${rows.length} lines can be filled in '
                  'automatically. The rest are left for you — a track used by '
                  'more than one programme has to be split by hand, because '
                  'the invoice does not say how.',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 10, height: 1.4, color: const Color(0xFF94A3B8)),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Close')),
          ElevatedButton(
            onPressed:
                savable == 0 ? null : () => Navigator.pop(ctx, true),
            child: Text('Fill in $savable'),
          ),
        ],
      ),
    );

    if (go != true || !mounted) return;

    // Two invoice lines landing on one of ours are added together: sent as
    // two rows for one key, the save was refused outright.
    final fill = InvoiceFill.from(rows,
        invoiceNumber: parsed.invoiceNumber,
        shown: {for (final r in rows) if (r.saveKey != null) r.saveKey!});
    final lines = {
      for (final e in fill.amounts.entries)
        e.key: _InvoicedLine(invoiced: e.value, note: fill.notes[e.key] ?? ''),
    };
    final ok = await _saveLines(m.monthKey, lines);
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Filled in ${lines.length} lines from the invoice')));
    }
  }

  /// Saves NATRAX figures for [month]'s lines in one write. True when saved.
  Future<bool> _saveLines(String month, Map<String, _InvoicedLine> lines) async {
    if (lines.isEmpty) return true;
    try {
      await Supabase.instance.client.from('invoice_lines').upsert([
        for (final e in lines.entries)
          {
            'month': month,
            'line_key': e.key,
            'invoiced': e.value.invoiced,
            'note': e.value.note,
          }
      ], onConflict: 'month,line_key');
      if (!mounted) return true;
      _changed(() {
        lines.forEach((k, v) => _invoiced[_lineKey(month, k)] = v);
      });
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Could not save the NATRAX figures. Nothing was '
                'changed. ($e)')));
      }
      return false;
    }
  }

  /// Our side of [m], the way the invoice groups it: track lines per
  /// programme, services by name, and the workshop.
  List<InvoiceMatch> _matchMonth(_MonthGroup m, List<ParsedInvoiceLine> lines) =>
      matchInvoiceLines(
        lines,
        tracks: [
          for (final e in m.trackLinesByProgramme.entries)
            for (final l in e.value) OurTrackLine(e.key, l.lineKey, l.cost),
        ],
        services: [for (final s in m.serviceLines) OurServiceLine(s.name, s.cost)],
        workshopAccrued: m.workshopMusterCost,
        workshopPinned: m.workshopRental,
      );

  /// Reads a stored invoice into the NATRAX column, for checking.
  ///
  /// Nothing is saved: the figures wait in amber, with a banner, until Save
  /// is pressed. A track used by more than one programme is left for the
  /// user, because the invoice does not say how to split it.
  Future<void> _fillFromInvoice(
      _MonthGroup m, List<StoredInvoice> stored) async {
    var pick = stored.length == 1 ? stored.first : null;
    pick ??= await showDialog<StoredInvoice>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: const Color(0xFF0D1520),
        title: Text('Fill ${m.label} from which invoice?',
            style: GoogleFonts.spaceGrotesk(
                color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
        children: [
          for (final s in stored)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s),
              child: Text('${s.number}  ·  ${s.source}',
                  style: GoogleFonts.spaceGrotesk(
                      color: const Color(0xFFDFE2F0), fontSize: 12)),
            ),
        ],
      ),
    );
    if (pick == null || !mounted) return;

    setState(() => _fillBusy = true);
    ParsedInvoice? parsed;
    try {
      parsed = await _reads.readStored(pick);
    } catch (_) {
      parsed = null;
    }
    if (!mounted) return;
    setState(() => _fillBusy = false);
    if (parsed == null || parsed.lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(parsed?.isUnreadable == true
              ? '${pick.number} is a scan with no text, so nothing can be read from it.'
              : 'No charged lines could be read from ${pick.number}.')));
      return;
    }

    final fill = InvoiceFill.from(
      _matchMonth(m, parsed.lines),
      invoiceNumber: pick.number,
      shown: {for (final l in m.chargeLines) l.key},
    );
    if (fill.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('None of ${pick.number}\'s lines could be matched to '
              'one of ours. Enter them by hand.')));
      return;
    }
    setState(() => _drafts[m.monthKey] = _Draft(
          invoiceNumber: pick!.number,
          lines: {
            for (final e in fill.amounts.entries)
              e.key: _InvoicedLine(
                  invoiced: e.value, note: fill.notes[e.key] ?? ''),
          },
          skipped: [
            for (final s in fill.skipped)
              '${s.line.description} — ${s.note}',
          ],
        ));
    // Bring the banner (and its Save) into view, once; no motion when the
    // system asks for none.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _fillBannerKey.currentContext;
      if (ctx == null || !mounted) return;
      final still = MediaQuery.of(context).disableAnimations;
      Scrollable.ensureVisible(ctx,
          alignment: 0.05,
          duration: still ? Duration.zero : const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic);
    });
  }

  /// Saves the figures waiting from an invoice, as checked by the user.
  Future<void> _saveDraft(_MonthGroup m) async {
    final draft = _drafts[m.monthKey];
    if (draft == null) return;
    setState(() => _savingDraft = true);
    final ok = await _saveLines(m.monthKey, draft.lines);
    if (!mounted) return;
    setState(() {
      _savingDraft = false;
      if (ok) _drafts.remove(m.monthKey);
    });
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Saved ${draft.lines.length} NATRAX figures from '
              '${draft.invoiceNumber}.')));
    }
  }

  /// One line settled by hand: it no longer waits in the draft.
  void _dropDraftLine(String month, String lineKey) {
    final d = _drafts[month];
    if (d == null) return;
    d.lines.remove(lineKey);
    if (d.lines.isEmpty) _drafts.remove(month);
  }

  /// [muted] for a figure that is ours standing where NATRAX's would be, or
  /// a gap that is not money owed: shown, but quieter than the real totals.
  Widget _invoiceRow(String label, String value,
      {Color? accent, bool muted = false}) {
    final rowAccent = accent ?? primaryColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: rowAccent.withOpacity(0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: rowAccent.withOpacity(0.14),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          if (accent != null) ...[
            Container(
              width: 6, height: 6,
              decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 11,
                height: 1.35,
                fontStyle: muted ? FontStyle.italic : FontStyle.normal,
                color: const Color(0xFFDFE2F0).withOpacity(muted ? 0.65 : 0.85),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            value,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 12,
              color: muted ? const Color(0xFF94A3B8) : Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCostBreakdownBarsOnly(_MonthGroup m) {
    final total = m.subtotalExcl;
    if (total == 0) return const SizedBox.shrink();
    final trackPct     = (m.trackAcc / total).clamp(0.0, 1.0);
    final manpowerPct  = m.manpowerCost > 0 ? (m.manpowerCost / total).clamp(0.0, 1.0) : 0.0;
    final wsMusterPct  = m.workshopMusterCost > 0 ? (m.workshopMusterCost / total).clamp(0.0, 1.0) : 0.0;
    final rentalPct    = m.workshopRental > 0 ? (m.workshopRental / total).clamp(0.0, 1.0) : 0.0;

    const manpowerColor = Color(0xFFA855F7);
    const workshopColor = Color(0xFFF59E0B);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'COST COMPOSITION',
          style: GoogleFonts.spaceGrotesk(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF94A3B8),
            letterSpacing: 1.5,
          ),
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Row(
            children: [
              if ((trackPct * 100).round() > 0)
                Flexible(
                  flex: (trackPct * 100).round(),
                  child: Container(height: 10, color: primaryColor),
                ),
              if (manpowerPct > 0)
                Flexible(
                  flex: (manpowerPct * 100).round(),
                  child: Container(height: 10, color: manpowerColor),
                ),
              if (wsMusterPct > 0)
                Flexible(
                  flex: (wsMusterPct * 100).round(),
                  child: Container(height: 10, color: workshopColor),
                ),
              if (rentalPct > 0)
                Flexible(
                  flex: (rentalPct * 100).round(),
                  child: Container(height: 10, color: workshopColor),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              _legendDot(primaryColor),
              const SizedBox(width: 6),
              Text(
                'Track + Accessories  ${(trackPct * 100).toStringAsFixed(0)}%',
                style: GoogleFonts.spaceGrotesk(fontSize: 11, color: const Color(0xFF94A3B8)),
              ),
            ]),
            if (manpowerPct > 0)
              Row(mainAxisSize: MainAxisSize.min, children: [
                _legendDot(manpowerColor),
                const SizedBox(width: 6),
                Text(
                  'Manpower  ${(manpowerPct * 100).toStringAsFixed(0)}%',
                  style: GoogleFonts.spaceGrotesk(fontSize: 11, color: const Color(0xFF94A3B8)),
                ),
              ]),
            if (wsMusterPct > 0)
              Row(mainAxisSize: MainAxisSize.min, children: [
                _legendDot(workshopColor),
                const SizedBox(width: 6),
                // Wraps in a narrow card rather than running off it.
                Flexible(
                  child: Text(
                    'Workshop (accrued, worst case)  ${(wsMusterPct * 100).toStringAsFixed(0)}%',
                    style: GoogleFonts.spaceGrotesk(fontSize: 11, color: const Color(0xFF94A3B8)),
                  ),
                ),
              ]),
            if (rentalPct > 0)
              Row(mainAxisSize: MainAxisSize.min, children: [
                _legendDot(workshopColor),
                const SizedBox(width: 6),
                Text(
                  'Workshop Rental  ${(rentalPct * 100).toStringAsFixed(0)}%',
                  style: GoogleFonts.spaceGrotesk(fontSize: 11, color: const Color(0xFF94A3B8)),
                ),
              ]),
          ],
        ),
        // Days worked against a PO that has no day rate recorded yet. They
        // price at nothing, so without saying so the composition above reads
        // as though that manpower cost nothing rather than as though nobody
        // has set a rate for it.
        if (_unpricedManDays > 0) ...[
          const SizedBox(height: 10),
          Text(
            '$_unpricedManDays man-day${_unpricedManDays == 1 ? '' : 's'} '
            'not priced — their PO has no day rate recorded yet, so they are '
            'absent from the figures above.',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 10, height: 1.4, color: const Color(0xFFFFB547)),
          ),
        ],
      ],
    );
  }

  Widget _buildSessionHistoryCardOnly(_MonthGroup m) {
    final sessions = m.sessions;
    if (sessions.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            primaryColor.withOpacity(0.08),
            const Color(0xFF0D1520).withOpacity(0.9),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: primaryColor.withOpacity(0.25)),
        boxShadow: [
          BoxShadow(
            color: primaryColor.withOpacity(0.06),
            blurRadius: 24,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, color: primaryColor, size: 18),
              const SizedBox(width: 8),
              Text(
                'SESSIONS LOG',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF94A3B8),
                  letterSpacing: 1.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Full length: the column it sits in scrolls, so a busy month is
          // read in one pass instead of inside a 280 px box of its own.
          ListView.separated(
              shrinkWrap: true,
              primary: false,
              itemCount: sessions.length,
              physics: const NeverScrollableScrollPhysics(),
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final s = sessions[i];
                final dayStr = DateFormat('d MMM').format(s.date);
                final timeStr = DateFormat('HH:mm').format(s.date);
                final hrs = s.durationMinutes ~/ 60;
                final mins = s.durationMinutes % 60;
                final durationLabel = hrs > 0 ? '${hrs}h ${mins}m' : '${mins}m';
                final trackColor = _getTrackColor(s.trackCode.isNotEmpty ? s.trackCode : s.trackName);

                return Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: trackColor.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: trackColor.withOpacity(0.12),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: trackColor.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: trackColor.withOpacity(0.3)),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              dayStr.split(' ').first,
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: trackColor,
                              ),
                            ),
                            Text(
                              dayStr.split(' ').last,
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 7,
                                fontWeight: FontWeight.w600,
                                color: trackColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s.trackName,
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  _inr.format(s.subtotalExcl),
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: trackColor,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                _badge(s.trackCode.toUpperCase(), trackColor),
                                const SizedBox(width: 6),
                                _badge('$timeStr · $durationLabel', const Color(0xFF94A3B8)),
                              ],
                            ),
                            if (s.notes != null && s.notes!.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                s.notes!,
                                style: GoogleFonts.spaceGrotesk(
                                    fontSize: 9, color: const Color(0xFF6B7490)),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
