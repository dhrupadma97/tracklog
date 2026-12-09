import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;
import 'package:tracklog/presentation/field_app/field_app.dart';
import 'package:tracklog/presentation/field_app/field_backend.dart';
import 'package:tracklog/presentation/field_app/field_strings.dart';
import 'package:tracklog/services/field_submission.dart';
import 'package:tracklog/services/field_submission_service.dart'
    show FieldAccess, FieldRefusal, FieldRefusalReason;
import 'package:tracklog/services/project_catalog.dart';

/// TrackLog Field, screen by screen, at phone sizes, in English and Hindi
/// (9 Dec 2026). Overflow only shows up in widget tests, and the test font
/// draws every character (Devanagari marks included) a full em wide, so
/// passing here is the pessimistic case.

final _now = DateTime(2026, 12, 9, 10);
final _today = DateTime(2026, 12, 9);

class FakeBackend implements FieldBackend {
  FakeBackend({this.signedIn = true, this.accessValue = FieldAccess.technician});

  bool signedIn;
  FieldAccess accessValue;
  bool online = true;
  @override
  String? email = 'ravi@example.com';
  @override
  String? accountName = 'Ravi Kumar';
  List<String> rosterNames = ['Ravi Kumar', 'Suresh Patel'];
  final server = <FieldSubmission>[];
  final box = <FieldSubmission>[];
  final sends = <FieldSubmission>[];
  final requests = <(String, String?)>[];
  final withdrawn = <String>[];
  String? resetFor;
  String? last;
  int flushes = 0;
  final _auth = StreamController<bool>.broadcast();
  final _count = ValueNotifier<int>(0);
  int _ids = 0;

  @override
  bool get isSignedIn => signedIn;
  @override
  Stream<bool> get signedInChanges => _auth.stream;
  @override
  Stream<void> get backOnline => const Stream.empty();

  @override
  Future<void> signIn(String email, String password) async {
    if (password == 'wrong') {
      throw const AuthException('Invalid login credentials', code: 'invalid_credentials');
    }
    signedIn = true;
    this.email = email;
  }

  @override
  Future<SignUpOutcome> signUp(String name, String email, String password) async =>
      SignUpOutcome.confirmEmail;

  @override
  Future<void> sendPasswordReset(String email) async => resetFor = email;

  @override
  Future<void> signOut() async {
    signedIn = false;
    _auth.add(false);
  }

  @override
  Future<FieldAccess> access() async => accessValue;

  @override
  Future<void> requestAccess(String name, String? phone) async {
    requests.add((name, phone));
    accessValue = FieldAccess.requested;
  }

  @override
  Future<List<String>> roster() async => rosterNames;

  @override
  Future<List<FieldProgramme>> programmes() async => const [
        FieldProgramme('Tata Harrier EV PoC', ProgrammeStatus.active),
        FieldProgramme('Mahindra ICE PoC', ProgrammeStatus.active),
        FieldProgramme('Hyundai Bayon PoC', ProgrammeStatus.upcoming),
      ];

  @override
  Future<String?> lastProgramme() async => last;
  @override
  Future<void> rememberProgramme(String name) async => last = name;

  @override
  Future<List<FieldSubmission>> mine() async {
    if (!online) throw Exception('SocketException: Failed host lookup');
    return List.of(server);
  }

  @override
  Future<List<FieldSubmission>> outbox() async {
    _count.value = box.length;
    return List.of(box);
  }

  @override
  Future<bool> send(FieldSubmission sub) async {
    sends.add(sub);
    box
      ..removeWhere((b) => b.clientId == sub.clientId)
      ..add(sub);
    await flush();
    return !box.any((b) => b.clientId == sub.clientId);
  }

  @override
  Future<int> flush() async {
    flushes++;
    if (!online) {
      _count.value = box.length;
      return 0;
    }
    final n = box.length;
    for (final s in box) {
      final i = server.indexWhere((x) => x.id != null && x.id == s.id);
      final row = FieldSubmission(
        id: s.id ?? 'row-${++_ids}',
        clientId: s.clientId,
        entryDate: s.entryDate,
        projectName: s.projectName,
        payload: s.payload,
        submittedName: s.submittedName,
        submittedAt: DateTime(2026, 12, 9, 18),
      );
      if (i >= 0) {
        server[i] = row;
      } else {
        server.add(row);
      }
    }
    box.clear();
    _count.value = 0;
    return n;
  }

  @override
  Future<void> withdraw(FieldSubmission sub) async {
    if (sub.id == null) {
      box.removeWhere((b) => b.clientId == sub.clientId);
      return;
    }
    withdrawn.add(sub.id!);
    final i = server.indexWhere((x) => x.id == sub.id);
    if (i >= 0) server[i] = server[i].copyWith(status: FieldStatus.withdrawn);
  }

  @override
  ValueNotifier<int> get outboxCount => _count;

  List<FieldRefusal> refusedList = [];

  @override
  Future<List<FieldRefusal>> refused() async => refusedList;

  @override
  Future<void> discardRefused(String clientId) async =>
      refusedList = refusedList.where((r) => r.sub.clientId != clientId).toList();
}

FieldSubmission _row(String id, DateTime day, FieldStatus status,
        {String? note, List<String> people = const ['Ravi Kumar'], String programme = 'Tata Harrier EV PoC'}) =>
    FieldSubmission(
      id: id,
      clientId: 'c-$id',
      entryDate: day,
      projectName: programme,
      payload: FieldPayload(
        people: [for (final p in people) FieldPerson(p, timeIn: '08:30', timeOut: '17:30')],
        services: const [FieldService('S16', count: 2)],
      ),
      status: status,
      reviewNote: note,
      submittedAt: day.add(const Duration(hours: 18)),
    );

const _sizes = [Size(360, 780), Size(412, 915)];

Future<void> _settle(WidgetTester t, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

Future<FieldLangController> _pump(WidgetTester t, FakeBackend b, Size size, FieldLang lang) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final ctrl = FieldLangController(lang);
  await t.pumpWidget(FieldApp(backend: b, lang: ctrl, clock: () => _now));
  await _settle(t);
  return ctrl;
}

/// The list on the tab showing (rows are built lazily, so a row below the
/// fold is not in the tree until scrolled to).
Finder? _visibleList() {
  for (final k in ['mine-list', 'entry-list']) {
    final f = find.descendant(of: find.byKey(Key(k)), matching: find.byType(Scrollable));
    if (f.evaluate().isNotEmpty) return f.first;
  }
  return null;
}

/// Scrolls the visible list until [f] is built, then brings it on screen.
Future<void> _reveal(WidgetTester t, Finder f) async {
  final list = _visibleList();
  if (f.evaluate().isEmpty && list != null) {
    for (final dir in [-1.0, 1.0]) {
      for (var i = 0; i < 80 && f.evaluate().isEmpty; i++) {
        final pos = t.state<ScrollableState>(list).position;
        if (dir < 0 ? pos.pixels >= pos.maxScrollExtent : pos.pixels <= 0) break;
        await t.drag(list, Offset(0, 250 * dir));
        await t.pump();
      }
    }
  }
  await t.ensureVisible(f);
  await t.pump();
}

/// Brings [key] on screen, then taps it.
Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await _reveal(t, f);
  await t.tap(f);
  await _settle(t, 4);
}

/// Whether [f] can be found once scrolled to.
Future<Finder> _seek(WidgetTester t, Finder f) async {
  await _reveal(t, f);
  return f;
}

/// Drags through the whole list so every row is built and laid out once.
Future<void> _scrollThrough(WidgetTester t, String listKey) async {
  final list = find.byKey(Key(listKey));
  for (var i = 0; i < 60; i++) {
    final pos = t.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position;
    if (pos.pixels >= pos.maxScrollExtent) break;
    await t.drag(list, const Offset(0, -300));
    await t.pump();
  }
}

String _desc(Size size, FieldLang lang) => '${size.width.toInt()}×${size.height.toInt()} ${lang.name}';

void main() {
  for (final size in _sizes) {
    for (final lang in FieldLang.values) {
      final s = FieldStrings(lang);

      testWidgets('sign in → ask for access → waiting → approved (${_desc(size, lang)})', (t) async {
        final b = FakeBackend(signedIn: false, accessValue: FieldAccess.none);
        await _pump(t, b, size, lang);
        expect(find.text(s.signInIntro), findsOneWidget);

        // Show / hide password.
        await t.enterText(find.byKey(const Key('signin-email')), 'ravi@example.com');
        await t.enterText(find.byKey(const Key('signin-password')), 'secret1');
        await _tap(t, 'signin-show-password');
        expect(t.widget<EditableText>(find.descendant(
                of: find.byKey(const Key('signin-password')), matching: find.byType(EditableText)))
            .obscureText, isFalse);

        // Create account mode has the name field.
        await _tap(t, 'signin-toggle');
        expect(find.byKey(const Key('signup-name')), findsOneWidget);
        await _tap(t, 'signin-toggle');

        await _tap(t, 'signin-submit');
        // Asked for access, name filled in from the account.
        expect(find.text(s.askIntro), findsOneWidget);
        expect(t.widget<EditableText>(find.descendant(
                of: find.byKey(const Key('ask-name')), matching: find.byType(EditableText)))
            .controller.text, 'Ravi Kumar');
        await t.enterText(find.byKey(const Key('ask-phone')), '98765 43210');
        await _tap(t, 'ask-send');
        expect(b.requests.single, ('Ravi Kumar', '98765 43210'));
        expect(find.byKey(const Key('access-waiting')), findsOneWidget);
        expect(find.text(s.waitingTitle), findsOneWidget);

        await _tap(t, 'access-refresh');
        expect(find.text(s.stillWaiting), findsOneWidget);

        b.accessValue = FieldAccess.technician;
        await _tap(t, 'access-refresh');
        await _settle(t);
        expect(find.byKey(const Key('head-count')), findsOneWidget);
      });

      testWidgets('a day: tick two, fill every tile, send (${_desc(size, lang)})', (t) async {
        final b = FakeBackend();
        await _pump(t, b, size, lang);
        expect(find.text(s.dayLabel(_today, _now)), findsOneWidget);
        expect(find.text(s.headCount(0)), findsOneWidget);
        // Never a future day.
        expect(t.widget<IconButton>(find.byKey(const Key('day-fwd'))).onPressed, isNull);
        // Defaults to the first active programme.
        expect(find.byKey(const Key('programme-Tata Harrier EV PoC')), findsOneWidget);

        await _tap(t, 'person-Ravi Kumar');
        await _tap(t, 'person-Suresh Patel');
        expect(await _seek(t, find.text(s.headCount(2))), findsOneWidget);
        // Ticking shows In / Out with the usual times.
        for (final who in ['Ravi Kumar', 'Suresh Patel']) {
          final inRow = await _seek(t, find.byKey(Key('time-in-$who')));
          expect(find.descendant(of: inRow, matching: find.text(s.time('08:30'))), findsOneWidget);
          final outRow = await _seek(t, find.byKey(Key('time-out-$who')));
          expect(find.descendant(of: outRow, matching: find.text(s.time('17:30'))), findsOneWidget);
        }

        // Change a time with the picker (helpText in the chosen language).
        await _tap(t, 'time-in-Ravi Kumar');
        expect(find.text(s.pickTime), findsOneWidget);
        await t.tap(find.text(s.cancel));
        await _settle(t);

        await _tap(t, 'tile-bisleri');
        for (var i = 0; i < 3; i++) {
          await _tap(t, 'bisleri-plus');
        }
        await _tap(t, 'tile-ev');
        await _tap(t, 'ev-value');
        await t.enterText(find.byKey(const Key('number-field')), '42.5');
        await t.tap(find.byKey(const Key('number-ok')));
        await _settle(t);
        await _tap(t, 'tile-deadweight');
        await _tap(t, 'moicars-yes');
        await _tap(t, 'natraxdw-yes');
        for (var i = 0; i < 3; i++) {
          await _tap(t, 'dw-tons-plus');
        }
        await _tap(t, 'dw-from-back');
        await _tap(t, 'tile-rims');
        for (var i = 0; i < 4; i++) {
          await _tap(t, 'rims-plus');
        }
        await _tap(t, 'tile-workshop');
        await _tap(t, 'workshop-yes');
        await _tap(t, 'tile-more');
        await _tap(t, 'svc-S01-plus');
        await _tap(t, 'svc-S13-on');
        await _tap(t, 'tile-other');
        await _tap(t, 'other-add');
        await t.enterText(find.byKey(const Key('other-name-0')), 'Tyre changer');
        await t.pump();

        await t.drag(find.byKey(const Key('entry-list')), const Offset(0, 20000));
        await t.pump();
        await _scrollThrough(t, 'entry-list');
        // Quantities only: no money anywhere on the screen.
        expect(find.textContaining('₹'), findsNothing);

        await _tap(t, 'send-button');
        expect(find.byKey(const Key('sent-dialog')), findsOneWidget);
        expect(find.text(s.sentTitle), findsOneWidget);
        await _tap(t, 'sent-ok');

        final sub = b.sends.single;
        expect(sub.projectName, 'Tata Harrier EV PoC');
        expect(sub.submittedName, 'Ravi Kumar');
        expect(sub.dateKey, '2026-12-09');
        final p = sub.payload;
        expect(p.people.map((x) => x.name), ['Ravi Kumar', 'Suresh Patel']);
        expect(p.workshop, isTrue);
        expect(p.moicarsDeadWeight, isTrue);
        final byCode = {for (final f in p.services) f.code: f};
        expect(byCode['S16']!.count, 3);
        expect(byCode['S10']!.kwh, 42.5);
        expect((byCode['S11']!.tons, byCode['S11']!.from, byCode['S11']!.to),
            (1.5, DateTime(2026, 12, 8), _today));
        expect(byCode['S01']!.count, 1);
        expect(byCode['S13']!.count, 1);
        expect(p.items.map((i) => (i.item, i.quantity)),
            [(kRimsRentalItem, 4.0), ('Tyre changer', 1.0)]);

        // Now it is waiting: the form corrects that entry.
        await _settle(t);
        expect(await _seek(t, find.byKey(const Key('editing-banner'))), findsOneWidget);
        expect(await _seek(t, find.text(s.sendChanges)), findsOneWidget);
      });

      testWidgets('my entries: statuses, reason, withdraw (${_desc(size, lang)})', (t) async {
        final b = FakeBackend()
          ..server.addAll([
            _row('w', DateTime(2026, 12, 8), FieldStatus.pending, people: ['Ravi Kumar', 'Suresh Patel']),
            _row('a', DateTime(2026, 12, 7), FieldStatus.approved),
            _row('r', DateTime(2026, 12, 6), FieldStatus.rejected, note: 'Wrong day, Suresh was on leave'),
            _row('x', DateTime(2026, 12, 5), FieldStatus.withdrawn),
          ]);
        await _pump(t, b, size, lang);
        await _tap(t, 'tab-mine');
        expect(find.text(s.mineIntro), findsOneWidget);
        expect(find.byKey(const Key('status-c-w')), findsOneWidget);
        expect(await _seek(t, find.text(s.statusWaiting)), findsOneWidget);
        expect(await _seek(t, find.text(s.statusApproved)), findsOneWidget);
        expect(await _seek(t, find.text(s.statusRejected)), findsOneWidget);
        expect(await _seek(t, find.text(s.reason('Wrong day, Suresh was on leave'))), findsOneWidget);
        expect(await _seek(t, find.text(s.statusWithdrawn)), findsOneWidget);
        await _scrollThrough(t, 'mine-list');
        expect(find.textContaining('₹'), findsNothing);
        await t.drag(find.byKey(const Key('mine-list')), const Offset(0, 20000));
        await t.pump();

        // Only a waiting one opens.
        await _tap(t, 'entry-c-a');
        expect(find.byKey(const Key('sheet-withdraw')), findsNothing);
        await _tap(t, 'entry-c-w');
        expect(find.byKey(const Key('sheet-withdraw')), findsOneWidget);
        expect(find.text(s.headCount(2)), findsOneWidget);
        await _tap(t, 'sheet-withdraw');
        await _tap(t, 'withdraw-ok');
        expect(b.withdrawn, ['w']);
        expect(find.text(s.withdrawnDone), findsOneWidget);
      });
    }
  }

  testWidgets('no signal: saved on the phone, banner, then sent when the signal is back', (t) async {
    final b = FakeBackend()..online = false;
    await _pump(t, b, const Size(360, 780), FieldLang.hi);
    const s = FieldStrings(FieldLang.hi);
    await _tap(t, 'person-Ravi Kumar');
    await _tap(t, 'send-button');
    expect(find.byKey(const Key('saved-dialog')), findsOneWidget);
    expect(find.text(s.savedBody), findsOneWidget);
    await _tap(t, 'sent-ok');
    expect(find.byKey(const Key('outbox-banner')), findsOneWidget);
    expect(find.text(s.outboxBanner(1)), findsOneWidget);
    expect(b.server, isEmpty);

    b.online = true;
    await t.tap(find.text(s.sendNow));
    await _settle(t);
    expect(find.byKey(const Key('outbox-banner')), findsNothing);
    expect(b.server.single.payload.people.single.name, 'Ravi Kumar');
  });

  for (final lang in FieldLang.values) {
    testWidgets('an entry refused for good says why and stays until removed (${lang.name})', (t) async {
      final day = DateTime(2026, 12, 8);
      final b = FakeBackend()
        ..refusedList = [
          FieldRefusal(_row('r1', day, FieldStatus.pending), FieldRefusalReason.notAllowed),
          FieldRefusal(_row('r2', day, FieldStatus.pending), FieldRefusalReason.decided),
        ];
      await _pump(t, b, const Size(360, 780), lang);
      final s = FieldStrings(lang);
      expect(find.text(s.refusedBanner(day, FieldRefusalReason.notAllowed)), findsOneWidget);
      expect(find.text(s.refusedBanner(day, FieldRefusalReason.decided)), findsOneWidget);
      // Not the "will be sent when there is signal" banner: it is not coming.
      expect(find.byKey(const Key('outbox-banner')), findsNothing);
      // No money on the technician's screen, refusals included.
      expect(find.textContaining('₹'), findsNothing);

      await t.tap(find.descendant(of: find.byKey(const Key('refused-c-r1')), matching: find.text(s.remove)));
      await _settle(t);
      expect(find.byKey(const Key('refused-c-r1')), findsNothing);
      expect(find.byKey(const Key('refused-c-r2')), findsOneWidget);
      expect(b.refusedList.single.sub.clientId, 'c-r2');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a day already waiting opens that entry; resending keeps its id', (t) async {
    final b = FakeBackend()..server.add(_row('today', _today, FieldStatus.pending));
    await _pump(t, b, const Size(412, 915), FieldLang.en);
    const s = FieldStrings(FieldLang.en);
    expect(find.byKey(const Key('editing-banner')), findsOneWidget);
    expect(find.text(s.headCount(1)), findsOneWidget);
    expect(await _seek(t, find.text(s.sendChanges)), findsOneWidget);
    await _tap(t, 'person-Suresh Patel');
    expect(await _seek(t, find.text(s.headCount(2))), findsOneWidget);
    await _tap(t, 'send-button');
    await _tap(t, 'sent-ok');
    expect(b.sends.single.id, 'today');
    expect(b.sends.single.clientId, 'c-today');
    expect(b.server, hasLength(1));
    expect(b.server.single.payload.people, hasLength(2));
  });

  testWidgets('withdrawing the entry open on Today clears the form, so a resend is a new entry', (t) async {
    final b = FakeBackend()..server.add(_row('today', _today, FieldStatus.pending));
    await _pump(t, b, const Size(360, 780), FieldLang.en);
    const s = FieldStrings(FieldLang.en);
    expect(find.byKey(const Key('editing-banner')), findsOneWidget);
    await _tap(t, 'tab-mine');
    await _tap(t, 'entry-c-today');
    await _tap(t, 'sheet-withdraw');
    await _tap(t, 'withdraw-ok');
    expect(b.withdrawn, ['today']);
    await _tap(t, 'tab-today');
    expect(find.byKey(const Key('editing-banner')), findsNothing);
    expect(await _seek(t, find.text(s.headCount(0))), findsOneWidget);
    await _tap(t, 'person-Suresh Patel');
    await _tap(t, 'send-button');
    await _tap(t, 'sent-ok');
    expect(b.sends.single.id, isNull);
    expect(b.sends.single.clientId, isNot('c-today'));
  });

  testWidgets('going back a day; leaving unsent changes asks first', (t) async {
    final b = FakeBackend()..server.add(_row('y', DateTime(2026, 12, 8), FieldStatus.pending));
    await _pump(t, b, const Size(360, 780), FieldLang.en);
    const s = FieldStrings(FieldLang.en);
    await _tap(t, 'person-Suresh Patel');
    await _tap(t, 'day-back');
    expect(find.text(s.leaveTitle), findsOneWidget);
    await _tap(t, 'leave-ok');
    await _seek(t, find.byKey(const Key('day-title')));
    expect(t.widget<Text>(find.byKey(const Key('day-title'))).data,
        s.dayLabel(DateTime(2026, 12, 8), _now));
    // Yesterday's waiting entry opened.
    expect(await _seek(t, find.byKey(const Key('editing-banner'))), findsOneWidget);
    expect(await _seek(t, find.text(s.headCount(1))), findsOneWidget);
  });

  testWidgets('"Correct it" opens the entry on the Today tab', (t) async {
    final b = FakeBackend()..server.add(_row('w', DateTime(2026, 12, 7), FieldStatus.pending));
    await _pump(t, b, const Size(360, 780), FieldLang.hi);
    const s = FieldStrings(FieldLang.hi);
    await _tap(t, 'tab-mine');
    await _tap(t, 'entry-c-w');
    await _tap(t, 'sheet-correct');
    await _seek(t, find.byKey(const Key('day-title')));
    expect(t.widget<Text>(find.byKey(const Key('day-title'))).data,
        s.dayLabel(DateTime(2026, 12, 7), _now));
    expect(await _seek(t, find.byKey(const Key('editing-banner'))), findsOneWidget);
  });

  testWidgets('programme: the last one used is the default; upcoming ones behind "More"', (t) async {
    final b = FakeBackend()..last = 'Mahindra ICE PoC';
    await _pump(t, b, const Size(360, 780), FieldLang.en);
    expect(find.byKey(const Key('programme-Hyundai Bayon PoC')), findsNothing);
    await _tap(t, 'programme-more');
    expect(find.byKey(const Key('programme-Hyundai Bayon PoC')), findsOneWidget);
    await _tap(t, 'person-Ravi Kumar');
    await _tap(t, 'send-button');
    await _tap(t, 'sent-ok');
    expect(b.sends.single.projectName, 'Mahindra ICE PoC');

    // Picking another one is remembered for next time.
    await _tap(t, 'programme-Tata Harrier EV PoC');
    expect(b.last, 'Tata Harrier EV PoC');
  });

  testWidgets('nothing to send: says so plainly', (t) async {
    final b = FakeBackend();
    await _pump(t, b, const Size(360, 780), FieldLang.hi);
    await _tap(t, 'send-button');
    expect(await _seek(t, find.text(const FieldStrings(FieldLang.hi).nothingToSend)), findsOneWidget);
    expect(b.sends, isEmpty);
  });

  testWidgets('+ Add a name ticks the new person', (t) async {
    final b = FakeBackend();
    await _pump(t, b, const Size(360, 780), FieldLang.en);
    await _tap(t, 'add-name');
    await t.enterText(find.byKey(const Key('add-name-field')), '  Mohan   Lal ');
    await _tap(t, 'add-name-ok');
    expect(await _seek(t, find.byKey(const Key('person-Mohan Lal'))), findsOneWidget);
    expect(await _seek(t, find.text(const FieldStrings(FieldLang.en).headCount(1))), findsOneWidget);
    // A name already on the list is ticked, not added again.
    await _tap(t, 'add-name');
    await t.enterText(find.byKey(const Key('add-name-field')), 'suresh patel');
    await _tap(t, 'add-name-ok');
    expect(find.byKey(const Key('person-suresh patel')), findsNothing);
    expect(await _seek(t, find.text(const FieldStrings(FieldLang.en).headCount(2))), findsOneWidget);
  });

  testWidgets('EN | हिं switches at once and is remembered', (t) async {
    final b = FakeBackend();
    final ctrl = await _pump(t, b, const Size(360, 780), FieldLang.en);
    expect(find.text('Attendance'), findsOneWidget);
    await t.tap(find.byKey(const Key('lang-hi')));
    await _settle(t);
    expect(ctrl.value, FieldLang.hi);
    expect(find.text('हाज़िरी'), findsOneWidget);
    expect(find.text('Attendance'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(FieldLangController.prefsKey), 'hi');
    final again = FieldLangController();
    await again.load();
    expect(again.value, FieldLang.hi);
  });

  testWidgets('sign-in errors and forgot password, in plain words', (t) async {
    final b = FakeBackend(signedIn: false);
    await _pump(t, b, const Size(360, 780), FieldLang.hi);
    const s = FieldStrings(FieldLang.hi);
    await _tap(t, 'signin-submit');
    expect(find.text(s.needEmail), findsOneWidget);
    await t.enterText(find.byKey(const Key('signin-email')), 'ravi@example.com');
    await t.enterText(find.byKey(const Key('signin-password')), 'wrong');
    await _tap(t, 'signin-submit');
    expect(find.text(s.wrongPassword), findsOneWidget);

    await _tap(t, 'signin-forgot');
    expect(find.text(s.resetIntro), findsOneWidget);
    await _tap(t, 'reset-send');
    expect(b.resetFor, 'ravi@example.com');
    expect(find.text(s.resetSent('ravi@example.com')), findsOneWidget);
  });

  testWidgets('a blocked account sees a plain message and Sign out', (t) async {
    final b = FakeBackend(accessValue: FieldAccess.blocked);
    await _pump(t, b, const Size(360, 780), FieldLang.hi);
    expect(find.byKey(const Key('access-blocked')), findsOneWidget);
    expect(find.text(const FieldStrings(FieldLang.hi).blockedTitle), findsOneWidget);
    await t.tap(find.text(const FieldStrings(FieldLang.hi).signOut).last);
    await _settle(t);
    expect(find.byKey(const Key('signin-email')), findsOneWidget);
  });
}
