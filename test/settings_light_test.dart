// Settings in the Android Admin app is light (the owner, 9 Dec 2026: "admin
// apk is very cluttered ... make it light the admin app"); the website stays
// dark. This lays the real page out with sample rows (SettingsReads, no
// Supabase) at a phone's size and checks:
//  - nothing throws or overflows, on any of the four tabs;
//  - Sign out is on the Account tab (the one that opens first), and is the
//    same action as the Security tab's;
//  - the header logo is the black one, untinted;
//  - no text or icon is the web's cyan or pure white, unless it sits on a
//    solid coloured fill, and every line of text reaches 4.5:1 against what
//    is actually behind it;
//  - under the dark theme the page is still the web's: white logo, and no
//    extra Sign out on Account.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tracklog/presentation/settings_screen/settings_screen.dart';
import 'package:tracklog/services/engineer_auth_service.dart';
import 'package:tracklog/services/invoice_service.dart';
import 'package:tracklog/theme/admin_tone.dart';
import 'package:tracklog/theme/app_theme.dart';

const _webLogo = 'assets/images/goodyear_sightline_logo.png';
const _cyan = Color(0xFF00F3FF);
const _phone = Size(390, 844);
const _tabs = ['Account', 'Notifications', 'Billing', 'Security'];

/// Roboto from the Flutter SDK under Space Grotesk's names, so text has
/// real widths. The test font draws every letter a full square wide, which
/// overflows rows that fit in the app.
Future<void> _loadFonts() async {
  var root = Platform.environment['FLUTTER_ROOT'];
  if (root == null || root.isEmpty) {
    // flutter_tester sits in <root>/bin/cache/artifacts/engine/<platform>/.
    root = File(Platform.resolvedExecutable)
        .parent.parent.parent.parent.parent.parent.path;
  }
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<ByteData> read(String f) async =>
      ByteData.sublistView(File('$dir/$f').readAsBytesSync());
  Future<void> load(String family, String file) async {
    final l = FontLoader(family)..addFont(read(file));
    await l.load();
  }

  await load('Roboto', 'roboto-regular.ttf');
  await load('SpaceGrotesk_300', 'roboto-light.ttf');
  await load('SpaceGrotesk_regular', 'roboto-regular.ttf');
  await load('SpaceGrotesk_500', 'roboto-medium.ttf');
  await load('SpaceGrotesk_600', 'roboto-medium.ttf');
  await load('SpaceGrotesk_700', 'roboto-bold.ttf');
}

/// A writer (not read-only), with invoices, a month with no invoice, and
/// an invoice that does not add up, so every kind of row is drawn.
SettingsReads _reads() => SettingsReads(
      profile: EngineerProfile(
        id: 'u1',
        engineerName: 'Asha Rao',
        engineerId: 'E-104',
        email: 'asha.rao@example.com',
        department: 'Tyre Testing',
        userRole: 'engineer',
        createdAt: DateTime(2026, 1, 5),
      ),
      invoices: [
        NatraxInvoice(
          id: 'i1',
          invoiceNumber: 'NX/26/1187',
          projectName: 'Mahindra EV PoC',
          invoiceDate: DateTime(2026, 11, 4),
          periodMonth: '2026-10',
          poNumber: '8242390552',
          amountExclGst: 412500,
          gstAmount: 74250,
          totalAmount: 486750,
          storagePath: 'invoices/i1.pdf',
        ),
        NatraxInvoice(
          id: 'i2',
          invoiceNumber: 'NX/26/1033',
          projectName: 'Mahindra EV PoC',
          invoiceDate: DateTime(2026, 10, 3),
          periodMonth: '2026-09',
          poNumber: '8242390561',
          amountExclGst: 98000,
          gstAmount: 17640,
          totalAmount: 116000,
        ),
      ],
      poRows: const [
        {'po_number': '8242390561', 'category': 'manpower'},
        {'po_number': '8242390552', 'category': 'track_booking'},
      ],
      sessionRows: const [
        {'started_at': '2026-11-12T09:00:00', 'project_name': ''},
        {'started_at': '2026-10-08T09:00:00', 'project_name': 'Mahindra EV PoC'},
        {'started_at': '2026-09-15T09:00:00', 'project_name': 'Mahindra EV PoC'},
      ],
      canWrite: true,
    );

Future<void> _pump(WidgetTester tester, ThemeData theme) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme,
    home: SettingsScreen(reads: _reads()),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  expect(find.byType(CircularProgressIndicator), findsNothing,
      reason: 'the page should be past its spinner');
}

/// The tab strip scrolls sideways on a phone, so bring the tab in first.
Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.dragUntilVisible(find.text(label),
      find.byType(SingleChildScrollView).first, const Offset(-120, 0));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

double _luminance(Color c) => c.computeLuminance();

double _contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// [top] painted over the opaque [base].
Color _over(Color top, Color base) => Color.alphaBlend(top, base);

/// The fills behind [e], innermost first, up to the first opaque one.
List<Color> _fillsBehind(Element e) {
  final fills = <Color>[];
  e.visitAncestorElements((a) {
    final w = a.widget;
    Color? c;
    if (w is ColoredBox) {
      c = w.color;
    } else if (w is DecoratedBox && w.decoration is BoxDecoration) {
      final d = w.decoration as BoxDecoration;
      // A gradient counts as its first (here, strongest) colour.
      c = d.color ?? d.gradient?.colors.first;
    } else if (w is Material && w.type != MaterialType.transparency) {
      c = w.color;
    }
    if (c != null && c.a > 0) fills.add(c);
    return c == null || c.a < 1;
  });
  return fills;
}

bool _isIconGlyph(Element e) {
  var depth = 0, icon = false;
  e.visitAncestorElements((a) {
    if (a.widget is Icon) icon = true;
    return !icon && ++depth < 8;
  });
  return icon;
}

/// What [_badInk] has looked at, so a scan that finds nothing can be told
/// apart from one that saw nothing.
final _checked = <String>{};

/// Every text and icon on the page that breaks the light rules.
List<String> _badInk(WidgetTester tester) {
  final bad = <String>[];
  for (final e in find.byType(RichText).evaluate()) {
    final rt = e.widget as RichText;
    final colours = <Color>[];
    void visit(InlineSpan s) {
      final c = s.style?.color;
      if (c != null) colours.add(c);
      if (s is TextSpan) s.children?.forEach(visit);
    }

    visit(rt.text);
    if (colours.isEmpty) continue;
    _checked.add(rt.text.toPlainText());

    final fills = _fillsBehind(e);
    final opaque = fills.isNotEmpty && fills.last.a >= 1;
    var behind = opaque ? fills.last : LightTone.page;
    for (final f in fills.reversed.skip(opaque ? 1 : 0)) {
      behind = _over(f, behind);
    }
    final solidColouredFill = opaque &&
        fills.last.toARGB32() != Colors.white.toARGB32() &&
        fills.last.toARGB32() != LightTone.page.toARGB32();
    final icon = _isIconGlyph(e);
    final what = icon ? 'icon' : '"${rt.text.toPlainText()}"';

    for (final c in colours) {
      final argb = c.toARGB32();
      if ((argb == _cyan.toARGB32() || argb == Colors.white.toARGB32()) &&
          !solidColouredFill) {
        bad.add('$what is ${argb.toRadixString(16)} on a light background');
      }
      final ratio = _contrast(_over(c, behind), behind);
      if (!icon && ratio < 4.5) {
        bad.add('$what is ${ratio.toStringAsFixed(2)}:1 '
            '(${argb.toRadixString(16)} on ${behind.toARGB32().toRadixString(16)})');
      }
    }
  }
  return bad;
}

/// The page's own (vertical) scroll position.
ScrollPosition _page(WidgetTester tester) => tester
    .state<ScrollableState>(find
        .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable))
        .first)
    .position;

/// Jumps to [offset] (clamped to the page), without a fling or a bounce.
Future<void> _scrollTo(WidgetTester tester, double offset) async {
  final p = _page(tester);
  p.jumpTo(offset.clamp(0.0, p.maxScrollExtent));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Checks the tab from top to bottom, a screen at a time, since a list
/// only builds what is near the screen.
Future<List<String>> _scanTab(WidgetTester tester) async {
  final bad = <String>{};
  for (var y = 0.0;; y += 300) {
    await _scrollTo(tester, y);
    expect(tester.takeException(), isNull);
    bad.addAll(_badInk(tester));
    if (y >= _page(tester).maxScrollExtent) break;
  }
  await _scrollTo(tester, 0);
  return bad.toList();
}

Finder _logo(String asset, {required bool tinted}) => find.byWidgetPredicate(
    (w) =>
        w is Image &&
        w.image is AssetImage &&
        (w.image as AssetImage).assetName == asset &&
        (tinted ? w.color != null : w.color == null));

GestureTapCallback? _onTapOf(WidgetTester tester, String text) => tester
    .widget<GestureDetector>(find
        .ancestor(of: find.text(text), matching: find.byType(GestureDetector))
        .first)
    .onTap;

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await _loadFonts();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('light: Sign out on Account, the black logo, no exceptions',
      (tester) async {
    await _pump(tester, adminLightTheme());
    expect(tester.takeException(), isNull);

    expect(_logo(LightTone.logo, tinted: false), findsOneWidget);
    expect(_logo(_webLogo, tinted: true), findsNothing);
    expect(find.byWidgetPredicate((w) => w is Image), findsOneWidget);

    // Account opens first; its Sign out is at the foot of the tab.
    await _scrollTo(tester, double.infinity);
    expect(find.text('Sign out').hitTestable(), findsOneWidget);
    final accountSignOut = _onTapOf(tester, 'Sign out');
    await _scrollTo(tester, 0);

    // Security keeps its own row, and it does the same thing.
    await _openTab(tester, 'Security');
    expect(find.text('Sign out'), findsNothing);
    await _scrollTo(tester, double.infinity);
    expect(find.text('Sign Out').hitTestable(), findsOneWidget);
    expect(_onTapOf(tester, 'Sign Out'), accountSignOut);
    expect(tester.takeException(), isNull);
  });

  testWidgets('light: no cyan or white ink, and text reaches 4.5:1, on every tab',
      (tester) async {
    await _pump(tester, adminLightTheme());
    // Rows each tab must have shown, so the scan saw the real content.
    const mustSee = {
      'Account': ['Asha Rao', 'Engineer', 'Update Password', 'Sign out'],
      'Notifications': ['Email Reports', 'Gate Alerts', 'Monthly'],
      'Billing': [
        'Invoice NX/26/1187',
        'No invoice uploaded',
        '⚠ excl + GST ≠ total',
        'Bay taken back on',
        'Download backup',
      ],
      'Security': ['Forgot Password', 'Set PIN', 'Sign Out'],
    };
    final bad = <String>[];
    for (final tab in _tabs) {
      if (tab != 'Account') await _openTab(tester, tab);
      expect(tester.takeException(), isNull, reason: tab);
      _checked.clear();
      bad.addAll((await _scanTab(tester)).map((b) => '$tab: $b'));
      expect(_checked, containsAll(mustSee[tab]!), reason: tab);
    }
    expect(bad, isEmpty);
  });

  testWidgets('light: the scan does catch cyan and white text', (tester) async {
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: adminLightTheme(),
      home: const Scaffold(
        body: Column(children: [
          Text('cyan', style: TextStyle(color: _cyan)),
          Text('white', style: TextStyle(color: Colors.white)),
          Text('faint', style: TextStyle(color: Color(0xFF9AA3BE))),
          ColoredBox(
            color: LightTone.teal,
            child: Text('on teal', style: TextStyle(color: Colors.white)),
          ),
        ]),
      ),
    ));
    final bad = _badInk(tester);
    expect(bad.where((b) => b.contains('"cyan"')), isNotEmpty);
    expect(bad.where((b) => b.contains('"white"')), isNotEmpty);
    expect(bad.where((b) => b.contains('"faint"')), isNotEmpty);
    expect(bad.where((b) => b.contains('"on teal"')), isEmpty);
  });

  testWidgets('dark: the web page keeps its white logo and one Sign out',
      (tester) async {
    await _pump(tester, AppTheme.darkTheme);
    expect(tester.takeException(), isNull);

    expect(_logo(_webLogo, tinted: true), findsOneWidget);
    expect(
        tester
            .widget<Image>(_logo(_webLogo, tinted: true))
            .color,
        Colors.white70);
    expect(_logo(LightTone.logo, tinted: false), findsNothing);

    // Nothing added to Account on the web, even at its very end.
    await _scrollTo(tester, double.infinity);
    expect(find.text('Update Password'), findsOneWidget);
    expect(find.text('Sign out'), findsNothing);
    expect(find.text('Sign Out'), findsNothing);

    await _scrollTo(tester, 0);
    await _openTab(tester, 'Security');
    await _scrollTo(tester, double.infinity);
    expect(find.text('Sign Out').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
