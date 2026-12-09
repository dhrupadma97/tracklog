import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tracklog/routes/app_routes.dart';
import 'package:tracklog/theme/admin_tone.dart';
import 'package:tracklog/theme/app_theme.dart';
import 'package:tracklog/widgets/app_scaffold.dart';

/// The Android Admin app's frame (app_scaffold.dart, 9 Dec 2026: "make it
/// light the admin app"). Its four tabs are drawn light; a page not yet
/// drawn for light - the Analyser, which a programme card opens - keeps the
/// dark theme and wallpaper it always had, rather than dark-on-light words.
const _paths = [
  AppRoutes.activeSession, AppRoutes.sessionHistory, AppRoutes.gateManagement,
  AppRoutes.manualEntry, AppRoutes.monthlyInvoices, AppRoutes.settings, AppRoutes.admin,
  AppRoutes.projectUpdates, AppRoutes.tyreTrends, AppRoutes.instrumentation,
  AppRoutes.projectSelection, AppRoutes.testCases, AppRoutes.poTracker, AppRoutes.muster,
  AppRoutes.dailyLog, AppRoutes.reconcile, AppRoutes.approvals,
];

/// Each page says which theme it is drawn in.
class _Page extends StatelessWidget {
  final String path;
  const _Page(this.path);
  @override
  Widget build(BuildContext context) =>
      Center(child: Text('page $path ${Theme.of(context).brightness.name}'));
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('the app frame: light tabs, other pages kept dark', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: AppRoutes.projectSelection,
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => AppScaffold(
            navigationShell: shell,
            loadRole: () async => (isManager: false, canWrite: true),
          ),
          branches: [
            for (final p in _paths)
              StatefulShellBranch(routes: [GoRoute(path: p, builder: (_, __) => _Page(p))]),
          ],
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(theme: adminLightTheme(), routerConfig: router));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);

    Color frame() => tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor!;
    final wallpaper = find.image(const AssetImage(
        'assets/images/GYRacing_DesktopTeamsWallpaper_5-1779284234231.png'));

    // Projects: light, on the plain light page, no wallpaper.
    expect(find.text('page ${AppRoutes.projectSelection} light'), findsOneWidget);
    expect(frame(), LightTone.page);
    expect(wallpaper, findsNothing);

    // The bar's other tabs are light too.
    for (final (label, path) in [
      ('Muster', AppRoutes.muster),
      ('Approvals', AppRoutes.approvals),
      ('Settings', AppRoutes.settings),
    ]) {
      await tester.tap(find.byKey(ValueKey('nav-bar-$label')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('page $path light'), findsOneWidget, reason: label);
      expect(frame(), LightTone.page, reason: label);
    }

    // A programme card opens the Analyser (project_selection_screen.dart's
    // context.push): pushed onto the Projects tab, so the tab is still
    // Projects. Dark, on the dark wallpaper.
    await tester.tap(find.byKey(const ValueKey('nav-bar-Projects')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    router.push(AppRoutes.monthlyInvoices);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('page ${AppRoutes.monthlyInvoices} dark'), findsOneWidget);
    expect(frame(), const Color(0xFF050811));
    expect(wallpaper, findsOneWidget);
    // The bar stays light, with nothing on it lit.
    expect(find.byKey(const ValueKey('nav-bar-Projects')), findsOneWidget);

    // Back to Projects: light again, and its page kept.
    router.pop();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('page ${AppRoutes.projectSelection} light'), findsOneWidget);
    expect(frame(), LightTone.page);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the website frame is dark, as before', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: AppRoutes.projectSelection,
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => AppScaffold(
            navigationShell: shell,
            loadRole: () async => (isManager: false, canWrite: false),
          ),
          branches: [
            for (final p in _paths)
              StatefulShellBranch(routes: [GoRoute(path: p, builder: (_, __) => _Page(p))]),
          ],
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(theme: AppTheme.darkTheme, routerConfig: router));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('page ${AppRoutes.projectSelection} dark'), findsOneWidget);
    expect(tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
        const Color(0xFF050811));
    expect(
        find.image(const AssetImage(
            'assets/images/GYRacing_DesktopTeamsWallpaper_5-1779284234231.png')),
        findsOneWidget);
  });
}
