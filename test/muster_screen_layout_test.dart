import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tracklog/core/app_export.dart';
import 'package:tracklog/presentation/muster_screen/muster_calendar.dart';
import 'package:tracklog/presentation/muster_screen/muster_fill.dart';
import 'package:tracklog/presentation/muster_screen/muster_fill_dialog.dart';
import 'package:tracklog/presentation/muster_screen/muster_month.dart';
import 'package:tracklog/presentation/muster_screen/muster_month_strip.dart';
import 'package:tracklog/presentation/muster_screen/muster_palette.dart';
import 'package:tracklog/services/day_note_service.dart';
import 'package:tracklog/services/muster_service.dart';

/// The muster's new panels at desktop widths. Overflow only shows up here —
/// release builds hide it — and the test font is about one em per glyph,
/// wider than Space Grotesk, so passing here leaves room in the real thing.
/// The screen itself needs Supabase, so its pieces are pumped on their own,
/// at the width the screen gives them: window − 220 px rail − 40 px padding.
const harrier = 'Tata Harrier EV PoC';
const ice = 'Mahindra ICE PoC';
const sizes = [Size(1280, 900), Size(1536, 900), Size(1920, 1080)];
final today = DateTime(2026, 12, 9);

MusterDay day(String key, MusterKind kind, {int heads = 1, String project = harrier, String item = ''}) =>
    MusterDay(
      date: DateTime.parse(key),
      headCount: kind == MusterKind.manpower ? heads : 0,
      poNumber: kind == MusterKind.workshop
          ? '8242390552'
          : kind == MusterKind.other
              ? ''
              : '8242399275',
      projectName: project,
      kind: kind,
      item: item,
      quantity: kind == MusterKind.other ? 60 : 1,
      rate: kind == MusterKind.other ? 125 : null,
    );

/// A busy December: manpower on weekdays (two on site some days), workshop
/// every day, a dead-weight day, food coupons, and a second programme.
List<MusterDay> december() => [
      for (var i = 1; i <= 9; i++) ...[
        if (DateTime(2026, 12, i).weekday <= 5)
          day('2026-12-${i.toString().padLeft(2, '0')}', MusterKind.manpower, heads: i.isEven ? 2 : 1),
        day('2026-12-${i.toString().padLeft(2, '0')}', MusterKind.workshop),
      ],
      day('2026-12-03', MusterKind.deadweight),
      day('2026-12-04', MusterKind.other, item: 'Food coupons'),
      day('2026-12-04', MusterKind.other, item: 'Conference hall'),
      day('2026-12-07', MusterKind.manpower, project: ice, heads: 0),
    ];

Future<void> setSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget page(Size size, Widget child) => MaterialApp(
      home: Scaffold(
        backgroundColor: const Color(0xFF050811),
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: size.width - 220 - 40,
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    );

FillScan harrierScan() => findUnmusteredDays(
      programme: harrier,
      sessions: const [
        SessionDay(dateKey: '2026-12-08', projectName: harrier, trackCode: 'T3W'),
        SessionDay(dateKey: '2026-12-08', projectName: harrier, trackCode: 'T1'),
        SessionDay(dateKey: '2026-12-05', projectName: harrier),
        SessionDay(dateKey: '2026-12-03', projectName: harrier),
        SessionDay(dateKey: '2026-12-02', projectName: harrier, status: 'warning'),
        SessionDay(dateKey: '2026-11-27', projectName: harrier),
      ],
      muster: [
        day('2026-12-05', MusterKind.manpower),
        day('2026-11-27', MusterKind.manpower, project: ice),
        day('2026-11-27', MusterKind.workshop, project: ice),
      ],
      notes: [
        DayNote(
            date: DateTime(2026, 12, 3),
            projectName: harrier,
            reason: DayNoteReason.vehicleDowntime,
            comment: 'Vehicle at the dealer for a software flash'),
        DayNote(date: DateTime(2026, 12, 2), projectName: harrier, reason: DayNoteReason.notLogged),
      ],
      from: DateTime(2026, 8, 14),
      today: today,
    );

FillFromSessionsDialog dialog() => FillFromSessionsDialog(
      scans: {
        harrier: harrierScan(),
        ice: FillScan(programme: ice, days: const [], heldElsewhere: const [], from: DateTime(2026, 8, 14)),
      },
      from: DateTime(2026, 8, 14),
      initialProgramme: harrier,
      initialHeadCount: 1,
      manpowerPos: [
        FillPoOption(number: '8242356330', validFrom: DateTime(2026, 4, 1)),
        FillPoOption(number: '8242399275', validFrom: DateTime(2026, 8, 13)),
        // A PO that only starts mid-way through the listed days.
        FillPoOption(number: '8242443273', validFrom: DateTime(2026, 12, 4)),
      ],
      defaultManpowerPo: '8242399275',
      workshopPos: const [FillPoOption(number: '8242390552')],
      defaultWorkshopPo: '8242390552',
      manpowerPoStanding: (po) => '41 of 60 days left on PO $po.',
      manpowerDaysLeft: (_) => 41,
    );

/// Pumps a button that opens the dialog and keeps what it returns.
Future<FillRequest? Function()> openDialog(WidgetTester tester) async {
  FillRequest? result;
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (ctx) => Scaffold(
        backgroundColor: const Color(0xFF050811),
        body: Center(
          child: TextButton(
            onPressed: () async =>
                result = await showDialog<FillRequest>(context: ctx, builder: (_) => dialog()),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return () => result;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final size in sizes) {
    final label = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('this-month strip lays out at $label', (tester) async {
      await setSize(tester, size);
      await tester.pumpWidget(page(
        size,
        MusterMonthStrip(
          month: MonthFigures.of(december(), '2026-12'),
          monthLabel: 'December 2026',
          nextPo: '8242399275',
          nextPosition: const ManpowerPosition(
            poNumber: '8242399275',
            daysContracted: 60,
            ratePerDay: 1800,
            manDaysOpening: 0,
            manDaysMustered: 52,
            manDaysInvoiced: 30,
          ),
          onOpenPoTracker: () {},
          toCheck: 3,
          onFill: () {},
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('THIS MONTH'), findsOneWidget);
      // 9 workshop days × ₹5,000, said as worst case, in Indian format.
      expect(find.textContaining('₹45,000'), findsOneWidget);
      expect(find.textContaining('worst case'), findsOneWidget);
      // The figures land on their exact values once the count-up ends.
      expect(find.text('10'), findsOneWidget, reason: 'man-days 1+2+1+2+1+2+0 (ICE, nobody) +1');
      expect(find.text('8'), findsOneWidget, reason: 'days left on the PO');
      expect(find.text('Fill from sessions →'), findsOneWidget);
    });

    testWidgets('month calendar lays out, open and shut, at $label', (tester) async {
      await setSize(tester, size);
      final tapped = <(DateTime, int)>[];
      await tester.pumpWidget(page(
        size,
        Column(children: [
          MusterMonthSection(
            monthKey: '2026-12',
            entries: december(),
            expanded: true,
            onToggle: () {},
            today: today,
            onDayTap: (d, e) => tapped.add((d, e.length)),
            sessionDays: const {'2026-12-02', '2026-12-08'},
            owedDays: const {'2026-12-08'},
          ),
          MusterMonthSection(
            monthKey: '2026-11',
            entries: [day('2026-11-27', MusterKind.manpower)],
            expanded: false,
            onToggle: () {},
            today: today,
          ),
        ]),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.text('November 2026'), findsOneWidget);
      // Open: a whole month of day numbers; shut: only its header.
      expect(find.text('31'), findsOneWidget);
      expect(find.text('27'), findsOneWidget, reason: 'only December\'s 27th — November is shut');
      expect(find.textContaining('accrued (worst case)'), findsOneWidget);
      // Every cell stays inside the month panel.
      final panel = tester.getRect(find.byType(MusterMonthSection).first);
      for (final e in find.text('31').evaluate()) {
        expect(tester.getRect(find.byWidget(e.widget)).right, lessThan(panel.right));
      }
      await tester.tap(find.text('4'));
      await tester.pump();
      expect(tapped.single.$1, DateTime(2026, 12, 4));
      expect(tapped.single.$2, 4, reason: 'manpower, workshop and two other entries');
    });

    testWidgets('fill dialog lays out at $label', (tester) async {
      await setSize(tester, size);
      await openDialog(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Fill from sessions'), findsOneWidget);
      // The day explained by a note starts unticked; not_logged stays ticked.
      expect(find.text('3 of 4 days ticked'), findsOneWidget);
      expect(find.textContaining('Vehicle downtime'), findsOneWidget);
      expect(find.textContaining('Testing ran — not logged'), findsOneWidget);
      // 27 Nov is held by ICE, so it is said, not listed.
      expect(find.textContaining('Not listed: 1 day'), findsOneWidget);
      expect(find.text('Sat, 27 Nov 2026'), findsNothing);
      // Only the programme with days is offered.
      expect(find.textContaining('$ice  ·'), findsNothing);
    });
  }

  testWidgets('fill: tick, review, and only the Book button returns a request', (tester) async {
    await setSize(tester, sizes.first);
    final result = await openDialog(tester);

    // Untick everything: nothing to book, the button is off.
    await tester.tap(find.text('None'));
    await tester.pump();
    expect(find.text('0 of 4 days ticked'), findsOneWidget);
    expect(tester.widget<ElevatedButton>(find.byKey(const Key('fill-review'))).onPressed, isNull);

    await tester.tap(find.text('All'));
    await tester.pump();
    expect(find.text('4 of 4 days ticked'), findsOneWidget);
    // Then take the explained day back out by tapping its row.
    await tester.tap(find.text('Thu, 3 Dec 2026'));
    await tester.pump();
    expect(find.text('3 of 4 days ticked'), findsOneWidget);
    expect(find.textContaining('Manpower: 2 days × 1 on site = 2 man-days on PO 8242399275'), findsOneWidget);
    expect(find.textContaining('Workshop: 3 days = ₹15,000 accrued (worst case)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('fill-review')));
    await tester.pumpAndSettle();
    expect(find.text('Check before booking'), findsOneWidget);
    expect(result(), isNull, reason: 'reviewing writes nothing');
    expect(find.textContaining('2 Dec, 8 Dec'), findsOneWidget);
    expect(find.textContaining('2 Dec, 5 Dec, 8 Dec'), findsOneWidget);

    await tester.tap(find.text('Book 5 entries'));
    await tester.pumpAndSettle();
    final req = result()!;
    expect(req.programme, harrier);
    expect(req.headCount, 1);
    expect(req.manpowerPo, '8242399275');
    expect(req.workshopPo, '8242390552');
    expect(req.plan.manpowerDays, ['2026-12-02', '2026-12-08']);
    expect(req.plan.workshopDays, ['2026-12-02', '2026-12-05', '2026-12-08']);
    expect(req.rows.map((r) => r.toJson()['head_count']), [1, 1, 0, 0, 0]);
  });

  testWidgets('fill: days before the picked manpower PO starts are held back', (tester) async {
    await setSize(tester, sizes.first);
    final result = await openDialog(tester);
    expect(find.textContaining('before PO'), findsNothing, reason: '8242399275 starts 13 Aug');
    await tester.tap(find.text('PO 8242399275'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PO 8242443273').last);
    await tester.pumpAndSettle();
    // 2 Dec is ticked (not_logged) but before the 4 Dec start: no manpower.
    expect(find.text('2 Dec: before PO 8242443273 starts, so no manpower is booked on it.'),
        findsOneWidget);
    expect(find.textContaining('Manpower: 1 day × 1 on site = 1 man-day on PO 8242443273'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('fill-review')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Book 4 entries'));
    await tester.pumpAndSettle();
    expect(result()!.plan.manpowerDays, ['2026-12-08']);
    expect(result()!.plan.manpowerBeforePo, ['2026-12-02']);
    expect(result()!.plan.workshopDays, ['2026-12-02', '2026-12-05', '2026-12-08']);
  });

  testWidgets('fill: more man-days than the PO has left is warned before review', (tester) async {
    await setSize(tester, sizes.first);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FillFromSessionsDialog(
          scans: {harrier: harrierScan()},
          from: DateTime(2026, 8, 14),
          initialProgramme: harrier,
          manpowerPos: const [FillPoOption(number: '8242399275')],
          defaultManpowerPo: '8242399275',
          manpowerDaysLeft: (_) => 1,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('PO 8242399275 has 1 day left. You will be asked where the rest go'),
        findsOneWidget);
    // No workshop PO open: workshop is off and says why.
    expect(find.textContaining('The track PO is not open'), findsOneWidget);
    expect(find.textContaining('Workshop:'), findsNothing);
  });

  testWidgets('fill: cancelling returns nothing', (tester) async {
    await setSize(tester, sizes.first);
    final result = await openDialog(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Fill from sessions'), findsNothing);
    expect(result(), isNull);
  });

  // TrackLog Admin is light (9 Dec 2026); the website stays dark. A phone is
  // 390 wide and the screen pads 20 a side.
  testWidgets('light theme at 390×844: strip, calendar and fill dialog fit and read', (tester) async {
    await setSize(tester, const Size(390, 844));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: Builder(
        builder: (ctx) => Scaffold(
          backgroundColor: MusterColours.of(ctx).field,
          body: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              MusterMonthStrip(
                month: MonthFigures.of(december(), '2026-12'),
                monthLabel: 'December 2026',
                nextPo: '8242399275',
                nextPosition: const ManpowerPosition(
                  poNumber: '8242399275',
                  daysContracted: 60,
                  ratePerDay: 1800,
                  manDaysOpening: 0,
                  manDaysMustered: 52,
                  manDaysInvoiced: 30,
                ),
                onOpenPoTracker: () {},
                toCheck: 3,
                onFill: () {},
              ),
              MusterMonthSection(
                monthKey: '2026-12',
                entries: december(),
                expanded: true,
                onToggle: () {},
                today: today,
                sessionDays: const {'2026-12-02', '2026-12-08'},
                owedDays: const {'2026-12-08'},
              ),
              ElevatedButton(
                key: const Key('open-fill'),
                onPressed: () => showDialog<FillRequest>(context: ctx, builder: (_) => dialog()),
                child: const Text('open'),
              ),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'no overflow at 390 wide');
    final panel = tester.getRect(find.byType(MusterMonthSection));
    expect(tester.getRect(find.text('31')).right, lessThanOrEqualTo(panel.right));
    expect(panel.right, lessThanOrEqualTo(390 - 20));
    expectMusterReadable(tester, 'the page');

    await tester.ensureVisible(find.byKey(const Key('open-fill')));
    await tester.tap(find.byKey(const Key('open-fill')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'the fill dialog fits 390 wide');
    expect(find.text('3 of 4 days ticked'), findsOneWidget);
    // The dialog scrolls as a whole on a phone, so the day list keeps its rows.
    expect(tester.getSize(find.byKey(const Key('fill-days'))).height, greaterThan(150));
    expectMusterReadable(tester, 'the fill dialog');
    await tester.ensureVisible(find.byKey(const Key('fill-review')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fill-review')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'the check step fits 390 wide');
    expect(find.text('Book 5 entries'), findsOneWidget);
  });
}

double _ratio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

/// Every text colour on screen reaches 4.5:1 on the light panel and page,
/// and none is the bright cyan; icons reach 3:1 (the bar for graphics).
/// Text on a filled button sits on its own fill, so it is left out.
void expectMusterReadable(WidgetTester tester, String where) {
  const c = MusterColours.light;
  final onFill = find.descendant(of: find.byType(ElevatedButton), matching: find.byType(RichText)).evaluate().toSet();
  final icons = find.descendant(of: find.byType(Icon), matching: find.byType(RichText)).evaluate().toSet();
  var checked = 0;
  for (final e in find.byType(RichText).evaluate()) {
    if (onFill.contains(e)) continue;
    final need = icons.contains(e) ? 3.0 : 4.5;
    (e.widget as RichText).text.visitChildren((span) {
      final colour = span.style?.color;
      if (colour == null) return true;
      final text = span.toPlainText();
      expect(colour, isNot(AppTheme.primary), reason: '"$text" in $where is the bright cyan');
      for (final bg in [c.panel, c.field]) {
        final r = _ratio(Color.alphaBlend(colour, bg), bg);
        expect(r, greaterThanOrEqualTo(need), reason: '"$text" in $where: ${r.toStringAsFixed(2)}:1');
      }
      checked++;
      return true;
    });
  }
  expect(checked, greaterThan(10), reason: 'texts checked in $where');
}
