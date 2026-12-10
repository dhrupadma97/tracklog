// Instruments → Schematic: the standard TATA BETA wiring must read cleanly —
// no wire through a card, vertical runs never on top of each other, and only
// the crossings the parallel backbone makes unavoidable. And a reviewer's
// notes (9 Dec 2026): PT CAN / Body CAN by name, the loggers' channels listed
// inside their boxes with each wire ending at the border, power wires drawn,
// the car feeding one distribution box that powers all but the VBOX (own
// battery), one 120 Ω per CAN line at the end it starts from (OBD first),
// no Kvaser or IMU, and the flashing notes on the canvas.

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/data/instrumentation_data.dart';
import 'package:tracklog/presentation/instrumentation_screen/schematic_router.dart';

({SchematicRoutes routes, Map<String, Offset> centers}) route(double w, double h) {
  final p = tataBetaProfile;
  final rows = {for (final n in p.schematicNodes) n.id: n.y};
  final centers =
      layoutSchematic(p.schematicNodes, w, h, rows: rows, connections: p.schematicConnections);
  final routes = routeSchematic(
    nodes: p.schematicNodes,
    connections: p.schematicConnections,
    centers: centers,
    columnOf: {for (final n in p.schematicNodes) n.id: schematicColumn(n)},
    colW: w / schematicColumnCount,
  );
  return (routes: routes, centers: centers);
}

/// Whether a segment runs through the inside of [r] (touching its edge at a
/// port does not count).
bool through(WireSegment s, Rect r) {
  final seg = Rect.fromPoints(s.a, s.b);
  final inner = r.deflate(1.5);
  return s.isVertical
      ? s.a.dx > inner.left && s.a.dx < inner.right && seg.bottom > inner.top && seg.top < inner.bottom
      : s.a.dy > inner.top && s.a.dy < inner.bottom && seg.right > inner.left && seg.left < inner.right;
}

void main() {
  final p = tataBetaProfile;
  final ids = p.schematicNodes.map((n) => n.id).toSet();

  test('CAN 3 · ADAS is out of the setup; its pins stay on the connector', () {
    expect(ids, isNot(contains('can3_bus')));
    expect(
        p.schematicConnections.where((c) =>
            c.fromNodeId == 'can3_bus' || c.toNodeId == 'can3_bus' || c.busIndex == 3),
        isEmpty);
    expect(p.buses.map((b) => b.id), ['pt_can', 'body_can']);
    expect(p.obdPinout.where((pin) => pin.description.startsWith('ADAS')).length, 2);
  });

  test('CANoe, the Kvaser and the IMU are off the schematic; all stay in the instrument list', () {
    for (final gone in ['canoe', 'kvaser', 'imu']) {
      expect(p.schematicNodes.where((n) => n.instrumentId == gone), isEmpty, reason: gone);
      expect(instrumentCatalog.map((i) => i.id), contains(gone));
    }
    expect(ids.intersection({'pc_canoe', 'kvaser', 'imu'}), isEmpty);
    final wired = {for (final c in p.schematicConnections) ...[c.fromNodeId, c.toNodeId]};
    expect(wired.difference(ids), isEmpty, reason: 'no wire to a card that is not there');
  });

  test('the vehicle side reads PT CAN and Body CAN, not CAN 1 / CAN 2', () {
    final byId = {for (final n in p.schematicNodes) n.id: n};
    expect(byId['can1_bus']!.label, 'PT CAN');
    expect(byId['can2_bus']!.label, 'Body CAN');
    expect(p.buses.map((b) => b.name), ['PT CAN', 'Body CAN']);
    for (final c in p.schematicConnections.where((c) => c.fromNodeId == 'obd_port')) {
      expect(c.label, isNot(matches(RegExp(r'^CAN \d'))));
    }
  });

  test('the car feeds one distribution box, which powers everything but the VBOX (own battery)', () {
    final power = p.schematicConnections.where((c) => wireLegendKey(c) == 'Power').toList();
    expect({for (final c in power) c.toNodeId: c.fromNodeId}, {
      'power_bar': 'car_12v',
      'gl2000': 'power_bar', 'raptor': 'power_bar', 'huf': 'power_bar', 'display': 'power_bar',
      'vbox': 'vbox_power',
    });
    // Every device is powered: none is left out.
    final devices = p.schematicNodes.where((n) =>
        n.nodeType != InstrumentCategory.connector && n.nodeType != InstrumentCategory.power);
    for (final d in devices) {
      expect(power.where((c) => c.toNodeId == d.id), hasLength(1), reason: d.id);
    }
  });

  test('channel numbers survive a save and reload; old rows read as none', () {
    for (final c in p.schematicConnections) {
      final back = SchematicConnection.fromJson(c.toJson());
      expect((back.fromPort, back.toPort), (c.fromPort, c.toPort),
          reason: '${c.fromNodeId} → ${c.toNodeId}');
    }
    final old = SchematicConnection.fromJson(const {
      'fromNodeId': 'a', 'toNodeId': 'b', 'label': 'CAN 1', 'protocol': 'can2A', 'busIndex': 1,
    });
    expect((old.fromPort, old.toPort), (null, null));
  });

  test('the HUF feeds both the Raptor and the GL2000', () {
    expect(
        p.schematicConnections.where((c) => c.fromNodeId == 'huf').map((c) => c.toNodeId).toSet(),
        {'raptor', 'gl2000'});
  });

  test('the Raptor, the GL2000 and the OBD list their channels, in order, power last', () {
    final blocks = route(1000, 520).routes.blocks;
    expect(blocks.keys.toSet(), {'raptor', 'gl2000', 'obd_port'},
        reason: 'only devices with named channels');
    expect([for (final r in blocks['obd_port']!.rows) r.caption],
        ['Pin 7/15 · PT CAN', 'Pin 8/9 · Body CAN']);
    expect([for (final r in blocks['raptor']!.rows) r.caption],
        ['CAN 1 · PT CAN', 'CAN 2 · TMS_CAN', 'CAN 3 · Display', 'CAN 4 · Body CAN', '12 V in']);
    expect([for (final r in blocks['gl2000']!.rows) r.caption],
        ['CAN 1 · PT CAN', 'CAN 2 · Body CAN', 'CAN 3 · TMS_CAN', 'CAN 4 · VBOX 3i', '12 V in']);
    // Inputs on the side they come from; the Display and the power on the right.
    final raptor = {for (final r in blocks['raptor']!.rows) r.channel: (r.left, r.right)};
    expect(raptor, {
      'CAN 1': (true, false), 'CAN 2': (true, false), 'CAN 3': (false, true),
      'CAN 4': (true, false), '12 V': (false, true),
    });
    expect(blocks['raptor']!.rows.last.power, isTrue);
  });

  for (final size in const [Size(1000, 520), Size(1500, 620), Size(1920, 760)]) {
    group('at ${size.width.toInt()} × ${size.height.toInt()}', () {
      final r = route(size.width, size.height);
      final routes = r.routes;
      final cards = {
        for (final e in r.centers.entries) e.key: schematicCardRect(e.value, routes.blocks[e.key]),
      };
      final notes = schematicNotesRect(size.width, size.height);
      SchematicTrunk trunk(String from, String to) => routes.trunks
          .singleWhere((t) => t.sourceId == from && t.conns.any((c) => c.toNodeId == to));

      test('cards do not overlap, stay on the canvas, and leave the notes clear', () {
        final list = cards.entries.toList();
        for (var i = 0; i < list.length; i++) {
          final a = list[i].value;
          expect(a.top, greaterThan(40), reason: '${list[i].key} under the headings');
          expect(a.bottom, lessThan(size.height), reason: list[i].key);
          expect(a.overlaps(notes), isFalse, reason: '${list[i].key} on the notes');
          for (var j = i + 1; j < list.length; j++) {
            expect(a.overlaps(list[j].value), isFalse,
                reason: '${list[i].key} / ${list[j].key}');
          }
        }
        expect(notes.left, greaterThan(0));
        expect(notes.bottom, lessThan(size.height));
        expect(notes.height, greaterThan(140), reason: 'room for the three points');
      });

      test('no wire runs through a card or the notes', () {
        for (final t in routes.trunks) {
          for (final s in t.segments) {
            cards.forEach((id, c) {
              expect(through(s, c), isFalse, reason: '${t.sourceId} wire through $id');
            });
            expect(through(s, notes.inflate(2)), isFalse, reason: '${t.sourceId} wire through the notes');
          }
        }
      });

      test('vertical runs never lie on top of each other', () {
        final verticals = [
          for (final t in routes.trunks)
            for (final s in t.segments.where((s) => s.isVertical)) (t, s),
        ];
        for (var i = 0; i < verticals.length; i++) {
          for (var j = i + 1; j < verticals.length; j++) {
            final (ta, a) = verticals[i];
            final (tb, b) = verticals[j];
            if ((a.a.dx - b.a.dx).abs() > 1) continue;
            final overlap = math.min(math.max(a.a.dy, a.b.dy), math.max(b.a.dy, b.b.dy)) -
                math.max(math.min(a.a.dy, a.b.dy), math.min(b.a.dy, b.b.dy));
            expect(overlap, lessThan(1), reason: '${ta.sourceId} / ${tb.sourceId}');
          }
        }
      });

      test('each bus, the HUF and the power is one wire that splits into the Raptor and the GL2000', () {
        for (final src in ['can1_bus', 'can2_bus', 'huf']) {
          expect(routes.trunks.where((t) => t.sourceId == src), hasLength(1), reason: src);
        }
        for (final src in ['can1_bus', 'can2_bus', 'huf', 'power_bar']) {
          final t = trunk(src, 'raptor');
          expect(t.conns.map((c) => c.toNodeId).toSet(), {'gl2000', 'raptor'}, reason: src);
          expect(t.junctions, hasLength(1), reason: src);
          expect(t.arrows, hasLength(2));
        }
      });

      test('only the feeds into both loggers cross, and only as the channel order forces', () {
        // Which trunk owns each break: the horizontal run crossing there.
        final pairs = <String>[];
        for (final t in routes.trunks) {
          for (final v in t.segments.where((s) => s.isVertical)) {
            for (final y in v.breaks) {
              final u = routes.trunks.singleWhere((u) =>
                  !identical(u, t) &&
                  u.segments.any((h) =>
                      h.isHorizontal &&
                      (h.a.dy - y).abs() < 0.5 &&
                      math.min(h.a.dx, h.b.dx) < v.a.dx &&
                      math.max(h.a.dx, h.b.dx) > v.a.dx));
              pairs.add(([t.sourceId, u.sourceId]..sort()).join(' × '));
            }
          }
        }
        const both = {'can1_bus', 'can2_bus', 'huf'};
        // The loggers' power comes down beside them from the box above, so it
        // must cross the Raptor → Display line once.
        final power = pairs.where((p) => p == 'power_bar × raptor').length;
        expect(power, 1);
        for (final pair in pairs.where((p) => p != 'power_bar × raptor')) {
          expect(pair.split(' × ').every(both.contains), isTrue, reason: pair);
        }
        expect(routes.crossings, pairs.length);
        // One per pair of feeds into both loggers, plus one: the Raptor takes
        // TMS_CAN above Body CAN (its CAN 2 and CAN 4), the GL2000 below it
        // (its CAN 3 and CAN 2), so those two must cross once more.
        expect(routes.crossings - power, 4);
      });

      test('every wire on a channel ends on the card border, at its row', () {
        for (final t in routes.trunks) {
          if (t.segments.length == 1 && t.segments.single.isVertical) continue; // stacked cards
          for (var i = 0; i < t.conns.length; i++) {
            final c = t.conns[i];
            final ends = [
              (c.toNodeId, c.toPort, t.branches[i].last),
              (c.fromNodeId, c.fromPort, t.branches[i].first),
            ];
            for (final (id, port, at) in ends) {
              final block = routes.blocks[id];
              if (block == null || port == null) continue;
              final card = cards[id]!;
              final onRight = (at.dx - card.right).abs() < 0.5;
              expect(onRight || (at.dx - card.left).abs() < 0.5, isTrue,
                  reason: '$id $port on the border');
              final row = block.row(port, rightEdge: onRight)!;
              expect(at.dy, closeTo(card.center.dy + row.dy, 0.01), reason: '$id $port row');
              expect(at.dy, inExclusiveRange(card.top + kPortHeadH, card.bottom));
            }
          }
        }
      });

      test('stacked cards join straight; the Display, the VBOX and the HUF power line up', () {
        for (final (from, to) in const [
          ('raptor', 'gl2000'),
          ('vbox_power', 'vbox'),
          ('car_12v', 'power_bar'),
          ('power_bar', 'display'),
        ]) {
          final t = routes.trunks
              .singleWhere((t) => t.sourceId == from && t.conns.length == 1 && t.conns.single.toNodeId == to);
          expect(t.segments, hasLength(1), reason: from);
          expect(t.segments.single.isVertical, isTrue, reason: from);
        }
        for (final (from, to) in const [('raptor', 'display'), ('vbox', 'gl2000'), ('power_bar', 'huf')]) {
          expect(trunk(from, to).segments.where((s) => s.isVertical), isEmpty,
              reason: '$from → $to straight');
        }
        // The HUF's power passes over the Raptor, not through it.
        final huf = trunk('power_bar', 'huf').segments.first;
        expect(huf.a.dy, lessThan(cards['raptor']!.top - 10));
        expect({for (final t in routes.trunks) if (t.label != null) t.label},
            {'TMS_CAN', 'Output · CAN 1'});
      });

      test('one 120 Ω per CAN line, at the end it starts from; none on power', () {
        // The owner, 10 Dec 2026: "only one side 120 ohms is enough".
        final ends = [for (final t in routes.terminations) (t.nodeId, t.channel)];
        expect(ends.toSet(), {
          ('obd_port', 'Pin 7/15'), // PT CAN → Raptor CAN 1, GL2000 CAN 1
          ('obd_port', 'Pin 8/9'), // Body CAN → Raptor CAN 4, GL2000 CAN 2
          ('huf', null), // TMS_CAN → Raptor CAN 2, GL2000 CAN 3
          ('raptor', 'CAN 3'), // Display CAN → Display
          ('raptor', 'CAN 1'), // Output · CAN 1 → GL2000 CAN 1
          ('vbox', null), // VBOX CAN → GL2000 CAN 4
        });
        expect(ends.length, ends.toSet().length, reason: 'one chip per end');
        expect(routes.terminationAt('huf')!.network, 'TMS_CAN');
        expect(routes.terminationAt('raptor', 'CAN 3')!.network, 'Display CAN');
        expect(routes.terminationAt('obd_port', 'Pin 7/15')!.network, 'PT CAN');
        for (final ch in ['CAN 1', 'CAN 2', 'CAN 3', 'CAN 4']) {
          expect(routes.terminationAt('gl2000', ch), isNull, reason: 'far end of $ch');
        }
        expect(routes.terminationAt('display'), isNull, reason: 'far end');
        expect(routes.terminationAt('raptor', '12 V'), isNull, reason: 'power');
        expect(routes.terminationAt('can1_bus'), isNull, reason: 'the bus itself');
      });
    });
  }

  test('a label that only repeats the card names is left off', () {
    SchematicNode n(String label, [String? sub]) => SchematicNode(
        id: label, label: label, sublabel: sub, nodeType: InstrumentCategory.connector, x: 0, y: 0);
    expect(isInformativeLabel('PT CAN', n('PT CAN'), n('GL2000', 'Logger')), isFalse);
    expect(isInformativeLabel('PT CAN', n('Vehicle OBD'), n('PT CAN')), isFalse);
    expect(isInformativeLabel('Display CAN', n('Raptor CAL'), n('Display', 'UI/UX')), isFalse);
    expect(isInformativeLabel('TMS_CAN', n('HUF', 'TPMS'), n('Raptor CAL')), isTrue);
    expect(isInformativeLabel('Output · CAN 1', n('Raptor CAL'), n('GL2000')), isTrue);
    expect(isInformativeLabel('  ', n('A'), n('B')), isFalse);
  });
}

