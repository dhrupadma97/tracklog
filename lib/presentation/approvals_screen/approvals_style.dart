import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// The Approvals screens' colours, by the theme's brightness.
///
/// Dark is the main app's dark look (as Reconcile and the Muster use it) and
/// is exactly what the website has always shown. Light is for the TrackLog
/// Admin app (9 Dec 2026): every text colour reaches 4.5:1 on white and on
/// its own tinted chip, so the bright cyan is never used for text there.
@immutable
class ApColors {
  final Color bg;
  final Color surface;
  final Color line;
  final Color text;
  final Color muted;
  final Color teal;
  final Color amber;
  final Color red;
  final Color green;

  /// Text and icons on a filled teal or red button.
  final Color onAccent;

  const ApColors._({
    required this.bg,
    required this.surface,
    required this.line,
    required this.text,
    required this.muted,
    required this.teal,
    required this.amber,
    required this.red,
    required this.green,
    required this.onAccent,
  });

  static const dark = ApColors._(
    bg: AppTheme.backgroundDark,
    surface: Color(0xFF0D1520),
    line: Color(0xFF1E293B),
    text: Color(0xFFDFE2F0),
    muted: Color(0xFF94A0BC),
    teal: AppTheme.primary,
    amber: Color(0xFFFFB547),
    red: Color(0xFFFF6B6B),
    green: Color(0xFF22C55E),
    onAccent: Colors.black,
  );

  static const light = ApColors._(
    bg: AppTheme.backgroundLight,
    surface: Colors.white,
    line: Color(0xFFD5DBE5),
    text: Color(0xFF1A1A2E),
    muted: Color(0xFF4B5563),
    teal: Color(0xFF006B73),
    amber: Color(0xFF8A5300),
    red: Color(0xFFB3261E),
    green: Color(0xFF176B30),
    onAccent: Colors.white,
  );

  static ApColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

/// In light, the theme's own primary is the bright cyan, which Material uses
/// for text buttons, ticks, spinners and the text cursor. This swaps it for
/// the readable teal under [child] (dialogs opened from there included). In
/// dark it changes nothing.
Widget apTheme(BuildContext context, Widget child) {
  final theme = Theme.of(context);
  if (theme.brightness == Brightness.dark) return child;
  const c = ApColors.light;
  return Theme(
    data: theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(primary: c.teal, onPrimary: c.onAccent),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.teal,
        selectionColor: c.teal.withAlpha(60),
        selectionHandleColor: c.teal,
      ),
    ),
    child: child,
  );
}

BoxDecoration apCard(ApColors c) => BoxDecoration(
      color: c.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: c.line),
      // A soft lift on the light Admin app only; the website (dark) is unchanged.
      boxShadow: identical(c, ApColors.light)
          ? const [BoxShadow(color: Color(0x140A1025), blurRadius: 12, offset: Offset(0, 3))]
          : null,
    );

/// A round badge with the person's first letter, in [colour].
Widget apAvatar(String name, Color colour, {double size = 40}) {
  final t = name.trim();
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: colour.withAlpha(36), shape: BoxShape.circle),
    child: Text(t.isEmpty ? '?' : t.characters.first.toUpperCase(),
        style: TextStyle(color: colour, fontSize: size * 0.42, fontWeight: FontWeight.w800)),
  );
}

/// A small icon, then [text]: one fact on a card.
Widget apInfoLine(ApColors c, IconData icon, String text, {Key? key, Color? colour, bool strong = false}) =>
    Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: colour ?? c.muted)),
        const SizedBox(width: 7),
        Expanded(
          child: Text(text,
              key: key,
              style: TextStyle(
                  color: colour ?? (strong ? c.text : c.muted),
                  fontSize: 12.5,
                  height: 1.3,
                  fontWeight: strong ? FontWeight.w600 : FontWeight.w400)),
        ),
      ]),
    );

Widget apLabel(ApColors c, String text) => Text(text,
    style: TextStyle(color: c.teal, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.4));

Widget apChip(String text, Color colour, {Key? key}) => Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colour.withAlpha(30),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colour.withAlpha(140)),
      ),
      child: Text(text, style: TextStyle(color: colour, fontSize: 12, fontWeight: FontWeight.w700)),
    );

Widget apNotice(String text, Color colour, IconData icon, {Key? key}) => Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colour.withAlpha(24),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colour.withAlpha(120)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: colour),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: colour, fontSize: 13, height: 1.3))),
      ]),
    );

InputDecoration apInput(ApColors c, String label) => InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: c.muted),
      filled: true,
      fillColor: c.bg,
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: c.line)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: c.teal)),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    );

/// A 44-high button: filled teal/red for the main choice, outlined for the
/// other. Shows a small spinner while [busy].
Widget apButton(ApColors c, String label, Color colour, VoidCallback onTap, Key key,
    {bool filled = false, bool busy = false}) {
  final child = busy
      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
      : Text(label);
  return filled
      ? FilledButton(
          key: key,
          onPressed: busy ? null : onTap,
          style: FilledButton.styleFrom(
              backgroundColor: colour, foregroundColor: c.onAccent, minimumSize: const Size(48, 44)),
          child: child,
        )
      : OutlinedButton(
          key: key,
          onPressed: busy ? null : onTap,
          style: OutlinedButton.styleFrom(
              foregroundColor: colour, side: BorderSide(color: colour), minimumSize: const Size(48, 44)),
          child: child,
        );
}
