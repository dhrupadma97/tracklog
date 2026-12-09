// Keeps a technician's account out of TrackLog's figures on the website.
//
// A TrackLog Field account (a row in public.field_users) that is not a
// writer gets a plain "this account is for the field app" page in place
// of the app's tabs. Writers and managers are never stopped. Wraps the
// shell in app_routes.dart, so every tab is covered whichever way the
// account arrived (sign-in, a saved session, a link).
//
// This only decides what the website OFFERS. It is not the security
// boundary: the database's own permission rules are.
//
// Fails OPEN on any error (no signal, table not created yet): a figure
// briefly visible to a technician is a smaller harm than the owner locked
// out of their own app.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../services/engineer_auth_service.dart';
import '../../services/supabase_service.dart';
import 'approvals_style.dart';

/// Whether the signed-in account is a field-app-only account. Null when
/// signed out or unknown.
typedef FieldOnlyCheck = Future<bool> Function();

class FieldAccountGuard extends StatefulWidget {
  final Widget child;

  /// For tests; the real check reads tracklog_writers, engineer_profiles
  /// and field_users.
  final FieldOnlyCheck? check;
  final String? Function()? currentUserId;
  final Future<void> Function()? signOut;

  const FieldAccountGuard({
    super.key,
    required this.child,
    this.check,
    this.currentUserId,
    this.signOut,
  });

  /// The answer for the account checked last, so moving between tabs does
  /// not ask again.
  static String? _checkedFor;
  static bool _fieldOnly = false;

  @visibleForTesting
  static void resetCache() {
    _checkedFor = null;
    _fieldOnly = false;
  }

  @override
  State<FieldAccountGuard> createState() => _FieldAccountGuardState();
}

class _FieldAccountGuardState extends State<FieldAccountGuard> {
  bool _checking = false;
  StreamSubscription<dynamic>? _auth;

  String? _userId() {
    try {
      return widget.currentUserId != null
          ? widget.currentUserId!()
          : EngineerAuthService.instance.currentUser?.id;
    } catch (_) {
      return null; // Supabase not started: nothing to guard.
    }
  }

  @override
  void initState() {
    super.initState();
    _evaluate();
    if (widget.currentUserId == null) {
      try {
        _auth = EngineerAuthService.instance.authStateChanges.listen((_) {
          final before = FieldAccountGuard._checkedFor;
          _evaluate();
          if (mounted && before != _userId()) setState(() {});
        });
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _auth?.cancel();
    super.dispose();
  }

  void _evaluate() {
    final id = _userId();
    if (id == null) return;
    if (FieldAccountGuard._checkedFor == id || _checking) return;
    // build() shows the waiting page until _run answers, so there is
    // nothing to rebuild here.
    _checking = true;
    _run(id);
  }

  Future<void> _run(String id) async {
    bool fieldOnly;
    try {
      fieldOnly = await (widget.check ?? _liveCheck)();
    } catch (_) {
      fieldOnly = false;
    }
    _checking = false;
    if (_userId() == id) {
      FieldAccountGuard._checkedFor = id;
      FieldAccountGuard._fieldOnly = fieldOnly;
    } else {
      _evaluate(); // The account changed while asking: ask about the new one.
    }
    if (mounted) setState(() {});
  }

  static Future<bool> _liveCheck() async {
    final auth = EngineerAuthService.instance;
    if (await auth.canWrite()) return false;
    final profile = await auth.getCurrentProfile();
    if (profile?.isManager ?? false) return false;
    final email = auth.currentUser?.email;
    if (email == null || email.isEmpty) return false;
    final row = await SupabaseService.instance.client
        .from('field_users')
        .select('status')
        .ilike('email', email)
        .maybeSingle();
    return row != null;
  }

  Future<void> _signOut() async {
    FieldAccountGuard.resetCache();
    try {
      await (widget.signOut ?? EngineerAuthService.instance.signOut)();
    } catch (_) {}
    if (mounted) {
      try {
        GoRouter.of(context).go('/login');
      } catch (_) {
        // Not inside the router (a test): nothing to move to.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ApColors.of(context);
    final id = _userId();
    if (id == null) return widget.child;
    if (_checking || FieldAccountGuard._checkedFor != id) {
      return Scaffold(
        backgroundColor: c.bg,
        body: Center(child: CircularProgressIndicator(color: c.teal)),
      );
    }
    if (!FieldAccountGuard._fieldOnly) return widget.child;
    return FieldOnlyPage(onSignOut: _signOut);
  }
}

/// What a technician's account sees on the website.
class FieldOnlyPage extends StatelessWidget {
  final VoidCallback onSignOut;
  const FieldOnlyPage({super.key, required this.onSignOut});

  @override
  Widget build(BuildContext context) {
    final c = ApColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                key: const Key('field-only-page'),
                padding: const EdgeInsets.all(24),
                decoration: apCard(c),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.phone_android, size: 48, color: c.teal),
                  const SizedBox(height: 14),
                  Text('This account is for the TrackLog Field app',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.text, fontSize: 20, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Text(
                      'Send the day’s attendance from the TrackLog Field app on your phone. '
                      'The website is for the TrackLog owners.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.muted, fontSize: 14, height: 1.4)),
                  const SizedBox(height: 22),
                  FilledButton.icon(
                    key: const Key('field-only-sign-out'),
                    onPressed: onSignOut,
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign out'),
                    style: FilledButton.styleFrom(
                        backgroundColor: c.teal,
                        foregroundColor: c.onAccent,
                        minimumSize: const Size.fromHeight(48)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
