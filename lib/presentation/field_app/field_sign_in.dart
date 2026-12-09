import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/field_submission.dart' show kFieldTrialBuild;
import 'field_draft.dart' show kMainTechnician;
import 'field_scope.dart';
import 'field_strings.dart';
import 'field_widgets.dart';

/// The technician's sign-in: a name, nothing else (the owner, 9 Dec 2026).
/// No email, no password, no account to make. Continue signs the phone in
/// and asks Dhrupad for access; the sign-in then stays on the phone.
class FieldSignInScreen extends StatefulWidget {
  /// Called once the phone is signed in and the request has gone. The gate
  /// then reads where the account stands (the waiting page).
  final VoidCallback onSignedIn;
  const FieldSignInScreen({super.key, required this.onSignedIn});

  @override
  State<FieldSignInScreen> createState() => _FieldSignInScreenState();
}

class _FieldSignInScreenState extends State<FieldSignInScreen> {
  final _form = GlobalKey<FormState>();

  /// Filled in with the main technician (the owner, 9 Dec 2026: "Main
  /// technical name will be Kuldeep. So make it as a default").
  final _name = TextEditingController(text: kMainTechnician);
  bool _busy = false;

  /// Kept as the error itself, so its words follow a change of language.
  Object? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!(_form.currentState?.validate() ?? false)) return;
    final backend = context.fieldBackend;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // If this fails after the phone is signed in (the request did not
      // go), the error shows here and Continue tries again on the same
      // sign-in. Closed instead, the app opens on the ask form next time.
      await backend.signInWithName(_name.text);
      if (!mounted) return;
      widget.onSignedIn();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.appTitle),
        actions: const [LangSwitch(), SizedBox(width: 6)],
      ),
      body: SafeArea(
        child: Column(children: [
          if (kFieldTrialBuild) const TrialStrip(),
          Expanded(child: _body(s)),
        ]),
      ),
    );
  }

  Widget _body(FieldStrings s) {
    return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: _form,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // Goodyear SightLine, large, with the web's brand line.
                  const FieldLogo(key: Key('signin-logo'), height: 40),
                  const SizedBox(height: 10),
                  Text(s.poweredBy,
                      key: const Key('signin-powered-by'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.6,
                          color: FieldColors.inkSoft)),
                  const SizedBox(height: 22),
                  Text(s.appTitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Text(s.signInIntro,
                      key: const Key('signin-intro'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 18, color: FieldColors.inkSoft)),
                  const SizedBox(height: 24),
                  TextFormField(
                    key: const Key('signin-name'),
                    controller: _name,
                    enabled: !_busy,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.done,
                    autocorrect: false,
                    autofillHints: const [AutofillHints.name],
                    inputFormatters: [LengthLimitingTextInputFormatter(60)],
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      labelText: s.yourName,
                      labelStyle: const TextStyle(fontSize: 20, color: FieldColors.inkSoft),
                      prefixIcon: const Icon(Icons.person_outline, size: 30),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
                    ),
                    onFieldSubmitted: (_) => _submit(),
                    validator: (v) => (v ?? '').trim().isEmpty ? s.needName : null,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Notice(
                        key: const Key('signin-error'),
                        icon: Icons.error_outline,
                        text: fieldErrorText(s, _error!),
                        fg: FieldColors.red,
                        bg: FieldColors.redSoft),
                  ],
                  const SizedBox(height: 22),
                  FilledButton(
                    key: const Key('signin-continue'),
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64)),
                    child: _busy
                        ? const SizedBox(
                            key: Key('signin-busy'),
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(strokeWidth: 3))
                        : Text(s.continueButton),
                  ),
                ]),
              ),
            ),
          ),
        );
  }
}
