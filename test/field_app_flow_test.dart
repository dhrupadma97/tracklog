import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException, AuthRetryableFetchException;
import 'package:tracklog/presentation/field_app/field_app.dart';
import 'package:tracklog/presentation/field_app/field_backend.dart';
import 'package:tracklog/presentation/field_app/field_draft.dart' show kMainTechnician;
import 'package:tracklog/presentation/field_app/field_home.dart' show FieldNews, fieldNewsSince;
import 'package:tracklog/presentation/field_app/field_strings.dart';
import 'package:tracklog/presentation/field_app/field_widgets.dart' show fieldErrorText;
import 'package:tracklog/services/field_submission.dart';
import 'package:tracklog/services/field_submission_service.dart'
    show FieldAccess, FieldRefusal, FieldRefusalReason;
import 'package:tracklog/services/project_catalog.dart';
import 'package:tracklog/services/item_register.dart' show ItemDirection, ItemKind, ItemPhoto, ItemRegisterStore, RegisterItem;

import 'fake_item_store.dart';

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
  String? last;
  int flushes = 0;
  final _auth = StreamController<bool>.broadcast();
  final _count = ValueNotifier<int>(0);
  int _ids = 0;

  /// What was passed to signInWithName, one per tap of Continue.
  final nameSignIns = <String>[];

  /// Accounts made by signing in. A retry after a failed request must reuse
  /// the sign-in, as FieldSubmissionService.signInWithName does.
  int accountsMade = 0;

  /// Thrown by the sign-in itself (anonymous sign-ins switched off, say).
  Object? signInError;

  /// How many access requests fail (no signal) after the sign-in worked.
  int requestFailures = 0;

  /// Holds the sign-in open, to see the spinner.
  Completer<void>? signInHold;

  @override
  bool get isSignedIn => signedIn;
  @override
  Stream<bool> get signedInChanges => _auth.stream;
  @override
  Stream<void> get backOnline => const Stream.empty();

  @override
  Future<void> signInWithName(String name) async {
    nameSignIns.add(name);
    if (signInHold != null) await signInHold!.future;
    final n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (!signedIn) {
      if (signInError != null) throw signInError!;
      signedIn = true;
      accountsMade++;
      email = null; // a name-only sign-in has no email
      accountName = n;
    }
    if (requestFailures > 0) {
      requestFailures--;
      throw Exception('SocketException: Failed host lookup');
    }
    await requestAccess(n, null);
  }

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

  final FakeItemStore itemStore = FakeItemStore(now: () => _now);

  @override
  ItemRegisterStore get items => itemStore;

  int photosTaken = 0;

  @override
  Future<ItemPhoto?> pickPhoto({required bool camera}) async {
    photosTaken++;
    return ItemPhoto(kTinyPng, 'png');
  }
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
  for (final k in ['mine-list', 'week-list', 'entry-list', 'items-list']) {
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
  // The theme is the web's (Space Grotesk via google_fonts): no font
  // downloads in tests, as the other screen tests do.
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final size in _sizes) {
    for (final lang in FieldLang.values) {
      final s = FieldStrings(lang);

      testWidgets('name-only sign in → waiting → approved → "From" carries the name (${_desc(size, lang)})',
          (t) async {
        final b = FakeBackend(signedIn: false, accessValue: FieldAccess.none)
          ..email = null
          ..accountName = null;
        await _pump(t, b, size, lang);
        expect(find.text(s.appTitle), findsWidgets);
        // Goodyear SightLine, large, with the web's brand line under it.
        expect(find.byKey(const Key('signin-logo')), findsOneWidget);
        expect(find.text(s.poweredBy), findsOneWidget);
        expect(find.text(s.signInIntro), findsOneWidget);
        expect(find.text(s.yourName), findsOneWidget);
        expect(find.byKey(const Key('lang-en')), findsOneWidget);
        expect(find.byKey(const Key('lang-hi')), findsOneWidget);
        // Only a name: no email, no password, no account to make.
        expect(find.byType(TextField), findsOneWidget);
        expect(find.byType(OutlinedButton), findsNothing);
        expect(find.byType(TextButton), findsNothing);
        // Big tap targets, inside the screen.
        final field = t.getRect(find.byKey(const Key('signin-name')));
        final button = t.getRect(find.byKey(const Key('signin-continue')));
        expect(field.height, greaterThanOrEqualTo(56));
        expect(button.height, greaterThanOrEqualTo(56));
        expect(button.left, greaterThanOrEqualTo(0));
        expect(button.right, lessThanOrEqualTo(size.width));

        await t.enterText(find.byKey(const Key('signin-name')), '  Ravi   Kumar ');
        await _tap(t, 'signin-continue');
        expect(b.nameSignIns, ['  Ravi   Kumar ']);
        expect(b.accountsMade, 1);
        expect(b.requests.single, ('Ravi Kumar', null));
        // Straight to the waiting page: no second form to fill.
        expect(find.byKey(const Key('access-waiting')), findsOneWidget);
        expect(find.text(s.waitingTitle), findsOneWidget);
        expect(find.byKey(const Key('appbar-brand')), findsOneWidget);

        await _tap(t, 'access-refresh');
        expect(find.text(s.stillWaiting), findsOneWidget);

        b.accessValue = FieldAccess.technician;
        await _tap(t, 'access-refresh');
        await _settle(t);
        expect(find.byKey(const Key('head-count')), findsOneWidget);
        expect(find.byKey(const Key('appbar-brand')), findsOneWidget);

        // The name typed at sign-in goes with each entry ("From …").
        await _tap(t, 'person-Suresh Patel');
        await _tap(t, 'send-button');
        await _tap(t, 'sent-ok');
        expect(b.sends.single.submittedName, 'Ravi Kumar');
        expect(t.takeException(), isNull);
      });

      testWidgets('sign-in screen: an empty name is refused (${_desc(size, lang)})', (t) async {
        final b = FakeBackend(signedIn: false, accessValue: FieldAccess.none);
        await _pump(t, b, size, lang);
        // The main technician's name is filled in.
        expect(t.widget<EditableText>(find.descendant(
                of: find.byKey(const Key('signin-name')), matching: find.byType(EditableText)))
            .controller.text, kMainTechnician);
        await t.enterText(find.byKey(const Key('signin-name')), '');
        await _tap(t, 'signin-continue');
        expect(find.text(s.needName), findsOneWidget);
        await t.enterText(find.byKey(const Key('signin-name')), '    ');
        await _tap(t, 'signin-continue');
        expect(find.text(s.needName), findsOneWidget);
        expect(b.nameSignIns, isEmpty);
        expect(b.signedIn, isFalse);
        expect(find.byKey(const Key('signin-name')), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('sign-ins switched off in Supabase: said plainly (${_desc(size, lang)})', (t) async {
        final b = FakeBackend(signedIn: false, accessValue: FieldAccess.none)
          ..signInError = const AuthException('Anonymous sign-ins are disabled',
              statusCode: '422', code: 'anonymous_provider_disabled');
        await _pump(t, b, size, lang);
        await t.enterText(find.byKey(const Key('signin-name')), 'Ravi Kumar');
        await _tap(t, 'signin-continue');
        expect(find.byKey(const Key('signin-error')), findsOneWidget);
        expect(find.text(s.signInOff), findsOneWidget);
        expect(b.signedIn, isFalse);
        expect(b.requests, isEmpty);
        // Still on the sign-in screen, name kept, ready to try again.
        expect(t.widget<EditableText>(find.descendant(
                of: find.byKey(const Key('signin-name')), matching: find.byType(EditableText)))
            .controller.text, 'Ravi Kumar');
        expect(t.takeException(), isNull);
      });

      testWidgets('a day: tick two, fill every tile, send (${_desc(size, lang)})', (t) async {
        final b = FakeBackend();
        await _pump(t, b, size, lang);
        expect(find.text(s.dayLabel(_today, _now)), findsOneWidget);
        // A new day starts with the main technician ticked: head count 1.
        expect(find.text(s.headCount(1)), findsOneWidget);
        expect(t.widget<Semantics>(find.ancestor(
                of: find.byKey(const Key('person-$kMainTechnician')), matching: find.byType(Semantics)).first)
            .properties.checked, isTrue);
        // Never a future day.
        expect(t.widget<IconButton>(find.byKey(const Key('day-fwd'))).onPressed, isNull);
        // Defaults to the first active programme.
        expect(find.byKey(const Key('programme-Tata Harrier EV PoC')), findsOneWidget);
        await _tap(t, 'person-$kMainTechnician');
        expect(await _seek(t, find.text(s.headCount(0))), findsOneWidget);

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
    await _tap(t, 'person-$kMainTechnician');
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
    // A new day again: the main technician ticked.
    expect(await _seek(t, find.text(s.headCount(1))), findsOneWidget);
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
    await _tap(t, 'person-$kMainTechnician');
    await _tap(t, 'send-button');
    expect(await _seek(t, find.text(const FieldStrings(FieldLang.hi).nothingToSend)), findsOneWidget);
    expect(b.sends, isEmpty);
  });

  testWidgets('+ Add a name ticks the new person', (t) async {
    final b = FakeBackend();
    await _pump(t, b, const Size(360, 780), FieldLang.en);
    await _tap(t, 'person-$kMainTechnician');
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

  testWidgets('Continue shows a spinner while it works, and cannot be tapped twice', (t) async {
    final b = FakeBackend(signedIn: false, accessValue: FieldAccess.none)..signInHold = Completer<void>();
    await _pump(t, b, const Size(360, 780), FieldLang.hi);
    await t.enterText(find.byKey(const Key('signin-name')), 'Mohan Lal');
    await t.tap(find.byKey(const Key('signin-continue')));
    await t.pump();
    expect(find.byKey(const Key('signin-busy')), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('signin-continue'))).onPressed, isNull);
    await t.tap(find.byKey(const Key('signin-continue')), warnIfMissed: false);
    await t.pump();
    expect(b.nameSignIns, ['Mohan Lal']);
    b.signInHold!.complete();
    await _settle(t);
    expect(find.byKey(const Key('access-waiting')), findsOneWidget);
    expect(b.requests.single, ('Mohan Lal', null));
  });

  testWidgets('signed in but the request did not go: Continue again reuses the sign-in', (t) async {
    final b = FakeBackend(signedIn: false, accessValue: FieldAccess.none)..requestFailures = 1;
    await _pump(t, b, const Size(412, 915), FieldLang.en);
    const s = FieldStrings(FieldLang.en);
    await t.enterText(find.byKey(const Key('signin-name')), 'Ravi Kumar');
    await _tap(t, 'signin-continue');
    expect(find.text(s.noSignal), findsOneWidget);
    expect(b.signedIn, isTrue);
    expect(b.requests, isEmpty);
    await _tap(t, 'signin-continue');
    expect(b.accountsMade, 1); // the same sign-in, not a second account
    expect(b.requests.single, ('Ravi Kumar', null));
    expect(find.byKey(const Key('access-waiting')), findsOneWidget);
  });

  for (final lang in FieldLang.values) {
    testWidgets('next open after a request that did not go: the ask form, filled in (${lang.name})', (t) async {
      final s = FieldStrings(lang);
      // Signed in by name earlier (session kept on the phone); no request
      // on record.
      final b = FakeBackend(accessValue: FieldAccess.none)
        ..email = null
        ..accountName = 'Ravi Kumar';
      await _pump(t, b, const Size(360, 780), lang);
      expect(find.text(s.askIntro), findsOneWidget);
      expect(t.widget<EditableText>(find.descendant(
              of: find.byKey(const Key('ask-name')), matching: find.byType(EditableText)))
          .controller.text, 'Ravi Kumar');
      // No email to show for a name-only sign-in.
      expect(find.textContaining('@'), findsNothing);
      await t.enterText(find.byKey(const Key('ask-phone')), '98765 43210');
      await _tap(t, 'ask-send');
      expect(b.requests.single, ('Ravi Kumar', '98765 43210'));
      expect(find.byKey(const Key('access-waiting')), findsOneWidget);
    });

    testWidgets('Sign out asks first: this phone will need approval again (${lang.name})', (t) async {
      final s = FieldStrings(lang);
      final b = FakeBackend()
        ..email = null
        ..accountName = 'Ravi Kumar';
      await _pump(t, b, const Size(360, 780), lang);
      await _tap(t, 'home-menu');
      // The name stands in for the email a name-only sign-in does not have.
      expect(find.text(s.signedInAs('Ravi Kumar')), findsOneWidget);
      await _tap(t, 'home-sign-out');
      expect(find.byKey(const Key('signout-confirm')), findsOneWidget);
      expect(find.text(s.signOutBody), findsOneWidget);
      await _tap(t, 'signout-cancel');
      expect(b.signedIn, isTrue);
      expect(find.byKey(const Key('head-count')), findsOneWidget);

      await _tap(t, 'home-menu');
      await _tap(t, 'home-sign-out');
      await _tap(t, 'signout-ok');
      expect(b.signedIn, isFalse);
      expect(find.byKey(const Key('signin-name')), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('the waiting page: Sign out asks first', (t) async {
    final b = FakeBackend(accessValue: FieldAccess.requested);
    await _pump(t, b, const Size(412, 915), FieldLang.hi);
    await _tap(t, 'waiting-sign-out');
    expect(find.text(const FieldStrings(FieldLang.hi).signOutBody), findsOneWidget);
    await _tap(t, 'signout-ok');
    expect(b.signedIn, isFalse);
    expect(find.byKey(const Key('signin-name')), findsOneWidget);
  });

  testWidgets('a blocked account sees a plain message and Sign out (no question asked)', (t) async {
    final b = FakeBackend(accessValue: FieldAccess.blocked);
    await _pump(t, b, const Size(360, 780), FieldLang.hi);
    expect(find.byKey(const Key('access-blocked')), findsOneWidget);
    expect(find.text(const FieldStrings(FieldLang.hi).blockedTitle), findsOneWidget);
    await t.tap(find.text(const FieldStrings(FieldLang.hi).signOut).last);
    await _settle(t);
    expect(find.byKey(const Key('signout-confirm')), findsNothing);
    expect(find.byKey(const Key('signin-name')), findsOneWidget);
  });

  test('sign-in errors in plain words, in both languages', () {
    const off = AuthException('Anonymous sign-ins are disabled',
        statusCode: '422', code: 'anonymous_provider_disabled');
    expect(classifyFieldError(off), FieldErrorKind.signInOff);
    // The same answer with no code (an older Supabase).
    expect(classifyFieldError(const AuthException('Anonymous sign-ins are disabled', statusCode: '422')),
        FieldErrorKind.signInOff);
    expect(
        classifyFieldError(const AuthException('Request rate limit reached',
            statusCode: '429', code: 'over_request_rate_limit')),
        FieldErrorKind.tooManyTries);
    expect(classifyFieldError(AuthRetryableFetchException(message: 'ClientException: Failed host lookup')),
        FieldErrorKind.noSignal);
    expect(fieldErrorText(const FieldStrings(FieldLang.en), off),
        'Sign-in is not switched on yet. Ask Dhrupad.');
    expect(fieldErrorText(const FieldStrings(FieldLang.hi), off), const FieldStrings(FieldLang.hi).signInOff);
    expect(const FieldStrings(FieldLang.hi).signInOff, isNot(const FieldStrings(FieldLang.en).signInOff));
  });

  // ── Week tab, calendar, smaller text (the owner, 9 Dec 2026) ───────────

  for (final size in _sizes) {
    for (final lang in FieldLang.values) {
      final s = FieldStrings(lang);
      testWidgets('week: head count 1 a day, a 2nd person on one day, asked before sending (${_desc(size, lang)})',
          (t) async {
        final b = FakeBackend();
        await _pump(t, b, size, lang);
        await _tap(t, 'tab-week');
        expect(find.text(s.weekRange(DateTime(2026, 12, 7), DateTime(2026, 12, 13))), findsOneWidget);
        expect(await _seek(t, find.text(s.weekTotal(3))), findsOneWidget);
        // Tuesday had a second person.
        await _tap(t, 'week-2026-12-08-Suresh Patel');
        expect(await _seek(t, find.text(s.weekTotal(4))), findsOneWidget);
        // Send asks about 2 or 3 people first; "Yes, add them" sends nothing.
        await _tap(t, 'week-send');
        expect(find.byKey(const Key('week-ask')), findsOneWidget);
        expect(find.text(s.askExtraTitle), findsOneWidget);
        await t.tap(find.byKey(const Key('week-ask-fix')));
        await _settle(t, 4);
        expect(b.sends, isEmpty);
        await _tap(t, 'week-send');
        await t.tap(find.byKey(const Key('week-ask-send')));
        await _settle(t);
        expect(find.byKey(const Key('week-sent-dialog')), findsOneWidget);
        await t.tap(find.byKey(const Key('week-sent-ok')));
        await _settle(t, 4);
        expect([for (final x in b.sends) x.dateKey], ['2026-12-07', '2026-12-08', '2026-12-09']);
        expect([for (final x in b.sends) x.payload.people.length], [1, 2, 1]);
        expect(b.sends[1].payload.people.map((p) => p.name), [kMainTechnician, 'Suresh Patel']);
        expect(b.sends.every((x) => x.projectName == 'Tata Harrier EV PoC'), isTrue);
        expect(b.sends.every((x) => x.submittedName == 'Ravi Kumar'), isTrue);
        expect(b.sends.every((x) => !x.payload.trial), isTrue);
        // Now waiting, and nothing new to send.
        final tag = await _seek(t, find.byKey(const Key('week-tag-2026-12-07')));
        expect(t.widget<Text>(tag).data, s.dayWaiting);
        final send = await _seek(t, find.byKey(const Key('week-send')));
        expect(t.widget<ButtonStyleButton>(send).onPressed, isNull);
        expect(find.text(s.weekNothing), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  }

  testWidgets('week: a waiting day is corrected (same id, Bisleri kept); an approved day is left alone',
      (t) async {
    final b = FakeBackend()
      ..server.add(_row('mon', DateTime(2026, 12, 7), FieldStatus.approved))
      ..server.add(_row('tue', DateTime(2026, 12, 8), FieldStatus.pending));
    await _pump(t, b, const Size(360, 780), FieldLang.en);
    const s = FieldStrings(FieldLang.en);
    await _tap(t, 'tab-week');
    final monTag = await _seek(t, find.byKey(const Key('week-tag-2026-12-07')));
    expect(t.widget<Text>(monTag).data, s.dayApproved);
    expect(find.byKey(const Key('week-2026-12-07-$kMainTechnician')), findsNothing);
    await _tap(t, 'week-2026-12-08-$kMainTechnician');
    await _tap(t, 'week-send');
    await t.tap(find.byKey(const Key('week-ask-send')));
    await _settle(t);
    await t.tap(find.byKey(const Key('week-sent-ok')));
    await _settle(t, 4);
    expect([for (final x in b.sends) x.dateKey], ['2026-12-08', '2026-12-09']);
    final tue = b.sends.first;
    expect(tue.id, 'tue');
    expect(tue.clientId, 'c-tue');
    expect([for (final p in tue.payload.people) p.name], ['Ravi Kumar', kMainTechnician]);
    expect(tue.payload.services.single.code, 'S16');
    expect(b.server.where((r) => r.id == 'tue').length, 1, reason: 'corrected, not doubled');
  });

  testWidgets('week: "Open day" opens that day on Today; the week calendar jumps to any week', (t) async {
    final b = FakeBackend();
    await _pump(t, b, const Size(360, 780), FieldLang.en);
    const s = FieldStrings(FieldLang.en);
    await _tap(t, 'tab-week');
    await t.tap(find.byKey(const Key('week-calendar')));
    await _settle(t, 4);
    await t.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.text('1')));
    await t.tap(find.text(s.ok));
    await _settle(t, 4);
    expect(find.text(s.weekRange(DateTime(2026, 11, 30), DateTime(2026, 12, 6))), findsOneWidget);
    // Sunday 6 Dec starts empty.
    final sun = await _seek(t, find.byKey(const Key('week-count-2026-12-06')));
    expect(find.descendant(of: sun, matching: find.text('0')), findsOneWidget);
    await _tap(t, 'week-2026-12-02-open');
    expect(t.widget<Text>(find.byKey(const Key('day-title'))).data, s.dayLabel(DateTime(2026, 12, 2), _now));
    expect(find.text(s.headCount(1)), findsOneWidget);
  });

  testWidgets('today: the date opens a calendar; any of the last 60 days can be picked', (t) async {
    final b = FakeBackend();
    await _pump(t, b, const Size(360, 780), FieldLang.en);
    const s = FieldStrings(FieldLang.en);
    await t.tap(find.byKey(const Key('day-calendar')));
    await _settle(t, 4);
    expect(find.text(s.pickDate), findsOneWidget);
    await t.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.text('3')));
    await t.tap(find.text(s.ok));
    await _settle(t, 4);
    expect(t.widget<Text>(find.byKey(const Key('day-title'))).data, s.dayLabel(DateTime(2026, 12, 3), _now));
    expect(t.takeException(), isNull);
  });

  testWidgets('text is drawn at 0.75×; the phone\'s own text size still counts, up to 1.1×', (t) async {
    final b = FakeBackend();
    await _pump(t, b, const Size(360, 780), FieldLang.en);
    double scaled() => MediaQuery.textScalerOf(t.element(find.byKey(const Key('day-title')))).scale(20);
    expect(scaled(), closeTo(15, 0.001));
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pump();
    expect(scaled(), closeTo(20 * 1.1 * 0.75, 0.001));
  });

  // ── Items in / out (10 Dec 2026) ─────────────────────────────────────────
  group('items', () {
    Future<void> type(WidgetTester t, String key, String text) async {
      final f = find.byKey(Key(key));
      await _reveal(t, f);
      await t.enterText(f, text);
      await t.pump();
    }

    Future<void> openItems(WidgetTester t) async {
      await t.tap(find.byKey(const Key('tab-items')));
      await _settle(t, 4);
    }

    for (final size in _sizes) {
      for (final lang in FieldLang.values) {
        testWidgets('a tyre lot with serials and a photo goes straight in · ${_desc(size, lang)}', (t) async {
          final b = FakeBackend();
          final s = FieldStrings(lang);
          await _pump(t, b, size, lang);
          await openItems(t);
          expect(find.text(s.itemsTitle), findsOneWidget);
          expect(await _seek(t, find.text(s.noItemsYet)), findsOneWidget);
          // Only the technician's three kinds; no price anywhere.
          expect(find.byKey(const Key('item-kind-other')), findsNothing);
          await type(t, 'item-size', '235/55 r19');
          await type(t, 'item-name', 'Assurance');
          await type(t, 'item-spec', 'TC-114');
          for (var i = 0; i < 3; i++) {
            await _tap(t, 'item-qty-plus');
          }
          await type(t, 'item-serials', 'A1, A2\nA3, A3, A4');
          await type(t, 'item-party', 'Goodyear Pune');
          await _tap(t, 'item-camera');
          expect(find.byKey(const Key('item-photo-0')), findsOneWidget);
          await type(t, 'item-remarks', 'One with a cut on the sidewall');
          await _tap(t, 'item-save');
          expect(t.takeException(), isNull);

          final saved = b.itemStore.items.single;
          expect(saved.kind, ItemKind.tyre);
          expect(saved.direction, ItemDirection.inward);
          expect(saved.tyreSize, '235/55 r19');
          expect(saved.quantity, 4);
          expect(saved.serials, ['A1', 'A2', 'A3', 'A4'], reason: 'each number once');
          expect(saved.party, 'Goodyear Pune');
          expect(saved.source, 'field');
          expect(saved.createdName, b.accountName);
          expect(saved.photos, hasLength(1));
          expect(saved.entryDate, _today);
          expect(find.text(s.itemSaved), findsOneWidget);
          // The form is clear for the next lot; the lot is in the list.
          expect(find.byKey(const Key('item-photo-0')), findsNothing);
          expect(await _seek(t, find.byKey(Key('item-row-${saved.clientId}'))), findsOneWidget);
          expect(find.textContaining('₹'), findsNothing);
        });
      }
    }

    testWidgets('nothing saved until it can be told apart; serials not one per tyre is a warning', (t) async {
      final b = FakeBackend();
      const s = FieldStrings(FieldLang.en);
      await _pump(t, b, const Size(360, 780), FieldLang.en);
      await openItems(t);
      await _tap(t, 'item-save');
      expect(b.itemStore.addCalls, 0);
      expect(find.text(s.needSize), findsOneWidget);
      await type(t, 'item-size', '205/60 R16');
      expect(find.byKey(const Key('item-problems')), findsNothing);
      await type(t, 'item-serials', 'X1, X2');
      expect(find.text(s.serialCountOff(2, '1')), findsOneWidget);
      // A tool needs its name; a vehicle its number or model.
      await _tap(t, 'item-kind-tool');
      await _tap(t, 'item-save');
      expect(find.text(s.needToolName), findsOneWidget);
      await _tap(t, 'item-kind-vehicle');
      await _tap(t, 'item-save');
      expect(find.text(s.needVehicle), findsOneWidget);
      expect(b.itemStore.addCalls, 0);
    });

    testWidgets('a vehicle sent out: number in capitals, one vehicle, sent to', (t) async {
      final b = FakeBackend();
      const s = FieldStrings(FieldLang.hi);
      await _pump(t, b, const Size(360, 780), FieldLang.hi);
      await openItems(t);
      await _tap(t, 'item-dir-out');
      await _tap(t, 'item-kind-vehicle');
      expect(find.text(s.toWhom), findsOneWidget);
      await type(t, 'item-reg', 'mh 12 ab 1234');
      await type(t, 'item-name', 'Nexon EV');
      await type(t, 'item-odo', '12,450');
      await _tap(t, 'item-save');
      final v = b.itemStore.items.single;
      expect(v.direction, ItemDirection.outward);
      expect(v.regNumber, 'MH 12 AB 1234');
      expect(v.quantity, 1);
      expect(v.odometerKm, 12450);
      expect(t.takeException(), isNull);
    });

    testWidgets('no signal: the entry stays typed; the retry is saved once', (t) async {
      final b = FakeBackend();
      const s = FieldStrings(FieldLang.en);
      await _pump(t, b, const Size(360, 780), FieldLang.en);
      await openItems(t);
      await _tap(t, 'item-kind-tool');
      await type(t, 'item-name', 'Torque wrench');
      b.itemStore.failNextAdd = Exception('SocketException: Failed host lookup');
      await _tap(t, 'item-save');
      expect(find.text(s.itemNeedsSignal), findsOneWidget);
      expect(b.itemStore.items, isEmpty);
      expect(await _seek(t, find.text('Torque wrench')), findsOneWidget);
      await _tap(t, 'item-save');
      expect(b.itemStore.items.single.name, 'Torque wrench');
      expect(b.itemStore.addCalls, 2);
    });

    testWidgets('own entry from today can be deleted; someone else\'s cannot', (t) async {
      final b = FakeBackend();
      RegisterItem row(String id, String by) => RegisterItem(
            clientId: id,
            entryDate: _today,
            direction: ItemDirection.inward,
            kind: ItemKind.tool,
            name: 'Jack $id',
            createdBy: by,
            createdAt: _now.subtract(const Duration(hours: 2)),
          );
      b.itemStore.items.addAll([row('mine', 'me'), row('theirs', 'owner')]);
      await _pump(t, b, const Size(360, 780), FieldLang.en);
      await openItems(t);
      expect(await _seek(t, find.byKey(const Key('item-row-mine'))), findsOneWidget);
      expect(find.byKey(const Key('item-delete-theirs')), findsNothing);
      await _tap(t, 'item-delete-mine');
      await t.tap(find.byKey(const Key('item-delete-yes')));
      await _settle(t, 4);
      expect(b.itemStore.items.map((i) => i.clientId), ['theirs']);
    });
  });

  // 11 Dec 2026, the owner: "even after rejecting or approval im not getting
  // any update on the app". The app now looks again by itself.
  group('updates by itself', () {
    for (final lang in FieldLang.values) {
      final s = FieldStrings(lang);

      testWidgets('the waiting page moves on once approved, without Refresh (${lang.name})', (t) async {
        final b = FakeBackend(accessValue: FieldAccess.requested);
        await _pump(t, b, const Size(412, 915), lang);
        expect(find.byKey(const Key('access-waiting')), findsOneWidget);
        expect(find.text(s.waitingBody), findsOneWidget);
        // Still waiting after one check: stays, says nothing.
        await t.pump(const Duration(seconds: 11));
        await _settle(t);
        expect(find.byKey(const Key('access-waiting')), findsOneWidget);
        expect(find.byKey(const Key('access-approved')), findsNothing);
        b.accessValue = FieldAccess.technician;
        await t.pump(const Duration(seconds: 11));
        await _settle(t);
        expect(find.byKey(const Key('head-count')), findsOneWidget);
        expect(find.text(s.accessApproved), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('blocked, then let back in: moves on by itself (${lang.name})', (t) async {
        final b = FakeBackend(accessValue: FieldAccess.blocked);
        await _pump(t, b, const Size(360, 780), lang);
        expect(find.text(s.blockedTitle), findsOneWidget);
        b.accessValue = FieldAccess.technician;
        await t.pump(const Duration(seconds: 11));
        await _settle(t);
        expect(find.byKey(const Key('head-count')), findsOneWidget);
      });

      testWidgets('a day approved while the app is open: a banner, then My entries (${lang.name})', (t) async {
        final b = FakeBackend()..server.add(_row('d8', DateTime(2026, 12, 8), FieldStatus.pending));
        await _pump(t, b, const Size(412, 915), lang);
        expect(find.byKey(const Key('news-banner')), findsNothing, reason: 'first look: nothing to compare');
        b.server[0] = _row('d8', DateTime(2026, 12, 8), FieldStatus.approved);
        await t.pump(const Duration(seconds: 31));
        await _settle(t);
        expect(find.byKey(const Key('news-banner')), findsOneWidget);
        expect(find.text(s.newsApproved(s.shortDate(DateTime(2026, 12, 8)))), findsOneWidget);
        // Told once: the next read does not repeat it.
        await _tap(t, 'news-see');
        expect(find.byKey(const Key('news-banner')), findsNothing);
        expect(find.byKey(const Key('mine-list')), findsOneWidget);
        await t.pump(const Duration(seconds: 31));
        await _settle(t);
        expect(find.byKey(const Key('news-banner')), findsNothing);
        expect(t.takeException(), isNull);
      });

      testWidgets('a day turned down: a red banner (${lang.name})', (t) async {
        final b = FakeBackend()..server.add(_row('d8', DateTime(2026, 12, 8), FieldStatus.pending));
        await _pump(t, b, const Size(360, 780), lang);
        b.server[0] = _row('d8', DateTime(2026, 12, 8), FieldStatus.rejected, note: 'Wrong day');
        await t.pump(const Duration(seconds: 31));
        await _settle(t);
        expect(find.text(s.newsRejected(s.shortDate(DateTime(2026, 12, 8)))), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('several decided at once, and decided while the app was shut', (t) async {
      const s = FieldStrings(FieldLang.en);
      t.view.physicalSize = const Size(412, 915);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      // Last time the app was open, all three were waiting.
      SharedPreferences.setMockInitialValues({
        'tracklog_field_known_status_v1': ['c-a=pending', 'c-b=pending', 'c-c=pending'],
      });
      final b = FakeBackend()
        ..server.addAll([
          _row('a', DateTime(2026, 12, 6), FieldStatus.approved),
          _row('b', DateTime(2026, 12, 7), FieldStatus.approved),
          _row('c', DateTime(2026, 12, 8), FieldStatus.rejected, note: 'No PO'),
        ]);
      await t.pumpWidget(FieldApp(backend: b, lang: FieldLangController(FieldLang.en), clock: () => _now));
      await _settle(t);
      expect(find.text(s.newsMany(2, 1)), findsOneWidget);
      // Saved for next time: all three now decided, so no banner again.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('tracklog_field_known_status_v1'),
          unorderedEquals(['c-a=approved', 'c-b=approved', 'c-c=rejected']));
    });

    testWidgets('a refresh by itself keeps what is being typed on Today', (t) async {
      const s = FieldStrings(FieldLang.en);
      final b = FakeBackend();
      await _pump(t, b, const Size(412, 915), FieldLang.en);
      await _tap(t, 'person-Suresh Patel');
      expect(find.text(s.headCount(2)), findsOneWidget);
      b.rosterNames = [...b.rosterNames, 'Mohan Lal']; // the reload brings something new
      await t.pump(const Duration(seconds: 31));
      await _settle(t);
      expect(find.text(s.headCount(2)), findsOneWidget, reason: 'the tick survives the refresh');
      expect(b.sends, isEmpty);
      expect(t.takeException(), isNull);
    });

    test('fieldNewsSince: only waiting → decided counts', () {
      final day = DateTime(2026, 12, 8);
      final mine = [
        _row('a', day, FieldStatus.approved),
        _row('b', day, FieldStatus.rejected),
        _row('c', day, FieldStatus.pending),
        _row('d', day, FieldStatus.approved), // was approved already
        _row('e', day, FieldStatus.withdrawn),
        _row('f', day, FieldStatus.approved), // never seen as waiting
      ];
      final known = {'c-a': 'pending', 'c-b': 'pending', 'c-c': 'pending', 'c-d': 'approved', 'c-e': 'pending'};
      final n = fieldNewsSince(known, mine);
      expect(n.approved.map((s) => s.clientId), ['c-a']);
      expect(n.rejected.map((s) => s.clientId), ['c-b']);
      expect(fieldNewsSince(null, mine).isEmpty, isTrue, reason: 'first run');
      // A later read replaces, never duplicates.
      final again = n.plus(FieldNews(approved: [mine[0]]));
      expect(again.approved, hasLength(1));
      expect(again.rejected, hasLength(1));
    });
  });
}
