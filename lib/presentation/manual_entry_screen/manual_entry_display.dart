// What Manual Entry SHOWS about money and billed hours, kept out of the widget
// so a test can reach it (test/manual_entry_display_test.dart).
//
// Nothing here prices anything. Every figure comes from TrackCostRules — the
// same functions the cost box uses — so the note on screen cannot say one
// thing while the saved cost says another. That is exactly how the old note
// went wrong: it called ceilHours() on its own, ignoring the track's minimum
// and the T3 wet/dry pairing, and told the user "1 billable hr" for a 45 min
// T3W day the app then charged at two.

import 'package:intl/intl.dart';

import '../../services/project_catalog.dart';
import '../../services/project_manager.dart';
import '../../services/track_cost_rules.dart';

final _inr0 = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final _inr2 = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
final _grouped = NumberFormat.decimalPattern('en_IN');

/// Rupees the Indian way, paise only when there are some:
/// ₹21,000 · ₹1,05,000 · ₹67.80.
///
/// Bisleri water is ₹67.80 a jar on the invoice. Printing it with no decimals
/// showed ₹68, which is not a price NATRAX charge.
String inrMoney(double v) {
  final paise = (v * 100).round();
  return paise % 100 == 0 ? _inr0.format(v) : _inr2.format(v);
}

/// A whole-rupee amount for the cost box: 42,000 (no symbol — the box has its
/// own ₹ prefix). Every place that reads the box strips the commas first, so
/// the grouping is for the eye only and the value read back is the same.
String groupedRupees(double v) =>
    _grouped.format(double.parse(v.toStringAsFixed(0)));

/// 1h 10m.
String fmtMins(int m) => '${m ~/ 60}h ${m % 60}m';

/// 2 h, 1.5 h.
String fmtHours(double h) =>
    h == h.roundToDouble() ? '${h.toStringAsFixed(0)} h' : '$h h';

/// How a track is charged, read off the rate card row.
enum TrackBilling {
  /// Whole hours from one hour up.
  hourly,

  /// Whole hours with a floor above one hour (T3W, T1, …).
  minimum,

  /// Exclusive: sold in fixed blocks; `rate` is the price of one block.
  block,
}

double _num(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;

TrackBilling billingOf(Map<String, dynamic> track) {
  if (track['blockHrs'] != null) return TrackBilling.block;
  return _num(track['minHrs'], 1) > 1 ? TrackBilling.minimum : TrackBilling.hourly;
}

/// The price line on a track tile: "₹21,000/h · min 2 h", or for an
/// exclusive booking "₹1,80,000 per 2 h block" — `rate` on those rows is the
/// block price, so "/h" would overstate it twice over.
String trackTileRate(Map<String, dynamic> track, {bool ratesPending = false}) {
  final rate = _num(track['rate']);
  final block = track['blockHrs'] == null ? null : _num(track['blockHrs']);
  if (block != null) {
    return ratesPending ? 'Rate not recorded' : '${inrMoney(rate)} per ${fmtHours(block)} block';
  }
  final price = ratesPending ? 'Rate not recorded' : '${inrMoney(rate)}/h';
  return '$price · min ${fmtHours(_num(track['minHrs'], 1))}';
}

/// The rate as the booking summary states it.
String rateText(Map<String, dynamic> track, {bool ratesPending = false}) {
  if (ratesPending) return '— not recorded';
  final rate = _num(track['rate']);
  final block = track['blockHrs'] == null ? null : _num(track['blockHrs']);
  return block != null
      ? '${inrMoney(rate)} per ${fmtHours(block)} block'
      : '${inrMoney(rate)}/h';
}

/// The hours NATRAX bill for [dayMinutes] on one track for one programme, by
/// the same rules as the cost: whole hours rounded up, the track's minimum
/// (shared with its sibling surface, whose own whole hours are
/// [siblingCeilHours]), or whole blocks for an exclusive booking.
///
/// Read straight off [TrackCostRules.dayCost] / [TrackCostRules.exclusiveCost]
/// at a rate of one rupee, so it can never disagree with the price.
double billedHours({
  required int dayMinutes,
  required double minHours,
  double? blockHours,
  double siblingCeilHours = 0,
}) {
  if (dayMinutes <= 0) return 0;
  if (blockHours != null) {
    return TrackCostRules.exclusiveCost(
            totalMinutes: dayMinutes, blockPrice: 1, blockHours: blockHours) *
        blockHours;
  }
  return TrackCostRules.dayCost(
      totalMinutes: dayMinutes,
      rate: 1,
      minHours: minHours,
      siblingCeilHours: siblingCeilHours);
}

/// "Day total 0h 45m → billed 2 h (2-hour minimum on T3W)".
///
/// Null when the day bills exactly the time logged (2 h on T3W, 60 min on
/// T7), because then there is nothing to explain.
String? billedNote({
  required String code,
  required int dayMinutes,
  required double minHours,
  double? blockHours,
  double siblingCeilHours = 0,
  String? siblingCode,
}) {
  if (dayMinutes <= 0) return null;
  final hours = billedHours(
      dayMinutes: dayMinutes,
      minHours: minHours,
      blockHours: blockHours,
      siblingCeilHours: siblingCeilHours);
  if ((hours * 60 - dayMinutes).abs() < 0.5) return null;
  final minWord = '${minHours.toStringAsFixed(0)}-hour minimum';
  final String why;
  if (blockHours != null) {
    why = 'exclusive is sold in ${blockHours.toStringAsFixed(0)}-hour blocks';
  } else {
    final ceil = TrackCostRules.ceilHours(dayMinutes);
    final shared = siblingCode != null && siblingCeilHours > 0;
    if (hours > ceil) {
      why = shared ? '$minWord, shared with $siblingCode' : '$minWord on $code';
    } else if (shared && ceil < minHours) {
      why = 'whole hours; $siblingCode already covers the $minWord';
    } else {
      why = 'NATRAX bill whole hours';
    }
  }
  return 'Day total ${fmtMins(dayMinutes)} → billed ${fmtHours(hours)} ($why)';
}

/// "today", or "on 12 Nov" for another day.
String dayWord(DateTime day, DateTime now) {
  if (day.year == now.year && day.month == now.month && day.day == now.day) {
    return 'today';
  }
  return day.year == now.year
      ? 'on ${DateFormat('d MMM').format(day)}'
      : 'on ${DateFormat('d MMM yyyy').format(day)}';
}

/// What the chosen track already carries that day for this programme, beside
/// the duration: "Already on T3W today for this programme: 1h 10m, ₹42,000 ·
/// this entry adds ₹21,000".
String alreadyLoggedLine({
  required String code,
  required String when,
  required int sameDayMinutes,
  required double sameDayCost,
  required int entryMinutes,
  required double entryCost,
  String? siblingCode,
  int siblingMinutes = 0,
  bool ratesPending = false,
}) {
  final buf = StringBuffer();
  if (sameDayMinutes > 0) {
    buf.write('Already on $code $when for this programme: ${fmtMins(sameDayMinutes)}');
    if (!ratesPending) buf.write(', ${inrMoney(sameDayCost)}');
  } else {
    buf.write('Nothing on $code yet $when for this programme');
  }
  if (entryMinutes > 0 && !ratesPending) {
    buf.write(' · this entry adds ${inrMoney(entryCost)}');
  }
  if (siblingCode != null && siblingMinutes > 0) {
    buf.write(' · $siblingCode has ${fmtMins(siblingMinutes)} (one shared minimum)');
  }
  return buf.toString();
}

/// Tracks used most recently, newest first, for the "Recent" row of the grid.
/// Read from the manual entries the screen already loads; no table of its own.
List<String> recentTrackCodes(
  Iterable<Map<String, dynamic>> entries,
  Iterable<String> available, {
  int max = 4,
}) {
  final known = available.toSet();
  final out = <String>[];
  for (final e in entries) {
    final code = (e['track_code'] as String? ?? '').trim();
    if (code.isEmpty || code == 'MISC' || !known.contains(code) || out.contains(code)) {
      continue;
    }
    out.add(code);
    if (out.length >= max) break;
  }
  return out;
}

/// What one track already carries on one day for one programme at one venue.
class SameDayTotals {
  /// Minutes on the track itself.
  final int minutes;

  /// What those sessions were saved at.
  final double cost;

  /// How many sessions that is.
  final int count;

  /// Minutes on the OTHER surface(s) sharing its minimum, per code.
  final Map<String, int> siblingMinutes;

  const SameDayTotals({
    required this.minutes,
    required this.cost,
    required this.count,
    required this.siblingMinutes,
  });

  /// Whole billable hours the sibling surfaces have taken between them. Each
  /// rounds up on its own; this is the part of the day's minimum they cover.
  double get siblingCeilHours => siblingMinutes.values
      .fold<double>(0.0, (s, m) => s + TrackCostRules.ceilHours(m));

  int get siblingMinutesTotal => siblingMinutes.values.fold(0, (a, b) => a + b);
}

/// Adds up [rows] (sessions on one date) for [trackCode], the way the 2-hour
/// minimum is applied: only [project]'s sessions (the minimum is once per
/// programme per track per day — each PoC is invoiced separately), only at
/// [venueDb] (track codes are unique per venue, not globally; a row with no
/// venue predates the column and counts), and the sibling surface of a shared
/// minimum kept apart, per code.
SameDayTotals sameDayTotals(
  Iterable<Map<String, dynamic>> rows, {
  required String trackCode,
  required String project,
  required String venueDb,
}) {
  final group = TrackCostRules.groupFor(trackCode);
  var minutes = 0;
  var cost = 0.0;
  var count = 0;
  final siblings = <String, int>{};
  for (final r in rows) {
    if (!ProjectManager.sessionBelongsTo(r['project_name'] as String?, project)) continue;
    final venue = (r['venue'] as String? ?? '').trim();
    if (venue.isNotEmpty && venue != venueDb) continue;
    final code = (r['track_code'] as String? ?? '').trim();
    if (!group.contains(code)) continue;
    final mins = (r['duration_minutes'] as num?)?.toInt() ?? 0;
    if (code == trackCode) {
      minutes += mins;
      cost += (r['total_cost'] as num? ?? 0).toDouble();
      count++;
    } else {
      siblings[code] = (siblings[code] ?? 0) + mins;
    }
  }
  return SameDayTotals(
      minutes: minutes, cost: cost, count: count, siblingMinutes: siblings);
}

/// What the delete dialog says is left on that track that day once [removed]
/// is gone, priced by the same rules as a new entry (minimum, wet/dry pairing,
/// blocks) and scoped to the removed session's own programme and venue.
///
/// It used to take the minutes of whichever track happened to be selected on
/// the form, and price them as bare whole hours — so it could quote "1 hr at
/// ₹21,000" for a T3W day that bills two, and then tell the user to re-enter
/// sessions to settle a difference that did not exist.
String? deleteRemainderText({
  required List<Map<String, dynamic>> dayEntries,
  required Map<String, dynamic> removed,
  required Map<String, dynamic> track,
  required String venueDb,
}) {
  final code = (removed['track_code'] as String? ?? '').trim();
  final project = ProjectCatalog.displayName(removed['project_name'] as String?);
  final left = sameDayTotals(
    dayEntries.where((e) => e['id'] != removed['id']),
    trackCode: code,
    project: project,
    venueDb: venueDb,
  );
  if (left.minutes <= 0) return null;
  final rate = _num(track['rate']);
  final block = track['blockHrs'] == null ? null : _num(track['blockHrs']);
  final hours = billedHours(
    dayMinutes: left.minutes,
    minHours: _num(track['minHrs'], 1),
    blockHours: block,
    siblingCeilHours: left.siblingCeilHours,
  );
  final due = block != null ? (hours / block) * rate : hours * rate;
  final text = StringBuffer(
      '${left.count} session${left.count == 1 ? '' : 's'} left on $code that '
      'day for $project: ${fmtMins(left.minutes)}, which bills '
      '${fmtHours(hours)} at ${inrMoney(due)}.');
  if ((left.cost - due).abs() >= 1) {
    text.write(' They currently carry ${inrMoney(left.cost)} between them, so '
        're-enter them to settle the difference.');
  }
  return text.toString();
}
