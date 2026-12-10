// The item register (10 Dec 2026): tyres per lot, vehicles, tools and other,
// in and out, straight into the register with no approval. The owner's view
// is the same screen on the website (dark) and in the Admin app (light).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tracklog/presentation/item_register_screen/item_register_screen.dart';
import 'package:tracklog/services/item_register.dart';
import 'package:tracklog/theme/app_theme.dart';

import 'fake_item_store.dart';

final _now = DateTime(2026, 12, 10, 11);

RegisterItem _i(String id, ItemDirection dir, ItemKind kind,
        {String name = '',
        String? size,
        String? spec,
        double qty = 1,
        String? reg,
        DateTime? on,
        String? by,
        List<String> photos = const []}) =>
    RegisterItem(
      clientId: id,
      entryDate: on ?? DateTime(2026, 12, 9),
      direction: dir,
      kind: kind,
      name: name,
      tyreSize: size,
      spec: spec,
      quantity: qty,
      regNumber: reg,
      createdBy: by,
      photos: photos,
    );

const _in = ItemDirection.inward, _out = ItemDirection.outward;

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('serials: per line or comma, blanks dropped, each once', () {
    expect(parseSerials(' A1, A2\n\nA3;a1 ,  , A4 '), ['A1', 'A2', 'A3', 'A4']);
    expect(parseSerials(''), isEmpty);
  });

  group('on site = all In minus all Out, per item', () {
    test('tyres by size, brand and spec, however the size was typed', () {
      final lines = onSite([
        _i('1', _in, ItemKind.tyre, size: '235/55 R19', name: 'Assurance', spec: 'TC-114', qty: 40),
        _i('2', _out, ItemKind.tyre, size: '235/55r19', name: 'assurance ', spec: 'tc-114', qty: 12,
            on: DateTime(2026, 12, 10)),
        // Another spec of the same size is another item.
        _i('3', _in, ItemKind.tyre, size: '235/55 R19', name: 'Assurance', spec: 'TC-115', qty: 8),
      ]);
      expect(lines.map((l) => (l.title, l.quantity)), [
        ('235/55r19 · assurance · tc-114', 28.0),
        ('235/55 R19 · Assurance · TC-115', 8.0),
      ]);
      expect(lines.first.lastMoved, DateTime(2026, 12, 10));
    });

    test('a vehicle by number: in then out is gone; out with no in is flagged', () {
      final lines = onSite([
        _i('1', _in, ItemKind.vehicle, reg: 'MH 12 AB 1234', name: 'Nexon EV', qty: 5),
        _i('2', _out, ItemKind.vehicle, reg: 'mh12ab1234', on: DateTime(2026, 12, 10)),
        _i('3', _out, ItemKind.vehicle, reg: 'KA01Z9'),
        _i('4', _in, ItemKind.vehicle, name: 'Harrier mule', on: DateTime(2026, 12, 10)),
      ]);
      expect(lines.map((l) => (l.title, l.quantity, l.short)), [
        ('Harrier mule', 1.0, false),
        ('KA01Z9', -1.0, true),
      ], reason: 'a vehicle is always one, whatever quantity was typed');
    });

    test('tools and other by name; tyres listed first', () {
      final lines = onSite([
        _i('1', _in, ItemKind.other, name: 'Wheel weights', qty: 200),
        _i('2', _in, ItemKind.tool, name: 'Torque wrench', qty: 2),
        _i('3', _in, ItemKind.tyre, size: '205/60 R16', qty: 4),
        _i('4', _out, ItemKind.tool, name: 'torque  wrench', qty: 2),
      ]);
      expect(lines.map((l) => l.kind), [ItemKind.tyre, ItemKind.other]);
    });
  });

  test('what can be saved', () {
    final today = DateTime(2026, 12, 10, 9);
    expect(itemProblems(_i('t', _in, ItemKind.tyre, name: 'Assurance'), today: today), [ItemProblem.needSize]);
    expect(itemProblems(_i('v', _in, ItemKind.vehicle), today: today), [ItemProblem.needVehicle]);
    expect(itemProblems(_i('v', _in, ItemKind.vehicle, name: 'Nexon'), today: today), isEmpty);
    expect(itemProblems(_i('o', _in, ItemKind.other, name: ' '), today: today), [ItemProblem.needName]);
    expect(itemProblems(_i('o', _in, ItemKind.tool, name: 'Jack', qty: 0), today: today),
        [ItemProblem.needQuantity]);
    expect(itemProblems(_i('o', _in, ItemKind.tool, name: 'Jack', on: DateTime(2026, 12, 11)), today: today),
        [ItemProblem.futureDate]);
    expect(itemProblems(_i('o', _in, ItemKind.tool, name: 'Jack', on: DateTime(2026, 12, 10)), today: today),
        isEmpty, reason: 'today is fine at any hour');
    final tyre = RegisterItem(
        clientId: 'x',
        entryDate: today,
        direction: _in,
        kind: ItemKind.tyre,
        tyreSize: '205/60 R16',
        quantity: 4,
        serials: const ['A', 'B']);
    expect(serialCountOff(tyre), isTrue);
  });

  test('what is sent: only the kind\'s own fields; a vehicle is one', () {
    final v = RegisterItem(
      clientId: 'c1',
      entryDate: DateTime(2026, 12, 9),
      direction: _out,
      kind: ItemKind.vehicle,
      name: ' Nexon EV ',
      tyreSize: 'leftover',
      quantity: 3,
      serials: const ['S'],
      regNumber: ' mh12ab1234 ',
      odometerKm: 12450,
      party: '  ',
      remarks: 'Back to Tata',
      source: 'field',
      createdName: 'Kuldeep',
    ).toInsertJson();
    expect(v, {
      'client_id': 'c1',
      'entry_date': '2026-12-09',
      'direction': 'out',
      'kind': 'vehicle',
      'name': 'Nexon EV',
      'tyre_size': null,
      'spec': null,
      'quantity': 1,
      'serials': <String>[],
      'reg_number': 'MH12AB1234',
      'odometer_km': 12450.0,
      'party': null,
      'project_name': null,
      'remarks': 'Back to Tata',
      'photos': <String>[],
      'created_name': 'Kuldeep',
      'source': 'field',
    });
    // Never the database's own columns, never a price.
    for (final k in ['id', 'created_by', 'created_at', 'updated_at', 'rate', 'amount']) {
      expect(v.containsKey(k), isFalse, reason: k);
    }
    // And back again.
    final back = RegisterItem.fromJson({...v, 'id': 'x', 'created_by': 'u', 'quantity': '1.00'});
    expect(back.kind, ItemKind.vehicle);
    expect(back.direction, _out);
    expect(back.quantity, 1);
    expect(back.title, 'MH12AB1234 · Nexon EV');
  });

  test('photo paths: month / entry / number, the same on a re-send', () {
    final i = _i('it-abc', _in, ItemKind.tool, name: 'Jack', on: DateTime(2026, 12, 9));
    expect(LiveItemRegisterStore.photoPath(i, 0, 'JPG'), '2026-12/it-abc/1.jpg');
    expect(LiveItemRegisterStore.photoPath(i, 1, 'png'), '2026-12/it-abc/2.png');
  });

  group('the owner\'s screen', () {
    for (final (name, theme) in [('website, dark', ThemeData.dark(useMaterial3: true)), ('Admin app, light', AppTheme.lightTheme)]) {
      for (final size in [const Size(1280, 800), const Size(360, 780)]) {
        testWidgets('on site, all entries and adding "Other" with a photo · $name · ${size.width.toInt()}', (t) async {
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final store = FakeItemStore(now: () => _now, owner: true, items: [
            _i('t1', _in, ItemKind.tyre, size: '235/55 R19', name: 'Assurance', qty: 40, by: 'tech',
                photos: ['2026-12/t1/1.jpg']),
            _i('t2', _out, ItemKind.tyre, size: '235/55 R19', name: 'Assurance', qty: 12, by: 'tech'),
            _i('v1', _out, ItemKind.vehicle, reg: 'KA01Z9', by: 'tech'),
          ]);
          await t.pumpWidget(MaterialApp(
            theme: theme,
            home: ItemRegisterScreen(
              store: store,
              clock: () => _now,
              picker: ({required bool camera}) async => ItemPhoto(kTinyPng, 'png'),
            ),
          ));
          await t.pumpAndSettle();

          // On site: 40 in − 12 out; the vehicle sent out with no "In" is flagged.
          expect(find.text('28 tyres'), findsOneWidget);
          expect(find.textContaining('an "In" may be missing'), findsOneWidget);
          expect(find.textContaining('₹'), findsNothing);

          await t.tap(find.byKey(const Key('tab-register')));
          await t.pumpAndSettle();
          expect(find.byKey(const Key('item-row-t1')), findsOneWidget);
          expect(find.byKey(const Key('item-thumb-2026-12/t1/1.jpg')), findsOneWidget);
          await t.tap(find.byKey(const Key('item-filter-vehicle')));
          await t.pumpAndSettle();
          expect(find.byKey(const Key('item-row-t1')), findsNothing);
          expect(find.byKey(const Key('item-row-v1')), findsOneWidget);
          await t.tap(find.byKey(const Key('item-filter-all')));
          await t.pumpAndSettle();

          // Add "Other": only the owner has it.
          await t.tap(find.byKey(const Key('item-add')));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const Key('item-kind-other')));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const Key('item-save')));
          await t.pumpAndSettle();
          expect(find.text('Type what the item is.'), findsOneWidget);
          expect(store.addCalls, 0);
          await t.enterText(find.byKey(const Key('item-name')), 'Wheel weights');
          await t.enterText(find.byKey(const Key('item-qty')), '200');
          await t.ensureVisible(find.byKey(const Key('item-gallery')));
          await t.tap(find.byKey(const Key('item-gallery')));
          await t.pumpAndSettle();
          expect(find.byKey(const Key('item-photo-0')), findsOneWidget);
          await t.ensureVisible(find.byKey(const Key('item-remarks')));
          await t.enterText(find.byKey(const Key('item-remarks')), 'For the balancing rig');
          await t.tap(find.byKey(const Key('item-save')));
          await t.pumpAndSettle();
          expect(find.text('Saved in the register'), findsOneWidget);
          final added = store.items.last;
          expect(added.kind, ItemKind.other);
          expect(added.name, 'Wheel weights');
          expect(added.quantity, 200);
          expect(added.photos, ['2026-12/${added.clientId}/1.png']);
          expect(added.createdName, 'Dhrupad');
          expect(added.source, isNot('field'));
          expect(added.entryDate, DateTime(2026, 12, 10));

          // Delete asks first.
          await t.scrollUntilVisible(find.byKey(const Key('item-delete-v1')), 200,
              scrollable: find
                  .descendant(of: find.byKey(const Key('items-register-list')), matching: find.byType(Scrollable))
                  .first);
          // Clear of the "Saved" bar at the foot of a phone screen.
          await t.ensureVisible(find.byKey(const Key('item-delete-v1')));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const Key('item-delete-v1')));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const Key('item-delete-yes')));
          await t.pumpAndSettle();
          expect(store.items.map((i) => i.clientId), isNot(contains('v1')));
          expect(t.takeException(), isNull);
        });
      }
    }

    testWidgets('the table not there yet: says so plainly', (t) async {
      final store = _FailingStore();
      await t.pumpWidget(MaterialApp(theme: ThemeData.dark(useMaterial3: true), home: ItemRegisterScreen(store: store)));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('items-load-failed')), findsOneWidget);
      expect(find.textContaining('the register table is not set up yet'), findsOneWidget);
    });
  });
}

class _FailingStore extends FakeItemStore {
  @override
  Future<List<RegisterItem>> list({int limit = 1000}) async =>
      throw Exception('PostgrestException(message: relation "public.item_register" does not exist, code: 42P01)');
}
