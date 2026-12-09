import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Material through the app's own export, as the screen itself imports it.
import 'package:tracklog/core/app_export.dart';
import 'package:tracklog/presentation/manual_entry_screen/manual_entry_screen.dart';
import 'package:tracklog/services/project_manager.dart';

/// Manual Entry pumped whole, at desktop sizes, with the database replaced by
/// [ManualEntryTestHooks]. Overflow only shows up here (release builds hide
/// it), and the test font is about 1em a glyph, so this is pessimistic.
///
/// The web shell puts a 220 px rail beside every screen, so a 1280 px window
/// gives this screen 1060 px. Both are checked.

void _mockPlugins() {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => <String>['wifi']);
  messenger.setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
      MockStreamHandler.inline(onListen: (_, __) {}));
  SharedPreferences.setMockInitialValues({});
}

String _iso(DateTime d, int h, int m) => DateTime(d.year, d.month, d.day, h, m).toIso8601String();

Map<String, dynamic> _session(String id, String code, int mins, double cost,
        {String project = 'Mahindra ICE PoC', DateTime? day, int hour = 9}) =>
    {
      'id': id,
      'track_code': code,
      'track_name': code,
      'venue': 'NATRAX',
      'duration_minutes': mins,
      'total_cost': cost,
      'project_name': project,
      'session_status': 'completed',
      'notes': 'Manual entry',
      'started_at': _iso(day ?? DateTime.now(), hour, 0),
      'ended_at': _iso(day ?? DateTime.now(), hour, 0),
    };

Future<void> _pump(WidgetTester tester, Size window,
    {ManualEntryTestHooks? hooks, bool rail = true}) async {
  _mockPlugins();
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Row(children: [
      if (rail) const SizedBox(width: 220),
      Expanded(child: ManualEntryScreen(testHooks: hooks ?? ManualEntryTestHooks())),
    ]),
  ));
  await _settle(tester);
}

/// Lets the loads (plain futures here) land. No pumpAndSettle: a loading
/// spinner repeats.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _field(String label) => find.ancestor(
    of: find.text(label), matching: find.byType(TextField)).first;

/// The booking summary card, so a label like "Date" is read there and not
/// off the form's own Date box.
Finder _summary() => find
    .ancestor(of: find.text('BOOKING SUMMARY'), matching: find.byType(Column))
    .first;

/// The value text beside a summary row label.
String? _summaryValue(WidgetTester tester, String label) {
  final labelText = find.descendant(of: _summary(), matching: find.text(label)).first;
  final row = find.ancestor(of: labelText, matching: find.byType(Row)).first;
  final texts = find.descendant(of: row, matching: find.byType(Text)).evaluate().toList();
  return (texts.last.widget as Text).data;
}

/// Every layout error, with the widget that made it, rather than only the
/// first error's one-line summary (which is all takeException gives).
Future<List<String>> _layoutErrors(Future<void> Function() body) async {
  final errors = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (d) => errors.add(d.toString());
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  return errors;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => ProjectManager.instance.setProject('Mahindra ICE PoC'));

  for (final window in const [Size(1280, 900), Size(1536, 900), Size(1920, 1080)]) {
    for (final rail in [true, false]) {
      final name = '${window.width.toInt()}x${window.height.toInt()}${rail ? ' + rail' : ''}';
      testWidgets('lays out without overflow, both tabs, $name', (tester) async {
        final hooks = ManualEntryTestHooks(sessions: [
          _session('a', 'T3W', 70, 42000),
          _session('b', 'T3D', 45, 38000, hour: 11),
          _session('c', 'T7', 30, 15000, project: 'Tata Harrier EV PoC', hour: 12),
          _session('d', 'T1X', 60, 180000,
              day: DateTime.now().subtract(const Duration(days: 3))),
        ]);
        final errors = await _layoutErrors(() async {
          await _pump(tester, window, hooks: hooks, rail: rail);
          await tester.tap(find.textContaining('Add another run'));
          await _settle(tester);
          await tester.tap(find.text('OTHER SERVICES'));
          await _settle(tester);
          await tester.tap(find.text('TRACK SESSION'));
          await _settle(tester);
        });
        expect(errors, isEmpty);
        expect(tester.takeException(), isNull);

        // No blur layer per card any more.
        expect(find.byType(BackdropFilter), findsNothing);
        // The quieter tabs.
        expect(find.text('TRACK SESSION'), findsOneWidget);
        expect(find.text('OTHER SERVICES'), findsOneWidget);
        // Recently used tracks lead the grid.
        expect(find.text('RECENT'), findsOneWidget);

        // Save and the day's entries are on screen without scrolling.
        final save = tester.getRect(find.text('Save Track Session'));
        expect(save.bottom, lessThanOrEqualTo(window.height), reason: 'Save below the fold');
        final today = tester.getRect(find.text("Today's Entries"));
        expect(today.top, lessThan(window.height), reason: "Today's Entries below the fold");

        // (A second run was added above, and it still fit.)
        expect(find.text('Run 2 · 0h 30m'), findsOneWidget);

        await tester.tap(find.text('OTHER SERVICES'));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('SERVICE · RATE'), findsOneWidget);
        // Rows are compact now: most of the rate card is on one screen.
        final first = tester.getRect(find.text('Continuous Workshop Flat Rate'));
        final fourth = tester.getRect(find.text('Small Workshop 2-9'));
        expect((fourth.top - first.top) / 3, lessThan(64), reason: 'service rows are too tall');
        // Row 11 of 17 on screen at 900 px (the old cards showed four or five).
        expect(tester.getRect(find.text('Universal EV Charger')).bottom,
            lessThan(window.height), reason: 'row 11 should be on screen');
        // Bisleri at its invoice price, not ₹68.
        // Pinned to the list's element: a finder through the first row would
        // lose it as soon as that row scrolls away.
        final listElement = find
            .ancestor(of: find.text('Continuous Workshop Flat Rate'), matching: find.byType(Scrollable))
            .evaluate()
            .first;
        final list = find.byElementPredicate((e) => e == listElement);
        await tester.scrollUntilVisible(find.text('Bisleri Water 20L'), 200, scrollable: list);
        await _settle(tester);
        expect(find.textContaining('₹67.80'), findsOneWidget);
        expect(tester.takeException(), isNull);
        // No out-of-date tax wording anywhere on the tab.
        expect(find.textContaining('GST'), findsNothing);
        expect(find.text('Total cost'), findsOneWidget);
      });
    }
  }

  testWidgets('the summary follows the boxes as they are typed (bug 1)', (tester) async {
    await _pump(tester, const Size(1536, 900));
    // Opens with no slot and no duration — no more 1-hour slot beside 0h 0m.
    expect(_summaryValue(tester, 'Duration'), '0h 0m');
    final slot = _summaryValue(tester, 'Time')!;
    final ends = slot.split(' – ');
    expect(ends[0], ends[1]);
    expect(_summaryValue(tester, 'Total cost'), '—');

    await tester.enterText(_field('Hours'), '1');
    await tester.pump();
    await tester.enterText(_field('Min'), '30');
    await tester.pump();
    expect(_summaryValue(tester, 'Duration'), '1h 30m');
    expect(_summaryValue(tester, 'Total cost'), '₹42,000');
    expect(find.text('42,000'), findsOneWidget, reason: 'cost box, Indian grouping');

    await tester.enterText(_field('Hours'), '2');
    await tester.pump();
    await tester.enterText(_field('Min'), '5');
    await tester.pump();
    expect(_summaryValue(tester, 'Duration'), '2h 5m');
    expect(_summaryValue(tester, 'Total cost'), '₹63,000');
    // End follows the typed duration, so the slot is the one that saves.
    final slot2 = _summaryValue(tester, 'Time')!.split(' – ');
    expect(slot2[0], isNot(slot2[1]));
    expect(find.text('Day total 2h 5m → billed 3 h (NATRAX bill whole hours)'), findsOneWidget);

    // A typed cost shows in the summary at once too.
    await tester.enterText(_field('Cost'), '50000');
    await tester.pump();
    expect(_summaryValue(tester, 'Total cost'), '₹50,000');
    expect(find.text('Rate (your figure)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('billed-hours note states the hours charged (bug 2)', (tester) async {
    await _pump(tester, const Size(1536, 900));
    await tester.enterText(_field('Min'), '45');
    await tester.pump();
    expect(find.text('Day total 0h 45m → billed 2 h (2-hour minimum on T3W)'), findsOneWidget);
    expect(_summaryValue(tester, 'Total cost'), '₹42,000');

    await tester.enterText(_field('Min'), '0');
    await tester.enterText(_field('Hours'), '1');
    await tester.pump();
    expect(find.text('Day total 1h 0m → billed 2 h (2-hour minimum on T3W)'), findsOneWidget);

    await tester.enterText(_field('Hours'), '2');
    await tester.pump();
    expect(find.textContaining('Day total'), findsNothing, reason: '2 h logged, 2 h billed');
    expect(_summaryValue(tester, 'Total cost'), '₹42,000');
  });

  testWidgets('rates in Indian format; blocks are not hourly (bug 3)', (tester) async {
    await _pump(tester, const Size(1920, 1080));
    expect(find.text('₹21,000/h · min 2 h'), findsOneWidget);
    expect(find.text('₹15,000/h · min 1 h'), findsNWidgets(2)); // T7 and T11
    expect(find.text('₹1,80,000 per 2 h block'), findsOneWidget);
    expect(find.textContaining('/hr'), findsNothing);
    expect(find.textContaining('180000'), findsNothing);
    expect(_summaryValue(tester, 'Rate'), '₹21,000/h');
    expect(find.text('BY THE HOUR'), findsNothing); // a label with a caption
    expect(find.textContaining('BY THE HOUR'), findsOneWidget);
    expect(find.textContaining('MINIMUM OR BLOCK'), findsOneWidget);

    await tester.tap(find.text('T1X'));
    await _settle(tester);
    expect(_summaryValue(tester, 'Rate'), '₹1,80,000 per 2 h block');
    await tester.enterText(_field('Min'), '45');
    await tester.pump();
    expect(find.text('Day total 0h 45m → billed 2 h (exclusive is sold in 2-hour blocks)'),
        findsOneWidget);
    expect(_summaryValue(tester, 'Total cost'), '₹1,80,000');
  });

  testWidgets('no GST wording on the track tab (bug 4)', (tester) async {
    await _pump(tester, const Size(1536, 900));
    await tester.enterText(_field('Min'), '45');
    await tester.pump();
    expect(find.textContaining('GST'), findsNothing);
    expect(find.textContaining('Subtotal'), findsNothing);
    expect(find.textContaining('Grand Total'), findsNothing);
    expect(find.text('Total cost'), findsOneWidget);
  });

  testWidgets('what is already on the track that day, beside the duration (item 8)',
      (tester) async {
    final hooks = ManualEntryTestHooks(sessions: [
      _session('a', 'T3W', 70, 42000),
      // Another programme's T3W is its own day, not counted here.
      _session('b', 'T3W', 300, 105000, project: 'Tata Harrier EV PoC', hour: 13),
    ]);
    await _pump(tester, const Size(1536, 900), hooks: hooks);
    expect(find.text('Already on T3W today for this programme: 1h 10m, ₹42,000'), findsOneWidget);
    await tester.enterText(_field('Hours'), '1');
    await tester.pump();
    expect(
        find.text('Already on T3W today for this programme: 1h 10m, ₹42,000 · this entry adds ₹21,000'),
        findsOneWidget);
    expect(_summaryValue(tester, 'Total cost'), '₹21,000');
    expect(find.text('Day total 2h 10m → billed 3 h (NATRAX bill whole hours)'), findsOneWidget);

    // Switching programme re-scopes it.
    await tester.tap(find.text('Tata Harrier EV PoC').first);
    await _settle(tester);
    expect(
        find.text('Already on T3W today for this programme: 5h 0m, ₹1,05,000 · this entry adds ₹21,000'),
        findsOneWidget);
  });

  testWidgets('time picker opens on the keyboard entry', (tester) async {
    await _pump(tester, const Size(1536, 900));
    await tester.tap(find.widgetWithText(InputDecorator, 'Start'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    // Input mode: hour and minute are text boxes, not a clock face.
    expect(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)),
        findsNWidgets(2));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('Save keeps date, programme and track; saved row unchanged (item 9)',
      (tester) async {
    final hooks = ManualEntryTestHooks();
    await _pump(tester, const Size(1536, 900), hooks: hooks);

    // A past day, the way several tracks for one day get logged.
    await tester.tap(find.widgetWithText(InputDecorator, 'Date'));
    await tester.pumpAndSettle();
    final dialog = find.byType(Dialog);
    await tester.tap(find.descendant(of: dialog, matching: find.text('1')).first);
    await tester.tap(find.descendant(of: dialog, matching: find.text('OK')));
    await tester.pumpAndSettle();
    final now = DateTime.now();
    final picked = DateTime(now.year, now.month, 1);
    final dateText = _summaryValue(tester, 'Date');

    await tester.tap(find.text('T7'));
    await _settle(tester);
    await tester.enterText(_field('Hours'), '1');
    await tester.enterText(_field('Min'), '30');
    await tester.enterText(_field('Notes (optional)'), 'GPS lost');
    await tester.pump();
    expect(_summaryValue(tester, 'Total cost'), '₹30,000');

    await tester.tap(find.text('Save Track Session'));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    // What was saved: the same columns and values the old screen wrote.
    expect(hooks.inserted, hasLength(1));
    final rows = hooks.inserted.single;
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.keys.toSet(), {
      'engineer_id', 'track_code', 'track_name', 'venue', 'vehicle_category',
      'booking_type', 'session_status', 'started_at', 'ended_at',
      'duration_minutes', 'hourly_rate', 'total_cost', 'project_name', 'notes',
    });
    expect(row['engineer_id'], 'test-engineer');
    expect(row['track_code'], 'T7');
    expect(row['track_name'], 'Handling Track 4W (1.6km)');
    expect(row['venue'], 'NATRAX');
    expect(row['vehicle_category'], 'below_3_5t');
    expect(row['booking_type'], 'standard');
    expect(row['session_status'], 'completed');
    expect(row['duration_minutes'], 90);
    expect(row['hourly_rate'], 15000.0);
    expect(row['total_cost'], 30000.0);
    expect(row['project_name'], 'Mahindra ICE PoC');
    expect(row['notes'], 'Manual entry — GPS lost');
    final started = DateTime.parse(row['started_at'] as String);
    final ended = DateTime.parse(row['ended_at'] as String);
    expect(DateTime(started.year, started.month, started.day), picked);
    expect(ended.difference(started), const Duration(minutes: 90));

    // After the save: date, programme and track kept; times and notes clear.
    expect(_summaryValue(tester, 'Date'), dateText);
    expect(_summaryValue(tester, 'Track'), 'T7');
    expect(_summaryValue(tester, 'Project'), 'Mahindra ICE PoC');
    expect(_summaryValue(tester, 'Duration'), '0h 0m');
    expect(find.text('GPS lost'), findsNothing);
    // The next start is where that run ended.
    final slot = _summaryValue(tester, 'Time')!.split(' – ');
    expect(slot[0], slot[1]);
    // And the day now carries what was just saved.
    expect(find.textContaining('Already on T7 on ').evaluate().isNotEmpty ||
        find.textContaining('Already on T7 today').evaluate().isNotEmpty, isTrue);
    expect(find.textContaining('1h 30m, ₹30,000'), findsOneWidget);
  });

  testWidgets('two runs on T3W save the same split as before', (tester) async {
    final hooks = ManualEntryTestHooks();
    await _pump(tester, const Size(1536, 900), hooks: hooks);
    await tester.enterText(_field('Min'), '45');
    await tester.pump();
    await tester.tap(find.textContaining('Add another run'));
    await _settle(tester);
    // 45 + 30 min = 75 min: the day bills the 2-hour minimum, all of it on
    // the first run, and the second adds nothing.
    expect(_summaryValue(tester, 'Total cost'), '₹42,000');
    expect(find.text('42,000'), findsOneWidget);
    await tester.tap(find.text('Save Track Session'));
    await _settle(tester);
    final rows = hooks.inserted.single;
    expect(rows.map((r) => r['duration_minutes']), [45, 30]);
    expect(rows.map((r) => r['total_cost']), [42000.0, 0.0]);
    expect(rows.map((r) => r['hourly_rate']), [21000.0, 21000.0]);
    expect(rows.map((r) => r['notes']), ['Manual entry', 'Manual entry']);
    final s1 = DateTime.parse(rows[0]['started_at'] as String);
    final s2 = DateTime.parse(rows[1]['started_at'] as String);
    // Run 2 starts 15 min after run 1 ends, as _addRun always placed it.
    expect(s2.difference(s1), const Duration(minutes: 60));
  });

  testWidgets('a typed cost saves as before, note wording untouched', (tester) async {
    final hooks = ManualEntryTestHooks();
    await _pump(tester, const Size(1536, 900), hooks: hooks);
    await tester.tap(find.text('T7'));
    await _settle(tester);
    await tester.enterText(_field('Hours'), '1');
    await tester.enterText(_field('Min'), '30');
    await tester.pump();
    await tester.enterText(_field('Cost'), '50,000');
    await tester.pump();
    expect(find.textContaining('Your figure'), findsOneWidget);
    await tester.tap(find.text('Save Track Session'));
    await _settle(tester);
    final row = hooks.inserted.single.single;
    expect(row['total_cost'], 50000.0);
    expect(row['hourly_rate'], 33333.33);
    // Saved text: kept exactly as it was written before this change, so
    // DayEntriesService and the reconciler still read it.
    expect(row['notes'], 'Manual entry — cost typed in (card ₹15000/hr)');
  });

  testWidgets('a small desktop window (stacked layout) still lays out', (tester) async {
    final errors = await _layoutErrors(() async {
      await _pump(tester, const Size(1100, 800));
      await tester.tap(find.text('OTHER SERVICES'));
      await _settle(tester);
    });
    expect(errors, isEmpty);
    expect(find.text('SERVICE · RATE'), findsOneWidget);
  });
}
