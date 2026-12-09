// The muster's colours, one per kind, shared by the screen and its panels so
// a workshop day is the same amber in the calendar, the strip and the forms.
//
// By the theme's brightness (9 Dec 2026): dark is exactly what the website
// has always shown; light is for the TrackLog Admin app, where the bright
// cyan and amber are too pale to read on white, so each kind gets a deeper
// shade that reaches 4.5:1 as text.

import '../../core/app_export.dart';
import '../../services/muster_service.dart';
import '../session_history_screen/dashboard_panels.dart' show glassPanel;

@immutable
class MusterColours {
  final bool isDark;
  final Color teal;
  final Color amber;
  final Color red;
  final Color green;
  final Color muted;
  final Color dead;
  final Color other;

  /// Cards, sheets and dialogs.
  final Color panel;

  /// The page behind them, and input fields.
  final Color field;

  /// Borders (used with alpha).
  final Color edge;

  /// Text: headings and values, then softer, then faint.
  final Color text;
  final Color textSoft;
  final Color textFaint;
  final Color textDim;

  /// The empty part of a progress bar.
  final Color track;

  /// Snackbar fills for "done" and "failed" (white text on both).
  final Color okFill;
  final Color errorFill;
  final Color errorIcon;

  /// Text and ticks on a filled teal button or checkbox.
  final Color onTeal;

  /// The calendar's hover tip.
  final Color tip;

  const MusterColours._({
    required this.isDark,
    required this.teal,
    required this.amber,
    required this.red,
    required this.green,
    required this.muted,
    required this.dead,
    required this.other,
    required this.panel,
    required this.field,
    required this.edge,
    required this.text,
    required this.textSoft,
    required this.textFaint,
    required this.textDim,
    required this.track,
    required this.okFill,
    required this.errorFill,
    required this.errorIcon,
    required this.tip,
    required this.onTeal,
  });

  static const dark = MusterColours._(
    isDark: true,
    teal: AppTheme.primary,
    amber: Color(0xFFFFB547),
    red: Color(0xFFFF6B6B),
    green: Color(0xFF4CAF50),
    muted: Color(0xFF6B7490),
    dead: Color(0xFFB794F6),
    other: Color(0xFF4D9FFF),
    panel: Color(0xFF0A1025),
    field: Color(0xFF050811),
    edge: Color(0xFF849495),
    text: Colors.white,
    textSoft: Colors.white70,
    textFaint: Colors.white54,
    textDim: Colors.white60,
    track: Color(0xFF1E293B),
    okFill: AppTheme.success,
    errorFill: AppTheme.error,
    errorIcon: Colors.redAccent,
    tip: Color(0xFF111A33),
    onTeal: Colors.black,
  );

  static const light = MusterColours._(
    isDark: false,
    teal: Color(0xFF006B73),
    amber: Color(0xFF8A5300),
    red: Color(0xFFB3261E),
    green: Color(0xFF176B30),
    muted: Color(0xFF4B5563),
    dead: Color(0xFF6A3DBF),
    other: Color(0xFF1D5FBF),
    panel: Colors.white,
    field: AppTheme.backgroundLight,
    edge: Color(0xFF64748B),
    text: Color(0xFF1A1A2E),
    textSoft: Color(0xFF3D4557),
    textFaint: Color(0xFF5A6478),
    textDim: Color(0xFF5A6478),
    track: Color(0xFFE2E8F0),
    okFill: Color(0xFF176B30),
    errorFill: Color(0xFFB3261E),
    errorIcon: Color(0xFFB3261E),
    tip: Color(0xFF1A1A2E),
    onTeal: Colors.white,
  );

  static MusterColours of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  Color kind(MusterKind kind) => switch (kind) {
        MusterKind.manpower => teal,
        MusterKind.workshop => amber,
        MusterKind.deadweight => dead,
        MusterKind.other => other,
      };

  /// The dashboard's glass panel in dark (unchanged); a plain white card in
  /// light, where the dark glass would be a black slab.
  BoxDecoration glass({Color? edge}) => isDark
      ? glassPanel(edge: edge)
      : BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: edge ?? const Color(0xFFD5DBE5)),
          boxShadow: [BoxShadow(color: Colors.black.withAlpha(14), blurRadius: 16)],
        );
}

/// In light, the theme's own primary is the bright cyan, which Material uses
/// for text buttons, ticks, switches, spinners and the text cursor. This
/// swaps it for the readable teal under [child] (sheets and dialogs opened
/// from there included). In dark it changes nothing.
Widget musterTheme(BuildContext context, Widget child) {
  final theme = Theme.of(context);
  if (theme.brightness == Brightness.dark) return child;
  const c = MusterColours.light;
  return Theme(
    data: theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(primary: c.teal, onPrimary: Colors.white),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.teal,
        selectionColor: c.teal.withAlpha(60),
        selectionHandleColor: c.teal,
      ),
    ),
    child: child,
  );
}

IconData musterKindIcon(MusterKind kind) => switch (kind) {
      MusterKind.manpower => Icons.groups,
      MusterKind.workshop => Icons.home_repair_service,
      MusterKind.deadweight => Icons.fitness_center,
      MusterKind.other => Icons.playlist_add_check,
    };
