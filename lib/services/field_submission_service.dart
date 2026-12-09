import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'engineer_auth_service.dart';
import 'field_submission.dart';
import 'muster_service.dart';
import 'po_budget_loader.dart';

/// Where the signed-in account stands with the field apps.
enum FieldAccess {
  /// May approve, and may also send entries (a TrackLog writer).
  writer,

  /// An approved technician: may send entries, sees no money.
  technician,

  /// Has asked for access; waiting for the owner.
  requested,

  /// Turned away by the owner.
  blocked,

  /// Signed in, has not asked yet.
  none,
}

/// One technician account, as the owner sees it.
class FieldUser {
  final String email;
  final String name;
  final String? phone;
  final String status;
  final DateTime? requestedAt;
  const FieldUser(this.email, this.name, this.phone, this.status, this.requestedAt);

  factory FieldUser.fromJson(Map<String, dynamic> j) => FieldUser(
        j['email'] as String,
        (j['display_name'] as String?) ?? '',
        j['phone'] as String?,
        (j['status'] as String?) ?? 'requested',
        DateTime.tryParse((j['requested_at'] as String?) ?? ''),
      );
}

/// What an approval needs to know about the muster for one day.
typedef ApprovalContext = ({
  String? manpowerPo,
  double? manpowerRatePerDay,
  List<MusterDay> existing,
});

/// The field apps' reads and writes.
///
/// The technician's side keeps every entry in an outbox on the phone until
/// the database has it, so an entry made with no signal is sent later by
/// itself (on start, on resume, and after each save).
class FieldSubmissionService {
  FieldSubmissionService._();
  static final FieldSubmissionService instance = FieldSubmissionService._();

  SupabaseClient get _db => Supabase.instance.client;
  static const _outboxKey = 'tracklog_field_outbox_v1';

  /// Entries waiting for approval, for the badge on the Approvals tab.
  final ValueNotifier<int> pendingCount = ValueNotifier(0);

  /// Entries still on this phone, not yet in the database.
  final ValueNotifier<int> outboxCount = ValueNotifier(0);

  String? get _email => _db.auth.currentUser?.email;

  static String newClientId() {
    final r = Random.secure();
    final tail = List.generate(4, (_) => r.nextInt(1 << 16).toRadixString(16).padLeft(4, '0')).join();
    return '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}-$tail';
  }

  // ── Access ──────────────────────────────────────────────────────────────

  Future<FieldAccess> access() async {
    if (_db.auth.currentUser == null) return FieldAccess.none;
    if (await EngineerAuthService.instance.canWrite(refresh: true)) return FieldAccess.writer;
    final row = await _db
        .from('field_users')
        .select('status')
        .ilike('email', _email ?? '')
        .maybeSingle();
    return switch (row?['status'] as String?) {
      'approved' => FieldAccess.technician,
      'requested' => FieldAccess.requested,
      'blocked' => FieldAccess.blocked,
      _ => FieldAccess.none,
    };
  }

  Future<void> requestAccess({required String name, String? phone}) async {
    final email = _email;
    if (email == null) throw StateError('Not signed in');
    await _db.from('field_users').insert({
      'email': email.toLowerCase(),
      'display_name': name.trim(),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
    });
  }

  // ── Technician side ─────────────────────────────────────────────────────

  /// Names on the roster, A–Z.
  Future<List<String>> roster() async {
    final rows = await _db
        .from('manpower_roster')
        .select('name')
        .eq('active', true)
        .order('name');
    return [for (final r in (rows as List)) (r['name'] as String).trim()];
  }

  /// This account's entries, newest day first, plus anything still only on
  /// the phone.
  Future<List<FieldSubmission>> mine({int days = 60}) async {
    final since = DateTime.now().subtract(Duration(days: days));
    final rows = await _db
        .from('field_submissions')
        .select()
        .eq('submitted_by', _db.auth.currentUser!.id)
        .gte('entry_date', since.toIso8601String().substring(0, 10))
        .order('entry_date', ascending: false)
        .order('submitted_at', ascending: false);
    return [for (final r in (rows as List)) FieldSubmission.fromJson(r.cast<String, dynamic>())];
  }

  Future<List<FieldSubmission>> outbox() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_outboxKey) ?? const [];
    final out = <FieldSubmission>[];
    for (final s in raw) {
      try {
        out.add(FieldSubmission.fromJson((jsonDecode(s) as Map).cast<String, dynamic>()));
      } catch (_) {
        // A damaged entry is dropped rather than blocking the rest.
      }
    }
    outboxCount.value = out.length;
    return out;
  }

  Future<void> _saveOutbox(List<FieldSubmission> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        _outboxKey, [for (final i in items) jsonEncode(i.toLocalJson())]);
    outboxCount.value = items.length;
  }

  /// Saves [sub] on the phone, then tries to send everything waiting.
  /// Returns true when [sub] reached the database now; false when it is
  /// kept on the phone to send later.
  Future<bool> send(FieldSubmission sub) async {
    final items = (await outbox()).where((i) => i.clientId != sub.clientId).toList()
      ..add(sub);
    await _saveOutbox(items);
    await flush();
    return !(await outbox()).any((i) => i.clientId == sub.clientId);
  }

  /// Sends whatever is waiting on the phone. Safe to call any time: an entry
  /// the database already has is recognised by its client id.
  ///
  /// Three outcomes per entry: sent; kept on the phone (no signal, or a
  /// passing server error) to try again; or refused for good, moved to
  /// [refused] with the reason so the technician sees it instead of a banner
  /// promising it will go "when there is signal" forever.
  Future<int> flush() async {
    if (_db.auth.currentUser == null) return 0;
    final items = await outbox();
    final left = <FieldSubmission>[];
    final refusals = <FieldRefusal>[];
    var sent = 0;
    for (final i in items) {
      try {
        if (i.id != null) {
          // A correction to an entry still waiting. No row back means it was
          // approved, rejected or withdrawn meanwhile, and the change would
          // otherwise vanish while looking sent.
          final rows = await _correct(i, 'id', i.id!);
          if (rows.isEmpty) {
            refusals.add(FieldRefusal(i, FieldRefusalReason.decided));
          } else {
            sent++;
          }
        } else {
          try {
            await _db.from('field_submissions').insert(i.toInsertJson());
          } on PostgrestException catch (e) {
            if (e.code != '23505') rethrow;
            // Already there from an earlier try whose answer was lost. Send
            // this version over it, in case it was corrected on the phone
            // since; a row decided meanwhile keeps what was decided.
            await _correct(i, 'client_id', i.clientId);
          }
          sent++;
        }
      } on PostgrestException catch (e) {
        if (_refusedForGood.contains(e.code)) {
          refusals.add(FieldRefusal(
              i, e.code == '42501' ? FieldRefusalReason.notAllowed : FieldRefusalReason.invalid));
        } else {
          left.add(i); // e.g. an expired sign-in or a server hiccup
        }
      } catch (_) {
        left.add(i); // No signal: try again later.
      }
    }
    await _saveOutbox(left);
    if (refusals.isNotEmpty) {
      final keep = (await refused())
          .where((r) => !refusals.any((n) => n.sub.clientId == r.sub.clientId));
      await _saveRefused([...keep, ...refusals]);
    }
    return sent;
  }

  /// Database answers that will not change on a retry: 42501 the account may
  /// not send (not approved yet, or blocked); the rest a value it rejects.
  static const _refusedForGood = {
    '42501', '23502', '23503', '23514', '22003', '22007', '22008', '22023', '22P02',
  };

  Future<List<Map<String, dynamic>>> _correct(FieldSubmission i, String column, String value) =>
      _db
          .from('field_submissions')
          .update({
            'entry_date': i.dateKey,
            'project_name': i.projectName,
            'payload': i.payload.toJson(),
          })
          .eq(column, value)
          .eq('status', 'pending')
          .select('id');

  static const _refusedKey = 'tracklog_field_refused_v1';

  /// How many entries were refused for good, for the field app's banner.
  final ValueNotifier<int> refusedCount = ValueNotifier(0);

  /// Entries the database refused for good, newest last. Kept on the phone
  /// until the technician removes them, so nothing disappears unseen.
  Future<List<FieldRefusal>> refused() async {
    final prefs = await SharedPreferences.getInstance();
    final out = <FieldRefusal>[];
    for (final s in prefs.getStringList(_refusedKey) ?? const <String>[]) {
      try {
        final j = (jsonDecode(s) as Map).cast<String, dynamic>();
        out.add(FieldRefusal(
          FieldSubmission.fromJson((j['sub'] as Map).cast<String, dynamic>()),
          FieldRefusalReason.values.firstWhere((r) => r.name == j['reason'],
              orElse: () => FieldRefusalReason.invalid),
        ));
      } catch (_) {
        // A damaged entry is dropped rather than blocking the rest.
      }
    }
    refusedCount.value = out.length;
    return out;
  }

  Future<void> _saveRefused(List<FieldRefusal> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_refusedKey, [
      for (final r in items) jsonEncode({'sub': r.sub.toLocalJson(), 'reason': r.reason.name})
    ]);
    refusedCount.value = items.length;
  }

  /// The technician has seen a refused entry and removes it from the phone.
  Future<void> discardRefused(String clientId) async =>
      _saveRefused((await refused()).where((r) => r.sub.clientId != clientId).toList());

  /// Takes back an entry that is still waiting.
  Future<void> withdraw(FieldSubmission sub) async {
    if (sub.id == null) {
      await _saveOutbox((await outbox()).where((i) => i.clientId != sub.clientId).toList());
      return;
    }
    await _db
        .from('field_submissions')
        .update({'status': 'withdrawn'})
        .eq('id', sub.id!)
        .eq('status', 'pending');
  }

  // ── Owner side ──────────────────────────────────────────────────────────

  Future<int> refreshPendingCount() async {
    try {
      final rows = await _db.from('field_submissions').select('id').eq('status', 'pending');
      pendingCount.value = (rows as List).length;
    } catch (_) {
      // The table may not exist yet (migration not applied): no badge.
    }
    return pendingCount.value;
  }

  /// Entries waiting, oldest day first; or the last [days] of decided ones.
  Future<List<FieldSubmission>> forReview({bool decided = false, int days = 30}) async {
    final rows = decided
        ? await _db
            .from('field_submissions')
            .select()
            .neq('status', 'pending')
            .gte('submitted_at',
                DateTime.now().subtract(Duration(days: days)).toUtc().toIso8601String())
            .order('reviewed_at', ascending: false)
        : await _db
            .from('field_submissions')
            .select()
            .eq('status', 'pending')
            .order('entry_date')
            .order('submitted_at');
    final list = [for (final r in (rows as List)) FieldSubmission.fromJson(r.cast<String, dynamic>())];
    if (!decided) pendingCount.value = list.length;
    return list;
  }

  /// The manpower PO in force, its day rate, and the muster's rows for
  /// [day] — what an approval of an entry for that day is checked against.
  Future<ApprovalContext> approvalContext(DateTime day) async {
    final key = day.toIso8601String().substring(0, 10);
    final inputsF = PoBudgetLoader.loadInputs();
    final rows = await _db.from('manpower_muster').select().eq('muster_date', key);
    final inputs = await inputsF;
    final po = inputs?.nextManpowerPo;
    double? rate;
    for (final m in inputs?.manpower ?? const <ManpowerPosition>[]) {
      if (m.poNumber == po && m.ratePerDay > 0) rate = m.ratePerDay;
    }
    return (
      manpowerPo: po,
      manpowerRatePerDay: rate,
      existing: [for (final r in (rows as List)) MusterDay.fromJson(r.cast<String, dynamic>())],
    );
  }

  /// Writes [plan] and marks the entry approved, all or nothing. With
  /// [dryRun] the database does all of it and then undoes it: a check
  /// against the real tables that changes nothing.
  Future<Map<String, dynamic>> approve(FieldSubmission sub, FieldMergePlan plan,
      {String? note, bool dryRun = false}) async {
    if (!plan.canApprove) {
      throw StateError(plan.blockers.isEmpty ? 'Nothing to approve' : plan.blockers.first);
    }
    final res = await _db.rpc('approve_field_submission', params: {
      'p_id': sub.id,
      'p_plan': plan.toJson(),
      'p_note': note,
      'p_dry_run': dryRun,
    });
    if (!dryRun) {
      MusterService.instance.changed();
      await refreshPendingCount();
    }
    return (res as Map).cast<String, dynamic>();
  }

  Future<void> reject(FieldSubmission sub, String reason) async {
    await _db.from('field_submissions').update({
      'status': 'rejected',
      'review_note': reason.trim(),
      'reviewed_by': _email,
      'reviewed_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', sub.id!).eq('status', 'pending');
    await refreshPendingCount();
  }

  Future<List<FieldUser>> fieldUsers() async {
    final rows = await _db.from('field_users').select().order('requested_at', ascending: false);
    return [for (final r in (rows as List)) FieldUser.fromJson(r.cast<String, dynamic>())];
  }

  Future<void> decideFieldUser(String email, {required bool approve}) async {
    await _db.from('field_users').update({
      'status': approve ? 'approved' : 'blocked',
      'decided_by': _email,
      'decided_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('email', email);
  }

  /// Roster names, for the owner to keep tidy.
  Future<void> setRosterActive(String name, {required bool active}) async {
    await _db.from('manpower_roster').update({'active': active}).ilike('name', name.trim());
  }

  /// Adds [name] to the roster. The roster's uniqueness is on the trimmed,
  /// lower-cased name (an index on an expression, which an upsert cannot
  /// target), so a name already there is recognised by the 23505 it raises.
  Future<void> addToRoster(String name) async {
    try {
      await _db.from('manpower_roster').insert({'name': name.trim(), 'created_by': _email});
    } on PostgrestException catch (e) {
      if (e.code != '23505') rethrow;
      await setRosterActive(name, active: true);
    }
  }
}

/// Why the database turned an entry down for good (see
/// [FieldSubmissionService.flush]).
enum FieldRefusalReason {
  /// The account may not send entries: not approved yet, or blocked.
  notAllowed,

  /// A correction to an entry that was approved, rejected or withdrawn
  /// before the correction arrived.
  decided,

  /// The database rejected a value in it.
  invalid,
}

class FieldRefusal {
  final FieldSubmission sub;
  final FieldRefusalReason reason;
  const FieldRefusal(this.sub, this.reason);
}
