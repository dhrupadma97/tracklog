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

/// What one technician has sent so far (see `fieldActivity()`).
class FieldActivity {
  /// Days sent from the field app (any status), and how many still wait.
  final int days;
  final int waiting;

  /// Items logged in the register from the field app.
  final int items;

  /// When the latest day was sent.
  final DateTime? lastSent;

  const FieldActivity({this.days = 0, this.waiting = 0, this.items = 0, this.lastSent});
}

/// One technician's access request (a row in `field_users`), as the owner
/// sees it. A name-only sign-in (9 Dec 2026) has no email; older accounts
/// made with an email and password do.
class FieldUser {
  /// The row's own id. Approve and Block act on this.
  final String id;

  /// The sign-in it belongs to (`auth.uid()`). Null on an older email row
  /// the migration could not link.
  final String? userId;
  final String? email;
  final String displayName;
  final String? phone;
  final String status;
  final DateTime? requestedAt;

  /// Who approved or blocked it (their email) and when; null while it asks.
  final String? decidedBy;
  final DateTime? decidedAt;

  const FieldUser({
    required this.id,
    this.userId,
    this.email,
    this.displayName = '',
    this.phone,
    this.status = 'requested',
    this.requestedAt,
    this.decidedBy,
    this.decidedAt,
  });

  factory FieldUser.fromJson(Map<String, dynamic> j) {
    String? text(Object? v) {
      final t = v is String ? v.trim() : null;
      return t == null || t.isEmpty ? null : t;
    }

    return FieldUser(
      id: '${j['id']}',
      userId: text(j['user_id']),
      email: text(j['email']),
      displayName: text(j['display_name']) ?? '',
      phone: text(j['phone']),
      status: text(j['status']) ?? 'requested',
      requestedAt: DateTime.tryParse(text(j['requested_at']) ?? ''),
      decidedBy: text(j['decided_by']),
      decidedAt: DateTime.tryParse(text(j['decided_at']) ?? ''),
    );
  }
}

/// What an approval needs to know about the muster for one day.
typedef ApprovalContext = ({
  String? manpowerPo,
  double? manpowerRatePerDay,
  List<MusterDay> existing,
  Map<String, String?> alreadyPresent,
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

  /// What waits for the owner, for the badge on the Approvals tab: entries
  /// waiting for approval plus phones asking for access. Both are on the
  /// Waiting tab, so both count.
  final ValueNotifier<int> pendingCount = ValueNotifier(0);

  /// The two halves of [pendingCount], each as last read. A read that fails
  /// leaves its half as it was.
  int _entriesWaiting = 0;
  int _phonesAsking = 0;

  void _publishPending() => pendingCount.value = _entriesWaiting + _phonesAsking;

  /// Entries still on this phone, not yet in the database.
  final ValueNotifier<int> outboxCount = ValueNotifier(0);

  String? get _email => _db.auth.currentUser?.email;

  static String newClientId() {
    final r = Random.secure();
    final tail = List.generate(4, (_) => r.nextInt(1 << 16).toRadixString(16).padLeft(4, '0')).join();
    return '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}-$tail';
  }

  // ── Access ──────────────────────────────────────────────────────────────

  /// This account's email, or null when it has none. A name-only sign-in
  /// (anonymous) has none; Supabase may report it as an empty string.
  String? get _ownEmail {
    final user = _db.auth.currentUser;
    final e = user?.email?.trim();
    return user == null || user.isAnonymous || e == null || e.isEmpty ? null : e;
  }

  /// The name on this account's own `field_users` row, as last read by
  /// [access] (kept with the user id, so it never carries over to the
  /// next account signed in on the phone).
  String? get ownName {
    final own = _ownRow;
    return own != null && own.userId == _db.auth.currentUser?.id ? own.name : null;
  }

  ({String userId, String? name})? _ownRow;

  /// Where this account stands.
  ///
  /// A name-only sign-in (anonymous) is looked up by its user id only. The
  /// database hides `tracklog_writers` from such an account, so the writer
  /// check would answer "no" after a wasted call. Email accounts keep the
  /// writer check, then their row by user id or, for a row made before user
  /// ids were recorded, by email.
  Future<FieldAccess> access() async {
    final user = _db.auth.currentUser;
    if (user == null) return FieldAccess.none;
    Map<String, dynamic>? row;
    if (user.isAnonymous) {
      row = await _db
          .from('field_users')
          .select('status, display_name')
          .eq('user_id', user.id)
          .maybeSingle();
    } else {
      if (await EngineerAuthService.instance.canWrite(refresh: true)) return FieldAccess.writer;
      row = await _db
          .from('field_users')
          .select('status, display_name')
          .eq('user_id', user.id)
          .maybeSingle();
      final email = _ownEmail;
      if (row == null && email != null) {
        row = await _db
            .from('field_users')
            .select('status, display_name')
            .ilike('email', email)
            .maybeSingle();
      }
    }
    final name = (row?['display_name'] as String?)?.trim();
    _ownRow = (userId: user.id, name: name == null || name.isEmpty ? null : name);
    return switch (row?['status'] as String?) {
      'approved' => FieldAccess.technician,
      'requested' => FieldAccess.requested,
      'blocked' => FieldAccess.blocked,
      _ => FieldAccess.none,
    };
  }

  /// Asks the owner for access. `user_id` is filled by the database
  /// (`auth.uid()`); the email goes in only when the account has one.
  Future<void> requestAccess({required String name, String? phone}) async {
    if (_db.auth.currentUser == null) throw StateError('Not signed in');
    final email = _ownEmail;
    await _db.from('field_users').insert({
      'display_name': name.trim(),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
      if (email != null) 'email': email.toLowerCase(),
    });
  }

  /// The technician's only sign-in (the owner, 9 Dec 2026): a name. Signs
  /// the phone in anonymously with the name in the account's metadata, then
  /// asks for access. The session stays on the phone, so this is done once
  /// per install.
  ///
  /// If the sign-in works but the request does not (no signal, say), the
  /// error is thrown with the phone already signed in. A second call reuses
  /// that sign-in rather than making another account; and if the app is
  /// closed instead, the next open finds no request ([FieldAccess.none]) and
  /// shows the ask form, filled in from the metadata.
  Future<void> signInWithName(String name) async {
    final n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n.isEmpty) throw ArgumentError.value(name, 'name', 'is empty');
    if (_db.auth.currentUser == null) {
      await _db.auth.signInAnonymously(data: {'display_name': n});
    }
    try {
      await requestAccess(name: n);
    } on PostgrestException catch (e) {
      // 23505: the request is already there, from a try whose answer was
      // lost. Nothing more to do; the gate reads where it stands.
      if (e.code != '23505') rethrow;
    }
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

  static List<FieldSubmission> _decodeOutbox(List<String> raw) {
    final out = <FieldSubmission>[];
    for (final s in raw) {
      try {
        out.add(FieldSubmission.fromJson((jsonDecode(s) as Map).cast<String, dynamic>()));
      } catch (_) {
        // A damaged entry is dropped rather than blocking the rest.
      }
    }
    return out;
  }

  Future<List<FieldSubmission>> outbox() async {
    final prefs = await SharedPreferences.getInstance();
    final out = _decodeOutbox(prefs.getStringList(_outboxKey) ?? const []);
    outboxCount.value = out.length;
    return out;
  }

  /// Changes the outbox in one step. The read, the change and the write run
  /// with no wait between them (SharedPreferences updates its copy at once),
  /// so a send and a flush finishing together cannot overwrite each other:
  /// writing back a list read before a slow network call is how an entry
  /// used to vanish from the phone without reaching the database.
  Future<void> _editOutbox(List<FieldSubmission> Function(List<FieldSubmission> now) change) async {
    final prefs = await SharedPreferences.getInstance();
    final next = change(_decodeOutbox(prefs.getStringList(_outboxKey) ?? const []));
    final write = prefs.setStringList(_outboxKey, [for (final i in next) jsonEncode(i.toLocalJson())]);
    outboxCount.value = next.length;
    await write;
  }

  /// Saves [sub] on the phone, then tries to send everything waiting.
  /// Returns true when [sub] reached the database now; false when it is
  /// kept on the phone to send later. Throws [FieldRefusedException] when
  /// the database turned it down for good (it is then in [refused]).
  Future<bool> send(FieldSubmission sub) async {
    await _editOutbox((now) => [...now.where((i) => i.clientId != sub.clientId), sub]);
    await flush();
    if ((await outbox()).any((i) => i.clientId == sub.clientId)) return false;
    for (final r in await refused()) {
      if (r.sub.clientId == sub.clientId) throw FieldRefusedException(r.reason);
    }
    return true;
  }

  /// Sends whatever is waiting on the phone. Safe to call any time: an entry
  /// the database already has is recognised by its client id.
  ///
  /// Three outcomes per entry: sent; kept on the phone (no signal, or a
  /// passing server error) to try again; or refused for good, moved to
  /// [refused] with the reason so the technician sees it instead of a banner
  /// promising it will go "when there is signal" forever.
  ///
  /// Runs one at a time: a flush asked for while one is running waits for it,
  /// then runs, so an entry saved meanwhile is sent too.
  Future<int> flush() {
    final run = _flushQueue.then((_) => _flushOnce());
    _flushQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _flushQueue = Future<void>.value();

  Future<int> _flushOnce() async {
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
            // since. A row decided meanwhile keeps what was decided; if this
            // version differs from it, the change did not get through.
            final rows = await _correct(i, 'client_id', i.clientId);
            if (rows.isEmpty && !await _sameAsServer(i)) {
              refusals.add(FieldRefusal(i, FieldRefusalReason.decided));
              continue;
            }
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
    // Take off the phone what this run settled, in the version it sent. An
    // entry saved or corrected on the phone while it ran stays for the next.
    String sig(FieldSubmission s) => jsonEncode(s.toLocalJson());
    final keptIds = {for (final l in left) l.clientId};
    final settled = {
      for (final i in items)
        if (!keptIds.contains(i.clientId)) i.clientId: sig(i)
    };
    await _editOutbox((now) => [for (final n in now) if (settled[n.clientId] != sig(n)) n]);
    if (refusals.isNotEmpty) {
      await _editRefused((now) => [
            ...now.where((r) => !refusals.any((n) => n.sub.clientId == r.sub.clientId)),
            ...refusals,
          ]);
    }
    return sent;
  }

  /// Whether the database already holds exactly this version of [i].
  Future<bool> _sameAsServer(FieldSubmission i) async {
    try {
      final rows = await _db
          .from('field_submissions')
          .select('entry_date, project_name, payload')
          .eq('client_id', i.clientId)
          .limit(1);
      if (rows.isEmpty) return false;
      final r = rows.first;
      final theirs = FieldPayload.fromJson((r['payload'] as Map).cast<String, dynamic>());
      return '${r['entry_date']}' == i.dateKey &&
          (r['project_name'] as String?) == i.projectName &&
          jsonEncode(theirs.toJson()) == jsonEncode(i.payload.toJson());
    } catch (_) {
      return false;
    }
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
    final out = _decodeRefused(prefs.getStringList(_refusedKey) ?? const []);
    refusedCount.value = out.length;
    return out;
  }

  static List<FieldRefusal> _decodeRefused(List<String> raw) {
    final out = <FieldRefusal>[];
    for (final s in raw) {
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
    return out;
  }

  /// Changes the refused list in one step, as [_editOutbox] does.
  Future<void> _editRefused(List<FieldRefusal> Function(List<FieldRefusal> now) change) async {
    final prefs = await SharedPreferences.getInstance();
    final next = change(_decodeRefused(prefs.getStringList(_refusedKey) ?? const []));
    final write = prefs.setStringList(_refusedKey, [
      for (final r in next) jsonEncode({'sub': r.sub.toLocalJson(), 'reason': r.reason.name})
    ]);
    refusedCount.value = next.length;
    await write;
  }

  /// The technician has seen a refused entry and removes it from the phone.
  Future<void> discardRefused(String clientId) =>
      _editRefused((now) => [...now.where((r) => r.sub.clientId != clientId)]);

  /// Takes back an entry that is still waiting. Throws [FieldAlreadyDecided]
  /// when it was approved or turned down first, rather than saying
  /// "withdrawn" while the muster rows stand.
  Future<void> withdraw(FieldSubmission sub) async {
    if (sub.id == null) {
      await _editOutbox((now) => [...now.where((i) => i.clientId != sub.clientId)]);
      return;
    }
    final rows = await _db
        .from('field_submissions')
        .update({'status': 'withdrawn'})
        .eq('id', sub.id!)
        .eq('status', 'pending')
        .select('id');
    if (rows.isEmpty) throw const FieldAlreadyDecided();
  }

  // ── Owner side ──────────────────────────────────────────────────────────

  /// Entries waiting plus phones asking for access (status 'requested').
  Future<int> refreshPendingCount() async {
    // Each read on its own, so one failing does not hide the other.
    final (entries, asking) = await (
      _countRows(() => _db.from('field_submissions').select('id').eq('status', 'pending')),
      _countRows(() => _db.from('field_users').select('id').eq('status', 'requested')),
    ).wait;
    if (entries != null) _entriesWaiting = entries;
    if (asking != null) _phonesAsking = asking;
    // Both failed (no connection, tables not there yet): the badge stays as it was.
    if (entries != null || asking != null) _publishPending();
    return pendingCount.value;
  }

  /// How many rows [read] gives back, or null when it fails: the table may
  /// not exist yet (migration not applied), or there is no connection.
  static Future<int?> _countRows(Future<List<dynamic>> Function() read) async {
    try {
      return (await read()).length;
    } catch (_) {
      return null;
    }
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
    if (!decided) {
      _entriesWaiting = list.length;
      _publishPending();
    }
    return list;
  }

  /// The manpower PO in force, its day rate, and the muster's rows for
  /// [day] — what an approval of an entry for that day is checked against.
  Future<ApprovalContext> approvalContext(DateTime day) async {
    final key = day.toIso8601String().substring(0, 10);
    final inputsF = PoBudgetLoader.loadInputs();
    final presentF = _db.from('attendance_log').select('person_name, project_name').eq('attendance_date', key);
    final rows = await _db.from('manpower_muster').select().eq('muster_date', key);
    final present = await presentF;
    final inputs = await inputsF;
    // A failed read must not look like "no manpower PO with days left":
    // that blocks the approval for the wrong reason and suggests raising a
    // PO nobody needs.
    if (inputs == null || inputs.manpower.isEmpty) {
      throw StateError("Couldn't read the manpower POs just now. Check the connection and open it again.");
    }
    final po = inputs.nextManpowerPo;
    double? rate;
    for (final m in inputs.manpower) {
      if (m.poNumber == po && m.ratePerDay > 0) rate = m.ratePerDay;
    }
    return (
      manpowerPo: po,
      manpowerRatePerDay: rate,
      existing: [for (final r in (rows as List)) MusterDay.fromJson(r.cast<String, dynamic>())],
      alreadyPresent: {
        for (final r in present) fieldNameKey('${r['person_name']}'): r['project_name'] as String?
      },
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
    if (sub.payload.trial && !dryRun) return _approveTrial(sub, plan, note);
    final params = {
      'p_id': sub.id,
      'p_plan': plan.toJson(),
      'p_note': note,
      'p_dry_run': dryRun,
    };
    Object? res;
    try {
      // Refuses if the technician changed the entry since it was loaded.
      res = await _db.rpc('approve_field_submission_checked', params: params);
    } on PostgrestException catch (e) {
      // Not there until 20261209160000_field_apps_checks.sql is applied.
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      res = await _db.rpc('approve_field_submission', params: {
        ...params,
        'p_plan': {...plan.toJson()}..remove('expected'),
      });
    }
    if (!dryRun) {
      MusterService.instance.changed();
      await refreshPendingCount();
    }
    return (res as Map).cast<String, dynamic>();
  }

  /// A trial entry (TrackLog Field trial build): the database checks the
  /// plan as a dry run, so the approval behaves exactly like a real one,
  /// then only the entry is marked approved. Nothing reaches the muster,
  /// sessions or attendance.
  Future<Map<String, dynamic>> _approveTrial(
      FieldSubmission sub, FieldMergePlan plan, String? note) async {
    final check = await approve(sub, plan, dryRun: true);
    final counts = {...check}..remove('dry_run');
    final text = (note ?? '').trim();
    final rows = await _db
        .from('field_submissions')
        .update({
          'status': 'approved',
          'review_note': '$kTrialReviewNote${text.isEmpty ? '' : ' $text'}',
          'reviewed_by': _email,
          'reviewed_at': DateTime.now().toUtc().toIso8601String(),
          'merged': {...counts, 'trial': true},
        })
        .eq('id', sub.id!)
        .eq('status', 'pending')
        .select('id');
    await refreshPendingCount();
    if (rows.isEmpty) {
      throw StateError('This entry was already approved, turned down or withdrawn. '
          'Refresh the list to see where it stands.');
    }
    return {...counts, 'trial': true};
  }

  Future<void> reject(FieldSubmission sub, String reason) async {
    final rows = await _db
        .from('field_submissions')
        .update({
          'status': 'rejected',
          'review_note': reason.trim(),
          'reviewed_by': _email,
          'reviewed_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', sub.id!)
        .eq('status', 'pending')
        .select('id');
    await refreshPendingCount();
    if (rows.isEmpty) {
      throw StateError('This entry was already approved, turned down or withdrawn. '
          'Refresh the list to see where it stands.');
    }
  }

  /// Every access request, newest first.
  Future<List<FieldUser>> fieldUsers() async {
    final rows = await _db.from('field_users').select().order('requested_at', ascending: false);
    final list = [for (final r in (rows as List)) FieldUser.fromJson(r.cast<String, dynamic>())];
    _phonesAsking = list.where((u) => u.status == 'requested').length;
    _publishPending();
    return list;
  }

  /// What each technician has sent, keyed by their sign-in
  /// ([FieldUser.userId]): days sent from the field app and items logged in
  /// the register. So the owner can see, after approving a phone, whether
  /// anything has come from it yet. The item count is left at 0 if the
  /// register is not set up.
  Future<Map<String, FieldActivity>> fieldActivity() async {
    final subs = await _db.from('field_submissions').select('submitted_by, status, submitted_at');
    List<dynamic> items = const [];
    try {
      items = await _db.from('item_register').select('created_by').eq('source', 'field');
    } catch (_) {}
    final sent = <String, int>{}, waiting = <String, int>{}, logged = <String, int>{};
    final last = <String, DateTime>{};
    for (final r in (subs as List)) {
      final by = '${r['submitted_by'] ?? ''}';
      if (by.isEmpty) continue;
      sent[by] = (sent[by] ?? 0) + 1;
      if (r['status'] == 'pending') waiting[by] = (waiting[by] ?? 0) + 1;
      final at = DateTime.tryParse('${r['submitted_at'] ?? ''}');
      if (at != null && (last[by] == null || at.isAfter(last[by]!))) last[by] = at;
    }
    for (final r in items) {
      final by = '${r['created_by'] ?? ''}';
      if (by.isNotEmpty) logged[by] = (logged[by] ?? 0) + 1;
    }
    return {
      for (final by in {...sent.keys, ...logged.keys})
        by: FieldActivity(
            days: sent[by] ?? 0, waiting: waiting[by] ?? 0, items: logged[by] ?? 0, lastSent: last[by]),
    };
  }

  /// Approves or blocks the request with row id [id]. By id, not email: a
  /// name-only sign-in has no email.
  Future<void> decideFieldUser(String id, {required bool approve}) async {
    final rows = await _db
        .from('field_users')
        .update({
          'status': approve ? 'approved' : 'blocked',
          'decided_by': _email,
          'decided_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', id)
        .select('id');
    await refreshPendingCount(); // the badge counts requests too
    // No row back: it was removed meanwhile, or the update was not allowed.
    // Saying "approved" then would be wrong.
    if ((rows as List).isEmpty) {
      throw StateError('That request is no longer there. Pull down to reload the list.');
    }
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

/// The entry was approved, turned down or withdrawn before this change.
class FieldAlreadyDecided implements Exception {
  const FieldAlreadyDecided();
  @override
  String toString() => 'This entry has already been decided.';
}

/// [FieldSubmissionService.send]: the database turned the entry down for
/// good. It is kept in [FieldSubmissionService.refused] with [reason].
class FieldRefusedException implements Exception {
  final FieldRefusalReason reason;
  const FieldRefusedException(this.reason);
  @override
  String toString() => 'Entry refused: ${reason.name}';
}
