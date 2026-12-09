import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/muster_screen/muster_fill.dart';
import 'package:tracklog/services/day_note_service.dart';
import 'package:tracklog/services/muster_service.dart';

/// "Fill from sessions": which days a programme ran on the track with no
/// muster entry for it, and exactly what booking them writes. The rules come
/// from the billing-rules skill — attribution (empty/General is Mahindra EV),
/// billable statuses (completed + warning), one muster row per day/PO/kind,
/// and day notes (only not_logged means an entry is owed).
const harrier = 'Tata Harrier EV PoC';
const ice = 'Mahindra ICE PoC';
const ev = 'Mahindra EV PoC';

SessionDay s(String day, String? project,
        {String status = 'completed', String code = 'T3W', String venue = 'NATRAX'}) =>
    SessionDay(dateKey: day, projectName: project, status: status, trackCode: code, venue: venue);

MusterDay m(String day, String? project, MusterKind kind,
        {int heads = 1, String po = '8242399275'}) =>
    MusterDay(
      date: DateTime.parse(day),
      headCount: kind == MusterKind.manpower ? heads : 0,
      poNumber: kind == MusterKind.workshop ? MusterService.kCurrentTrackBookingPo : po,
      projectName: project,
      kind: kind,
    );

DayNote n(String day, String project, DayNoteReason reason, [String? comment]) =>
    DayNote(date: DateTime.parse(day), projectName: project, reason: reason, comment: comment);

final from = DateTime(2026, 8, 14);
final today = DateTime(2026, 12, 9);

FillScan scan(String programme, List<SessionDay> sessions,
        {List<MusterDay> muster = const [], List<DayNote> notes = const []}) =>
    findUnmusteredDays(
      programme: programme,
      sessions: sessions,
      muster: muster,
      notes: notes,
      from: from,
      today: today,
    );

List<String> keys(FillScan x) => x.days.map((d) => d.dateKey).toList();

void main() {
  group('attribution', () {
    test('an empty or General session belongs to Mahindra EV PoC only', () {
      final sessions = [s('2026-11-03', ''), s('2026-11-04', 'General'), s('2026-11-05', null)];
      expect(keys(scan(ev, sessions)), ['2026-11-05', '2026-11-04', '2026-11-03']);
      expect(scan(ice, sessions).days, isEmpty);
    });

    test('a programme sees only its own sessions, matched case-insensitively', () {
      final sessions = [s('2026-12-01', 'tata harrier ev poc'), s('2026-12-02', ice)];
      expect(keys(scan(harrier, sessions)), ['2026-12-01']);
      expect(keys(scan(ice, sessions)), ['2026-12-02']);
    });

    test('a muster row with an empty project counts as Mahindra EV PoC\'s', () {
      final x = scan(ev, [s('2026-11-03', '')], muster: [
        m('2026-11-03', null, MusterKind.manpower),
        m('2026-11-03', '', MusterKind.workshop),
      ]);
      expect(x.days, isEmpty, reason: 'fully mustered under EV');
      expect(x.heldElsewhere, isEmpty);
    });
  });

  group('which sessions count', () {
    test('completed and warning bill; active does not', () {
      final x = scan(harrier, [
        s('2026-12-01', harrier, status: 'completed'),
        s('2026-12-02', harrier, status: 'warning'),
        s('2026-12-03', harrier, status: 'active'),
        s('2026-12-04', harrier, status: 'Warning'),
      ]);
      expect(keys(x), ['2026-12-04', '2026-12-02', '2026-12-01']);
    });

    test('MISC containers and other venues are not NATRAX track days', () {
      final x = scan(harrier, [
        s('2026-12-01', harrier, code: 'MISC'),
        s('2026-12-02', harrier, venue: 'COASTT'),
        s('2026-12-03', harrier, venue: ''),
      ]);
      expect(keys(x), ['2026-12-03'], reason: 'a blank venue predates the column: NATRAX');
    });

    test('only days inside the window, and never after today', () {
      final x = scan(harrier, [
        s('2026-08-13', harrier),
        s('2026-08-14', harrier),
        s('2026-12-09', harrier),
        s('2026-12-10', harrier),
      ]);
      expect(keys(x), ['2026-12-09', '2026-08-14']);
    });

    test('sessions on one day collapse into one day, counted, tracks listed once', () {
      final x = scan(harrier, [
        s('2026-12-08', harrier, code: 'T3W'),
        s('2026-12-08', harrier, code: 'T1'),
        s('2026-12-08', harrier, code: 'T3W'),
      ]);
      expect(x.days.single.sessions, 3);
      expect(x.days.single.tracks, ['T1', 'T3W']);
    });
  });

  group('already on the muster', () {
    test('a day with both manpower and workshop is not listed', () {
      final x = scan(harrier, [s('2026-12-08', harrier)], muster: [
        m('2026-12-08', harrier, MusterKind.manpower),
        m('2026-12-08', harrier, MusterKind.workshop),
      ]);
      expect(x.days, isEmpty);
    });

    test('a day with manpower only is listed for its workshop', () {
      final d = scan(harrier, [s('2026-12-08', harrier)],
          muster: [m('2026-12-08', harrier, MusterKind.manpower)]).days.single;
      expect(d.hasManpower, isTrue);
      expect(d.manpowerOpen, isFalse);
      expect(d.workshopOpen, isTrue);
    });

    test('a manpower row with head count 0 still covers the day', () {
      // "Checked, nobody on site" is a recorded answer, not a gap.
      final d = scan(harrier, [s('2026-12-08', harrier)],
          muster: [m('2026-12-08', harrier, MusterKind.manpower, heads: 0)]).days.single;
      expect(d.manpowerOpen, isFalse);
    });

    test('another programme holding the day is never offered — one row per day/PO/kind', () {
      final x = scan(ice, [s('2026-12-08', ice), s('2026-12-07', ice)], muster: [
        m('2026-12-08', harrier, MusterKind.manpower),
        m('2026-12-08', harrier, MusterKind.workshop),
        m('2026-12-07', harrier, MusterKind.manpower),
      ]);
      expect(x.heldElsewhere, ['2026-12-08']);
      final d = x.days.single;
      expect(d.dateKey, '2026-12-07');
      expect(d.manpowerOpen, isFalse);
      expect(d.manpowerHeldBy, harrier);
      expect(d.workshopOpen, isTrue);
    });

    test('dead weight and other entries say nothing about manpower or workshop', () {
      final d = scan(harrier, [s('2026-12-08', harrier)], muster: [
        m('2026-12-08', harrier, MusterKind.deadweight),
        MusterDay(
            date: DateTime(2026, 12, 8),
            headCount: 0,
            poNumber: '',
            projectName: harrier,
            kind: MusterKind.other,
            item: 'Food coupons'),
      ]).days.single;
      expect(d.manpowerOpen && d.workshopOpen, isTrue);
    });
  });

  group('day notes', () {
    test('a note other than not_logged explains the day: it starts unticked', () {
      final x = scan(harrier, [s('2026-12-03', harrier), s('2026-12-02', harrier), s('2026-12-01', harrier)],
          notes: [
            n('2026-12-03', harrier, DayNoteReason.vehicleDowntime, 'gearbox'),
            n('2026-12-02', harrier, DayNoteReason.notLogged),
          ]);
      final byKey = {for (final d in x.days) d.dateKey: d};
      expect(byKey['2026-12-03']!.note!.comment, 'gearbox');
      expect(byKey['2026-12-03']!.startsTicked, isFalse);
      expect(byKey['2026-12-02']!.startsTicked, isTrue, reason: 'not_logged means an entry is owed');
      expect(byKey['2026-12-01']!.note, isNull);
      expect(byKey['2026-12-01']!.startsTicked, isTrue);
      expect(x.toCheck, 2);
    });

    test('another programme\'s note does not explain this programme\'s day', () {
      final d = scan(harrier, [s('2026-12-03', harrier)],
          notes: [n('2026-12-03', ice, DayNoteReason.weather)]).days.single;
      expect(d.note, isNull);
      expect(d.startsTicked, isTrue);
    });

    test('a note filed with no project is Mahindra EV PoC\'s', () {
      final d = scan(ev, [s('2026-11-03', 'General')],
          notes: [n('2026-11-03', '', DayNoteReason.noTestingPlanned)]).days.single;
      expect(d.explainedByNote, isTrue);
    });
  });

  group('the plan', () {
    final days = scan(harrier, [
      s('2026-12-08', harrier),
      s('2026-12-05', harrier),
      s('2026-12-03', harrier),
      s('2026-08-12', harrier), // outside the window: never listed
    ], muster: [
      m('2026-12-05', harrier, MusterKind.manpower),
    ], notes: [
      n('2026-12-03', harrier, DayNoteReason.trackUnavailable),
    ]).days;
    final ticked = {for (final d in days) if (d.startsTicked) d.dateKey};

    test('ticked days, each kind only where it is open, oldest first', () {
      final p = planFill(days: days, ticked: ticked, manpower: true, workshop: true);
      expect(p.manpowerDays, ['2026-12-08']);
      expect(p.workshopDays, ['2026-12-05', '2026-12-08']);
      expect(p.dayCount, 2);
      expect(p.manDays(2), 2);
      expect(p.workshopAccrued, 10000);
    });

    test('a kind switched off books nothing of that kind', () {
      final p = planFill(days: days, ticked: ticked, manpower: false, workshop: true);
      expect(p.manpowerDays, isEmpty);
      expect(p.workshopDays, hasLength(2));
      expect(planFill(days: days, ticked: const {}, manpower: true, workshop: true).isEmpty, isTrue);
    });

    test('days before the PO starts are held back and named', () {
      final p = planFill(
        days: days,
        ticked: {...ticked, '2026-12-03'},
        manpower: true,
        workshop: true,
        manpowerPoStart: DateTime(2026, 12, 6),
      );
      expect(p.manpowerDays, ['2026-12-08']);
      expect(p.manpowerBeforePo, ['2026-12-03']);
      expect(p.workshopDays, ['2026-12-03', '2026-12-05', '2026-12-08']);
    });

    test('the rows are the manual-entry shape; workshop head count is 0 on 552', () {
      final p = planFill(days: days, ticked: ticked, manpower: true, workshop: true);
      final rows = fillRows(
        plan: p,
        programme: harrier,
        headCount: 2,
        manpowerPo: '8242399275',
        workshopPo: MusterService.kCurrentTrackBookingPo,
      ).map((r) => r.toJson()).toList();
      expect(rows, [
        {
          'muster_date': '2026-12-08',
          'po_number': '8242399275',
          'project_name': harrier,
          'notes': null,
          'kind': 'manpower',
          'head_count': 2,
        },
        {
          'muster_date': '2026-12-05',
          'po_number': '8242390552',
          'project_name': harrier,
          'notes': null,
          'kind': 'workshop',
          'head_count': 0,
        },
        {
          'muster_date': '2026-12-08',
          'po_number': '8242390552',
          'project_name': harrier,
          'notes': null,
          'kind': 'workshop',
          'head_count': 0,
        },
      ]);
      expect(rows.any((r) => r['po_number'] == '8242348442'), isFalse,
          reason: 'the superseded track PO is never booked');
    });
  });

  group('helpers', () {
    test('a session date is its wall-clock date, never shifted to local time', () {
      // 20:30 UTC is 02:00 the next morning in India: toLocal() would move
      // this session to 6 Dec.
      final early = SessionDay.fromRow({
        'started_at': '2026-12-05T20:30:00+00:00',
        'project_name': harrier,
        'session_status': 'Completed',
        'track_code': 't3w',
      })!;
      expect(early.dateKey, '2026-12-05');
      expect(early.status, 'completed');
      expect(early.trackCode, 'T3W');
      expect(early.venue, 'NATRAX');
      expect(early.isBillableTrackDay, isTrue);
      expect(SessionDay.fromRow({'started_at': 'not a date'}), isNull);
    });

    test('the window starts at the muster\'s first day, never before 1 Aug 2026', () {
      expect(fillWindowStart(const []), DateTime(2026, 8, 1));
      expect(fillWindowStart([m('2026-07-20', ev, MusterKind.manpower)]), DateTime(2026, 8, 1));
      expect(
          fillWindowStart([
            m('2026-09-02', ev, MusterKind.workshop),
            m('2026-08-14', ev, MusterKind.manpower),
            m('2026-08-03', ev, MusterKind.deadweight), // not a muster start
          ]),
          DateTime(2026, 8, 14));
    });

    test('day runs read as a person says them', () {
      expect(fillDayRuns(['2026-12-01', '2026-12-02', '2026-12-03', '2026-12-08']), '1–3 Dec, 8 Dec');
      expect(fillDayRuns(['2026-12-01', '2026-11-30']), '30 Nov – 1 Dec');
      expect(fillDayRuns(const []), 'none');
      expect(fillDayRuns(['2026-12-01', '2026-12-03', '2026-12-05'], maxRuns: 2),
          '1 Dec, 3 Dec and 1 more day');
    });

    test('programmes: the catalogue, plus any name only a session carries', () {
      final p = fillProgrammes([s('2026-12-01', 'Test Mule PoC'), s('2026-12-01', '')]);
      expect(p, containsAll([ev, ice, harrier, 'Test Mule PoC']));
      expect(p.where((x) => x == ev), hasLength(1));
    });
  });
}
