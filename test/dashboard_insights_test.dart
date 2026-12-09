import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/services/dashboard_insights.dart';
import 'package:tracklog/services/muster_service.dart';
import 'package:tracklog/services/project_catalog.dart';
import 'package:tracklog/services/spend_breakdown_service.dart';

Map<String, dynamic> _s(String id, String project, String code, double cost,
        String start, {String status = 'completed'}) =>
    {
      'id': id,
      'project_name': project,
      'track_code': code,
      'total_cost': cost,
      'started_at': start,
      'session_status': status,
    };

Map<String, dynamic> _svc(String sid, String name, double qty, double cost) =>
    {'session_id': sid, 'service_name': name, 'quantity': qty, 'total_cost': cost};

double _sum(Map<String, double> m) => m.values.fold(0.0, (s, v) => s + v);

void main() {
  group('catalogue: Sonet is now the Bayon, and the Sierra.ev is added', () {
    test('Hyundai Bayon replaces the Kia Sonet, still upcoming ICE', () {
      final bayon = ProjectCatalog.byKey('Hyundai Bayon PoC')!;
      expect(bayon.vehicle, 'Hyundai Bayon');
      expect(bayon.powertrain, Powertrain.ice);
      expect(bayon.status, ProgrammeStatus.upcoming);
      expect(ProjectCatalog.byKey('kia sonet poc'), isNull);
      expect(ProjectCatalog.displayNames, isNot(contains('Kia Sonet PoC')));
    });

    test('Tata Sierra EV PoC is an upcoming BEV in every picker', () {
      final sierra = ProjectCatalog.byKey('tata sierra ev poc')!;
      expect(sierra.displayName, 'Tata Sierra EV PoC');
      expect(sierra.vehicle, 'Tata Sierra.ev QWD');
      expect(sierra.powertrain, Powertrain.bev);
      expect(sierra.status, ProgrammeStatus.upcoming);
      expect(ProjectCatalog.displayNames, contains('Tata Sierra EV PoC'));
      expect(ProjectCatalog.builtIn.length, 5);
    });
  });

  group('spend by month adds up to the card total', () {
    final b = SpendBreakdown.build(
      sessions: [
        _s('e1', 'General', 'T3W', 966000, '2026-04-10T10:00:00'),
        _s('e2', '', 'T2', 133000, '2026-03-20T10:00:00'),
        _s('i1', 'Mahindra ICE PoC', 'T16', 36000, '2026-10-07T12:13:00'),
        _s('i2', 'Mahindra ICE PoC', 'MISC', 0, '2026-11-08T08:00:00'),
        _s('h1', 'Tata Harrier EV PoC', 'T1', 50000, '2026-11-02T08:00:00'),
        _s('x', 'Mahindra ICE PoC', 'T1', 50000, '2026-11-09T08:00:00',
            status: 'cancelled'),
      ],
      services: [
        _svc('i2', 'Refreshment / Lunch', 10, 1250),
        _svc('i2', 'Universal EV Charger', 46, 1150),
        _svc('x', 'Refreshment / Lunch', 99, 9999),
      ],
      charges: {
        'Mahindra ICE PoC': const ProjectCharges(
          manpowerCost: 66600,
          manDays: 37,
          workshopCost: 95000,
          workshopDays: 19,
          manpowerByMonth: {'2026-10': 36000, '2026-11': 30600},
          workshopByMonth: {'2026-10': 50000, '2026-11': 45000},
          deadWeightCost: 2000,
          deadWeightDays: 1,
          deadWeightByMonth: {'2026-11': 2000},
        ),
      },
    );

    test('every row: months + unsplit == total, to the rupee', () {
      for (final r in b.rows) {
        expect(_sum(r.byMonth) + r.unsplit, closeTo(r.total, 0.001),
            reason: r.project);
      }
    });

    test('ICE splits by month and nothing is left unsplit', () {
      final ice = b.rowFor('Mahindra ICE PoC')!;
      expect(ice.byMonth, {
        '2026-10': 36000 + 36000 + 50000,
        '2026-11': 1250 + 1150 + 30600 + 45000 + 2000,
      });
      expect(ice.unsplit, closeTo(0, 0.001));
      expect(ice.total, 36000 + 2400 + 66600 + 95000 + 2000);
    });

    test('NATRAX months leave out MOICARS manpower and dead weight', () {
      final ice = b.rowFor('Mahindra ICE PoC')!;
      expect(ice.natraxByMonth, {
        '2026-10': 36000 + 50000,
        '2026-11': 1250 + 1150 + 45000,
      });
      expect(b.natraxByMonth['2026-11'], 1250 + 1150 + 45000 + 50000);
    });

    test('the worst-case workshop accrual is the muster workshop, by month', () {
      final ice = b.rowFor('Mahindra ICE PoC')!;
      expect(ice.workshopAccrualByMonth, {'2026-10': 50000, '2026-11': 45000});
      // Mahindra EV's workshop is pinned to its invoices: no accrual.
      expect(b.rowFor('Mahindra EV PoC')!.workshopAccrualByMonth, isEmpty);
      expect(b.workshopAccrualByMonth, {'2026-10': 50000, '2026-11': 45000});
    });

    test('Mahindra EV: track and pinned workshop by month, accessories unsplit', () {
      final ev = b.rowFor('Mahindra EV PoC')!;
      expect(ev.byMonth['2026-03'], 133000 + 55000);
      expect(ev.byMonth['2026-04'], 966000 + 150000);
      // 2,15,219 of workbook accessories and the 40,000 "Workshop - May
      // 2026" extra carry no month.
      expect(ev.unsplit, closeTo(215219 + 40000, 0.001));
    });
  });

  group('spend trend', () {
    final now = DateTime(2026, 12, 8);
    final months = {
      '2026-07': 10.0,
      '2026-09': 100.0,
      '2026-10': 200.0,
      '2026-11': 250.0,
      '2026-12': 40.0,
    };

    test('a live programme compares the last two complete months', () {
      final t = SpendTrend.of(months, now: now, live: true);
      expect(t.months, ['2026-07', '2026-08', '2026-09', '2026-10', '2026-11', '2026-12']);
      expect(t.values, [10, 0, 100, 200, 250, 40]);
      expect(t.headlineMonth, '2026-11');
      expect(t.headline, 250);
      expect(t.compareMonth, '2026-10');
      expect(t.change, closeTo(0.25, 1e-9));
      expect(t.soFar, 40);
    });

    test('a closed programme ends at its last month with spend, captioned by its peak', () {
      final t = SpendTrend.of({'2026-03': 5, '2026-04': 9, '2026-05': 3},
          now: now, live: false);
      expect(t.months.last, '2026-05');
      expect(t.months.first, '2025-12');
      expect(t.headlineMonth, '2026-04');
      expect(t.headline, 9);
      expect(t.change, isNull);
      expect(t.soFar, 0);
    });

    test('Mahindra EV (real figures): stray small entries do not move the window', () {
      // Sessions, services and muster as logged on 8 Dec 2026: the work ran
      // Mar-May; Sep/Oct carry one ₹1,150 line each, Nov four man-days.
      final t = SpendTrend.of({
        '2026-03': 188000,
        '2026-04': 1116000,
        '2026-05': 173500,
        '2026-09': 1150,
        '2026-10': 1150,
        '2026-11': 7200,
      }, now: now, live: false);
      expect(t.months, ['2025-12', '2026-01', '2026-02', '2026-03', '2026-04', '2026-05']);
      expect(t.headlineMonth, '2026-04');
      expect(t.headline, 1116000);
    });

    test('no spend: empty, and no percentage from zero', () {
      final t = SpendTrend.of(const {}, now: now, live: true);
      expect(t.isEmpty, isTrue);
      expect(t.change, isNull);
    });
  });

  group('programme timeline', () {
    final now = DateTime(2026, 12, 8, 15);
    final t = ProgrammeTimeline.build(
      programmes: [
        TimelineProgramme(
            key: 'mahindra ev poc',
            name: 'Mahindra EV PoC',
            status: ProgrammeStatus.completed,
            completedOn: DateTime(2026, 6, 30)),
        const TimelineProgramme(
            key: 'mahindra ice poc',
            name: 'Mahindra ICE PoC',
            status: ProgrammeStatus.active),
        const TimelineProgramme(
            key: 'hyundai bayon poc',
            name: 'Hyundai Bayon PoC',
            status: ProgrammeStatus.upcoming),
        const TimelineProgramme(
            key: 'tata harrier ev poc',
            name: 'Tata Harrier EV PoC',
            status: ProgrammeStatus.paused),
      ],
      sessions: [
        _s('a', 'General', 'T3W', 1, '2026-03-12T09:00:00'),
        _s('b', '', 'T2', 1, '2026-04-02T09:00:00'),
        _s('c', 'Mahindra EV PoC', 'T2', 1, '2026-04-20T09:00:00'),
        _s('d', 'Mahindra EV PoC', 'T2', 1, '2026-05-25T09:00:00'),
        _s('e', 'Mahindra ICE PoC', 'T16', 1, '2026-09-01T09:00:00'),
        _s('f', 'Mahindra ICE PoC', 'MISC', 0, '2026-08-01T09:00:00'),
        _s('g', 'Mahindra ICE PoC', 'T1', 1, '2026-08-15T09:00:00',
            status: 'active'),
        _s('h', 'Tata Harrier EV PoC', 'T1', 1, '2026-08-20T09:00:00',
            status: 'warning'),
        _s('i', 'Tata Harrier EV PoC', 'T1', 1, '2026-10-30T09:00:00'),
      ],
      now: now,
    );

    TimelineRow row(String key) => t.rows.firstWhere((r) => r.key == key);

    test('rows run oldest start first, not-started last', () {
      expect(t.rows.map((r) => r.key).toList(), [
        'mahindra ev poc',
        'mahindra ice poc', // 1 Aug, its MISC day
        'tata harrier ev poc', // 20 Aug
        'hyundai bayon poc',
      ]);
    });

    test('empty and General sessions count as Mahindra EV', () {
      expect(row('mahindra ev poc').sessionsByMonth,
          {'2026-03': 1, '2026-04': 2, '2026-05': 1});
      expect(row('mahindra ev poc').sessions, 4);
      expect(row('mahindra ev poc').busiestMonth, 2);
      // Each month's block covers its worked days, not the whole month.
      final apr = row('mahindra ev poc').daysByMonth['2026-04']!;
      expect(apr.first, DateTime(2026, 4, 2));
      expect(apr.last, DateTime(2026, 4, 20));
    });

    test('closed ends at the later of last session and completion date', () {
      expect(row('mahindra ev poc').barEnd, DateTime(2026, 6, 30));
    });

    // Active ran to today until 9 Dec 2026. This one last ran on 1 Sep, so it
    // is idle now and stops there; a running row's reach to today is in the
    // idle group below.
    test('idle active stops at its last run; MISC counts as on the cards, unfinished does not', () {
      final ice = row('mahindra ice poc');
      expect(ice.firstSession, DateTime(2026, 8, 1));
      expect(ice.idle, isTrue);
      expect(ice.barEnd, DateTime(2026, 9, 1));
      expect(ice.sessions, 2);
      expect(ice.sessionsByMonth, {'2026-08': 1, '2026-09': 1});
    });

    test('paused stops at its last session; warning sessions count', () {
      final h = row('tata harrier ev poc');
      expect(h.firstSession, DateTime(2026, 8, 20));
      expect(h.barEnd, DateTime(2026, 10, 30));
      expect(h.sessions, 2);
    });

    test('upcoming has no dates and the axis leaves room after today', () {
      expect(row('hyundai bayon poc').hasStarted, isFalse);
      expect(row('hyundai bayon poc').barEnd, isNull);
      expect(t.from, DateTime(2026, 3));
      expect(t.to, DateTime(2027, 3));
      expect(t.months.first, '2026-03');
      expect(t.months.last, '2027-02');
      expect(t.position(DateTime(2026, 3)), 0);
      expect(t.position(DateTime(2027, 3)), 1);
    });

    test('the axis never reaches back more than eleven months before this one', () {
      final later = ProgrammeTimeline.build(
        programmes: const [
          TimelineProgramme(
              key: 'mahindra ice poc', name: 'Mahindra ICE PoC', status: ProgrammeStatus.active),
        ],
        sessions: [_s('e', 'Mahindra ICE PoC', 'T16', 1, '2026-09-01T09:00:00')],
        now: DateTime(2028, 2, 10),
      );
      expect(later.from, DateTime(2027, 3));
      expect(later.months.length, 12 + 2);
      // Its first session is before the axis: it starts at the left edge.
      expect(later.position(later.rows.single.firstSession!), 0);
    });
  });

  group('PO budget', () {
    final now = DateTime(2026, 12, 8);
    final pos = [
      // Open track PO: 50,00,000, 18,00,000 invoiced.
      {'po_number': '552', 'total_po_value': 5000000, 'tax_amount': 0,
       'category': 'track_booking', 'po_status': 'active'},
      // Superseded: fully invoiced though still marked active.
      {'po_number': '442', 'total_po_value': 1000000, 'tax_amount': 180000,
       'category': 'track_booking', 'po_status': 'active'},
      // Marked used: out of the pool whatever it says.
      {'po_number': '330', 'total_po_value': 900000, 'tax_amount': 0,
       'category': 'workshop', 'po_status': 'used'},
      {'po_number': 'M1', 'total_po_value': 108000, 'tax_amount': 0,
       'category': 'manpower', 'po_status': 'active'},
    ];
    final invoices = [
      PoInvoice(poNumber: '552', total: 1000000, periodMonth: '2026-08'),
      PoInvoice(poNumber: '552', total: 800000, invoiceDate: DateTime(2026, 10, 29)),
      PoInvoice(poNumber: '442', total: 1180000, periodMonth: '2026-05'),
      // A manpower invoice for a later month must not move "last billed".
      PoInvoice(poNumber: 'M1', total: 18000, periodMonth: '2026-11'),
    ];
    final natrax = {
      '2026-08': 900000.0,
      '2026-09': 700000.0,
      '2026-10': 400000.0,
      '2026-11': 500000.0,
      '2026-12': 60000.0,
    };
    final b = PoBudget.build(
      pos: pos,
      invoices: invoices,
      natraxByMonth: natrax,
      now: now,
      manpower: const [
        ManpowerPosition(
          poNumber: 'M1',
          daysContracted: 60,
          ratePerDay: 1800,
          manDaysOpening: 0,
          manDaysMustered: 18,
          manDaysInvoiced: 10,
        ),
      ],
      nextManpowerPo: 'M1',
    );

    test('only open track & workshop POs are in the pool', () {
      expect(b.openPos, ['552']);
      expect(b.value, 5000000);
      expect(b.invoiced, 1800000);
      expect(b.left, 3200000);
    });

    test('an invoice with no period settles the month before its date', () {
      expect(const PoInvoice(poNumber: 'x', total: 0).billedMonth, isNull);
      expect(PoInvoice(poNumber: 'x', total: 0, invoiceDate: DateTime(2026, 1, 5))
          .billedMonth, '2025-12');
      expect(b.lastBilledMonth, '2026-09');
    });

    test('logged after the last billed month is committed, not yet drawn', () {
      expect(b.unbilledMonths, ['2026-10', '2026-11', '2026-12']);
      expect(b.unbilled, 400000 + 500000 + 60000);
      expect(b.free, 3200000 - 960000);
      expect(b.isShort, isFalse);
    });

    test('a month billed out of order does not settle the months before it', () {
      // November is invoiced, October is not: October is still owed. The
      // old "after the last billed month" rule called it billed.
      final o = PoBudget.build(
        pos: [pos.first],
        invoices: [
          PoInvoice(poNumber: '552', total: 1000000, periodMonth: '2026-09'),
          PoInvoice(poNumber: '552', total: 500000, periodMonth: '2026-11'),
        ],
        natraxByMonth: natrax,
        workshopAccrualByMonth: const {'2026-10': 45000, '2026-11': 40000, '2026-12': 10000},
        now: now,
      );
      expect(o.lastBilledMonth, '2026-11');
      expect(o.unbilledMonths, ['2026-08', '2026-10', '2026-12']);
      expect(o.unbilled, 900000 + 400000 + 60000);
      // November's workshop is billed; only Oct and Dec are worst case.
      expect(o.unbilledWorkshop, 45000 + 10000);
    });

    test('real figures, 8 Dec 2026: Nov-Dec not billed, ₹7,75,125', () {
      // The track POs and the track invoices as recorded, and NATRAX spend
      // by month as the dashboard and an independent probe both work it out.
      final r = PoBudget.build(
        pos: [
          {'po_number': '8242348442', 'total_po_value': 2247163, 'tax_amount': 0,
           'category': 'track_booking', 'po_status': 'active'},
          {'po_number': '8242440093', 'total_po_value': 5000000, 'tax_amount': 0,
           'category': 'track_booking', 'po_status': 'active'},
          {'po_number': '8242390552', 'total_po_value': 2491800, 'tax_amount': 0,
           'category': 'track_booking', 'po_status': 'active'},
        ],
        invoices: const [
          PoInvoice(poNumber: '8242348442', total: 228454, periodMonth: '2026-03'),
          PoInvoice(poNumber: '8242348442', total: 1371691, periodMonth: '2026-04'),
          PoInvoice(poNumber: '8242348442', total: 208359, periodMonth: '2026-05'),
          PoInvoice(poNumber: '8242348442', total: 115493, periodMonth: '2026-08'),
          PoInvoice(poNumber: '8242390552', total: 772350, periodMonth: '2026-09'),
          PoInvoice(poNumber: '8242390552', total: 1186050, periodMonth: '2026-10'),
        ],
        natraxByMonth: const {
          '2026-03': 188000, '2026-04': 1116000, '2026-05': 173500,
          '2026-08': 102875, '2026-09': 983900, '2026-10': 1147325,
          '2026-11': 625125, '2026-12': 150000,
        },
        now: now,
      );
      expect(r.left, 5856566);
      expect(r.unbilledMonths, ['2026-11', '2026-12']);
      expect(r.unbilled, 775125);
      expect(r.free, 5081441);

      // The next PO, worked by hand: 6 × 9,18,783.33 = 55,12,700 of running
      // work, 2 × 24,91,800 = 49,83,600 for the Bayon and Sierra, less
      // 50,81,441 free = 54,14,859 short; asked as 55,00,000. The free money
      // lasts 5.53 months = 168 days, to 25 May 2027; three weeks before (the
      // owner's lead time for a PO) is 4 May 2027.
      final f = PoForecast.build(budget: r, upcoming: const ['Hyundai Bayon', 'Tata Sierra EV']);
      expect(f.runningNeed, closeTo(5512700, 0.01));
      expect(f.upcomingNeed, 4983600);
      expect(f.need, closeTo(5414859, 0.01));
      expect(f.isNeeded, isTrue);
      expect(f.ask, 5500000);
      expect(r.runsOutAround, DateTime(2027, 5, 25));
      expect(f.raiseBy, DateTime(2027, 5, 4));
      // Per PO, oldest first, adding up to the total left.
      expect(r.openPoBalances.map((p) => (p.po, p.value - p.invoiced)).toList(), [
        ('8242348442', 323166.0),
        ('8242390552', 533400.0),
        ('8242440093', 5000000.0),
      ]);
      expect(f.freeAfterUpcoming, 5081441 - 4983600);
    });

    test('next PO: none needed when running work and arrivals fit', () {
      final f = PoForecast.build(budget: b, upcoming: const []);
      // b: 22,40,000 free, ₹5,33,333 a month → 6 months need 32,00,000.
      expect(f.isNeeded, isTrue);
      final roomy = PoForecast.build(budget: b, upcoming: const [], planningMonths: 3);
      expect(roomy.need, closeTo(1600000 - 2240000, 0.01));
      expect(roomy.isNeeded, isFalse);
      expect(roomy.ask, 0);
    });

    test('next PO: short now means raise now; no spend but arrivals that do not fit too', () {
      final short = PoBudget.build(
        pos: [pos.first],
        invoices: [PoInvoice(poNumber: '552', total: 4900000, periodMonth: '2026-07')],
        natraxByMonth: natrax,
        now: now,
      );
      expect(PoForecast.build(budget: short, upcoming: const []).raiseBy, short.asOf);
      final idle = PoBudget.build(
        pos: [pos.first],
        invoices: const [],
        natraxByMonth: const {},
        now: now,
      );
      final f = PoForecast.build(budget: idle, upcoming: const ['A', 'B', 'C']);
      expect(idle.runsOutAround, isNull);
      // 3 × 24,91,800 = 74,75,400 against 50,00,000 free.
      expect(f.raiseBy, idle.asOf);
      expect(f.ask, 2500000);
      expect(PoForecast.build(budget: idle, upcoming: const ['A']).raiseBy, isNull);
    });

    test('burn is the average of the last three complete months', () {
      expect(b.burnMonths, ['2026-09', '2026-10', '2026-11']);
      expect(b.burnPerMonth, closeTo((700000 + 400000 + 500000) / 3, 1e-6));
      expect(b.monthsLeft, closeTo(2240000 / (1600000 / 3), 1e-9));
      // 4.2 months of cover from 8 Dec 2026 lands in April 2027.
      expect(b.runsOutAround!.year, 2027);
      expect(b.runsOutAround!.month, 4);
    });

    test('manpower days left come from open manpower POs', () {
      expect(b.manpowerDaysLeft, 42);
      expect(b.nextManpowerPo, 'M1');
    });

    test('short of cover: no run-out date, flagged instead', () {
      final s = PoBudget.build(
        pos: [pos.first],
        invoices: [PoInvoice(poNumber: '552', total: 4900000, periodMonth: '2026-07')],
        natraxByMonth: natrax,
        now: now,
      );
      expect(s.left, 100000);
      expect(s.isShort, isTrue);
      expect(s.monthsLeft, 0);
      expect(s.runsOutAround, isNull);
    });

    test('shared rules the PO Tracker now reads', () {
      expect(PoBudget.isClosedStatus(' Used '), isTrue);
      expect(PoBudget.isClosedStatus('active'), isFalse);
      expect(PoBudget.groupOf('workshop'), 'track');
      expect(PoBudget.groupOf('track_booking'), 'track');
      expect(PoBudget.groupOf('manpower'), 'manpower');
      expect(PoBudget.groupOf(null), 'other');
    });
  });

  // The owner, 9 Dec 2026: "if any of the vehicle is not run more than 3
  // weeks consider that is idle".
  group('idle: active, no session for more than three weeks', () {
    final now = DateTime(2026, 12, 9, 18);

    test('day 21 is still running, day 22 is idle', () {
      expect(kIdleAfterDays, 21);
      expect(isIdleProgramme(ProgrammeStatus.active, DateTime(2026, 11, 18, 9), now), isFalse);
      expect(isIdleProgramme(ProgrammeStatus.active, DateTime(2026, 11, 17, 23), now), isTrue);
      expect(daysSince(DateTime(2026, 11, 17, 23), now), 22);
      // Mahindra ICE on the day this was asked: last session 15 Oct.
      expect(daysSince(DateTime(2026, 10, 15, 9), now), 55);
    });

    test('only an Active programme that has run can be idle', () {
      final old = DateTime(2026, 8, 1);
      expect(isIdleProgramme(ProgrammeStatus.paused, old, now), isFalse);
      expect(isIdleProgramme(ProgrammeStatus.upcoming, old, now), isFalse);
      expect(isIdleProgramme(ProgrammeStatus.completed, old, now), isFalse);
      expect(isIdleProgramme(ProgrammeStatus.active, null, now), isFalse);
    });

    test('on the timeline an idle row stops at its last session', () {
      final t = ProgrammeTimeline.build(
        programmes: const [
          TimelineProgramme(key: 'mahindra ice poc', name: 'Mahindra ICE PoC', status: ProgrammeStatus.active),
          TimelineProgramme(key: 'tata harrier ev poc', name: 'Tata Harrier EV PoC', status: ProgrammeStatus.active),
        ],
        sessions: [
          _s('a', 'Mahindra ICE PoC', 'T1', 1, '2026-10-15T09:00:00'),
          _s('b', 'Tata Harrier EV PoC', 'T1', 1, '2026-12-02T09:00:00'),
        ],
        now: now,
      );
      final ice = t.rows.firstWhere((r) => r.key == 'mahindra ice poc');
      final harrier = t.rows.firstWhere((r) => r.key == 'tata harrier ev poc');
      expect(ice.idle, isTrue);
      expect(ice.barEnd, DateTime(2026, 10, 15));
      expect(harrier.idle, isFalse);
      expect(harrier.barEnd, DateTime(2026, 12, 9));
    });
  });
}
