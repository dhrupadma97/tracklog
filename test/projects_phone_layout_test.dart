import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tracklog/presentation/session_history_screen/dashboard_panels.dart';
import 'package:tracklog/presentation/session_history_screen/project_selection_screen.dart';
import 'package:tracklog/presentation/session_history_screen/projects_page_reads.dart';
import 'package:tracklog/routes/app_routes.dart';
import 'package:tracklog/services/dashboard_insights.dart';
import 'package:tracklog/services/muster_service.dart';
import 'package:tracklog/services/po_budget_loader.dart';
import 'package:tracklog/services/project_catalog.dart';
import 'package:tracklog/services/spend_breakdown_service.dart';
import 'package:tracklog/theme/admin_tone.dart';
import 'package:tracklog/theme/app_theme.dart';
import 'package:tracklog/widgets/app_navigation.dart';

/// The Projects page on a phone (9 Dec 2026, the owner: it is the home page
/// of the Android app too). The real page and the real bottom bar, with
/// rows shaped like the real tables: Mahindra EV's old rows with no project
/// set, Mahindra ICE in Sep-Oct, the Harrier in Aug and last week, three
/// open track POs. Overflow only shows up in tests - release builds hide it -
/// and the test font is about one em a letter, wider than Space Grotesk, so
/// passing here leaves room on the phone.
class _FakeReads extends ProjectsPageReads {
  _FakeReads();

  static final _now = DateTime.now();

  static String _day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static Map<String, dynamic> _s(String id, String project, String day, double cost,
          {String code = 'T1'}) =>
      {
        'id': id,
        'project_name': project,
        'started_at': '${day}T09:00:00',
        'track_code': code,
        'total_cost': cost,
        'session_status': 'completed',
      };

  static final List<Map<String, dynamic>> _sessions = () {
    var n = 0;
    String id() => 's${n++}';
    final recent = _now.subtract(const Duration(days: 7));
    return [
      _s(id(), 'Tata Harrier EV PoC', _day(recent), 63000),
      for (var d = 1; d <= 29; d += 3)
        _s(id(), 'Mahindra ICE PoC', '2026-09-${d.toString().padLeft(2, '0')}', 45000),
      _s(id(), 'Mahindra ICE PoC', '2026-10-15', 52000),
      _s(id(), 'Tata Harrier EV PoC', '2026-08-01', 38000),
      for (var d = 2; d <= 28; d += 2)
        _s(id(), '', '2026-04-${d.toString().padLeft(2, '0')}', 69000),
      _s(id(), 'General', '2026-03-24', 9000, code: 'T16'),
    ];
  }();

  @override
  Future<void> registry() async {}

  @override
  Future<List<Map<String, dynamic>>> sessions() async => _sessions;

  @override
  Future<List<Map<String, dynamic>>> services(List<String> ids) async => const [];

  @override
  Future<SpendBreakdown> spend() async => SpendBreakdown.build(
        sessions: _sessions,
        services: [
          {'session_id': 's0', 'service_name': 'Workshop', 'quantity': 1, 'total_cost': 5000},
          {'session_id': 's1', 'service_name': 'Bisleri water jar', 'quantity': 4, 'total_cost': 480},
        ],
        charges: const {},
      );

  @override
  Future<PoBudgetInputs?> poInputs() async => (
        pos: <Map<String, dynamic>>[
          {'po_number': '8242348442', 'total_po_value': 2247163, 'tax_amount': 0, 'category': 'track_booking', 'po_status': 'active'},
          {'po_number': '8242440093', 'total_po_value': 5000000, 'tax_amount': 0, 'category': 'track_booking', 'po_status': 'active'},
          {'po_number': '8242390552', 'total_po_value': 2491800, 'tax_amount': 0, 'category': 'track_booking', 'po_status': 'active'},
        ],
        invoices: const [
          PoInvoice(poNumber: '8242348442', total: 1923997, periodMonth: '2026-08'),
          PoInvoice(poNumber: '8242390552', total: 772350, periodMonth: '2026-09'),
        ],
        manpower: const <ManpowerPosition>[],
        nextManpowerPo: '8242443273',
      );
}

/// A session row for the timeline on its own.
Map<String, dynamic> _t(String project, String day, {String code = 'T1'}) => {
      'project_name': project,
      'started_at': '${day}T09:00:00',
      'track_code': code,
      'session_status': 'completed',
    };

/// The phone shell: the app's branches, the Projects page on branch 10 and
/// a plain page naming its path on every other, under the real bottom bar.
/// [web]: the website's bar (kIsWeb is always false in a test).
GoRouter _router({bool web = true}) => GoRouter(
      initialLocation: AppRoutes.projectSelection,
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => Scaffold(
            extendBody: true,
            backgroundColor: const Color(0xFF050811),
            body: shell,
            bottomNavigationBar: AppNavigation(
              navigationShell: shell,
              loadRole: () async => (isManager: false, canWrite: false),
              web: web,
            ),
          ),
          branches: [
            for (var i = 0; i <= 16; i++)
              StatefulShellBranch(routes: [
                GoRoute(
                  path: switch (i) {
                    10 => AppRoutes.projectSelection,
                    12 => AppRoutes.poTracker,
                    _ => '/branch-$i',
                  },
                  builder: (_, s) => i == 10
                      ? ProjectSelectionScreen(reads: _FakeReads())
                      : Center(child: Text('page ${s.matchedLocation}')),
                ),
              ]),
          ],
        ),
      ],
    );

/// The website (dark, as main.dart sets it), or with [app] the Android
/// Admin app (light).
Future<void> _open(WidgetTester tester, Size size, {bool app = false}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp.router(
    theme: app ? adminLightTheme() : AppTheme.darkTheme,
    routerConfig: _router(web: !app),
  ));
  // Never pumpAndSettle: the running dots pulse for as long as the page is
  // open. Long enough for every entrance, count and sweep to finish.
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// Whether [e] sits inside a list that scrolls sideways (the card rail, the
/// spec chips, the feature pills), where being past the edge is the point.
bool _inSideways(Element e) {
  var inside = false;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is Scrollable && w.axisDirection == AxisDirection.right) {
      inside = true;
      return false;
    }
    return true;
  });
  return inside;
}

/// Where [e]'s text is drawn on screen, scaling (a FittedBox) included.
Rect _onScreen(Element e) {
  final box = e.renderObject! as RenderBox;
  return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
}

/// Every line of text on the page, outside the sideways lists, inside the
/// screen's width.
void _expectTextInside(WidgetTester tester, Size size) {
  for (final e in find.byType(RichText).evaluate()) {
    if (_inSideways(e)) continue;
    final r = _onScreen(e);
    final text = (e.widget as RichText).text.toPlainText();
    expect(r.left, greaterThanOrEqualTo(-0.5), reason: text);
    expect(r.right, lessThanOrEqualTo(size.width + 0.5), reason: text);
  }
}

/// Every colour a span of text is drawn in.
Iterable<Color> _textColours(InlineSpan span) sync* {
  if (span is TextSpan) {
    final c = span.style?.color;
    if (c != null) yield c;
    for (final child in span.children ?? const <InlineSpan>[]) {
      yield* _textColours(child);
    }
  }
}

/// The light app's text: never the web's cyan or white, and every colour at
/// least 4.5:1 on the page (the cards are whiter still, so reach more).
void _expectReadableOnLight(WidgetTester tester) {
  double ratio(Color a, Color b) {
    final x = a.computeLuminance(), y = b.computeLuminance();
    return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
  }

  for (final e in find.byType(RichText).evaluate()) {
    final rt = e.widget as RichText;
    final text = rt.text.toPlainText();
    for (final c in _textColours(rt.text)) {
      expect(c.withAlpha(255), isNot(const Color(0xFF00F3FF)), reason: text);
      expect(c.withAlpha(255), isNot(Colors.white), reason: text);
      final seen = Color.alphaBlend(c, LightTone.page);
      expect(ratio(seen, LightTone.page), greaterThanOrEqualTo(4.5), reason: '$text $c');
    }
  }
}

/// The sideways list whose viewport is [viewport] wide: the card rail.
ScrollableState _rail(WidgetTester tester, double viewport) => tester
    .stateList<ScrollableState>(find.byType(Scrollable))
    .firstWhere((s) =>
        s.position.axis == Axis.horizontal &&
        (s.position.viewportDimension - viewport).abs() < 0.5);

/// The page's own scroller: the tallest one that scrolls down.
ScrollPosition _page(WidgetTester tester) {
  final down = tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .where((s) => s.position.axis == Axis.vertical)
      .toList()
    ..sort((a, b) =>
        b.position.viewportDimension.compareTo(a.position.viewportDimension));
  return down.first.position;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final size in const [Size(360, 780), Size(412, 915)]) {
    final at = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('web $at: the Projects page fits a phone', (tester) async {
      await _open(tester, size);
      expect(tester.takeException(), isNull);
      final content = size.width - 32; // 16 px a side

      // Header: the brand and the Goodyear SightLine logo, which stays.
      expect(find.text('Vehicle Validation Team'), findsOneWidget);
      expect(find.image(const AssetImage('assets/images/goodyear_sightline_logo.png')),
          findsOneWidget);
      expect(find.textContaining('LIVE · '), findsOneWidget);

      // Tiles two to a row, the PO tile on its own.
      final active = tester.getRect(find.text('ACTIVE PoCs'));
      final sessions = tester.getRect(find.text('TOTAL SESSIONS'));
      final spend = tester.getRect(find.text('TOTAL SPEND'));
      final po = tester.getRect(find.text('PO FREE TO BOOK'));
      expect(sessions.top, moreOrLessEquals(active.top, epsilon: 0.5));
      expect(spend.top, greaterThan(active.bottom));
      expect(po.top, greaterThan(spend.bottom));
      expect(po.left, moreOrLessEquals(active.left, epsilon: 0.5));

      // One card to a view, the width of the page, with no arrows over it.
      final card = tester.getRect(find.byKey(const ValueKey('false_Tata Harrier EV PoC')));
      expect(card.width, moreOrLessEquals(content, epsilon: 0.5));
      expect(card.left, moreOrLessEquals(16, epsilon: 0.5));
      expect(find.byIcon(Icons.chevron_left_rounded), findsNothing);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
      expect(find.text('NEW PROJECT'), findsOneWidget);

      // The timeline, then the budget under it, each the page's width; the
      // timeline's names sit above their rows.
      final timeline = tester.getRect(find.byType(ProgrammeTimelinePanel));
      final budget = tester.getRect(find.byType(PoBudgetPanel));
      expect(timeline.width, moreOrLessEquals(content, epsilon: 0.5));
      expect(budget.width, moreOrLessEquals(content, epsilon: 0.5));
      expect(budget.top, greaterThan(timeline.bottom));
      expect(
          find.descendant(
              of: find.byType(ProgrammeTimelinePanel),
              matching: find.textContaining('Mahindra ICE PoC   ')),
          findsOneWidget);

      _expectTextInside(tester, size);

      // Down to the end of the page: nothing overflows on the way, and the
      // last panel ends above the bottom bar, not under it.
      final page = _page(tester);
      expect(page.maxScrollExtent, greaterThan(0));
      page.jumpTo(page.maxScrollExtent);
      await tester.pump();
      expect(tester.takeException(), isNull);
      final last = tester.getRect(find.text('All Projects — Consolidated View'));
      final bar = tester.getRect(find.byKey(const ValueKey('nav-bar-Projects')));
      expect(last.bottom, lessThan(bar.top));
      _expectTextInside(tester, size);
    });

    testWidgets('app $at: a swipe settles on a whole card', (tester) async {
      await _open(tester, size, app: true);
      final content = size.width - 32;
      final rail = _rail(tester, content);
      final extent = content + 20; // card + gap
      // The cards come after the headline and tiles: scroll them into view,
      // clear of the bottom bar.
      final page = _page(tester);
      final cardTop = tester.getRect(find.byKey(const ValueKey('false_Tata Harrier EV PoC'))).top;
      page.jumpTo((page.pixels + cardTop - 120).clamp(0.0, page.maxScrollExtent));
      await tester.pump();

      // A short drag springs back to the card it started on.
      await tester.drag(find.byKey(const ValueKey('false_Tata Harrier EV PoC')),
          const Offset(-60, 0));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(rail.position.pixels, moreOrLessEquals(0, epsilon: 0.5));

      // A flick moves exactly one card on.
      await tester.fling(find.byKey(const ValueKey('false_Tata Harrier EV PoC')),
          const Offset(-120, 0), 800);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(rail.position.pixels, moreOrLessEquals(extent, epsilon: 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('app $at: light, the three long sections folded to one line each',
        (tester) async {
      await _open(tester, size, app: true);
      expect(tester.takeException(), isNull);
      final content = size.width - 32;

      // The header, tiles and cards as on the website, on a light page,
      // with the SightLine logo that reads on white.
      expect(find.text('Vehicle Validation Team'), findsOneWidget);
      expect(find.image(const AssetImage(LightTone.logo)), findsOneWidget);
      expect(find.image(const AssetImage('assets/images/goodyear_sightline_logo.png')),
          findsNothing);
      expect(find.text('PO FREE TO BOOK'), findsOneWidget);
      final card = tester.getRect(find.byKey(const ValueKey('false_Tata Harrier EV PoC')));
      expect(card.width, moreOrLessEquals(content, epsilon: 0.5));

      // Folded: a line each, its main figure in words, none of the panels.
      final folds = [
        const ValueKey('fold-timeline'),
        const ValueKey('fold-budget'),
        const ValueKey('fold-next-po'),
      ];
      for (final k in folds) {
        final r = tester.getRect(find.byKey(k));
        expect(r.width, moreOrLessEquals(content, epsilon: 0.5), reason: '$k');
        expect(r.height, inInclusiveRange(48, 80), reason: '$k');
      }
      expect(find.text('2 active · 2 upcoming · 1 closed'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^₹[\d.]+L free to book$')), findsOneWidget);
      expect(find.descendant(of: find.byKey(folds[2]), matching: find.textContaining('₹')),
          findsOneWidget);
      expect(find.byType(ProgrammeTimelinePanel), findsNothing);
      expect(find.byType(PoBudgetPanel), findsNothing);
      expect(find.byType(NextPoPanel), findsNothing);
      _expectTextInside(tester, size);
      _expectReadableOnLight(tester);

      // The budget opens in place, with the same figures as the website.
      Future<void> tapFold(ValueKey<String> k, String title) async {
        final head = find.descendant(of: find.byKey(k), matching: find.text(title));
        await tester.ensureVisible(head);
        await tester.pump();
        await tester.tap(head);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tapFold(folds[1], 'NATRAX PO budget');
      expect(find.byType(PoBudgetPanel), findsOneWidget);
      expect(tester.getRect(find.byType(PoBudgetPanel)).width,
          // 1 px edge and 14 px padding a side.
          moreOrLessEquals(content - 30, epsilon: 0.5));
      expect(find.text('free to book'), findsOneWidget);
      expect(find.text('Left on open POs  as PO Tracker'), findsOneWidget);
      expect(find.text('Open PO Tracker ›'), findsOneWidget);
      // Its next PO now has a fold of its own, not a section at its foot.
      expect(find.text('NEXT PO'), findsNothing);

      await tapFold(folds[2], 'Next PO');
      expect(find.byType(NextPoPanel), findsOneWidget);
      expect(find.text('NEXT PO'), findsOneWidget);

      await tapFold(folds[0], 'Programme timeline');
      expect(find.byType(ProgrammeTimelinePanel), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(ProgrammeTimelinePanel),
              matching: find.textContaining('Mahindra ICE PoC   ')),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      _expectTextInside(tester, size);
      _expectReadableOnLight(tester);

      // Folded again with a second tap.
      await tapFold(folds[1], 'NATRAX PO budget');
      expect(find.byType(PoBudgetPanel), findsNothing);

      // The PO Tracker link goes there.
      await tapFold(folds[1], 'NATRAX PO budget');
      await tester.ensureVisible(find.text('Open PO Tracker ›'));
      await tester.pump();
      await tester.tap(find.text('Open PO Tracker ›'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('page ${AppRoutes.poTracker}'), findsOneWidget);

      // Back on Projects, down to the end: above the bar.
      await tester.tap(find.byKey(const ValueKey('nav-bar-Projects')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final page = _page(tester);
      page.jumpTo(page.maxScrollExtent);
      await tester.pump();
      final last = tester.getRect(find.text('All Projects — Consolidated View'));
      final bar = tester.getRect(find.byKey(const ValueKey('nav-bar-Projects')));
      expect(last.bottom, lessThan(bar.top));
      expect(tester.takeException(), isNull);
    });
  }

  // The website at desktop width keeps its own layout: the headline tiles
  // in one row, arrows on the rail, the timeline beside the budget. 1220 px
  // is the page a 1440 px window leaves beside the 220 px side rail.
  testWidgets('desktop: the wide layout is unchanged', (tester) async {
    tester.view.physicalSize = const Size(1220, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.darkTheme, home: ProjectSelectionScreen(reads: _FakeReads())));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(tester.takeException(), isNull);
    final active = tester.getRect(find.text('ACTIVE PoCs'));
    final po = tester.getRect(find.text('PO FREE TO BOOK'));
    expect(po.top, moreOrLessEquals(active.top, epsilon: 0.5));
    // Four running programmes, three to a view at this width: arrows.
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    final timeline = tester.getRect(find.byType(ProgrammeTimelinePanel));
    final budget = tester.getRect(find.byType(PoBudgetPanel));
    expect(budget.width, 400);
    expect(budget.left, greaterThan(timeline.right));
    // The header on one line: brand, live count, logo.
    final brand = tester.getRect(find.text('Vehicle Validation Team'));
    final live = tester.getRect(find.textContaining('LIVE · '));
    expect(live.center.dy, inInclusiveRange(brand.top - 24, brand.bottom));
    expect(live.left, greaterThan(brand.right));
    // The timeline's names in their 176 px gutter, beside the rows, each
    // status on its own line under the name.
    final ice = find.descendant(
        of: find.byType(ProgrammeTimelinePanel), matching: find.text('Mahindra ICE PoC'));
    expect(ice, findsOneWidget);
    final status = find.descendant(
        of: find.byType(ProgrammeTimelinePanel),
        matching: find.textContaining(RegExp(r'^Idle \d+d · 11 sessions$')));
    expect(status, findsOneWidget);
    // 1 px border + 18 px padding + the 176 px gutter.
    expect(tester.getRect(status).right, lessThanOrEqualTo(timeline.left + 1 + 18 + 176));
    expect(tester.getRect(status).top, greaterThanOrEqualTo(tester.getRect(ice).bottom - 0.5));
  });

  // The two panels on their own at a phone's page width, with the data the
  // desktop tests use (8 Dec 2026).
  for (final width in const [328.0, 380.0]) {
    testWidgets('timeline and PO budget fit a ${width.toInt()} px page', (tester) async {
      tester.view.physicalSize = Size(width + 32, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime(2026, 12, 8);
      final timeline = ProgrammeTimeline.build(
        programmes: const [
          TimelineProgramme(key: 'mahindra ev poc', name: 'Mahindra EV PoC', status: ProgrammeStatus.completed),
          TimelineProgramme(key: 'mahindra ice poc', name: 'Mahindra ICE PoC', status: ProgrammeStatus.active),
          TimelineProgramme(key: 'tata harrier ev poc', name: 'Tata Harrier EV PoC', status: ProgrammeStatus.active),
          TimelineProgramme(key: 'hyundai bayon poc', name: 'Hyundai Bayon PoC', status: ProgrammeStatus.upcoming),
          TimelineProgramme(key: 'tata sierra ev poc', name: 'Tata Sierra EV PoC', status: ProgrammeStatus.upcoming),
        ],
        sessions: [
          for (var d = 2; d <= 28; d += 2)
            _t('', '2026-04-${d.toString().padLeft(2, '0')}'),
          _t('General', '2026-03-24'),
          _t('Mahindra EV PoC', '2026-09-30', code: 'MISC'),
          _t('Mahindra EV PoC', '2026-10-29', code: 'MISC'),
          for (var d = 1; d <= 29; d += 3)
            _t('Mahindra ICE PoC', '2026-09-${d.toString().padLeft(2, '0')}'),
          _t('Mahindra ICE PoC', '2026-10-15'),
          _t('Tata Harrier EV PoC', '2026-08-01'),
          _t('Tata Harrier EV PoC', '2026-12-02'),
        ],
        now: now,
        monthsAhead: 3,
      );
      final budget = PoBudget.build(
        pos: [
          {'po_number': '8242348442', 'total_po_value': 2247163, 'tax_amount': 0, 'category': 'track_booking', 'po_status': 'active'},
          {'po_number': '8242440093', 'total_po_value': 5000000, 'tax_amount': 0, 'category': 'track_booking', 'po_status': 'active'},
          {'po_number': '8242390552', 'total_po_value': 2491800, 'tax_amount': 0, 'category': 'track_booking', 'po_status': 'active'},
        ],
        invoices: const [
          PoInvoice(poNumber: '8242348442', total: 1923997, periodMonth: '2026-08'),
          PoInvoice(poNumber: '8242390552', total: 772350, periodMonth: '2026-09'),
          PoInvoice(poNumber: '8242390552', total: 1186050, periodMonth: '2026-10'),
        ],
        natraxByMonth: const {'2026-09': 983900, '2026-10': 1147325, '2026-11': 625125, '2026-12': 150000},
        workshopAccrualByMonth: const {'2026-11': 90000, '2026-12': 25000},
        now: now,
        nextManpowerPo: '8242443273',
      );
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              ProgrammeTimelinePanel(timeline: timeline, accentFor: (_) => const Color(0xFF4A9EFF)),
              const SizedBox(height: 18),
              PoBudgetPanel(
                budget: budget,
                forecast: PoForecast.build(budget: budget, upcoming: const ['Hyundai Bayon', 'Tata Sierra EV']),
                onOpen: () {},
              ),
            ]),
          ),
        ),
      ));
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      final panel = tester.getRect(find.byType(ProgrammeTimelinePanel));
      // Every programme named on its own line, above its row, in full.
      for (final name in ['Mahindra EV PoC', 'Mahindra ICE PoC', 'Tata Harrier EV PoC',
          'Hyundai Bayon PoC', 'Tata Sierra EV PoC']) {
        expect(find.textContaining('$name   '), findsOneWidget, reason: name);
      }
      expect(find.textContaining('Idle 54d · 11 sessions'), findsOneWidget);
      expect(find.textContaining('Closed · 17 sessions'), findsOneWidget);
      // Each end date shown once: after its line where it fits, else beside
      // the name (the Harrier's, which runs to today) - never lost.
      for (final date in ['last 15 Oct', 'last 2 Dec', "ended Oct '26"]) {
        expect(find.textContaining(date), findsOneWidget, reason: date);
      }
      for (final e in find.byType(RichText).evaluate()) {
        final r = _onScreen(e);
        expect(r.right, lessThanOrEqualTo(width + 16 + 0.5),
            reason: (e.widget as RichText).text.toPlainText());
        expect(r.left, greaterThanOrEqualTo(panel.left - 0.5));
      }
      expect(find.text('NEXT PO'), findsOneWidget);
      expect(find.text('free to book'), findsOneWidget);
    });
  }
}
