import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tracklog/presentation/monthly_invoices_screen/analyser_figures.dart';
import 'package:tracklog/presentation/monthly_invoices_screen/analyser_reads.dart';
import 'package:tracklog/presentation/monthly_invoices_screen/analyser_widgets.dart';
import 'package:tracklog/presentation/monthly_invoices_screen/monthly_invoices_screen.dart';
import 'package:tracklog/services/muster_service.dart';
import 'package:tracklog/services/natrax_invoice_parser.dart';
import 'package:tracklog/services/project_manager.dart';

/// Rows shaped like the real tables on 9 Dec 2026: Mahindra ICE in Sep–Oct,
/// the Harrier in Nov–Dec, and old Mahindra EV rows with no project set in
/// a pinned month (April). Overflow only shows up in widget tests.
class _FakeReads extends AnalyserReads {
  _FakeReads();

  int chargeCalls = 0;

  static Map<String, dynamic> _s(String id, String project, String at,
          String code, int minutes, double cost, {String? notes}) =>
      {
        'id': id,
        'track_name': switch (code) {
          'T1' => 'High Speed Track',
          'T3W' => 'T3 Wet Braking Track',
          'T3D' => 'T3 Dry Braking Track',
          'T16' => 'General Road Track',
          _ => 'Other Services',
        },
        'track_code': code,
        'started_at': at,
        'duration_minutes': minutes,
        'total_cost': cost,
        'session_status': 'completed',
        'project_name': project,
        'notes': notes,
      };

  @override
  Future<List<Map<String, dynamic>>> sessions() async {
    final out = <Map<String, dynamic>>[];
    var n = 0;
    String id() => 's${n++}';
    for (final month in ['09', '10']) {
      for (var d = 1; d <= 28; d += 3) {
        final day = '2026-$month-${d.toString().padLeft(2, '0')}';
        out.add(_s(id(), 'Mahindra ICE PoC', '${day}T09:00:00', 'T3W', 125, 63000,
            notes: d == 4 ? 'Wet surface re-flooded twice' : null));
        out.add(_s(id(), 'Mahindra ICE PoC', '${day}T11:30:00', 'T3W', 45, 0));
        if (d % 2 == 0) {
          out.add(_s(id(), 'Mahindra ICE PoC', '${day}T14:00:00', 'T1', 54, 50000));
        }
        if (d % 5 == 0) {
          out.add(_s(id(), 'Mahindra ICE PoC', '${day}T16:00:00', 'T16', 24, 9000));
        }
        out.add(_s(id(), 'Mahindra ICE PoC', '${day}T18:00:00', 'MISC', 0, 0));
      }
    }
    for (final day in ['2026-11-04', '2026-11-05', '2026-12-02']) {
      out.add(_s(id(), 'Tata Harrier EV PoC', '${day}T10:00:00', 'T3W', 130, 63000));
      out.add(_s(id(), 'Tata Harrier EV PoC', '${day}T12:30:00', 'T3D', 30, 19000));
    }
    // Pinned month: Mahindra EV rows with no project set.
    out.add(_s(id(), '', '2026-04-07T10:00:00', 'T3W', 130, 63000));
    out.add(_s(id(), 'General', '2026-04-08T10:00:00', 'T3D', 36, 38000));
    return out;
  }

  @override
  Future<List<Map<String, dynamic>>> services(List<String> sessionIds) async {
    final rows = await sessions();
    return [
      for (final s in rows)
        if (s['track_code'] == 'MISC') ...[
          {
            'session_id': s['id'],
            'service_name': 'EV Charger (per unit)',
            'quantity': 40,
            'total_cost': 600
          },
          {
            'session_id': s['id'],
            'service_name': 'S08 Refreshment / Lunch',
            'quantity': 12,
            'total_cost': 1500
          },
        ],
    ];
  }

  @override
  Future<ProjectCharges> charges(String? project) async {
    chargeCalls++;
    switch ((project ?? '').toLowerCase()) {
      case '':
        return const ProjectCharges(
          manpowerByMonth: {'2026-09': 36000, '2026-10': 54000, '2026-11': 18000},
          workshopByMonth: {
            '2026-09': 100000,
            '2026-10': 110000,
            '2026-11': 60000,
            '2026-12': 25000,
          },
        );
      case 'mahindra ice poc':
        return const ProjectCharges(
          manpowerByMonth: {'2026-09': 36000, '2026-10': 54000},
          workshopByMonth: {'2026-09': 100000, '2026-10': 110000},
          manpowerUnpricedDays: 2,
        );
      case 'tata harrier ev poc':
        return const ProjectCharges(
          manpowerByMonth: {'2026-11': 18000},
          workshopByMonth: {'2026-11': 60000, '2026-12': 25000},
        );
      default:
        return ProjectCharges.none;
    }
  }

  @override
  Future<List<MusterDay>> musterDays() async => [
        for (var d = 1; d <= 20; d++)
          MusterDay(
            date: DateTime(2026, 9, d),
            headCount: 1,
            poNumber: '8242399275',
            projectName: 'Mahindra ICE PoC',
          ),
        for (var d = 1; d <= 20; d++)
          MusterDay(
            date: DateTime(2026, 9, d),
            headCount: 0,
            poNumber: '8242390552',
            projectName: 'Mahindra ICE PoC',
            kind: MusterKind.workshop,
          ),
      ];

  @override
  Future<List<Map<String, dynamic>>> adjustments() async => [
        {'month': '2026-09', 'amount': -1250, 'reason': 'Round-off on INV/26-27/802'},
      ];

  @override
  Future<List<Map<String, dynamic>>> invoiceLines() async => [
        {
          'month': '2026-09',
          'line_key': 'workshop',
          'invoiced': 55000,
          'note': 'From INV/26-27/802: Workshop Rental',
        },
        {
          'month': '2026-09',
          'line_key': 'track:Mahindra ICE PoC:T1',
          'invoiced': 248000,
          'note': '',
        },
      ];

  @override
  Future<Map<String, List<StoredInvoice>>> storedInvoices() async => {
        '2026-10': [
          const StoredInvoice(
            month: '2026-10',
            number: 'INV/26-27/1001',
            parsed: ParsedInvoice(
              invoiceNumber: 'INV/26-27/1001',
              lines: [
                ParsedInvoiceLine(
                    description: 'High Speed Track Testing (GVW< 3.5T)',
                    quantity: 10,
                    unit: 'Hrs',
                    amount: 250000),
                ParsedInvoiceLine(
                    description: 'Braking Track Testing (GVW < 3.5T) - WET',
                    quantity: 30,
                    unit: 'Hrs',
                    amount: 630000),
                ParsedInvoiceLine(
                    description: 'Workshop Rental', quantity: 11, amount: 55000),
                ParsedInvoiceLine(description: 'Round off', amount: 0.4),
              ],
            ),
          ),
        ],
      };
}

Future<_FakeReads> _pump(WidgetTester tester, Size size,
    {String project = 'Mahindra ICE PoC'}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final before = ProjectManager.instance.activeProject;
  ProjectManager.instance.setProject(project);
  addTearDown(() => ProjectManager.instance.setProject(before));
  final reads = _FakeReads();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Row(children: [
        // The web rail: 220 px and its 1 px border.
        const SizedBox(width: 221),
        Expanded(child: MonthlyInvoicesScreen(reads: reads)),
      ]),
    ),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
  // Entrance and count-up are one-shot; nothing on this page repeats.
  await tester.pumpAndSettle();
  return reads;
}

/// Scrolls both columns end to end, so every card is built and laid out.
Future<void> _scrollAll(WidgetTester tester) async {
  for (final key in ['analyser-left', 'analyser-right']) {
    final f = find.byKey(Key(key));
    if (f.evaluate().isEmpty) continue;
    for (final dy in [-500.0, 500.0]) {
      for (var i = 0; i < 10; i++) {
        await tester.drag(f, Offset(0, dy), warnIfMissed: false);
        await tester.pump();
      }
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final size in const [Size(1280, 900), Size(1536, 900), Size(1920, 1080)]) {
    testWidgets('lays out without overflow at ${size.width.toInt()}×${size.height.toInt()}',
        (tester) async {
      await _pump(tester, size);
      expect(find.byKey(const Key('analyser-kpis')), findsOneWidget);
      expect(find.text('OUR TOTAL'), findsOneWidget);
      expect(find.text('WORKSHOP DAYS'), findsOneWidget);
      expect(find.text('accrued · worst case'), findsOneWidget);
      expect(find.text('MAHINDRA ICE POC ONLY'), findsOneWidget);
      // Every programme is a chip in the header.
      for (final p in ['Mahindra EV PoC', 'Mahindra ICE PoC', 'Tata Harrier EV PoC']) {
        expect(find.text(p), findsWidgets);
      }
      await _scrollAll(tester);

      // October (newest ICE month) with nothing checked yet.
      for (final label in ['September 2026', 'All Months']) {
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
        await _scrollAll(tester);
      }
      await tester.tap(find.text('BY DATE'));
      await tester.pumpAndSettle();
      await _scrollAll(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('September: NATRAX figures are only the checked lines',
      (tester) async {
    await _pump(tester, const Size(1536, 900));
    await tester.tap(find.text('September 2026').first);
    await tester.pumpAndSettle();
    expect(find.text('WHOLE NATRAX ACCOUNT · SEPTEMBER 2026'), findsOneWidget);
    // Two lines checked: T1 and the accrued workshop.
    expect(find.textContaining('2 of '), findsWidgets);
    expect(find.textContaining('Our figure · not checked yet'), findsOneWidget);
    expect(find.text('Difference on checked lines (workshop left out)'),
        findsOneWidget);
    expect(find.textContaining('accrued is a worst case, not money owed'),
        findsOneWidget);
    expect(find.text('Workshop · accrued, worst case'), findsOneWidget);
    expect(find.textContaining('at ₹83 = \$1'), findsOneWidget);
    // 20 man-days and 20 workshop days in the muster for September.
    expect(find.text('20'), findsWidgets);
    // NATRAX: T1 ₹2,48,000 + workshop ₹55,000, checked lines only.
    expect(find.text('₹3,03,000'), findsWidgets);
    // Ours on T1: five 54-minute runs at ₹50,000 = ₹2,50,000, so +₹2,000.
    expect(find.text('+₹2,000'), findsWidgets);
    // Workshop: accrued ₹1,00,000 against ₹55,000 billed, shown apart.
    expect(find.text('+₹45,000'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Fill from invoice pre-fills and saves nothing', (tester) async {
    await _pump(tester, const Size(1536, 900));
    // October is the newest ICE month and has a stored invoice.
    final fill = find.byKey(const Key('analyser-fill'));
    await tester.scrollUntilVisible(fill, 300,
        scrollable: find
            .descendant(
                of: find.byKey(const Key('analyser-right')),
                matching: find.byType(Scrollable))
            .first);
    expect(find.text('Fill from invoice INV/26-27/1001'), findsOneWidget);
    await tester.tap(fill);
    await tester.pumpAndSettle();
    final banner = find.byKey(const Key('analyser-fill-banner'));
    expect(banner, findsOneWidget);
    // Scrolled into view by itself: the Fill button is below the lines.
    final viewport = tester.getRect(find.byKey(const Key('analyser-right')));
    expect(viewport.contains(tester.getCenter(find.text('Discard'))), isTrue);
    expect(find.descendant(of: banner, matching: find.textContaining('not saved yet')),
        findsOneWidget);
    // T1 and workshop are filled; the wet braking line is ICE's alone, so it
    // fills too; the round-off is left for the user.
    expect(find.text('Save 3 lines'), findsOneWidget);
    expect(find.textContaining('Round off — not recognised'), findsOneWidget);
    // The NATRAX column carries the invoice's figure, unsaved.
    expect(find.text('₹2,50,000'), findsWidgets);
    // Nothing was written: no save was attempted, so no save error either.
    expect(find.textContaining('Could not save'), findsNothing);
    expect(find.text('NATRAX INVOICED'), findsOneWidget);
    expect(find.text('no line checked yet'), findsOneWidget);

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(banner, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a chip switches the vehicle; only its charges are re-read',
      (tester) async {
    final reads = await _pump(tester, const Size(1280, 900));
    final before = reads.chargeCalls;
    await tester.tap(find.text('Tata Harrier EV PoC').first);
    await tester.pumpAndSettle();
    expect(find.text('TATA HARRIER EV POC ONLY'), findsOneWidget);
    expect(reads.chargeCalls, before + 1);
    // The Analyser's own choice: the programme picked elsewhere stays.
    expect(ProjectManager.instance.activeProject, 'Mahindra ICE PoC');
    expect(tester.takeException(), isNull);
  });

  test('a trend bar maps to its month (bars oldest first, tabs newest first)',
      () {
    expect(monthIndexForBar(0, 3), 2);
    expect(monthIndexForBar(2, 3), 0);
  });

  test('the doughnut repaints only when its figures change', () {
    DoughnutChartPainter p(List<double> v) => DoughnutChartPainter(
        values: v, colors: const [Color(0xFF00F3FF), Color(0xFFFFB547)]);
    expect(p([1, 2]).shouldRepaint(p([1, 2])), isFalse);
    expect(p([1, 2]).shouldRepaint(p([1, 3])), isTrue);
  });

  testWidgets('clicking a trend bar opens that month', (tester) async {
    await _pump(tester, const Size(1920, 1080));
    expect(find.text('WHOLE NATRAX ACCOUNT · OCTOBER 2026'), findsOneWidget);
    final chart = find.byKey(const Key('analyser-trend'));
    await tester.scrollUntilVisible(chart, 300,
        scrollable: find
            .descendant(
                of: find.byKey(const Key('analyser-left')),
                matching: find.byType(Scrollable))
            .first);
    await tester.pumpAndSettle();
    // Two ICE months, oldest first: September is the left bar. Bars are
    // spread evenly right of the 60 px axis labels.
    final r = tester.getRect(chart);
    const axis = 60.0, bar = 28.0, n = 2;
    final gap = (r.width - axis - n * bar) / (n + 1);
    await tester.tapAt(Offset(r.left + axis + gap + bar / 2, r.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('WHOLE NATRAX ACCOUNT · SEPTEMBER 2026'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pinned Mahindra EV month opens without overflow',
      (tester) async {
    await _pump(tester, const Size(1280, 900), project: 'Mahindra EV PoC');
    expect(find.text('MAHINDRA EV POC ONLY'), findsOneWidget);
    await _scrollAll(tester);
    expect(tester.takeException(), isNull);
  });
}
