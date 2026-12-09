import 'dart:io';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app_export.dart';
import '../../services/supabase_service.dart';
import '../../services/project_manager.dart';
import '../../services/invoice_service.dart';
import '../../services/invoice_opener.dart';
import '../../services/billing_baseline.dart';
import '../../services/dashboard_insights.dart' show PoBudget, PoForecast;
import '../../services/po_budget_loader.dart';
import '../../services/project_registry.dart';
import '../../services/project_status_service.dart';
import '../../services/po_document_service.dart';
import '../../services/po_parser.dart';
import '../../services/engineer_auth_service.dart';
import '../../widgets/invoice_upload_flow.dart';
import '../../services/session_status.dart';
import '../../services/muster_service.dart';
import '../session_history_screen/dashboard_panels.dart' show inrFull;
import 'po_card.dart';
import 'po_summary_tiles.dart';
import 'po_tracker_figures.dart';

class PoTrackerScreen extends StatefulWidget {
  const PoTrackerScreen({super.key});

  @override
  State<PoTrackerScreen> createState() => _PoTrackerScreenState();
}

class _PoTrackerScreenState extends State<PoTrackerScreen>
    with SingleTickerProviderStateMixin {
  /// True only until the first load lands. A refresh keeps the page on
  /// screen and turns the refresh button into a spinner instead
  /// ([_refreshing]); blanking the page to reload it lost the reader's place.
  bool _loading = true;
  bool _refreshing = false;
  bool _loadedOnce = false;
  String? _error;

  /// PO numbers whose drawdown detail is open.
  ///
  /// Collapsed by default so the screen answers "what is left" before it
  /// answers "why". The drawdown is ~230 lines of widget per PO; with four
  /// POs open at once nothing above the fold was legible.
  final Set<String> _expandedPos = <String>{};

  /// Used-up POs opened from their one line to the full card.
  final Set<String> _openUsedUp = <String>{};

  /// The NATRAX track & workshop budget, run-out date and next PO, from
  /// PoBudgetLoader — the Projects page's own call, so the two pages agree.
  /// Loaded beside the page's own reads and filled in when it lands; it
  /// needs the whole spend breakdown, so the page does not wait for it.
  PoBudget? _budget;
  bool _budgetLoading = false;
  int _budgetRun = 0;

  /// The analysis cards below the PO list, behind one disclosure.
  ///
  /// Reconciliation, spend breakdown, progress and attachments are all
  /// answers to follow-up questions. They were stacked permanently under the
  /// list, which is what made this screen feel cluttered.
  bool _showAnalysis = false;

  // PO data
  List<Map<String, dynamic>> _poList = [];
  List<_PoAttachment> _customAttachments = [];

  // Spend data
  double _trackSessionsSpend = 0;
  double _additionalServicesSpend = 0;
  double _workshopSpend = 0;
  double _vehicleValidationSpend = 0;
  double _instrumentationSpend = 0;
  int _totalSessions = 0;

  /// Sessions whose live cost was actually added. Sessions in months the
  /// baseline covers are counted in [_totalSessions] but not costed, so the
  /// two must not be conflated in the UI.
  int _costedSessions = 0;

  bool _uploadingInvoice = false;

  /// Ex-GST session cost per month, for months the baseline costs from
  /// sessions rather than a fixed figure.
  Map<String, double> _liveCostByMonth = {};

  // GST: which rate a figure carries is decided in one place,
  // gstRateFor() in po_tracker_figures.dart. The 18% history rate
  // (BillingBaseline.gstRate) is only for setting an invoiced month against
  // the taxed invoice that settled it (March at IGST, April at CGST+SGST).
  // Everything still to be billed is nil-rated (currentGstRate): NATRAX bill
  // this SEZ unit under Bond / LUT without IGST — Dhrupad, 2 Nov 2026. Until
  // 9 Dec 2026 the not-yet-billed months and the carried extras here were
  // wrongly grossed up at 18%.

  /// Originals for the active project — used against the monthly baseline.
  List<NatraxInvoice> _invoices = [];

  /// Every original on file, whichever vehicle it was raised for. POs are
  /// shared funding pools, so their drawdown must count all of them.
  List<NatraxInvoice> _allInvoices = [];

  /// [_allInvoices] by the PO each names, worked out once per load.
  Map<String, List<NatraxInvoice>> _byPo = const {};

  /// Days on each manpower PO and what the workshop has run up on each track
  /// PO, from the muster. These cards lived on the Muster screen until
  /// 13 Nov 2026; the money question belongs here, beside the PO it is about.
  List<ManpowerPosition> _manpowerPositions = [];
  List<WorkshopPosition> _workshopPositions = [];
  String? _nextManpowerPo;

  late AnimationController _animController;
  late Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _fadeAnim = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
    );
    _loadData();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  /// Reads everything the page shows. The reads run at the same time (they
  /// ran one after another, six round trips in a row), and all of it lands
  /// in one setState, so the page never shows half of one load and half of
  /// the last. A refresh keeps the current figures on screen until the new
  /// ones are in.
  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      if (_loadedOnce) {
        _refreshing = true;
      } else {
        _loading = true;
      }
      _error = null;
    });
    // The budget needs the whole spend breakdown, the slowest read in the
    // app, so it fills in on its own rather than holding the page back.
    _loadBudget();
    try {
      final client = SupabaseService.instance.client;

      // Postgrest requests only start when awaited, so Future.wait is what
      // actually sends them together.
      final invoicesF = InvoiceService.instance
          .list()
          .then<List<NatraxInvoice>?>((l) => l)
          .catchError((Object _) => null);
      // The muster's day figures need invoiced-per-PO, so they start as
      // soon as the invoices are in, alongside the reads below.
      final musterF = invoicesF.then((invoices) async {
        final invoicedExcl = <String, double>{};
        for (final i in invoices ?? const <NatraxInvoice>[]) {
          final po = (i.poNumber ?? '').trim();
          if (po.isEmpty) continue;
          invoicedExcl[po] = (invoicedExcl[po] ?? 0) + i.amountExclGst;
        }
        try {
          final both = await Future.wait<Object>([
            MusterService.instance
                .positions(invoicedExclGstByPo: invoicedExcl),
            MusterService.instance
                .workshopPositions(invoicedExclGstByPo: invoicedExcl),
          ]);
          return (
            manpower: both[0] as List<ManpowerPosition>,
            workshop: both[1] as List<WorkshopPosition>,
          );
        } catch (_) {
          // Costs the day figures, not the screen.
          return (
            manpower: const <ManpowerPosition>[],
            workshop: const <WorkshopPosition>[],
          );
        }
      });
      final rows = await Future.wait<dynamic>([
        client.from('po_trackers').select().order('created_at'),
        client
            .from('engineer_sessions')
            .select('id, total_cost, session_status, project_name, started_at')
            .inFilter('session_status', kBillableSessionStatuses),
        client
            .from('session_additional_services')
            .select('session_id, total_cost'),
      ]);
      final poData = rows[0];
      final sessionsData = rows[1];
      final servicesData = rows[2];

      final Map<String, double> svcCostMap = {};
      for (final s in servicesData as List) {
        final sid = s['session_id'] as String;
        final cost = (s['total_cost'] as num?)?.toDouble() ?? 0.0;
        svcCostMap[sid] = (svcCostMap[sid] ?? 0.0) + cost;
      }

      final pm = ProjectManager.instance;
      final activeProjName = pm.activeProject;

      double trackTotal = 0;
      double servicesTotal = 0;
      int sessionCount = 0;

      // Months the baseline already accounts for — their live session costs
      // must be suppressed or they would be counted twice.
      final covered = BillingBaseline.coveredMonths(activeProjName);
      var costedSessions = 0;
      final liveByMonth = <String, double>{};

      for (final s in sessionsData as List) {
        final rawProj = (s['project_name'] as String?)?.trim() ?? '';
        if (!pm.sessionBelongsToProject(rawProj)) continue;

        final sid = s['id'] as String;
        final track = (s['total_cost'] as num?)?.toDouble() ?? 0.0;
        final svc = svcCostMap[sid] ?? 0.0;
        final startDt = DateTime.tryParse(s['started_at'] as String? ?? '');

        sessionCount++;

        final monthKey = startDt == null
            ? null
            : '${startDt.year}-${startDt.month.toString().padLeft(2, '0')}';
        if (monthKey != null && covered.contains(monthKey)) continue;

        costedSessions++;
        trackTotal += track;
        servicesTotal += svc;
        // Kept per month so a month costed from sessions can still be
        // forecast; its baseline row carries only the workshop rental.
        if (monthKey != null) {
          liveByMonth[monthKey] = (liveByMonth[monthKey] ?? 0) + track + svc;
        }
      }

      // The baseline is split track/accessories the same way the Analyser
      // reports it; the PO Tracker shows the two lines separately.
      final accessories = BillingBaseline.accessoriesTotal(activeProjName);
      trackTotal +=
          BillingBaseline.trackAndAccessoriesTotal(activeProjName) - accessories;
      servicesTotal += accessories;
      final extras = BillingBaseline.extrasForProject(activeProjName);

      // Two views of the same invoices, and the distinction matters.
      //
      // A PO is drawn down by every invoice that names it, whichever vehicle
      // was on test — that is what makes the remaining amount bookable. The
      // month-by-month reconciliation, by contrast, compares against a
      // baseline that only exists for this project, so it uses the scoped set.
      // An invoice read that fails leaves both empty, as before.
      final allInvoices = await invoicesF ?? const <NatraxInvoice>[];
      final scoped = allInvoices
          .where((i) =>
              i.projectName.toLowerCase().trim() ==
              activeProjName.toLowerCase().trim())
          .toList();

      // Days used and left on manpower POs, and workshop days on track POs.
      final muster = await musterF;

      if (!mounted) return;
      setState(() {
        _poList = List<Map<String, dynamic>>.from(poData as List);
        _workshopSpend = BillingBaseline.workshopTotal(activeProjName);
        _vehicleValidationSpend = extras.isNotEmpty ? extras[0].exclGst : 0.0;
        _instrumentationSpend = extras.length > 1 ? extras[1].exclGst : 0.0;
        _trackSessionsSpend = trackTotal;
        _additionalServicesSpend = servicesTotal;
        _totalSessions = sessionCount;
        _costedSessions = costedSessions;
        _liveCostByMonth = liveByMonth;
        _allInvoices = allInvoices;
        _invoices = scoped;
        _byPo = invoicesByPo(allInvoices);
        _manpowerPositions = muster.manpower;
        _workshopPositions = muster.workshop;
        _nextManpowerPo = muster.manpower.isEmpty
            ? null
            : MusterService.instance.nextManpowerPo(muster.manpower);
        _loading = false;
        _refreshing = false;
        _loadedOnce = true;
      });
      _animController.forward();
    } catch (e) {
      if (!mounted) return;
      final hadData = _loadedOnce;
      setState(() {
        _loading = false;
        _refreshing = false;
        // A failed refresh keeps the figures already on screen.
        if (!hadData) _error = e.toString();
      });
      if (hadData) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text(
              'Could not refresh. The figures shown are from the last load.'),
          backgroundColor: AppTheme.error,
          duration: const Duration(seconds: 5),
        ));
      }
    }
  }

  /// The shared NATRAX budget (see [_budget]). The programme statuses and
  /// the app-added programmes are read first, as the Projects page does:
  /// the next PO counts one vehicle campaign per Upcoming programme, and the
  /// spend breakdown lists every programme. A failure leaves the last budget
  /// on screen, or a line saying it could not be worked out.
  Future<void> _loadBudget() async {
    final run = ++_budgetRun;
    if (mounted) setState(() => _budgetLoading = true);
    try {
      await Future.wait<void>([
        ProjectStatusService.instance.load(),
        ProjectRegistry.instance.load(),
      ]);
    } catch (_) {
      // Both fall back to the compiled programme list by themselves.
    }
    final budget = await PoBudgetLoader.load();
    if (!mounted || run != _budgetRun) return;
    setState(() {
      _budget = budget ?? _budget;
      _budgetLoading = false;
    });
  }

  /// The next PO, worked out on each build as the Projects page does, so a
  /// programme status changed there moves it here too.
  PoForecast? get _forecast {
    final b = _budget;
    return b == null ? null : PoBudgetLoader.forecast(b);
  }

  /// Everything the app has costed, **before tax** — session `total_cost`, the
  /// additional-services rows and the historical overrides are all ex-GST.
  double get _totalSpend =>
      _trackSessionsSpend +
      _additionalServicesSpend +
      _workshopSpend +
      _vehicleValidationSpend +
      _instrumentationSpend;

  /// The fallback drawdown when nothing has been invoiced yet.
  ///
  /// Nil-rated: this is money still to be billed, and NATRAX now bill this SEZ
  /// unit without IGST. The 18% history rate is for months that were
  /// invoiced WITH tax, and must not be used here.
  double get _totalSpendInclGst => withGst(_totalSpend, invoiced: false);

  /// Every PO is a funding pool, not a programme allocation.
  ///
  /// Track booking runs back to back against whatever is left, so a PO is
  /// drawn down by whichever vehicle is on test at the time. Only the original
  /// Mahindra EV PoC PO was raised against a named programme. Scoping the
  /// balance by project would therefore hide funding that is genuinely
  /// available for the next booking.
  List<Map<String, dynamic>> get _projectPos => _poList;

  /// The PO that uninvoiced work will be billed against.
  ///
  /// Only inferred when the programme has exactly one funded PO — with more
  /// than one it is genuinely ambiguous which will be drawn on, and guessing
  /// would put a forecast on the wrong PO.
  String? get _forecastPo {
    final funded = _projectPos.where((p) {
      final val = (p['total_po_value'] as num?)?.toDouble() ?? 0;
      final tax = (p['tax_amount'] as num?)?.toDouble() ?? 0;
      return val + tax > 0;
    }).toList();
    if (funded.length != 1) return null;
    return (funded.first['po_number'] as String? ?? '').trim();
  }

  /// A PO that has been fully consumed offers nothing for future booking.
  ///
  /// It stays on the list because its invoices are real history, but it is
  /// excluded from the funding maths entirely — recording its value later must
  /// not make spent money reappear as headroom.
  ///
  /// Shared with the Projects dashboard's PO budget (PoBudget.isClosedStatus).
  ///
  /// "Used up" on screen is wider than this: a PO with ₹1 or less left counts
  /// too, whatever its status says, because nobody goes back to mark it
  /// 'used' the day the last invoice lands — poIsSpent() in
  /// po_tracker_figures.dart.
  static bool _isExhausted(Map<String, dynamic> po) => poIsClosed(po);

  /// POs that can still be booked against: not exhausted, and with a value on
  /// record. A PO whose value is unknown cannot be counted as funding.
  List<Map<String, dynamic>> get _bookablePos => _poList.where((p) {
        if (_isExhausted(p)) return false;
        final val = (p['total_po_value'] as num?)?.toDouble() ?? 0;
        final tax = (p['tax_amount'] as num?)?.toDouble() ?? 0;
        return val + tax > 0;
      }).toList();

  double get _totalPoWithTax {
    double total = 0;
    for (final po in _bookablePos) {
      final val = (po['total_po_value'] as num?)?.toDouble() ?? 0;
      final tax = (po['tax_amount'] as num?)?.toDouble() ?? 0;
      total += val + tax;
    }
    return total;
  }

  /// Drawdown against bookable POs only — the counterpart to
  /// [_totalPoWithTax]. Invoices against an exhausted PO are history, not a
  /// claim on what remains.
  double get _drawdownAgainstBookable {
    var sum = 0.0;
    for (final po in _bookablePos) {
      sum += _invoicedAgainst((po['po_number'] as String? ?? '').trim());
    }
    return sum;
  }

  /// Drawdown across every PO — all invoices, all vehicles.
  InvoiceTotals get _invoiceTotals => InvoiceTotals.from(_allInvoices);
  bool get _hasInvoices => _allInvoices.isNotEmpty;

  /// What the invoices naming a PO add up to. Invoices are grouped by the PO
  /// they name ([_byPo]) — Tally prints it as "Buyer's Order No."; the
  /// parser stores it.
  double _invoicedAgainst(String poNumber) => invoicedOn(_byPo, poNumber);

  /// Invoices naming a PO that is not loaded in the tracker — their spend is
  /// real but cannot be attributed, so it must not be silently dropped.
  List<NatraxInvoice> get _unattributedInvoices {
    final known = _poList
        .map((p) => (p['po_number'] as String? ?? '').trim())
        .where((p) => p.isNotEmpty)
        .toSet();
    return _allInvoices
        .where((i) => !known.contains((i.poNumber ?? '').trim()))
        .toList();
  }

  /// PO numbers whose spend the monthly baseline actually describes.
  ///
  /// The baseline is track hire, accessories and workshop. A manpower invoice
  /// billed in the same month is real spend, but comparing it against a track
  /// baseline produces a nonsense variance.
  Set<String> get _baselinePoNumbers => _poList
      .where((p) => BillingBaseline.baselineCategories
          .contains((p['category'] as String? ?? '').toLowerCase()))
      .map((p) => (p['po_number'] as String? ?? '').trim())
      .where((p) => p.isNotEmpty)
      .toSet();

  /// Track-and-workshop invoiced totals keyed by billing period.
  Map<String, double> get _invoicedByMonth {
    final baselinePos = _baselinePoNumbers;
    final map = <String, double>{};
    for (final inv in _invoices) {
      final m = inv.periodMonth;
      if (m == null || m.isEmpty) continue;
      if (!baselinePos.contains((inv.poNumber ?? '').trim())) continue;
      map[m] = (map[m] ?? 0) + inv.totalAmount;
    }
    return map;
  }

  /// Months the baseline costs but NATRAX has not invoiced yet.
  ///
  /// Keeping these out of the drawdown is the whole point: three months of
  /// computed spend measured against two months of invoices is not an overrun,
  /// it is work that has not been billed.
  List<MonthBaseline> get _uninvoicedMonths {
    final invoiced = _invoicedByMonth;
    return BillingBaseline.forProject(ProjectManager.instance.activeProject)
        .where((m) => !invoiced.containsKey(m.month))
        .toList()
      ..sort((a, b) => a.month.compareTo(b.month));
  }

  /// Ex-GST cost of a baseline month, taking the track figure from logged
  /// sessions where the baseline defers to them.
  double _monthExclGst(MonthBaseline m) =>
      m.exclGst + (m.isTrackComputed ? (_liveCostByMonth[m.month] ?? 0) : 0);

  /// Baseline months no invoice covers yet. Still to be billed, so no GST
  /// (it was grossed up at the 18% history rate until 9 Dec 2026).
  double get _notYetBilledInclGst =>
      notYetBilledTotal(_uninvoicedMonths.map(_monthExclGst));

  /// Costs carried against the project that no invoice covers. Nil-rated
  /// for the same reason (was 18% until 9 Dec 2026).
  double get _extrasInclGst =>
      carriedExtrasTotal(ProjectManager.instance.activeProject);

  /// Variance for invoiced months only — the one comparison that is like for
  /// like. Positive means NATRAX billed more than the baseline expected. These
  /// months keep the 18% history rate: their invoices charged it.
  double get _invoicedMonthsVariance => invoicedMonthsVariance(
        months:
            BillingBaseline.forProject(ProjectManager.instance.activeProject),
        invoicedByMonth: _invoicedByMonth,
        exclGstOf: _monthExclGst,
      );

  /// What the PO has actually been drawn down by, tax inclusive.
  ///
  /// Uploaded originals are authoritative whenever they exist — they are what
  /// NATRAX billed. Without them we fall back to the app's computed spend,
  /// which is an estimate built from durations and rate cards.
  double get _drawdownInclGst =>
      _hasInvoices ? _drawdownAgainstBookable : _totalSpendInclGst;

  double get _utilizationPercent => _totalPoWithTax > 0
      ? (_drawdownInclGst / _totalPoWithTax).clamp(0.0, 1.0)
      : 0.0;

  /// Records an invoice against one of the POs on this screen.
  Future<void> _addInvoice() async {
    try {
      await _runInvoiceFlow();
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingInvoice = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not add the invoice — $e'),
        backgroundColor: AppTheme.error,
        duration: const Duration(seconds: 6),
      ));
    }
  }

  Future<void> _runInvoiceFlow() async {
    setState(() => _uploadingInvoice = true);
    final created = await InvoiceUploadFlow.start(
      context,
      poOptions: _poList,
      knownMonths: BillingBaseline.forProject(
              ProjectManager.instance.activeProject)
          .map((m) => m.month)
          .toList(),
      uploadedBy: EngineerAuthService.instance.currentUser?.email,
      onMessage: (m, {bool error = false}) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(m),
          backgroundColor: error ? AppTheme.error : AppTheme.success,
        ));
      },
    );
    if (!mounted) return;
    setState(() => _uploadingInvoice = false);
    // Reload so the PO drawdown, reconciliation and balance all move together.
    if (created != null) _loadData();
  }

  /// Edit a PO already on file (30 Nov 2026: "if PO is done need to update
  /// upcoming PO"). The tracker could only add POs, so an upcoming manpower
  /// PO entered without its days could never be given them, and the muster
  /// had nothing to roll onto. The PO number is the key and stays fixed.
  Future<void> _showEditPoDialog(Map<String, dynamic> po) async {
    final number = (po['po_number'] as String? ?? '').trim();
    String txt(Object? v) => v == null ? '' : '$v';
    String numTxt(Object? v) {
      final d = (v as num?)?.toDouble();
      if (d == null) return '';
      return d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toString();
    }

    final vendor = TextEditingController(text: txt(po['vendor_name']));
    final desc = TextEditingController(text: txt(po['description']));
    final value = TextEditingController(text: numTxt(po['total_po_value']));
    final tax = TextEditingController(text: numTxt(po['tax_amount']));
    final days = TextEditingController(text: numTxt(po['manpower_days']));
    final opening = TextEditingController(text: numTxt(po['manpower_days_opening']));
    final issuedBy = TextEditingController(text: txt(po['issued_by']));
    var category = (po['category'] as String?) ?? 'other';
    var status = (po['po_status'] as String?) ?? 'active';
    DateTime? validFrom = DateTime.tryParse(txt(po['valid_from']));
    DateTime? delivery = DateTime.tryParse(txt(po['delivery_date']));
    String? error;
    var saving = false;
    double? n(TextEditingController c) =>
        c.text.trim().isEmpty ? null : double.tryParse(c.text.replaceAll(RegExp(r'[^0-9.\-]'), ''));

    InputDecoration deco(String label, {String? hint, String? suffix}) => InputDecoration(
          labelText: label,
          hintText: hint,
          suffixText: suffix,
          labelStyle: const TextStyle(color: Colors.white70),
          hintStyle: const TextStyle(color: Colors.white30),
          enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
        );
    const ts = TextStyle(color: Colors.white);

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        final v = n(value) ?? 0, d = n(days) ?? 0;
        final perDay = category == 'manpower' && d > 0 ? v / d : null;
        Future<void> pickDate(bool isFrom) async {
          final p = await showDatePicker(
            context: ctx,
            initialDate: (isFrom ? validFrom : delivery) ?? DateTime.now(),
            firstDate: DateTime(2024),
            lastDate: DateTime(2030),
          );
          if (p != null) setLocal(() => isFrom ? validFrom = p : delivery = p);
        }

        String fmt(DateTime? d) => d == null ? 'not set' : DateFormat('d MMM yyyy').format(d);
        return AlertDialog(
          scrollable: true,
          backgroundColor: const Color(0xFF0A1025),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppTheme.primary.withAlpha(50)),
          ),
          title: Text('Edit PO $number',
              style: GoogleFonts.spaceGrotesk(color: Colors.white, fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              DropdownButtonFormField<String>(
                initialValue: const ['track_booking', 'manpower', 'workshop', 'instrumentation', 'other']
                        .contains(category)
                    ? category
                    : 'other',
                isExpanded: true,
                dropdownColor: const Color(0xFF0A1025),
                style: ts,
                decoration: deco('What does this PO cover?'),
                items: const [
                  DropdownMenuItem(value: 'track_booking', child: Text('Track & workshop')),
                  DropdownMenuItem(value: 'manpower', child: Text('Manpower')),
                  DropdownMenuItem(value: 'workshop', child: Text('Workshop')),
                  DropdownMenuItem(value: 'instrumentation', child: Text('Instrumentation')),
                  DropdownMenuItem(value: 'other', child: Text('Other')),
                ],
                onChanged: (x) => setLocal(() => category = x ?? category),
              ),
              DropdownButtonFormField<String>(
                initialValue: const ['active', 'upcoming', 'used', 'closed'].contains(status) ? status : 'active',
                isExpanded: true,
                dropdownColor: const Color(0xFF0A1025),
                style: ts,
                decoration: deco('Status'),
                items: const [
                  DropdownMenuItem(value: 'active', child: Text('Active — can be booked against')),
                  DropdownMenuItem(value: 'upcoming', child: Text('Upcoming — not yet live')),
                  DropdownMenuItem(value: 'used', child: Text('Used — fully consumed')),
                  DropdownMenuItem(value: 'closed', child: Text('Closed')),
                ],
                onChanged: (x) => setLocal(() => status = x ?? status),
              ),
              TextField(controller: vendor, style: ts, decoration: deco('Vendor')),
              TextField(controller: desc, style: ts, maxLines: 3, minLines: 1, decoration: deco('Description')),
              Row(children: [
                Expanded(
                  child: TextField(
                      controller: value, style: ts, decoration: deco('Value before GST', suffix: '₹'),
                      onChanged: (_) => setLocal(() {})),
                ),
                const SizedBox(width: 12),
                Expanded(child: TextField(controller: tax, style: ts, decoration: deco('GST amount', hint: '0 for SEZ'))),
              ]),
              if (category == 'manpower') ...[
                Row(children: [
                  Expanded(
                    child: TextField(
                        controller: days, style: ts, decoration: deco('Contracted man-days'),
                        onChanged: (_) => setLocal(() {})),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                        controller: opening, style: ts,
                        decoration: deco('Worked before the muster', hint: '0')),
                  ),
                ]),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                      perDay == null
                          ? 'Set the contracted days so the muster can count what is left.'
                          : 'Day rate ${inrFull(perDay)} — value ÷ days.',
                      style: GoogleFonts.spaceGrotesk(color: const Color(0xFF8A94B0), fontSize: 11)),
                ),
              ],
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: () => pickDate(true),
                    icon: const Icon(Icons.event, size: 15),
                    label: Text('In force from: ${fmt(validFrom)}', style: GoogleFonts.spaceGrotesk(fontSize: 12)),
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: () => pickDate(false),
                    icon: const Icon(Icons.event_busy, size: 15),
                    label: Text('Due: ${fmt(delivery)}', style: GoogleFonts.spaceGrotesk(fontSize: 12)),
                  ),
                ),
              ]),
              TextField(controller: issuedBy, style: ts, decoration: deco('Issued by', hint: 'GTCI or Goodyear SATL')),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(error!, style: GoogleFonts.spaceGrotesk(color: Colors.redAccent, fontSize: 12)),
                ),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx, false),
              child: Text('Cancel', style: GoogleFonts.spaceGrotesk(color: Colors.white54)),
            ),
            TextButton(
              onPressed: saving
                  ? null
                  : () async {
                      setLocal(() {
                        saving = true;
                        error = null;
                      });
                      try {
                        final rows = await SupabaseService.instance.client.from('po_trackers').update({
                          'vendor_name': vendor.text.trim(),
                          'description': desc.text.trim(),
                          'category': category,
                          'po_status': status,
                          'total_po_value': n(value) ?? 0,
                          'tax_amount': n(tax) ?? 0,
                          'manpower_days': category == 'manpower' ? n(days) : po['manpower_days'],
                          'manpower_days_opening':
                              category == 'manpower' ? (n(opening) ?? 0) : (po['manpower_days_opening'] ?? 0),
                          'valid_from': validFrom?.toIso8601String().split('T').first,
                          'delivery_date': delivery?.toIso8601String().split('T').first,
                          'issued_by': issuedBy.text.trim().isEmpty ? po['issued_by'] : issuedBy.text.trim(),
                        }).eq('po_number', number).select('po_number');
                        // Row security drops a blocked update without an
                        // error — no row back means nothing was changed.
                        if ((rows as List).isEmpty) {
                          setLocal(() {
                            saving = false;
                            error = 'Not saved — this account is not allowed to change POs.';
                          });
                          return;
                        }
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        setLocal(() {
                          saving = false;
                          error = 'Not saved: $e';
                        });
                      }
                    },
              child: Text('Save',
                  style: GoogleFonts.spaceGrotesk(color: AppTheme.primary, fontWeight: FontWeight.w800)),
            ),
          ],
        );
      }),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('PO $number updated', style: GoogleFonts.spaceGrotesk()),
        behavior: SnackBarBehavior.floating,
      ));
      await _loadData();
    }
  }

  Future<void> _showAddPoDialog() async {
    final formKey = GlobalKey<FormState>();
    // Controllers rather than onSaved, so attaching the PO document can fill
    // these in from what it reads.
    final poNumberCtrl = TextEditingController();
    final vendorCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final baseCtrl = TextEditingController();
    final taxCtrl = TextEditingController();
    DateTime deliveryDate = DateTime.now().add(const Duration(days: 30));

    // What the PO covers and where it stands. Without these a new PO lands as
    // uncategorised, and the track-versus-manpower split cannot be answered.
    var category = 'track_booking';
    var poStatus = 'active';
    PlatformFile? attachment;
    ParsedPo? parsedPo;

    double num0(TextEditingController c) =>
        double.tryParse(c.text.replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? 0;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
        return AlertDialog(
          // Scrolls rather than overflowing: a long list or a small laptop
          // screen otherwise pushes the buttons off the bottom, out of reach.
          scrollable: true,
          backgroundColor: const Color(0xFF0A1025),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppTheme.primary.withAlpha(50)),
          ),
          title: Text(
            'Add New PO',
            style: GoogleFonts.spaceGrotesk(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: category,
                    isExpanded: true,
                    dropdownColor: const Color(0xFF0A1025),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'What does this PO cover?',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white24)),
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'track_booking', child: Text('Track booking')),
                      DropdownMenuItem(
                          value: 'manpower', child: Text('Manpower')),
                      DropdownMenuItem(
                          value: 'workshop', child: Text('Workshop')),
                      DropdownMenuItem(
                          value: 'instrumentation',
                          child: Text('Instrumentation')),
                      DropdownMenuItem(value: 'other', child: Text('Other')),
                    ],
                    onChanged: (v) => setLocal(() => category = v ?? category),
                  ),
                  DropdownButtonFormField<String>(
                    value: poStatus,
                    isExpanded: true,
                    dropdownColor: const Color(0xFF0A1025),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Status',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white24)),
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'active', child: Text('Active — can be booked against')),
                      DropdownMenuItem(
                          value: 'upcoming', child: Text('Upcoming — not yet live')),
                      DropdownMenuItem(
                          value: 'used', child: Text('Used — fully consumed')),
                      DropdownMenuItem(
                          value: 'closed', child: Text('Closed')),
                    ],
                    onChanged: (v) => setLocal(() => poStatus = v ?? poStatus),
                  ),
                  TextFormField(
                    controller: poNumberCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'PO Number',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                    validator: (val) => val == null || val.isEmpty ? 'Required' : null,
                  ),
                  TextFormField(
                    controller: vendorCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Vendor Name',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                    validator: (val) => val == null || val.isEmpty ? 'Required' : null,
                  ),
                  TextFormField(
                    controller: descCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Description (e.g. Track Usage)',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                  ),
                  TextFormField(
                    controller: baseCtrl,
                    style: const TextStyle(color: Colors.white),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Base Value (₹)',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                  ),
                  TextFormField(
                    controller: taxCtrl,
                    style: const TextStyle(color: Colors.white),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Tax Amount (₹)',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // What the attached document gave us, so it is clear which
                  // figures were pulled and which still need typing.
                  if (parsedPo != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: (parsedPo!.foundAnything
                                ? const Color(0xFF4CAF50)
                                : const Color(0xFFFFB547))
                            .withAlpha(20),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                            color: (parsedPo!.foundAnything
                                    ? const Color(0xFF4CAF50)
                                    : const Color(0xFFFFB547))
                                .withAlpha(80)),
                      ),
                      child: Text(
                        parsedPo!.isUnreadable
                            ? 'This PO is a scan — no text to read, so the '
                                'fields above need filling in by hand.'
                            : parsedPo!.foundAnything
                                ? 'Read from the document — check the figures '
                                    'above before saving.'
                                : 'Document is readable but no PO fields were '
                                    'recognised; fill them in by hand.',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 10.5,
                          height: 1.45,
                          color: parsedPo!.foundAnything
                              ? const Color(0xFF4CAF50)
                              : const Color(0xFFFFB547),
                        ),
                      ),
                    ),
                  // The PO document itself, so the figures above can be
                  // checked against the paperwork they came from.
                  GestureDetector(
                    onTap: () async {
                      try {
                        final res = await FilePicker.platform.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg'],
                          withData: true,
                        );
                        if (res == null || res.files.isEmpty) return;
                        final f = res.files.first;

                        // Read what we can off the document, so the figures
                        // below are pulled rather than typed. Many POs on file
                        // are scans, so this often finds nothing — the fields
                        // stay editable either way.
                        ParsedPo? read;
                        if (f.bytes != null &&
                            f.name.toLowerCase().endsWith('.pdf')) {
                          read = PoParser.parse(f.bytes!);
                        }

                        setLocal(() {
                          attachment = f;
                          parsedPo = read;
                          if (read != null && read.foundAnything) {
                            if (read.poNumber != null) {
                              poNumberCtrl.text = read.poNumber!;
                            }
                            if (read.vendorName != null) {
                              vendorCtrl.text = read.vendorName!;
                            }
                            if (read.baseValue != null) {
                              baseCtrl.text = read.baseValue!.toStringAsFixed(2);
                            }
                            if (read.taxAmount != null) {
                              taxCtrl.text = read.taxAmount!.toStringAsFixed(2);
                            }
                            if (read.category != null) category = read.category!;
                            if (read.validUntil != null) {
                              deliveryDate = read.validUntil!;
                            }
                          }
                        });
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text('Could not read that file — $e'),
                            backgroundColor: AppTheme.error,
                          ));
                        }
                      }
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 11),
                      decoration: BoxDecoration(
                        color: AppTheme.primary.withAlpha(18),
                        borderRadius: BorderRadius.circular(10),
                        border:
                            Border.all(color: AppTheme.primary.withAlpha(80)),
                      ),
                      child: Row(children: [
                        Icon(
                            attachment == null
                                ? Icons.attach_file_rounded
                                : Icons.picture_as_pdf_rounded,
                            size: 15,
                            color: AppTheme.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            attachment?.name ?? 'Attach PO document (optional)',
                            style: GoogleFonts.spaceGrotesk(
                                color: AppTheme.primary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (attachment != null)
                          GestureDetector(
                            onTap: () => setLocal(() => attachment = null),
                            child: const Icon(Icons.close_rounded,
                                size: 14, color: Colors.white54),
                          ),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary),
              onPressed: () async {
                if (formKey.currentState?.validate() == true) {
                  final poNumber = poNumberCtrl.text.trim();
                  try {
                    final row = <String, dynamic>{
                      'po_number': poNumber,
                      'vendor_name': vendorCtrl.text.trim(),
                      'description': descCtrl.text.trim(),
                      'total_po_value': num0(baseCtrl),
                      'tax_amount': num0(taxCtrl),
                      'delivery_date': deliveryDate.toIso8601String().split('T')[0],
                      'category': category,
                      'po_status': poStatus,
                    };

                    // Upload the document first — if that fails the PO is not
                    // created, rather than landing without the paperwork it
                    // was meant to carry.
                    final file = attachment;
                    if (file?.bytes != null) {
                      row.addAll(await PoDocumentService.instance.upload(
                        poNumber: poNumber,
                        bytes: file!.bytes!,
                        fileName: file.name,
                      ));
                    }

                    await SupabaseService.instance.client
                        .from('po_trackers')
                        .insert(row);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text('PO $poNumber added'),
                        backgroundColor: AppTheme.success,
                      ));
                      _loadData();
                    }
                  } catch (e) {
                    // Surfaced rather than swallowed: a duplicate PO number or
                    // an RLS rejection otherwise looks like the button simply
                    // not working.
                    if (!mounted) return;
                    final msg = e.toString();
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                        msg.contains('duplicate key') ||
                                msg.contains('po_number_key')
                            ? 'PO $poNumber is already in the tracker'
                            : msg.contains('row-level security')
                                ? 'Your account cannot add POs — engineer '
                                    'access is required'
                                : 'Could not save — $msg',
                      ),
                      backgroundColor: AppTheme.error,
                      duration: const Duration(seconds: 6),
                    ));
                  }
                }
              },
              child: const Text('Save'),
            ),
          ],
        );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF050811),
      // Both actions live here permanently. An invoice is nearly always added
      // while looking at the PO it draws on, and sending the user to Settings
      // to record it invites it being put off.
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            heroTag: 'add_invoice',
            onPressed: _uploadingInvoice ? null : _addInvoice,
            backgroundColor: const Color(0xFF0A1025),
            foregroundColor: AppTheme.primary,
            elevation: 3,
            icon: _uploadingInvoice
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppTheme.primary))
                : const Icon(Icons.document_scanner_outlined, size: 17),
            label: Text('Add invoice',
                style: GoogleFonts.spaceGrotesk(
                    fontWeight: FontWeight.w700, fontSize: 12.5)),
          ),
          const SizedBox(height: 10),
          FloatingActionButton.extended(
            heroTag: 'add_po',
            onPressed: _showAddPoDialog,
            backgroundColor: AppTheme.primary,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.post_add_rounded, size: 18),
            label: Text('Add PO',
                style: GoogleFonts.spaceGrotesk(
                    fontWeight: FontWeight.w700, fontSize: 12.5)),
          ),
        ],
      ),
      body: Stack(
        children: [
          // Goodyear background
          Positioned.fill(
            child: Image.asset(
              'assets/images/GYRacing_DesktopTeamsWallpaper_5-1779284234231.png',
              fit: BoxFit.cover,
            ),
          ),
          Positioned.fill(
            child: Container(color: const Color(0xFF050811).withAlpha(215)),
          ),
          SafeArea(
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppTheme.primary),
              )
            : _error != null
            ? _buildError()
            : FadeTransition(
                opacity: _fadeAnim,
                child: RefreshIndicator(
                  onRefresh: _loadData,
                  color: AppTheme.primary,
                  backgroundColor: const Color(0xFF0A1025),
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildHeader(),
                              const SizedBox(height: 20),
                              if (_poList.isEmpty)
                                Center(
                                  child: Text(
                                      'No POs on file yet. Add one with Add PO.',
                                      style: GoogleFonts.spaceGrotesk(
                                          color: Colors.white54)),
                                ),
                              // The headline answer, what is left, once per
                              // group. The Balance Summary card that said it
                              // again lower down is folded in here.
                              if (_poList.isNotEmpty) _buildGroupSummary(),
                              const SizedBox(height: 16),
                              // Money nobody can attribute to a PO is not a
                              // detail -- it stays on screen, next to "left".
                              _buildUnattributedWarning(),
                              // Split by what a PO pays for, 13 Nov 2026.
                              // Manpower is contracted in days; track and
                              // workshop is a lumpsum billed on actuals. Side
                              // by side since 9 Dec 2026, under their tiles.
                              PoSectionsLayout(
                                left: _buildPoGroup(
                                  title: 'MANPOWER POs',
                                  subtitle: 'MOICARS · contracted in days at '
                                      'a day rate; the muster draws them',
                                  icon: Icons.groups_outlined,
                                  accent: kPoManpowerAccent,
                                  pos: _poList
                                      .where((p) => _groupOf(p) == 'manpower')
                                      .toList(),
                                ),
                                right: _buildPoGroup(
                                  title: 'TRACK & WORKSHOP POs',
                                  subtitle: 'NATRAX · track time, workshop and '
                                      'services, billed on actuals',
                                  icon: Icons.route_outlined,
                                  accent: kPoTrackAccent,
                                  pos: _poList
                                      .where((p) => _groupOf(p) == 'track')
                                      .toList(),
                                ),
                                below: _buildPoGroup(
                                  title: 'OTHER POs',
                                  subtitle: 'Not manpower or track',
                                  icon: Icons.inventory_2_outlined,
                                  accent: kPoMuted,
                                  pos: _poList
                                      .where((p) => _groupOf(p) == 'other')
                                      .toList(),
                                ),
                              ),
                              // Everything below answers a follow-up question,
                              // so it sits behind one disclosure instead of
                              // four permanent cards. Four stacked cards is
                              // what made this screen unreadable.
                              PoDisclosure(
                                label: _showAnalysis
                                    ? 'HIDE ANALYSIS'
                                    : 'ANALYSIS & RECONCILIATION',
                                hint: 'invoice check and spend for '
                                    '${ProjectManager.instance.activeProject} '
                                    'only, PO documents',
                                open: _showAnalysis,
                                onTap: () => setState(
                                    () => _showAnalysis = !_showAnalysis),
                              ),
                              if (_showAnalysis) ...[
                                const SizedBox(height: 8),
                                _buildReconciliationCard(),
                                const SizedBox(height: 16),
                                _buildProgressBar(),
                                const SizedBox(height: 16),
                                _buildSpendBreakdown(),
                                const SizedBox(height: 16),
                                _buildPoAttachmentsCard(),
                              ],
                              const SizedBox(height: 100),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ),  // SafeArea
        ],     // Stack children
      ),       // Stack
    );
  }

  Widget _buildError() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline, color: Colors.redAccent, size: 48),
          const SizedBox(height: 12),
          Text(
            'Could not load the POs',
            style: GoogleFonts.spaceGrotesk(
              color: Colors.white70,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _loadData,
            child: Text(
              'Retry',
              style: GoogleFonts.spaceGrotesk(color: AppTheme.primary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppTheme.primary.withAlpha(26),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.primary.withAlpha(77)),
          ),
          child: const Icon(
            Icons.receipt_long,
            color: AppTheme.primary,
            size: 20,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PO Tracker',
                style: GoogleFonts.spaceGrotesk(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              // POs are a shared pool, drawn by whichever programme is on
              // test — so the title does not name the active project.
              Text(
                'Purchase orders for every programme · what is left on each',
                style: GoogleFonts.spaceGrotesk(
                  color: const Color(0xFF6B7490),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        // Refreshing keeps the page as it is; only this button shows that
        // new figures are on the way.
        Tooltip(
          message: _refreshing ? 'Refreshing…' : 'Refresh',
          child: GestureDetector(
            onTap: _refreshing ? null : _loadData,
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: const Color(0xFF0A1025).withAlpha(180),
                borderRadius: BorderRadius.circular(10),
                border:
                    Border.all(color: const Color(0xFF849495).withAlpha(120)),
              ),
              child: _refreshing
                  ? const Padding(
                      padding: EdgeInsets.all(10),
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppTheme.primary),
                    )
                  : const Icon(
                      Icons.refresh,
                      color: Color(0xFF6B7490),
                      size: 18,
                    ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Grouping: manpower vs track & workshop ──────────────────────────────

  /// Which section a PO sits in. Workshop is billed on the NATRAX track PO
  /// (8242390552 is "Track & Workshop Booking"), so the two share a section.
  /// Shared with the Projects dashboard's PO budget (PoBudget.groupOf).
  static String _groupOf(Map<String, dynamic> po) => poGroupOf(po);

  ManpowerPosition? _manpowerFor(String po) {
    for (final p in _manpowerPositions) {
      if (p.poNumber == po) return p;
    }
    return null;
  }

  WorkshopPosition? _workshopFor(String po) {
    for (final p in _workshopPositions) {
      if (p.poNumber == po) return p;
    }
    return null;
  }

  /// Two tiles: what is left for manpower, and for track & workshop. They
  /// also carry what the Balance Summary card used to say (invoiced so far,
  /// how "left" is worked out), so that card is gone.
  Widget _buildGroupSummary() {
    final project = ProjectManager.instance.activeProject;
    final footnote = _hasInvoices
        ? 'Left = each open PO\'s value (with any GST on the PO) less the '
            'invoices raised against it, as billed. Used-up POs are not '
            'counted.'
        : 'No invoices recorded yet, so nothing has come off the POs. '
            'TrackLog\'s own costing for $project so far is '
            '${inrFull(_totalSpendInclGst)}, with no GST: NATRAX bill this SEZ '
            'unit without it.';
    return PoSummaryTiles(
      manpower: ManpowerSummary.build(
        pos: _poList,
        byPo: _byPo,
        positions: _manpowerPositions,
        nextPo: _nextManpowerPo,
      ),
      track: TrackSummary.build(
        pos: _poList,
        byPo: _byPo,
        workshop: _workshopPositions,
      ),
      budget: _budget,
      forecast: _forecast,
      budgetLoading: _budgetLoading,
      footnote: footnote,
    );
  }

  /// One section: its POs with money left first, then the used-up ones, one
  /// line each until clicked — their invoices are history and must stay
  /// findable, but they must not read as funding. Null when it has no POs.
  Widget? _buildPoGroup({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color accent,
    required List<Map<String, dynamic>> pos,
  }) {
    if (pos.isEmpty) return null;
    final split = splitOpenAndUsedUp(pos, _byPo);
    final left = split.open.fold<double>(
        0, (s, p) => s + poValueOf(p) - _invoicedAgainst(poNumberOf(p)));
    return PoSection(
      title: title,
      subtitle: '$subtitle · ${split.open.length} open, ${inrFull(left)} left',
      accent: accent,
      icon: icon,
      open: [for (final po in split.open) _buildPoCard(po)],
      usedUp: [
        for (final po in split.usedUp)
          _openUsedUp.contains(poNumberOf(po))
              ? _buildPoCard(po, usedUp: true)
              : PoUsedUpRow(
                  po: po,
                  invoiced: _invoicedAgainst(poNumberOf(po)),
                  invoiceCount: (_byPo[poNumberOf(po)] ?? const []).length,
                  onTap: () =>
                      setState(() => _openUsedUp.add(poNumberOf(po))),
                ),
      ],
    );
  }

  Widget _buildPoCard(Map<String, dynamic> po, {bool usedUp = false}) {
    final n = poNumberOf(po);
    final open = _expandedPos.contains(n);
    // Work done but not yet invoiced is only placed on a PO when there is
    // exactly one it could go to; with more, guessing would be wrong.
    final notBilled = _forecastPo == n && _notYetBilledInclGst > 0
        ? (
            months: _uninvoicedMonths.map((m) => monthShort(m.month)).join(', '),
            amount: _notYetBilledInclGst,
          )
        : null;
    return PoCard(
      key: ValueKey('po-card-$n'),
      po: po,
      invoices: _byPo[n] ?? const <NatraxInvoice>[],
      manpower: _groupOf(po) == 'manpower' ? _manpowerFor(n) : null,
      workshop: _groupOf(po) == 'track' ? _workshopFor(n) : null,
      isNextManpower: n == _nextManpowerPo,
      dim: usedUp,
      detailOpen: open,
      onToggleDetail: () =>
          setState(() => open ? _expandedPos.remove(n) : _expandedPos.add(n)),
      onEdit: () => _showEditPoDialog(po),
      onOpenDocument: () => _openPoDocument(po),
      onCollapse:
          usedUp ? () => setState(() => _openUsedUp.remove(n)) : null,
      notBilledYet: notBilled,
    );
  }

  Future<void> _openPoDocument(Map<String, dynamic> po) async {
    final path = po['storage_path'] as String? ?? '';
    if (path.isEmpty) return;
    final err = await PoDocumentService.instance.open(
      storagePath: path,
      fileName: po['file_name'] as String?,
    );
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  /// An invoice naming a PO that is not loaded means real spend the tracker
  /// cannot attribute. Silence here would understate what has been consumed.
  Widget _buildUnattributedWarning() {
    final orphans = _unattributedInvoices;
    if (orphans.isEmpty) return const SizedBox.shrink();

    final total = orphans.fold(0.0, (s, i) => s + i.totalAmount);
    final missingPos = orphans
        .map((i) => (i.poNumber ?? '').trim())
        .where((p) => p.isNotEmpty)
        .toSet();

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFFFB547).withAlpha(20),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFFFB547).withAlpha(90)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.link_off_rounded,
              color: Color(0xFFFFB547), size: 17),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      '${inrFull(total)} invoiced against a PO not in '
                      'the tracker',
                      style: GoogleFonts.spaceGrotesk(
                          color: const Color(0xFFFFB547),
                          fontSize: 12,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Text(
                      missingPos.isEmpty
                          ? '${orphans.length} invoice(s) name no PO at all.'
                          : 'Add PO ${missingPos.join(', ')} so this spend is '
                              'attributed and the balance is complete.',
                      style: GoogleFonts.spaceGrotesk(
                          color: const Color(0xFF8A94B0),
                          fontSize: 10.5,
                          height: 1.45)),
                ]),
          ),
        ]),
      ),
    );
  }

  // ─── Invoice reconciliation ────────────────────────────────────────────────

  /// Sets TrackLog's own month figures against the invoices NATRAX raised,
  /// so a gap between the two is visible rather than buried in "left".
  ///
  /// Scoped to the programme open now, unlike the rest of the page, and
  /// deliberately so: the month figures it checks (BillingBaseline) exist
  /// only for Mahindra EV PoC, the other programmes being costed straight
  /// from what is logged; and an invoice is filed under one programme
  /// though NATRAX bill several on one, so an every-programme version would
  /// set every invoice against EV's months. The card says so on screen
  /// (9 Dec 2026) — it used to mix the open programme's months with
  /// every programme's invoice total without saying which was which.
  Widget _buildReconciliationCard() {
    final project = ProjectManager.instance.activeProject;
    final months = BillingBaseline.forProject(project);
    final hasPlan = months.isNotEmpty;
    final invoicedByMonth = _invoicedByMonth;
    final anyMonthBilled = months.any((m) => invoicedByMonth.containsKey(m.month));
    final totals = _invoiceTotals;
    // Only invoiced months are compared — see [_invoicedMonthsVariance].
    final variance = _invoicedMonthsVariance;
    final matched = variance.abs() < 1.0;
    final (status, statusColour) = !hasPlan
        ? ('NO MONTH FIGURES', kPoMuted)
        : !anyMonthBilled
            ? ('NOT CHECKED YET', kPoMuted)
            : matched
                ? ('MATCHED', kPoGood)
                : ('DIFFERENCE', kPoWarn);
    final scopedTotal = _invoices.fold(0.0, (s, i) => s + i.totalAmount);
    final unbilledNames =
        _uninvoicedMonths.map((m) => monthShort(m.month)).join(', ');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: poPanelDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.fact_check_outlined, color: kPoMuted, size: 15),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Invoice check · $project',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(
                  color: Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: statusColour.withAlpha(25),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: statusColour.withAlpha(80)),
              ),
              child: Text(status,
                  style: GoogleFonts.spaceGrotesk(
                      color: statusColour,
                      fontSize: 9,
                      fontWeight: FontWeight.w800)),
            ),
          ]),
          const SizedBox(height: 6),
          // The scope, said where it applies.
          Text(
            'This card covers $project only, the programme open now. '
            'Everything above it covers every PO and every programme.',
            style: GoogleFonts.spaceGrotesk(
                color: kPoSoft, fontSize: 10.5, height: 1.45),
          ),
          const SizedBox(height: 12),

          if (hasPlan) ...[
            // Month by month, so invoiced and not-yet-billed never get
            // conflated.
            _monthCompareHeader(),
            ...months.map((m) => _monthCompareRow(m, invoicedByMonth[m.month])),
            const SizedBox(height: 4),
            Text(
              'A billed month carries 18% GST in TrackLog\'s figure, as those '
              'early invoices did. A month not billed yet carries none: '
              'NATRAX bill this SEZ unit without GST now.',
              style: GoogleFonts.spaceGrotesk(
                  color: kPoMuted, fontSize: 10, height: 1.45),
            ),
          ] else
            Text(
              'No month-by-month check for $project: it is costed straight '
              'from what is logged, so there is no fixed month figure to set '
              'an invoice against. Only Mahindra EV PoC has one.',
              style: GoogleFonts.spaceGrotesk(
                  color: kPoSoft, fontSize: 11, height: 1.5),
            ),

          const SizedBox(height: 12),
          const Divider(color: Color(0xFF2A3450), height: 1),
          const SizedBox(height: 10),

          if (!_hasInvoices) ...[
            Text(
              'No invoices recorded yet, so nothing has been checked against '
              'what NATRAX billed.',
              style: GoogleFonts.spaceGrotesk(
                  color: kPoSoft, fontSize: 11, height: 1.5),
            ),
            const SizedBox(height: 12),
            // Invoices are added on this page; this is the same action as
            // the Add invoice button at the bottom right.
            InkWell(
              onTap: _uploadingInvoice ? null : _addInvoice,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withAlpha(22),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.primary.withAlpha(90)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.document_scanner_outlined,
                        size: 14, color: AppTheme.primary),
                    const SizedBox(width: 7),
                    Text(
                      'Add invoice',
                      style: GoogleFonts.spaceGrotesk(
                        color: AppTheme.primary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ] else ...[
            if (hasPlan) ...[
              if (_notYetBilledInclGst > 0)
                _reconRow('Not billed yet ($unbilledNames), no GST',
                    _notYetBilledInclGst, kPoWarn),
              if (_extrasInclGst > 0)
                _reconRow('Costs no invoice carries, no GST', _extrasInclGst,
                    kPoSoft),
              if (anyMonthBilled) ...[
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: statusColour.withAlpha(18),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: statusColour.withAlpha(60)),
                  ),
                  child: Row(children: [
                    Icon(
                        matched
                            ? Icons.check_circle_outline
                            : Icons.report_problem_outlined,
                        color: statusColour,
                        size: 17),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            matched
                                ? 'The billed months match TrackLog\'s figures'
                                : variance > 0
                                    ? 'NATRAX billed ${inrFull(variance.abs())} more than TrackLog worked out for the billed months'
                                    : 'NATRAX billed ${inrFull(variance.abs())} less than TrackLog worked out for the billed months',
                            style: GoogleFonts.spaceGrotesk(
                              color: statusColour,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (!matched)
                            Text(
                              'What is left on each PO comes from the '
                              'invoices, not from TrackLog\'s figure.',
                              style: GoogleFonts.spaceGrotesk(
                                color: kPoSoft,
                                fontSize: 10,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ]),
                ),
              ],
              const SizedBox(height: 12),
            ],
            _reconRow(
              'Invoices filed under $project (${_invoices.length})',
              scopedTotal,
              AppTheme.primary,
              bold: true,
            ),
            const SizedBox(height: 4),
            ..._invoices.map(_reconInvoiceTile),
            const SizedBox(height: 4),
            // Kept for reference, and labelled for what it is: it is not
            // this programme's figure.
            _reconRow(
              'All invoices on file, every programme (${totals.count})',
              totals.total,
              kPoSoft,
            ),
          ],
        ],
      ),
    );
  }

  Widget _monthCompareHeader() {
    TextStyle s() => GoogleFonts.spaceGrotesk(
        color: const Color(0xFF4A5470),
        fontSize: 9,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        SizedBox(width: 52, child: Text('MONTH', style: s())),
        Expanded(
            child: Text('TRACKLOG', style: s(), textAlign: TextAlign.right)),
        const SizedBox(width: 10),
        Expanded(
            child: Text('INVOICED', style: s(), textAlign: TextAlign.right)),
        SizedBox(
            width: 96,
            child: Text('DIFFERENCE', style: s(), textAlign: TextAlign.right)),
      ]),
    );
  }

  /// One month's TrackLog figure against what was actually billed for it.
  /// A billed month is grossed up at the rate its invoice charged; a month
  /// not billed yet is nil-rated (it was grossed up at 18% until 9 Dec 2026).
  Widget _monthCompareRow(MonthBaseline m, double? invoiced) {
    final billed = invoiced != null;
    final computed = withGst(_monthExclGst(m), invoiced: billed);
    final diff = billed ? invoiced - computed : 0.0;
    final matched = diff.abs() < 1.0;
    final color = !billed
        ? kPoWarn
        : matched
            ? kPoGood
            : kPoWarn;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        SizedBox(
          width: 52,
          child: Text(monthShort(m.month),
              style: GoogleFonts.spaceGrotesk(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700)),
        ),
        Expanded(
          child: Text(inrFull(computed),
              textAlign: TextAlign.right,
              style: GoogleFonts.spaceGrotesk(
                  color: kPoSoft,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(billed ? inrFull(invoiced) : 'not billed',
              textAlign: TextAlign.right,
              style: GoogleFonts.spaceGrotesk(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700)),
        ),
        SizedBox(
          width: 96,
          child: Text(
              billed
                  ? (matched
                      ? '✓'
                      : '${diff > 0 ? '+' : '−'}${inrFull(diff.abs())}')
                  : '',
              textAlign: TextAlign.right,
              style: GoogleFonts.spaceGrotesk(
                  color: color, fontSize: 10, fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }

  Widget _reconRow(String label, double amount, Color color,
      {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.spaceGrotesk(
                color: bold ? color : const Color(0xFF8A94B0),
                fontSize: bold ? 12.5 : 11.5,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            inrFull(amount),
            style: GoogleFonts.spaceGrotesk(
              color: color,
              fontSize: bold ? 13.5 : 12,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _reconInvoiceTile(NatraxInvoice inv) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        onTap: inv.hasFile
            ? () async {
                final err = await openInvoice(inv);
                if (err != null && mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(err)));
                }
              }
            : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withAlpha(6),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withAlpha(15)),
          ),
          child: Row(children: [
            Icon(
                inv.hasFile
                    ? Icons.picture_as_pdf_rounded
                    : Icons.receipt_outlined,
                size: 15,
                color: AppTheme.primary.withAlpha(190)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Invoice ${inv.invoiceNumber}',
                    style: GoogleFonts.spaceGrotesk(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    [
                      if (inv.invoiceDate != null)
                        DateFormat('dd MMM yyyy').format(inv.invoiceDate!),
                      if ((inv.poNumber ?? '').isNotEmpty)
                        'PO ${inv.poNumber}',
                    ].join(' · '),
                    style: GoogleFonts.spaceGrotesk(
                        color: const Color(0xFF6B7490), fontSize: 9.5),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              inrFull(inv.totalAmount),
              style: GoogleFonts.spaceGrotesk(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (inv.hasFile) ...[
              const SizedBox(width: 6),
              Icon(Icons.remove_red_eye_outlined,
                  size: 13, color: AppTheme.primary.withAlpha(160)),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _buildProgressBar() {
    final pct = (_utilizationPercent * 100).toStringAsFixed(1);
    final barColor = _utilizationPercent > 0.9
        ? Colors.redAccent
        : _utilizationPercent > 0.7
        ? const Color(0xFFFFB74D)
        : AppTheme.primary;

    return Container(
          padding: const EdgeInsets.all(16),
          decoration: poPanelDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _hasInvoices
                        ? 'All open POs · invoiced so far'
                        : 'All open POs · TrackLog\'s costing so far',
                    style: GoogleFonts.spaceGrotesk(
                      color: const Color(0xFF6B7490),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.8,
                    ),
                  ),
                  Text(
                    '$pct% used',
                    style: GoogleFonts.spaceGrotesk(
                      color: barColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: _utilizationPercent,
                  backgroundColor: const Color(0xFF2A3450),
                  valueColor: AlwaysStoppedAnimation<Color>(barColor),
                  minHeight: 10,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '₹0',
                    style: GoogleFonts.spaceGrotesk(
                      color: const Color(0xFF4A5470),
                      fontSize: 10,
                    ),
                  ),
                  Text(
                    '${inrFull(_totalPoWithTax)}, the open POs\' value',
                    style: GoogleFonts.spaceGrotesk(
                      color: const Color(0xFF4A5470),
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ],
          ),
    );
  }

  /// What TrackLog has costed for the programme open now — like the invoice
  /// check, and unlike the rest of the page, which covers every programme.
  Widget _buildSpendBreakdown() {
    return Container(
          padding: const EdgeInsets.all(16),
          decoration: poPanelDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Spend · ${ProjectManager.instance.activeProject} only · '
                'before GST',
                style: GoogleFonts.spaceGrotesk(
                  color: Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 14),
              _buildBreakdownRow(
                icon: Icons.speed_outlined,
                label: 'Track Sessions',
                amount: _trackSessionsSpend,
                color: AppTheme.primary,
                subtitle: _costedSessions == _totalSessions
                    ? '$_totalSessions completed sessions'
                    : '$_totalSessions sessions · '
                        '${_totalSessions - _costedSessions} billed via monthly baseline',
              ),
              const SizedBox(height: 10),
              _buildBreakdownRow(
                icon: Icons.miscellaneous_services_outlined,
                label: 'Additional Services',
                amount: _additionalServicesSpend,
                color: const Color(0xFFFFB74D),
                subtitle: 'EV charging, labour, refreshments, etc.',
              ),
              const SizedBox(height: 10),
              _buildBreakdownRow(
                icon: Icons.warehouse_outlined,
                label: 'Workshop Rent',
                amount: _workshopSpend,
                color: const Color(0xFF9C88FF),
                subtitle: 'Monthly workshop booking (2 months)',
              ),
              const SizedBox(height: 10),
              _buildBreakdownRow(
                icon: Icons.directions_car_filled_outlined,
                label: 'Vehicle Validation Learning',
                amount: _vehicleValidationSpend,
                color: const Color(0xFF4FC3F7),
                subtitle: 'Learning and testing validation',
              ),
              const SizedBox(height: 10),
              _buildBreakdownRow(
                icon: Icons.precision_manufacturing_outlined,
                label: 'Instrumentation Parts',
                amount: _instrumentationSpend,
                color: const Color(0xFFFF8A65),
                subtitle: 'Materials and assets upkeeping',
              ),
              const SizedBox(height: 14),
              const Divider(color: Color(0xFF2A3450), height: 1),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Total Cumulative Spend',
                    style: GoogleFonts.spaceGrotesk(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    inrFull(_totalSpend),
                    style: GoogleFonts.spaceGrotesk(
                      color: const Color(0xFFFF6B6B),
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ],
          ),
    );
  }

  Widget _buildBreakdownRow({
    required IconData icon,
    required String label,
    required double amount,
    required Color color,
    required String subtitle,
  }) {
    final pct = _totalSpend > 0 ? (amount / _totalSpend * 100) : 0.0;
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color.withAlpha(26),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: color, size: 18),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: GoogleFonts.spaceGrotesk(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                subtitle,
                style: GoogleFonts.spaceGrotesk(
                  color: const Color(0xFF6B7490),
                  fontSize: 10,
                  fontWeight: FontWeight.w400,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              inrFull(amount),
              style: GoogleFonts.spaceGrotesk(
                color: color,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '${pct.toStringAsFixed(1)}%',
              style: GoogleFonts.spaceGrotesk(
                color: const Color(0xFF6B7490),
                fontSize: 10,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ],
    );
  }


  Future<void> _pickAttachmentFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );

      if (result != null && result.files.isNotEmpty) {
        final file = result.files.first;
        await _showAttachmentDetailsDialog(file);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to pick file: $e')),
        );
      }
    }
  }

  Future<void> _showAttachmentDetailsDialog(PlatformFile file) async {
    final formKey = GlobalKey<FormState>();
    final labelCtrl = TextEditingController(text: file.name);
    final descCtrl = TextEditingController(text: 'Custom Uploaded PDF');
    final amountCtrl = TextEditingController(text: '₹1,50,000');
    final poNumCtrl = TextEditingController(text: 'GY-PO-${DateTime.now().year}-${100 + _customAttachments.length}');
    String selectedStatus = 'Active';

    await showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          // Scrolls rather than overflowing: a long list or a small laptop
          // screen otherwise pushes the buttons off the bottom, out of reach.
          scrollable: true,
          backgroundColor: const Color(0xFF0A1025),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppTheme.primary.withAlpha(50)),
          ),
          title: Text(
            'Enter PDF Attachment Details',
            style: GoogleFonts.spaceGrotesk(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: labelCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Document Name / Label',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                    validator: (val) => val == null || val.isEmpty ? 'Required' : null,
                  ),
                  TextFormField(
                    controller: poNumCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'PO / Invoice Number',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                  ),
                  TextFormField(
                    controller: descCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Description',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                  ),
                  TextFormField(
                    controller: amountCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Amount / Value (₹)',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: selectedStatus,
                    dropdownColor: const Color(0xFF0A1025),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Status',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    ),
                    items: ['Active', 'Paid', 'Pending', 'Used'].map((st) {
                      return DropdownMenuItem(value: st, child: Text(st));
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) selectedStatus = val;
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary),
              onPressed: () {
                if (formKey.currentState?.validate() == true) {
                  Color sColor = const Color(0xFF94A3B8);
                  if (selectedStatus == 'Paid' || selectedStatus == 'Used') {
                    sColor = const Color(0xFF4CAF50);
                  } else if (selectedStatus == 'Upcoming' || selectedStatus == 'Pending') {
                    sColor = const Color(0xFFFFB547);
                  } else if (selectedStatus == 'Active') {
                    sColor = const Color(0xFF4A9EFF);
                  }

                  String baseAmount = amountCtrl.text.trim();
                  if (!baseAmount.startsWith('₹')) baseAmount = '₹$baseAmount';

                  final newAttachment = _PoAttachment(
                    label: labelCtrl.text.trim(),
                    subtitle: descCtrl.text.trim(),
                    amount: baseAmount,
                    status: selectedStatus,
                    statusColor: sColor,
                    assetPath: file.name,
                    icon: Icons.upload_file_rounded,
                    color: AppTheme.primary,
                    vendorName: 'Custom Uploaded Vendor',
                    poNumber: poNumCtrl.text.trim(),
                    description: descCtrl.text.trim(),
                    date: DateFormat('dd MMM yyyy').format(DateTime.now()),
                    isCustom: true,
                  );

                  setState(() {
                    _customAttachments.add(newAttachment);
                  });

                  Navigator.of(ctx).pop();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Attachment "${labelCtrl.text}" added successfully.')),
                  );
                }
              },
              child: const Text('Attach'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openPdfDocument(BuildContext context, _PoAttachment attachment) async {
    // Show loading snackbar
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const SizedBox(
              width: 16, height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            ),
            const SizedBox(width: 12),
            Text('Opening ${attachment.label}...'),
          ],
        ),
        duration: const Duration(seconds: 3),
        backgroundColor: const Color(0xFF0A1025),
      ),
    );

    try {
      String filePath;

      if (attachment.isCustom && attachment.filePath != null) {
        // Custom uploaded PDF — use device path directly
        filePath = attachment.filePath!;
      } else {
        // Bundled asset PDF — extract to cache and open
        final byteData = await rootBundle.load(attachment.assetPath);
        final cacheDir = await getTemporaryDirectory();
        final fileName = attachment.assetPath.split('/').last;
        final tempFile = File('${cacheDir.path}/$fileName');
        await tempFile.writeAsBytes(
          byteData.buffer.asUint8List(byteData.offsetInBytes, byteData.lengthInBytes),
        );
        filePath = tempFile.path;
      }

      final result = await OpenFile.open(filePath);

      if (result.type != ResultType.done && context.mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not open PDF: ${result.message}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error opening document: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Widget _buildPoAttachmentsCard() {
    final staticAttachments = [
      _PoAttachment(
        label: 'PO # 8242348442',
        subtitle: 'Track Usage — Used PO',
        amount: '₹17,99,712',
        status: 'Used',
        statusColor: const Color(0xFF4CAF50),
        assetPath: 'assets/documents/PO_8242348442_Track_Usage.pdf',
        icon: Icons.receipt_long_rounded,
        color: AppTheme.primary,
      ),
      _PoAttachment(
        label: 'PO # 8242390552',
        subtitle: 'Track Usage — Upcoming PO',
        amount: 'Pending',
        status: 'Upcoming',
        statusColor: const Color(0xFFFFB547),
        assetPath: 'assets/documents/PO_8242390552_Upcoming.pdf',
        icon: Icons.pending_actions_rounded,
        color: const Color(0xFFFFB547),
      ),
      _PoAttachment(
        label: 'Manpower PO',
        subtitle: 'NATRAX Lab / Workshop Manpower',
        amount: 'See document',
        status: 'Active',
        statusColor: const Color(0xFF4A9EFF),
        assetPath: 'assets/documents/used_po.pdf',
        icon: Icons.engineering_rounded,
        color: const Color(0xFF4A9EFF),
      ),
      _PoAttachment(
        label: 'March 2026 Invoice',
        subtitle: 'GOODYEAR SOUTH ASIA TYRES PVT LTD',
        amount: '₹2,28,453.90',
        status: 'Paid',
        statusColor: const Color(0xFF4CAF50),
        assetPath: 'assets/documents/NATRAX_March_2026_Invoice.pdf',
        icon: Icons.description_rounded,
        color: const Color(0xFF94A3B8),
      ),
    ];

    final allAttachments = [...staticAttachments, ..._customAttachments];

    return Container(
          padding: const EdgeInsets.all(16),
          decoration: poPanelDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.attach_file_rounded, color: Color(0xFF6B7490), size: 16),
                  const SizedBox(width: 8),
                  Text(
                    'PO Documents & Attachments',
                    style: GoogleFonts.spaceGrotesk(
                      color: const Color(0xFF6B7490),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: _pickAttachmentFile,
                    child: Row(
                      children: [
                        const Icon(Icons.add_circle_outline_rounded, color: AppTheme.primary, size: 14),
                        const SizedBox(width: 4),
                        Text(
                          'Attach PDF',
                          style: GoogleFonts.spaceGrotesk(
                            color: AppTheme.primary,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ...allAttachments.map((a) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GestureDetector(
                  onTap: () => _openPdfDocument(context, a),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: a.color.withAlpha(12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: a.color.withAlpha(50)),
                    ),
                    child: Row(children: [
                      Container(
                        width: 38, height: 38,
                        decoration: BoxDecoration(
                          color: a.color.withAlpha(25),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(a.icon, color: a.color, size: 18),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(a.label,
                            style: GoogleFonts.spaceGrotesk(
                                color: Colors.white, fontSize: 13,
                                fontWeight: FontWeight.w700)),
                        Text(a.subtitle,
                            style: GoogleFonts.spaceGrotesk(
                                color: const Color(0xFF6B7490), fontSize: 10)),
                      ])),
                      Column(crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: a.statusColor.withAlpha(25),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                                color: a.statusColor.withAlpha(70)),
                          ),
                          child: Text(a.status,
                              style: GoogleFonts.spaceGrotesk(
                                  color: a.statusColor,
                                  fontSize: 9, fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(height: 4),
                        Text(a.amount,
                            style: GoogleFonts.spaceGrotesk(
                                color: a.color, fontSize: 11,
                                fontWeight: FontWeight.w700)),
                      ]),
                      const SizedBox(width: 8),
                      Icon(Icons.remove_red_eye_outlined,
                          color: a.color.withAlpha(150), size: 14),
                    ]),
                  ),
                ),
              )),
            ],
          ),
    );
  }
}

class _PoAttachment {
  final String label;
  final String subtitle;
  final String amount;
  final String status;
  final Color statusColor;
  final String assetPath;  // asset path OR display label
  final IconData icon;
  final Color color;
  final bool isCustom;
  final String? filePath;  // actual device file path for custom uploads
  final String? vendorName;
  final String? poNumber;
  final String? description;
  final String? date;

  const _PoAttachment({
    required this.label,
    required this.subtitle,
    required this.amount,
    required this.status,
    required this.statusColor,
    required this.assetPath,
    required this.icon,
    required this.color,
    this.isCustom = false,
    this.filePath,
    this.vendorName,
    this.poNumber,
    this.description,
    this.date,
  });
}
