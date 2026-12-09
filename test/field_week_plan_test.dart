import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/field_app/field_draft.dart';
import 'package:tracklog/presentation/field_app/field_week_plan.dart';
import 'package:tracklog/services/field_submission.dart';

/// TrackLog Field's Week tab (the owner, 9 Dec 2026): a week of attendance
/// at once, head count 1 (Kuldeep) by default, a 2nd or 3rd person on any
/// day, nothing counted twice. Plus the main technician and trial entries.
void main() {
  const harrier = 'Tata Harrier EV PoC';
  final today = DateTime(2026, 12, 9); // a Wednesday
  final first = DateTime(2026, 10, 10);

  FieldSubmission row(String id, DateTime day, FieldStatus status,
          {List<String> people = const ['Ravi Kumar'], String programme = harrier}) =>
      FieldSubmission(
        id: id,
        clientId: 'c-$id',
        entryDate: day,
        projectName: programme,
        payload: FieldPayload(
          people: [for (final p in people) FieldPerson(p, timeIn: '09:15', timeOut: '18:00')],
          services: const [FieldService('S16', count: 2)],
        ),
        status: status,
      );

  WeekPlan week(DateTime anyDay, List<FieldSubmission> entries, {String main = kMainTechnician}) =>
      WeekPlan.build(
        anyDay: anyDay,
        programme: harrier,
        entries: entries,
        today: today,
        first: first,
        mainTechnician: main,
      );

  test('the week runs Monday to Sunday', () {
    expect(weekStartOf(today), DateTime(2026, 12, 7));
    expect(weekStartOf(DateTime(2026, 12, 7)), DateTime(2026, 12, 7));
    expect(weekStartOf(DateTime(2026, 12, 6, 23)), DateTime(2026, 11, 30));
    // Across a month end.
    final p = week(DateTime(2026, 12, 2), const []);
    expect(p.start, DateTime(2026, 11, 30));
    expect(p.end, DateTime(2026, 12, 6));
  });

  test('a new week: head count 1 (Kuldeep) on each day up to today, Sunday off, nothing after today', () {
    final p = week(today, const []);
    expect([for (final d in p.days) d.kind], [
      WeekDayKind.fresh, WeekDayKind.fresh, WeekDayKind.fresh, // Mon–Wed
      WeekDayKind.outside, WeekDayKind.outside, WeekDayKind.outside, WeekDayKind.outside,
    ]);
    expect([for (final d in p.days.take(3)) d.ticked], [
      [kMainTechnician], [kMainTechnician], [kMainTechnician]
    ]);
    expect(p.sending.length, 3);
    expect(p.headDays, 3);
    expect(p.edited, isFalse, reason: 'the defaults are not a change to warn about');

    final last = week(DateTime(2026, 12, 1), const []);
    expect(last.days.last.date.weekday, DateTime.sunday);
    expect(last.days.last.ticked, isEmpty);
    expect(last.days.last.toSend, isFalse);
    expect(last.sending.length, 6);
  });

  test('a 2nd or 3rd person on any day; untick to leave a day out', () {
    final p = week(today, const []);
    p.days[1]
      ..toggle('Suresh Patel')
      ..toggle('Mohan Lal');
    p.days[2].toggle(kMainTechnician);
    expect([for (final d in p.days.take(3)) d.headCount], [1, 3, 0]);
    expect(p.edited, isTrue);
    expect([for (final d in p.sending) dateKeyOf(d.date)], ['2026-12-07', '2026-12-08']);
    expect(p.headDays, 4);

    final tue = p.days[1].draft(harrier);
    expect(tue.programme, harrier);
    expect(tue.id, isNull);
    expect(tue.clientId, isNull);
    expect([for (final x in tue.toPayload().people) x.name], [kMainTechnician, 'Suresh Patel', 'Mohan Lal']);
    expect(tue.toPayload().people.every((x) => x.timeIn == kDefaultTimeIn && x.timeOut == kDefaultTimeOut), isTrue);
    expect(tue.issues(), isEmpty);
  });

  test('a day already waiting shows its names; a change corrects it and keeps the rest', () {
    final p = week(today, [row('mon', DateTime(2026, 12, 7), FieldStatus.pending)]);
    final mon = p.days.first;
    expect(mon.kind, WeekDayKind.waiting);
    expect(mon.ticked, ['Ravi Kumar']);
    expect(mon.toSend, isFalse, reason: 'unchanged: nothing to send again');
    expect(p.sending.length, 2);

    mon.toggle(kMainTechnician);
    expect(mon.toSend, isTrue);
    final d = mon.draft(harrier);
    expect(d.id, 'mon');
    expect(d.clientId, 'c-mon');
    final pay = d.toPayload();
    expect([for (final x in pay.people) x.name], ['Ravi Kumar', kMainTechnician]);
    // Ravi keeps his own times; the Bisleri on the entry is kept.
    expect(pay.people.first.timeIn, '09:15');
    expect(pay.services.single.code, 'S16');

    // Everyone unticked, and the entry still has Bisleri: sent without people.
    mon
      ..toggle('Ravi Kumar')
      ..toggle(kMainTechnician);
    expect(mon.emptied, isFalse);
    expect(mon.toSend, isTrue);
    expect(mon.draft(harrier).toPayload().people, isEmpty);
  });

  test('a waiting day with only people, all unticked: nothing left to send', () {
    final only = FieldSubmission(
      id: 'tue',
      clientId: 'c-tue',
      entryDate: DateTime(2026, 12, 8),
      projectName: harrier,
      payload: const FieldPayload(people: [FieldPerson('Ravi Kumar')]),
    );
    final p = week(today, [only]);
    final tue = p.days[1];
    tue.toggle('Ravi Kumar');
    expect(tue.emptied, isTrue);
    expect(tue.toSend, isFalse);
  });

  test('approved, or sent under another programme: shown, never changed or sent again', () {
    final p = week(today, [
      row('mon', DateTime(2026, 12, 7), FieldStatus.approved, people: ['Ravi Kumar', 'Suresh Patel']),
      row('tue', DateTime(2026, 12, 8), FieldStatus.pending, programme: 'Mahindra ICE PoC'),
      // Turned down or withdrawn: the day is open again.
      row('wed', today, FieldStatus.rejected),
    ]);
    final [mon, tue, wed, ...] = p.days;
    expect(mon.kind, WeekDayKind.approved);
    expect(mon.headCount, 2);
    mon.toggle(kMainTechnician);
    expect(mon.headCount, 2, reason: 'an approved day cannot be changed here');
    expect(tue.kind, WeekDayKind.otherProgramme);
    expect(tue.entry!.projectName, 'Mahindra ICE PoC');
    expect(wed.kind, WeekDayKind.fresh);
    expect(wed.ticked, [kMainTechnician]);
    expect([for (final d in p.sending) d.date], [today]);
    expect(p.headDays, 2 + 1 + 1);
  });

  test('a waiting entry on this programme wins over an approved one the same day', () {
    final day = DateTime(2026, 12, 7);
    final p = week(today, [
      row('old', day, FieldStatus.approved),
      row('new', day, FieldStatus.pending, people: ['Suresh Patel']),
    ]);
    expect(p.days.first.kind, WeekDayKind.waiting);
    expect(p.days.first.entry!.id, 'new');
  });

  test('days before the window are left out', () {
    final p = WeekPlan.build(
      anyDay: DateTime(2026, 10, 7),
      programme: harrier,
      entries: const [],
      today: today,
      first: first, // Sat 10 Oct
      mainTechnician: kMainTechnician,
    );
    expect([for (final d in p.days) d.kind == WeekDayKind.outside], [true, true, true, true, true, false, false]);
    expect(p.sending.length, 1, reason: 'Saturday; Sunday is off');
  });

  test('the main technician: Kuldeep, or the roster spelling of him, listed first and once', () {
    expect(mainTechnicianIn(const []), 'Kuldeep');
    expect(mainTechnicianIn(const ['Ravi Kumar', 'Kuldeep Singh']), 'Kuldeep Singh');
    expect(mainTechnicianIn(const ['KULDEEP']), 'KULDEEP');
    expect(mainTechnicianIn(const ['Kuldeepak']), 'Kuldeep', reason: 'another name');
    expect(attendanceNames(const ['Ravi Kumar', 'Suresh Patel'], const ['suresh patel', 'Mohan']),
        ['Kuldeep', 'Ravi Kumar', 'Suresh Patel', 'Mohan']);
    expect(attendanceNames(const ['Ravi Kumar', 'Kuldeep Singh'], const ['kuldeep singh']),
        ['Kuldeep Singh', 'Ravi Kumar']);
    final p = week(today, const [], main: 'Kuldeep Singh');
    expect(p.days.first.ticked, ['Kuldeep Singh']);
  });

  test('trial entries: marked in the payload, kept through a correction', () {
    expect(kFieldTrialBuild, isFalse, reason: 'tests and the production build');
    final d = FieldDraft(date: today, programme: harrier)..tick('Ravi Kumar', true);
    expect(d.toPayload().trial, isFalse);
    expect(d.toPayload().toJson().containsKey('trial'), isFalse,
        reason: 'a real entry looks exactly as before');
    d.trial = true;
    final json = d.toPayload().toJson();
    expect(json['trial'], isTrue);
    final back = FieldPayload.fromJson(json);
    expect(back.trial, isTrue);
    final sub = FieldSubmission(
        id: 'x', clientId: 'c-x', entryDate: today, projectName: harrier, payload: back);
    expect(FieldDraft.fromSubmission(sub).toPayload().trial, isTrue);
    expect(FieldPayload.fromJson(const {'people': []}).trial, isFalse);
  });
}
