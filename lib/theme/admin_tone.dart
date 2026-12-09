import 'package:flutter/material.dart';

import 'app_theme.dart';

/// The Android Admin app is light; the website stays dark (the owner, 9 Dec
/// 2026: "admin apk is very cluttered ... make it light the admin app").
/// main.dart gives the app [adminLightTheme] off the web and the dark theme
/// on it, and a screen asks [ToneContext.isLight] which one it is in.
///
/// [ToneContext.tone] hands back the dark colour a screen used before,
/// unchanged, whenever the theme is dark, so the website draws exactly what
/// it did. The light colours are TrackLog Field's (field_scope.dart,
/// FieldColors), so the two Android apps match. Every text colour here is
/// at least 4.5:1 on [page] and on [card]: the web's cyan would be 1.4:1 on
/// white, so on light it is only ever a fill, and accent text, icons and
/// edges use [teal].
class LightTone {
  LightTone._();

  static const page = AppTheme.backgroundLight; // F4F6FA
  static const card = AppTheme.surfaceLight; // white
  static const ink = Color(0xFF1A1A2E); // 15.8:1 on page
  static const inkSoft = Color(0xFF4A5068); // 7.4:1
  static const faint = Color(0xFF5F6680); // 5.3:1, small labels
  static const line = Color(0x290A1025); // thin card edge
  static const lineStrong = Color(0xFF6B7280); // input edges
  static const teal = Color(0xFF006A72); // 5.9:1, accent text
  static const tealSoft = Color(0xFFDDFAFD); // a chosen tile
  static const cyan = AppTheme.primary; // fills only, with [onCyan] on it
  static const onCyan = Color(0xFF001A10); // 13.2:1 on cyan
  static const amber = Color(0xFF8A5A00); // 5.5:1
  static const amberSoft = Color(0xFFFFF1D6);
  static const red = Color(0xFFC4213F); // 5.3:1
  static const redSoft = Color(0xFFFDE8EC);
  static const green = Color(0xFF00794A); // 5.1:1
  static const greenSoft = Color(0xFFDDF6EA);
  static const blue = Color(0xFF1F5FBF); // 5.6:1
  static const violet = Color(0xFF6B2BD9); // 6.5:1

  /// The SightLine logo that reads on white (the white one is for the dark
  /// web header).
  static const logo = 'assets/images/goodyear-sightline-logo-single-black-1779279917234.png';
}

/// [c] darkened, keeping its hue, until it reads at 4.5:1 or better on
/// white and on [LightTone.page]: a programme's own colour (the Harrier's
/// blue, the ICE's violet) used as text on the light app. Already dark
/// enough, it is returned as it is.
Color readableOnLight(Color c) {
  // 4.5:1 against F4F6FA (luminance about 0.92) needs luminance <= 0.165.
  var hsl = HSLColor.fromColor(c.withAlpha(255));
  var out = hsl.toColor();
  while (out.computeLuminance() > 0.165 && hsl.lightness > 0) {
    hsl = hsl.withLightness((hsl.lightness - 0.02).clamp(0.0, 1.0));
    out = hsl.toColor();
  }
  return out.withAlpha((c.a * 255).round());
}

extension ToneContext on BuildContext {
  /// True in the Android Admin app's light theme.
  bool get isLight => Theme.of(this).brightness == Brightness.light;

  /// [dark] on the website (the colour used before), [light] in the app.
  Color tone(Color dark, Color light) => isLight ? light : dark;
}

/// The Admin app's theme on Android: the web's light theme
/// (`AppTheme.lightTheme`: Space Grotesk, the page and card colours) with
/// the colours that fail contrast swapped. Its cyan primary would put
/// 1.4:1 text on white, so primary is [LightTone.teal]. `AppTheme.lightTheme`
/// itself is left alone: TrackLog Field builds on it.
ThemeData adminLightTheme() {
  final base = AppTheme.lightTheme;
  final scheme = base.colorScheme.copyWith(
    primary: LightTone.teal,
    onPrimary: Colors.white,
    primaryContainer: LightTone.tealSoft,
    onPrimaryContainer: LightTone.ink,
    secondary: LightTone.teal,
    onSecondary: Colors.white,
    secondaryContainer: LightTone.tealSoft,
    onSecondaryContainer: LightTone.ink,
    tertiary: LightTone.amber,
    onTertiary: Colors.white,
    surface: LightTone.card,
    onSurface: LightTone.ink,
    onSurfaceVariant: LightTone.inkSoft,
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: LightTone.card,
    surfaceContainerLow: LightTone.card,
    surfaceContainer: LightTone.card,
    surfaceContainerHigh: LightTone.card,
    surfaceContainerHighest: const Color(0xFFE9ECF2),
    error: LightTone.red,
    onError: Colors.white,
    outline: LightTone.lineStrong,
    outlineVariant: LightTone.line,
    inverseSurface: LightTone.ink,
    onInverseSurface: Colors.white,
  );
  final text = base.textTheme.apply(bodyColor: LightTone.ink, displayColor: LightTone.ink);
  final edge = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: LightTone.lineStrong),
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: LightTone.page,
    canvasColor: LightTone.page,
    textTheme: text,
    iconTheme: const IconThemeData(color: LightTone.inkSoft),
    dividerTheme: const DividerThemeData(color: LightTone.line, thickness: 1, space: 0),
    appBarTheme: AppBarThemeData(
      backgroundColor: LightTone.card,
      foregroundColor: LightTone.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: text.titleLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
    ),
    cardTheme: CardThemeData(
      color: LightTone.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: LightTone.line),
      ),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: LightTone.card,
      border: edge,
      enabledBorder: edge,
      focusedBorder: edge.copyWith(
          borderSide: const BorderSide(color: LightTone.teal, width: 1.5)),
      labelStyle: const TextStyle(color: LightTone.inkSoft, fontSize: 13),
      hintStyle: const TextStyle(color: LightTone.faint, fontSize: 13),
    ),
    dialogTheme: const DialogThemeData(backgroundColor: LightTone.card),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: LightTone.card),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: LightTone.ink,
      contentTextStyle: TextStyle(color: Colors.white),
    ),
  );
}
