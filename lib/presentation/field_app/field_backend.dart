// What the TrackLog Field app needs from the outside world, behind one
// interface so the screens can be tested with a fake (test/field_app_*).
//
// LiveFieldBackend is a thin pass-through to FieldSubmissionService and
// Supabase auth. It adds only two things of its own: the roster is kept on
// the phone so the names still show with no signal, and the programme list
// (active first, then paused, then upcoming).

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/engineer_auth_service.dart';
import '../../services/field_submission.dart';
import '../../services/field_submission_service.dart';
import '../../services/project_catalog.dart';
import '../../services/project_registry.dart';
import '../../services/project_status_service.dart';
import '../../services/supabase_service.dart';

enum SignUpOutcome { signedIn, confirmEmail, alreadyExists }

/// A programme the technician can file the day under.
class FieldProgramme {
  final String name;
  final ProgrammeStatus status;
  const FieldProgramme(this.name, this.status);
}

abstract class FieldBackend {
  bool get isSignedIn;
  String? get email;

  /// The name given when the account was made, if any.
  String? get accountName;

  /// Fires true / false when the account signs in or out (also when the
  /// session runs out on its own).
  Stream<bool> get signedInChanges;

  /// Fires when the phone gets a connection back.
  Stream<void> get backOnline;

  Future<void> signIn(String email, String password);
  Future<SignUpOutcome> signUp(String name, String email, String password);
  Future<void> sendPasswordReset(String email);
  Future<void> signOut();

  Future<FieldAccess> access();
  Future<void> requestAccess(String name, String? phone);

  Future<List<String>> roster();
  Future<List<FieldProgramme>> programmes();
  Future<String?> lastProgramme();
  Future<void> rememberProgramme(String name);

  Future<List<FieldSubmission>> mine();
  Future<List<FieldSubmission>> outbox();
  Future<bool> send(FieldSubmission sub);
  Future<int> flush();
  Future<void> withdraw(FieldSubmission sub);
  ValueListenable<int> get outboxCount;

  /// Entries the database refused for good, shown until removed.
  Future<List<FieldRefusal>> refused();
  Future<void> discardRefused(String clientId);
}

/// What kind of failure, so it can be said in plain words.
enum FieldErrorKind { noSignal, wrongPassword, emailNotConfirmed, notSetUp, notAllowed, alreadyDecided, other }

FieldErrorKind classifyFieldError(Object e) {
  if (e is FieldAlreadyDecided) return FieldErrorKind.alreadyDecided;
  if (e is FieldRefusedException) {
    return switch (e.reason) {
      FieldRefusalReason.notAllowed => FieldErrorKind.notAllowed,
      FieldRefusalReason.decided => FieldErrorKind.alreadyDecided,
      FieldRefusalReason.invalid => FieldErrorKind.other,
    };
  }
  final type = e.runtimeType.toString();
  final text = e.toString().toLowerCase();
  if (e is AuthException) {
    final code = (e.code ?? '').toLowerCase();
    final msg = e.message.toLowerCase();
    if (code == 'invalid_credentials' || msg.contains('invalid login')) {
      return FieldErrorKind.wrongPassword;
    }
    if (code == 'email_not_confirmed' || msg.contains('not confirmed')) {
      return FieldErrorKind.emailNotConfirmed;
    }
  }
  if (type.contains('RetryableFetch') ||
      type.contains('Socket') ||
      type.contains('ClientException') ||
      type.contains('Timeout') ||
      text.contains('failed host lookup') ||
      text.contains('socketexception') ||
      text.contains('network is unreachable') ||
      text.contains('connection refused') ||
      text.contains('connection closed') ||
      text.contains('xmlhttprequest') ||
      text.contains('timed out')) {
    return FieldErrorKind.noSignal;
  }
  if (e is PostgrestException) {
    final code = e.code ?? '';
    if (code == '42P01' || code == 'PGRST205' || code == '42883' || code == 'PGRST202') {
      return FieldErrorKind.notSetUp;
    }
    if (code == '42501') return FieldErrorKind.notAllowed;
  }
  if (text.contains('does not exist') || text.contains('could not find the table')) {
    return FieldErrorKind.notSetUp;
  }
  if (text.contains('row-level security') || text.contains('permission denied')) {
    return FieldErrorKind.notAllowed;
  }
  return FieldErrorKind.other;
}

class LiveFieldBackend implements FieldBackend {
  LiveFieldBackend();

  static const _rosterKey = 'tracklog_field_roster_cache_v1';
  static const _programmeKey = 'tracklog_field_last_programme';

  FieldSubmissionService get _svc => FieldSubmissionService.instance;
  SupabaseClient get _db => SupabaseService.instance.client;

  User? get _user {
    try {
      return _db.auth.currentUser;
    } catch (_) {
      return null; // Supabase failed to start: treat as signed out.
    }
  }

  @override
  bool get isSignedIn => _user != null;

  @override
  String? get email => _user?.email;

  @override
  String? get accountName {
    final n = _user?.userMetadata?['engineer_name'];
    return n is String && n.trim().isNotEmpty ? n.trim() : null;
  }

  @override
  Stream<bool> get signedInChanges {
    try {
      return _db.auth.onAuthStateChange.map((s) => s.session != null).distinct();
    } catch (_) {
      return const Stream.empty();
    }
  }

  @override
  Stream<void> get backOnline {
    try {
      return Connectivity()
          .onConnectivityChanged
          .where((r) => r.any((c) => c != ConnectivityResult.none))
          .map((_) {});
    } catch (_) {
      return const Stream.empty();
    }
  }

  @override
  Future<void> signIn(String email, String password) =>
      EngineerAuthService.instance.signIn(email: email.trim(), password: password);

  @override
  Future<SignUpOutcome> signUp(String name, String email, String password) async {
    // engineer_profiles.engineer_id is filled from this; the sign-up trigger
    // needs it unique, so a technician gets FLD- and six random characters.
    final r = Random.secure();
    final tag = List.generate(6, (_) => '0123456789ABCDEF'[r.nextInt(16)]).join();
    final res = await EngineerAuthService.instance.signUp(
      engineerName: name.trim(),
      engineerId: 'FLD-$tag',
      email: email.trim(),
      password: password,
    );
    // An address that already has an account comes back with no identities.
    if (res.user?.identities?.isEmpty ?? false) return SignUpOutcome.alreadyExists;
    if (res.session == null) return SignUpOutcome.confirmEmail;
    return SignUpOutcome.signedIn;
  }

  @override
  Future<void> sendPasswordReset(String email) =>
      _db.auth.resetPasswordForEmail(email.trim(), redirectTo: SupabaseService.appUrl);

  @override
  Future<void> signOut() => EngineerAuthService.instance.signOut();

  @override
  Future<FieldAccess> access() => _svc.access();

  @override
  Future<void> requestAccess(String name, String? phone) =>
      _svc.requestAccess(name: name, phone: phone);

  @override
  Future<List<String>> roster() async {
    try {
      final names = await _svc.roster();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_rosterKey, jsonEncode(names));
      return names;
    } catch (e) {
      // No signal: the names from last time, so attendance can still be ticked.
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_rosterKey);
      if (raw != null) {
        try {
          return [for (final n in jsonDecode(raw) as List) '$n'];
        } catch (_) {}
      }
      rethrow;
    }
  }

  @override
  Future<List<FieldProgramme>> programmes() async {
    // Both loads swallow their own errors; the compiled list still answers.
    await ProjectStatusService.instance.load();
    await ProjectRegistry.instance.load();
    return orderProgrammes([
      for (final p in ProjectCatalog.all)
        FieldProgramme(p.displayName, ProjectStatusService.instance.statusFor(p.key)),
    ]);
  }

  @override
  Future<String?> lastProgramme() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_programmeKey);
  }

  @override
  Future<void> rememberProgramme(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_programmeKey, name);
  }

  @override
  Future<List<FieldSubmission>> mine() => _svc.mine();

  @override
  Future<List<FieldSubmission>> outbox() => _svc.outbox();

  @override
  Future<bool> send(FieldSubmission sub) => _svc.send(sub);

  @override
  Future<int> flush() => _svc.flush();

  @override
  Future<void> withdraw(FieldSubmission sub) => _svc.withdraw(sub);

  @override
  ValueListenable<int> get outboxCount => _svc.outboxCount;

  @override
  Future<List<FieldRefusal>> refused() => _svc.refused();

  @override
  Future<void> discardRefused(String clientId) => _svc.discardRefused(clientId);
}

/// Active programmes first, then paused, then upcoming; closed ones are not
/// offered. Within a group, the catalogue's own order.
List<FieldProgramme> orderProgrammes(List<FieldProgramme> all) {
  int rank(ProgrammeStatus s) => switch (s) {
        ProgrammeStatus.active => 0,
        ProgrammeStatus.paused => 1,
        ProgrammeStatus.upcoming => 2,
        ProgrammeStatus.completed => 3,
      };
  final open = [for (final p in all) if (p.status != ProgrammeStatus.completed) p];
  final indexed = [for (var i = 0; i < open.length; i++) (i, open[i])];
  indexed.sort((a, b) {
    final r = rank(a.$2.status).compareTo(rank(b.$2.status));
    return r != 0 ? r : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}
