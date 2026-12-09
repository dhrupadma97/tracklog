// The muster's month view, as plain figures: what the this-month strip shows,
// how a month's calendar is laid out, and which months open expanded.
//
// Pure, so test/muster_screen_month_test.dart can check it without Supabase.

import '../../services/muster_service.dart';

/// 'YYYY-MM'.
String musterMonthKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

/// One month of the register, counted the way each kind is billed.
///
/// Manpower is SUM(head_count) — two people for a day is two man-days.
/// Workshop is COUNT(rows) at the flat ₹5,000, a worst-case accrual (the bay
/// is shared and NATRAX have left it off some invoices), never money owed.
class MonthFigures {
  final String monthKey;
  final int manDays;

  /// Manpower rows: days with somebody recorded, whatever the head count.
  final int manRows;
  final int workshopDays;
  final int deadWeightDays;
  final int otherEntries;

  const MonthFigures({
    required this.monthKey,
    this.manDays = 0,
    this.manRows = 0,
    this.workshopDays = 0,
    this.deadWeightDays = 0,
    this.otherEntries = 0,
  });

  /// Workshop days at the flat daily rental — accrued, worst case.
  double get workshopAccrued => workshopDays * kWorkshopRatePerDay;

  bool get isEmpty =>
      manRows == 0 && workshopDays == 0 && deadWeightDays == 0 && otherEntries == 0;

  static MonthFigures of(Iterable<MusterDay> entries, String monthKey) {
    var manDays = 0, manRows = 0, shop = 0, dead = 0, other = 0;
    for (final d in entries) {
      if (musterMonthKey(d.date) != monthKey) continue;
      switch (d.kind) {
        case MusterKind.manpower:
          manRows++;
          manDays += d.headCount;
        case MusterKind.workshop:
          shop++;
        case MusterKind.deadweight:
          dead++;
        case MusterKind.other:
          other++;
      }
    }
    return MonthFigures(
      monthKey: monthKey,
      manDays: manDays,
      manRows: manRows,
      workshopDays: shop,
      deadWeightDays: dead,
      otherEntries: other,
    );
  }
}

/// The weeks of a month, Monday first; null pads the days outside it.
///
/// Monday first because the contract week is Mon–Fri: the weekend sits at
/// the right-hand end of each row, where a gap in manpower is expected.
List<List<DateTime?>> calendarWeeks(int year, int month) {
  final first = DateTime(year, month, 1);
  final daysIn = DateTime(year, month + 1, 0).day;
  final lead = first.weekday - DateTime.monday; // 0..6
  final cells = <DateTime?>[
    for (var i = 0; i < lead; i++) null,
    for (var d = 1; d <= daysIn; d++) DateTime(year, month, d),
  ];
  while (cells.length % 7 != 0) {
    cells.add(null);
  }
  return [
    for (var i = 0; i < cells.length; i += 7) cells.sublist(i, i + 7),
  ];
}

/// Months that open expanded: the current one and the newest with entries.
/// Everything older starts collapsed to its header.
Set<String> defaultExpandedMonths(Iterable<String> months, DateTime today) {
  final current = musterMonthKey(today);
  final list = months.toList()..sort((a, b) => b.compareTo(a));
  return {
    if (list.contains(current)) current,
    if (list.isNotEmpty) list.first,
  };
}
