// "Fill from sessions" (9 Dec 2026): the days a programme ran on the track
// with no muster row to show for it, and exactly what booking them writes.
//
// Pure — no Supabase, no widgets — so the rules are unit-tested in
// test/muster_screen_fill_test.dart. The screen reads the rows and does the
// writing through MusterService.saveRange, the same path a manual entry uses.
//
// The Daily Log's half-logged check (SessionHistoryScreen._gapDays) is private
// to that screen, so its "a session ran with nobody recorded on site" half is
// restated here, tightened in three ways:
//  - muster rows are matched to the programme with
//    ProjectManager.sessionBelongsTo; the Daily Log's all-programmes view
//    counted any row on the date as covering every programme;
//  - only billable (kBillableSessionStatuses) NATRAX track sessions count —
//    an Active session is not finished, a MISC row is an Other Services
//    container rather than track time, and MOICARS manpower and the NATRAX
//    workshop are only ever at NATRAX;
//  - a day held by another programme is not offered. manpower_muster allows
//    one row per (muster_date, po_number, kind) whatever the programme, so
//    booking that day would overwrite the other programme's row rather than
//    add one.

import 'package:intl/intl.dart';

import '../../services/day_note_service.dart';
import '../../services/muster_service.dart';
import '../../services/project_catalog.dart';
import '../../services/project_manager.dart';
import '../../services/session_status.dart';

/// 'YYYY-MM-DD' from the date's own fields, never shifted to local time.
///
/// Manual Entry writes `started_at` as a wall-clock time with no offset and
/// Postgres hands it back as UTC, so the UTC fields ARE the clock time (see
/// DayEntry in day_entries_service.dart). `toLocal()` would move an early
/// session onto the next day.
String fillDayKey(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// One engineer_sessions row, cut down to what the fill needs.
class SessionDay {
  final String dateKey;
  final String? projectName;
  final String status;
  final String trackCode;
  final String venue;

  const SessionDay({
    required this.dateKey,
    this.projectName,
    this.status = 'completed',
    this.trackCode = '',
    this.venue = 'NATRAX',
  });

  /// The columns [fromRow] reads, for the select.
  static const columns = 'started_at, project_name, session_status, track_code, venue';

  static SessionDay? fromRow(Map<String, dynamic> r) {
    final t = DateTime.tryParse((r['started_at'] as String?) ?? '');
    if (t == null) return null;
    return SessionDay(
      dateKey: fillDayKey(t),
      projectName: r['project_name'] as String?,
      status: ((r['session_status'] as String?) ?? '').trim().toLowerCase(),
      trackCode: ((r['track_code'] as String?) ?? '').trim().toUpperCase(),
      venue: ((r['venue'] as String?) ?? 'NATRAX').trim().toUpperCase(),
    );
  }

  /// Finished, billed track time at NATRAX.
  bool get isBillableTrackDay =>
      kBillableSessionStatuses.contains(status.trim().toLowerCase()) &&
      trackCode.trim().toUpperCase() != 'MISC' &&
      (venue.trim().isEmpty || venue.trim().toUpperCase() == 'NATRAX');
}

/// A day the programme ran on the track and the muster is short for it.
class FillDay {
  final DateTime date;

  /// Billable sessions that day, and their track codes (distinct, sorted).
  final int sessions;
  final List<String> tracks;

  /// This programme already has a row of that kind that day.
  final bool hasManpower;
  final bool hasWorkshop;

  /// Another programme already holds that kind that day (display name).
  final String? manpowerHeldBy;
  final String? workshopHeldBy;

  /// The day's note from day_notes for this programme, if any.
  final DayNote? note;

  const FillDay({
    required this.date,
    required this.sessions,
    this.tracks = const [],
    this.hasManpower = false,
    this.hasWorkshop = false,
    this.manpowerHeldBy,
    this.workshopHeldBy,
    this.note,
  });

  String get dateKey => fillDayKey(date);

  /// Manpower can be booked: nobody has it that day.
  bool get manpowerOpen => !hasManpower && manpowerHeldBy == null;
  bool get workshopOpen => !hasWorkshop && workshopHeldBy == null;

  /// A note says why the day was quiet. `not_logged` is the one reason that
  /// means an entry is still owed, so it does not count as explained.
  bool get explainedByNote => note != null && !note!.reason.meansEntryMissing;

  /// Ticked when the list opens.
  bool get startsTicked => !explainedByNote;
}

/// Everything "Fill from sessions" found for one programme.
class FillScan {
  final String programme;

  /// Newest first. Only days where at least one of manpower / workshop can
  /// still be booked.
  final List<FillDay> days;

  /// Session days with nothing left to book because another programme holds
  /// the muster that day, as 'YYYY-MM-DD', newest first. Said, not listed.
  final List<String> heldElsewhere;

  /// First day looked at.
  final DateTime from;

  const FillScan({
    required this.programme,
    required this.days,
    required this.heldElsewhere,
    required this.from,
  });

  /// Days that open ticked: still owed an entry as far as anyone has said.
  int get toCheck => days.where((d) => d.startsTicked).length;
}

String _programmeOf(String? raw) => ProjectCatalog.displayName(raw);

/// The days [programme] ran billable NATRAX track sessions between [from]
/// and [today] (both inclusive) and the muster lacks manpower, workshop or
/// both for it.
///
/// [muster] is the register (manpower_muster rows; dead weight and "other"
/// entries are ignored — they say nothing about whether the day was
/// mustered). [notes] are day_notes rows, matched to the programme by the
/// same attribution rule as sessions.
FillScan findUnmusteredDays({
  required String programme,
  required Iterable<SessionDay> sessions,
  required Iterable<MusterDay> muster,
  Iterable<DayNote> notes = const [],
  required DateTime from,
  required DateTime today,
}) {
  final fromKey = fillDayKey(from);
  final todayKey = fillDayKey(today);

  final ownManpower = <String>{};
  final ownWorkshop = <String>{};
  final otherManpower = <String, String>{};
  final otherWorkshop = <String, String>{};
  for (final m in muster) {
    if (m.kind != MusterKind.manpower && m.kind != MusterKind.workshop) {
      continue;
    }
    final key = fillDayKey(m.date);
    final mine = ProjectManager.sessionBelongsTo(m.projectName, programme);
    if (m.kind == MusterKind.manpower) {
      mine ? ownManpower.add(key) : otherManpower[key] = _programmeOf(m.projectName);
    } else {
      mine ? ownWorkshop.add(key) : otherWorkshop[key] = _programmeOf(m.projectName);
    }
  }

  final noteOn = <String, DayNote>{};
  for (final n in notes) {
    if (ProjectManager.sessionBelongsTo(n.projectName, programme)) {
      noteOn[n.dateKey] = n;
    }
  }

  final count = <String, int>{};
  final tracks = <String, Set<String>>{};
  for (final s in sessions) {
    if (!s.isBillableTrackDay) continue;
    if (!ProjectManager.sessionBelongsTo(s.projectName, programme)) continue;
    // Plain string order is date order for 'YYYY-MM-DD'. Nothing after today:
    // a day not yet over cannot be recorded as worked.
    if (s.dateKey.compareTo(fromKey) < 0 || s.dateKey.compareTo(todayKey) > 0) {
      continue;
    }
    count[s.dateKey] = (count[s.dateKey] ?? 0) + 1;
    if (s.trackCode.isNotEmpty) {
      (tracks[s.dateKey] ??= <String>{}).add(s.trackCode);
    }
  }

  final days = <FillDay>[];
  final held = <String>[];
  final keys = count.keys.toList()..sort((a, b) => b.compareTo(a));
  for (final k in keys) {
    final hasM = ownManpower.contains(k);
    final hasW = ownWorkshop.contains(k);
    if (hasM && hasW) continue; // fully mustered
    final day = FillDay(
      date: DateTime.parse(k),
      sessions: count[k]!,
      tracks: (tracks[k]?.toList() ?? <String>[])..sort(),
      hasManpower: hasM,
      hasWorkshop: hasW,
      manpowerHeldBy: hasM ? null : otherManpower[k],
      workshopHeldBy: hasW ? null : otherWorkshop[k],
      note: noteOn[k],
    );
    if (!day.manpowerOpen && !day.workshopOpen) {
      held.add(k);
    } else {
      days.add(day);
    }
  }
  return FillScan(programme: programme, days: days, heldElsewhere: held, from: from);
}

/// Where the scan starts: the muster's first manpower or workshop day, and
/// never before [MusterService.kCurrentTrackPoFrom] (1 Aug 2026).
///
/// Days before the muster began were never dated — they sit on the manpower
/// PO as opening days — so a session from then would read as a missing
/// man-day that was in fact counted. And from August 2026 every resource
/// books to the current track PO; earlier days belong to POs no longer
/// offered.
DateTime fillWindowStart(Iterable<MusterDay> muster) {
  final floor = MusterService.kCurrentTrackPoFrom;
  DateTime? first;
  for (final m in muster) {
    if (m.kind != MusterKind.manpower && m.kind != MusterKind.workshop) {
      continue;
    }
    final d = DateTime(m.date.year, m.date.month, m.date.day);
    if (first == null || d.isBefore(first)) first = d;
  }
  if (first == null || first.isBefore(floor)) return floor;
  return first;
}

/// What booking the ticked days would write, kind by kind.
class FillPlan {
  /// Days to write, 'YYYY-MM-DD', oldest first.
  final List<String> manpowerDays;
  final List<String> workshopDays;

  /// Ticked, but before the chosen PO starts, so left out: a day booked to a
  /// PO not yet in force cannot be invoiced against it.
  final List<String> manpowerBeforePo;
  final List<String> workshopBeforePo;

  const FillPlan({
    this.manpowerDays = const [],
    this.workshopDays = const [],
    this.manpowerBeforePo = const [],
    this.workshopBeforePo = const [],
  });

  bool get isEmpty => manpowerDays.isEmpty && workshopDays.isEmpty;

  /// Distinct dates touched by either kind.
  int get dayCount => {...manpowerDays, ...workshopDays}.length;

  /// Man-days the booking draws off the manpower PO.
  int manDays(int headCount) => manpowerDays.length * headCount;

  /// Workshop at the flat daily rate — a worst-case accrual, not a bill.
  double get workshopAccrued => workshopDays.length * kWorkshopRatePerDay;
}

/// The plan for the [ticked] days ('YYYY-MM-DD') of [days].
///
/// A kind is only written on a day where it is open (nobody holds it), and
/// only when it is switched on. A PO start date, when known, holds back the
/// days before it.
FillPlan planFill({
  required Iterable<FillDay> days,
  required Set<String> ticked,
  required bool manpower,
  required bool workshop,
  DateTime? manpowerPoStart,
  DateTime? workshopPoStart,
}) {
  bool before(String key, DateTime? start) =>
      start != null && key.compareTo(fillDayKey(start)) < 0;
  final m = <String>[], w = <String>[], mEarly = <String>[], wEarly = <String>[];
  for (final d in days) {
    final k = d.dateKey;
    if (!ticked.contains(k)) continue;
    if (manpower && d.manpowerOpen) {
      (before(k, manpowerPoStart) ? mEarly : m).add(k);
    }
    if (workshop && d.workshopOpen) {
      (before(k, workshopPoStart) ? wEarly : w).add(k);
    }
  }
  for (final l in [m, w, mEarly, wEarly]) {
    l.sort();
  }
  return FillPlan(
    manpowerDays: m,
    workshopDays: w,
    manpowerBeforePo: mEarly,
    workshopBeforePo: wEarly,
  );
}

/// The rows [plan] writes, exactly as [MusterService.saveRange] builds them
/// for a manual entry: one [MusterDay] per day, no note. Workshop carries
/// head count 0 — [MusterDay.toJson] forces it anyway.
List<MusterDay> fillRows({
  required FillPlan plan,
  required String programme,
  required int headCount,
  required String manpowerPo,
  required String workshopPo,
}) =>
    [
      for (final k in plan.manpowerDays)
        MusterDay(
          date: DateTime.parse(k),
          headCount: headCount,
          poNumber: manpowerPo,
          projectName: programme,
          kind: MusterKind.manpower,
        ),
      for (final k in plan.workshopDays)
        MusterDay(
          date: DateTime.parse(k),
          headCount: 0,
          poNumber: workshopPo,
          projectName: programme,
          kind: MusterKind.workshop,
        ),
    ];

/// Days as a reader says them: '1–3 Dec, 8 Dec', '30 Nov – 2 Dec'. Runs of
/// consecutive dates collapse; past [maxRuns] the rest is counted.
String fillDayRuns(Iterable<String> dayKeys, {int maxRuns = 8}) {
  final days = dayKeys.toSet().toList()..sort();
  if (days.isEmpty) return 'none';
  final runs = <List<DateTime>>[];
  for (final k in days) {
    final d = DateTime.parse(k);
    if (runs.isNotEmpty) {
      final last = runs.last.last;
      if (DateTime(last.year, last.month, last.day + 1) == d) {
        runs.last.add(d);
        continue;
      }
    }
    runs.add([d]);
  }
  String one(DateTime d) => '${d.day} ${DateFormat('MMM').format(d)}';
  String run(List<DateTime> r) {
    if (r.length == 1) return one(r.first);
    final a = r.first, b = r.last;
    return a.month == b.month
        ? '${a.day}–${one(b)}'
        : '${one(a)} – ${one(b)}';
  }

  final shown = runs.take(maxRuns).map(run).join(', ');
  if (runs.length <= maxRuns) return shown;
  final rest = runs.skip(maxRuns).fold<int>(0, (s, r) => s + r.length);
  return '$shown and $rest more day${rest == 1 ? '' : 's'}';
}

/// The programmes worth scanning: every catalogue programme, plus any name a
/// session carries that the catalogue does not (an app-added programme not
/// yet merged in), so its days are not silently skipped.
List<String> fillProgrammes(Iterable<SessionDay> sessions) {
  final out = [...ProjectCatalog.displayNames];
  final seen = {for (final p in out) p.toLowerCase().trim()};
  for (final s in sessions) {
    if (!s.isBillableTrackDay) continue;
    final name = _programmeOf(s.projectName);
    if (name.isEmpty) continue;
    if (seen.add(name.toLowerCase().trim())) out.add(name);
  }
  return out;
}
