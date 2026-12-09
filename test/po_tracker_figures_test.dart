import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/po_tracker_screen/po_tracker_figures.dart';
import 'package:tracklog/presentation/session_history_screen/dashboard_panels.dart';
import 'package:tracklog/services/billing_baseline.dart';
import 'package:tracklog/services/dashboard_insights.dart';
import 'package:tracklog/services/invoice_service.dart';
import 'package:tracklog/services/muster_service.dart';

/// The PO Tracker's own arithmetic and wording (po_tracker_figures.dart),
/// on rows shaped like the real ones on 9 Dec 2026: the Projects page shows
/// open track POs left ₹58,56,566, ₹7,75,125 logged but not billed
/// (Nov–Dec 2026, ₹95,000 of it workshop), ₹50,81,441 free, run-out late
/// May 2027, and a next PO of ₹55,00,000 to raise by about 5 May 2027.

final _now = DateTime(2026, 12, 9);

final _pos = <Map<String, dynamic>>[
  {'po_number': '8242356330', 'category': 'manpower', 'po_status': 'used', 'total_po_value': 68400, 'tax_amount': 0},
  {'po_number': '8242399275', 'category': 'manpower', 'po_status': 'active', 'total_po_value': 108000, 'tax_amount': 19440},
  {'po_number': '8242443273', 'category': 'manpower', 'po_status': 'upcoming', 'total_po_value': 180000, 'tax_amount': 0},
  {'po_number': '8242300001', 'category': 'track_booking', 'po_status': 'used', 'total_po_value': 1799712, 'tax_amount': 0},
  {'po_number': '8242348442', 'category': 'track_booking', 'po_status': 'active', 'total_po_value': 2247163, 'tax_amount': 0},
  {'po_number': '8242390552', 'category': 'track_booking', 'po_status': 'active', 'total_po_value': 2491800, 'tax_amount': 0},
  {'po_number': '8242440093', 'category': 'track_booking', 'po_status': 'active', 'total_po_value': 5000000, 'tax_amount': 0},
  {'po_number': '9000000001', 'category': 'instrumentation', 'po_status': 'active', 'total_po_value': 85000, 'tax_amount': 0},
];

NatraxInvoice _inv(String no, String po, double total, {String? month}) =>
    NatraxInvoice(
      id: no,
      invoiceNumber: no,
      projectName: 'Mahindra EV PoC',
      poNumber: po,
      periodMonth: month,
      amountExclGst: total,
      totalAmount: total,
    );

final _invoices = [
  _inv('M-1', '8242356330', 34200),
  _inv('M-2', '8242356330', 34200),
  _inv('M-3', '8242399275', 18000),
  _inv('INV/26-27/388', '8242300001', 1799712, month: '2026-05'),
  _inv('INV/26-27/467', '8242348442', 1923997, month: '2026-08'),
  _inv('INV/26-27/802', '8242390552', 772350, month: '2026-09'),
  _inv('INV/26-27/990', '8242390552', 1186050, month: '2026-10'),
];

PoBudget _budget({double nov = 625125}) => PoBudget.build(
      pos: _pos,
      invoices: [
        for (final i in _invoices)
          PoInvoice(
              poNumber: i.poNumber!, total: i.totalAmount, periodMonth: i.periodMonth),
      ],
      natraxByMonth: {
        '2026-09': 983900,
        '2026-10': 1147325,
        '2026-11': nov,
        '2026-12': 150000,
      },
      workshopAccrualByMonth: const {'2026-11': 70000, '2026-12': 25000},
      now: _now,
    );

const _upcoming = ['Hyundai Bayon', 'Tata Sierra EV'];

void main() {
  group('GST: which rate a figure carries', () {
    test('an invoiced month keeps the 18% history rate; anything else is nil', () {
      expect(gstRateFor(invoiced: true), BillingBaseline.gstRate);
      expect(gstRateFor(invoiced: true), 0.18);
      expect(gstRateFor(invoiced: false), BillingBaseline.currentGstRate);
      expect(gstRateFor(invoiced: false), 0.0);
      expect(withGst(100000, invoiced: true), closeTo(118000, 0.001));
      expect(withGst(100000, invoiced: false), 100000);
    });

    test('carried extras on no invoice: ₹4,32,519, no longer ₹5,10,372', () {
      expect(carriedExtrasTotal('Mahindra EV PoC'), 432519);
      // What the screen showed before 9 Dec 2026, at the history rate.
      expect(BillingBaseline.extrasTotal('Mahindra EV PoC') * (1 + BillingBaseline.gstRate),
          closeTo(510372.42, 0.01));
      expect(carriedExtrasTotal('Tata Harrier EV PoC'), 0);
    });

    test('a baseline month not billed yet carries no GST', () {
      // May's 1,76,575 ex-GST, were its invoice missing: 2,08,358.50 before.
      expect(notYetBilledTotal(const [176575]), 176575);
      expect(notYetBilledTotal(const [193605, 176575]), 370180);
      expect(notYetBilledTotal(const []), 0);
    });

    test('billed months still reconcile at the rate their invoices charged', () {
      final months = BillingBaseline.forProject('Mahindra EV PoC');
      // March and April against INV/25-26/1869 and INV/26-27/205: only
      // Tally's 10 paise of round-off, as billing_maths_test pins it.
      expect(
          invoicedMonthsVariance(
            months: months,
            invoicedByMonth: const {'2026-03': 228454.0, '2026-04': 1371691.0},
            exclGstOf: (m) => m.exclGst,
          ),
          closeTo(0.10, 0.01));
      // A month without an invoice adds nothing to the difference.
      expect(
          invoicedMonthsVariance(
              months: months, invoicedByMonth: const {}, exclGstOf: (m) => m.exclGst),
          0);
      // A programme with no month figures has nothing to compare.
      expect(BillingBaseline.forProject('Tata Harrier EV PoC'), isEmpty);
    });
  });

  group('one PO', () {
    test('used up: marked so, or ₹1 or less left; no value is unknown', () {
      expect(poIsSpent({'po_status': 'used', 'total_po_value': 100}, 0), isTrue);
      expect(poIsSpent({'po_status': 'Closed ', 'total_po_value': 100}, 0), isTrue);
      expect(poIsSpent({'po_status': 'active', 'total_po_value': 100}, 99.5), isTrue);
      expect(poIsSpent({'po_status': 'active', 'total_po_value': 100}, 98), isFalse);
      expect(poIsSpent({'po_status': 'active', 'total_po_value': 0}, 5000), isFalse);
      expect(poValueOf({'total_po_value': 108000, 'tax_amount': 19440}), 127440);
    });

    test('open POs lead, least left first; used-up ones follow', () {
      final byPo = invoicesByPo(_invoices);
      final track = _pos.where((p) => poGroupOf(p) == 'track').toList();
      final split = splitOpenAndUsedUp(track, byPo);
      expect(split.open.map(poNumberOf), ['8242348442', '8242390552', '8242440093']);
      expect(split.usedUp.map(poNumberOf), ['8242300001']);
      expect(invoicedOn(byPo, '8242390552'), 1958400);
      expect(invoicedOn(byPo, 'nope'), 0);
    });

    test('workshop is labelled accrued, worst case', () {
      const w = WorkshopPosition(
          poNumber: '8242390552', daysRecorded: 19, ratePerDay: 5000, poValue: 2491800);
      expect(workshopAccruedLine(w),
          'Workshop: 19 days in the muster · ₹95,000 accrued at ₹5,000 a day, worst case');
    });
  });

  group('the two tiles', () {
    final byPo = invoicesByPo(_invoices);

    test('track & workshop: left agrees with the Projects page to the rupee', () {
      final s = TrackSummary.build(pos: _pos, byPo: byPo, workshop: const [
        WorkshopPosition(poNumber: '8242390552', daysRecorded: 19, ratePerDay: 5000, poValue: 2491800),
      ]);
      final b = _budget();
      expect(s.openCount, 3);
      expect(s.moneyLeft, 5856566);
      expect(s.moneyLeft, b.left, reason: 'same rows, same rule, same figure');
      expect(inrFull(s.moneyLeft), '₹58,56,566');
      // Invoiced so far counts the used-up PO's invoices too.
      expect(s.invoiced, 1799712 + 1923997 + 772350 + 1186050);
      expect(s.workshopDays, 19);
    });

    test('manpower: days left only from POs whose days are recorded', () {
      final s = ManpowerSummary.build(
        pos: _pos,
        byPo: byPo,
        positions: const [
          ManpowerPosition(
              poNumber: '8242356330', daysContracted: 38, ratePerDay: 1800,
              manDaysOpening: 28, manDaysMustered: 10, manDaysInvoiced: 38),
          ManpowerPosition(
              poNumber: '8242399275', daysContracted: 60, ratePerDay: 1800,
              manDaysOpening: 0, manDaysMustered: 22, manDaysInvoiced: 10),
          // Upcoming, days not set yet: money counts, days do not.
          ManpowerPosition(
              poNumber: '8242443273', daysContracted: 0, ratePerDay: 0,
              manDaysOpening: 0, manDaysMustered: 0, manDaysInvoiced: 0),
        ],
        nextPo: '8242399275',
      );
      expect(s.openCount, 2);
      expect(s.daysLeft, 38);
      expect(s.daysUnbilled, 12);
      expect(s.moneyLeft, 127440 - 18000 + 180000);
      expect(s.invoiced, 68400 + 18000);
      expect(s.nextPo, '8242399275');
      expect(dayCount(1), '1 day');
      expect(dayCount(12), '12 days');
      expect(poCount(1), '1 PO');
      expect(poCount(3), '3 POs');
    });

    test('no manpower PO with its days: no days figure', () {
      final s = ManpowerSummary.build(pos: _pos, byPo: byPo, positions: const []);
      expect(s.daysLeft, isNull);
    });
  });

  group('words from the shared budget', () {
    test('run-out said to a third of a month', () {
      expect(roughDate(DateTime(2027, 5, 5)), 'early May 2027');
      expect(roughDate(DateTime(2027, 5, 15)), 'mid May 2027');
      expect(roughDate(DateTime(2027, 5, 26)), 'late May 2027');
      expect(monthShort('2026-11'), 'Nov');
      expect(monthShort('junk'), 'junk');
    });

    test('logged not billed, workshop worst case, free, run-out', () {
      final b = _budget();
      expect(b.unbilled, 775125);
      expect(b.free, 5081441);
      final w = TrackBudgetWords.of(b);
      expect(w.unbilledWhen, 'Nov–Dec 2026');
      expect(w.workshopNote,
          'incl. ₹95,000 workshop at ₹5,000 a day: accrued, worst case');
      expect(w.freeLabel, 'Free once that is billed');
      expect(w.runOut,
          'Runs out about late May 2027, at ₹9,18,783 a month (Sep–Nov average).');
      expect(w.runOutIsWarning, isFalse);
    });

    test('the next PO: ask, raise-by and the copied working agree', () {
      final b = _budget();
      final f = PoForecast.build(budget: b, upcoming: _upcoming);
      final w = NextPoWords.of(f, b);
      expect(w.ask, '₹55,00,000');
      expect(w.when, 'raise by about 5 May 2027 (3 weeks before it runs out)');
      expect(w.basis,
          '6 months of running work + 2 vehicles (Hyundai Bayon, Tata Sierra EV) '
          'still to come, less what is free. Copy has the working.');
      // The Copy button's text says the same figures.
      final copied = nextPoRequestText(f, b);
      expect(copied, contains('PO value sought ₹55,00,000'));
      expect(copied, contains('Raise by about 5 May 2027'));
      expect(copied, contains('Total left ₹58,56,566, of which ₹7,75,125'));
    });

    test('short of cover: said plainly, raise now', () {
      final b = _budget(nov: 6251250);
      expect(b.isShort, isTrue);
      final w = TrackBudgetWords.of(b);
      expect(w.freeLabel, 'Short once that is billed');
      expect(w.runOut, startsWith('Logged work is already '));
      expect(w.runOutIsWarning, isTrue);
      final nw = NextPoWords.of(PoForecast.build(budget: b, upcoming: _upcoming), b);
      expect(nw.when, 'raise it now');
    });

    test('plenty left: no PO needed', () {
      final b = _budget(nov: 0);
      final f = PoForecast.build(budget: b, upcoming: const []);
      expect(f.isNeeded, isFalse);
      final w = NextPoWords.of(f, b);
      expect(w.ask, isNull);
      expect(w.when, 'No new PO needed within 6 months on these figures.');
      expect(w.basis, '6 months of running work fit in what is free.');
    });
  });
}
