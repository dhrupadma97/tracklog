// MOICARS PO 8242443273 cancelled (the owner, 10 Dec 2026): "dont book the
// days consider as a pending and waiting for PO". A cancelled PO is closed
// everywhere, the next manpower day never books on it, and with no PO left
// the day is kept on the "Waiting for PO" stand-in, still priced.
import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/services/dashboard_insights.dart';
import 'package:tracklog/services/muster_service.dart';

ManpowerPosition _pos(String po, double contracted, int mustered,
        {double opening = 0, String status = 'active', DateTime? from}) =>
    ManpowerPosition(
      poNumber: po,
      daysContracted: contracted,
      ratePerDay: 1800,
      manDaysOpening: opening,
      manDaysMustered: mustered,
      manDaysInvoiced: 0,
      validFrom: from,
      status: status,
    );

void main() {
  test('cancelled is a closed status, as used and closed are', () {
    for (final s in ['cancelled', 'Cancelled ', 'closed', 'used', 'exhausted']) {
      expect(isClosedPoStatus(s), isTrue, reason: s);
      expect(PoBudget.isClosedStatus(s), isTrue, reason: s);
    }
    for (final s in ['active', 'upcoming', '', null]) {
      expect(isClosedPoStatus(s), isFalse, reason: '$s');
    }
  });

  group('the next manpower PO', () {
    // As on 10 Dec 2026 once 8242443273 is cancelled and its 14 days moved
    // to Waiting for PO: the two older MOICARS POs are full.
    final full356 = _pos('8242356330', 38, 10, opening: 28);
    final full275 = _pos('8242399275', 60, 60, from: DateTime(2026, 8, 13));

    test('never a cancelled PO, however many days it has left', () {
      final cancelled = _pos('8242443273', 60, 0, status: 'cancelled');
      expect(cancelled.isClosed, isTrue);
      expect(cancelled.isExhausted, isFalse, reason: '60 days unused');
      expect(MusterService.instance.nextManpowerPo([full356, full275, cancelled]), isNull);
      // The same PO still active is the next one, as before.
      expect(MusterService.instance.nextManpowerPo([full356, full275, _pos('8242443273', 60, 0)]),
          '8242443273');
    });

    test('a closed or used PO is skipped too; a new active one is picked', () {
      final next = _pos('8242500000', 60, 0, from: DateTime(2027, 1, 1));
      expect(
          MusterService.instance.nextManpowerPo([
            _pos('8242000001', 60, 0, status: 'closed'),
            _pos('8242000002', 60, 0, status: 'used'),
            next,
          ]),
          '8242500000');
    });
  });

  test('a waiting day is priced at the latest manpower PO day rate', () {
    expect(MusterService.waitingDayRate({'8242356330': 1800, '8242443273': 1800}), 1800);
    expect(MusterService.waitingDayRate({'8242356330': 1800, '8242500000': 2000}), 2000,
        reason: 'the newest PO');
    expect(MusterService.waitingDayRate({'8242356330': 1800, '8242500000': 0}), 1800,
        reason: 'a PO with no day count has no rate');
    expect(MusterService.waitingDayRate({kWaitingForPo: 9999, '8242356330': 1800}), 1800);
    expect(MusterService.waitingDayRate({}), 0);
  });

  test('labels', () {
    expect(musterPoLabel(kWaitingForPo), 'Waiting for PO');
    expect(musterPoLabel(' 8242399275 '), 'PO 8242399275');
    expect(musterPoLabel(''), 'no PO');
    expect(MusterService.waitingPoRow['po_number'], kWaitingForPo);
  });

  test('a cancelled track PO is not in the PO budget', () {
    final b = PoBudget.build(
      pos: [
        {'po_number': '8242440093', 'total_po_value': 5000000, 'tax_amount': 0,
         'category': 'track_booking', 'po_status': 'active'},
        {'po_number': '8242999999', 'total_po_value': 1000000, 'tax_amount': 0,
         'category': 'track_booking', 'po_status': 'cancelled'},
      ],
      invoices: const [],
      natraxByMonth: const {},
      now: DateTime(2026, 12, 10),
    );
    expect(b.openPos, ['8242440093']);
    expect(b.value, 5000000);
  });
}
