// TrackLog Field: the technician's app (user APK).
//
// The owner (9 Dec 2026): the main technician logs each day's attendance and
// what was used, and sends it for approval. "Simple attendance plus head
// count." "It should be easy to use." English and Hindi. No prices here -
// those are on the owner's side (Approvals in TrackLog).
//
// Deliberately separate from the main app: it imports services only, never
// the main router or its screens, so the APK stays small
// (test/field_app_flow_test.dart checks the imports).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../services/field_submission.dart' show kFieldTrialBuild;
import '../../services/field_submission_service.dart' show FieldAccess;
import 'field_backend.dart';
import 'field_home.dart';
import 'field_scope.dart';
import 'field_sign_in.dart';
import 'field_strings.dart';
import 'field_widgets.dart';

/// How big the text is drawn against the sizes written in the screens.
const double kFieldTextScale = 0.75;

class FieldApp extends StatefulWidget {
  /// Null in the real app (LiveFieldBackend); a fake in tests.
  final FieldBackend? backend;
  final FieldLangController? lang;
  final DateTime Function()? clock;
  const FieldApp({super.key, this.backend, this.lang, this.clock});

  @override
  State<FieldApp> createState() => _FieldAppState();
}

class _FieldAppState extends State<FieldApp> {
  late final FieldBackend _backend = widget.backend ?? LiveFieldBackend();
  late final FieldLangController _lang = widget.lang ?? (FieldLangController()..load());

  @override
  Widget build(BuildContext context) {
    return FieldScope(
      lang: _lang,
      backend: _backend,
      clock: widget.clock ?? DateTime.now,
      child: MaterialApp(
        title: 'TrackLog Field',
        debugShowCheckedModeBanner: false,
        theme: fieldTheme(),
        // The owner, 9 Dec 2026: "The font size on phone seems large". Every
        // size in these screens is drawn at [kFieldTextScale] of what it
        // says (0.85 first; 0.75 after "still I suggest to reduce the font",
        // the same evening). The phone's own text size still counts, up to 1.1×.
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          final system = (mq.textScaler.scale(100) / 100).clamp(1.0, 1.1);
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(system * kFieldTextScale)),
            child: child!,
          );
        },
        home: const FieldGate(),
      ),
    );
  }
}

enum _Stage { checking, signedOut, error, none, requested, blocked, ready }

/// Signed out → sign in; signed in → whatever the account's access allows.
class FieldGate extends StatefulWidget {
  const FieldGate({super.key});

  @override
  State<FieldGate> createState() => _FieldGateState();
}

class _FieldGateState extends State<FieldGate> with WidgetsBindingObserver {
  _Stage _stage = _Stage.checking;

  /// While the account waits (or is blocked), the gate checks again by
  /// itself, so an approval shows without tapping Refresh (11 Dec 2026, the
  /// owner: "even after approval im not getting any update on the app").
  Timer? _poll;
  static const pollEvery = Duration(seconds: 10);
  FieldAccess _access = FieldAccess.none;
  Object? _error;
  StreamSubscription<bool>? _auth;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    final backend = context.fieldBackend;
    _auth = backend.signedInChanges.listen((signedIn) {
      if (!signedIn && mounted && _stage != _Stage.signedOut) {
        setState(() => _stage = _Stage.signedOut);
      }
    });
    if (backend.isSignedIn) {
      // Already showing "checking"; no setState while dependencies change.
      _check(quiet: true);
    } else {
      _stage = _Stage.signedOut;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _auth?.cancel();
    super.dispose();
  }

  bool get _waiting => _stage == _Stage.requested || _stage == _Stage.blocked;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _waiting) _check(quiet: true);
  }

  /// Runs while the page says "waiting" or "blocked"; stops otherwise.
  void _keepChecking() {
    if (!_waiting) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    _poll ??= Timer.periodic(pollEvery, (_) {
      if (!mounted) return;
      final life = WidgetsBinding.instance.lifecycleState;
      if (life == null || life == AppLifecycleState.resumed) _check(quiet: true);
    });
  }

  Future<_Stage> _check({bool quiet = false}) async {
    final backend = context.fieldBackend;
    if (!quiet) setState(() => _stage = _Stage.checking);
    _Stage next;
    try {
      _access = await backend.access();
      next = switch (_access) {
        FieldAccess.writer || FieldAccess.technician => _Stage.ready,
        FieldAccess.requested => _Stage.requested,
        FieldAccess.blocked => _Stage.blocked,
        FieldAccess.none => _Stage.none,
      };
    } catch (e) {
      _error = e;
      next = _Stage.error;
    }
    if (!mounted) return next;
    final was = _stage;
    setState(() => _stage = next);
    _keepChecking();
    if (next == _Stage.ready && (was == _Stage.requested || was == _Stage.blocked)) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(key: const Key('access-approved'), content: Text(context.fs.accessApproved)));
    }
    return next;
  }

  Future<void> _signOut() async {
    try {
      await context.fieldBackend.signOut();
    } catch (_) {
      // Signed out on the phone even when the server can't be reached.
    }
    if (mounted) setState(() => _stage = _Stage.signedOut);
  }

  /// Every Sign out except the blocked page's asks first. A name-only
  /// sign-in cannot be got back: signing in again is a new request that
  /// Dhrupad has to approve again.
  Future<void> _confirmSignOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final s = ctx.fs;
        return AlertDialog(
          key: const Key('signout-confirm'),
          title: Text(s.signOutTitle),
          content: Text(s.signOutBody, style: const TextStyle(fontSize: 18)),
          actions: [
            TextButton(
                key: const Key('signout-cancel'),
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(s.cancel)),
            FilledButton(
                key: const Key('signout-ok'),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(s.signOut)),
          ],
        );
      },
    );
    if (ok == true && mounted) await _signOut();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    switch (_stage) {
      case _Stage.signedOut:
        // After Continue the gate reads the new request: the waiting page.
        return FieldSignInScreen(onSignedIn: _check);
      case _Stage.ready:
        return FieldHome(onSignOut: _confirmSignOut);
      case _Stage.none:
        // Signed in but no request on record: the one made at sign-in did
        // not go through. Filled in from the name given then.
        return _AskAccessScreen(onSent: _check, onSignOut: _confirmSignOut);
      case _Stage.checking:
        return _Frame(
          onSignOut: null,
          child: BigMessage(
            icon: Icons.hourglass_top,
            title: s.checkingAccount,
            actions: const [Center(child: CircularProgressIndicator())],
          ),
        );
      case _Stage.requested:
        return _Frame(
          onSignOut: _confirmSignOut,
          child: BigMessage(
            key: const Key('access-waiting'),
            icon: Icons.hourglass_empty,
            title: s.waitingTitle,
            body: s.waitingBody,
            actions: [
              FilledButton.icon(
                key: const Key('access-refresh'),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final text = context.fs.stillWaiting;
                  final next = await _check(quiet: true);
                  if (next == _Stage.requested) {
                    messenger.showSnackBar(SnackBar(content: Text(text)));
                  }
                },
                icon: const Icon(Icons.refresh),
                label: Text(s.refresh),
              ),
              OutlinedButton(
                  key: const Key('waiting-sign-out'),
                  onPressed: _confirmSignOut,
                  child: Text(s.signOut)),
            ],
          ),
        );
      case _Stage.blocked:
        // Nothing to lose here, so Sign out does not ask.
        return _Frame(
          onSignOut: _signOut,
          child: BigMessage(
            key: const Key('access-blocked'),
            icon: Icons.block,
            colour: FieldColors.red,
            title: s.blockedTitle,
            body: s.blockedBody,
            actions: [OutlinedButton(onPressed: _signOut, child: Text(s.signOut))],
          ),
        );
      case _Stage.error:
        return _Frame(
          onSignOut: _confirmSignOut,
          child: BigMessage(
            icon: Icons.cloud_off,
            colour: FieldColors.amber,
            title: fieldErrorText(s, _error ?? 'unknown'),
            actions: [
              FilledButton.icon(
                  onPressed: _check, icon: const Icon(Icons.refresh), label: Text(s.retry)),
              OutlinedButton(onPressed: _confirmSignOut, child: Text(s.signOut)),
            ],
          ),
        );
    }
  }
}

/// App bar with the language switch and, when signed in, Sign out.
class _Frame extends StatelessWidget {
  final Widget child;
  final VoidCallback? onSignOut;
  const _Frame({required this.child, required this.onSignOut});

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    return Scaffold(
      appBar: AppBar(
        title: const FieldAppBarTitle(),
        actions: [
          const LangSwitch(),
          if (onSignOut != null)
            IconButton(
                tooltip: s.signOut, iconSize: 28, onPressed: onSignOut, icon: const Icon(Icons.logout)),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          if (kFieldTrialBuild) const TrialStrip(),
          Expanded(child: child),
        ]),
      ),
    );
  }
}

/// One small form: name (filled in from the account) and an optional phone.
/// Normally never seen: Continue on the sign-in screen sends the request.
/// It is the way back when that request did not go through.
class _AskAccessScreen extends StatefulWidget {
  final Future<Object?> Function() onSent;
  final VoidCallback onSignOut;
  const _AskAccessScreen({required this.onSent, required this.onSignOut});

  @override
  State<_AskAccessScreen> createState() => _AskAccessScreenState();
}

class _AskAccessScreenState extends State<_AskAccessScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  final _phone = TextEditingController();
  bool _busy = false;
  Object? _error;
  bool _init = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    final b = context.fieldBackend;
    _name = TextEditingController(text: b.accountName ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.fieldBackend.requestAccess(_name.text.trim(), _phone.text.trim());
      await widget.onSent();
    } on PostgrestException catch (e) {
      // Already asked from another phone: just show where it stands.
      if (e.code == '23505') {
        await widget.onSent();
      } else {
        _error = e;
      }
    } catch (e) {
      _error = e;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    final email = context.fieldBackend.email;
    return _Frame(
      onSignOut: widget.onSignOut,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Form(
              key: _form,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Icon(Icons.badge_outlined, size: 64, color: FieldColors.tealDark),
                const SizedBox(height: 10),
                Text(s.askTitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(s.askIntro,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 18, color: FieldColors.inkSoft)),
                if (email != null) ...[
                  const SizedBox(height: 6),
                  Text(s.signedInAs(email),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15, color: FieldColors.inkSoft)),
                ],
                const SizedBox(height: 24),
                TextFormField(
                  key: const Key('ask-name'),
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  style: const TextStyle(fontSize: 19),
                  decoration: InputDecoration(labelText: s.yourName),
                  validator: (v) => (v ?? '').trim().isEmpty ? s.needName : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('ask-phone'),
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(fontSize: 19),
                  decoration: InputDecoration(labelText: s.phoneOptional),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Notice(
                      icon: Icons.error_outline,
                      text: fieldErrorText(s, _error!),
                      fg: FieldColors.red,
                      bg: FieldColors.redSoft),
                ],
                const SizedBox(height: 22),
                FilledButton(
                  key: const Key('ask-send'),
                  onPressed: _busy ? null : _send,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(60)),
                  child: _busy
                      ? const SizedBox(
                          width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3))
                      : Text(s.askButton),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
