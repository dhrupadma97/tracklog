// What the technician has filled in for one day, before it is sent.
//
// Pure (no Flutter): turned into a FieldPayload for sending, and back again
// when a waiting entry is opened to correct it. Quantities only; the app
// never sees a rate.

import 'dart:convert';

import '../../services/field_submission.dart';
import '../../services/natrax_service_catalog.dart';

const String kDefaultTimeIn = '08:30';
const String kDefaultTimeOut = '17:30';

/// The main technician (the owner, 9 Dec 2026: "Main technical name will be
/// Kuldeep. So make it as a default"). Filled in at sign-in, always first
/// on the attendance list, and ticked on a new day, so head count 1 is the
/// default.
const String kMainTechnician = 'Kuldeep';

/// The roster's own spelling of the main technician ("Kuldeep Singh"), so
/// he is not listed twice; [kMainTechnician] when the roster has no Kuldeep.
String mainTechnicianIn(Iterable<String> roster) {
  for (final n in roster) {
    final l = n.trim().toLowerCase();
    if (l == 'kuldeep' || l.startsWith('kuldeep ')) return n.trim();
  }
  return kMainTechnician;
}

/// Everyone to list for ticking: the main technician first, then [rest]
/// in order, each once (case-insensitive).
List<String> attendanceNames(Iterable<String> roster, Iterable<String> rest) {
  final out = <String>[mainTechnicianIn(roster)];
  bool has(String n) => out.any((o) => o.trim().toLowerCase() == n.trim().toLowerCase());
  for (final n in [...roster, ...rest]) {
    if (n.trim().isNotEmpty && !has(n)) out.add(n);
  }
  return out;
}

/// Services with their own tile on the form; the rest are under "More
/// NATRAX services".
const String kBisleriCode = 'S16';
const String kEvCode = 'S10';
const String kNatraxDeadWeightCode = 'S11';
const String kSandBagsCode = 'S13';
const Set<String> kOwnTileCodes = {kBisleriCode, kEvCode, kNatraxDeadWeightCode};

/// The NATRAX services listed under "More NATRAX services", in card order.
List<NatraxService> get moreNatraxServices =>
    [for (final s in kNatraxServices) if (!kOwnTileCodes.contains(s.code)) s];

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

String dateKeyOf(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// '08:30' → minutes since midnight.
int minutesOf(String hhmm) {
  final p = hhmm.split(':');
  return (int.tryParse(p.first) ?? 0) * 60 + (p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
}

String hhmm(int hour, int minute) =>
    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

/// 42.5 → '42.5', 3 → '3'.
String qtyText(double v) {
  if (v == v.roundToDouble()) return v.toStringAsFixed(0);
  return v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

class PersonTimes {
  String timeIn;
  String timeOut;
  PersonTimes([this.timeIn = kDefaultTimeIn, this.timeOut = kDefaultTimeOut]);
}

/// One line under "More NATRAX services". [count] is tests / units / hours
/// for a counted service, bags a day for sand bags; [from]/[to] the first
/// and last day of a hire.
class MoreService {
  bool on;
  double count;
  DateTime from;
  DateTime to;
  MoreService({this.on = false, this.count = 0, required this.from, required this.to});
}

/// "Something else": what it was and how many. A record, never a cost.
class OtherItem {
  String name;
  int count;
  OtherItem([this.name = '', this.count = 1]);
}

/// Something to put right before sending.
enum DraftProblem { nothing, noProgramme, outBeforeIn, deadWeightTons, hireDays, otherName }

class DraftIssue {
  final DraftProblem problem;

  /// The person or service it is about, when there is one.
  final String? subject;
  const DraftIssue(this.problem, [this.subject]);
}

class FieldDraft {
  DateTime date;
  String? programme;

  /// The waiting entry this corrects, when there is one; null for a new day.
  String? id;
  String? clientId;

  /// Who came, in the order they were ticked.
  final Map<String, PersonTimes> people = {};

  /// Names typed on this phone that are not on the roster.
  final List<String> addedNames = [];

  int bisleri = 0;
  double evKwh = 0;
  bool workshop = false;
  bool moicars = false;
  bool natraxDeadWeight = false;
  double dwTons = 0;
  late DateTime dwFrom;
  late DateTime dwTo;
  int dwBags = 0;
  int rims = 0;
  final Map<String, MoreService> more = {};
  final List<OtherItem> other = [];
  String note = '';

  /// Sent from a trial build: never added to the records ([kFieldTrialBuild]).
  bool trial = kFieldTrialBuild;

  FieldDraft({required DateTime date, this.programme}) : date = dayOf(date) {
    dwFrom = this.date;
    dwTo = this.date;
  }

  int get headCount => people.length;

  bool isTicked(String name) => _key(name) != null;

  String? _key(String name) {
    final n = name.trim().toLowerCase();
    for (final k in people.keys) {
      if (k.trim().toLowerCase() == n) return k;
    }
    return null;
  }

  void tick(String name, bool on) {
    final k = _key(name);
    if (on && k == null) people[name.trim()] = PersonTimes();
    if (!on && k != null) people.remove(k);
  }

  PersonTimes? timesOf(String name) {
    final k = _key(name);
    return k == null ? null : people[k];
  }

  /// The service line for [code] under "More NATRAX services", made on first use.
  MoreService moreOf(String code) =>
      more.putIfAbsent(code, () => MoreService(from: date, to: date));

  /// Moves the day. Hire dates that were still on the old day move with it.
  void moveTo(DateTime d) {
    final old = date;
    date = dayOf(d);
    if (dwFrom == old) dwFrom = date;
    if (dwTo == old) dwTo = date;
    for (final m in more.values) {
      if (m.from == old) m.from = date;
      if (m.to == old) m.to = date;
    }
  }

  FieldPayload toPayload() {
    final services = <FieldService>[];
    if (bisleri > 0) services.add(FieldService(kBisleriCode, count: bisleri.toDouble()));
    if (evKwh > 0) services.add(FieldService(kEvCode, kwh: evKwh));
    if (natraxDeadWeight) {
      services.add(FieldService(kNatraxDeadWeightCode,
          tons: dwTons, from: dwFrom, to: dwTo, bags: dwBags));
    }
    for (final s in moreNatraxServices) {
      final m = more[s.code];
      if (m == null) continue;
      switch (s.input) {
        case NatraxServiceInput.perQty:
          if (m.count > 0) services.add(FieldService(s.code, count: m.count));
        case NatraxServiceInput.perDay:
          if (m.on) {
            services.add(FieldService(s.code,
                count: s.code == kSandBagsCode ? m.count : 0, from: m.from, to: m.to));
          }
        case NatraxServiceInput.evCharger:
          if (m.count > 0) services.add(FieldService(s.code, kwh: m.count));
        case NatraxServiceInput.deadWeight:
          if (m.on) services.add(FieldService(s.code, tons: m.count, from: m.from, to: m.to));
      }
    }
    return FieldPayload(
      people: [
        for (final e in people.entries)
          FieldPerson(e.key, timeIn: e.value.timeIn, timeOut: e.value.timeOut),
      ],
      workshop: workshop,
      moicarsDeadWeight: moicars,
      services: services,
      items: [
        if (rims > 0) FieldItem(kRimsRentalItem, quantity: rims.toDouble()),
        for (final o in other)
          if (o.name.trim().isNotEmpty && o.count > 0)
            FieldItem(o.name.trim(), quantity: o.count.toDouble()),
      ],
      note: note.trim(),
      trial: trial,
    );
  }

  /// What stops this being sent, in the order the form shows it.
  List<DraftIssue> issues() {
    final out = <DraftIssue>[];
    final p = toPayload();
    final blankOther = other.any((o) => o.name.trim().isEmpty && o.count > 0);
    if (p.isEmpty && !blankOther) out.add(const DraftIssue(DraftProblem.nothing));
    if ((programme ?? '').trim().isEmpty) out.add(const DraftIssue(DraftProblem.noProgramme));
    for (final e in people.entries) {
      if (minutesOf(e.value.timeOut) <= minutesOf(e.value.timeIn)) {
        out.add(DraftIssue(DraftProblem.outBeforeIn, e.key));
      }
    }
    if (natraxDeadWeight) {
      if (dwTons <= 0) out.add(const DraftIssue(DraftProblem.deadWeightTons));
      if (dwTo.isBefore(dwFrom)) out.add(const DraftIssue(DraftProblem.hireDays, kNatraxDeadWeightCode));
    }
    for (final s in moreNatraxServices) {
      final m = more[s.code];
      if (m != null && m.on && s.input == NatraxServiceInput.perDay && m.to.isBefore(m.from)) {
        out.add(DraftIssue(DraftProblem.hireDays, s.code));
      }
    }
    if (blankOther) out.add(const DraftIssue(DraftProblem.otherName));
    return out;
  }

  /// A fingerprint of what would be sent, to tell whether anything changed.
  String get signature => jsonEncode({
        'd': dateKeyOf(date),
        'p': programme,
        'x': toPayload().toJson(),
        'o': [for (final o in other) '${o.name}|${o.count}'],
      });

  FieldSubmission toSubmission({required String clientId, String? submittedName}) =>
      FieldSubmission(
        id: id,
        clientId: clientId,
        entryDate: date,
        projectName: programme,
        payload: toPayload(),
        submittedName: submittedName,
      );

  /// Opens a sent entry for correcting: the same id and client id, so a
  /// resend updates it rather than making a second.
  factory FieldDraft.fromSubmission(FieldSubmission s) {
    final d = FieldDraft(date: s.entryDate, programme: s.projectName)
      ..id = s.id
      ..clientId = s.clientId;
    final p = s.payload;
    for (final person in p.people) {
      d.people[person.name] =
          PersonTimes(person.timeIn ?? kDefaultTimeIn, person.timeOut ?? kDefaultTimeOut);
    }
    d.workshop = p.workshop;
    d.moicars = p.moicarsDeadWeight;
    for (final f in p.services) {
      switch (f.code) {
        case kBisleriCode:
          d.bisleri += f.count.round();
        case kEvCode:
          d.evKwh += f.kwh;
        case kNatraxDeadWeightCode:
          d.natraxDeadWeight = true;
          d.dwTons = f.tons;
          d.dwFrom = dayOf(f.from ?? s.entryDate);
          d.dwTo = dayOf(f.to ?? s.entryDate);
          d.dwBags = f.bags;
        default:
          final svc = natraxServiceByCode(f.code);
          if (svc == null) continue;
          final m = d.moreOf(f.code);
          if (svc.input == NatraxServiceInput.perDay) {
            m
              ..on = true
              ..count = f.count
              ..from = dayOf(f.from ?? s.entryDate)
              ..to = dayOf(f.to ?? s.entryDate);
          } else {
            m.count = f.count;
          }
      }
    }
    for (final i in p.items) {
      if (i.item.trim().toLowerCase() == kRimsRentalItem.toLowerCase()) {
        d.rims += i.quantity.round();
      } else {
        d.other.add(OtherItem(i.item, i.quantity.round()));
      }
    }
    d.note = p.note;
    d.trial = p.trial || kFieldTrialBuild;
    return d;
  }
}
