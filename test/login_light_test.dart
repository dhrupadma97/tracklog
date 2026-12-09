import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tracklog/presentation/login_screen/login_screen.dart';
import 'package:tracklog/presentation/splash_screen/splash_screen.dart';
import 'package:tracklog/theme/admin_tone.dart';
import 'package:tracklog/theme/app_theme.dart';

/// The sign-in and splash screens in the light Android Admin app (the owner,
/// 9 Dec 2026: "admin apk is very cluttered ... make it light the admin
/// app"), and the website's dark look kept as it was.
///
/// Every piece of text and every icon glyph is checked against what is
/// really behind it: the nearest filled box above it in the tree, with
/// see-through fills laid over the solid one below. Text straight on the
/// page sits on the washed-out wallpaper, so it is checked against the
/// darkest pixel the wash can give (the wash over black). Each must reach
/// 4.5:1, and none may be the web's cyan or pure white unless it sits on a
/// solid coloured fill.

const _cyan = Color(0xFF00F3FF);
const _white = Color(0xFFFFFFFF);

/// The wash both screens lay over the wallpaper on light (`_kLightWash`).
const _wash = Color(0xF2F4F6FA);

/// WCAG relative luminance.
double _lum(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

bool _same(Color a, Color b) => a.toARGB32() == b.toARGB32();

/// What is painted behind [e]: the colours it can sit on (two or more for a
/// gradient), and whether that is a solid coloured fill rather than the
/// page, a card or a white box.
({List<Color> behind, bool solidColour}) _behind(Element e) {
  final layers = <Color>[]; // nearest first, all see-through
  List<Color>? base;
  e.visitAncestorElements((a) {
    final w = a.widget;
    List<Color>? fill;
    if (w is DecoratedBox && w.decoration is BoxDecoration) {
      final d = w.decoration as BoxDecoration;
      if (d.gradient != null) {
        fill = d.gradient!.colors;
      } else if (d.color != null) {
        fill = [d.color!];
      }
    } else if (w is ColoredBox) {
      fill = [w.color];
    } else if (w is Material && w.type != MaterialType.transparency && w.color != null) {
      fill = [w.color!];
    }
    if (fill == null || fill.every((c) => c.a == 0)) return true;
    if (fill.length == 1 && fill.first.a < 1) {
      layers.add(fill.first);
      return true;
    }
    base = fill;
    return false;
  });
  var behind = base ?? [LightTone.page];
  // Straight on the page: the wallpaper under its wash, at its darkest.
  if (behind.length == 1 && _same(behind.first, LightTone.page)) {
    behind = [Color.alphaBlend(_wash, const Color(0xFF000000))];
  }
  for (final l in layers.reversed) {
    behind = [for (final b in behind) Color.alphaBlend(l, b)];
  }
  final plain = behind.every((c) =>
      _same(c, LightTone.card) || _same(c, LightTone.page) || _lum(c) > 0.75);
  return (behind: behind, solidColour: !plain);
}

/// Every text and icon on screen that fails, as readable lines.
List<String> _unreadable(WidgetTester tester) {
  final bad = <String>[];
  for (final e in find.byType(RichText).evaluate()) {
    final rt = e.widget as RichText;
    final where = _behind(e);
    final words = rt.text.toPlainText();
    rt.text.visitChildren((span) {
      final c = span.style?.color;
      if (c == null) return true;
      if ((_same(c, _cyan) || _same(c, _white)) && !where.solidColour) {
        bad.add('"$words" is ${_same(c, _cyan) ? 'cyan' : 'white'} on a light box');
      }
      for (final b in where.behind) {
        // See-through text is what it makes of the colour behind it.
        final r = contrast(Color.alphaBlend(c, b), b);
        if (r < 4.5) {
          bad.add('"$words" ${c.toARGB32().toRadixString(16)} on '
              '${b.toARGB32().toRadixString(16)}: ${r.toStringAsFixed(2)}:1');
        }
      }
      return true;
    });
  }
  // What is typed into a box.
  for (final e in find.byType(EditableText).evaluate()) {
    final c = (e.widget as EditableText).style.color!;
    if (contrast(c, LightTone.card) < 4.5) {
      bad.add('typed text ${c.toARGB32().toRadixString(16)} on white');
    }
  }
  return bad;
}

/// The SightLine logos drawn, by file, with any tint on them.
List<String> _logos(WidgetTester tester) => [
      for (final e in find.byType(Image).evaluate())
        if ((e.widget as Image).image case final AssetImage a
            when a.assetName.contains('sightline'))
          '${a.assetName}'
              '${(e.widget as Image).color != null ? ' tinted' : ''}'
              '${e.findAncestorWidgetOfExactType<ColorFiltered>() != null ? ' filtered' : ''}',
    ];

Future<void> _tap(WidgetTester tester, String text) async {
  final f = find.text(text).first;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f, warnIfMissed: false);
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

/// Pumps [screen] and collects every error report. The test font draws each
/// letter a full square, much wider than Space Grotesk, so a few rows
/// overflow here and not on a phone: those are kept apart, as pixels over,
/// and compared with the dark theme's.
Future<({List<String> errors, List<double> overflows})> _pump(
    WidgetTester tester, ThemeData theme, Widget screen,
    {Future<void> Function()? then}) async {
  final errors = <String>[];
  final overflows = <double>[];
  final over = RegExp(r'overflowed by ([\d.]+) pixels');
  final before = FlutterError.onError;
  FlutterError.onError = (d) {
    final s = d.exceptionAsString().split('\n').first;
    final m = over.firstMatch(s);
    m == null ? errors.add(s) : overflows.add(double.parse(m.group(1)!));
  };
  try {
    await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false, theme: theme, home: screen));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    if (then != null) await then();
    final e = tester.takeException();
    if (e != null) errors.add('$e');
  } finally {
    FlutterError.onError = before;
  }
  overflows.sort();
  return (errors: errors, overflows: overflows);
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  // The phone: fingerprint reader and a saved PIN, so every button shows.
  const locks = LoginDeviceLocks(fingerprint: true, pin: true);

  final states = <String, Future<void> Function(WidgetTester)?>{
    'sign in': null,
    'sign in, empty form sent': (t) => _tap(t, 'Sign In to TrackLog'),
    'new profile, empty form sent': (t) async {
      await _tap(t, 'Create Profile');
      await _tap(t, 'Create Profile & Sign In');
    },
    'reset password, no address': (t) async {
      await _tap(t, 'Forgot Password?');
      await _tap(t, 'Send Reset Link');
    },
  };

  for (final s in states.entries) {
    testWidgets('light sign-in reads at 390x844: ${s.key}', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final light = await _pump(tester, adminLightTheme(), const LoginScreen(deviceLocks: locks),
          then: s.value == null ? null : () => s.value!(tester));
      expect(light.errors, isEmpty);
      expect(_unreadable(tester), isEmpty);
      // Sign-up has neither (by design); every other state shows both.
      final signUp = s.key.startsWith('new profile');
      expect(find.text('Unlock with PIN'), signUp ? findsNothing : findsOneWidget);
      expect(find.text('Sign In with Fingerprint'), signUp ? findsNothing : findsOneWidget);
      if (signUp) expect(find.text('Please enter your full name'), findsOneWidget);
      if (s.key.contains('sign in, empty')) {
        expect(find.text('Please enter your email'), findsOneWidget);
      }
      if (s.key.startsWith('reset')) {
        expect(find.text('Please enter a valid email address.'), findsOneWidget);
      }
      // The black logo, untinted, and no glows or dark overlay.
      expect(_logos(tester), [LightTone.logo]);
      expect(find.byWidgetPredicate((w) => w is ColoredBox && _same(w.color, _wash)),
          findsOneWidget);
      expect(find.byType(ShaderMask), findsNothing);

      await tester.pumpWidget(const SizedBox());
      final dark = await _pump(tester, AppTheme.darkTheme, const LoginScreen(deviceLocks: locks),
          then: s.value == null ? null : () => s.value!(tester));
      expect(dark.errors, isEmpty);
      // The light theme adds no overflow and makes none worse. (The dark
      // theme's button text has 0.3 letter spacing, so the fingerprint
      // button overflows a little more there, in the test font only.)
      expect(light.overflows.length, dark.overflows.length);
      for (var i = 0; i < light.overflows.length; i++) {
        expect(light.overflows[i], lessThanOrEqualTo(dark.overflows[i]));
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('dark sign-in keeps the website look', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final r = await _pump(tester, AppTheme.darkTheme, const LoginScreen(deviceLocks: locks));
    expect(r.errors, isEmpty);

    Color textColour(String s) =>
        (tester.widget<RichText>(find.descendant(of: find.text(s), matching: find.byType(RichText)))
                .text
                .style!
                .color)!;
    expect(textColour('Engineer Sign In'), _white);
    expect(textColour('Forgot Password?'), _cyan);
    expect(textColour('Sign In with Fingerprint'), _cyan);
    expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        const Color(0xFF050811));
    // The dark glass card, the gradient title and the three glows.
    expect(
        find.byWidgetPredicate((w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color?.toARGB32() ==
                const Color(0xFF0A1025).withAlpha(230).toARGB32()),
        findsOneWidget);
    expect(find.byType(ShaderMask), findsNWidgets(4)); // "Log" and three figures
    expect(find.byWidgetPredicate((w) => w is ColoredBox && _same(w.color, _wash)), findsNothing);
    expect(_logos(tester), [LightTone.logo]); // the same black logo on its white pill
    // The checker is not blind: the website's faint footer (white at 16-24%)
    // is well under 4.5:1, and it says so.
    expect(_unreadable(tester).where((s) => s.contains('Proving Ground"')), isNotEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final dark in const [false, true]) {
    testWidgets('splash at 390x844, ${dark ? 'dark' : 'light'}', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var left = 0;
      final r = await _pump(tester, dark ? AppTheme.darkTheme : adminLightTheme(),
          SplashScreen(onTimeUp: () => left++));
      expect(r.errors, isEmpty);
      expect(r.overflows, isEmpty);
      expect(_logos(tester), [LightTone.logo]);
      Color textColour(String s) => (tester
              .widget<RichText>(find.descendant(of: find.text(s), matching: find.byType(RichText)))
              .text
              .style!
              .color)!;
      if (dark) {
        expect(textColour('NATRAX TrackLog'), const Color(0xFFdfe2f0));
        expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
            const Color(0xFF0A0F1E));
      } else {
        expect(_unreadable(tester), isEmpty);
        expect(textColour('NATRAX TrackLog'), LightTone.ink);
      }
      await tester.pump(const Duration(seconds: 3));
      expect(left, 1);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
