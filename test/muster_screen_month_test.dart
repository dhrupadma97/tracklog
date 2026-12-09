import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/muster_screen/muster_calendar.dart' show musterMonthTally;
import 'package:tracklog/presentation/muster_screen/muster_month.dart';
import 'package:tracklog/services/muster_service.dart';

/// The this-month strip and the month calendars: man-days are SUM(head_count),
/// workshop is COUNT(rows) at ₹5,000 (worst case), and a month lays out
/// Monday first.
MusterDay d(String day, MusterKind kind, {int heads = 1}) => MusterDay(
      date: DateTime.parse(day),
      headCount: heads,
      poNumber: kind == MusterKind.workshop ? '8242390552' : '8242399275',
      projectName: 'Tata Harrier EV PoC',
      kind: kind,
      item: kind == MusterKind.other ? 'Food coupons' : '',
    );

void main() {
  test('man-days sum heads; workshop counts rows; other months are ignored', () {
    final f = MonthFigures.of([
      d('2026-12-01', MusterKind.manpower, heads: 2),
      d('2026-12-02', MusterKind.manpower),
      d('2026-12-03', MusterKind.manpower, heads: 0),
      d('2026-12-01', MusterKind.workshop, heads: 3), // a stray head count bills nothing
      d('2026-12-02', MusterKind.workshop),
      d('2026-12-02', MusterKind.deadweight),
      d('2026-12-04', MusterKind.other),
      d('2026-11-30', MusterKind.manpower, heads: 5),
      d('2026-11-30', MusterKind.workshop),
    ], '2026-12');
    expect(f.manDays, 3);
    expect(f.manRows, 3);
    expect(f.workshopDays, 2);
    expect(f.workshopAccrued, 10000);
    expect(f.deadWeightDays, 1);
    expect(f.otherEntries, 1);
    expect(MonthFigures.of(const [], '2026-12').isEmpty, isTrue);
  });

  test('the tally names only what exists', () {
    expect(
        musterMonthTally(MonthFigures.of([d('2026-12-01', MusterKind.manpower, heads: 2)], '2026-12')),
        '2 man-days over 1 day');
    expect(
        musterMonthTally(MonthFigures.of([
          d('2026-12-01', MusterKind.workshop),
          d('2026-12-02', MusterKind.other),
        ], '2026-12')),
        '1 workshop day  ·  1 other entry');
  });

  test('a month lays out Monday first, padded to whole weeks', () {
    // 1 Dec 2026 is a Tuesday; 31 Dec a Thursday.
    final weeks = calendarWeeks(2026, 12);
    expect(weeks, hasLength(5));
    expect(weeks.first.first, isNull);
    expect(weeks.first[1], DateTime(2026, 12, 1));
    expect(weeks.last[3], DateTime(2026, 12, 31));
    expect(weeks.last.skip(4).every((x) => x == null), isTrue);
    expect(weeks.expand((w) => w).whereType<DateTime>(), hasLength(31));
    // February 2027 starts on a Monday and fills four rows exactly.
    expect(calendarWeeks(2027, 2), hasLength(4));
  });

  test('the current month and the newest open; older months start shut', () {
    final today = DateTime(2026, 12, 9);
    expect(defaultExpandedMonths(['2026-10', '2026-12', '2026-11'], today), {'2026-12'});
    expect(defaultExpandedMonths(['2026-10', '2026-11'], today), {'2026-11'});
    expect(defaultExpandedMonths(const [], today), isEmpty);
  });
}
