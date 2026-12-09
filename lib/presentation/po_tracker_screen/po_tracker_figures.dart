// The PO Tracker's arithmetic and wording, kept out of the widget so it can
// be tested without a database (9 Dec 2026). The screen loads rows and draws;
// everything that decides a figure or a sentence about one lives here.
//
// The NATRAX budget, run-out date and next PO are NOT worked out here: they
// come from PoBudgetLoader / PoBudget / PoForecast, the same calls the
// Projects page makes, so the two pages cannot disagree. This file only
// words them.

import 'package:intl/intl.dart';

import '../../services/billing_baseline.dart';
import '../../services/dashboard_insights.dart' show PoBudget, PoForecast;
import '../../services/invoice_service.dart' show NatraxInvoice;
import '../../services/muster_service.dart'
    show ManpowerPosition, WorkshopPosition;
import '../session_history_screen/dashboard_panels.dart'
    show inrFull, monthName, monthRunsText;

// ─── One PO ──────────────────────────────────────────────────────────────────

String poNumberOf(Map<String, dynamic> po) =>
    (po['po_number'] as String? ?? '').trim();

/// The PO's value with any tax on it.
double poValueOf(Map<String, dynamic> po) =>
    ((po['total_po_value'] as num?)?.toDouble() ?? 0) +
    ((po['tax_amount'] as num?)?.toDouble() ?? 0);

/// 'manpower', 'track' or 'other' — the Projects page's rule.
String poGroupOf(Map<String, dynamic> po) =>
    PoBudget.groupOf(po['category'] as String?);

/// Marked used or closed, whatever its numbers say — the Projects page's rule.
bool poIsClosed(Map<String, dynamic> po) =>
    PoBudget.isClosedStatus(po['po_status'] as String?);

/// Every invoice, by the PO it names. Invoices naming no PO are left out.
Map<String, List<NatraxInvoice>> invoicesByPo(Iterable<NatraxInvoice> all) {
  final map = <String, List<NatraxInvoice>>{};
  for (final inv in all) {
    final po = (inv.poNumber ?? '').trim();
    if (po.isEmpty) continue;
    map.putIfAbsent(po, () => []).add(inv);
  }
  return map;
}

/// What the invoices naming [po] add up to, as billed (tax and all).
double invoicedOn(Map<String, List<NatraxInvoice>> byPo, String po) =>
    (byPo[po] ?? const <NatraxInvoice>[])
        .fold(0.0, (s, i) => s + i.totalAmount);

/// Used up: marked so, or a recorded value with ₹1 or less left on it (the
/// tax on several invoices rarely sums to the PO's to the paisa). A PO with
/// no value recorded is unknown, not used up. The Projects page's PoBudget
/// applies the same test.
bool poIsSpent(Map<String, dynamic> po, double invoiced) {
  if (poIsClosed(po)) return true;
  final value = poValueOf(po);
  if (value <= 0) return false;
  return value - invoiced <= 1;
}

/// Open POs first (least left first, so the one about to run out leads),
/// then the used-up ones in their original order.
({List<Map<String, dynamic>> open, List<Map<String, dynamic>> usedUp})
    splitOpenAndUsedUp(List<Map<String, dynamic>> pos,
        Map<String, List<NatraxInvoice>> byPo) {
  double left(Map<String, dynamic> p) =>
      poValueOf(p) - invoicedOn(byPo, poNumberOf(p));
  final open = pos
      .where((p) => !poIsSpent(p, invoicedOn(byPo, poNumberOf(p))))
      .toList()
    ..sort((a, b) => left(a).compareTo(left(b)));
  final usedUp =
      pos.where((p) => poIsSpent(p, invoicedOn(byPo, poNumberOf(p)))).toList();
  return (open: open, usedUp: usedUp);
}

// ─── GST ─────────────────────────────────────────────────────────────────────

/// The GST to put on a TrackLog figure before setting it beside an invoice.
///
/// The billing rule's one test: has an invoice already been raised for it?
/// If yes, the rate that invoice charged — [BillingBaseline.gstRate], 18%,
/// which the early invoices (March, April 2026) genuinely carried. If no, it
/// is still to be billed, and NATRAX bill this SEZ unit under LUT without
/// GST: [BillingBaseline.currentGstRate], nil.
double gstRateFor({required bool invoiced}) =>
    invoiced ? BillingBaseline.gstRate : BillingBaseline.currentGstRate;

/// [exclGst] at the rate [gstRateFor] picks.
double withGst(double exclGst, {required bool invoiced}) =>
    exclGst * (1 + gstRateFor(invoiced: invoiced));

/// Work in months no invoice covers yet: still to be billed, so nil-rated.
/// (Until 9 Dec 2026 this was grossed up at the 18% history rate.)
double notYetBilledTotal(Iterable<double> exclGstPerMonth) =>
    exclGstPerMonth.fold(0.0, (s, m) => s + withGst(m, invoiced: false));

/// Costs carried against [project] that no invoice covers: nil-rated for the
/// same reason. (Until 9 Dec 2026 grossed up at 18%: ₹5,10,372 for Mahindra
/// EV PoC instead of ₹4,32,519.)
double carriedExtrasTotal(String project) =>
    withGst(BillingBaseline.extrasTotal(project), invoiced: false);

/// NATRAX's bills less TrackLog's figure, over the months that HAVE an
/// invoice — the one like-for-like comparison. Each month is grossed up at
/// the history rate, because those invoices charged it.
double invoicedMonthsVariance({
  required Iterable<MonthBaseline> months,
  required Map<String, double> invoicedByMonth,
  required double Function(MonthBaseline m) exclGstOf,
}) {
  var variance = 0.0;
  for (final m in months) {
    final billed = invoicedByMonth[m.month];
    if (billed == null) continue;
    variance += billed - withGst(exclGstOf(m), invoiced: true);
  }
  return variance;
}

// ─── The two tiles ───────────────────────────────────────────────────────────

/// What the MANPOWER tile says.
class ManpowerSummary {
  /// Manpower POs not used up.
  final int openCount;

  /// Money left on them: value less invoices.
  final double moneyLeft;

  /// Invoiced so far on every manpower PO, used-up ones included.
  final double invoiced;

  /// Days left on the open POs whose days are recorded; null when none are.
  final double? daysLeft;

  /// Days worked on the open POs that MOICARS have not billed yet.
  final double daysUnbilled;

  /// The PO the next muster day books against.
  final String? nextPo;

  const ManpowerSummary({
    required this.openCount,
    required this.moneyLeft,
    required this.invoiced,
    required this.daysLeft,
    required this.daysUnbilled,
    required this.nextPo,
  });

  static ManpowerSummary build({
    required List<Map<String, dynamic>> pos,
    required Map<String, List<NatraxInvoice>> byPo,
    required List<ManpowerPosition> positions,
    String? nextPo,
  }) {
    final man = pos.where((p) => poGroupOf(p) == 'manpower').toList();
    final open = man
        .where((p) => !poIsSpent(p, invoicedOn(byPo, poNumberOf(p))))
        .toList();
    double? daysLeft;
    var daysUnbilled = 0.0;
    for (final p in open) {
      for (final m in positions) {
        if (m.poNumber != poNumberOf(p) || !m.isComplete) continue;
        daysLeft = (daysLeft ?? 0) + (m.daysLeft < 0 ? 0 : m.daysLeft);
        daysUnbilled += m.daysUnbilled;
      }
    }
    return ManpowerSummary(
      openCount: open.length,
      moneyLeft: open.fold(
          0.0, (s, p) => s + poValueOf(p) - invoicedOn(byPo, poNumberOf(p))),
      invoiced: man.fold(0.0, (s, p) => s + invoicedOn(byPo, poNumberOf(p))),
      daysLeft: daysLeft,
      daysUnbilled: daysUnbilled,
      nextPo: nextPo,
    );
  }
}

/// What the TRACK & WORKSHOP tile says from the tracker's own rows. The
/// logged-not-billed, run-out and next-PO lines come from [PoBudget].
class TrackSummary {
  final int openCount;
  final double moneyLeft;

  /// Invoiced so far on every track & workshop PO, used-up ones included.
  final double invoiced;

  /// Workshop days in the muster, on any track PO.
  final int workshopDays;

  const TrackSummary({
    required this.openCount,
    required this.moneyLeft,
    required this.invoiced,
    required this.workshopDays,
  });

  static TrackSummary build({
    required List<Map<String, dynamic>> pos,
    required Map<String, List<NatraxInvoice>> byPo,
    required List<WorkshopPosition> workshop,
  }) {
    final track = pos.where((p) => poGroupOf(p) == 'track').toList();
    final open = track
        .where((p) => !poIsSpent(p, invoicedOn(byPo, poNumberOf(p))))
        .toList();
    return TrackSummary(
      openCount: open.length,
      moneyLeft: open.fold(
          0.0, (s, p) => s + poValueOf(p) - invoicedOn(byPo, poNumberOf(p))),
      invoiced: track.fold(0.0, (s, p) => s + invoicedOn(byPo, poNumberOf(p))),
      workshopDays: workshop.fold(0, (s, w) => s + w.daysRecorded),
    );
  }
}

// ─── Words ───────────────────────────────────────────────────────────────────

/// '1 PO', '3 POs'.
String poCount(int n) => '$n PO${n == 1 ? '' : 's'}';

/// '1 day', '3 days'.
String dayCount(num n) =>
    '${n.toStringAsFixed(0)} day${n.round() == 1 ? '' : 's'}';

/// 'Mar' for '2026-03'; the key itself if it is not one.
String monthShort(String yyyyMm) {
  final p = yyyyMm.split('-');
  if (p.length < 2) return yyyyMm;
  final y = int.tryParse(p[0]), m = int.tryParse(p[1]);
  if (y == null || m == null) return yyyyMm;
  return DateFormat('MMM').format(DateTime(y, m));
}

/// 'early May 2027', 'mid May 2027', 'late May 2027' — a run-out date is an
/// estimate, so it is said no closer than a third of a month.
String roughDate(DateTime d) {
  final part = d.day <= 10 ? 'early' : (d.day <= 20 ? 'mid' : 'late');
  return '$part ${DateFormat('MMM yyyy').format(d)}';
}

/// The workshop line on a track PO, labelled as the billing rule requires.
String workshopAccruedLine(WorkshopPosition w) =>
    'Workshop: ${dayCount(w.daysRecorded)} in the muster · '
    '${inrFull(w.accruedExclGst)} accrued at ${inrFull(w.ratePerDay)} a day, '
    'worst case';

/// The TRACK & WORKSHOP tile's lines from the shared budget, in order.
class TrackBudgetWords {
  /// 'Nov–Dec 2026', or 'nothing invoiced yet'; null when nothing is logged
  /// and unbilled.
  final String? unbilledWhen;

  /// The worst-case workshop inside the unbilled figure, or null.
  final String? workshopNote;

  /// 'Free once that is billed' / 'Short once that is billed'.
  final String freeLabel;

  /// When the money runs out at today's rate, in a sentence.
  final String runOut;

  /// The run-out sentence is a warning (short, or under two months left).
  final bool runOutIsWarning;

  const TrackBudgetWords._({
    required this.unbilledWhen,
    required this.workshopNote,
    required this.freeLabel,
    required this.runOut,
    required this.runOutIsWarning,
  });

  factory TrackBudgetWords.of(PoBudget b) {
    final burnSpan =
        '${monthName(b.burnMonths.first)}–${monthName(b.burnMonths.last)}';
    String runOut;
    var warn = false;
    if (b.isShort) {
      runOut = 'Logged work is already ${inrFull(-b.free)} more than is left. '
          'A new PO may be needed before it is billed.';
      warn = true;
    } else if (b.runsOutAround == null) {
      runOut = 'No NATRAX spend in $burnSpan, so no run-out date yet.';
    } else {
      runOut = 'Runs out about ${roughDate(b.runsOutAround!)}, at '
          '${inrFull(b.burnPerMonth)} a month ($burnSpan average).';
      warn = (b.monthsLeft ?? 99) < 2;
    }
    return TrackBudgetWords._(
      unbilledWhen: b.unbilled == 0
          ? null
          : b.lastBilledMonth == null
              ? 'nothing invoiced yet'
              : monthRunsText(b.unbilledMonths),
      workshopNote: b.unbilledWorkshop > 0
          ? 'incl. ${inrFull(b.unbilledWorkshop)} workshop at ₹5,000 a day: '
              'accrued, worst case'
          : null,
      freeLabel: b.isShort ? 'Short once that is billed' : 'Free once that is billed',
      runOut: runOut,
      runOutIsWarning: warn,
    );
  }
}

/// The NEXT PO lines, from the shared forecast.
class NextPoWords {
  /// '₹55,00,000', or null when no PO is needed.
  final String? ask;

  /// 'raise by about 5 May 2027 (3 weeks before it runs out)', 'raise it
  /// now', or the no-PO-needed sentence.
  final String when;

  /// What the ask is made of, in one line.
  final String basis;

  const NextPoWords._(
      {required this.ask, required this.when, required this.basis});

  factory NextPoWords.of(PoForecast f, PoBudget b) {
    if (!f.isNeeded) {
      return NextPoWords._(
        ask: null,
        when: 'No new PO needed within ${f.planningMonths} months on these '
            'figures.',
        basis: '${f.planningMonths} months of running work'
            '${f.upcoming.isEmpty ? '' : ' and ${_vehicles(f.upcoming)} still to come'}'
            ' fit in what is free.',
      );
    }
    final d = DateFormat('d MMM yyyy');
    final when = f.raiseBy == null
        ? 'to raise'
        : !f.raiseBy!.isAfter(b.asOf)
            ? 'raise it now'
            : 'raise by about ${d.format(f.raiseBy!)}'
                '${b.runsOutAround == null ? '' : ' (${_weeks(f.leadDays)} before it runs out)'}';
    return NextPoWords._(
      ask: inrFull(f.ask),
      when: when,
      basis: '${f.planningMonths} months of running work'
          '${f.upcoming.isEmpty ? '' : ' + ${_vehicles(f.upcoming)} still to come'}'
          ', less what is free. Copy has the working.',
    );
  }

  static String _weeks(int days) {
    final w = days ~/ 7;
    return '$w week${w == 1 ? '' : 's'}';
  }

  /// '1 vehicle (Hyundai Bayon)', '2 vehicles (Hyundai Bayon, Tata Sierra EV)'.
  static String _vehicles(List<String> names) =>
      '${names.length} vehicle${names.length == 1 ? '' : 's'} '
      '(${names.join(', ')})';
}
