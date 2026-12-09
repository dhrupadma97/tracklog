import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tracklog/presentation/muster_screen/muster_screen.dart';
import 'package:tracklog/routes/app_routes.dart';
import 'package:tracklog/theme/admin_tone.dart';
import 'package:tracklog/widgets/app_scaffold.dart';

/// The Admin app's Muster → "Mark a day" sheet on the owner's phone
/// (9 Dec 2026, two screenshots at 369×800): "save button option is not
/// there" - the app's floating bottom bar covered it - and "check font
/// overlapping" - MANPOWER ran into the WORKSHOP tab, and the form scrolled
/// up past the sheet's top edge. The real screen in the real app frame,
/// with no database (its load fails quietly, as with no signal).
/// The app's branches in router order (as test/app_frame_light_test.dart).
const _paths = [
  AppRoutes.activeSession, AppRoutes.sessionHistory, AppRoutes.gateManagement,
  AppRoutes.manualEntry, AppRoutes.monthlyInvoices, AppRoutes.settings, AppRoutes.admin,
  AppRoutes.projectUpdates, AppRoutes.tyreTrends, AppRoutes.instrumentation,
  AppRoutes.projectSelection, AppRoutes.testCases, AppRoutes.poTracker, AppRoutes.muster,
  AppRoutes.dailyLog, AppRoutes.reconcile, AppRoutes.approvals,
];

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final size in const [Size(360, 740), Size(369, 800), Size(412, 915)]) {
    testWidgets('Mark a day: Save can be tapped, tabs fit, title stays (${size.width.toInt()}×${size.height.toInt()})',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final router = GoRouter(
        initialLocation: AppRoutes.muster,
        routes: [
          StatefulShellRoute.indexedStack(
            builder: (context, state, shell) => AppScaffold(
              navigationShell: shell,
              loadRole: () async => (isManager: false, canWrite: true),
            ),
            // Every branch, in the app's order: the frame picks tabs by index.
            branches: [
              for (final p in _paths)
                StatefulShellBranch(routes: [
                  GoRoute(
                      path: p,
                      builder: (_, __) => p == AppRoutes.muster
                          ? const MusterScreen(debugWritable: true)
                          : const SizedBox()),
                ]),
            ],
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(theme: adminLightTheme(), routerConfig: router));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      tester.takeException(); // the database is not there; the screen says so

      expect(find.text('Mark a day').hitTestable(), findsOneWidget, reason: 'not under the bottom bar');
      await tester.tap(find.text('Mark a day'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull, reason: 'nothing overflows in the sheet');
      expect(find.byKey(const Key('entry-sheet-title')), findsOneWidget);

      // Save is on screen and nothing (the bottom bar) is over it.
      expect(find.text('Save').hitTestable(), findsOneWidget);
      final save = tester.getRect(find.text('Save'));
      expect(save.bottom, lessThanOrEqualTo(size.height));

      // The four kinds each fit their tab: no label wider than its tab.
      for (final label in ['MANPOWER', 'WORKSHOP', 'DEAD WT', 'OTHER']) {
        final text = find.text(label);
        expect(text, findsOneWidget);
        final tab = find.ancestor(of: text, matching: find.byType(AnimatedContainer)).first;
        final t = tester.getRect(text);
        final box = tester.getRect(tab);
        expect(t.left, greaterThanOrEqualTo(box.left - 0.5), reason: '$label inside its tab');
        expect(t.right, lessThanOrEqualTo(box.right + 0.5), reason: '$label inside its tab');
      }

      // Scrolling the form leaves the title and Save where they are.
      final title = tester.getRect(find.byKey(const Key('entry-sheet-title')));
      final form = find.descendant(
          of: find.byType(BottomSheet), matching: find.byType(SingleChildScrollView));
      await tester.drag(form.first, const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getRect(find.byKey(const Key('entry-sheet-title'))), title);
      expect(find.text('Save').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
