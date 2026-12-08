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

      test('each bus is one wire that splits into the Raptor and the GL2000', () {
        for (final bus in ['can1_bus', 'can2_bus']) {
          final t = routes.trunks.where((t) => t.sourceId == bus).toList();
          expect(t, hasLength(1), reason: bus);
          expect(t.single.conns.map((c) => c.toNodeId).toSet(), {'gl2000', 'raptor'});
          expect(t.single.junctions, hasLength(1), reason: bus);
          expect(t.single.arrows, hasLength(2));
        }
      });

      test('only the bus split crosses, once', () {
        // Two buses each feeding both loggers from the same side cannot be
        // drawn without one crossing; nothing else may cross.
        expect(routes.crossings, 1);
      });

      test('power is badges, not wires', () {
        expect(routes.powerFeeds, {'power_bar': ['gl2000', 'raptor']});
        expect(routes.trunks.where((t) => t.sourceId == 'power_bar'), isEmpty);
      });

      test('stacked cards join straight; labels only where they add something', () {
        for (final (from, to) in const [('imu', 'vbox'), ('kvaser', 'raptor')]) {
          final t = routes.trunks.singleWhere((t) => t.sourceId == from);
          expect(t.segments, hasLength(1), reason: from);
          expect(t.segments.single.isVertical, isTrue, reason: from);
          expect(t.conns.single.toNodeId, to);
        }
        expect({for (final t in routes.trunks) if (t.label != null) t.label},
            {'TMS_CAN', 'CAN 4 · VBOX', 'Offload', 'Flash'});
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
