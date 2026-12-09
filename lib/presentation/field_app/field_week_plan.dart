// A whole week of attendance at once.
//
// The owner, 9 Dec 2026: "Sometimes they will do bulk attendance update
// though I pressure to do it on weekly basis ... by default you can give
// head count of 1 but still the app should ask any 2/3 head counts for any
// particular day."
//
// Pure (no Flutter). One row per day, Monday to Sunday. A new day starts
// with the main technician ticked (head count 1), Sunday excepted. A day
// already waiting for approval on this programme shows its names, and
// changing them corrects that entry (same id and client id), keeping
// whatever else it carries. A day approved already, or sent under another
// programme, is shown and left alone, so nobody is counted twice.

import '../../services/field_submission.dart';
import 'field_draft.dart';

/// The Monday of [d]'s week.
DateTime weekStartOf(DateTime d) {
  final x = dayOf(d);
  return DateTime(x.year, x.month, x.day - (x.weekday - 1));
}

enum WeekDayKind {
  /// Nothing sent for this day yet.
  fresh,

  /// Waiting for approval on this programme: a change corrects it.
  waiting,

  /// Approved already: shown, never changed from here.
  approved,

  /// Sent under another programme: its people are counted there.
  otherProgramme,

  /// After today, or before the window the app goes back to.
  outside,
}

bool _same(String a, String b) => a.trim().toLowerCase() == b.trim().toLowerCase();

class WeekDay {
  final DateTime date;
  final WeekDayKind kind;

  /// The entry this day shows: the waiting one, the approved one, or the
  /// other programme's.
  final FieldSubmission? entry;

  /// Who is ticked, in the order ticked.
  final List<String> ticked;

  /// [ticked] as the day opened, to tell a change.
  final List<String> initial;

  WeekDay(this.date, this.kind, {this.entry, List<String> ticked = const []})
      : ticked = [...ticked],
        initial = [...ticked];

  bool get editable => kind == WeekDayKind.fresh || kind == WeekDayKind.waiting;
  int get headCount => ticked.length;
  bool isTicked(String name) => ticked.any((t) => _same(t, name));

  bool get changed =>
      ticked.length != initial.length || ticked.any((t) => !initial.any((i) => _same(i, t)));

  /// A waiting entry with everyone unticked and nothing else on it: there
  /// is nothing left to send. Withdrawing it is done in My entries.
  bool get emptied {
    if (kind != WeekDayKind.waiting || ticked.isNotEmpty) return false;
    final p = entry!.payload;
    return !p.workshop && !p.moicarsDeadWeight && p.services.isEmpty && p.items.isEmpty;
  }

  /// Goes out on Send: a new day with someone ticked, or a waiting one
  /// whose names changed.
  bool get toSend => switch (kind) {
        WeekDayKind.fresh => ticked.isNotEmpty,
        WeekDayKind.waiting => changed && !emptied,
        _ => false,
      };

  void toggle(String name) {
    if (!editable) return;
    final i = ticked.indexWhere((t) => _same(t, name));
    if (i >= 0) {
      ticked.removeAt(i);
    } else {
      ticked.add(name.trim());
    }
  }

  /// The day's entry as it will be sent. A waiting entry keeps everything
  /// else on it, and the in/out times of anyone still ticked; a new person
  /// gets the usual times.
  FieldDraft draft(String? programme) {
    final FieldDraft d;
    if (kind == WeekDayKind.waiting) {
      d = FieldDraft.fromSubmission(entry!);
      for (final k in [...d.people.keys]) {
        if (!isTicked(k)) d.people.remove(k);
      }
    } else {
      d = FieldDraft(date: date, programme: programme);
    }
    for (final t in ticked) {
      d.tick(t, true);
    }
    return d;
  }
}

class WeekPlan {
  final DateTime start;
  final String? programme;
  final List<WeekDay> days;

  WeekPlan._(this.start, this.programme, this.days);

  /// The week holding [anyDay], laid out from [entries] (the phone's and
  /// the database's, as My entries shows them).
  factory WeekPlan.build({
    required DateTime anyDay,
    required String? programme,
    required List<FieldSubmission> entries,
    required DateTime today,
    required DateTime first,
    required String mainTechnician,
    bool sundayOff = true,
  }) {
    final start = weekStartOf(anyDay);
    final t = dayOf(today);
    final f = dayOf(first);
    final days = <WeekDay>[];
    for (var i = 0; i < 7; i++) {
      final date = DateTime(start.year, start.month, start.day + i);
      if (date.isAfter(t) || date.isBefore(f)) {
        days.add(WeekDay(date, WeekDayKind.outside));
        continue;
      }
      final key = dateKeyOf(date);
      final live = [
        for (final e in entries)
          if (e.dateKey == key && (e.status == FieldStatus.pending || e.status == FieldStatus.approved)) e
      ];
      List<String> names(FieldSubmission e) => [for (final p in e.payload.people) p.name];
      FieldSubmission? pick(bool Function(FieldSubmission) test) {
        for (final e in live) {
          if (test(e)) return e;
        }
        return null;
      }

      final waiting = pick((e) => e.status == FieldStatus.pending && e.projectName == programme);
      final approved = pick((e) => e.status == FieldStatus.approved && e.projectName == programme);
      final other = pick((e) => e.projectName != programme);
      if (waiting != null) {
        days.add(WeekDay(date, WeekDayKind.waiting, entry: waiting, ticked: names(waiting)));
      } else if (approved != null) {
        days.add(WeekDay(date, WeekDayKind.approved, entry: approved, ticked: names(approved)));
      } else if (other != null) {
        days.add(WeekDay(date, WeekDayKind.otherProgramme, entry: other, ticked: names(other)));
      } else {
        final off = sundayOff && date.weekday == DateTime.sunday;
        days.add(WeekDay(date, WeekDayKind.fresh, ticked: off ? const [] : [mainTechnician]));
      }
    }
    return WeekPlan._(start, programme, days);
  }

  DateTime get end => DateTime(start.year, start.month, start.day + 6);

  /// Something was ticked or unticked since the week opened.
  bool get edited => days.any((d) => d.editable && d.changed);

  /// The days Send will send, Monday first.
  List<WeekDay> get sending => [for (final d in days) if (d.toSend) d];

  /// Man-days in the week as it stands, the locked days included.
  int get headDays => days.fold(0, (n, d) => n + (d.kind == WeekDayKind.outside ? 0 : d.headCount));

  /// Every name shown in the week, the main technician first.
  List<String> names(List<String> roster, List<String> added) => attendanceNames(roster, [
        for (final d in days) ...d.ticked,
        ...added,
      ]);
}
