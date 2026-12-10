// Field entries: what the technician sends from the TrackLog Field app, and
// how an approved one becomes ordinary TrackLog records.
//
// Pure: no database here, so the money rules are unit-tested
// (test/field_submission_test.dart). FieldSubmissionService does the I/O;
// public.approve_field_submission() (migration 20261209120000) writes the
// plan in one transaction.

import 'package:intl/intl.dart';

import 'muster_service.dart'
    show MusterDay, MusterKind, MusterKindX, MusterService, kDeadWeightRatePerDay, kWorkshopRatePerDay,
        kWaitingForPo, musterPoLabel;
import 'natrax_service_catalog.dart';

/// "Rims rental" is a record of the day, never a cost (the owner, 9 Dec
/// 2026). It is the item name in muster_entries.
const String kRimsRentalItem = 'Rims rental';

String _dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? _parseDate(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;

double _num(Object? v, [double fallback = 0]) => v is num ? v.toDouble() : fallback;

/// One person on site that day, with when they came and went ('HH:mm').
class FieldPerson {
  final String name;
  final String? timeIn;
  final String? timeOut;
  const FieldPerson(this.name, {this.timeIn, this.timeOut});

  Map<String, dynamic> toJson() => {
        'name': name.trim(),
        if (timeIn != null) 'in': timeIn,
        if (timeOut != null) 'out': timeOut,
      };

  factory FieldPerson.fromJson(Map<String, dynamic> j) => FieldPerson(
        (j['name'] as String? ?? '').trim(),
        timeIn: j['in'] as String?,
        timeOut: j['out'] as String?,
      );
}

/// One NATRAX service line as logged on the phone: a count (tests, jars,
/// bags a day), the first and last day of a hire, kWh, or tons.
class FieldService {
  final String code;
  final double count;
  final DateTime? from;
  final DateTime? to;
  final double kwh;
  final double tons;
  final int bags;
  const FieldService(this.code,
      {this.count = 0, this.from, this.to, this.kwh = 0, this.tons = 0, this.bags = 0});

  Map<String, dynamic> toJson() => {
        'code': code,
        if (count != 0) 'count': count,
        if (from != null) 'from': _dateKey(from!),
        if (to != null) 'to': _dateKey(to!),
        if (kwh != 0) 'kwh': kwh,
        if (tons != 0) 'tons': tons,
        if (bags != 0) 'bags': bags,
      };

  factory FieldService.fromJson(Map<String, dynamic> j) => FieldService(
        j['code'] as String? ?? '',
        count: _num(j['count']),
        from: _parseDate(j['from']),
        to: _parseDate(j['to']),
        kwh: _num(j['kwh']),
        tons: _num(j['tons']),
        bags: _num(j['bags']).round(),
      );
}

/// Something used that day that is recorded but never costed (rims
/// rental, a visitor, a weigh-bridge visit not billed by NATRAX).
class FieldItem {
  final String item;
  final double quantity;
  final String note;
  const FieldItem(this.item, {this.quantity = 1, this.note = ''});

  Map<String, dynamic> toJson() => {
        'item': item.trim(),
        'qty': quantity,
        if (note.trim().isNotEmpty) 'note': note.trim(),
      };

  factory FieldItem.fromJson(Map<String, dynamic> j) => FieldItem(
        (j['item'] as String? ?? '').trim(),
        quantity: _num(j['qty'], 1),
        note: j['note'] as String? ?? '',
      );
}

/// Everything the technician logged for one day.
/// A trial build of TrackLog Field (`--dart-define=FIELD_TRIAL=true`, set in
/// .github/workflows/android.yml). The owner tries the apps first (9 Dec
/// 2026: "just make dummy logs if I use"); every entry it sends is marked
/// [FieldPayload.trial] and is never added to the records.
const bool kFieldTrialBuild = bool.fromEnvironment('FIELD_TRIAL');

/// The review note on a trial entry once it is approved.
const String kTrialReviewNote = 'TRIAL entry: approved, nothing added to the records.';

class FieldPayload {
  static const int version = 1;

  final List<FieldPerson> people;

  /// The NATRAX workshop bay was used (a muster workshop day, ₹5,000
  /// accrued, worst case).
  final bool workshop;

  /// The MOICARS 250 kg dead-weight block was on hire (a muster dead-weight
  /// day, ₹450). Not NATRAX's per-ton dead weight, which is service S11.
  final bool moicarsDeadWeight;

  final List<FieldService> services;
  final List<FieldItem> items;
  final String note;

  /// Sent from a trial build of TrackLog Field (the owner's practice run,
  /// 9 Dec 2026): approving it marks it approved and writes NOTHING to the
  /// records (FieldSubmissionService.approve).
  final bool trial;

  const FieldPayload({
    this.people = const [],
    this.workshop = false,
    this.moicarsDeadWeight = false,
    this.services = const [],
    this.items = const [],
    this.note = '',
    this.trial = false,
  });

  bool get isEmpty =>
      people.isEmpty && !workshop && !moicarsDeadWeight && services.isEmpty && items.isEmpty;

  Map<String, dynamic> toJson() => {
        'v': version,
        'people': [for (final p in people) p.toJson()],
        'workshop': workshop,
        'moicars_dead_weight': moicarsDeadWeight,
        'services': [for (final s in services) s.toJson()],
        'items': [for (final i in items) i.toJson()],
        if (note.trim().isNotEmpty) 'note': note.trim(),
        if (trial) 'trial': true,
      };

  factory FieldPayload.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> list(String k) =>
        ((j[k] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    return FieldPayload(
      people: list('people').map(FieldPerson.fromJson).where((p) => p.name.isNotEmpty).toList(),
      workshop: j['workshop'] == true,
      moicarsDeadWeight: j['moicars_dead_weight'] == true,
      services: list('services').map(FieldService.fromJson).toList(),
      items: list('items').map(FieldItem.fromJson).where((i) => i.item.isNotEmpty).toList(),
      note: j['note'] as String? ?? '',
      trial: j['trial'] == true,
    );
  }
}

enum FieldStatus { pending, approved, rejected, withdrawn }

FieldStatus fieldStatusOf(String? s) => switch (s) {
      'approved' => FieldStatus.approved,
      'rejected' => FieldStatus.rejected,
      'withdrawn' => FieldStatus.withdrawn,
      _ => FieldStatus.pending,
    };

/// One day's entry, waiting for approval or decided.
class FieldSubmission {
  final String? id;

  /// Made on the phone when the entry is first saved, so a resend after a
  /// dropped connection is refused as a duplicate, not stored twice.
  final String clientId;
  final DateTime entryDate;
  final String? projectName;
  final FieldPayload payload;
  final FieldStatus status;
  final String? submittedEmail;
  final String? submittedName;
  final DateTime? submittedAt;
  final String? reviewedBy;
  final DateTime? reviewedAt;
  final String? reviewNote;
  final Map<String, dynamic>? merged;

  const FieldSubmission({
    this.id,
    required this.clientId,
    required this.entryDate,
    this.projectName,
    required this.payload,
    this.status = FieldStatus.pending,
    this.submittedEmail,
    this.submittedName,
    this.submittedAt,
    this.reviewedBy,
    this.reviewedAt,
    this.reviewNote,
    this.merged,
  });

  String get dateKey => _dateKey(entryDate);

  /// The row the phone inserts. Status, sender and review fields are set by
  /// the database defaults and policies, never by the phone.
  Map<String, dynamic> toInsertJson() => {
        'client_id': clientId,
        'entry_date': dateKey,
        'project_name': projectName,
        'payload': payload.toJson(),
        'submitted_name': submittedName,
      };

  /// For the phone's own outbox (kept until the database has it).
  Map<String, dynamic> toLocalJson() => {
        ...toInsertJson(),
        if (id != null) 'id': id,
        'status': status.name,
      };

  factory FieldSubmission.fromJson(Map<String, dynamic> j) => FieldSubmission(
        id: j['id'] as String?,
        clientId: j['client_id'] as String? ?? '',
        entryDate: DateTime.parse(j['entry_date'] as String),
        projectName: j['project_name'] as String?,
        payload: FieldPayload.fromJson(
            (j['payload'] as Map?)?.cast<String, dynamic>() ?? const {}),
        status: fieldStatusOf(j['status'] as String?),
        submittedEmail: j['submitted_email'] as String?,
        submittedName: j['submitted_name'] as String?,
        submittedAt: _parseDate(j['submitted_at']),
        reviewedBy: j['reviewed_by'] as String?,
        reviewedAt: _parseDate(j['reviewed_at']),
        reviewNote: j['review_note'] as String?,
        merged: (j['merged'] as Map?)?.cast<String, dynamic>(),
      );

  FieldSubmission copyWith({
    String? id,
    DateTime? entryDate,
    String? projectName,
    FieldPayload? payload,
    FieldStatus? status,
  }) =>
      FieldSubmission(
        id: id ?? this.id,
        clientId: clientId,
        entryDate: entryDate ?? this.entryDate,
        projectName: projectName ?? this.projectName,
        payload: payload ?? this.payload,
        status: status ?? this.status,
        submittedEmail: submittedEmail,
        submittedName: submittedName,
        submittedAt: submittedAt,
        reviewedBy: reviewedBy,
        reviewedAt: reviewedAt,
        reviewNote: reviewNote,
        merged: merged,
      );
}

/// One line the owner sees before approving, with its money, and can leave
/// out. [key] names it for leaving out; [amount] is null for a line that
/// costs nothing.
class PlanLine {
  final String key;
  final String title;
  final String detail;
  final double? amount;

  /// Accrued at the full rate as a ceiling (workshop), not money owed.
  final bool worstCase;
  final bool leftOut;
  const PlanLine(this.key, this.title, this.detail,
      {this.amount, this.worstCase = false, this.leftOut = false});
}

/// What approving an entry writes, row for row, as the web app would have
/// written it. [toJson] is the `p_plan` of approve_field_submission().
class FieldMergePlan {
  final List<Map<String, dynamic>> muster;
  final List<Map<String, dynamic>> entries;
  final Map<String, dynamic>? servicesSession;
  final List<Map<String, dynamic>> serviceLines;
  final List<Map<String, dynamic>> attendance;
  final List<PlanLine> lines;

  /// Worth a look, but approving is allowed.
  final List<String> warnings;

  /// Must be put right first (or the line left out).
  final List<String> blockers;

  /// The version of the entry this plan was built from. The database refuses
  /// the approval if the technician changed the entry since
  /// (approve_field_submission_checked), so a correction is never lost by
  /// approving the older version on screen.
  final Map<String, dynamic>? expected;

  const FieldMergePlan({
    required this.muster,
    required this.entries,
    required this.servicesSession,
    required this.serviceLines,
    required this.attendance,
    required this.lines,
    required this.warnings,
    required this.blockers,
    this.expected,
  });

  bool get canApprove => blockers.isEmpty && !isEmpty;
  bool get isEmpty =>
      muster.isEmpty && entries.isEmpty && serviceLines.isEmpty && attendance.isEmpty;

  /// Money the lines that are kept will add, before GST (nil, SEZ).
  double get total =>
      lines.where((l) => !l.leftOut).fold(0.0, (s, l) => s + (l.amount ?? 0));

  Map<String, dynamic> toJson() => {
        'muster': muster,
        'entries': entries,
        'services_session': servicesSession,
        'service_lines': serviceLines,
        'attendance': attendance,
        if (expected != null) 'expected': expected,
      };

  /// [manpowerPo] is the manpower PO in force (MusterService.nextManpowerPo)
  /// and [manpowerRatePerDay] its day rate, for the price shown. [existing]
  /// is what the muster already holds for the entry's date.
  /// [alreadyPresent] is who attendance_log already has that day, name key
  /// (lower-case, trimmed, as the database's unique index) to programme,
  /// from earlier approvals: added to the day's head count. [leaveOut] are
  /// the [PlanLine.key]s the owner unticked. [today] stops future dates.
  static FieldMergePlan build({
    required FieldSubmission sub,
    required String? manpowerPo,
    double? manpowerRatePerDay,
    String trackPo = MusterService.kCurrentTrackBookingPo,
    List<MusterDay> existing = const [],
    Map<String, String?> alreadyPresent = const {},
    Set<String> leaveOut = const {},
    DateTime? today,
  }) {
    final p = sub.payload;
    final date = sub.dateKey;
    final project = sub.projectName;
    final from = (sub.submittedName ?? sub.submittedEmail ?? '').trim();
    final stamp = from.isEmpty ? 'From the field app' : 'From the field app ($from)';

    final muster = <Map<String, dynamic>>[];
    final entries = <Map<String, dynamic>>[];
    final serviceLines = <Map<String, dynamic>>[];
    final attendance = <Map<String, dynamic>>[];
    final lines = <PlanLine>[];
    final warnings = <String>[];
    final blockers = <String>[];

    final now = today ?? DateTime.now();
    if (DateTime(sub.entryDate.year, sub.entryDate.month, sub.entryDate.day)
        .isAfter(DateTime(now.year, now.month, now.day))) {
      blockers.add('The date $date is in the future.');
    }

    MusterDay? already(MusterKind kind, String po) {
      for (final d in existing) {
        if (d.dateKey == date && d.kind == kind && d.poNumber.trim() == po.trim()) return d;
      }
      return null;
    }

    bool kept(String key) => !leaveOut.contains(key);

    // ── Manpower: the head count, and the names behind it.
    if (p.people.isNotEmpty) {
      const key = 'manpower';
      final n = p.people.length;
      // No manpower PO with days left: the day is kept, waiting for a PO,
      // rather than refused (the owner, 10 Dec 2026, on cancelling MOICARS
      // PO 8242443273: "consider as a pending and waiting for PO").
      final po = (manpowerPo?.trim() ?? '').isEmpty ? kWaitingForPo : manpowerPo!.trim();
      if (po == kWaitingForPo) {
        warnings.add('No manpower PO has days left: the manpower is kept as waiting for a PO, '
            'and moves onto the new PO from the Muster once it is added.');
      }
      // The muster holds ONE manpower row per day and PO, so a second
      // programme's entry for the same day must not overwrite the first's
      // count. People already recorded that day (attendance_log, written by
      // earlier approvals) are added, each person once.
      final mine = {for (final x in p.people) _nameKey(x.name)};
      final others = {
        for (final e in alreadyPresent.entries)
          if (!mine.contains(e.key)) e.key: e.value
      };
      final dayTotal = mine.length + others.length;
      final added = others.isEmpty ? n : mine.where((k) => !alreadyPresent.containsKey(k)).length;
      var detail = musterPoLabel(po);
      if (po.isNotEmpty) {
        if (others.isNotEmpty) {
          final progs = {for (final v in others.values) if ((v ?? '').trim().isNotEmpty) v!.trim()};
          detail += ' · ${others.length} more already recorded that day'
              '${progs.isEmpty ? '' : ' (${progs.join(', ')})'} → $dayTotal in the muster';
          if (progs.any((x) => x != (project ?? '').trim())) {
            warnings.add('The muster keeps one manpower row per day, so all $dayTotal people on '
                '$date will show under ${project ?? 'this programme'}.');
          }
        }
        final had = already(MusterKind.manpower, po);
        if (had != null && others.isEmpty) {
          detail += had.headCount == n
              ? ' · already in the muster, same count'
              : ' · replaces ${had.headCount} already in the muster';
        } else if (had != null && had.headCount > dayTotal) {
          detail += ' · replaces ${had.headCount} already in the muster';
        }
        final elsewhere = existing.where((d) =>
            d.dateKey == date && d.kind == MusterKind.manpower && d.poNumber.trim() != po);
        for (final d in elsewhere) {
          warnings.add('The muster also has ${d.headCount} manpower on PO ${d.poNumber} '
              'that day. Check the same people are not counted twice.');
        }
      }
      lines.add(PlanLine(key, 'Manpower: $n ${n == 1 ? 'person' : 'people'}', detail,
          // What this approval adds: people already counted that day are
          // not paid for twice.
          amount: manpowerRatePerDay == null ? null : manpowerRatePerDay * added,
          leftOut: !kept(key)));
      if (kept(key)) {
        if (dayTotal > 50) {
          blockers.add('$dayTotal people is more than the muster allows for one day (50).');
        } else {
          muster.add({
            'muster_date': date,
            'po_number': po,
            'kind': MusterKind.manpower.dbValue,
            'head_count': dayTotal,
            'project_name': project,
            'notes': stamp,
          });
          for (final person in p.people) {
            attendance.add({
              'name': person.name,
              'time_in': person.timeIn,
              'time_out': person.timeOut,
              'po_number': po,
            });
          }
        }
      }
    }

    // ── Workshop bay: a muster day on the track PO, accrued as worst case.
    if (p.workshop) {
      const key = 'workshop';
      final had = already(MusterKind.workshop, trackPo);
      lines.add(PlanLine(key, 'Workshop day',
          'PO $trackPo${had != null ? ' · already in the muster, no change' : ''}',
          amount: had != null ? 0 : kWorkshopRatePerDay,
          worstCase: true,
          leftOut: !kept(key)));
      if (kept(key)) {
        muster.add({
          'muster_date': date,
          'po_number': trackPo,
          'kind': MusterKind.workshop.dbValue,
          'head_count': 0,
          'project_name': project,
          'notes': stamp,
        });
      }
    }

    // ── MOICARS dead-weight block: a muster day on the manpower PO, never
    // a man-day.
    if (p.moicarsDeadWeight) {
      const key = 'deadweight';
      // Waiting for a PO, as the manpower is, when no PO has days left.
      final po = (manpowerPo?.trim() ?? '').isEmpty ? kWaitingForPo : manpowerPo!.trim();
      final had = already(MusterKind.deadweight, po);
      lines.add(PlanLine(key, 'Dead weight (MOICARS block)',
          '${musterPoLabel(po)}${had != null ? ' · already in the muster, no change' : ''}',
          amount: had != null ? 0 : kDeadWeightRatePerDay,
          leftOut: !kept(key)));
      if (kept(key)) {
        muster.add({
          'muster_date': date,
          'po_number': po,
          'kind': MusterKind.deadweight.dbValue,
          'head_count': 0,
          'project_name': project,
          'notes': stamp,
        });
      }
    }

    // ── NATRAX services: lines on an "Other Services" container.
    var hasNatraxDeadWeight = false;
    for (var i = 0; i < p.services.length; i++) {
      final f = p.services[i];
      final key = 'svc:$i';
      final s = natraxServiceByCode(f.code);
      // A line that cannot be priced still gets a row, so the owner can
      // untick it and approve the rest of the day instead of rejecting all.
      if (s == null) {
        lines.add(PlanLine(key, 'Service "${f.code}"', 'Not known to this app version · cannot be priced',
            leftOut: !kept(key)));
        if (kept(key)) blockers.add('Unknown NATRAX service "${f.code}". Untick it to approve the rest.');
        continue;
      }
      final needsDays =
          s.input == NatraxServiceInput.perDay || s.input == NatraxServiceInput.deadWeight;
      if (needsDays && (f.from == null || f.to == null || f.to!.isBefore(f.from!))) {
        lines.add(PlanLine(key, s.name, 'First and last day missing or the wrong way round',
            leftOut: !kept(key)));
        if (kept(key)) {
          blockers.add('${s.name}: the first and last day are missing or the wrong way round. '
              'Untick it to approve the rest.');
        }
        continue;
      }
      final line = natraxServiceLine(s,
          count: f.count, from: f.from, to: f.to, kwh: f.kwh, tons: f.tons, bags: f.bags);
      if (line.quantity <= 0) {
        warnings.add('${s.name} has nothing to bill, so it is left out.');
        continue;
      }
      if (s.code == 'S11') hasNatraxDeadWeight = true;
      lines.add(PlanLine(key, s.name,
          '${_qty(line.quantity)} × ${_rate(s.rate)} · ${s.unit} · track PO'
          '${line.notes.isEmpty ? '' : ' · ${line.notes}'}',
          amount: line.quantity * s.rate,
          leftOut: !kept(key)));
      if (kept(key)) {
        serviceLines.add({
          'service_name': s.name,
          'quantity': line.quantity,
          'rate': s.rate,
          'notes': line.notes.isEmpty ? stamp : '${line.notes} · $stamp',
        });
      }
    }
    if (hasNatraxDeadWeight && p.moicarsDeadWeight) {
      warnings.add('Two kinds of dead weight that day: the MOICARS block and NATRAX '
          'per ton. Check it is not the same weight twice.');
    }
    if (serviceLines.isNotEmpty && (project == null || project.trim().isEmpty)) {
      blockers.add('Services need a programme to be charged to.');
    }

    // ── Records that cost nothing: rims rental and anything else.
    for (var i = 0; i < p.items.length; i++) {
      final it = p.items[i];
      final key = 'item:$i';
      lines.add(PlanLine(key, it.item,
          '${_qty(it.quantity)} · a record, no cost${it.note.isEmpty ? '' : ' · ${it.note}'}',
          leftOut: !kept(key)));
      if (kept(key)) {
        entries.add({
          'entry_date': date,
          'item': it.item,
          'quantity': it.quantity,
          'rate': null,
          'project_name': project,
          'po_number': null,
          'notes': it.note.isEmpty ? stamp : '${it.note} · $stamp',
        });
      }
    }

    return FieldMergePlan(
      muster: muster,
      entries: entries,
      servicesSession: serviceLines.isEmpty
          ? null
          : {
              // As Manual Entry: 08:00 on the day, no zone.
              'started_at':
                  DateTime(sub.entryDate.year, sub.entryDate.month, sub.entryDate.day, 8)
                      .toIso8601String(),
              'project_name': project,
              'venue': 'NATRAX',
              'notes': 'Other Services Log — Field app',
            },
      serviceLines: serviceLines,
      attendance: attendance,
      lines: lines,
      warnings: warnings,
      blockers: blockers,
      expected: {
        'entry_date': sub.dateKey,
        'project_name': sub.projectName,
        'payload': sub.payload.toJson(),
      },
    );
  }

  static String _qty(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');

  /// ₹21,000 or ₹67.80, in Indian grouping.
  static String _rate(double v) => NumberFormat.currency(
          locale: 'en_IN', symbol: '₹', decimalDigits: v == v.roundToDouble() ? 0 : 2)
      .format(v);
}

/// A person's name as attendance_log's unique index compares it:
/// lower(btrim(name)).
String _nameKey(String name) => name.trim().toLowerCase();

/// [_nameKey] for other files (the approval inputs read attendance_log).
String fieldNameKey(String name) => _nameKey(name);
