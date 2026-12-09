import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'field_backend.dart';
import 'field_strings.dart';

/// Hands the backend and the chosen language to every screen. Sits above
/// the MaterialApp, so dialogs and sheets see it too.
class FieldScope extends InheritedNotifier<FieldLangController> {
  final FieldBackend backend;

  /// "Now" for the date bar; a test pins it.
  final DateTime Function() clock;

  const FieldScope({
    super.key,
    required FieldLangController lang,
    required this.backend,
    required this.clock,
    required super.child,
  }) : super(notifier: lang);

  static FieldScope of(BuildContext context) {
    final s = context.dependOnInheritedWidgetOfExactType<FieldScope>();
    assert(s != null, 'FieldScope missing above this widget');
    return s!;
  }

  FieldLangController get lang => notifier!;
}

extension FieldContext on BuildContext {
  FieldStrings get fs => FieldStrings(FieldScope.of(this).lang.value);
  FieldBackend get fieldBackend => FieldScope.of(this).backend;
  DateTime get fieldNow => FieldScope.of(this).clock();
}

/// The website's light look (`AppTheme.lightTheme`, lib/theme/app_theme.dart),
/// so TrackLog Field matches the web and the Admin app (the owner, 9 Dec
/// 2026: "theme is not related to the webapp"). Light reads best in the sun.
///
/// The names are the roles the screens already use, so every screen
/// follows: [teal] is the web's cyan, used only as a fill with dark text on
/// it ([onTeal], 13.2:1); cyan text on white would be 1.4:1, so accent text,
/// icons and edges use [tealDark] (6.4:1 on white). Each *Soft is a pale
/// tint behind a message in that colour. Every text pair here is at least
/// 4.5:1 (green on its tint, the lowest, 4.8:1).
class FieldColors {
  static const teal = AppTheme.primary; // web cyan 0xFF00F3FF: fills only
  static const onTeal = Color(0xFF001A10); // text and icons on cyan
  static const tealDark = Color(0xFF006A72); // accent text, icons, edges
  static const tealSoft = Color(0xFFDDFAFD); // a chosen tile
  static const ink = Color(0xFF1A1A2E); // the web's light-theme text
  static const inkSoft = Color(0xFF4A5068);
  static const line = Color(0xFF6B7280); // input edges, empty tick boxes
  static const border = Color(0x290A1025); // the web's thin card edge
  static const page = AppTheme.backgroundLight; // 0xFFF4F6FA
  static const card = AppTheme.surfaceLight; // white
  // The web's warning / error / success / info hues, darkened to read on
  // white.
  static const amber = Color(0xFF8A5A00);
  static const amberSoft = Color(0xFFFFF1D6);
  static const red = Color(0xFFC4213F);
  static const redSoft = Color(0xFFFDE8EC);
  static const green = Color(0xFF00794A);
  static const greenSoft = Color(0xFFDDF6EA);
  static const grey = Color(0xFF4F575B);
  static const greySoft = Color(0xFFE9ECF2);
  static const blue = Color(0xFF1F5FBF);
  static const blueSoft = Color(0xFFE3EEF9);
}

/// The app's theme: the website's light theme, with bigger text and
/// buttons for use outdoors.
///
/// Built on `AppTheme.lightTheme`, so the font (Space Grotesk) and the cyan
/// are the web's. Space Grotesk has no Devanagari: Hindi letters come from
/// Android's own font. The font is downloaded the first time there is
/// signal; until then Android's font shows. Only the colours that fail
/// contrast are changed: the web's white text on cyan becomes dark.
ThemeData fieldTheme() {
  final base = AppTheme.lightTheme;
  final scheme = base.colorScheme.copyWith(
    primary: FieldColors.teal,
    onPrimary: FieldColors.onTeal,
    primaryContainer: FieldColors.tealSoft,
    onPrimaryContainer: FieldColors.ink,
    secondary: FieldColors.tealDark,
    onSecondary: Colors.white,
    secondaryContainer: FieldColors.tealSoft,
    onSecondaryContainer: FieldColors.ink,
    surface: FieldColors.card,
    onSurface: FieldColors.ink,
    onSurfaceVariant: FieldColors.inkSoft,
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: FieldColors.card,
    surfaceContainerLow: FieldColors.card,
    surfaceContainer: FieldColors.card,
    surfaceContainerHigh: FieldColors.card,
    surfaceContainerHighest: FieldColors.greySoft,
    error: FieldColors.red,
    onError: Colors.white,
    outline: FieldColors.line,
    outlineVariant: FieldColors.border,
    inverseSurface: FieldColors.ink,
    onInverseSurface: Colors.white,
  );
  final text = base.textTheme.apply(bodyColor: FieldColors.ink, displayColor: FieldColors.ink);
  const edge = BorderSide(color: FieldColors.border);
  TextStyle label(double size) => text.labelLarge!.copyWith(fontSize: size, fontWeight: FontWeight.w700);
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: FieldColors.page,
    textTheme: text.copyWith(
      titleLarge: text.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w700),
      titleMedium: text.titleMedium?.copyWith(fontSize: 19, fontWeight: FontWeight.w700),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: 18),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 17),
      bodySmall: text.bodySmall?.copyWith(fontSize: 15, color: FieldColors.inkSoft),
      labelLarge: label(18),
    ),
    // White, with the web's cyan as a line under it.
    appBarTheme: AppBarTheme(
      backgroundColor: FieldColors.card,
      foregroundColor: FieldColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: const Border(bottom: BorderSide(color: FieldColors.teal, width: 2)),
      titleTextStyle: text.titleLarge!.copyWith(fontSize: 21, fontWeight: FontWeight.w700, color: FieldColors.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: FieldColors.teal,
        foregroundColor: FieldColors.onTeal,
        minimumSize: const Size(64, 56),
        textStyle: label(19),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 52),
        foregroundColor: FieldColors.tealDark,
        side: const BorderSide(color: FieldColors.tealDark, width: 2),
        textStyle: label(18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: FieldColors.tealDark,
        textStyle: label(17),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: FieldColors.card,
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      labelStyle: TextStyle(fontSize: 18, color: FieldColors.inkSoft),
      floatingLabelStyle: TextStyle(color: FieldColors.tealDark),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: FieldColors.line, width: 1.5)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: FieldColors.line, width: 1.5)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: FieldColors.tealDark, width: 2.5)),
      errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: FieldColors.red, width: 2)),
      focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: FieldColors.red, width: 2.5)),
      errorStyle: TextStyle(fontSize: 15, color: FieldColors.red),
    ),
    // The web's cards: a thin edge and rounded corners, no shadow.
    cardTheme: const CardThemeData(
      color: FieldColors.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(14)), side: edge),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: FieldColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(20)), side: edge),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: FieldColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: FieldColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)), side: edge),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: FieldColors.card,
      surfaceTintColor: Colors.transparent,
      indicatorColor: FieldColors.tealSoft,
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? FieldColors.tealDark : FieldColors.inkSoft)),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => label(15).copyWith(
          color: s.contains(WidgetState.selected) ? FieldColors.tealDark : FieldColors.inkSoft)),
    ),
    dividerTheme: const DividerThemeData(color: FieldColors.border, thickness: 1),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: FieldColors.tealDark),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: FieldColors.ink,
      actionTextColor: FieldColors.teal,
      contentTextStyle: text.bodyLarge!.copyWith(fontSize: 17, color: Colors.white),
    ),
  );
}
