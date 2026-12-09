// The figures behind the Analyser (monthly_invoices_screen.dart), with no
// widgets and no database in them, so each one can be tested on its own —
// see test/analyser_figures_test.dart.
//
// The screen works these out once per load or month change and keeps them,
// instead of recomputing every table on every rebuild as it used to.

import 'package:intl/intl.dart';

import '../../services/natrax_invoice_parser.dart';
import '../../services/track_cost_rules.dart';

// ── Dollars ─────────────────────────────────────────────────────────────────

/// Rupees per dollar on this screen. A fixed planning rate, not a live one,
/// which is why [usdRateNote] is printed beside every dollar figure.
const double kAnalyserInrPerUsd = 83.0;

/// "at ₹83 = $1".
String get usdRateNote => 'at ₹${kAnalyserInrPerUsd.toStringAsFixed(0)} = \$1';

final _usd =
    NumberFormat.currency(locale: 'en_US', symbol: '\$', decimalDigits: 0);

/// "$9,305 USD at ₹83 = $1".
String usdText(double inr) =>
    '${_usd.format(inr / kAnalyserInrPerUsd)} USD $usdRateNote';

// ── Billable hours ──────────────────────────────────────────────────────────

/// Tracks this screen floors at two billable hours a day; every other track
/// is floored at one.
///
/// Rounding up and the T3 Wet / T3 Dry pairing now come from
/// [TrackCostRules]. The floor stays here on purpose: TrackCostRules holds no
/// per-track minimum, and the shared table that does
/// (`NatraxRateCard.minHoursFor`) gives the exclusive codes T1X–T8X a floor
/// of 0 where this screen has always used 1. The two agree on every day with
/// time logged and part only on an exclusive code logged at 0 minutes (1 h
/// here, 0 h there) — pinned by test/analyser_figures_test.dart. Switching
/// would move that figure, so it was not switched.
const Set<String> kTwoHourTracks = {'T1', 'T2', 'T3W', 'T3D', 'T12'};

/// The day floor for [code] (already upper-cased).
double dayFloorHours(String code) => kTwoHourTracks.contains(code) ? 2.0 : 1.0;

String _groupKey(String code) =>
    (List<String>.from(TrackCostRules.groupFor(code))..sort()).join('+');

/// Whole billable hours for one programme's day, per track code.
///
/// Each code rounds up on its own; then each group sharing one floor — T3 Wet
/// and T3 Dry — is topped up once, on the code in it that ran longest (the
/// first one logged, on a tie). So a day's tracks add up to the day, and the
/// day to what NATRAX bill. [minutesByCode] keeps the order runs were logged.
Map<String, double> billableHoursForDay(Map<String, int> minutesByCode) {
  final bill = <String, double>{
    for (final e in minutesByCode.entries)
      e.key: TrackCostRules.ceilHours(e.value),
  };
  final longest = <String, String>{};
  final floor = <String, double>{};
  minutesByCode.forEach((code, m) {
    final g = _groupKey(code);
    final cur = longest[g];
    if (cur == null || m > minutesByCode[cur]!) longest[g] = code;
    final f = dayFloorHours(code);
    if (f > (floor[g] ?? 0)) floor[g] = f;
  });
  floor.forEach((g, f) {
    final covered = minutesByCode.keys
        .where((c) => _groupKey(c) == g)
        .fold<double>(0, (s, c) => s + bill[c]!);
    if (f > covered) {
      final c = longest[g]!;
      bill[c] = bill[c]! + (f - covered);
    }
  });
  return bill;
}

String _dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}'
    '-${d.day.toString().padLeft(2, '0')}';

/// One logged run, as the track and day tables need it.
class TrackRun {
  final DateTime date;

  /// The track code, or the track name when the run has no code.
  final String code;
  final int minutes;

  /// Track time only, ex-GST. Services are listed on their own lines.
  final double cost;
  final double evUnits;
  final double evCost;
  final String project;
  final bool hasComment;

  const TrackRun({
    required this.date,
    required this.code,
    required this.minutes,
    required this.cost,
    this.evUnits = 0,
    this.evCost = 0,
    this.project = 'Mahindra EV PoC',
    this.hasComment = false,
  });

  /// Upper-cased; '' or MISC for a run that is not track time (an Other
  /// Services container).
  String get normCode => code.toUpperCase();
  bool get isTrackTime => normCode.isNotEmpty && normCode != 'MISC';
}

/// One track, summed across the month.
class TrackRow {
  final String code;
  final int runs;
  final double hours;
  final double billable;
  final double cost;
  const TrackRow({
    required this.code,
    required this.runs,
    required this.hours,
    required this.billable,
    required this.cost,
  });
}

/// The month by track: what the BY TRACK table and the small doughnut show.
class TrackTable {
  /// Highest cost first.
  final List<TrackRow> rows;
  final int runs;
  final double hours;
  final double billable;
  final double cost;

  const TrackTable._(
      this.rows, this.runs, this.hours, this.billable, this.cost);

  static const empty = TrackTable._([], 0, 0, 0, 0);

  bool get isEmpty => rows.isEmpty;

  /// [runs] in the order they happened. Other Services containers (MISC, or
  /// no code at all) are left out: they are not track time.
  factory TrackTable.of(Iterable<TrackRun> runs) {
    final perDay = <String, Map<String, int>>{};
    final hrs = <String, double>{};
    final cost = <String, double>{};
    final count = <String, int>{};
    for (final r in runs) {
      if (!r.isTrackTime) continue;
      final code = r.normCode;
      final day = perDay.putIfAbsent(_dayKey(r.date), () => {});
      day[code] = (day[code] ?? 0) + r.minutes;
      hrs[code] = (hrs[code] ?? 0) + r.minutes / 60.0;
      cost[code] = (cost[code] ?? 0) + r.cost;
      count[code] = (count[code] ?? 0) + 1;
    }
    if (hrs.isEmpty) return empty;

    final billable = <String, double>{};
    for (final day in perDay.values) {
      billableHoursForDay(day).forEach(
          (code, h) => billable[code] = (billable[code] ?? 0) + h);
    }

    final codes = hrs.keys.toList()
      ..sort((a, b) => (cost[b] ?? 0).compareTo(cost[a] ?? 0));
    return TrackTable._(
      [
        for (final c in codes)
          TrackRow(
            code: c,
            runs: count[c]!,
            hours: hrs[c]!,
            billable: billable[c] ?? 0,
            cost: cost[c] ?? 0,
          ),
      ],
      count.values.fold(0, (a, b) => a + b),
      hrs.values.fold(0.0, (a, b) => a + b),
      billable.values.fold(0.0, (a, b) => a + b),
      cost.values.fold(0.0, (a, b) => a + b),
    );
  }

  /// Share of the month's track hours, 0–100.
  double shareOf(TrackRow r) => hours > 0 ? r.hours / hours * 100 : 0;

  /// The rows by hours, most first — the doughnut's slices.
  List<TrackRow> get byHours =>
      List<TrackRow>.from(rows)..sort((a, b) => b.hours.compareTo(a.hours));
}

/// One day of the BY DATE table.
class DayRow {
  final String key; // 'YYYY-MM-DD'
  final DateTime date;

  /// Per track code, in the order first logged.
  final Map<String, int> minutes;
  final Map<String, int> runs;
  final Map<String, double> cost;
  final Map<String, double> billable;
  final double evUnits;
  final double evCost;
  final Set<String> projects;
  final bool hasComment;

  const DayRow({
    required this.key,
    required this.date,
    required this.minutes,
    required this.runs,
    required this.cost,
    required this.billable,
    required this.evUnits,
    required this.evCost,
    required this.projects,
    required this.hasComment,
  });

  bool get hasTrackTime => minutes.isNotEmpty;

  /// Longest first.
  List<String> get codesByMinutes => minutes.keys.toList()
    ..sort((a, b) => minutes[b]!.compareTo(minutes[a]!));

  int get totalMinutes => minutes.values.fold(0, (a, b) => a + b);
  int get totalRuns => runs.values.fold(0, (a, b) => a + b);
  double get totalBillable => billable.values.fold(0.0, (a, b) => a + b);
  double get totalCost => cost.values.fold(0.0, (a, b) => a + b);
}

/// The month by day: what the BY DATE table shows.
class DayTable {
  /// Oldest first.
  final List<DayRow> days;
  const DayTable._(this.days);

  bool get isEmpty => days.isEmpty;
  bool get hasEv => days.any((d) => d.evUnits > 0 || d.evCost > 0);
  int get runs => days.fold(0, (a, d) => a + d.totalRuns);
  int get minutes => days.fold(0, (a, d) => a + d.totalMinutes);
  double get billable => days.fold(0.0, (a, d) => a + d.totalBillable);
  double get cost => days.fold(0.0, (a, d) => a + d.totalCost);
  double get evUnits => days.fold(0.0, (a, d) => a + d.evUnits);
  double get evCost => days.fold(0.0, (a, d) => a + d.evCost);

  /// Days with track time on them (an EV-only day is not one).
  int get trackDays => days.where((d) => d.hasTrackTime).length;

  /// EV charging is a service line, usually on an Other Services container
  /// rather than a track run, so it is gathered from every run of the day,
  /// MISC included.
  factory DayTable.of(Iterable<TrackRun> runs) {
    final mins = <String, Map<String, int>>{};
    final count = <String, Map<String, int>>{};
    final cost = <String, Map<String, double>>{};
    final evUnits = <String, double>{};
    final evCost = <String, double>{};
    final projects = <String, Set<String>>{};
    final commented = <String>{};
    final dateOf = <String, DateTime>{};
    for (final r in runs) {
      final day = _dayKey(r.date);
      if (r.evUnits > 0 || r.evCost > 0) {
        dateOf[day] = DateTime(r.date.year, r.date.month, r.date.day);
        evUnits[day] = (evUnits[day] ?? 0) + r.evUnits;
        evCost[day] = (evCost[day] ?? 0) + r.evCost;
        (projects[day] ??= {}).add(r.project);
      }
      if (!r.isTrackTime) continue;
      final code = r.normCode;
      dateOf[day] = DateTime(r.date.year, r.date.month, r.date.day);
      (mins[day] ??= {})
          .update(code, (v) => v + r.minutes, ifAbsent: () => r.minutes);
      (count[day] ??= {}).update(code, (v) => v + 1, ifAbsent: () => 1);
      (cost[day] ??= {})
          .update(code, (v) => v + r.cost, ifAbsent: () => r.cost);
      (projects[day] ??= {}).add(r.project);
      if (r.hasComment) commented.add(day);
    }
    final keys = dateOf.keys.toList()..sort();
    return DayTable._([
      for (final k in keys)
        DayRow(
          key: k,
          date: dateOf[k]!,
          minutes: mins[k] ?? const {},
          runs: count[k] ?? const {},
          cost: cost[k] ?? const {},
          billable: mins[k] == null ? const {} : billableHoursForDay(mins[k]!),
          evUnits: evUnits[k] ?? 0,
          evCost: evCost[k] ?? 0,
          projects: projects[k] ?? const {},
          hasComment: commented.contains(k),
        ),
    ]);
  }
}

// ── Our record against the invoice ──────────────────────────────────────────

enum ChargeKind {
  track,
  service,

  /// Workshop days from the muster: a worst-case accrual, never money owed.
  workshopAccrued,

  /// A pinned month's workshop rental: copied off an invoice already.
  workshopPinned,
  manpower,
}

/// One line of the invoice panel: its key in `invoice_lines` and our figure.
class ChargeLine {
  final String key;
  final double ours;
  final ChargeKind kind;
  const ChargeLine(this.key, this.ours, this.kind);
}

/// How far the month has been checked against what NATRAX invoiced.
///
/// Only checked lines count as NATRAX's. The panel used to total "Invoiced by
/// NATRAX" with our own figure standing in for every line not yet checked,
/// and present the sum as theirs; [oursUnchecked] is that stand-in, now shown
/// as ours.
///
/// The accrued workshop line is never part of [difference]. It is booked at
/// ₹5,000 for every working day as a ceiling, so being above the invoice is
/// the normal state, not money owed either way. It is reported on its own in
/// [workshopAccrued] / [workshopInvoiced].
class InvoiceCheck {
  final int lines;
  final int checked;

  /// NATRAX's figure, on the checked lines only.
  final double invoiced;

  /// Our figure on the same checked lines.
  final double oursChecked;

  /// Our figure on the lines nobody has checked yet.
  final double oursUnchecked;

  /// Ours − NATRAX on the checked lines, the accrued workshop left out.
  final double difference;

  /// Set only when the accrued workshop line has been checked.
  final double? workshopAccrued;
  final double? workshopInvoiced;

  const InvoiceCheck({
    this.lines = 0,
    this.checked = 0,
    this.invoiced = 0,
    this.oursChecked = 0,
    this.oursUnchecked = 0,
    this.difference = 0,
    this.workshopAccrued,
    this.workshopInvoiced,
  });

  static const none = InvoiceCheck();

  int get unchecked => lines - checked;
  bool get anyChecked => checked > 0;
  bool get workshopChecked => workshopInvoiced != null;

  /// Accrued workshop above what NATRAX invoiced for it. Normal; not owed.
  double get workshopAbove => (workshopAccrued ?? 0) - (workshopInvoiced ?? 0);

  /// What the panel showed as "Invoiced by NATRAX" before 9 Dec 2026: the
  /// checked lines at NATRAX's figure plus every other line at ours.
  double get blendedTotal => invoiced + oursUnchecked;

  factory InvoiceCheck.of(
      Iterable<ChargeLine> lines, double? Function(String key) invoicedFor) {
    var n = 0, done = 0;
    double inv = 0, oursDone = 0, oursOpen = 0, diff = 0;
    double? shopOurs, shopInv;
    for (final l in lines) {
      n++;
      final v = invoicedFor(l.key);
      if (v == null) {
        oursOpen += l.ours;
        continue;
      }
      done++;
      inv += v;
      oursDone += l.ours;
      if (l.kind == ChargeKind.workshopAccrued) {
        shopOurs = (shopOurs ?? 0) + l.ours;
        shopInv = (shopInv ?? 0) + v;
      } else {
        diff += l.ours - v;
      }
    }
    return InvoiceCheck(
      lines: n,
      checked: done,
      invoiced: inv,
      oursChecked: oursDone,
      oursUnchecked: oursOpen,
      difference: diff,
      workshopAccrued: shopOurs,
      workshopInvoiced: shopInv,
    );
  }

  /// Several months taken together (the All Months view).
  factory InvoiceCheck.sum(Iterable<InvoiceCheck> months) {
    var n = 0, done = 0;
    double inv = 0, oursDone = 0, oursOpen = 0, diff = 0;
    double? shopOurs, shopInv;
    for (final m in months) {
      n += m.lines;
      done += m.checked;
      inv += m.invoiced;
      oursDone += m.oursChecked;
      oursOpen += m.oursUnchecked;
      diff += m.difference;
      if (m.workshopChecked) {
        shopOurs = (shopOurs ?? 0) + (m.workshopAccrued ?? 0);
        shopInv = (shopInv ?? 0) + m.workshopInvoiced!;
      }
    }
    return InvoiceCheck(
      lines: n,
      checked: done,
      invoiced: inv,
      oursChecked: oursDone,
      oursUnchecked: oursOpen,
      difference: diff,
      workshopAccrued: shopOurs,
      workshopInvoiced: shopInv,
    );
  }
}

// ── Reading an invoice onto the month ───────────────────────────────────────

/// One programme's track line for the month, as the invoice panel keys it.
class OurTrackLine {
  final String programme;

  /// The track code, or its name when it has no code.
  final String lineKey;
  final double cost;
  const OurTrackLine(this.programme, this.lineKey, this.cost);

  String get saveKey => 'track:$programme:$lineKey';
}

/// One service, summed across the month.
class OurServiceLine {
  final String name;
  final double cost;
  const OurServiceLine(this.name, this.cost);

  String get saveKey => 'service:$name';
}

/// One invoice line set against our record.
///
/// [saveKey] is null when the line cannot be filled in without guessing —
/// nothing of ours matches it, or it covers a track that more than one
/// programme used and the invoice does not say how to split it.
class InvoiceMatch {
  final ParsedInvoiceLine line;
  final double ours;
  final String? saveKey;
  final String note;
  const InvoiceMatch({
    required this.line,
    required this.ours,
    this.saveKey,
    this.note = '',
  });
}

/// Sets each invoice line against our side of the month.
///
/// The invoice does not say which programme a line belongs to — one 28-hour
/// wet braking line can cover two vehicles — so a track used by more than
/// one programme is matched but given no [InvoiceMatch.saveKey]. Splitting it
/// would invent a split NATRAX never made.
List<InvoiceMatch> matchInvoiceLines(
  List<ParsedInvoiceLine> lines, {
  required List<OurTrackLine> tracks,
  required List<OurServiceLine> services,
  required double workshopAccrued,
  required double workshopPinned,
}) {
  final byCode = <String, List<OurTrackLine>>{};
  for (final t in tracks) {
    byCode.putIfAbsent(t.lineKey.toUpperCase(), () => []).add(t);
  }
  OurServiceLine? serviceMatching(List<String> words) {
    for (final s in services) {
      final n = s.name.toLowerCase();
      if (words.any(n.contains)) return s;
    }
    return null;
  }

  final out = <InvoiceMatch>[];
  for (final l in lines) {
    final key = l.matchKey;
    double ours = 0;
    String? saveKey;
    var note = '';
    if (key == null) {
      note = 'not recognised';
    } else if (key == 'WORKSHOP') {
      ours = workshopAccrued + workshopPinned;
      saveKey = workshopPinned > 0 ? 'workshop_rental' : 'workshop';
    } else if (key.startsWith('SVC_')) {
      final svc = serviceMatching(switch (key) {
        'SVC_EV' => ['charger', 'charging', 'ev '],
        'SVC_WEIGH' => ['weigh'],
        'SVC_FOOD' => ['refreshment', 'lunch', 'food'],
        _ => ['water', 'bisleri', 'jar'],
      });
      if (svc == null) {
        note = 'nothing of ours matches';
      } else {
        ours = svc.cost;
        saveKey = svc.saveKey;
      }
    } else {
      final hits = byCode[key] ?? const <OurTrackLine>[];
      ours = hits.fold<double>(0, (s, e) => s + e.cost);
      if (hits.isEmpty) {
        note = 'nothing of ours matches';
      } else if (hits.length == 1) {
        saveKey = hits.first.saveKey;
      } else {
        note = 'split across ${hits.length} programmes — enter per line';
      }
    }
    out.add(InvoiceMatch(line: l, ours: ours, saveKey: saveKey, note: note));
  }
  return out;
}

/// The NATRAX figures an invoice gives, ready to show in the NATRAX column
/// for checking. Nothing here is saved.
class InvoiceFill {
  final String? invoiceNumber;

  /// Save key → what the invoice charges for it. Two invoice lines landing
  /// on one of our lines are added together: our line is the sum of both,
  /// and saving them one by one would keep only the last.
  final Map<String, double> amounts;

  /// Save key → the note saved with it: "From INV/…: " and the invoice's
  /// own wording for the line.
  final Map<String, String> notes;

  /// Invoice lines left for the user to enter by hand, with why.
  final List<InvoiceMatch> skipped;

  const InvoiceFill({
    required this.invoiceNumber,
    required this.amounts,
    required this.notes,
    required this.skipped,
  });

  bool get isEmpty => amounts.isEmpty;

  /// [shown] is every line key on the panel for the month. A match landing
  /// on a line the panel does not show (NATRAX bill workshop in a month we
  /// mustered none) is skipped rather than filled out of sight.
  factory InvoiceFill.from(
    List<InvoiceMatch> matches, {
    required String? invoiceNumber,
    required Set<String> shown,
  }) {
    final amounts = <String, double>{};
    final words = <String, List<String>>{};
    final skipped = <InvoiceMatch>[];
    for (final m in matches) {
      final k = m.saveKey;
      if (k == null) {
        skipped.add(m);
      } else if (!shown.contains(k)) {
        skipped.add(InvoiceMatch(
            line: m.line, ours: m.ours, note: 'nothing of ours this month'));
      } else {
        amounts[k] = (amounts[k] ?? 0) + m.line.amount;
        (words[k] ??= []).add(m.line.description);
      }
    }
    final from = 'From ${invoiceNumber ?? 'invoice'}';
    return InvoiceFill(
      invoiceNumber: invoiceNumber,
      amounts: amounts,
      notes: {
        for (final e in words.entries) e.key: '$from: ${e.value.join(' + ')}',
      },
      skipped: skipped,
    );
  }
}

// ── The KPI strip ───────────────────────────────────────────────────────────

/// One tile of the strip. [number] and [format] let the figure count up to
/// exactly [value]; a tile with no figure (not checked yet) has neither.
class KpiTile {
  final String label;
  final String value;
  final String caption;
  final double? number;
  final String Function(double)? format;

  /// A second, highlighted figure under the main one ("16 h billable").
  final String? second;

  const KpiTile({
    required this.label,
    required this.value,
    required this.caption,
    this.number,
    this.format,
    this.second,
  });
}

final _inr =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

String _num(double v) =>
    v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

/// "+₹3,000", "-₹1,250", or "match" — the panel's DIFF column wording.
String signedInr(double v) => v.abs() < 0.01
    ? 'match'
    : '${v > 0 ? '+' : '-'}${_inr.format(v.abs())}';

/// The whole account: one NATRAX invoice covers every programme.
List<KpiTile> accountTiles({
  required double ourTotal,
  required double adjustment,
  required InvoiceCheck check,
}) {
  String fmt(double v) => _inr.format(v);
  final linesWord = check.lines == 1 ? 'line' : 'lines';
  final shop = check.workshopChecked ? '\nworkshop left out (worst case)' : '';
  return [
    KpiTile(
      label: 'OUR TOTAL',
      value: fmt(ourTotal),
      number: ourTotal,
      format: fmt,
      caption: adjustment.abs() < 0.01
          ? 'our record'
          : 'incl. ${signedInr(adjustment)} adjustment',
    ),
    check.anyChecked
        ? KpiTile(
            label: 'NATRAX INVOICED',
            value: fmt(check.invoiced),
            number: check.invoiced,
            format: fmt,
            caption: check.checked == check.lines
                ? 'all ${check.lines} $linesWord checked'
                : '${check.checked} of ${check.lines} $linesWord checked',
          )
        : const KpiTile(
            label: 'NATRAX INVOICED',
            value: '—',
            caption: 'no line checked yet',
          ),
    check.anyChecked
        ? KpiTile(
            label: 'DIFFERENCE',
            value: signedInr(check.difference),
            caption: (check.difference.abs() < 0.01
                    ? 'checked lines agree'
                    : check.difference > 0
                        ? 'our record is higher'
                        : 'NATRAX billed more') +
                shop,
          )
        : const KpiTile(
            label: 'DIFFERENCE',
            value: '—',
            caption: 'shows once lines are checked',
          ),
  ];
}

/// The vehicle picked on this screen.
List<KpiTile> vehicleTiles({
  required double hours,
  required double billableHours,
  required int sessions,
  required int trackDays,
  required int? manDays,
  required double workshopAccruedDays,
  required double workshopPinnedDays,
}) {
  String hrs(double v) => '${v.toStringAsFixed(1)} h';
  String whole(double v) => v.round().toString();
  final shopDays = workshopAccruedDays + workshopPinnedDays;
  final String shopCaption;
  if (workshopPinnedDays > 0 && workshopAccruedDays <= 0) {
    shopCaption = 'from the invoice';
  } else if (workshopPinnedDays > 0) {
    shopCaption = 'accrued · worst case\n(part from the invoice)';
  } else {
    shopCaption = 'accrued · worst case';
  }
  return [
    KpiTile(
      label: 'HOURS',
      value: hrs(hours),
      number: hours,
      format: hrs,
      second: '${_num(billableHours)} h billable',
      caption: 'on track · billed in whole hours',
    ),
    KpiTile(
      label: 'SESSIONS',
      value: '$sessions',
      number: sessions.toDouble(),
      format: whole,
      caption: trackDays == 1 ? 'on 1 track day' : 'on $trackDays track days',
    ),
    manDays == null
        ? const KpiTile(
            label: 'MAN-DAYS', value: '—', caption: 'muster not read')
        : KpiTile(
            label: 'MAN-DAYS',
            value: '$manDays',
            number: manDays.toDouble(),
            format: whole,
            caption: 'from the muster',
          ),
    KpiTile(
      label: 'WORKSHOP DAYS',
      value: _num(shopDays),
      number: shopDays,
      format: _num,
      caption: shopCaption,
    ),
  ];
}

/// Bar [bar] of the trend chart (oldest month first) as an index into the
/// month tabs (newest first).
int monthIndexForBar(int bar, int monthCount) => monthCount - 1 - bar;
