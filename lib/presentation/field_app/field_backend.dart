// What the TrackLog Field app needs from the outside world, behind one
// interface so the screens can be tested with a fake (test/field_app_*).
//
// LiveFieldBackend is a thin pass-through to FieldSubmissionService and
// Supabase auth. It adds only two things of its own: the roster is kept on
// the phone so the names still show with no signal, and the programme list
// (active first, then paused, then upcoming).

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/engineer_auth_service.dart';
import '../../services/field_submission.dart';
import '../../services/field_submission_service.dart';
import '../../services/item_photo_picker.dart';
import '../../services/item_register.dart';
import '../../services/project_catalog.dart';
import '../../services/project_registry.dart';
import '../../services/project_status_service.dart';
import '../../services/supabase_service.dart';

/// A programme the technician can file the day under.
class FieldProgramme {
  final String name;
  final ProgrammeStatus status;
  const FieldProgramme(this.name, this.status);
}

abstract class FieldBackend {
  bool get isSignedIn;

  /// The account's email. Null for a name-only sign-in, which has none.
  String? get email;

  /// The technician's name: from their access request, or the one typed at
  /// sign-in. Sent with each entry as `submitted_name` ("From …" on the
  /// owner's side).
  String? get accountName;

  /// Fires true / false when the account signs in or out (also when the
  /// session runs out on its own).
  Stream<bool> get signedInChanges;

  /// Fires when the phone gets a connection back.
  Stream<void> get backOnline;

  /// The only sign-in (9 Dec 2026): a name. Signs this phone in and asks
  /// the owner for access. May throw with the phone already signed in (the
  /// request did not go); calling it again then reuses that sign-in.
  Future<void> signInWithName(String name);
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

  /// The tyre / vehicle / tool register (the Items tab).
  ItemRegisterStore get items;

  /// Takes or picks a photo for an Items entry.
  Future<ItemPhoto?> pickPhoto({required bool camera});
}

/// What kind of failure, so it can be said in plain words.
enum FieldErrorKind {
  noSignal,

  /// Name-only sign-in is switched off in Supabase (anonymous sign-ins
  /// disabled, or a captcha required that the app cannot show).
  signInOff,

  /// Supabase's limit on new sign-ins from one network was hit.
  tooManyTries,
  notSetUp,
  notAllowed,
  alreadyDecided,
  other,
}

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
    // Supabase answers 422 "Anonymous sign-ins are disabled"
    // (anonymous_provider_disabled) while the setting is off. New sign-ups
    // switched off, or a captcha demanded, stop it the same way.
    if (code == 'anonymous_provider_disabled' ||
        code == 'signup_disabled' ||
        code == 'captcha_failed' ||
        msg.contains('anonymous sign-ins are disabled') ||
        msg.contains('signups not allowed')) {
      return FieldErrorKind.signInOff;
    }
    if (code == 'over_request_rate_limit' ||
        e.statusCode == '429' ||
        msg.contains('rate limit')) {
      return FieldErrorKind.tooManyTries;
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
  String? get email {
    final u = _user;
    final e = u?.email?.trim();
    // A name-only (anonymous) account has none; Supabase may give ''.
    return u == null || u.isAnonymous || e == null || e.isEmpty ? null : e;
  }

  /// The name on the access request (what the owner approved), else the
  /// one in the account's metadata: `display_name` from a name-only
  /// sign-in, `engineer_name` from an older email account.
  @override
  String? get accountName {
    String? clean(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    final meta = _user?.userMetadata;
    return clean(_svc.ownName) ?? clean(meta?['display_name']) ?? clean(meta?['engineer_name']);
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
  Future<void> signInWithName(String name) => _svc.signInWithName(name);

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

  @override
  ItemRegisterStore get items => LiveItemRegisterStore.instance;

  @override
  Future<ItemPhoto?> pickPhoto({required bool camera}) => pickItemPhoto(camera: camera);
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
