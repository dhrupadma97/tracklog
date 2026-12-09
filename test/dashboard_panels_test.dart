import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/session_history_screen/dashboard_panels.dart';
import 'package:tracklog/services/dashboard_insights.dart';
import 'package:tracklog/services/project_catalog.dart';

/// Overflow only shows up here: release builds hide it. These are shaped
/// like the real data on 8 Dec 2026 (five programmes, three open track POs,
/// a closed programme with stray entries after it ended).
Map<String, dynamic> _s(String project, String day, {String code = 'T1'}) => {
      'project_name': project,
      'started_at': '${day}T09:00:00',
      'track_code': code,
      'session_status': 'completed',
    };

ProgrammeTimeline _timeline(DateTime now) => ProgrammeTimeline.build(
      programmes: const [
        TimelineProgramme(key: 'mahindra ev poc', name: 'Mahindra EV PoC', status: ProgrammeStatus.completed),
        TimelineProgramme(key: 'mahindra ice poc', name: 'Mahindra ICE PoC', status: ProgrammeStatus.active),
        TimelineProgramme(key: 'tata harrier ev poc', name: 'Tata Harrier EV PoC', status: ProgrammeStatus.paused),
        TimelineProgramme(key: 'hyundai bayon poc', name: 'Hyundai Bayon PoC', status: ProgrammeStatus.upcoming),
        TimelineProgramme(key: 'tata sierra ev poc', name: 'Tata Sierra EV PoC', status: ProgrammeStatus.upcoming),
      ],
      sessions: [
        for (var d = 2; d <= 28; d += 2) _s('', '2026-04-${d.toString().padLeft(2, '0')}'),
        _s('General', '2026-03-24'),
        _s('Mahindra EV PoC', '2026-09-30', code: 'MISC'),
        _s('Mahindra EV PoC', '2026-10-29', code: 'MISC'),
        for (var d = 1; d <= 29; d += 3) _s('Mahindra ICE PoC', '2026-09-${d.toString().padLeft(2, '0')}'),
        _s('Mahindra ICE PoC', '2026-10-15'),
        _s('Tata Harrier EV PoC', '2026-08-01'),
        _s('Tata Harrier EV PoC', '2026-12-02'),
      ],
      now: now,
      monthsAhead: 3,
    );

PoBudget _budget(DateTime now, {bool short = false}) => PoBudget.build(
      pos: [
        {'po_number': '8242348442', 'total_po_value': 2247163, 'tax_amount': 0, 'category': 'track_booking', 'po_status': 'active'},
        {'po_number': '8242440093', 'total_po_value': short ? 0 : 5000000, 'tax_amount': 0, 'category': 'track_booking', 'po_status': 'active'},
        {'po_number': '8242390552', 'total_po_value': 2491800, 'tax_amount': 0, 'category': 'track_booking', 'po_status': 'active'},
      ],
      invoices: const [
        PoInvoice(poNumber: '8242348442', total: 1923997, periodMonth: '2026-08'),
        PoInvoice(poNumber: '8242390552', total: 772350, periodMonth: '2026-09'),
        PoInvoice(poNumber: '8242390552', total: 1186050, periodMonth: '2026-10'),
      ],
      natraxByMonth: {
        '2026-09': 983900,
        '2026-10': 1147325,
        '2026-11': short ? 6251250 : 625125,
        '2026-12': 150000,
      },
      workshopAccrualByMonth: const {'2026-11': 90000, '2026-12': 25000},
      now: now,
      nextManpowerPo: '8242443273',
    );

Color _accent(String key) => switch (key) {
      'mahindra ev poc' => const Color(0xFFE8002D),
      'mahindra ice poc' => const Color(0xFF4A9EFF),
      'tata harrier ev poc' => const Color(0xFF9BC53D),
      'hyundai bayon poc' => const Color(0xFFB794F6),
      _ => const Color(0xFFF5A524),
    };

void main() {
  final now = DateTime(2026, 12, 8);

  for (final width in [1100.0, 1440.0, 1920.0]) {
    testWidgets('timeline and PO budget lay out without overflow at ${width.toInt()} px',
        (tester) async {
      tester.view.physicalSize = Size(width, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final timeline = _timeline(now);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF030712),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(children: [
              // The screen's wide layout, and the stacked one below 1100.
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: ProgrammeTimelinePanel(timeline: timeline, accentFor: _accent)),
                const SizedBox(width: 18),
                SizedBox(width: 400, child: PoBudgetPanel(
                    budget: _budget(now),
                    forecast: PoForecast.build(
                        budget: _budget(now), upcoming: const ['Hyundai Bayon', 'Tata Sierra EV']),
                    onOpen: () {})),
              ]),
              const SizedBox(height: 18),
              SizedBox(width: 400, child: PoBudgetPanel(budget: _budget(now, short: true))),
            ]),
          ),
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('Programme timeline'), findsOneWidget);
      // The upcoming slots, the counts and every end date stay inside the
      // panel.
      final panel = tester.getRect(find.byType(ProgrammeTimelinePanel));
      final slots = find.byWidgetPredicate((w) =>
          w is Text && (w.data == 'Date TBC' || w.data == 'Start date to be confirmed'));
      expect(slots, findsNWidgets(2));
      expect(find.textContaining('Next'), findsNothing);
      final dates = find.byWidgetPredicate((w) =>
          w is Text && ((w.data ?? '').startsWith('last ') || (w.data ?? '').startsWith('ended ')));
      expect(dates, findsWidgets);
      for (final f in [
        ...slots.evaluate(),
        ...dates.evaluate(),
        ...find.textContaining(' sessions').evaluate(),
      ]) {
        final r = tester.getRect(find.byWidget(f.widget));
        expect(r.right, lessThanOrEqualTo(panel.right - 18 + 0.5),
            reason: (f.widget as Text).data);
        expect(r.left, greaterThanOrEqualTo(panel.left));
      }
      // A slot hugs its words: stretched to the edge it read as a date range.
      for (final f in slots.evaluate()) {
        final text = tester.getRect(find.byWidget(f.widget));
        final pill = tester.getRect(find
            .ancestor(of: find.byWidget(f.widget), matching: find.byType(Container))
            .first);
        expect(pill.width, lessThanOrEqualTo(text.width + 18 + 2 + 0.5),
            reason: (f.widget as Text).data);
      }
      // A running programme's date sits after today, never back over
      // today's own marks. The Today chip is placed 18px left of the line.
      final todayX = tester.getRect(find.text('Today')).left - 5 + 18;
      for (final f in dates.evaluate()) {
        final text = (f.widget as Text).data!;
        if (!text.startsWith('last ')) continue;
        expect(tester.getRect(find.byWidget(f.widget)).left,
            greaterThan(todayX), reason: text);
      }
      // The count is in the gutter, with the status.
      expect(find.text('Active · 11 sessions'), findsOneWidget);
      expect(find.text('Closed · 17 sessions'), findsOneWidget);
      expect(find.text('Upcoming'), findsNWidgets(2));
      expect(find.textContaining('lasts until about'), findsOneWidget);
      expect(find.textContaining('more than is left'), findsOneWidget);
      expect(find.textContaining('Left on open POs'), findsNWidgets(2));
      expect(find.textContaining('worst case'), findsWidgets);
      expect(find.text('Today'), findsOneWidget);
      // The next PO: the ask, when, and the working, in one panel only.
      expect(find.text('NEXT PO'), findsOneWidget);
      expect(find.text('₹55,00,000'), findsOneWidget);
      expect(find.text('to raise by ~13 Apr 2027'), findsOneWidget);
      expect(find.text('Bayon + Sierra EV, ₹24.9L each'), findsOneWidget);
      expect(find.text('₹54,14,859'), findsOneWidget);
      expect(find.textContaining('Sooner if Bayon or Sierra EV arrives first'), findsOneWidget);
    });
  }

  test('the working for a PO request email', () {
    final now = DateTime(2026, 12, 8);
    final b = _budget(now);
    final text = nextPoRequestText(
        PoForecast.build(budget: b, upcoming: const ['Hyundai Bayon', 'Tata Sierra EV']), b);
    expect(text.split('\n'), [
      'Next NATRAX track & workshop PO: estimate from TrackLog, 8 Dec 2026',
      'Running programmes, 6 months at ₹9,18,783 a month (Sep–Nov 2026 average): ₹55,12,700',
      'Hyundai Bayon and Tata Sierra EV: 2 × ₹24,91,800 per vehicle campaign: ₹49,83,600',
      'Less free on the open POs once the work already logged is billed: −₹50,81,441',
      'Shortfall ₹54,14,859, so PO value sought ₹55,00,000 (before GST; nil under SEZ / LUT)',
      'Raise by about 13 Apr 2027, 6 weeks before the open POs run out at today\'s rate '
          '(about 25 May 2027), or before Hyundai Bayon or Tata Sierra EV arrives if that is sooner.',
    ]);
  });

  testWidgets('a year on, the axis keeps to the last twelve months', (tester) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final later = DateTime(2027, 9, 15);
    final timeline = _timeline(later);
    expect(timeline.from, DateTime(2026, 10));
    // 470px is the plot at the narrowest side-by-side layout.
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 470 + 176 + 36,
            child: ProgrammeTimelinePanel(timeline: timeline, accentFor: _accent),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    // Mahindra EV's March-April months are before the axis and not drawn;
    // its stray late-October day is, and the row still says when it ended.
    expect(find.text('ended Oct \'26'), findsOneWidget);
    expect(find.text('Closed · 17 sessions'), findsOneWidget);
  });

  testWidgets('the PO meter never overflows, even with a sliver part', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final b = PoBudget.build(
      pos: [
        {'po_number': 'P', 'total_po_value': 1000000, 'tax_amount': 0,
         'category': 'track_booking', 'po_status': 'active'},
      ],
      invoices: const [PoInvoice(poNumber: 'P', total: 997000, periodMonth: '2026-10')],
      natraxByMonth: const {'2026-11': 2000},
      now: DateTime(2026, 12, 8),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Center(child: SizedBox(width: 400, child: PoBudgetPanel(budget: b)))),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  test('months by name', () {
    expect(monthRunsText(['2026-11', '2026-12']), 'Nov–Dec 2026');
    expect(monthRunsText(['2026-12', '2026-08', '2026-11']), 'Aug, Nov–Dec 2026');
    expect(monthRunsText(['2026-12', '2027-01']), 'Dec 2026–Jan 2027');
    expect(monthRunsText(['2026-10']), 'Oct 2026');
    expect(monthRunsText(['2026-01', '2026-03', '2026-05', '2026-07']),
        '4 months, oldest Jan 2026');
    expect(monthRunsText(const []), '');
  });

  for (final cardWidth in [280.0, 360.0, 470.0]) {
    testWidgets('spend trend row fits a ${cardWidth.toInt()} px card', (tester) async {
      tester.view.physicalSize = const Size(1600, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final live = SpendTrend.of(
          {'2026-08': 115475, '2026-09': 450400, '2026-10': 346775, '2026-11': 653925, '2026-12': 159000},
          now: now, live: true);
      final closed = SpendTrend.of(
          {'2026-03': 188000, '2026-04': 1116000, '2026-05': 173500, '2026-11': 7200},
          now: now, live: false);
      final empty = SpendTrend.of(const {}, now: now, live: true);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: cardWidth - 36, // the card's 18px side padding
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                SpendTrendRow(trend: live, accent: const Color(0xFF9BC53D)),
                SpendTrendRow(trend: closed, accent: const Color(0xFFE8002D)),
                SpendTrendRow(
                    trend: empty,
                    accent: const Color(0xFFB794F6),
                    emptyText: 'No spend yet. It starts when the vehicle arrives.'),
              ]),
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('in Nov'), findsOneWidget);
      expect(find.textContaining('peak, Apr'), findsOneWidget);
      expect(find.textContaining('89% vs Oct'), findsOneWidget);
      // The second line is chosen to fit, never cut off with an ellipsis.
      for (final e in find
          .descendant(of: find.byType(FittedCaption), matching: find.byType(RichText))
          .evaluate()) {
        final p = e.renderObject! as RenderParagraph;
        expect(p.didExceedMaxLines, isFalse, reason: p.text.toPlainText());
      }
    });
  }
}
