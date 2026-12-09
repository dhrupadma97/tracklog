/// The three things the Projects dashboard adds on top of the cards
/// (8 Dec 2026): a spend trend per programme, a programme timeline, and the
/// NATRAX PO budget with a run-out estimate.
///
/// Everything here is pure: rows in, figures out, no database. The screen
/// loads the rows and draws the figures; the tests feed rows directly. Money
/// comes from [SpendBreakdown], never recomputed here, so a card's trend and
/// its total are one calculation.
library;

import 'muster_service.dart' show ManpowerPosition;
import 'project_catalog.dart';

// ─── Months ──────────────────────────────────────────────────────────────────

/// 'YYYY-MM' for [d].
String monthKeyOf(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}';

/// The first day of the month a 'YYYY-MM' key names.
DateTime monthStartOf(String key) =>
    DateTime(int.parse(key.substring(0, 4)), int.parse(key.substring(5, 7)));

/// [key] moved by [n] months. DateTime rolls month 13 into January.
String addMonths(String key, int n) {
  final d = monthStartOf(key);
  return monthKeyOf(DateTime(d.year, d.month + n));
}

// ─── Spend trend ─────────────────────────────────────────────────────────────

/// Six months of one programme's spend, and the one comparison worth
/// printing beside it.
///
/// For a live programme the window ends at the current month, which is only
/// part-way through. Its figure is shown as "so far" and kept out of the
/// comparison: the caption compares the last two COMPLETE months, because
/// eight days of December against all of November always reads as a
/// collapse.
///
/// A closed programme's window ends at its last month of real spend: the
/// last month carrying at least [materialShare] of its busiest month. A
/// stray entry months after the work stopped (Mahindra EV has ₹1,150 lines
/// in Sep and Oct 2026 and four man-days in Nov, against ₹11 lakh in April)
/// would otherwise drag the window away from when the programme ran. Its
/// caption is the peak month, with no comparison.
class SpendTrend {
  static const materialShare = 0.05;

  /// 'YYYY-MM', oldest first.
  final List<String> months;
  final List<double> values;
  final bool live;

  /// The month the caption leads with (a live programme's last complete
  /// month, a closed one's busiest), and the month it is compared to. A
  /// closed programme has no comparison: [compareMonth] is ''.
  final String headlineMonth;
  final String compareMonth;

  const SpendTrend._({
    required this.months,
    required this.values,
    required this.live,
    required this.headlineMonth,
    required this.compareMonth,
  });

  static SpendTrend of(
    Map<String, double> byMonth, {
    required DateTime now,
    required bool live,
    int length = 6,
  }) {
    final current = monthKeyOf(now);
    var end = current;
    if (!live) {
      final spent = byMonth.entries
          .where((e) => e.value > 0 && e.key.compareTo(current) <= 0)
          .toList();
      if (spent.isNotEmpty) {
        final peak = spent.fold<double>(0, (s, e) => e.value > s ? e.value : s);
        final material = spent
            .where((e) => e.value >= peak * materialShare)
            .map((e) => e.key)
            .toList()
          ..sort();
        end = material.last;
      }
    }
    final months = [for (var i = length - 1; i >= 0; i--) addMonths(end, -i)];
    final values = [for (final m in months) byMonth[m] ?? 0.0];
    var headline = live ? addMonths(end, -1) : end;
    if (!live) {
      // The busiest month in the window.
      var best = -1.0;
      for (var i = 0; i < months.length; i++) {
        if (values[i] > best) {
          best = values[i];
          headline = months[i];
        }
      }
    }
    return SpendTrend._(
      months: months,
      values: values,
      live: live,
      headlineMonth: headline,
      compareMonth: live ? addMonths(end, -2) : '',
    );
  }

  double _at(String m) {
    final i = months.indexOf(m);
    return i < 0 ? 0 : values[i];
  }

  double get headline => _at(headlineMonth);
  double get compare => _at(compareMonth);

  /// The current month's spend so far. Live programmes only.
  double get soFar => live ? values.last : 0;

  /// Change from [compareMonth] to [headlineMonth], as a fraction. Null when
  /// there is nothing to compare against: a rise from zero has no percentage.
  double? get change =>
      !live || compare == 0 ? null : (headline - compare) / compare;

  bool get isEmpty => values.every((v) => v == 0);
}

// ─── Programme timeline ──────────────────────────────────────────────────────

// ─── Idle ────────────────────────────────────────────────────────────────────

/// An Active programme with no session for longer than this is idle (the
/// owner, 9 Dec 2026: "if any of the vehicle is not run more than 3 weeks
/// consider that is idle and change the priority sequence").
const int kIdleAfterDays = 21;

/// Whole days from [last]'s date to [now]'s date.
int daysSince(DateTime last, DateTime now) =>
    DateTime(now.year, now.month, now.day)
        .difference(DateTime(last.year, last.month, last.day))
        .inDays;

/// Idle: marked Active, has run, and not for more than [kIdleAfterDays]. A
/// programme with no session yet is not idle, it has not started; paused,
/// upcoming and closed ones already say what they are.
bool isIdleProgramme(ProgrammeStatus status, DateTime? lastSession, DateTime now) =>
    status == ProgrammeStatus.active &&
    lastSession != null &&
    daysSince(lastSession, now) > kIdleAfterDays;

/// One programme as the timeline needs it.
class TimelineProgramme {
  final String key;
  final String name;
  final ProgrammeStatus status;
  final DateTime? completedOn;

  const TimelineProgramme({
    required this.key,
    required this.name,
    required this.status,
    this.completedOn,
  });
}

class TimelineRow {
  final String key;
  final String name;
  final ProgrammeStatus status;

  /// The first and last day with a billable track session. Null for a
  /// programme that has not started.
  final DateTime? firstSession;
  final DateTime? lastSession;

  /// Where the solid bar ends: today for a running programme, the last
  /// session (or the recorded completion date, if later) for a closed one.
  final DateTime? barEnd;

  /// Billable sessions per 'YYYY-MM'. Counted exactly as the SESSIONS figure
  /// on each Projects card counts them (every completed or warning entry,
  /// service-only MISC days included), so the timeline and the card never
  /// show two different numbers for one programme.
  final Map<String, int> sessionsByMonth;

  /// The first and last session day in each of those months, so a month's
  /// block covers the days that were worked rather than the whole month: a
  /// single entry on the 30th is a sliver, not thirty days of activity.
  final Map<String, ({DateTime first, DateTime last})> daysByMonth;

  /// Active but not run for more than [kIdleAfterDays]: drawn as stopped at
  /// its last session, not running on to today.
  final bool idle;

  const TimelineRow({
    required this.key,
    required this.name,
    required this.status,
    required this.firstSession,
    required this.lastSession,
    required this.barEnd,
    required this.sessionsByMonth,
    this.daysByMonth = const {},
    this.idle = false,
  });

  bool get hasStarted => firstSession != null;
  int get sessions => sessionsByMonth.values.fold(0, (s, n) => s + n);
  int get busiestMonth =>
      sessionsByMonth.values.fold(0, (s, n) => n > s ? n : s);
}

class ProgrammeTimeline {
  final List<TimelineRow> rows;

  /// The axis: from the first day of [from]'s month up to, not including,
  /// the first day of [to]'s month.
  final DateTime from;
  final DateTime to;
  final DateTime today;

  const ProgrammeTimeline({
    required this.rows,
    required this.from,
    required this.to,
    required this.today,
  });

  /// Month keys along the axis, oldest first.
  List<String> get months {
    final out = <String>[];
    for (var m = monthKeyOf(from); monthStartOf(m).isBefore(to); m = addMonths(m, 1)) {
      out.add(m);
    }
    return out;
  }

  /// Where [d] sits along the axis, 0..1.
  double position(DateTime d) {
    final span = to.difference(from).inMinutes;
    if (span <= 0) return 0;
    return (d.difference(from).inMinutes / span).clamp(0.0, 1.0);
  }

  /// [sessions]: project_name, started_at, session_status, as the dashboard
  /// already reads them. Non-billable statuses are skipped.
  ///
  /// The axis starts at the earliest session but never more than
  /// [monthsBack] months before the current one: left to start at the first
  /// session ever, every month added would squeeze the rest until the month
  /// names and today's marks collide. A programme that ended before the
  /// window keeps its row, drawn as "ended" with no bar.
  static ProgrammeTimeline build({
    required List<TimelineProgramme> programmes,
    required List<Map<String, dynamic>> sessions,
    required DateTime now,
    int monthsAhead = 2,
    int monthsBack = 11,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    final byKey = <String, List<DateTime>>{};
    for (final s in sessions) {
      final status = ((s['session_status'] as String?) ?? '').toLowerCase();
      if (status != 'completed' && status != 'warning') continue;
      final t = DateTime.tryParse((s['started_at'] as String?) ?? '');
      if (t == null) continue;
      final key = ProjectCatalog.normaliseKey(s['project_name'] as String?);
      byKey.putIfAbsent(key, () => []).add(DateTime(t.year, t.month, t.day));
    }

    final rows = <TimelineRow>[];
    for (final p in programmes) {
      final days = (byKey[p.key] ?? const <DateTime>[]).toList()..sort();
      final counts = <String, int>{};
      final spans = <String, ({DateTime first, DateTime last})>{};
      for (final d in days) {
        final m = monthKeyOf(d);
        counts[m] = (counts[m] ?? 0) + 1;
        // days is sorted, so the first seen is the earliest.
        spans[m] = (first: spans[m]?.first ?? d, last: d);
      }
      final first = days.isEmpty ? null : days.first;
      final last = days.isEmpty ? null : days.last;
      final idle = isIdleProgramme(p.status, last, today);
      DateTime? end;
      if (first != null) {
        switch (p.status) {
          case ProgrammeStatus.active:
            // Idle: stopped at its last session, not running on to today.
            end = idle ? last : today;
          case ProgrammeStatus.completed:
            final done = p.completedOn;
            end = done != null && done.isAfter(last!) ? done : last;
          case ProgrammeStatus.paused:
          case ProgrammeStatus.upcoming:
            end = last;
        }
      }
      rows.add(TimelineRow(
        key: p.key,
        name: p.name,
        status: p.status,
        firstSession: first,
        lastSession: last,
        barEnd: end,
        sessionsByMonth: counts,
        daysByMonth: spans,
        idle: idle,
      ));
    }

    // Oldest start first, so the chart reads as the order things happened;
    // programmes not yet started go last, in catalogue order.
    final started = rows.where((r) => r.hasStarted).toList()
      ..sort((a, b) => a.firstSession!.compareTo(b.firstSession!));
    final waiting = rows.where((r) => !r.hasStarted).toList();

    final earliest = started.isEmpty ? today : started.first.firstSession!;
    final floor = DateTime(today.year, today.month - monthsBack);
    final first = DateTime(earliest.year, earliest.month);
    final from = first.isBefore(floor) ? floor : first;
    final to = DateTime(today.year, today.month + monthsAhead + 1);
    return ProgrammeTimeline(
      rows: [...started, ...waiting],
      from: from,
      to: to,
      today: today,
    );
  }
}

// ─── PO budget ───────────────────────────────────────────────────────────────

/// An invoice as the PO budget needs it.
class PoInvoice {
  final String poNumber;

  /// 'YYYY-MM' the invoice bills for, when recorded.
  final String? periodMonth;
  final DateTime? invoiceDate;

  /// What the PO is drawn down by: the invoice total, tax included.
  final double total;

  const PoInvoice({
    required this.poNumber,
    required this.total,
    this.periodMonth,
    this.invoiceDate,
  });

  /// The month this invoice settles. Without a recorded period, the month
  /// before the invoice date: NATRAX invoice a month after the work.
  String? get billedMonth {
    final p = (periodMonth ?? '').trim();
    if (p.length >= 7) return p.substring(0, 7);
    final d = invoiceDate;
    return d == null ? null : monthKeyOf(DateTime(d.year, d.month - 1));
  }
}

/// The NATRAX track & workshop PO pool, and when it runs out.
///
/// The money left is worked out exactly as the PO Tracker does it: each open
/// PO's value with tax, less every invoice that names it. Two things are
/// added that the tracker does not show in one place:
///
/// * **Logged, not billed yet**: NATRAX spend TrackLog has recorded for
///   months no invoice covers yet. NATRAX bill a month in arrears, so this
///   money is already committed against the pool even though no invoice has
///   drawn it yet.
/// * **Runs out around**: what is free after that, divided by the average
///   NATRAX spend over the last three complete months.
///
/// Both are estimates and are labelled as such on screen.
///
/// A month counts as billed once any invoice on a track/workshop PO covers
/// it, so one month invoiced late is still counted as unbilled while a later
/// one is billed (a "months after the last billed one" rule missed it).
/// What the records cannot say is which programmes an invoice covers: if
/// NATRAX split one month into several bills and only one is recorded, the
/// whole month reads as billed. Per programme would need every invoice
/// filed under the programme it bills, and most are filed under Mahindra EV.
class PoBudget {
  final double value;
  final double invoiced;
  final double unbilled;
  final double burnPerMonth;

  /// The part of [unbilled] that is the muster's workshop days at the full
  /// ₹5,000: a worst-case accrual (NATRAX share the workshop and have left it
  /// off some months), so it is said separately on screen.
  final double unbilledWorkshop;

  /// The months [burnPerMonth] averages, oldest first.
  final List<String> burnMonths;
  final List<String> openPos;

  /// Each open PO's value (tax included) and what has been invoiced on it,
  /// oldest PO first (PO numbers rise with time). Their lefts add up to
  /// [left]: the PO Tracker's per-PO balances, in one place.
  final List<({String po, double value, double invoiced})> openPoBalances;

  /// The latest month any invoice on a track/workshop PO covers.
  final String? lastBilledMonth;

  /// The months with NATRAX spend that no such invoice covers, oldest first.
  /// [unbilled] is their spend.
  final List<String> unbilledMonths;
  final DateTime asOf;

  /// Manpower (MOICARS) days left on open POs, when their day counts are
  /// known, and the PO the next day books against.
  final double? manpowerDaysLeft;
  final String? nextManpowerPo;

  const PoBudget({
    required this.value,
    required this.invoiced,
    required this.unbilled,
    required this.burnPerMonth,
    required this.burnMonths,
    required this.openPos,
    required this.lastBilledMonth,
    required this.asOf,
    this.unbilledWorkshop = 0,
    this.unbilledMonths = const [],
    this.openPoBalances = const [],
    this.manpowerDaysLeft,
    this.nextManpowerPo,
  });

  /// Left on the open POs today, by invoices alone (the PO Tracker's figure).
  double get left => value - invoiced;

  /// Left once the work already logged is billed.
  double get free => left - unbilled;

  /// Short of cover once the logged work is billed.
  bool get isShort => free < 0;

  /// Months of cover at the current rate. Null with no recent spend.
  double? get monthsLeft =>
      burnPerMonth <= 0 ? null : (free <= 0 ? 0 : free / burnPerMonth);

  DateTime? get runsOutAround {
    final m = monthsLeft;
    if (m == null || m <= 0) return null;
    return asOf.add(Duration(days: (m * 30.44).round()));
  }

  /// A PO marked finished, whatever its numbers say. Shared with the PO
  /// Tracker so the two screens can't disagree about which POs are open.
  static bool isClosedStatus(String? status) {
    final s = (status ?? '').toLowerCase().trim();
    return s == 'used' || s == 'closed' || s == 'exhausted';
  }

  /// 'manpower', 'track' (track booking and workshop) or 'other'. Shared
  /// with the PO Tracker.
  static String groupOf(String? category) => switch ((category ?? '').trim()) {
        'manpower' => 'manpower',
        'track_booking' || 'workshop' => 'track',
        _ => 'other',
      };

  /// [pos]: po_trackers rows (po_number, total_po_value, tax_amount,
  /// category, po_status). [natraxByMonth]: SpendBreakdown.natraxByMonth.
  /// [workshopAccrualByMonth]: SpendBreakdown.workshopAccrualByMonth, the
  /// worst-case part of it.
  static PoBudget build({
    required List<Map<String, dynamic>> pos,
    required List<PoInvoice> invoices,
    required Map<String, double> natraxByMonth,
    required DateTime now,
    Map<String, double> workshopAccrualByMonth = const {},
    List<ManpowerPosition> manpower = const [],
    String? nextManpowerPo,
  }) {
    String number(Map<String, dynamic> p) =>
        (p['po_number'] as String? ?? '').trim();
    double worth(Map<String, dynamic> p) =>
        ((p['total_po_value'] as num?)?.toDouble() ?? 0) +
        ((p['tax_amount'] as num?)?.toDouble() ?? 0);
    final drawn = <String, double>{};
    for (final i in invoices) {
      final po = i.poNumber.trim();
      if (po.isEmpty) continue;
      drawn[po] = (drawn[po] ?? 0) + i.total;
    }
    // The PO Tracker's _isSpent: marked finished, or nothing left on it (one
    // rupee of slack for tax rounding). A PO with no value is unknown, not
    // spent, but it adds nothing to the pool either.
    bool spent(Map<String, dynamic> p) {
      if (isClosedStatus(p['po_status'] as String?)) return true;
      final v = worth(p);
      if (v <= 0) return false;
      return v - (drawn[number(p)] ?? 0) <= 1;
    }

    final track = pos.where((p) => groupOf(p['category'] as String?) == 'track');
    final open = track.where((p) => !spent(p)).toList();
    final value = open.fold<double>(0, (s, p) => s + worth(p));
    final invoiced = open.fold<double>(0, (s, p) => s + (drawn[number(p)] ?? 0));

    final trackNumbers = track.map(number).toSet();
    final billed = <String>{};
    for (final i in invoices) {
      if (!trackNumbers.contains(i.poNumber.trim())) continue;
      final m = i.billedMonth;
      if (m != null) billed.add(m);
    }
    final lastBilled =
        billed.isEmpty ? null : billed.reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
    final unbilledMonths = [
      for (final e in natraxByMonth.entries)
        if (e.value != 0 && !billed.contains(e.key)) e.key,
    ]..sort();
    final unbilled =
        unbilledMonths.fold<double>(0, (s, m) => s + natraxByMonth[m]!);
    final unbilledWorkshop = unbilledMonths.fold<double>(
        0, (s, m) => s + (workshopAccrualByMonth[m] ?? 0));

    final current = monthKeyOf(now);
    final burnMonths = [for (var i = 3; i >= 1; i--) addMonths(current, -i)];
    final burn = burnMonths.fold<double>(0, (s, m) => s + (natraxByMonth[m] ?? 0)) /
        burnMonths.length;

    // Manpower days, the PO Tracker's way: open manpower POs whose value and
    // day count are both recorded.
    double? daysLeft;
    for (final p in pos) {
      if (groupOf(p['category'] as String?) != 'manpower' || spent(p)) continue;
      for (final m in manpower) {
        if (m.poNumber != number(p) || !m.isComplete) continue;
        daysLeft = (daysLeft ?? 0) + (m.daysLeft < 0 ? 0 : m.daysLeft);
      }
    }

    return PoBudget(
      value: value,
      invoiced: invoiced,
      unbilled: unbilled,
      burnPerMonth: burn,
      burnMonths: burnMonths,
      openPos: open.map(number).toList(),
      openPoBalances: [
        for (final p in open)
          (po: number(p), value: worth(p), invoiced: drawn[number(p)] ?? 0),
      ]..sort((a, b) => a.po.compareTo(b.po)),
      lastBilledMonth: lastBilled,
      unbilledMonths: unbilledMonths,
      unbilledWorkshop: unbilledWorkshop,
      asOf: DateTime(now.year, now.month, now.day),
      manpowerDaysLeft: daysLeft,
      nextManpowerPo: nextManpowerPo,
    );
  }
}

// ─── Next PO forecast ────────────────────────────────────────────────────────

/// What the owner sizes a NATRAX PO by: one vehicle campaign. PO 8242390552
/// (₹24,91,800, for the Tata programme) reconstructed line for line, and the
/// basis of the ₹50,00,000 request for PO 8242440093 ("sized for the two
/// vehicles expected in the window", Sep 2026).
const double kVehicleCampaign = 2491800;

/// How much the next NATRAX track & workshop PO should be, and when to raise
/// it (asked for on 9 Dec 2026: "if PO is going to exhaust it should forecast
/// PO requirement so I can raise for PO").
///
/// The need is what is known to be coming, less what is free:
///
/// * the programmes running now, for [planningMonths] more months at the
///   budget's burn rate (the average NATRAX spend of the last three complete
///   months, so it already carries their mix and pace);
/// * one [perVehicle] campaign for each programme still waiting for its
///   vehicle, which today's rate knows nothing about;
/// * less [PoBudget.free], the money on the open POs once the work already
///   logged is billed.
///
/// [ask] rounds that up to the next ₹5 lakh, the way POs are requested.
/// [raiseBy] allows [leadDays] for approval and issue before the money runs
/// out at today's rate; an upcoming vehicle arriving first brings it forward,
/// which the screen says in words because no start date is recorded.
///
/// Before GST: NATRAX bill this SEZ unit under LUT, nil-rated.
class PoForecast {
  final int planningMonths;
  final double burnPerMonth;
  final List<String> upcoming;
  final double perVehicle;
  final double free;
  final DateTime? raiseBy;
  final int leadDays;

  const PoForecast._({
    required this.planningMonths,
    required this.burnPerMonth,
    required this.upcoming,
    required this.perVehicle,
    required this.free,
    required this.raiseBy,
    required this.leadDays,
  });

  /// Running programmes over the planning window.
  double get runningNeed => burnPerMonth * planningMonths;

  /// The upcoming vehicles' campaigns.
  double get upcomingNeed => perVehicle * upcoming.length;

  /// Short of what is coming, before rounding. Zero or less: no PO needed
  /// within the window.
  double get need => runningNeed + upcomingNeed - free;

  bool get isNeeded => need > 0;

  /// [need] rounded up to the next ₹5,00,000; 0 when none is needed.
  double get ask {
    if (!isNeeded) return 0;
    const step = 500000.0;
    return (need / step).ceil() * step;
  }

  /// Free money minus the upcoming campaigns: negative when the pool cannot
  /// fund the vehicles still to come even with nothing else running.
  double get freeAfterUpcoming => free - upcomingNeed;

  static PoForecast build({
    required PoBudget budget,
    required List<String> upcoming,
    int planningMonths = 6,
    double perVehicle = kVehicleCampaign,
    // The owner, 9 Dec 2026: getting a PO "will take minimum 2-3 weeks".
    // The longer end, since that is the least it takes.
    int leadDays = 21,
  }) {
    DateTime? raiseBy;
    if (budget.isShort) {
      raiseBy = budget.asOf;
    } else if (budget.runsOutAround != null) {
      final d = budget.runsOutAround!.subtract(Duration(days: leadDays));
      raiseBy = d.isBefore(budget.asOf) ? budget.asOf : d;
    } else if (upcoming.isNotEmpty && perVehicle * upcoming.length > budget.free) {
      // No recent spend to time it by, but the vehicles to come do not fit.
      raiseBy = budget.asOf;
    }
    return PoForecast._(
      planningMonths: planningMonths,
      burnPerMonth: budget.burnPerMonth,
      upcoming: List.unmodifiable(upcoming),
      perVehicle: perVehicle,
      free: budget.free,
      raiseBy: raiseBy,
      leadDays: leadDays,
    );
  }
}
