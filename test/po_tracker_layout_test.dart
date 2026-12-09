import 'package:tracklog/core/app_export.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/po_tracker_screen/po_card.dart';
import 'package:tracklog/presentation/po_tracker_screen/po_summary_tiles.dart';
import 'package:tracklog/presentation/po_tracker_screen/po_tracker_figures.dart';
import 'package:tracklog/presentation/session_history_screen/dashboard_panels.dart';
import 'package:tracklog/services/dashboard_insights.dart';
import 'package:tracklog/services/invoice_service.dart';
import 'package:tracklog/services/muster_service.dart';

/// The PO Tracker's top half, laid out as the screen lays it out: a 220 px
/// rail, 20 px padding, the two tiles, then Manpower and Track & Workshop
/// side by side. The screen itself reads Supabase in initState, so the
/// pieces are pumped here with rows shaped like the real ones (9 Dec 2026).
/// Overflow only shows up in widget tests, and the test font is about 1 em
/// a glyph, wider than Space Grotesk, so passing here is the pessimistic case.

final _now = DateTime(2026, 12, 9);

final _pos = <Map<String, dynamic>>[
  {
    'po_number': '8242356330', 'category': 'manpower', 'po_status': 'used',
    'total_po_value': 68400, 'tax_amount': 0,
    'vendor_name': 'MOICARS Engineering Services Private Limited',
    'description': 'Manpower for tyre testing at NATRAX, 38 man-days',
    'issued_by': 'Goodyear SATL', 'delivery_date': '2026-08-31',
  },
  {
    'po_number': '8242399275', 'category': 'manpower', 'po_status': 'active',
    'total_po_value': 108000, 'tax_amount': 19440,
    'vendor_name': 'MOICARS Engineering Services Private Limited',
    'description': 'Manpower — test drivers and technicians for the Tata and '
        'Mahindra programmes at NATRAX Indore, 60 man-days at the day rate',
    'issued_by': 'Goodyear SATL', 'delivery_date': '2027-03-31',
    'storage_path': 'po/8242399275.pdf',
  },
  {
    'po_number': '8242443273', 'category': 'manpower', 'po_status': 'upcoming',
    'total_po_value': 180000, 'tax_amount': 0, 'tax_pending': true,
    'vendor_name': 'MOICARS Engineering Services Private Limited',
    'description': 'Next manpower PO', 'issued_by': 'GTCI',
  },
  {
    'po_number': '8242300001', 'category': 'track_booking', 'po_status': 'used',
    'total_po_value': 1799712, 'tax_amount': 0,
    'vendor_name': 'NATRAX (National Automotive Test Tracks), Indore',
    'description': 'Track usage, Mahindra EV PoC', 'issued_by': 'GTCI',
  },
  {
    'po_number': '8242348442', 'category': 'track_booking', 'po_status': 'active',
    'total_po_value': 2247163, 'tax_amount': 0,
    'vendor_name': 'NATRAX (National Automotive Test Tracks), Indore',
    'description': 'Track booking', 'issued_by': 'GTCI', 'delivery_date': '2027-01-31',
  },
  {
    'po_number': '8242390552', 'category': 'track_booking', 'po_status': 'active',
    'total_po_value': 2491800, 'tax_amount': 0,
    'vendor_name': 'NATRAX (National Automotive Test Tracks), Indore',
    'description': 'Track & Workshop Booking — track time, workshop rental and '
        'the S01–S15 service lines, lumpsum on actuals',
    'issued_by': 'Goodyear SATL', 'delivery_date': '2027-06-30',
    'storage_path': 'po/8242390552.pdf',
  },
  {
    'po_number': '8242440093', 'category': 'track_booking', 'po_status': 'active',
    'total_po_value': 5000000, 'tax_amount': 0,
    'vendor_name': 'NATRAX (National Automotive Test Tracks), Indore',
    'description': 'Sized for the two vehicles expected in the window',
    'issued_by': 'GTCI', 'delivery_date': '2027-09-30',
  },
];

NatraxInvoice _inv(String no, String po, double total, {String? month, DateTime? date}) =>
    NatraxInvoice(
      id: no,
      invoiceNumber: no,
      projectName: 'Mahindra EV PoC',
      poNumber: po,
      periodMonth: month,
      invoiceDate: date,
      amountExclGst: total,
      totalAmount: total,
    );

final _invoices = [
  _inv('MOI/26-27/041', '8242356330', 34200, date: DateTime(2026, 7, 2)),
  _inv('MOI/26-27/058', '8242356330', 34200, date: DateTime(2026, 8, 4)),
  _inv('MOI/26-27/090', '8242399275', 18000, date: DateTime(2026, 10, 3)),
  _inv('INV/26-27/388', '8242300001', 1799712, month: '2026-05', date: DateTime(2026, 8, 19)),
  _inv('INV/26-27/467', '8242348442', 1923997, month: '2026-08', date: DateTime(2026, 9, 17)),
  _inv('INV/26-27/802', '8242390552', 772350, month: '2026-09', date: DateTime(2026, 10, 29)),
  _inv('INV/26-27/990', '8242390552', 1186050, month: '2026-10', date: DateTime(2026, 11, 27)),
];

const _manpower = [
  ManpowerPosition(
      poNumber: '8242356330', daysContracted: 38, ratePerDay: 1800,
      manDaysOpening: 28, manDaysMustered: 10, manDaysInvoiced: 38),
  ManpowerPosition(
      poNumber: '8242399275', daysContracted: 60, ratePerDay: 1800,
      manDaysOpening: 0, manDaysMustered: 22, manDaysInvoiced: 10),
  ManpowerPosition(
      poNumber: '8242443273', daysContracted: 0, ratePerDay: 0,
      manDaysOpening: 0, manDaysMustered: 0, manDaysInvoiced: 0),
];

const _workshop = [
  WorkshopPosition(poNumber: '8242390552', daysRecorded: 19, ratePerDay: 5000, poValue: 2491800),
];

PoBudget _budget() => PoBudget.build(
      pos: _pos,
      invoices: [
        for (final i in _invoices)
          PoInvoice(poNumber: i.poNumber!, total: i.totalAmount, periodMonth: i.periodMonth),
      ],
      natraxByMonth: const {
        '2026-09': 983900,
        '2026-10': 1147325,
        '2026-11': 625125,
        '2026-12': 150000,
      },
      workshopAccrualByMonth: const {'2026-11': 70000, '2026-12': 25000},
      now: _now,
    );

/// The screen's PO area, with the same open/used-up state it keeps.
class _Page extends StatefulWidget {
  final PoBudget? budget;
  final bool budgetLoading;
  const _Page({this.budget, this.budgetLoading = false});

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final _detail = <String>{};
  final _openUsedUp = <String>{};

  @override
  Widget build(BuildContext context) {
    final byPo = invoicesByPo(_invoices);
    final b = widget.budget;
    Widget card(Map<String, dynamic> po, {bool usedUp = false}) {
      final n = poNumberOf(po);
      return PoCard(
        po: po,
        invoices: byPo[n] ?? const [],
        manpower: _manpower.where((m) => m.poNumber == n).firstOrNull,
        workshop: _workshop.where((w) => w.poNumber == n).firstOrNull,
        isNextManpower: n == '8242399275',
        dim: usedUp,
        detailOpen: _detail.contains(n),
        onToggleDetail: () => setState(
            () => _detail.contains(n) ? _detail.remove(n) : _detail.add(n)),
        onEdit: () {},
        onOpenDocument: () {},
        onCollapse: usedUp ? () => setState(() => _openUsedUp.remove(n)) : null,
      );
    }

    Widget section(String title, String group, Color accent) {
      final split =
          splitOpenAndUsedUp(_pos.where((p) => poGroupOf(p) == group).toList(), byPo);
      return PoSection(
        title: title,
        subtitle: 'subtitle · ${split.open.length} open',
        accent: accent,
        icon: Icons.route_outlined,
        open: [for (final p in split.open) card(p)],
        usedUp: [
          for (final p in split.usedUp)
            _openUsedUp.contains(poNumberOf(p))
                ? card(p, usedUp: true)
                : PoUsedUpRow(
                    po: p,
                    invoiced: invoicedOn(byPo, poNumberOf(p)),
                    invoiceCount: (byPo[poNumberOf(p)] ?? const []).length,
                    onTap: () => setState(() => _openUsedUp.add(poNumberOf(p))),
                  ),
        ],
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      PoSummaryTiles(
        manpower: ManpowerSummary.build(
            pos: _pos, byPo: byPo, positions: _manpower, nextPo: '8242399275'),
        track: TrackSummary.build(pos: _pos, byPo: byPo, workshop: _workshop),
        budget: b,
        forecast: b == null
            ? null
            : PoForecast.build(budget: b, upcoming: const ['Hyundai Bayon', 'Tata Sierra EV']),
        budgetLoading: widget.budgetLoading,
        footnote: 'Left = each open PO\'s value less the invoices raised against it.',
      ),
      const SizedBox(height: 16),
      PoSectionsLayout(
        left: section('MANPOWER POs', 'manpower', kPoManpowerAccent),
        right: section('TRACK & WORKSHOP POs', 'track', kPoTrackAccent),
      ),
    ]);
  }
}

Widget _harness(Widget page) => MaterialApp(
      home: Scaffold(
        backgroundColor: const Color(0xFF050811),
        body: Row(children: [
          const SizedBox(width: 221), // the web rail and its divider
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
              child: page,
            ),
          ),
        ]),
      ),
    );

void _size(WidgetTester tester, Size s) {
  tester.view.physicalSize = s;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  for (final size in const [Size(1280, 900), Size(1536, 900), Size(1920, 1080)]) {
    final label = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('tiles and side-by-side POs lay out at $label', (tester) async {
      _size(tester, size);
      await tester.pumpWidget(_harness(_Page(budget: _budget())));
      // CountUp runs 900 ms once; nothing here repeats.
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      // The tiles: full Indian figures, and the shared budget's lines.
      expect(find.text('38 days left'), findsOneWidget);
      expect(find.text('₹58,56,566 left'), findsOneWidget);
      expect(find.textContaining('Nov–Dec 2026', findRichText: true), findsOneWidget);
      expect(find.text('₹7,75,125'), findsOneWidget);
      expect(find.text('incl. ₹95,000 workshop at ₹5,000 a day: accrued, worst case'),
          findsOneWidget);
      expect(find.text('₹50,81,441'), findsOneWidget);
      expect(find.text('Runs out about late May 2027, at ₹9,18,783 a month (Sep–Nov average).'),
          findsOneWidget);
      expect(find.text('₹55,00,000'), findsOneWidget);
      expect(find.text('raise by about 5 May 2027 (3 weeks before it runs out)'),
          findsOneWidget);
      expect(find.textContaining('worst case'), findsWidgets);
      // No lakh shorthand anywhere.
      expect(find.textContaining(RegExp(r'\d\.\d\dL\b')), findsNothing);

      // Side by side, tops level.
      final man = tester.getTopLeft(find.text('MANPOWER POs'));
      final track = tester.getTopLeft(find.text('TRACK & WORKSHOP POs'));
      expect(man.dx, lessThan(track.dx));
      expect(man.dy, track.dy);
      // Nothing runs off the right edge.
      for (final e in find.byType(PoCard).evaluate()) {
        expect(tester.getRect(find.byWidget(e.widget)).right,
            lessThanOrEqualTo(size.width - 20 + 0.5));
      }
      // Each tile is above its own column.
      // (The tile title comes first; the category chips also say MANPOWER.)
      expect(tester.getTopLeft(find.text('MANPOWER').first).dx, lessThan(track.dx));
      expect(tester.getTopLeft(find.text('TRACK & WORKSHOP')).dx,
          greaterThanOrEqualTo(track.dx - 1));

      // No blur, and no Opacity layer over the used-up POs.
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(Opacity), findsNothing);
    });

    testWidgets('used-up POs are one line until clicked, at $label', (tester) async {
      _size(tester, size);
      await tester.pumpWidget(_harness(_Page(budget: _budget())));
      await tester.pump(const Duration(seconds: 1));

      // Two used up (one per group), each a single line, no card.
      expect(find.byType(PoUsedUpRow), findsNWidgets(2));
      expect(find.text('PO # 8242300001'), findsNothing);
      for (final e in find.byType(PoUsedUpRow).evaluate()) {
        expect(tester.getSize(find.byWidget(e.widget)).height, lessThan(44));
      }
      expect(find.text('₹17,99,712 invoiced'), findsOneWidget);

      // Click: the full card, quieter, with a way back.
      await tester.ensureVisible(find.text('₹17,99,712 invoiced'));
      await tester.tap(find.text('₹17,99,712 invoiced'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text('PO # 8242300001'), findsOneWidget);
      expect(find.text('USED UP'), findsOneWidget);
      expect(find.byType(PoUsedUpRow), findsOneWidget);
      expect(find.byType(Opacity), findsNothing);

      // Its detail says it is used up. The opened card is the last one in
      // the track column, so its DETAIL is the last on the page.
      await tester.ensureVisible(find.text('DETAIL').last);
      await tester.tap(find.text('DETAIL').last);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text('Used up: nothing left to book against'), findsOneWidget);

      await tester.ensureVisible(find.byTooltip('Fold back to one line'));
      await tester.tap(find.byTooltip('Fold back to one line'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PoUsedUpRow), findsNWidgets(2));
    });

    testWidgets('an open card\'s detail lays out at $label', (tester) async {
      _size(tester, size);
      await tester.pumpWidget(_harness(_Page(budget: _budget())));
      await tester.pump(const Duration(seconds: 1));
      // Open every open PO's detail at once: the widest the page gets.
      for (var i = 0; i < 5; i++) {
        final closed = find.text('DETAIL');
        if (closed.evaluate().isEmpty) break;
        await tester.ensureVisible(closed.first);
        await tester.tap(closed.first);
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(tester.takeException(), isNull);
      expect(find.text('HIDE DETAIL'), findsNWidgets(5));
      expect(find.text('INV/26-27/802 · Sep'), findsOneWidget);
      expect(find.text('₹7,72,350'), findsWidgets);
      expect(
          find.text('Workshop: 19 days in the muster · ₹95,000 accrued at ₹5,000 a day, '
              'worst case'),
          findsOneWidget);
    });
  }

  testWidgets('Copy puts the Projects page\'s PO request text on the clipboard',
      (tester) async {
    _size(tester, const Size(1536, 900));
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final b = _budget();
    await tester.pumpWidget(_harness(_Page(budget: b)));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Copy'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(copied,
        nextPoRequestText(PoForecast.build(budget: b, upcoming: const ['Hyundai Bayon', 'Tata Sierra EV']), b));
    expect(find.text('Copied. Paste it into your PO request.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('while the budget loads, and if it fails, the tile says so', (tester) async {
    _size(tester, const Size(1280, 900));
    await tester.pumpWidget(_harness(const _Page(budgetLoading: true)));
    // The spinner repeats: pump, never pumpAndSettle.
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('Working out when the money runs out…'), findsOneWidget);
    expect(find.text('₹58,56,566 left'), findsOneWidget);
    expect(find.text('NEXT PO'), findsNothing);

    await tester.pumpWidget(_harness(const _Page()));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Run-out date and next PO not shown'), findsOneWidget);
  });
}
