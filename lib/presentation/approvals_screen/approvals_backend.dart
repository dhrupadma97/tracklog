// What the Approvals screen reads and writes, behind one interface so the
// screen can be tested with a fake (test/approvals_*). The live one passes
// straight through to FieldSubmissionService.

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/engineer_auth_service.dart';
import '../../services/field_submission.dart';
import '../../services/field_submission_service.dart';

abstract class ApprovalsBackend {
  /// Whether this account may approve (a TrackLog writer).
  Future<bool> canWrite();

  /// Entries waiting, for the tab label and the nav badge.
  ValueListenable<int> get pendingCount;

  Future<List<FieldSubmission>> waiting();
  Future<List<FieldSubmission>> decided();

  /// The manpower PO in force, its day rate, and the muster's rows that day.
  Future<ApprovalContext> contextFor(DateTime day);

  Future<Map<String, dynamic>> approve(FieldSubmission sub, FieldMergePlan plan,
      {String? note, bool dryRun = false});
  Future<void> reject(FieldSubmission sub, String reason);

  Future<List<FieldUser>> fieldUsers();

  /// Days sent and items logged per technician, keyed by [FieldUser.userId].
  Future<Map<String, FieldActivity>> fieldActivity();

  /// Approves or blocks one request, by its row id ([FieldUser.id]): a
  /// name-only sign-in has no email to go by.
  Future<void> decideFieldUser(String id, {required bool approve});
  Future<List<String>> roster();
  Future<void> addToRoster(String name);
  Future<void> hideFromRoster(String name);
}

class LiveApprovalsBackend implements ApprovalsBackend {
  const LiveApprovalsBackend();

  FieldSubmissionService get _svc => FieldSubmissionService.instance;

  @override
  Future<bool> canWrite() => EngineerAuthService.instance.canWrite();

  @override
  ValueListenable<int> get pendingCount => _svc.pendingCount;

  @override
  Future<List<FieldSubmission>> waiting() => _svc.forReview();

  @override
  Future<List<FieldSubmission>> decided() => _svc.forReview(decided: true);

  @override
  Future<ApprovalContext> contextFor(DateTime day) => _svc.approvalContext(day);

  @override
  Future<Map<String, dynamic>> approve(FieldSubmission sub, FieldMergePlan plan,
          {String? note, bool dryRun = false}) =>
      _svc.approve(sub, plan, note: note, dryRun: dryRun);

  @override
  Future<void> reject(FieldSubmission sub, String reason) => _svc.reject(sub, reason);

  @override
  Future<List<FieldUser>> fieldUsers() => _svc.fieldUsers();

  @override
  Future<Map<String, FieldActivity>> fieldActivity() => _svc.fieldActivity();

  @override
  Future<void> decideFieldUser(String id, {required bool approve}) =>
      _svc.decideFieldUser(id, approve: approve);

  @override
  Future<List<String>> roster() => _svc.roster();

  @override
  Future<void> addToRoster(String name) => _svc.addToRoster(name);

  @override
  Future<void> hideFromRoster(String name) => _svc.setRosterActive(name, active: false);
}

/// True when [e] means the field-apps tables or function are not in the
/// database yet (migration 20261209120000 not applied).
bool isMissingTable(Object e) {
  if (e is PostgrestException) {
    final c = e.code ?? '';
    if (c == '42P01' || c == 'PGRST205' || c == '42883' || c == 'PGRST202') return true;
  }
  final t = e.toString().toLowerCase();
  return t.contains('does not exist') ||
      t.contains('could not find the table') ||
      t.contains('could not find the function');
}

/// A failure, in plain words for the owner.
String approvalsErrorText(Object e) {
  if (isMissingTable(e)) return "The approvals database update hasn't been applied yet.";
  final type = e.runtimeType.toString();
  final text = e.toString();
  final low = text.toLowerCase();
  if (type.contains('Socket') ||
      type.contains('ClientException') ||
      type.contains('RetryableFetch') ||
      low.contains('failed host lookup') ||
      low.contains('xmlhttprequest') ||
      low.contains('network is unreachable') ||
      low.contains('timed out')) {
    return 'No connection. Check the internet and try again.';
  }
  if (e is StateError) return e.message;
  if (e is PostgrestException) {
    final msg = e.message;
    final m = msg.toLowerCase();
    if (e.code == '42501' || m.contains('row-level security') || m.contains('permission denied')) {
      return "This account isn't allowed to do that. Only TrackLog owners can approve.";
    }
    if (m.contains('already approved') ||
        m.contains('already rejected') ||
        m.contains('already withdrawn')) {
      return 'This entry has already been decided (or withdrawn by the technician). Reload to see it.';
    }
    if (m.contains('changed this entry')) {
      return 'The technician changed this entry after you opened it. Reload the list and check it again.';
    }
    if (m.contains('not found')) return 'This entry is no longer there. Reload the list.';
    if (e.code == '23505') return 'That is already in the records.';
    if (e.code == '23514' || e.code == '22P02' || e.code == '22007' || e.code == '22008') {
      return 'The database refused one of the values: $msg';
    }
    return "Couldn't save. The database said: $msg";
  }
  return "Couldn't do that: $text";
}

/// '2 muster days · 1 service line · 2 people', from what the database
/// reports back after an approval.
String mergedSummary(Map<String, dynamic>? m) {
  if (m == null) return '';
  // A trial entry's counts are what it WOULD have saved: nothing was.
  if (m['trial'] == true) return 'nothing (trial entry)';
  int n(String k) => (m[k] as num?)?.toInt() ?? 0;
  String p(int v, String one, String many) => '$v ${v == 1 ? one : many}';
  return [
    if (n('muster_rows') > 0) p(n('muster_rows'), 'muster day', 'muster days'),
    if (n('service_lines') > 0) p(n('service_lines'), 'service line', 'service lines'),
    if (n('other_entries') > 0) p(n('other_entries'), 'record', 'records'),
    if (n('people') > 0) p(n('people'), 'person on the attendance list', 'people on the attendance list'),
    if (n('new_names') > 0) p(n('new_names'), 'new name', 'new names'),
  ].join(' · ');
}
