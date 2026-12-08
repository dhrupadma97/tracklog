// Instruments → Schematic: the standard TATA BETA wiring must read cleanly —
// no wire through a card, vertical runs never on top of each other, and only
// the crossings the parallel backbone makes unavoidable.

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/data/instrumentation_data.dart';
import 'package:tracklog/presentation/instrumentation_screen/schematic_router.dart';

({SchematicRoutes routes, Map<String, Offset> centers}) route(double w, double h) {
  final p = tataBetaProfile;
  final rows = {for (final n in p.schematicNodes) n.id: n.y};
  final centers = layoutSchematic(p.schematicNodes, w, h, rows: rows);
  final routes = routeSchematic(
    nodes: p.schematicNodes,
    connections: p.schematicConnections,
    centers: centers,
    columnOf: {for (final n in p.schematicNodes) n.id: schematicColumn(n)},
    colW: w / schematicColumnCount,
  );
  return (routes: routes, centers: centers);
}

Rect card(Offset c) =>
    Rect.fromCenter(center: c, width: kSchematicNodeW, height: kSchematicNodeH);

void main() {
  test('CAN 3 · ADAS is out of the setup; its pins stay on the connector', () {
    final p = tataBetaProfile;
    expect(p.schematicNodes.map((n) => n.id), isNot(contains('can3_bus')));
    expect(
        p.schematicConnections.where((c) =>
            c.fromNodeId == 'can3_bus' || c.toNodeId == 'can3_bus' || c.busIndex == 3),
        isEmpty);
    expect(p.buses.map((b) => b.id), ['pt_can', 'body_can']);
    expect(p.obdPinout.where((pin) => pin.description.startsWith('ADAS')).length, 2);
  });

  test('CANoe is out of the setup; it stays in the instrument list', () {
    final p = tataBetaProfile;
    expect(p.schematicNodes.where((n) => n.id == 'pc_canoe' || n.instrumentId == 'canoe'),
        isEmpty);
    expect(p.schematicConnections.where((c) => c.toNodeId == 'pc_canoe' || c.label == 'Offload'),
        isEmpty);
    expect(instrumentCatalog.map((i) => i.id), contains('canoe'));
  });

  test('channel numbers survive a save and reload; old rows read as none', () {
    for (final c in tataBetaProfile.schematicConnections) {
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
        tataBetaProfile.schematicConnections
            .where((c) => c.fromNodeId == 'huf')
            .map((c) => c.toNodeId)
            .toSet(),
        {'raptor', 'gl2000'});
  });

  for (final size in const [Size(1000, 470), Size(1500, 560), Size(1920, 760)]) {
    group('at ${size.width.toInt()} × ${size.height.toInt()}', () {
      final r = route(size.width, size.height);
      final routes = r.routes;
      final cards = {for (final e in r.centers.entries) e.key: card(e.value)};

      test('cards do not overlap and stay on the canvas', () {
        final list = cards.entries.toList();
        for (var i = 0; i < list.length; i++) {
          final a = list[i].value;
          expect(a.top, greaterThan(40), reason: '${list[i].key} under the headings');
          expect(a.bottom, lessThan(size.height), reason: list[i].key);
          for (var j = i + 1; j < list.length; j++) {
            expect(a.overlaps(list[j].value), isFalse,
                reason: '${list[i].key} / ${list[j].key}');
          }
        }
      });

      test('no wire runs through a card', () {
        for (final t in routes.trunks) {
          for (final s in t.segments) {
            final seg = Rect.fromPoints(s.a, s.b);
            cards.forEach((id, c) {
              // Inside the card, not merely touching its edge at a port.
              final inner = c.deflate(1.5);
              final hit = s.isVertical
                  ? s.a.dx > inner.left &&
                      s.a.dx < inner.right &&
                      seg.bottom > inner.top &&
                      seg.top < inner.bottom
                  : s.a.dy > inner.top &&
                      s.a.dy < inner.bottom &&
                      seg.right > inner.left &&
                      seg.left < inner.right;
              expect(hit, isFalse, reason: '${t.sourceId} wire through $id');
            });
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

      test('each bus, and the HUF, is one wire that splits into the Raptor and the GL2000', () {
        for (final bus in ['can1_bus', 'can2_bus', 'huf']) {
          final t = routes.trunks.where((t) => t.sourceId == bus).toList();
          expect(t, hasLength(1), reason: bus);
          expect(t.single.conns.map((c) => c.toNodeId).toSet(), {'gl2000', 'raptor'});
          expect(t.single.junctions, hasLength(1), reason: bus);
          expect(t.single.arrows, hasLength(2));
        }
      });

      test('only the unavoidable crossings: one per pair of feeds into both loggers', () {
        // CAN 1, CAN 2 and the HUF each feed both the Raptor and the GL2000
        // from the same side. Any two such feeds must cross once, so three
        // feeds make three crossings; nothing else may cross.
        expect(routes.crossings, 3);
        final both = routes.trunks
            .where((t) => t.conns.map((c) => c.toNodeId).toSet().containsAll({'raptor', 'gl2000'}))
            .map((t) => t.sourceId)
            .toSet();
        expect(both, {'can1_bus', 'can2_bus', 'huf'});
        final pairs = both.length * (both.length - 1) ~/ 2;
        expect(routes.crossings, pairs);
      });

      test('power is badges, not wires', () {
        expect(routes.powerFeeds, {'power_bar': ['gl2000', 'raptor']});
        expect(routes.trunks.where((t) => t.sourceId == 'power_bar'), isEmpty);
      });

      test('stacked cards join straight; labels only where they add something', () {
        for (final (from, to) in const [
          ('imu', 'vbox'),
          ('kvaser', 'raptor'),
          ('raptor', 'gl2000'),
        ]) {
          final t = routes.trunks
              .singleWhere((t) => t.sourceId == from && t.conns.single.toNodeId == to);
          expect(t.segments, hasLength(1), reason: from);
          expect(t.segments.single.isVertical, isTrue, reason: from);
        }
        expect({for (final t in routes.trunks) if (t.label != null) t.label},
            {'TMS_CAN', 'CAN 4 · VBOX', 'Flash', 'Output'});
      });

      test('the Raptor shows the CAN channel of every wire on it but the Kvaser', () {
        final tags = [for (final t in routes.trunks) ...t.portTags];
        String? on(String from, String to) {
          final t = routes.trunks.singleWhere((t) =>
              t.sourceId == from && t.conns.any((c) => c.toNodeId == to));
          final end = from == 'raptor' ? from : to;
          return t.portTags.where((g) => g.nodeId == end).firstOrNull?.text;
        }

        expect(on('can1_bus', 'raptor'), 'CAN 1');
        expect(on('huf', 'raptor'), 'CAN 2');
        expect(on('raptor', 'display'), 'CAN 3');
        expect(on('can2_bus', 'raptor'), 'CAN 4');
        expect(on('raptor', 'gl2000'), 'CAN 1'); // its output CAN to the logger
        expect(on('kvaser', 'raptor'), isNull); // channel not yet known
        expect(tags.every((g) => g.nodeId == 'raptor'), isTrue,
            reason: 'only the Raptor is numbered');
        expect(tags, hasLength(5));

        // Each tag sits just outside the Raptor, clear of every card and of
        // every other tag. (Wire labels steer round tags when painted.)
        final raptor = cards['raptor']!;
        for (var i = 0; i < tags.length; i++) {
          final r = tags[i].rect;
          expect(r.overlaps(raptor), isFalse, reason: tags[i].text);
          expect(r.center.dx - raptor.center.dx, lessThan(raptor.width / 2 + 60));
          cards.forEach((id, c) {
            expect(r.overlaps(c), isFalse, reason: '${tags[i].text} on $id');
          });
          for (var j = i + 1; j < tags.length; j++) {
            expect(r.overlaps(tags[j].rect), isFalse,
                reason: '${tags[i].text} / ${tags[j].text}');
          }
        }
      });
    });
  }

  test('a label that only repeats the card names is left off', () {
    SchematicNode n(String label, [String? sub]) => SchematicNode(
        id: label, label: label, sublabel: sub, nodeType: InstrumentCategory.connector, x: 0, y: 0);
    expect(isInformativeLabel('CAN 1', n('CAN 1 · PT'), n('GL2000', 'Logger')), isFalse);
    expect(isInformativeLabel('PT_CAN', n('Vehicle OBD'), n('CAN 1 · PT')), isFalse);
    expect(isInformativeLabel('Display', n('Raptor CAL'), n('Display', 'UI/UX')), isFalse);
    expect(isInformativeLabel('TMS_CAN', n('HUF', 'TPMS'), n('Raptor CAL')), isTrue);
    expect(isInformativeLabel('CAN 4 · VBOX', n('VBOX 3i'), n('GL2000')), isTrue);
    expect(isInformativeLabel('  ', n('A'), n('B')), isFalse);
  });
}
