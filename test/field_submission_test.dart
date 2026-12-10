import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/services/field_submission.dart';
import 'package:tracklog/services/muster_service.dart';
import 'package:tracklog/services/natrax_service_catalog.dart';

/// The field apps (9 Dec 2026): an approved entry must write exactly what
/// the web app writes for the same thing typed in by hand.
void main() {
  group('NATRAX rate card', () {
    test('is the same list as Manual Entry → Other Services', () {
      // Manual Entry keeps its own copy; a drift would price a field entry
      // differently from the same line typed in by hand.
      final dir = Directory('lib/presentation/manual_entry_screen');
      final src = [
        for (final f in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.dart')))
          f.readAsStringSync()
      ].join('\n');
      final re = RegExp(r"\('(S\d\d)',\s*'([^']+)',\s*'([^']+)',\s*([\d.]+),\s*\w+\.(\w+)\)");
      final theirs = {
        for (final m in re.allMatches(src))
          m.group(1)!: (m.group(2)!, m.group(3)!, double.parse(m.group(4)!), m.group(5)!)
      };
      expect(theirs.length, kNatraxServices.length, reason: 'S01–S16 in both');
      for (final s in kNatraxServices) {
        final t = theirs[s.code];
        expect(t, isNotNull, reason: s.code);
        expect(t!.$1, s.name, reason: s.code);
        expect(t.$2, s.unit, reason: s.code);
        expect(t.$3, s.rate, reason: s.code);
        expect(t.$4, s.input.name, reason: s.code);
      }
    });

    test('quantities are what NATRAX bill, as Manual Entry saves them', () {
      final apr6 = DateTime(2026, 4, 6), apr7 = DateTime(2026, 4, 7);
      // Sand bags are bag-days: 36 bags for 2 days is 72 at ₹150.
      final bags = natraxServiceLine(natraxServiceByCode('S13')!, count: 36, from: apr6, to: apr7);
      expect(bags.quantity, 72);
      expect(bags.notes, '36 bags/day · 06 Apr – 07 Apr 2026');
      // Dead weight is ton-days.
      final dw = natraxServiceLine(natraxServiceByCode('S11')!,
          tons: 2, bags: 10, from: apr6, to: DateTime(2026, 4, 8));
      expect(dw.quantity, 6);
      expect(dw.notes, '2.0 tons × 3 days · 10 bags');
      // EV charging is kWh at ₹25.
      final ev = natraxServiceLine(natraxServiceByCode('S10')!, kwh: 42.5);
      expect(ev.quantity, 42.5);
      expect(ev.notes, '42.5 kWh × ₹25/unit');
      // A day hire counts both ends.
      final vbox = natraxServiceLine(natraxServiceByCode('S15')!, from: apr6, to: apr7);
      expect(vbox.quantity, 2);
      expect(natraxServiceLine(natraxServiceByCode('S16')!, count: 3).quantity, 3);
    });
  });

  final day = DateTime(2026, 12, 9);
  FieldSubmission sub(FieldPayload p, {String? project = 'Tata Harrier EV PoC', DateTime? on}) =>
      FieldSubmission(
        id: 'sub-1',
        clientId: 'c-1',
        entryDate: on ?? day,
        projectName: project,
        payload: p,
        submittedName: 'Ravi',
      );

  const usualDay = FieldPayload(
    people: [
      FieldPerson('Ravi Kumar', timeIn: '08:30', timeOut: '17:30'),
      FieldPerson('Suresh', timeIn: '09:00', timeOut: '17:00'),
    ],
    workshop: true,
    services: [
      FieldService('S16', count: 3),
      FieldService('S10', kwh: 42.5),
    ],
    items: [FieldItem(kRimsRentalItem, quantity: 4)],
  );

  test('the entry survives the trip to the database and back', () {
    final back = FieldPayload.fromJson(usualDay.toJson());
    expect(back.toJson(), usualDay.toJson());
    expect(back.people.map((p) => p.name), ['Ravi Kumar', 'Suresh']);
    expect(back.services[1].kwh, 42.5);
    final s = FieldSubmission.fromJson({
      ...sub(usualDay).toInsertJson(),
      'id': 'x',
      'status': 'rejected',
      'review_note': 'Wrong day',
    });
    expect(s.status, FieldStatus.rejected);
    expect(s.reviewNote, 'Wrong day');
    expect(s.dateKey, '2026-12-09');
    // The phone never sets its own status or reviewer.
    expect(sub(usualDay).toInsertJson().keys.toSet(),
        {'client_id', 'entry_date', 'project_name', 'payload', 'submitted_name'});
  });

  group('approving writes the rows the web app writes', () {
    final plan = FieldMergePlan.build(
      sub: sub(usualDay),
      manpowerPo: '8242443273',
      manpowerRatePerDay: 1800,
      today: day,
    );

    test('manpower: one muster row, head count = people ticked', () {
      expect(plan.blockers, isEmpty);
      final mp = plan.muster.where((m) => m['kind'] == 'manpower').single;
      expect(mp['muster_date'], '2026-12-09');
      expect(mp['po_number'], '8242443273');
      expect(mp['head_count'], 2);
      expect(mp['project_name'], 'Tata Harrier EV PoC');
      expect(plan.attendance, [
        {'name': 'Ravi Kumar', 'time_in': '08:30', 'time_out': '17:30', 'po_number': '8242443273'},
        {'name': 'Suresh', 'time_in': '09:00', 'time_out': '17:00', 'po_number': '8242443273'},
      ]);
    });

    test('workshop: a day on the track PO, head count 0, worst case', () {
      final ws = plan.muster.where((m) => m['kind'] == 'workshop').single;
      expect(ws['po_number'], MusterService.kCurrentTrackBookingPo);
      expect(ws['po_number'], '8242390552');
      expect(ws['head_count'], 0);
      final line = plan.lines.firstWhere((l) => l.key == 'workshop');
      expect(line.amount, 5000);
      expect(line.worstCase, isTrue);
    });

    test('Bisleri and EV charging: lines on one Other Services container', () {
      expect(plan.servicesSession, {
        'started_at': '2026-12-09T08:00:00.000',
        'project_name': 'Tata Harrier EV PoC',
        'venue': 'NATRAX',
        'notes': 'Other Services Log — Field app',
      });
      expect(plan.serviceLines.map((l) => (l['service_name'], l['quantity'], l['rate'])), [
        ('Bisleri Water 20L', 3.0, 67.80),
        ('Universal EV Charger', 42.5, 25.0),
      ]);
      // total_cost is generated by the database; never sent.
      expect(plan.serviceLines.every((l) => !l.containsKey('total_cost')), isTrue);
      expect(plan.lines.firstWhere((l) => l.key == 'svc:0').detail, startsWith('3 × ₹67.80'));
    });

    test('rims rental: a record with no rate, never a cost', () {
      expect(plan.entries.single['item'], 'Rims rental');
      expect(plan.entries.single['quantity'], 4);
      expect(plan.entries.single['rate'], isNull);
      expect(plan.lines.firstWhere((l) => l.key == 'item:0').amount, isNull);
    });

    test('the owner sees the money: 2 man-days, workshop, 3 jars, 42.5 kWh', () {
      // 2 × 1,800 + 5,000 + 3 × 67.80 + 42.5 × 25 = 9,865.90
      expect(plan.total, closeTo(3600 + 5000 + 203.40 + 1062.50, 0.001));
      expect(plan.toJson().keys,
          ['muster', 'entries', 'services_session', 'service_lines', 'attendance', 'expected']);
    });
  });

  test('a day already in the muster is corrected, not counted twice', () {
    final plan = FieldMergePlan.build(
      sub: sub(usualDay),
      manpowerPo: '8242443273',
      existing: [
        MusterDay(date: day, headCount: 1, poNumber: '8242443273'),
        MusterDay(date: day, headCount: 0, poNumber: '8242390552', kind: MusterKind.workshop),
        MusterDay(date: day, headCount: 3, poNumber: '8242399275'),
      ],
      today: day,
    );
    expect(plan.lines.firstWhere((l) => l.key == 'manpower').detail,
        'PO 8242443273 · replaces 1 already in the muster');
    // The workshop day is already there: approving it again adds nothing.
    expect(plan.lines.firstWhere((l) => l.key == 'workshop').amount, 0);
    expect(plan.warnings.single, contains('3 manpower on PO 8242399275'));
  });

  test('a line the owner unticks is not written and not counted', () {
    final plan = FieldMergePlan.build(
      sub: sub(usualDay),
      manpowerPo: '8242443273',
      manpowerRatePerDay: 1800,
      leaveOut: {'workshop', 'svc:1'},
      today: day,
    );
    expect(plan.muster.map((m) => m['kind']), ['manpower']);
    expect(plan.serviceLines.map((l) => l['service_name']), ['Bisleri Water 20L']);
    expect(plan.lines.where((l) => l.leftOut).map((l) => l.key), ['workshop', 'svc:1']);
    expect(plan.total, closeTo(3600 + 203.40, 0.001));
  });

  // The owner, 10 Dec 2026: "dont book the days consider as a pending and
  // waiting for PO" (MOICARS PO 8242443273 cancelled).
  test('no manpower PO with days left: kept as waiting for a PO, not refused', () {
    final plan = FieldMergePlan.build(sub: sub(usualDay), manpowerPo: null, today: day);
    expect(plan.blockers, isEmpty);
    expect(plan.warnings, contains(contains('kept as waiting for a PO')));
    final manpower = plan.muster.where((m) => m['kind'] == 'manpower').single;
    expect(manpower['po_number'], kWaitingForPo);
    expect(plan.lines.firstWhere((l) => l.key == 'manpower').detail, startsWith('Waiting for PO'));
    // A blank PO is no PO too.
    expect(
        FieldMergePlan.build(sub: sub(usualDay), manpowerPo: '  ', today: day)
            .muster
            .where((m) => m['kind'] == 'manpower')
            .single['po_number'],
        kWaitingForPo);
  });

  test('what has to be put right before approving', () {
    // A future day.
    expect(
        FieldMergePlan.build(
                sub: sub(usualDay, on: DateTime(2026, 12, 10)), manpowerPo: 'P', today: day)
            .blockers,
        [contains('in the future')]);
    // Services with no programme to charge.
    expect(
        FieldMergePlan.build(sub: sub(usualDay, project: null), manpowerPo: 'P', today: day)
            .blockers,
        [contains('programme')]);
    // A day hire with its days the wrong way round.
    final bad = FieldPayload(services: [
      FieldService('S11', tons: 1, from: DateTime(2026, 12, 9), to: DateTime(2026, 12, 8)),
    ]);
    expect(FieldMergePlan.build(sub: sub(bad), manpowerPo: 'P', today: day).blockers,
        [contains('wrong way round')]);
    expect(FieldMergePlan.build(sub: sub(bad), manpowerPo: 'P', today: day).canApprove, isFalse);
  });

  test('two kinds of dead weight on one day are flagged, both kept', () {
    final p = FieldPayload(moicarsDeadWeight: true, services: [
      FieldService('S11', tons: 0.25, from: day, to: day),
    ]);
    final plan = FieldMergePlan.build(sub: sub(p), manpowerPo: '8242443273', today: day);
    expect(plan.muster.single['kind'], 'deadweight');
    expect(plan.muster.single['head_count'], 0);
    expect(plan.muster.single['po_number'], '8242443273');
    expect(plan.lines.firstWhere((l) => l.key == 'deadweight').amount, 450);
    expect(plan.serviceLines.single['quantity'], 0.25);
    expect(plan.warnings.single, contains('Two kinds of dead weight'));
  });

  group('review fixes, 9 Dec 2026', () {
    test('a second programme the same day adds to the head count, each person once', () {
      // Mahindra ICE was approved first with Ravi and Anil; now Tata Harrier
      // brings Ravi (again) and Suresh. The day has 3 people, not 2.
      final plan = FieldMergePlan.build(
        sub: sub(usualDay),
        manpowerPo: '8242443273',
        manpowerRatePerDay: 1800,
        existing: [
          MusterDay(date: day, poNumber: '8242443273', kind: MusterKind.manpower, headCount: 2,
              projectName: 'Mahindra ICE PoC'),
        ],
        alreadyPresent: {'ravi kumar': 'Mahindra ICE PoC', 'anil': 'Mahindra ICE PoC'},
        today: day,
      );
      final mp = plan.muster.where((m) => m['kind'] == 'manpower').single;
      expect(mp['head_count'], 3);
      // Only Suresh is new, so this approval adds one man-day.
      expect(plan.lines.firstWhere((l) => l.key == 'manpower').amount, 1800);
      expect(plan.lines.firstWhere((l) => l.key == 'manpower').detail, contains('→ 3 in the muster'));
      expect(plan.warnings.single, contains('one manpower row per day'));
    });

    test('with nobody recorded yet the count and price are as before', () {
      final plan = FieldMergePlan.build(
          sub: sub(usualDay), manpowerPo: '8242443273', manpowerRatePerDay: 1800, today: day);
      expect(plan.muster.where((m) => m['kind'] == 'manpower').single['head_count'], 2);
      expect(plan.lines.firstWhere((l) => l.key == 'manpower').amount, 3600);
    });

    test('the plan carries the version it was built from, for the stale check', () {
      final s = sub(usualDay);
      final j = FieldMergePlan.build(sub: s, manpowerPo: '8242443273', today: day).toJson();
      expect(j['expected'], {
        'entry_date': '2026-12-09',
        'project_name': 'Tata Harrier EV PoC',
        'payload': s.payload.toJson(),
      });
    });

    test('an unknown service can be left out so the rest of the day is approved', () {
      const p = FieldPayload(people: [FieldPerson('Ravi Kumar')], services: [FieldService('S99', count: 1)]);
      final blocked = FieldMergePlan.build(sub: sub(p), manpowerPo: '8242443273', today: day);
      expect(blocked.canApprove, isFalse);
      expect(blocked.lines.map((l) => l.key), contains('svc:0'));
      final rest = FieldMergePlan.build(
          sub: sub(p), manpowerPo: '8242443273', today: day, leaveOut: {'svc:0'});
      expect(rest.blockers, isEmpty);
      expect(rest.canApprove, isTrue);
      expect(rest.serviceLines, isEmpty);
    });
  });
}
