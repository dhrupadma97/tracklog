import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../theme/app_theme.dart';
import '../../theme/admin_tone.dart';
import '../../routes/app_routes.dart';
import '../../services/engineer_auth_service.dart';
import '../../core/app_version.dart';
import '../../services/biometric_service.dart';

/// The wallpaper in the light Android app: LightTone.page at 95% over it, a
/// faint texture under which every line of text keeps 4.5:1 or more.
const _kLightWash = Color(0xF2F4F6FA);

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, this.onTimeUp});

  /// Runs in place of the sign-in check when the splash has shown, if a test
  /// hands one in, so the splash can be drawn without the database. Null in
  /// the app.
  @visibleForTesting
  final VoidCallback? onTimeUp;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    _fadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
    _scaleAnimation = Tween<double>(
      begin: 0.85,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    _controller.forward();

    Timer(const Duration(milliseconds: 2400), () async {
      final onTimeUp = widget.onTimeUp;
      if (onTimeUp != null) {
        if (mounted) onTimeUp();
        return;
      }
      if (mounted) {
        if (EngineerAuthService.instance.isSignedIn) {
          // Projects is the home page on the phone too (the owner, 9 Dec
          // 2026). It used to open on the live session screen, which is still
          // in the menu as Sessions.
          if (kIsWeb) {
            context.go(AppRoutes.projectSelection);
          } else {
            // Check if biometric lock is set up and enabled on mobile
            final available = await BiometricService.instance.canAuthenticate();
            final enabled = await BiometricService.instance.isEnabled();
            if (available && enabled) {
              final authenticated = await BiometricService.instance.authenticate(
                reason: 'Scan fingerprint to unlock TrackLog',
              );
              if (authenticated && mounted) {
                context.go(AppRoutes.projectSelection);
              } else if (mounted) {
                // If cancelled/failed, send them to login screen (they can try biometrics again or type credentials)
                context.go('/login');
              }
            } else if (mounted) {
              context.go(AppRoutes.projectSelection);
            }
          }
        } else {
          context.go('/login');
        }
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The light Android app: the page colour, the wallpaper washed out
    // (the owner, 9 Dec 2026: "make it light the admin app").
    final light = context.isLight;
    return Scaffold(
      backgroundColor: context.tone(const Color(0xFF0A0F1E), LightTone.page),
      body: Stack(
        children: [
          // Goodyear background image with dark overlay
          Positioned.fill(
            child: Image.asset(
              'assets/images/GYRacing_DesktopTeamsWallpaper_5-1779284234231.png',
              fit: BoxFit.cover,
              semanticLabel: 'Goodyear racing team wallpaper',
            ),
          ),
          Positioned.fill(
            child: Container(
                color: context.tone(
                    const Color(0xFF0A0F1E).withAlpha(210), _kLightWash)),
          ),
          Center(
            child: FadeTransition(
              opacity: _fadeAnimation,
              child: ScaleTransition(
                scale: _scaleAnimation,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Goodyear SightLine logo
                    Container(
                      width: 220,
                      height: 80,
                      // Already the black logo (LightTone.logo) on white; on
                      // light the white box gets an edge to show on the page.
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12.0),
                        border: light ? Border.all(color: LightTone.line) : null,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      child: Image.asset(
                        'assets/images/goodyear-sightline-logo-single-black-1779279917234.png',
                        fit: BoxFit.contain,
                        semanticLabel:
                            'Goodyear SightLine logo — black text on white background',
                      ),
                    ),
                    const SizedBox(height: 32),
                    Text(
                      'NATRAX TrackLog',
                      style: TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: context.tone(const Color(0xFFdfe2f0), LightTone.ink),
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Track Utilisation · Indore',
                      style: TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: context.tone(AppTheme.primary.withAlpha(200), LightTone.teal),
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'v${AppVersion.display}',
                      style: TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: context.tone(const Color(0xFF6B7490), LightTone.faint),
                      ),
                    ),
                    const SizedBox(height: 48),
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.0,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          context.tone(AppTheme.primary.withAlpha(160), LightTone.teal),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
