import 'package:flutter/material.dart';

import 'field_backend.dart';
import 'field_scope.dart';
import 'field_strings.dart';
import 'field_widgets.dart';

/// Sign in, or make an account. Email and password only.
class FieldSignInScreen extends StatefulWidget {
  final VoidCallback onSignedIn;
  const FieldSignInScreen({super.key, required this.onSignedIn});

  @override
  State<FieldSignInScreen> createState() => _FieldSignInScreenState();
}

class _FieldSignInScreenState extends State<FieldSignInScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _signUp = false;
  bool _hidden = true;
  bool _busy = false;

  /// Worked out in build, so it follows a change of language.
  String Function(FieldStrings s)? _error;
  String Function(FieldStrings s)? _info;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }


  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final backend = context.fieldBackend;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      if (_signUp) {
        final email = _email.text.trim();
        switch (await backend.signUp(_name.text, email, _password.text)) {
          case SignUpOutcome.alreadyExists:
            _error = (s) => s.alreadyAccount;
          case SignUpOutcome.confirmEmail:
            _info = (s) => s.checkEmailToConfirm(email);
            _signUp = false;
          case SignUpOutcome.signedIn:
            widget.onSignedIn();
        }
      } else {
        await backend.signIn(_email.text, _password.text);
        widget.onSignedIn();
      }
    } catch (e) {
      _error = (s) => fieldErrorText(s, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgot() => showDialog<void>(
        context: context,
        builder: (_) => _ResetDialog(email: _email.text.trim()),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    return Scaffold(
      appBar: AppBar(
        title: Text(_signUp ? s.createAccountTitle : s.appTitle),
        actions: const [LangSwitch(), SizedBox(width: 6)],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Icon(Icons.how_to_reg, size: 64, color: FieldColors.teal),
                    const SizedBox(height: 10),
                    Text(_signUp ? s.createAccountTitle : s.signInTitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(_signUp ? s.createAccountIntro : s.signInIntro,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 18, color: FieldColors.inkSoft)),
                    const SizedBox(height: 24),
                    if (_info != null) ...[
                      Notice(
                          icon: Icons.mark_email_read_outlined,
                          text: _info!(s),
                          fg: FieldColors.green,
                          bg: FieldColors.greenSoft),
                      const SizedBox(height: 16),
                    ],
                    if (_signUp) ...[
                      TextFormField(
                        key: const Key('signup-name'),
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        autofillHints: const [AutofillHints.name],
                        style: const TextStyle(fontSize: 19),
                        decoration: InputDecoration(labelText: s.yourName),
                        validator: (v) => (v ?? '').trim().isEmpty ? s.needName : null,
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      key: const Key('signin-email'),
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      autofillHints: const [AutofillHints.email],
                      style: const TextStyle(fontSize: 19),
                      decoration: InputDecoration(labelText: s.email),
                      validator: (v) {
                        final t = (v ?? '').trim();
                        if (t.isEmpty) return s.needEmail;
                        if (!_emailRe.hasMatch(t)) return s.badEmail;
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const Key('signin-password'),
                      controller: _password,
                      obscureText: _hidden,
                      autocorrect: false,
                      enableSuggestions: false,
                      autofillHints: [_signUp ? AutofillHints.newPassword : AutofillHints.password],
                      style: const TextStyle(fontSize: 19),
                      decoration: InputDecoration(
                        labelText: s.password,
                        suffixIcon: IconButton(
                          key: const Key('signin-show-password'),
                          iconSize: 28,
                          tooltip: _hidden ? s.showPassword : s.hidePassword,
                          onPressed: () => setState(() => _hidden = !_hidden),
                          icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                        ),
                      ),
                      onFieldSubmitted: (_) => _submit(),
                      validator: (v) {
                        if ((v ?? '').isEmpty) return s.needPassword;
                        if (_signUp && v!.length < 6) return s.shortPassword;
                        return null;
                      },
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Notice(
                          icon: Icons.error_outline,
                          text: _error!(s),
                          fg: FieldColors.red,
                          bg: FieldColors.redSoft),
                    ],
                    const SizedBox(height: 22),
                    FilledButton(
                      key: const Key('signin-submit'),
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(60)),
                      child: _busy
                          ? const SizedBox(
                              width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3))
                          : Text(_signUp ? s.createButton : s.signInButton),
                    ),
                    if (!_signUp) ...[
                      const SizedBox(height: 8),
                      TextButton(
                          key: const Key('signin-forgot'),
                          onPressed: _busy ? null : _forgot,
                          child: Text(s.forgotPassword)),
                    ],
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('signin-toggle'),
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _signUp = !_signUp;
                                _error = null;
                                _info = null;
                              }),
                      child: Text(_signUp ? s.haveAccount : s.newHere, textAlign: TextAlign.center),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// "Forgot password": sends Supabase's reset link to the address given.
/// The link opens the TrackLog website, where the new password is set.
class _ResetDialog extends StatefulWidget {
  final String email;
  const _ResetDialog({required this.email});

  @override
  State<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends State<_ResetDialog> {
  late final _ctrl = TextEditingController(text: widget.email);
  String Function(FieldStrings s)? _msg;
  bool _ok = false;
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final backend = context.fieldBackend;
    final email = _ctrl.text.trim();
    if (!_emailRe.hasMatch(email)) {
      setState(() => _msg = (s) => s.badEmail);
      return;
    }
    setState(() => _busy = true);
    try {
      await backend.sendPasswordReset(email);
      _ok = true;
      _msg = (s) => s.resetSent(email);
    } catch (e) {
      _msg = (s) => fieldErrorText(s, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    return AlertDialog(
      title: Text(s.resetTitle),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(s.resetIntro, style: const TextStyle(fontSize: 17)),
          const SizedBox(height: 14),
          TextField(
            key: const Key('reset-email'),
            controller: _ctrl,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: InputDecoration(labelText: s.email),
          ),
          if (_msg != null) ...[
            const SizedBox(height: 12),
            Text(_msg!(s),
                style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: _ok ? FieldColors.green : FieldColors.red)),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(_ok ? s.ok : s.cancel)),
        if (!_ok)
          FilledButton(
            key: const Key('reset-send'),
            onPressed: _busy ? null : _send,
            child: Text(s.sendLink),
          ),
      ],
    );
  }
}
