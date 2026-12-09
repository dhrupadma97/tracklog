import 'dart:ui';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../theme/app_theme.dart';
import '../../theme/admin_tone.dart';
import '../../services/engineer_auth_service.dart';
import '../../services/supabase_service.dart';
import '../../routes/app_routes.dart';
import '../../services/biometric_service.dart';
import '../../services/pin_lock_service.dart';
import '../../widgets/pin_pad.dart';

/// The wallpaper in the light Android app: still the brand picture, washed
/// almost to the page colour (LightTone.page at 95%) so it reads as a faint
/// texture. Under it the darkest pixel of the picture is still 4.7:1 for
/// LightTone.faint, the palest text drawn straight on the page.
const _kLightWash = Color(0xF2F4F6FA);

/// What a test says this device offers besides the password, in place of
/// asking the fingerprint and PIN plugins (which a test does not have).
@visibleForTesting
class LoginDeviceLocks {
  const LoginDeviceLocks({this.fingerprint = false, this.pin = false});

  /// The device has a fingerprint reader: shows "Sign In with Fingerprint".
  final bool fingerprint;

  /// A PIN is saved on this device: shows "Unlock with PIN".
  final bool pin;
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.deviceLocks});

  /// Read from the device unless a test hands in its own. Given, the screen
  /// skips the device checks and the automatic fingerprint prompt.
  @visibleForTesting
  final LoginDeviceLocks? deviceLocks;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with TickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _idController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _isSignUp = false;

  /// The address a confirmation email has just gone to, or null.
  ///
  /// Set only when sign-up returns no session — i.e. the account exists but
  /// is waiting on the link. The form is replaced by an explanation, because
  /// there is nothing useful left to type.
  String? _confirmationSentTo;
  bool _resending = false;
  bool _obscurePassword = true;
  String? _errorMessage;
  bool _biometricAvailable = false;
  bool _biometricEnabled = false;
  bool _biometricHardwareSupported = false;

  /// True when this device already holds a PIN. Set in initState.
  bool _pinEnabled = false;

  late AnimationController _bgAnimController;
  late AnimationController _cardAnimController;
  late Animation<double> _cardSlideAnim;
  late Animation<double> _cardFadeAnim;
  late Animation<double> _bgPulseAnim;

  @override
  void initState() {
    super.initState();
    _bgAnimController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat(reverse: true);

    _bgPulseAnim = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _bgAnimController, curve: Curves.easeInOut),
    );

    _cardAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _cardSlideAnim = Tween<double>(begin: 60.0, end: 0.0).animate(
      CurvedAnimation(parent: _cardAnimController, curve: Curves.easeOutCubic),
    );
    _cardFadeAnim = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _cardAnimController,
        curve: const Interval(0.0, 0.7, curve: Curves.easeOut),
      ),
    );
    _cardAnimController.forward();
    final locks = widget.deviceLocks;
    if (locks == null) {
      _checkBiometrics();
      _checkPin();
    } else {
      _biometricHardwareSupported = locks.fingerprint;
      _pinEnabled = locks.pin;
    }
  }

  /// Does this device already hold a PIN?
  ///
  /// Separate from [_checkBiometrics], which returns early on web. A PIN
  /// works on web too — weakly, see [PinLockService] — so this must not be
  /// behind the same guard.
  Future<void> _checkPin() async {
    final enabled = await PinLockService.instance.isEnabled();
    if (mounted) setState(() => _pinEnabled = enabled);
  }

  /// Releases the credentials this device already holds and signs in with
  /// them. The PIN is never sent anywhere; it only unlocks local storage.
  Future<void> _unlockWithPin() async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withAlpha(160),
      builder: (ctx) => PinPad(
        title: 'Enter your PIN',
        subtitle: 'Unlocks the account saved on this device',
        length: PinLockService.pinLength,
        escapeLabel: 'Use email and password',
        onEscape: () => Navigator.of(ctx).pop(),
        onComplete: (pin) async {
          final r = await PinLockService.instance.unlock(pin);
          if (!r.ok) {
            if (r.wiped && mounted) setState(() => _pinEnabled = false);
            return r.message ?? 'Wrong PIN.';
          }
          _emailController.text = r.email ?? '';
          _passwordController.text = r.password ?? '';
          if (ctx.mounted) Navigator.of(ctx).pop();
          _submit();
          return null;
        },
      ),
    );
  }

  /// Offered once, straight after a successful sign-in, because that is the
  /// only moment the password is in hand to store.
  Future<void> _offerPinSetup() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) return;

    String? chosen;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withAlpha(160),
      builder: (ctx) => PinPad(
        title: 'Set a PIN for this device',
        subtitle: 'Signs you in without typing your password. The PIN stays '
            'on this device and is never sent anywhere.',
        length: PinLockService.pinLength,
        escapeLabel: 'Not now',
        onEscape: () => Navigator.of(ctx).pop(),
        onComplete: (pin) async {
          chosen = pin;
          Navigator.of(ctx).pop();
          return null;
        },
      ),
    );
    if (chosen == null || !mounted) return;

    var confirmed = false;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withAlpha(160),
      builder: (ctx) => PinPad(
        title: 'Confirm your PIN',
        length: PinLockService.pinLength,
        escapeLabel: 'Cancel',
        onEscape: () => Navigator.of(ctx).pop(),
        onComplete: (pin) async {
          if (pin != chosen) return 'Those did not match. Try again.';
          confirmed = true;
          Navigator.of(ctx).pop();
          return null;
        },
      ),
    );
    if (!confirmed) return;

    await PinLockService.instance
        .enable(pin: chosen!, email: email, password: password);
    if (mounted) setState(() => _pinEnabled = true);
  }
  Future<void> _checkBiometrics() async {
    if (kIsWeb) return;
    final supported = await BiometricService.instance.isHardwareSupported();
    final enrolled = await BiometricService.instance.hasEnrolledBiometrics();
    final enabled = await BiometricService.instance.isEnabled();
    if (mounted) {
      setState(() {
        _biometricHardwareSupported = supported;
        _biometricAvailable = enrolled;
        _biometricEnabled = enabled;
      });
      // Auto-trigger biometric prompt if enabled and credentials exist
      if (enrolled && enabled && !_isSignUp) {
        Future.delayed(const Duration(milliseconds: 600), () {
          if (mounted && !_isLoading) {
            _loginWithBiometrics();
          }
        });
      }
    }
  }

  Future<void> _loginWithBiometrics() async {
    final enrolled = await BiometricService.instance.hasEnrolledBiometrics();
    if (!enrolled) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            // Scrolls rather than overflowing: a long list or a small laptop
            // screen otherwise pushes the buttons off the bottom, out of reach.
            scrollable: true,
            backgroundColor: context.tone(const Color(0xFF0A1025), LightTone.card),
            title: Text(
              'Biometrics Not Set Up',
              style: GoogleFonts.spaceGrotesk(
                color: context.tone(Colors.white, LightTone.ink),
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Text(
              'No fingerprint or Face ID is registered on this device.\n\nPlease enroll your biometrics in your device\'s system settings first.',
              style: GoogleFonts.spaceGrotesk(
                  color: context.tone(Colors.white70, LightTone.inkSoft)),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(
                  'OK',
                  style: GoogleFonts.spaceGrotesk(
                    color: context.tone(const Color(0xFF00F3FF), LightTone.teal),
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        );
      }
      return;
    }

    final enabled = await BiometricService.instance.isEnabled();
    if (!enabled) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            // Scrolls rather than overflowing: a long list or a small laptop
            // screen otherwise pushes the buttons off the bottom, out of reach.
            scrollable: true,
            backgroundColor: context.tone(const Color(0xFF0A1025), LightTone.card),
            title: Text(
              'Fingerprint Login Not Enabled',
              style: GoogleFonts.spaceGrotesk(
                color: context.tone(Colors.white, LightTone.ink),
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Text(
              'Fingerprint login is not enabled for your account yet.\n\nPlease sign in manually with email and password once to enable it.',
              style: GoogleFonts.spaceGrotesk(
                  color: context.tone(Colors.white70, LightTone.inkSoft)),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(
                  'OK',
                  style: GoogleFonts.spaceGrotesk(
                    color: context.tone(const Color(0xFF00F3FF), LightTone.teal),
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        );
      }
      return;
    }

    final authenticated = await BiometricService.instance.authenticate(
      reason: 'Scan fingerprint to sign in to TrackLog',
    );
    if (authenticated) {
      final credentials = await BiometricService.instance.getSavedCredentials();
      if (credentials != null && mounted) {
        _emailController.text = credentials['email'] ?? '';
        _passwordController.text = credentials['password'] ?? '';
        _submit();
      }
    }
  }

  Future<bool> _showEnableBiometricsDialog() async {
    return await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withAlpha(160),
      builder: (ctx) {
        return Dialog(
          backgroundColor: context.tone(const Color(0xFF0A1025), LightTone.card),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20.0),
            side: BorderSide(
                color: context.tone(Colors.white.withAlpha(20), LightTone.line)),
          ),
          // Height-capped and scrollable: on a laptop this dialog ran past
          // the bottom of the screen and its buttons could not be reached,
          // with nothing to scroll.
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.9,
            ),
            child: SingleChildScrollView(
              child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: context.tone(
                            const Color(0xFF00F3FF).withAlpha(25), LightTone.tealSoft),
                        borderRadius: BorderRadius.circular(10.0),
                      ),
                      child: Icon(
                        Icons.fingerprint_rounded,
                        color: context.tone(const Color(0xFF00F3FF), LightTone.teal),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Enable Biometric Login',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: context.tone(Colors.white, LightTone.ink),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Would you like to enable fingerprint login for faster access to TrackLog next time?',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 13,
                    color: context.tone(Colors.white.withAlpha(140), LightTone.inkSoft),
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: Text('No thanks',
                          style: TextStyle(
                              color: context.tone(Colors.white70, LightTone.inkSoft))),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        // White text on cyan is 1.4:1; teal carries it at 5.9:1.
                        backgroundColor:
                            context.tone(const Color(0xFF00F3FF), LightTone.teal),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10.0),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Enable'),
                    ),
                  ],
                ),
              ],
            ),
          ),
            ),
          ),
        );
      },
    ) ?? false;
  }

  @override
  void dispose() {
    _bgAnimController.dispose();
    _cardAnimController.dispose();
    _nameController.dispose();
    _idController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _confirmationSentTo = null;
    });

    try {
      if (_isSignUp) {
        final res = await EngineerAuthService.instance.signUp(
          engineerName: _nameController.text.trim(),
          engineerId: _idController.text.trim().toUpperCase(),
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );

        // Supabase answers an existing address with a user carrying no
        // identities rather than an error, so the form cannot be used to test
        // which addresses exist. Treating that as success created a profile
        // in the user's head that does not exist in the database.
        if (res.user?.identities?.isEmpty ?? false) {
          setState(() => _errorMessage =
              'There is already an account for this email address. '
              'Sign in instead, or use Forgot Password.');
          return;
        }

        // No session means email confirmation is switched on and NOTHING
        // more happens until the link is clicked. Walking into the app here
        // would bounce straight back to this page with no explanation.
        if (res.session == null) {
          setState(() => _confirmationSentTo = _emailController.text.trim());
          return;
        }
      } else {
        await EngineerAuthService.instance.signIn(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      }
      if (mounted) {
        // Tells the browser the sign-in finished, which is what makes Chrome
        // and the password managers actually show the "Save password?" prompt.
        // Without it the fields are filled but never offered for saving.
        TextInput.finishAutofillContext();
        if (_biometricAvailable && !_biometricEnabled) {
          final shouldEnable = await _showEnableBiometricsDialog();
          if (shouldEnable) {
            await BiometricService.instance.saveCredentials(
              _emailController.text.trim(),
              _passwordController.text,
            );
            setState(() {
              _biometricEnabled = true;
            });
          }
        }
        // Offered here because this is the only moment the password is in
        // hand to store. Skipped on sign-up so a brand new account reaches
        // the app first.
        if (mounted && !_isSignUp && !_pinEnabled) {
          await _offerPinSetup();
        }
        if (mounted) {
          // Projects is the home page on the website and the phone alike
          // (the owner, 9 Dec 2026); the live session screen is in the menu.
          context.go(AppRoutes.projectSelection);
        }
      }
    } on AuthException catch (e) {
      setState(() => _errorMessage = e.message);
    } catch (e) {
      setState(
        () => _errorMessage = 'An unexpected error occurred. Please try again.',
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _showForgotPasswordDialog() async {
    final resetEmailController = TextEditingController();
    bool isSending = false;
    String? dialogError;
    bool emailSent = false;

    await showDialog(
      context: context,
      barrierColor: Colors.black.withAlpha(160),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return Dialog(
              backgroundColor: context.tone(const Color(0xFF0A1025), LightTone.card),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20.0),
                side: BorderSide(
                    color: context.tone(Colors.white.withAlpha(20), LightTone.line)),
              ),
              // Height-capped and scrollable: on a laptop this dialog ran past
              // the bottom of the screen and its buttons could not be reached,
              // with nothing to scroll.
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.9,
                ),
                child: SingleChildScrollView(
                  child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: context.tone(
                                const Color(0xFF00F3FF).withAlpha(25), LightTone.tealSoft),
                            borderRadius: BorderRadius.circular(10.0),
                          ),
                          child: Icon(
                            Icons.lock_reset_rounded,
                            color: context.tone(const Color(0xFF00F3FF), LightTone.teal),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Reset Password',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: context.tone(Colors.white, LightTone.ink),
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: () => Navigator.of(ctx).pop(),
                          child: Icon(
                            Icons.close_rounded,
                            color: context.tone(
                                Colors.white.withAlpha(120), LightTone.faint),
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (!emailSent) ...[
                      Text(
                        'Enter your registered email address and we\'ll send you a password reset link.',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 13,
                          color: context.tone(
                              Colors.white.withAlpha(140), LightTone.inkSoft),
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 18),
                      TextField(
                        controller: resetEmailController,
                        keyboardType: TextInputType.emailAddress,
                        style: GoogleFonts.spaceGrotesk(
                          color: context.tone(const Color(0xFFdfe2f0), LightTone.ink),
                          fontSize: 14,
                        ),
                        decoration: InputDecoration(
                          hintText: 'engineer@goodyear.com',
                          hintStyle: GoogleFonts.spaceGrotesk(
                            color: context.tone(const Color(0xFF6B7490), LightTone.faint),
                            fontSize: 13,
                          ),
                          prefixIcon: Icon(
                            Icons.email_outlined,
                            color: context.tone(const Color(0xFF6B7490), LightTone.faint),
                            size: 20,
                          ),
                          filled: true,
                          fillColor:
                              context.tone(Colors.white.withAlpha(10), LightTone.card),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: context.tone(
                                  Colors.white.withAlpha(20), LightTone.lineStrong),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: context.tone(
                                  Colors.white.withAlpha(20), LightTone.lineStrong),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: context.tone(const Color(0xFF00F3FF), LightTone.teal),
                              width: 1.5,
                            ),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                        ),
                      ),
                      if (dialogError != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: context.tone(
                                AppTheme.error.withAlpha(25), LightTone.redSoft),
                            borderRadius: BorderRadius.circular(8.0),
                            border: Border.all(
                              color: context.tone(AppTheme.error.withAlpha(70),
                                  LightTone.red.withValues(alpha: 0.35)),
                            ),
                          ),
                          child: Text(
                            dialogError!,
                            style: GoogleFonts.spaceGrotesk(
                              color: context.tone(AppTheme.error, LightTone.red),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      SizedBox(
                        height: 48,
                        child: ElevatedButton(
                          onPressed: isSending
                              ? null
                              : () async {
                                  final email = resetEmailController.text
                                      .trim();
                                  if (email.isEmpty || !email.contains('@')) {
                                    setDialogState(
                                      () => dialogError =
                                          'Please enter a valid email address.',
                                    );
                                    return;
                                  }
                                  setDialogState(() {
                                    isSending = true;
                                    dialogError = null;
                                  });
                                  try {
                                    await Supabase.instance.client.auth
                                        .resetPasswordForEmail(
                                          email,
                                          redirectTo:
                                              SupabaseService.appUrl,
                                        );
                                    setDialogState(() {
                                      emailSent = true;
                                      isSending = false;
                                    });
                                  } on AuthException catch (e) {
                                    setDialogState(() {
                                      dialogError = e.message;
                                      isSending = false;
                                    });
                                  } catch (_) {
                                    setDialogState(() {
                                      dialogError =
                                          'Failed to send reset email. Please try again.';
                                      isSending = false;
                                    });
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            // White text on cyan is 1.4:1; teal carries it.
                            backgroundColor:
                                context.tone(const Color(0xFF00F3FF), LightTone.teal),
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: context.tone(
                                const Color(0xFF00F3FF).withAlpha(80),
                                LightTone.teal.withValues(alpha: 0.4)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12.0),
                            ),
                            elevation: 0,
                          ),
                          child: isSending
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      Colors.white,
                                    ),
                                  ),
                                )
                              : Text(
                                  'Send Reset Link',
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: context.tone(
                              AppTheme.success.withAlpha(20), LightTone.greenSoft),
                          borderRadius: BorderRadius.circular(12.0),
                          border: Border.all(
                            color: context.tone(AppTheme.success.withAlpha(60),
                                LightTone.green.withValues(alpha: 0.35)),
                          ),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.mark_email_read_outlined,
                              color: context.tone(AppTheme.success, LightTone.green),
                              size: 36,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Reset link sent!',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: context.tone(AppTheme.success, LightTone.green),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Check your inbox at ${resetEmailController.text.trim()} and follow the link to reset your password.',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 12,
                                color: context.tone(
                                    Colors.white.withAlpha(160), LightTone.inkSoft),
                                height: 1.5,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: Text(
                          'Back to Sign In',
                          style: GoogleFonts.spaceGrotesk(
                            color: context.tone(const Color(0xFF00F3FF), LightTone.teal),
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
                ),
              ),
            );
          },
        );
      },
    );
    resetEmailController.dispose();
  }

  void _toggleMode() {
    setState(() {
      _isSignUp = !_isSignUp;
      _errorMessage = null;
      _confirmationSentTo = null;
    });
    _cardAnimController.reset();
    _cardAnimController.forward();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    // The light Android app: a plain light page with the wallpaper washed
    // out and no glows (the owner, 9 Dec 2026: "make it light the admin
    // app"). The website keeps every layer below as it was.
    final light = context.isLight;

    return Scaffold(
      backgroundColor: context.tone(const Color(0xFF050811), LightTone.page),
      body: Stack(
        children: [
          // ── Background: aerial track image ──────────────────────────
          Positioned.fill(
            child: Image.asset(
              'assets/images/GYRacing_DesktopTeamsWallpaper_5-1779284234231.png',
              fit: BoxFit.cover,
              semanticLabel:
                  'Goodyear racing team wallpaper with race cars on track',
              errorBuilder: (_, __, ___) => Container(
                  color: context.tone(const Color(0xFF050811), LightTone.page)),
            ),
          ),

          // ── Multi-layer dark gradient overlay ───────────────────────
          // (light: one wash of the page colour over the picture)
          if (light)
            const Positioned.fill(child: ColoredBox(color: _kLightWash))
          else
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _bgPulseAnim,
              builder: (context, _) {
                return Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.3, 0.65, 1.0],
                      colors: [
                        const Color(0xFF050811).withAlpha(180),
                        const Color(0xFF0A1030).withAlpha(140),
                        const Color(0xFF050811).withAlpha(220),
                        const Color(0xFF050811).withAlpha(255),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // The three glows are the website's only.
          if (!light) ...[
          // ── Animated teal accent glow (top-right) ───────────────────
          Positioned(
            top: -80,
            right: -60,
            child: AnimatedBuilder(
              animation: _bgPulseAnim,
              builder: (context, _) {
                return Container(
                  width: 320,
                  height: 320,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        const Color(0xFF00F3FF).withAlpha(
                          (30 + (_bgPulseAnim.value * 20)).toInt(),
                        ),
                        Colors.transparent,
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // ── Animated purple glow blob (bottom-left) ─────────────────
          Positioned(
            bottom: -60,
            left: -60,
            child: AnimatedBuilder(
              animation: _bgPulseAnim,
              builder: (context, _) {
                final size = 200.0 + (_bgPulseAnim.value * 80.0);
                return Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        const Color(0xFF7000FF).withAlpha(25),
                        Colors.transparent,
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // ── Static indigo glow (center-left) ────────────────────────
          Positioned(
            top: size.height * 0.4,
            left: -40,
            child: Container(
              width: 180,
              height: 180,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF3D00CC).withAlpha(15),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          ],

          // ── NATRAX orange top accent bar ────────────────────────────
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              height: 3,
              decoration: BoxDecoration(
                gradient: light
                    ? const LinearGradient(
                        colors: [LightTone.teal, LightTone.violet, LightTone.teal],
                      )
                    : const LinearGradient(
                        colors: [
                          Color(0xFF00F3FF),
                          Color(0xFF7000FF),
                          Color(0xFF00F3FF),
                        ],
                      ),
              ),
            ),
          ),

          // ── Main content — responsive layout ────────────────────────
          SafeArea(
            child: AnimatedBuilder(
              animation: _cardAnimController,
              builder: (context, child) => Transform.translate(
                offset: Offset(0, _cardSlideAnim.value),
                child: Opacity(opacity: _cardFadeAnim.value, child: child),
              ),
              child: LayoutBuilder(builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 900;
                if (isWide) return _buildWideLayout();
                return _buildNarrowLayout();
              }),
            ),
          ),
        ],
      ),
    );
  }

  // ── Wide (web) two-column layout ─────────────────────────────────────
  Widget _buildWideLayout() {
    return Row(
      children: [
        // Left panel — branding
        Expanded(
          flex: 55,
          child: Container(
            height: double.infinity,
            padding: const EdgeInsets.fromLTRB(56, 48, 48, 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeader(),
                const SizedBox(height: 48),
                _buildTrackStatsStrip(),
                const Spacer(),
                // SightLine tagline
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: context.tone(Colors.white.withAlpha(8), LightTone.card),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: context.tone(Colors.white.withAlpha(15), LightTone.line)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: context.tone(
                                const Color(0xFF00F3FF).withAlpha(25), LightTone.tealSoft),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text('GOODYEAR SIGHTLINE™',
                              style: GoogleFonts.spaceGrotesk(
                                  fontSize: 9, fontWeight: FontWeight.w800,
                                  color: context.tone(
                                      const Color(0xFF00F3FF), LightTone.teal),
                                  letterSpacing: 1.5)),
                        ),
                      ]),
                      const SizedBox(height: 10),
                      Text(
                        'Tire Intelligence Platform\nfor Real-World Validation',
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 18, fontWeight: FontWeight.w700,
                            color: context.tone(Colors.white, LightTone.ink), height: 1.4),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Friction estimation · Aquaplaning detection\nPressure & load sensing · Predictive maintenance',
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 12,
                            color: context.tone(Colors.white.withAlpha(120), LightTone.faint),
                            height: 1.6),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                _buildFooter(),
              ],
            ),
          ),
        ),

        // Right panel — form (max-width 480px, centered)
        Expanded(
          flex: 45,
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 48),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildLoginCard(),
                    const SizedBox(height: 20),
                    _buildToggleRow(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Narrow (mobile) stacked layout ───────────────────────────────────
  Widget _buildNarrowLayout() {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          _buildHeader(),
          const SizedBox(height: 36),
          _buildTrackStatsStrip(),
          const SizedBox(height: 32),
          _buildLoginCard(),
          const SizedBox(height: 20),
          _buildToggleRow(),
          const SizedBox(height: 32),
          _buildFooter(),
        ],
      ),
    );
  }

  // ── Header ────────────────────────────────────────────────────────────
  Widget _buildHeader() {
    final light = context.isLight;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Logos row
        Row(
          children: [
            // NATRAX badge
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF00F3FF), Color(0xFF0088FF)],
                ),
                borderRadius: BorderRadius.circular(6.0),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Text(
                  'NATRAX',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF050811),
                    letterSpacing: 1.5,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Container(
                width: 1,
                height: 28,
                color: context.tone(Colors.white.withAlpha(40), LightTone.line)),
            const SizedBox(width: 10),
            // Goodyear logo pill (already the black logo, LightTone.logo; on
            // light the white pill gets an edge so it shows on the page)
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6.0),
                border: light ? Border.all(color: LightTone.line) : null,
              ),
              child: Image.asset(
                'assets/images/goodyear-sightline-logo-single-black-1779279917234.png',
                fit: BoxFit.contain,
                semanticLabel:
                    'Goodyear SightLine logo — black text on white background',
              ),
            ),
          ],
        ),

        const SizedBox(height: 20),

        // Main title
        Row(
          children: [
            Text(
              'Track',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 32,
                fontWeight: FontWeight.w800,
                color: context.tone(Colors.white, LightTone.ink),
                height: 1.1,
              ),
            ),
            // Light: plain teal. The cyan end of the web's gradient would be
            // 1.4:1 on the page.
            if (light)
              Text(
                'Log',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: LightTone.teal,
                  height: 1.1,
                ),
              )
            else
            ShaderMask(
              shaderCallback: (bounds) => const LinearGradient(
                colors: [Color(0xFF00F3FF), Color(0xFF7000FF)],
              ).createShader(bounds),
              child: Text(
                'Log',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Proving Ground Session Management',
          style: GoogleFonts.spaceGrotesk(
            fontSize: 13,
            fontWeight: FontWeight.w400,
            color: context.tone(Colors.white.withAlpha(160), LightTone.inkSoft),
            letterSpacing: 0.3,
          ),
        ),
      ],
    );
  }

  // ── Track stats strip ─────────────────────────────────────────────────
  Widget _buildTrackStatsStrip() {
    return Row(
      children: [
        _statChip('14', 'Test Tracks'),
        const SizedBox(width: 10),
        _statChip('3,000', 'Acres'),
        const SizedBox(width: 10),
        _statChip('16', 'Track Types'),
      ],
    );
  }

  Widget _statChip(String value, String label) {
    final light = context.isLight;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: context.tone(Colors.white.withAlpha(10), LightTone.card),
          borderRadius: BorderRadius.circular(10.0),
          border: Border.all(
              color: context.tone(Colors.white.withAlpha(20), LightTone.line)),
        ),
        child: Column(
          children: [
            // Light: plain teal, as the "Log" of the title.
            if (light)
              Text(
                value,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: LightTone.teal,
                ),
              )
            else
            ShaderMask(
              shaderCallback: (bounds) => const LinearGradient(
                colors: [Color(0xFF00F3FF), Color(0xFF7000FF)],
              ).createShader(bounds),
              child: Text(
                value,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 10,
                fontWeight: FontWeight.w500,
                color: context.tone(Colors.white.withAlpha(120), LightTone.faint),
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Login card ────────────────────────────────────────────────────────
  /// Shown after sign-up when the account still needs its email confirmed.
  ///
  /// The old screen navigated into the app at this point. With confirmation
  /// on that is a bounce back to sign-in and no clue why, so the form is
  /// replaced by the one thing left to do: go and open the email.
  Widget _buildConfirmationPanel() {
    final email = _confirmationSentTo ?? '';
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 52, height: 52,
              decoration: BoxDecoration(
                color: context.tone(AppTheme.success.withAlpha(28), LightTone.greenSoft),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: context.tone(AppTheme.success.withAlpha(80),
                        LightTone.green.withValues(alpha: 0.35))),
              ),
              child: Icon(Icons.mark_email_unread_outlined,
                  color: context.tone(AppTheme.success, LightTone.green), size: 26),
            ),
          ),
          const SizedBox(height: 16),
          Text('Check your email',
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: context.tone(Colors.white, LightTone.ink))),
          const SizedBox(height: 8),
          Text(
            'Your account is created. We have sent a confirmation link to '
            '$email. Open it and you can sign in.',
            textAlign: TextAlign.center,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 13,
                height: 1.5,
                color: context.tone(const Color(0xFF9AA3BE), LightTone.inkSoft)),
          ),
          const SizedBox(height: 6),
          Text(
            'Nothing there? Check the spam folder. Links expire, so use it '
            'soon.',
            textAlign: TextAlign.center,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 11.5,
                height: 1.45,
                color: context.tone(const Color(0xFF6B7490), LightTone.faint)),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 46,
            child: OutlinedButton(
              onPressed: _resending ? null : _resendConfirmation,
              style: OutlinedButton.styleFrom(
                foregroundColor: context.tone(const Color(0xFF00F3FF), LightTone.teal),
                side: BorderSide(
                    color: context.tone(const Color(0xFF00F3FF).withAlpha(110),
                        LightTone.teal.withValues(alpha: 0.45))),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              child: _resending
                  ? SizedBox(
                      width: 18, height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          valueColor: AlwaysStoppedAnimation<Color>(
                              context.tone(const Color(0xFF00F3FF), LightTone.teal))))
                  : Text('Send the link again',
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 13.5, fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => setState(() {
              _confirmationSentTo = null;
              _isSignUp = false;
            }),
            child: Text('Back to sign in',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 13,
                    color: context.tone(const Color(0xFF9AA3BE), LightTone.inkSoft))),
          ),
        ],
      ),
    );
  }

  Future<void> _resendConfirmation() async {
    final email = _confirmationSentTo;
    if (email == null || email.isEmpty) return;
    setState(() => _resending = true);
    try {
      await Supabase.instance.client.auth.resend(
        type: OtpType.signup,
        email: email,
        emailRedirectTo: SupabaseService.appUrl,
      );
      if (mounted) _toast('Sent again. Check your email.');
    } on AuthException catch (e) {
      // Rate limiting lands here, and its message is the useful one.
      if (mounted) _toast(e.message, error: true);
    } catch (_) {
      if (mounted) _toast('Could not send it. Try again shortly.', error: true);
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg,
          style: GoogleFonts.spaceGrotesk(
              color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
      // Light: the palette's red and green, which carry white text at 5:1.
      backgroundColor: error
          ? context.tone(AppTheme.error, LightTone.red)
          : context.tone(AppTheme.success, LightTone.green),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.all(16),
    ));
  }

  Widget _buildLoginCard() {
    final light = context.isLight;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
      decoration: BoxDecoration(
        // Light: an opaque white card with a thin edge and a soft shadow.
        color: context.tone(const Color(0xFF0A1025).withAlpha(230), LightTone.card),
        borderRadius: BorderRadius.circular(20.0),
        border: Border.all(
            color: context.tone(const Color(0xFF00F3FF).withAlpha(35), LightTone.line),
            width: 1),
        boxShadow: [
          BoxShadow(
            color: context.tone(
                Colors.black.withAlpha(100), LightTone.ink.withValues(alpha: 0.07)),
            blurRadius: 40,
            offset: const Offset(0, 20),
          ),
          if (!light)
          BoxShadow(
            color: const Color(0xFF00F3FF).withAlpha(30),
            blurRadius: 80,
            offset: const Offset(0, 0),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top card highlight line
          Container(
            height: 1,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors.transparent,
                  context.tone(const Color(0xFF00F3FF).withAlpha(120),
                      LightTone.teal.withValues(alpha: 0.35)),
                  Colors.transparent,
                ],
              ),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
              ),
            ),
          ),
          // Card header tab
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                    color: context.tone(Colors.white.withAlpha(12), LightTone.line)),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 18,
                  decoration: BoxDecoration(
                    color: context.tone(const Color(0xFF00F3FF), LightTone.teal),
                    borderRadius: BorderRadius.circular(2.0),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  _isSignUp ? 'Create Engineer Profile' : 'Engineer Sign In',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: context.tone(Colors.white, LightTone.ink),
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: context.tone(AppTheme.primary.withAlpha(25), LightTone.tealSoft),
                    borderRadius: BorderRadius.circular(6.0),
                    border: Border.all(
                        color: context.tone(AppTheme.primary.withAlpha(60),
                            LightTone.teal.withValues(alpha: 0.35))),
                  ),
                  child: Text(
                    'SECURE',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: context.tone(AppTheme.primary, LightTone.teal),
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Form body. Swapped for the "check your email" panel once an
          // account is created and waiting on its confirmation link.
          if (_confirmationSentTo != null)
            _buildConfirmationPanel()
          else
          Padding(
            padding: const EdgeInsets.all(24),
            // AutofillGroup ties the e-mail and password together as one
            // credential, which is what makes the browser offer to save both
            // rather than treating them as unrelated boxes.
            child: AutofillGroup(
              child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_isSignUp) ...[
                    _buildLabel('Full Name'),
                    const SizedBox(height: 8),
                    _buildTextField(
                      controller: _nameController,
                      hint: 'e.g. Arjun Sharma',
                      icon: Icons.person_outline_rounded,
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Please enter your full name'
                          : null,
                    ),
                    const SizedBox(height: 18),
                    _buildLabel('Engineer ID'),
                    const SizedBox(height: 8),
                    _buildTextField(
                      controller: _idController,
                      hint: 'e.g. GY-ENG-001',
                      icon: Icons.badge_outlined,
                      textCapitalization: TextCapitalization.characters,
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Please enter your engineer ID'
                          : null,
                    ),
                    const SizedBox(height: 18),
                  ],

                  _buildLabel('Email Address'),
                  const SizedBox(height: 8),
                  _buildTextField(
                    controller: _emailController,
                    hint: 'engineer@goodyear.com',
                    icon: Icons.email_outlined,
                    keyboardType: TextInputType.emailAddress,
                    // Without these the browser does not see this as a login
                    // form, so it never offers to save the password. Flutter
                    // turns them into the autocomplete attributes Chrome and
                    // the password managers look for.
                    autofillHints: const [
                      AutofillHints.username,
                      AutofillHints.email,
                    ],
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return 'Please enter your email';
                      }
                      if (!v.contains('@')) return 'Enter a valid email';
                      return null;
                    },
                  ),
                  const SizedBox(height: 18),

                  _buildLabel('Password'),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    autofillHints: const [AutofillHints.password],
                    style: GoogleFonts.spaceGrotesk(
                      color: context.tone(const Color(0xFFdfe2f0), LightTone.ink),
                      fontSize: 14,
                    ),
                    decoration: _inputDecoration(
                      hint: _isSignUp
                          ? 'Create a password'
                          : 'Enter your password',
                      icon: Icons.lock_outline_rounded,
                      suffix: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          color: context.tone(const Color(0xFF6B7490), LightTone.faint),
                          size: 20,
                        ),
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                      ),
                    ),
                    validator: (v) {
                      if (v == null || v.isEmpty) {
                        return 'Please enter your password';
                      }
                      if (_isSignUp && v.length < 8) {
                        return 'Password must be at least 8 characters';
                      }
                      return null;
                    },
                  ),

                  // ── Forgot password link (sign-in mode only) ──────────
                  if (!_isSignUp) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: GestureDetector(
                        onTap: _showForgotPasswordDialog,
                        child: Text(
                          'Forgot Password?',
                          style: GoogleFonts.spaceGrotesk(
                            color: context.tone(const Color(0xFF00F3FF), LightTone.teal),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],

                  if (_errorMessage != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: context.tone(AppTheme.error.withAlpha(25), LightTone.redSoft),
                        borderRadius: BorderRadius.circular(10.0),
                        border: Border.all(
                            color: context.tone(AppTheme.error.withAlpha(70),
                                LightTone.red.withValues(alpha: 0.35))),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            color: context.tone(AppTheme.error, LightTone.red),
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: GoogleFonts.spaceGrotesk(
                                color: context.tone(AppTheme.error, LightTone.red),
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 26),

                  // Submit button
                  SizedBox(
                    height: 52,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        // Light: solid teal under the white words (5.9:1).
                        // White on the web's cyan end would be 1.4:1.
                        color: light ? LightTone.teal : null,
                        gradient: light
                            ? null
                            : _isLoading
                            ? const LinearGradient(
                                colors: [Color(0xFF00F3FF), Color(0xFF7000FF)],
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                              )
                            : const LinearGradient(
                                colors: [Color(0xFF00F3FF), Color(0xFF7000FF)],
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                              ),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: context.tone(const Color(0xFF00F3FF).withAlpha(60),
                                LightTone.teal.withValues(alpha: 0.12)),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: ElevatedButton(
                        onPressed: _isLoading ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 0,
                        ),
                        child: _isLoading
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    Colors.white,
                                  ),
                                ),
                              )
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    _isSignUp
                                        ? 'Create Profile & Sign In'
                                        : 'Sign In to TrackLog',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.3,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  const Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 18,
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                  if (!_isSignUp && _biometricHardwareSupported) ...[
                    const SizedBox(height: 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        // Light: a plain teal edge round a white button.
                        color: light ? LightTone.teal : null,
                        gradient: light
                            ? null
                            : const LinearGradient(
                                colors: [Color(0xFF00F3FF), Color(0xFF7000FF)],
                              ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(1.5),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: context.tone(const Color(0xFF050811), LightTone.card),
                            borderRadius: BorderRadius.circular(10.5),
                          ),
                          child: SizedBox(
                            height: 52,
                            width: double.infinity,
                            child: TextButton(
                              onPressed: _loginWithBiometrics,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.fingerprint_rounded,
                                      size: 22,
                                      color: context.tone(
                                          const Color(0xFF00F3FF), LightTone.teal)),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Sign In with Fingerprint',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      color: context.tone(
                                          const Color(0xFF00F3FF), LightTone.teal),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  // PIN unlock. Shown on every platform, including web, and
                  // only once this device actually holds a PIN.
                  if (!_isSignUp && _pinEnabled) ...[
                    const SizedBox(height: 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: context.tone(
                                Colors.white.withAlpha(36), LightTone.line)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SizedBox(
                        height: 52,
                        width: double.infinity,
                        child: TextButton(
                          onPressed: _unlockWithPin,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.dialpad_rounded,
                                  size: 20,
                                  color: context.tone(Colors.white70, LightTone.inkSoft)),
                              const SizedBox(width: 8),
                              Text(
                                'Unlock with PIN',
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: context.tone(Colors.white70, LightTone.inkSoft),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              ),
            ),
          ),
        ],
      ),
      ),
    ),
    );
  }

  // ── Toggle row ────────────────────────────────────────────────────────
  Widget _buildToggleRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          _isSignUp ? 'Already have a profile? ' : 'New engineer? ',
          style: GoogleFonts.spaceGrotesk(
            color: context.tone(Colors.white.withAlpha(140), LightTone.inkSoft),
            fontSize: 13,
          ),
        ),
        GestureDetector(
          onTap: _toggleMode,
          child: Text(
            _isSignUp ? 'Sign In' : 'Create Profile',
            style: GoogleFonts.spaceGrotesk(
              color: context.tone(const Color(0xFF00F3FF), LightTone.teal),
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  // ── Footer ────────────────────────────────────────────────────────────
  Widget _buildFooter() {
    final rule = context.tone(Colors.white.withAlpha(25), LightTone.line);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(width: 40, height: 1, color: rule),
            const SizedBox(width: 12),
            Text(
              'NATRAX · Pithampur, Madhya Pradesh',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 10,
                color: context.tone(Colors.white.withAlpha(60), LightTone.faint),
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(width: 12),
            Container(width: 40, height: 1, color: rule),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Asia\'s Largest Automotive Proving Ground',
          style: GoogleFonts.spaceGrotesk(
            fontSize: 10,
            color: context.tone(Colors.white.withAlpha(40), LightTone.faint),
            letterSpacing: 0.3,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),
        GestureDetector(
          onTap: () => context.push(AppRoutes.privacyPolicy),
          child: Text(
            'Privacy Policy',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 11,
              color: context.tone(AppTheme.primary.withAlpha(180), LightTone.teal),
              fontWeight: FontWeight.w500,
              decoration: TextDecoration.underline,
              decorationColor: context.tone(AppTheme.primary.withAlpha(120),
                  LightTone.teal.withValues(alpha: 0.6)),
            ),
          ),
        ),
      ],
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────
  Widget _buildLabel(String label) {
    return Text(
      label,
      style: GoogleFonts.spaceGrotesk(
        color: context.tone(Colors.white.withAlpha(160), LightTone.inkSoft),
        fontSize: 12,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.3,
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hint,
    required IconData icon,
    Widget? suffix,
  }) {
    // Light: white boxes with the grey edge of adminLightTheme's inputs.
    final edge = context.tone(Colors.white.withAlpha(20), LightTone.lineStrong);
    final error = context.tone(AppTheme.error, LightTone.red);
    return InputDecoration(
      hintText: hint,
      hintStyle: GoogleFonts.spaceGrotesk(
        color: context.tone(const Color(0xFF6B7490), LightTone.faint),
        fontSize: 13,
      ),
      prefixIcon: Icon(icon,
          color: context.tone(const Color(0xFF6B7490), LightTone.faint), size: 20),
      suffixIcon: suffix,
      filled: true,
      fillColor: context.tone(Colors.white.withAlpha(10), LightTone.card),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: edge),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: edge),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
            color: context.tone(const Color(0xFF00F3FF), LightTone.teal), width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: error, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    TextInputType keyboardType = TextInputType.text,
    TextCapitalization textCapitalization = TextCapitalization.none,
    String? Function(String?)? validator,
    Iterable<String>? autofillHints,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      autofillHints: autofillHints,
      style: GoogleFonts.spaceGrotesk(
          color: context.tone(const Color(0xFFdfe2f0), LightTone.ink), fontSize: 14),
      decoration: _inputDecoration(hint: hint, icon: icon),
      validator: validator,
    );
  }
}
