import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/field_app/field_backend.dart';
import 'package:tracklog/presentation/field_app/field_draft.dart';
import 'package:tracklog/presentation/field_app/field_my_entries.dart';
import 'package:tracklog/presentation/field_app/field_strings.dart';
import 'package:tracklog/services/field_submission.dart';
import 'package:tracklog/services/natrax_service_catalog.dart';
import 'package:tracklog/services/project_catalog.dart';

/// TrackLog Field (9 Dec 2026): what the technician fills in becomes the
/// FieldPayload the lead's data layer expects, and comes back unchanged
/// when a waiting entry is opened to correct it.
void main() {
  final day = DateTime(2026, 12, 9);

  FieldDraft usual() {
    final d = FieldDraft(date: day, programme: 'Tata Harrier EV PoC')
      ..bisleri = 3
      ..evKwh = 42.5
      ..workshop = true
      ..rims = 4
      ..note = '  tyres changed  ';
    d.tick('Ravi Kumar', true);
    d.tick('Suresh', true);
    d.timesOf('Suresh')!
      ..timeIn = '09:00'
      ..timeOut = '17:00';
    return d;
  }

  test('a usual day becomes the payload the data layer expects', () {
    final p = usual().toPayload();
    expect(p.people.map((x) => x.name), ['Ravi Kumar', 'Suresh']);
    expect(p.people.first.timeIn, kDefaultTimeIn);
    expect(p.people.first.timeOut, kDefaultTimeOut);
    expect(p.people.last.timeIn, '09:00');
    expect(p.workshop, isTrue);
    expect(p.moicarsDeadWeight, isFalse);
    expect(p.services.map((s) => s.code), ['S16', 'S10']);
    expect(p.services[0].count, 3);
    expect(p.services[1].kwh, 42.5);
    expect(p.items.single.item, kRimsRentalItem);
    expect(p.items.single.quantity, 4);
    expect(p.note, 'tyres changed');
  });

  test('head count is the number ticked, and a name is never ticked twice', () {
    final d = FieldDraft(date: day);
    d.tick('Ravi', true);
    d.tick('ravi ', true);
    expect(d.headCount, 1);
    d.tick('Suresh', true);
    expect(d.headCount, 2);
    d.tick('RAVI', false);
    expect(d.headCount, 1);
    expect(d.toPayload().people.single.name, 'Suresh');
  });

  test('dead weight, hires, sand bags and other items', () {
    final d = FieldDraft(date: day, programme: 'Mahindra ICE PoC')
      ..moicars = true
      ..natraxDeadWeight = true
      ..dwTons = 1.5
      ..dwFrom = DateTime(2026, 12, 8)
      ..dwBags = 20;
    d.moreOf('S12').count = 2.5; // JCB hours
    d.moreOf('S13')
      ..on = true
      ..count = 36
      ..from = DateTime(2026, 12, 8);
    d.moreOf('S14').on = false; // switched off: not sent
    d.other
      ..add(OtherItem('Tyre changer', 2))
      ..add(OtherItem('   ', 0)); // blank and zero: dropped
    final p = d.toPayload();
    expect(p.moicarsDeadWeight, isTrue);
    final s11 = p.services.firstWhere((s) => s.code == 'S11');
    expect((s11.tons, s11.bags, s11.from, s11.to), (1.5, 20, DateTime(2026, 12, 8), day));
    final s12 = p.services.firstWhere((s) => s.code == 'S12');
    expect(s12.count, 2.5);
    final s13 = p.services.firstWhere((s) => s.code == 'S13');
    expect((s13.count, s13.from, s13.to), (36.0, DateTime(2026, 12, 8), day));
    expect(p.services.any((s) => s.code == 'S14'), isFalse);
    expect(p.items.map((i) => (i.item, i.quantity)), [('Tyre changer', 2.0)]);

    // The data layer prices it without complaint.
    final plan = FieldMergePlan.build(
      sub: d.toSubmission(clientId: 'c'),
      manpowerPo: '8242443273',
      manpowerRatePerDay: 1800,
      today: day,
    );
    expect(plan.blockers, isEmpty);
    // 36 bags a day for 2 days = 72 bag-days, as NATRAX bill them.
    final bags = plan.serviceLines.firstWhere((l) => l['service_name'] == 'Sand Bags 20/50kg');
    expect(bags['quantity'], 72);
  });

  test('opening a sent entry gives back the same form, id and client id', () {
    final d = usual();
    d.natraxDeadWeight = true;
    d.dwTons = 2;
    d.moreOf('S01').count = 1;
    d.moreOf('S07')
      ..on = true
      ..from = DateTime(2026, 12, 7);
    d.other.add(OtherItem('Visitor badge', 1));
    final sent = d.toSubmission(clientId: 'client-1').copyWith(id: 'row-1');
    final back = FieldDraft.fromSubmission(sent);
    expect(back.id, 'row-1');
    expect(back.clientId, 'client-1');
    expect(back.programme, 'Tata Harrier EV PoC');
    expect(back.headCount, 2);
    expect(back.timesOf('Suresh')!.timeIn, '09:00');
    expect((back.bisleri, back.evKwh, back.workshop, back.rims), (3, 42.5, true, 4));
    expect((back.natraxDeadWeight, back.dwTons), (true, 2.0));
    expect(back.more['S01']!.count, 1);
    expect(back.more['S07']!.on, isTrue);
    expect(back.more['S07']!.from, DateTime(2026, 12, 7));
    expect(back.other.single.name, 'Visitor badge');
    expect(back.toPayload().toJson(), d.toPayload().toJson());
    expect(back.signature, d.signature);
  });

  test('what stops a send', () {
    final empty = FieldDraft(date: day);
    expect(empty.issues().map((i) => i.problem),
        [DraftProblem.nothing, DraftProblem.noProgramme]);

    final d = usual();
    expect(d.issues(), isEmpty);
    d.timesOf('Suresh')!.timeOut = '08:00';
    d.natraxDeadWeight = true; // no tons
    d.other.add(OtherItem('', 2)); // a count with no name
    final problems = d.issues().map((i) => (i.problem, i.subject)).toList();
    expect(problems, [
      (DraftProblem.outBeforeIn, 'Suresh'),
      (DraftProblem.deadWeightTons, null),
      (DraftProblem.otherName, null),
    ]);
  });

  test('programmes: active first, then paused, then upcoming; closed ones are not offered', () {
    final ordered = orderProgrammes(const [
      FieldProgramme('EV', ProgrammeStatus.completed),
      FieldProgramme('Bayon', ProgrammeStatus.upcoming),
      FieldProgramme('ICE', ProgrammeStatus.paused),
      FieldProgramme('Harrier', ProgrammeStatus.active),
      FieldProgramme('Sierra', ProgrammeStatus.active),
    ]);
    expect(ordered.map((p) => p.name), ['Harrier', 'Sierra', 'ICE', 'Bayon']);
  });

  group('words', () {
    const en = FieldStrings(FieldLang.en);
    const hi = FieldStrings(FieldLang.hi);

    test('every NATRAX service has a Hindi name, and the English name stays visible', () {
      for (final s in kNatraxServices) {
        expect(FieldStrings.hasHindiFor(s.code), isTrue, reason: s.code);
        expect(hi.serviceSubtitle(s), contains(s.name), reason: s.code);
      }
    });

    test('dates and times read naturally in both languages', () {
      expect(en.date(day), 'Wed 9 Dec');
      expect(hi.date(day), 'बुध, 9 दिसंबर');
      expect(en.dayLabel(day, day), 'Today · Wed 9 Dec');
      expect(hi.dayLabel(DateTime(2026, 12, 8), day), 'कल · मंगल, 8 दिसंबर');
      expect(en.time('08:30'), '8:30 AM');
      expect(en.time('17:30'), '5:30 PM');
      expect(hi.time('08:30'), 'सुबह 8:30');
      expect(hi.time('17:30'), 'शाम 5:30');
      expect(hi.time('13:00'), 'दोपहर 1:00');
      expect(en.headCount(2), 'Head count: 2');
      expect(hi.headCount(2), 'कुल लोग: 2');
    });

    test('the summary of an entry carries quantities only', () {
      final p = usual().toPayload();
      final line = entrySummary(en, p).join(' · ');
      expect(line, '2 people · 3 jars · 42.5 kWh · Workshop · 4 rims');
      final detail = entryDetailLines(hi, p).join('\n');
      expect(detail, contains('Suresh: सुबह 9:00 – शाम 5:00'));
      expect(detail, isNot(contains('₹')));
    });

    test('the field app never shows money', () {
      // No rupee sign, rate or total anywhere in the app's own code. The
      // NATRAX catalogue is imported for names and units only.
      final dir = Directory('lib/presentation/field_app');
      for (final f in dir.listSync().whereType<File>()) {
        final src = f.readAsStringSync();
        expect(src.contains('₹'), isFalse, reason: f.path);
        expect(RegExp(r'\.rate\b').hasMatch(src), isFalse, reason: '${f.path} reads a rate');
        expect(src.contains('inrFull') || src.contains('FieldMergePlan'), isFalse, reason: f.path);
      }
    });

    test('the field app does not pull in the main app (router, screens)', () {
      final files = [
        File('lib/main_field.dart'),
        ...Directory('lib/presentation/field_app').listSync().whereType<File>(),
      ];
      final bad = RegExp(r"""import\s+'(?:\.\./)+(?:routes|widgets|presentation/(?!field_app)|core)/""");
      final badPkg = RegExp(r"""import\s+'package:tracklog/(?:routes|widgets|core|presentation/(?!field_app))""");
      final mainScreens = RegExp(r"""import\s+'(?:\.\./)?(?:routes|widgets|core)/""");
      for (final f in files) {
        final src = f.readAsStringSync();
        expect(bad.hasMatch(src), isFalse, reason: f.path);
        expect(badPkg.hasMatch(src), isFalse, reason: f.path);
        if (f.path.endsWith('main_field.dart')) {
          expect(mainScreens.hasMatch(src), isFalse, reason: f.path);
        }
      }
    });
  });
}
