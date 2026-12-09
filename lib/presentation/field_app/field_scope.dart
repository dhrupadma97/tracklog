import 'package:flutter/material.dart';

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

/// Light, high-contrast colours: the phone is used outdoors in the sun.
class FieldColors {
  static const teal = Color(0xFF00695C);
  static const tealDark = Color(0xFF004D40);
  static const tealSoft = Color(0xFFE0F2F1);
  static const ink = Color(0xFF111417);
  static const inkSoft = Color(0xFF3C4448);
  static const line = Color(0xFF8A9599);
  static const page = Color(0xFFF3F6F6);
  static const card = Colors.white;
  static const amber = Color(0xFF7A4B00);
  static const amberSoft = Color(0xFFFFF0CC);
  static const red = Color(0xFFB3261E);
  static const redSoft = Color(0xFFFDE7E5);
  static const green = Color(0xFF1B6B33);
  static const greenSoft = Color(0xFFE3F4E7);
  static const grey = Color(0xFF4F575B);
  static const greySoft = Color(0xFFE9ECEE);
  static const blue = Color(0xFF0B4F8A);
  static const blueSoft = Color(0xFFE3EEF9);
}

/// The app's theme. No font family is set, so Android uses Roboto with its
/// own Devanagari fallback; a Latin-only web font would break the Hindi.
ThemeData fieldTheme() {
  const scheme = ColorScheme.light(
    primary: FieldColors.teal,
    onPrimary: Colors.white,
    primaryContainer: FieldColors.tealSoft,
    onPrimaryContainer: FieldColors.tealDark,
    secondary: FieldColors.tealDark,
    onSecondary: Colors.white,
    surface: FieldColors.card,
    onSurface: FieldColors.ink,
    error: FieldColors.red,
    onError: Colors.white,
    outline: FieldColors.line,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: Brightness.light);
  final text = base.textTheme.apply(bodyColor: FieldColors.ink, displayColor: FieldColors.ink);
  return base.copyWith(
    scaffoldBackgroundColor: FieldColors.page,
    textTheme: text.copyWith(
      titleLarge: text.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w700),
      titleMedium: text.titleMedium?.copyWith(fontSize: 19, fontWeight: FontWeight.w700),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: 18),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 17),
      bodySmall: text.bodySmall?.copyWith(fontSize: 15, color: FieldColors.inkSoft),
      labelLarge: text.labelLarge?.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: FieldColors.teal,
      foregroundColor: Colors.white,
      elevation: 0,
      titleTextStyle: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: Colors.white),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 52),
        foregroundColor: FieldColors.tealDark,
        side: const BorderSide(color: FieldColors.teal, width: 2),
        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: FieldColors.tealDark,
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      labelStyle: TextStyle(fontSize: 18, color: FieldColors.inkSoft),
      border: OutlineInputBorder(borderSide: BorderSide(color: FieldColors.line, width: 1.5)),
      enabledBorder:
          OutlineInputBorder(borderSide: BorderSide(color: FieldColors.line, width: 1.5)),
      focusedBorder:
          OutlineInputBorder(borderSide: BorderSide(color: FieldColors.teal, width: 2.5)),
    ),
    cardTheme: const CardThemeData(
      color: FieldColors.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
        side: BorderSide(color: Color(0xFFCBD3D6)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      contentTextStyle: TextStyle(fontSize: 17, color: Colors.white),
    ),
  );
}
