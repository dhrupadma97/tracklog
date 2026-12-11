import 'dart:async';

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:tracklog/presentation/approvals_screen/approval_card.dart';
import 'package:tracklog/presentation/approvals_screen/approvals_backend.dart';
import 'package:tracklog/presentation/approvals_screen/approvals_screen.dart';
import 'package:tracklog/presentation/approvals_screen/approvals_style.dart';
import 'package:tracklog/presentation/approvals_screen/approvals_technicians.dart' show kAccessAsks, kAccessNote;
import 'package:tracklog/presentation/approvals_screen/field_account_guard.dart';
import 'package:tracklog/services/field_submission.dart';
import 'package:tracklog/services/field_submission_service.dart' show ApprovalContext, FieldActivity, FieldUser;
import 'package:tracklog/services/muster_service.dart';
import 'package:tracklog/theme/app_theme.dart';

/// Approvals (9 Dec 2026): the owner's side of the field apps, with prices.
/// Laid out at phone and desktop sizes; the money shown is FieldMergePlan's.

final _now = DateTime(2026, 12, 9, 10);
final _day = DateTime(2026, 12, 9);

FieldSubmission _sub({String id = 's1', DateTime? day, String? programme = 'Tata Harrier EV PoC'}) =>
    FieldSubmission(
      id: id,
      clientId: 'c-$id',
      entryDate: day ?? _day,
      projectName: programme,
      payload: const FieldPayload(
        people: [
          FieldPerson('Ravi Kumar', timeIn: '08:30', timeOut: '17:30'),
          FieldPerson('Suresh Patel', timeIn: '09:00', timeOut: '17:00'),
        ],
        workshop: true,
        services: [FieldService('S16', count: 3), FieldService('S10', kwh: 42.5)],
        items: [FieldItem(kRimsRentalItem, quantity: 4)],
        note: 'Tyres changed on the Harrier',
      ),
      submittedName: 'Ravi Kumar',
      submittedEmail: 'ravi@example.com',
      submittedAt: DateTime.utc(2026, 12, 9, 12, 40),
    );

class FakeApprovals implements ApprovalsBackend {
  bool writer = true;
  final _pending = ValueNotifier<int>(0);
  List<FieldSubmission> waitingList = [_sub()];
  List<FieldSubmission> decidedList = [];
  Object? waitingError;
  ApprovalContext ctx = (manpowerPo: '8242399275', manpowerRatePerDay: 1800.0, existing: <MusterDay>[], alreadyPresent: const <String, String?>{});
  Object? approveError;
  Map<String, dynamic> result = {
    'muster_rows': 2,
    'service_lines': 2,
    'other_entries': 1,
    'people': 2,
    'new_names': 0,
  };
  final approvals = <({FieldSubmission sub, FieldMergePlan plan, String? note, bool dryRun})>[];
  final rejections = <(String, String)>[];
  List<FieldUser> users = [
    // A name-only sign-in (no email), and the older email accounts.
    FieldUser(
        id: 'u-mohan',
        userId: 'auth-mohan',
        displayName: 'Mohan Lal',
        phone: '98765 43210',
        requestedAt: DateTime(2026, 12, 8)),
    FieldUser(
        id: 'u-ravi',
        email: 'ravi@example.com',
        displayName: 'Ravi Kumar',
        status: 'approved',
        requestedAt: DateTime(2026, 12, 1)),
    FieldUser(id: 'u-old', email: 'old@example.com', status: 'blocked', requestedAt: DateTime(2026, 11, 1)),
  ];
  List<String> rosterNames = ['Ravi Kumar', 'Suresh Patel'];

  /// (row id, approve?) per Approve / Block tap.
  final decisions = <(String, bool)>[];
  final added = <String>[];
  final hidden = <String>[];

  @override
  Future<bool> canWrite() async => writer;
  @override
  ValueListenable<int> get pendingCount => _pending;

  @override
  Future<List<FieldSubmission>> waiting() async {
    if (waitingError != null) throw waitingError!;
    _pending.value = waitingList.length;
    return List.of(waitingList);
  }

  @override
  Future<List<FieldSubmission>> decided() async => List.of(decidedList);

  @override
  Future<ApprovalContext> contextFor(DateTime day) async => ctx;

  @override
  Future<Map<String, dynamic>> approve(FieldSubmission sub, FieldMergePlan plan,
      {String? note, bool dryRun = false}) async {
    approvals.add((sub: sub, plan: plan, note: note, dryRun: dryRun));
    if (approveError != null) throw approveError!;
    if (!dryRun) waitingList.removeWhere((s) => s.id == sub.id);
    return {...result, if (dryRun) 'dry_run': true};
  }

  @override
  Future<void> reject(FieldSubmission sub, String reason) async {
    rejections.add((sub.id!, reason));
    waitingList.removeWhere((s) => s.id == sub.id);
  }

  @override
  Future<List<FieldUser>> fieldUsers() async {
    if (usersError != null) throw usersError!;
    return users;
  }

  Map<String, FieldActivity> activity = {};
  @override
  Future<Map<String, FieldActivity>> fieldActivity() async => activity;

  Object? usersError;
  @override
  Future<void> decideFieldUser(String id, {required bool approve}) async {
    decisions.add((id, approve));
    final i = users.indexWhere((u) => u.id == id);
    if (i < 0) return;
    final u = users[i];
    users = [...users]
      ..[i] = FieldUser(
          id: u.id,
          userId: u.userId,
          email: u.email,
          displayName: u.displayName,
          phone: u.phone,
          status: approve ? 'approved' : 'blocked',
          requestedAt: u.requestedAt,
          decidedBy: 'owner@example.com',
          decidedAt: DateTime(2026, 12, 9, 10, 5));
  }
  @override
  Future<List<String>> roster() async => rosterNames;
  @override
  Future<void> addToRoster(String name) async => added.add(name);
  @override
  Future<void> hideFromRoster(String name) async => hidden.add(name);
}

const _sizes = [Size(360, 780), Size(412, 915), Size(1280, 900)];

Future<void> _settle(WidgetTester t, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pump(WidgetTester t, ApprovalsBackend b, Size size, {ThemeData? theme}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(MaterialApp(
    theme: theme ?? ThemeData.dark(useMaterial3: true),
    home: ApprovalsScreen(backend: b, clock: () => _now),
  ));
  await _settle(t);
}

Finder? _visibleList() {
  for (final k in ['waiting-list', 'decided-list', 'technicians-list']) {
    final f = find.descendant(of: find.byKey(Key(k)), matching: find.byType(Scrollable));
    if (f.evaluate().isNotEmpty) return f.first;
  }
  return null;
}

Future<Finder> _reveal(WidgetTester t, Finder f) async {
  final list = _visibleList();
  if (f.evaluate().isEmpty && list != null) {
    for (final dir in [-1.0, 1.0]) {
      for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
        final pos = t.state<ScrollableState>(list).position;
        if (dir < 0 ? pos.pixels >= pos.maxScrollExtent : pos.pixels <= 0) break;
        await t.drag(list, Offset(0, 250 * dir));
        await t.pump();
      }
    }
  }
  await t.ensureVisible(f);
  await t.pump();
  return f;
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await _reveal(t, f);
  await t.tap(f);
  await _settle(t, 4);
}

Future<void> _scrollThrough(WidgetTester t) async {
  final list = _visibleList();
  if (list == null) return;
  for (var i = 0; i < 40; i++) {
    final pos = t.state<ScrollableState>(list).position;
    if (pos.pixels >= pos.maxScrollExtent) break;
    await t.drag(list, const Offset(0, -300));
    await t.pump();
  }
}

String _text(WidgetTester t, String key) => t.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  // The owner's trial run (9 Dec 2026): entries from the trial field app.
  testWidgets('a trial entry is marked TRIAL, and approving it says nothing is added', (t) async {
    final s = _sub();
    final trial = FieldSubmission(
      id: s.id,
      clientId: s.clientId,
      entryDate: s.entryDate,
      projectName: s.projectName,
      payload: FieldPayload(people: s.payload.people, services: s.payload.services, trial: true),
      submittedName: s.submittedName,
      submittedAt: s.submittedAt,
    );
    final b = FakeApprovals()..waitingList = [trial];
    await _pump(t, b, const Size(390, 844));
    expect(await _reveal(t, find.byKey(const Key('card-trial'))), findsOneWidget);
    await _tap(t, find.byKey(const Key('approve')));
    expect(find.textContaining('Trial entry: nothing is added to the records'), findsOneWidget);
    await _tap(t, find.byKey(const Key('approve-confirm')));
    await _settle(t);
    expect(b.approvals.single.dryRun, isFalse);
    expect(find.textContaining('trial entry: nothing added to the records'), findsOneWidget);
    // In the Decided list, what was "saved" says nothing was.
    expect(mergedSummary({'muster_rows': 2, 'people': 2, 'trial': true}), 'nothing (trial entry)');
    expect(mergedSummary({'muster_rows': 2}), '2 muster days');
    // A real entry has no TRIAL mark.
    final real = FakeApprovals();
    await _pump(t, real, const Size(390, 844));
    expect(find.byKey(const Key('card-trial')), findsNothing);
  });

  for (final size in _sizes) {
    final label = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('a waiting entry: attendance, priced lines, total ($label)', (t) async {
      final b = FakeApprovals()
        ..ctx = (
          manpowerPo: '8242399275',
          manpowerRatePerDay: 1800.0,
          existing: [MusterDay(date: _day, headCount: 3, poNumber: '8242399275')],
          alreadyPresent: const <String, String?>{},
        )
        ..decidedList = [
          _sub(id: 'old', day: DateTime(2026, 12, 5)).copyWith(status: FieldStatus.approved),
        ];
      await _pump(t, b, size);
      // One entry and Mohan Lal's phone asking for access: both wait for the owner.
      expect(find.text('Waiting (2)'), findsOneWidget);
      expect(find.text('Technicians (1)'), findsOneWidget);
      // On a phone the request card is on top; the entry is below it.
      expect(await _reveal(t, find.text('Head count 2')), findsOneWidget);
      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(find.text('09:00 – 17:00'), findsOneWidget);

      // 2 × ₹1,800 manpower + ₹5,000 workshop (worst case) + 3 × ₹67.80
      // Bisleri + 42.5 kWh × ₹25 = ₹9,865.90; rims are a record, no cost.
      await _reveal(t, find.byKey(const Key('amount-manpower')));
      expect(_text(t, 'amount-manpower'), '₹3,600');
      expect(await _reveal(t, find.textContaining('replaces 3 already in the muster')), findsOneWidget);
      await _reveal(t, find.byKey(const Key('amount-workshop')));
      expect(_text(t, 'amount-workshop'), '₹5,000');
      expect(await _reveal(t, find.text('accrued · worst case')), findsOneWidget);
      await _reveal(t, find.byKey(const Key('amount-item:0')));
      expect(_text(t, 'amount-item:0'), 'no cost');
      await _reveal(t, find.byKey(const Key('plan-total')));
      expect(_text(t, 'plan-total'), '₹9,866');

      // Leaving the workshop out takes its ₹5,000 off.
      await _tap(t, find.byKey(const Key('tick-workshop')));
      await _reveal(t, find.byKey(const Key('plan-total')));
      expect(_text(t, 'plan-total'), '₹4,866');
      expect(await _reveal(t, find.text('left out')), findsOneWidget);

      await _scrollThrough(t);
      await t.tap(find.byKey(const Key('tab-decided')));
      await _settle(t);
      expect(find.byKey(const Key('decided-c-old')), findsOneWidget);
      await _scrollThrough(t);
      await _tap(t, find.byKey(const Key('tab-technicians')));
      await _settle(t);
      expect(await _reveal(t, find.text('Mohan Lal')), findsOneWidget);
      await _scrollThrough(t);
    });

    testWidgets('approve with a line left out ($label)', (t) async {
      final b = FakeApprovals();
      await _pump(t, b, size);
      await _tap(t, find.byKey(const Key('tick-workshop')));
      await _tap(t, find.byKey(const Key('approve')));
      expect(find.text('Adds ₹4,866 to the records.'), findsOneWidget);
      await t.enterText(find.byKey(const Key('approve-note')), 'OK');
      await _tap(t, find.byKey(const Key('approve-confirm')));
      await _settle(t);
      final a = b.approvals.single;
      expect(a.dryRun, isFalse);
      expect(a.note, 'OK');
      expect(a.plan.muster.map((m) => m['kind']), ['manpower']);
      expect(a.plan.lines.firstWhere((l) => l.key == 'workshop').leftOut, isTrue);
      expect(find.textContaining('Approved 9 Dec. Saved: 2 muster days'), findsOneWidget);
      // The entry is gone; Mohan Lal's phone still asks, so it is not "nothing waiting".
      expect(find.text('Waiting (1)'), findsOneWidget);
      expect(find.byKey(const Key('waiting-empty')), findsNothing);
      expect(find.byType(ApprovalCard), findsNothing);
      expect(find.byKey(const Key('ask-u-mohan')), findsOneWidget);
    });
  }

  // 9 Dec 2026: a phone signed in by name sat only on the Technicians tab,
  // with Waiting (0) saying nothing was waiting. Now it is on top of Waiting.
  for (final size in const [Size(360, 780), Size(390, 844), Size(1280, 900)]) {
    final label = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('a phone asking for access is on top of Waiting, counted, approved by id ($label)', (t) async {
      final b = FakeApprovals()
        ..users = [
          // As in the database: a name-only sign-in, no email, no phone.
          FieldUser(id: 'u-dhrupad', userId: 'auth-d', displayName: 'Dhrupad', requestedAt: DateTime(2026, 12, 9, 9)),
          FieldUser(id: 'u-ravi', email: 'ravi@example.com', displayName: 'Ravi Kumar', status: 'approved'),
        ];
      await _pump(t, b, size);
      expect(find.text('Waiting (2)'), findsOneWidget);
      expect(find.text('Technicians (1)'), findsOneWidget);
      expect(find.text('PHONES ASKING TO JOIN (1)'), findsOneWidget);
      expect(find.byKey(const Key('waiting-empty')), findsNothing);
      // The request is the first thing on the list; the entries come after it.
      final listTop = t.getTopLeft(find.byKey(const Key('waiting-list'))).dy;
      expect(t.getTopLeft(find.byKey(const Key('ask-u-dhrupad'))).dy, lessThan(listTop + 60));

      Finder inCard(Finder f) => find.descendant(of: find.byKey(const Key('ask-u-dhrupad')), matching: f);
      expect(inCard(find.text('Dhrupad')), findsOneWidget);
      expect(inCard(find.text('asked on 9 Dec 2026, 09:00')), findsOneWidget);
      expect(inCard(find.textContaining('@')), findsNothing);
      expect(inCard(find.textContaining('₹')), findsNothing);
      // Below it, the entry.
      final entries = await _reveal(t, find.text('ENTRIES (1)'));
      expect(entries, findsOneWidget);
      expect(await _reveal(t, find.byType(ApprovalCard)), findsOneWidget);

      await _tap(t, inCard(find.byKey(const Key('ask-approve-u-dhrupad'))));
      expect(b.decisions, [('u-dhrupad', true)]);
      expect(find.text('Dhrupad can now send entries from the field app.'), findsOneWidget);
      expect(find.byKey(const Key('ask-u-dhrupad')), findsNothing);
      expect(find.text('Waiting (1)'), findsOneWidget);
      expect(find.text('Technicians'), findsOneWidget);
      expect(find.byType(ApprovalCard), findsOneWidget, reason: 'the entry still waits');
      expect(b.approvals, isEmpty, reason: 'approving a phone approves no entry');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('only a phone waiting: not "nothing waiting"; Block, then it is', (t) async {
    final b = FakeApprovals()
      ..waitingList = []
      ..users = [FieldUser(id: 'u-x', displayName: 'Dhrupad', phone: '98765 43210', requestedAt: DateTime(2026, 12, 9))];
    await _pump(t, b, const Size(390, 844));
    expect(find.text('Waiting (1)'), findsOneWidget);
    expect(find.byKey(const Key('waiting-empty')), findsNothing);
    expect(find.text('ENTRIES (0)'), findsNothing);
    expect(find.text('98765 43210 · asked on 9 Dec 2026, 00:00'), findsOneWidget);
    await _tap(t, find.byKey(const Key('ask-block-u-x')));
    expect(b.decisions, [('u-x', false)]);
    expect(find.text('Dhrupad is blocked from the field app.'), findsOneWidget);
    expect(find.text('Waiting (0)'), findsOneWidget);
    expect(find.byKey(const Key('waiting-empty')), findsOneWidget);
  });

  // 11 Dec 2026, the owner: "why he sent approval and its description for
  // what - it should be there". Kuldeep's phone asked; the card said only
  // "wants to send entries", and once approved it was on no list but a name.
  for (final size in const [Size(360, 780), Size(1280, 900)]) {
    testWidgets('a phone request says what it is for; once approved it is in Decided, '
        'and Technicians says who approved and what was sent (${size.width.toInt()}×${size.height.toInt()})',
        (t) async {
      final b = FakeApprovals()
        ..waitingList = []
        ..users = [
          FieldUser(id: 'u-k', userId: 'auth-k', displayName: 'Kuldeep', requestedAt: DateTime(2026, 12, 9, 9, 41)),
        ];
      await _pump(t, b, size);
      Finder inCard(Finder f) => find.descendant(of: find.byKey(const Key('ask-u-k')), matching: f);
      expect(inCard(find.text('asked on 9 Dec 2026, 09:41')), findsOneWidget);
      expect(inCard(find.byKey(const Key('ask-what-u-k'))), findsOneWidget);
      for (final (_, text) in kAccessAsks) {
        expect(inCard(find.text(text)), findsOneWidget);
      }
      expect(inCard(find.text(kAccessNote)), findsOneWidget);
      expect(inCard(find.textContaining('₹')), findsNothing);

      await _tap(t, inCard(find.byKey(const Key('ask-approve-u-k'))));
      expect(b.decisions, [('u-k', true)]);

      await _tap(t, find.byKey(const Key('tab-decided')));
      await _settle(t);
      final row = find.byKey(const Key('decided-access-u-k'));
      expect(row, findsOneWidget);
      expect(find.descendant(of: row, matching: find.text("Kuldeep's phone")), findsOneWidget);
      expect(find.descendant(of: row, matching: find.text('Access approved')), findsOneWidget);
      expect(
          find.descendant(
              of: row,
              matching: find.text(
                  'asked on 9 Dec 2026, 09:41 · Approved on 9 Dec 2026, 10:05 by owner@example.com')),
          findsOneWidget);

      // Nothing sent yet, then two days (one waiting) and three items.
      await _tap(t, find.byKey(const Key('tab-technicians')));
      await _settle(t);
      expect(_text(t, 'user-decision-u-k'), 'Approved on 9 Dec 2026, 10:05 by owner@example.com');
      expect(_text(t, 'user-sent-u-k'), 'Nothing sent yet');
      b.activity = {
        'auth-k': FieldActivity(days: 2, waiting: 1, items: 3, lastSent: DateTime(2026, 12, 9, 18, 20)),
      };
      await t.fling(find.byKey(const Key('technicians-list')), const Offset(0, 400), 1000);
      await _settle(t, 20);
      expect(_text(t, 'user-sent-u-k'),
          '2 days sent (1 waiting for you) · 3 items logged · last day sent 9 Dec 2026, 18:20');
      expect(t.takeException(), isNull);
    });
  }

  // 11 Dec 2026: the list now reads again by itself every 30 s.
  testWidgets('a new entry shows by itself; the card being worked on keeps its ticks', (t) async {
    final b = FakeApprovals();
    await _pump(t, b, const Size(1280, 900));
    await _tap(t, find.byKey(const Key('tick-workshop')));
    await _reveal(t, find.byKey(const Key('plan-total')));
    expect(_text(t, 'plan-total'), '₹4,866');
    b.waitingList = [...b.waitingList, _sub(id: 's2', day: DateTime(2026, 12, 8))];
    await t.pump(const Duration(seconds: 31));
    await _settle(t);
    expect(find.text('Waiting (3)'), findsOneWidget); // 2 entries + Mohan Lal's phone
    expect(find.byType(ApprovalCard), findsNWidgets(2));
    await _reveal(t, find.byKey(const Key('plan-total')).first);
    expect(find.text('₹4,866'), findsOneWidget, reason: 'the workshop stays left out on the first card');
    expect(find.byKey(const Key('updated-at')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a phone asking shows by itself, without Reload', (t) async {
    final b = FakeApprovals()..users = [];
    await _pump(t, b, const Size(390, 844));
    expect(find.text('Waiting (1)'), findsOneWidget);
    b.users = [FieldUser(id: 'u-k', userId: 'auth-k', displayName: 'Kuldeep', requestedAt: DateTime(2026, 12, 9, 9, 41))];
    await t.pump(const Duration(seconds: 31));
    await _settle(t);
    expect(find.text('Waiting (2)'), findsOneWidget);
    expect(find.byKey(const Key('ask-u-k')), findsOneWidget);
  });

  testWidgets('nothing at all waiting: says so', (t) async {
    final b = FakeApprovals()
      ..waitingList = []
      ..users = [FieldUser(id: 'u-ravi', displayName: 'Ravi Kumar', status: 'approved')];
    await _pump(t, b, const Size(390, 844));
    expect(find.text('Waiting (0)'), findsOneWidget);
    expect(find.text('Technicians'), findsOneWidget);
    expect(find.byKey(const Key('waiting-empty')), findsOneWidget);
  });

  testWidgets('requests not readable: said, and never "nothing waiting"', (t) async {
    final b = FakeApprovals()
      ..waitingList = []
      ..usersError = Exception('SocketException: Failed host lookup');
    await _pump(t, b, const Size(390, 844));
    expect(find.byKey(const Key('asking-error')), findsOneWidget);
    expect(find.textContaining("Couldn't check for phones asking to join."), findsOneWidget);
    expect(find.byKey(const Key('waiting-empty')), findsNothing);
  });

  testWidgets('approved on the Technicians tab: the Waiting count follows', (t) async {
    final b = FakeApprovals();
    await _pump(t, b, const Size(1280, 900));
    expect(find.text('Waiting (2)'), findsOneWidget);
    await t.tap(find.byKey(const Key('tab-technicians')));
    await _settle(t);
    await _tap(t, find.byKey(const Key('approve-u-mohan')));
    expect(b.decisions, [('u-mohan', true)]);
    expect(find.text('Waiting (1)'), findsOneWidget);
    expect(find.text('Technicians'), findsOneWidget);
  });

  // TrackLog Admin is light (9 Dec 2026); the website stays dark.
  testWidgets('light theme at 390×844: fits, no cyan text, every colour readable', (t) async {
    final b = FakeApprovals()
      ..users = [
        FieldUser(id: 'u-dhrupad', displayName: 'Dhrupad', requestedAt: DateTime(2026, 12, 9)),
      ]
      ..decidedList = [
        _sub(id: 'old', day: DateTime(2026, 12, 5)).copyWith(status: FieldStatus.approved),
      ];
    await _pump(t, b, const Size(390, 844), theme: AppTheme.lightTheme);
    final c = ApColors.light;
    expect(t.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor, c.bg);
    for (final tab in ['tab-waiting', 'tab-decided', 'tab-technicians']) {
      await _tap(t, find.byKey(Key(tab)));
      await _settle(t);
      await _scrollThrough(t);
      await _settle(t); // cards that scrolled into view finish loading
      expect(t.takeException(), isNull, reason: 'no overflow on $tab');
      _expectReadable(t, on: c.surface, tab: tab);
    }
  });

  testWidgets('not approved needs a reason, which is passed on', (t) async {
    final b = FakeApprovals();
    await _pump(t, b, const Size(360, 780));
    await _tap(t, find.byKey(const Key('reject')));
    expect(t.widget<FilledButton>(find.byKey(const Key('reject-confirm'))).onPressed, isNull);
    await t.enterText(find.byKey(const Key('reject-reason')), 'Suresh was on leave that day');
    await t.pump();
    await _tap(t, find.byKey(const Key('reject-confirm')));
    await _settle(t);
    expect(b.rejections, [('s1', 'Suresh was on leave that day')]);
    expect(b.approvals, isEmpty);
  });

  testWidgets('a blocker turns Approve off and says why', (t) async {
    final b = FakeApprovals()..waitingList = [_sub(day: DateTime(2099, 1, 5))];
    await _pump(t, b, const Size(412, 915));
    expect(await _reveal(t, find.textContaining('is in the future')), findsOneWidget);
    await _reveal(t, find.byKey(const Key('approve')));
    expect(t.widget<FilledButton>(find.byKey(const Key('approve'))).onPressed, isNull);
  });

  // The owner, 10 Dec 2026, on cancelling MOICARS PO 8242443273: "dont book
  // the days consider as a pending and waiting for PO". No manpower PO with
  // days left no longer refuses the entry: the day is kept, waiting.
  testWidgets('no manpower PO with days left: the day is kept as waiting for a PO', (t) async {
    final b = FakeApprovals()
      ..ctx = (manpowerPo: null, manpowerRatePerDay: null, existing: <MusterDay>[], alreadyPresent: const <String, String?>{});
    await _pump(t, b, const Size(412, 915));
    expect(find.text('There is no manpower PO with days left to book the attendance on.'), findsNothing);
    expect(await _reveal(t, find.textContaining('kept as waiting for a PO')), findsOneWidget);
    await _reveal(t, find.byKey(const Key('approve')));
    expect(t.widget<FilledButton>(find.byKey(const Key('approve'))).onPressed, isNotNull);
    await _tap(t, find.byKey(const Key('approve')));
    await _tap(t, find.byKey(const Key('approve-confirm')));
    await _settle(t);
    // The manpower waits; the workshop day still goes on the track PO.
    final rows = b.approvals.single.plan.muster;
    expect(rows.where((r) => r['kind'] == 'manpower').single['po_number'], kWaitingForPo);
    expect(rows.where((r) => r['kind'] == 'workshop').single['po_number'], '8242390552');
  });

  testWidgets('check only: all lines would save, or the database error in plain words', (t) async {
    final b = FakeApprovals();
    await _pump(t, b, const Size(1280, 900));
    await _tap(t, find.byKey(const Key('check-only')));
    expect(b.approvals.single.dryRun, isTrue);
    expect(find.textContaining('All lines would save: 2 muster days'), findsOneWidget);
    expect(b.waitingList, hasLength(1)); // nothing changed

    b.approveError = const PostgrestException(
        message: 'new row for relation "manpower_muster" violates check constraint', code: '23514');
    await _tap(t, find.byKey(const Key('check-only')));
    expect(find.textContaining('The database refused one of the values'), findsOneWidget);
  });

  testWidgets('the approvals tables not there yet: said plainly, no crash', (t) async {
    final b = FakeApprovals()
      ..waitingError = const PostgrestException(
          message: "Could not find the table 'public.field_submissions' in the schema cache",
          code: 'PGRST205');
    await _pump(t, b, const Size(360, 780));
    expect(find.text("The approvals database update hasn't been applied yet."), findsOneWidget);
  });

  testWidgets('only writers can approve', (t) async {
    final b = FakeApprovals()..writer = false;
    await _pump(t, b, const Size(360, 780));
    expect(find.byKey(const Key('not-writer')), findsOneWidget);
    expect(find.byKey(const Key('tab-waiting')), findsNothing);
  });

  testWidgets('technicians: approve, block, add and hide names', (t) async {
    final b = FakeApprovals();
    await _pump(t, b, const Size(412, 915));
    await _tap(t, find.byKey(const Key('tab-technicians')));
    await _settle(t);
    await _tap(t, find.byKey(const Key('approve-u-mohan')));
    expect(b.decisions, [('u-mohan', true)]);
    await _tap(t, find.byKey(const Key('block-u-ravi')));
    expect(b.decisions.last, ('u-ravi', false));
    await _reveal(t, find.byKey(const Key('roster-new')));
    await t.enterText(find.byKey(const Key('roster-new')), '  Mohan  Lal ');
    await _tap(t, find.byKey(const Key('roster-add')));
    expect(b.added, ['Mohan Lal']);
    final chip = find.byKey(const Key('roster-Suresh Patel'));
    await _reveal(t, chip);
    await t.tap(find.descendant(of: chip, matching: find.byIcon(Icons.visibility_off_outlined)));
    await _settle(t);
    expect(b.hidden, ['Suresh Patel']);
  });

  for (final size in const [Size(360, 780), Size(1280, 900)]) {
    testWidgets('technicians: name, phone, "asked on"; email only if there; decided by row id '
        '(${size.width.toInt()}×${size.height.toInt()})', (t) async {
      final b = FakeApprovals()
        ..users = [
          // The same name twice: a reinstall asks again from the same phone.
          FieldUser(id: 'u-mohan', userId: 'auth-1', displayName: 'Mohan Lal', phone: '98765 43210',
              requestedAt: DateTime(2026, 12, 8)),
          FieldUser(id: 'u-mohan-2', userId: 'auth-2', displayName: 'Mohan Lal', requestedAt: DateTime(2026, 12, 9)),
          FieldUser(id: 'u-ravi', email: 'ravi@example.com', displayName: 'Ravi Kumar', status: 'approved',
              requestedAt: DateTime(2026, 12, 1)),
        ];
      await _pump(t, b, size);
      // At 360 wide the tab bar scrolls: bring the tab on screen first.
      await _tap(t, find.byKey(const Key('tab-technicians')));
      await _settle(t);

      Finder inRow(String id, Finder f) => find.descendant(of: find.byKey(Key('user-$id')), matching: f);
      expect(inRow('u-mohan', find.text('Mohan Lal')), findsOneWidget);
      expect(inRow('u-mohan', find.text('98765 43210 · asked on 8 Dec 2026, 00:00')), findsOneWidget);
      expect(inRow('u-mohan-2', find.text('asked on 9 Dec 2026, 00:00')), findsOneWidget);
      // No email for a name-only sign-in; shown for an older email account.
      expect(inRow('u-mohan', find.textContaining('@')), findsNothing);
      expect(inRow('u-ravi', find.text('asked on 1 Dec 2026, 00:00 · ravi@example.com')), findsOneWidget);

      // Approve acts on that one request only, by its id.
      await _tap(t, find.byKey(const Key('approve-u-mohan-2')));
      expect(b.decisions, [('u-mohan-2', true)]);
      expect(find.textContaining('Mohan Lal can now send entries'), findsOneWidget);
      expect(await _reveal(t, find.byKey(const Key('approve-u-mohan'))), findsOneWidget);
      await _tap(t, find.byKey(const Key('block-u-mohan')));
      expect(b.decisions.last, ('u-mohan', false));
      expect(await _reveal(t, find.byKey(const Key('unblock-u-mohan'))), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  group('website guard', () {
    setUp(FieldAccountGuard.resetCache);

    Future<void> pumpGuard(WidgetTester t, {required String? user, required bool fieldOnly, VoidCallback? out}) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(MaterialApp(
        home: FieldAccountGuard(
          currentUserId: () => user,
          check: () async => fieldOnly,
          signOut: () async => out?.call(),
          child: const Scaffold(body: Text('TrackLog figures')),
        ),
      ));
      await _settle(t, 3);
    }

    testWidgets('a technician account sees the field-app page, with Sign out', (t) async {
      var signedOut = false;
      await pumpGuard(t, user: 'u1', fieldOnly: true, out: () => signedOut = true);
      expect(find.byKey(const Key('field-only-page')), findsOneWidget);
      expect(find.text('This account is for the TrackLog Field app'), findsOneWidget);
      expect(find.text('TrackLog figures'), findsNothing);
      await t.tap(find.byKey(const Key('field-only-sign-out')));
      await _settle(t, 3);
      expect(signedOut, isTrue);
    });

    testWidgets('writers and managers pass straight through', (t) async {
      await pumpGuard(t, user: 'u2', fieldOnly: false);
      expect(find.text('TrackLog figures'), findsOneWidget);
      expect(find.byKey(const Key('field-only-page')), findsNothing);
    });

    testWidgets('signed out: nothing to guard', (t) async {
      await pumpGuard(t, user: null, fieldOnly: true);
      expect(find.text('TrackLog figures'), findsOneWidget);
    });

    testWidgets('wrapping a StatefulShellRoute (as app_routes.dart does): tabs still work', (t) async {
      final done = Completer<bool>();
      final router = GoRouter(initialLocation: '/a', routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => FieldAccountGuard(
            currentUserId: () => 'u4',
            check: () => done.future,
            child: Scaffold(
              body: shell,
              bottomNavigationBar: TextButton(
                  key: const Key('go-b'), onPressed: () => shell.goBranch(1), child: const Text('B')),
            ),
          ),
          branches: [
            StatefulShellBranch(routes: [GoRoute(path: '/a', builder: (_, __) => const Text('Page A'))]),
            StatefulShellBranch(routes: [GoRoute(path: '/b', builder: (_, __) => const Text('Page B'))]),
          ],
        ),
      ]);
      addTearDown(router.dispose);
      await t.pumpWidget(MaterialApp.router(routerConfig: router));
      await t.pump();
      // Still asking: the waiting page, not the tabs.
      expect(find.text('Page A'), findsNothing);
      done.complete(false);
      await _settle(t, 3);
      expect(find.text('Page A'), findsOneWidget);
      await t.tap(find.byKey(const Key('go-b')));
      await _settle(t, 3);
      expect(find.text('Page B'), findsOneWidget);
    });

    testWidgets('a failed check lets the account through (fails open)', (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(MaterialApp(
        home: FieldAccountGuard(
          currentUserId: () => 'u3',
          check: () async => throw Exception('SocketException: Failed host lookup'),
          child: const Scaffold(body: Text('TrackLog figures')),
        ),
      ));
      await _settle(t, 3);
      expect(find.text('TrackLog figures'), findsOneWidget);
    });
  });

  test('errors in plain words', () {
    expect(approvalsErrorText(const PostgrestException(message: 'relation "public.field_submissions" does not exist', code: '42P01')),
        "The approvals database update hasn't been applied yet.");
    expect(approvalsErrorText(const PostgrestException(message: 'Could not find the function public.approve_field_submission', code: 'PGRST202')),
        "The approvals database update hasn't been applied yet.");
    expect(approvalsErrorText(const PostgrestException(message: 'This entry is already approved', code: 'P0001')),
        startsWith('This entry has already been decided'));
    expect(approvalsErrorText(const PostgrestException(message: 'Only a TrackLog writer can approve field entries', code: '42501')),
        startsWith("This account isn't allowed"));
    expect(approvalsErrorText(Exception('SocketException: Failed host lookup')),
        'No connection. Check the internet and try again.');
    expect(approvalsErrorText(StateError('The date 2026-12-10 is in the future.')),
        'The date 2026-12-10 is in the future.');
    expect(mergedSummary({'muster_rows': 1, 'service_lines': 2, 'people': 1, 'new_names': 1}),
        '1 muster day · 2 service lines · 1 person on the attendance list · 1 new name');
  });
}

double _ratio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

/// Every text colour on screen reaches 4.5:1 on white and on the page
/// colour, and none is the bright cyan; icons reach 3:1 (the bar for
/// graphics). Text on a filled button or in a snackbar sits on its own dark
/// fill, so it is left out.
void _expectReadable(WidgetTester t, {required Color on, required String tab}) {
  final page = ApColors.light.bg;
  final onFill = <Element>{
    for (final type in [FilledButton, SnackBar])
      ...find.descendant(of: find.byType(type), matching: find.byType(RichText)).evaluate(),
  };
  final icons = find.descendant(of: find.byType(Icon), matching: find.byType(RichText)).evaluate().toSet();
  var checked = 0;
  for (final e in find.byType(RichText).evaluate()) {
    if (onFill.contains(e)) continue;
    final need = icons.contains(e) ? 3.0 : 4.5;
    final rt = e.widget as RichText;
    rt.text.visitChildren((span) {
      final c = span.style?.color;
      if (c == null) return true;
      final text = span.toPlainText();
      expect(c, isNot(AppTheme.primary), reason: '"$text" on $tab is the bright cyan');
      for (final bg in [on, page]) {
        expect(_ratio(Color.alphaBlend(c, bg), bg), greaterThanOrEqualTo(need),
            reason: '"$text" on $tab: ${_ratio(Color.alphaBlend(c, bg), bg).toStringAsFixed(2)}:1');
      }
      checked++;
      return true;
    });
  }
  expect(checked, greaterThan(3), reason: 'texts checked on $tab');
}
