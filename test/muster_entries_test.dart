import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/services/muster_service.dart';

/// "Other" muster entries: the office, the conference hall, food coupons.
/// A record of the day — they must never draw a PO or count as a man-day.
void main() {
  _splitTests();
  MusterDay entry({double qty = 1, double? rate, String po = ''}) => MusterDay(
        date: DateTime(2026, 10, 21),
        headCount: 0,
        poNumber: po,
        projectName: 'Mahindra ICE PoC',
        notes: 'with NATRAX',
        kind: MusterKind.other,
        item: '  Conference hall ',
        quantity: qty,
        rate: rate,
      );

  test('an other entry draws no PO and consumes no days', () {
    expect(MusterKind.other.poCategory, '');
    expect(MusterKind.other.isHeadCounted, isFalse);
    expect(entry().daysConsumed, 0);
  });

  test('amount is quantity times rate, and unknown without a rate', () {
    expect(entry(qty: 26, rate: 125).amount, 3250);
    expect(entry(qty: 26).amount, isNull);
  });

  test('it round-trips through muster_entries', () {
    final json = entry(qty: 2, rate: 11000).toEntryJson();
    expect(json['entry_date'], '2026-10-21');
    expect(json['item'], 'Conference hall');
    expect(json['po_number'], isNull, reason: 'no PO is stored as null');
    final back = MusterDay.fromEntryJson({...json, 'id': 'x'});
    expect(back.kind, MusterKind.other);
    expect(back.item, 'Conference hall');
    expect(back.quantity, 2);
    expect(back.rate, 11000);
    expect(back.amount, 22000);
    expect(back.projectName, 'Mahindra ICE PoC');
  });

  test('the kind parses from its name', () {
    expect(MusterKindX.parse('other'), MusterKind.other);
    expect(MusterKind.other.label, 'Other');
  });
}

/// 30 Nov 2026: "Extend to today" sent 11–30 Nov with 11–17 Nov already on
/// the PO and 4 days left. The 4 that "fit" must be the first 4 NEW days.
void _splitTests() {
  final recorded = {
    for (final d in ['2026-11-11', '2026-11-12', '2026-11-13', '2026-11-16', '2026-11-17']) d: 1,
  };
  final stretch = {
    ...recorded.keys,
    for (final d in [18, 19, 20, 23, 24, 25, 26, 27, 30]) '2026-11-$d',
  };

  test('days already on the PO are not counted as new usage', () {
    final s = MusterService.splitBooking(
        days: stretch, headCount: 1, daysLeft: 4, recordedOnPo: recorded);
    expect(s.again, recorded.keys.toSet());
    expect(s.fits, ['2026-11-18', '2026-11-19', '2026-11-20', '2026-11-23']);
    expect(s.rest, ['2026-11-24', '2026-11-25', '2026-11-26', '2026-11-27', '2026-11-30']);
  });

  test('a booking that fits leaves nothing to roll over', () {
    final s = MusterService.splitBooking(
        days: {'2026-11-18', '2026-11-19'}, headCount: 1, daysLeft: 4, recordedOnPo: recorded);
    expect(s.rest, isEmpty);
    expect(s.fits.length, 2);
  });

  test('raising the head count on recorded days uses up room', () {
    // 2 → 2 people on two recorded days uses 2 of the 4 left; 1 new day of 2 people fits.
    final s = MusterService.splitBooking(
        days: {'2026-11-16', '2026-11-17', '2026-11-18', '2026-11-19'},
        headCount: 2, daysLeft: 4, recordedOnPo: recorded);
    expect(s.fits, ['2026-11-18']);
    expect(s.rest, ['2026-11-19']);
  });

  test('an exhausted PO fits nothing new', () {
    final s = MusterService.splitBooking(
        days: {'2026-11-18'}, headCount: 1, daysLeft: 0, recordedOnPo: const {});
    expect(s.fits, isEmpty);
    expect(s.rest, ['2026-11-18']);
  });
}
