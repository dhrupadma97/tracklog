import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tracklog/routes/app_routes.dart';
import 'package:tracklog/services/field_submission_service.dart';
import 'package:tracklog/theme/admin_tone.dart';
import 'package:tracklog/theme/app_theme.dart';
import 'package:tracklog/widgets/app_navigation.dart';

/// The bottom bar under 900 px (9 Dec 2026, the owner).
///
/// The Android Admin app: Projects, Approvals and Items (writers only),
/// Muster and Settings, nothing else (Items added 10 Dec 2026), on the light
/// theme ("admin apk is very cluttered
/// ... I dont want all options").
///
/// The website in a narrow window: Projects, Approvals (writers only),
/// Muster, Analyser and More, with every other tab under More, on the dark
/// theme, as before. The old bar put every tab in one row - about sixteen
/// for a writer - which nobody could tap on a phone.
///
/// The shell here has the app's seventeen branches in the app's order
/// (app_routes.dart), each a plain page naming its path, so a tap can be
/// checked by the page it lands on. There is no database in a test, so the
/// role is handed in, and kIsWeb is always false in a test, so the website
/// is asked for with `web: true`.
const _branchPaths = [
  AppRoutes.activeSession, // 0
  AppRoutes.sessionHistory, // 1 Tracks (web)
  AppRoutes.gateManagement, // 2
  AppRoutes.manualEntry, // 3
  AppRoutes.monthlyInvoices, // 4 Analyser
  AppRoutes.settings, // 5
  AppRoutes.admin, // 6
  AppRoutes.projectUpdates, // 7
  AppRoutes.tyreTrends, // 8
  AppRoutes.instrumentation, // 9
  AppRoutes.projectSelection, // 10 Projects
  AppRoutes.testCases, // 11
  AppRoutes.poTracker, // 12
  AppRoutes.muster, // 13
  AppRoutes.dailyLog, // 14 History
  AppRoutes.reconcile, // 15
  AppRoutes.approvals, // 16
  AppRoutes.itemRegister, // 17 Items
];

GoRouter _router(NavRole role, {required bool web}) => GoRouter(
      initialLocation: AppRoutes.projectSelection,
      routes: [
        StatefulShellRoute.indexedStack(
          // As AppScaffold lays out a phone.
          builder: (context, state, shell) => Scaffold(
            extendBody: true,
            body: shell,
            bottomNavigationBar: AppNavigation(
              navigationShell: shell,
              loadRole: () async => role,
              web: web,
            ),
          ),
          branches: [
            for (final path in _branchPaths)
              StatefulShellBranch(routes: [
                GoRoute(
                  path: path,
                  builder: (_, __) => Center(child: Text('page $path')),
                ),
              ]),
          ],
        ),
      ],
    );

Finder _bar(String label) => find.byKey(ValueKey('nav-bar-$label'));
Finder _more(String label) => find.byKey(ValueKey('nav-more-$label'));

Finder _keysStarting(String prefix) => find.byWidgetPredicate((w) =>
    w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith(prefix));

/// The labels behind [prefix] keys, in the order they sit on screen.
List<String> _labelsInOrder(WidgetTester tester, String prefix, {required bool byX}) {
  final found = _keysStarting(prefix).evaluate().toList();
  final pos = <String, double>{
    for (final e in found)
      (e.widget.key! as ValueKey<String>).value.substring(prefix.length): byX
          ? tester.getCenter(find.byWidget(e.widget)).dx
          : tester.getCenter(find.byWidget(e.widget)).dy,
  };
  return pos.keys.toList()..sort((a, b) => pos[a]!.compareTo(pos[b]!));
}

/// The Android app (light) unless [web] (dark), as main.dart sets them.
Future<void> _open(WidgetTester tester, Size size, NavRole role, {bool web = false}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp.router(
    theme: web ? AppTheme.darkTheme : adminLightTheme(),
    routerConfig: _router(role, web: web),
  ));
  // The role arrives a moment after the first frame.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// A bar label's colour.
Color? _ink(WidgetTester tester, String label) => tester
    .widget<AnimatedDefaultTextStyle>(find
        .ancestor(of: find.text(label), matching: find.byType(AnimatedDefaultTextStyle))
        .first)
    .style
    .color;

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  tearDown(() => FieldSubmissionService.instance.pendingCount.value = 0);

  const writer = (isManager: true, canWrite: true);
  const reader = (isManager: false, canWrite: false);

  for (final size in const [Size(360, 780), Size(390, 844), Size(412, 915)]) {
    final at = '${size.width.toInt()}x${size.height.toInt()}';

    // ── The Android Admin app ────────────────────────────────────────────

    testWidgets('app $at: a writer has Projects, Approvals with its count, Muster, Items, Settings',
        (tester) async {
      await _open(tester, size, writer);
      FieldSubmissionService.instance.pendingCount.value = 3;
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(_labelsInOrder(tester, 'nav-bar-', byX: true),
          ['Projects', 'Approvals', 'Muster', 'Items', 'Settings']);
      // Nothing else: no More, no Analyser.
      expect(_bar('More'), findsNothing);
      expect(_bar('Analyser'), findsNothing);
      for (final label in ['Projects', 'Approvals', 'Muster', 'Items', 'Settings']) {
        expect(tester.getSize(_bar(label)).width, greaterThanOrEqualTo(60), reason: label);
        expect(find.descendant(of: _bar(label), matching: find.text(label)), findsOneWidget);
      }
      // The amber count of entries waiting, on Approvals only.
      expect(find.descendant(of: _bar('Approvals'), matching: find.text('3')), findsOneWidget);
      // Projects is the home page, lit in teal (cyan text on white would be
      // 1.4:1); the rest in the soft ink.
      expect(find.text('page ${AppRoutes.projectSelection}'), findsOneWidget);
      expect(_ink(tester, 'Projects'), LightTone.teal);
      expect(_ink(tester, 'Muster'), LightTone.inkSoft);
      // A white bar.
      final bar = tester.widget<Container>(find
          .ancestor(of: _bar('Projects'), matching: find.byType(Container))
          .first);
      expect((bar.decoration! as BoxDecoration).color, LightTone.card);
    });

    testWidgets('app $at: anyone else has three - no Approvals', (tester) async {
      await _open(tester, size, reader);
      expect(tester.takeException(), isNull);
      expect(_labelsInOrder(tester, 'nav-bar-', byX: true), ['Projects', 'Muster', 'Settings']);
      expect(_bar('Approvals'), findsNothing);
      expect(_bar('More'), findsNothing);
    });

    testWidgets('app $at: the bar opens its own tabs', (tester) async {
      await _open(tester, size, writer);
      for (final (label, path) in [
        ('Muster', AppRoutes.muster),
        ('Settings', AppRoutes.settings),
        ('Approvals', AppRoutes.approvals),
        ('Items', AppRoutes.itemRegister),
        ('Projects', AppRoutes.projectSelection),
      ]) {
        await tester.tap(_bar(label));
        await _settle(tester);
        expect(find.text('page $path'), findsOneWidget, reason: label);
        expect(_ink(tester, label), LightTone.teal, reason: label);
      }
      expect(tester.takeException(), isNull);
    });

    // ── The website in a narrow window ───────────────────────────────────

    testWidgets('web $at: a writer has five on the bar, Approvals with its count',
        (tester) async {
      await _open(tester, size, writer, web: true);
      FieldSubmissionService.instance.pendingCount.value = 3;
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(_labelsInOrder(tester, 'nav-bar-', byX: true),
          ['Projects', 'Approvals', 'Muster', 'Analyser', 'More']);
      for (final label in ['Projects', 'Approvals', 'Muster', 'Analyser', 'More']) {
        expect(tester.getSize(_bar(label)).width, greaterThanOrEqualTo(60), reason: label);
        expect(find.descendant(of: _bar(label), matching: find.text(label)), findsOneWidget);
      }
      expect(find.descendant(of: _bar('Approvals'), matching: find.text('3')), findsOneWidget);
      expect(find.descendant(of: _bar('More'), matching: find.text('3')), findsNothing);
      expect(find.text('page ${AppRoutes.projectSelection}'), findsOneWidget);
      // The dark bar's cyan, as before.
      expect(_ink(tester, 'Projects'), const Color(0xFF00F3FF));
    });

    testWidgets('web $at: anyone else has four - no Approvals', (tester) async {
      await _open(tester, size, reader, web: true);
      expect(tester.takeException(), isNull);
      expect(_labelsInOrder(tester, 'nav-bar-', byX: true),
          ['Projects', 'Muster', 'Analyser', 'More']);
      expect(_bar('Approvals'), findsNothing);
    });

    testWidgets('web $at: More lists every other tab, in order, and opens one',
        (tester) async {
      await _open(tester, size, writer, web: true);
      await tester.tap(_bar('More'));
      await _settle(tester);
      expect(tester.takeException(), isNull);

      // The wide rail's order and role rules: Manual Entry for a writer,
      // Admin for a manager; the website's own Tracks, Updates and Trends.
      expect(_labelsInOrder(tester, 'nav-more-', byX: false), [
        'History',
        'Tracks',
        'Manual Entry',
        'Items',
        'Settings',
        'Admin',
        'Updates',
        'Trends',
        'Instruments',
        'Test Cases',
        'PO Tracker',
        'Reconcile',
      ]);
      // Goodyear SightLine on the menu (the owner: "I should be able to see
      // goodyear sightline").
      expect(find.text('POWERED BY'), findsOneWidget);
      expect(find.image(const AssetImage('assets/images/goodyear_sightline_logo.png')),
          findsOneWidget);
      // Every row on screen and full width, none of the bar's four repeated.
      for (final label in ['Projects', 'Approvals', 'Muster', 'Analyser']) {
        expect(_more(label), findsNothing, reason: label);
      }
      for (final e in _keysStarting('nav-more-').evaluate()) {
        final r = tester.getRect(find.byWidget(e.widget));
        expect(r.bottom, lessThanOrEqualTo(size.height), reason: '${e.widget.key}');
        expect(r.width, greaterThan(size.width - 60), reason: '${e.widget.key}');
      }

      await tester.tap(_more('PO Tracker'));
      await _settle(tester);
      expect(find.text('page ${AppRoutes.poTracker}'), findsOneWidget);
      expect(_more('History'), findsNothing, reason: 'the sheet closes');
      // More is lit while one of its tabs is open.
      expect(_ink(tester, 'More'), const Color(0xFF00F3FF));
      expect(_ink(tester, 'Projects'), isNot(const Color(0xFF00F3FF)));

      await tester.tap(_bar('More'));
      await _settle(tester);
      await tester.tap(_more('Tracks'));
      await _settle(tester);
      expect(find.text('page ${AppRoutes.sessionHistory}'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('web $at: anyone else sees no Manual Entry, Approvals or Admin under More',
        (tester) async {
      await _open(tester, size, reader, web: true);
      await tester.tap(_bar('More'));
      await _settle(tester);
      expect(_labelsInOrder(tester, 'nav-more-', byX: false), [
        'History',
        'Tracks',
        'Settings',
        'Updates',
        'Trends',
        'Instruments',
        'Test Cases',
        'PO Tracker',
        'Reconcile',
      ]);
      // The sheet closes without going anywhere.
      await tester.tap(find.byTooltip('Close'));
      await _settle(tester);
      expect(_more('History'), findsNothing);
      expect(find.text('page ${AppRoutes.projectSelection}'), findsOneWidget);
    });

    testWidgets('web $at: the bar opens its own tabs', (tester) async {
      await _open(tester, size, writer, web: true);
      for (final (label, path) in [
        ('Muster', AppRoutes.muster),
        ('Analyser', AppRoutes.monthlyInvoices),
        ('Approvals', AppRoutes.approvals),
        ('Projects', AppRoutes.projectSelection),
      ]) {
        await tester.tap(_bar(label));
        await _settle(tester);
        expect(find.text('page $path'), findsOneWidget, reason: label);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
