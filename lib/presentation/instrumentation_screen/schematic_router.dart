// Wire routing for Instruments → Schematic.
//
// Pure geometry on dart:ui types, so the layout is tested without a widget
// tree (test/schematic_router_test.dart). How a wire is drawn:
//
//  • it leaves its source card on the side facing the target and enters the
//    target at its own port; ports are spread down a card edge in the order of
//    the far end's height, which removes most crossings at the cards;
//  • its vertical run sits in a lane in the gap just before the target's
//    column, and every lane in a gap is distinct, so vertical runs never lie
//    on top of each other (the old router put them all near the middle);
//  • one source feeding several cards in one column with one colour — a CAN
//    bus going to both the GL2000 and the Raptor — is ONE trunk: one port,
//    one lane, and a junction dot where each branch leaves it;
//  • in each gap the lane order with the fewest crossings is chosen, and a
//    vertical run that still crosses another wire is drawn with a break;
//  • two cards stacked in a column with nothing between them are joined by a
//    straight vertical line;
//  • power feeds are not drawn as wires — they climbed across every bus — the
//    powered cards carry a ⚡ badge instead ([SchematicRoutes.powerFeeds]);
//  • a wire with a [SchematicConnection.fromPort] / [SchematicConnection.toPort]
//    gets a channel tag ('CAN 3') where it meets that card ([PortTag]).

import 'dart:math' as math;
import 'dart:ui';

import '../../data/instrumentation_data.dart';

const double kSchematicNodeW = 116;
const double kSchematicNodeH = 54;
const double _halfW = kSchematicNodeW / 2;
const double _halfH = kSchematicNodeH / 2;

/// One straight, axis-aligned piece of a trunk.
class WireSegment {
  final Offset a;
  final Offset b;

  /// On a vertical segment: the y of each place another wire's horizontal
  /// run crosses it without connecting. Drawn as a short break.
  final List<double> breaks = [];

  WireSegment(this.a, this.b);

  bool get isVertical => (a.dx - b.dx).abs() < 0.5 && (a.dy - b.dy).abs() >= 0.5;
  bool get isHorizontal => (a.dy - b.dy).abs() < 0.5 && (a.dx - b.dx).abs() >= 0.5;
  double get length => (b - a).distance;
}

/// A drawn group of wires from one source port.
class SchematicTrunk {
  final String sourceId;
  final List<SchematicConnection> conns;
  final Color color;
  final List<WireSegment> segments = [];

  /// Source port → each target port, for the travelling flow dots.
  final List<List<Offset>> branches = [];

  /// Arrowhead at each target: the tip and the direction it points.
  final List<(Offset, Offset)> arrows = [];

  /// Where a branch leaves the trunk (three or more runs meet).
  final List<Offset> junctions = [];

  String? label;
  Offset? labelAnchor;

  /// Channel tags ('CAN 3') where a wire meets a numbered device.
  final List<PortTag> portTags = [];

  SchematicTrunk(this.sourceId, this.conns, this.color);

  bool touches(String nodeId) =>
      sourceId == nodeId || conns.any((c) => c.toNodeId == nodeId);
}

/// Which channel a wire uses on a device, shown where it meets the card.
class PortTag {
  final String nodeId;
  final String text;

  /// The port on the card edge.
  final Offset port;

  /// Unit vector pointing out of the card at [port].
  final Offset outward;

  /// True at the wire's target, where an arrowhead sits between the card and
  /// the tag.
  final bool atTarget;

  const PortTag(this.nodeId, this.text, this.port, this.outward, {required this.atTarget});

  static const double width = 34;
  static const double height = 12;

  /// Where the tag is drawn: just outside the card, beyond the arrowhead.
  Rect get rect {
    final gap = atTarget ? 10.0 : 3.0;
    final half = outward.dx != 0 ? width / 2 : height / 2;
    return Rect.fromCenter(
        center: port + outward * (gap + half), width: width, height: height);
  }
}

class SchematicRoutes {
  final List<SchematicTrunk> trunks;

  /// Power node id → the cards it powers. Shown as badges, not wires.
  final Map<String, List<String>> powerFeeds;

  /// Places a wire crosses another without connecting.
  final int crossings;

  const SchematicRoutes(this.trunks, this.powerFeeds, this.crossings);

  Set<String> get powered => {for (final l in powerFeeds.values) ...l};
}

/// A power feed is drawn as a badge, not a wire.
bool isPowerFeed(SchematicConnection c, Map<String, SchematicNode> byId) =>
    byId[c.fromNodeId]?.nodeType == InstrumentCategory.power ||
    wireLegendKey(c) == 'Power';

/// Whether a wire's label tells the reader something the two cards it joins
/// do not already say. "CAN 1" between "CAN 1 · PT" and the GL2000, or
/// "Display" into the Display card, only repeats them; "TMS_CAN", "Offload",
/// "CAN 4 · VBOX" do not.
bool isInformativeLabel(String label, SchematicNode? a, SchematicNode? b) {
  Set<String> tokens(String? s) => (s ?? '')
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((t) => t.isNotEmpty && t != 'can')
      .toSet();
  final l = tokens(label);
  if (l.isEmpty) return false;
  final known = {
    ...tokens(a?.label),
    ...tokens(a?.sublabel),
    ...tokens(b?.label),
    ...tokens(b?.sublabel),
  };
  return !known.containsAll(l);
}

enum _Kind { forward, backward, loop, vertical }

class _Build {
  final SchematicTrunk out;
  final _Kind kind;
  final int gap; // lanes sit between column [gap] and [gap] + 1
  final bool srcRight; // leaves the source's right edge (else left)
  final bool tgtLeft; // enters each target's left edge (else right)
  Offset? srcPort;
  final Map<SchematicConnection, Offset> tgtPorts = {};
  double laneX = 0;

  _Build(this.out, this.kind, this.gap, {required this.srcRight, required this.tgtLeft});

  double get inY => srcPort!.dy;
  Iterable<double> get outYs => tgtPorts.values.map((p) => p.dy);
  double get lo => [inY, ...outYs].reduce(math.min);
  double get hi => [inY, ...outYs].reduce(math.max);

  /// Which way the horizontal runs go from the lane: true = towards the right.
  /// A horizontal crosses the lanes on its side whose span holds its y.
  bool get inGoesRight => !srcRight; // source to the right of the lane
  bool get outGoesRight => tgtLeft; // targets to the right of the lane
}

class _Attach {
  final _Build trunk;
  final SchematicConnection? conn; // null = the trunk's source end
  final double otherY;
  final int order;
  const _Attach(this.trunk, this.conn, this.otherY, this.order);
}

/// Routes every wire. [centers] are the card centres in pixels, [columnOf]
/// each card's column and [colW] the column width (column c is centred at
/// colW * (c + 0.5)).
SchematicRoutes routeSchematic({
  required List<SchematicNode> nodes,
  required List<SchematicConnection> connections,
  required Map<String, Offset> centers,
  required Map<String, int> columnOf,
  required double colW,
}) {
  final byId = {for (final n in nodes) n.id: n};
  double colX(int c) => colW * (c + 0.5);
  final lastCol = columnOf.values.fold<int>(0, math.max);

  final powerFeeds = <String, List<String>>{};
  final builds = <String, _Build>{};
  final order = <_Build>[];

  for (final c in connections) {
    final a = centers[c.fromNodeId], b = centers[c.toNodeId];
    final ca = columnOf[c.fromNodeId], cb = columnOf[c.toNodeId];
    if (a == null || b == null || ca == null || cb == null) continue;
    if (c.fromNodeId == c.toNodeId) continue;
    if (isPowerFeed(c, byId)) {
      powerFeeds.putIfAbsent(c.fromNodeId, () => []).add(c.toNodeId);
      continue;
    }
    final cv = wireColorValue(c);
    final color = Color(cv);
    late final String key;
    late final _Build Function(SchematicTrunk) make;
    if (ca == cb) {
      final top = math.min(a.dy, b.dy), bottom = math.max(a.dy, b.dy);
      final between = nodes.any((n) =>
          n.id != c.fromNodeId &&
          n.id != c.toNodeId &&
          columnOf[n.id] == ca &&
          centers[n.id] != null &&
          centers[n.id]!.dy > top &&
          centers[n.id]!.dy < bottom);
      if (!between) {
        key = 'v|${c.fromNodeId}|${c.toNodeId}|$cv';
        make = (t) => _Build(t, _Kind.vertical, -1, srcRight: true, tgtLeft: true);
      } else {
        final right = ca < lastCol; // loop out through the gap beside it
        key = 'l|${c.fromNodeId}|${c.toNodeId}|$cv';
        make = (t) => _Build(t, _Kind.loop, right ? ca : ca - 1,
            srcRight: right, tgtLeft: !right);
      }
    } else if (cb > ca) {
      key = 'f|${c.fromNodeId}|$cv|$cb|${c.fromPort}';
      make = (t) => _Build(t, _Kind.forward, cb - 1, srcRight: true, tgtLeft: true);
    } else {
      key = 'b|${c.fromNodeId}|$cv|$cb|${c.fromPort}';
      make = (t) => _Build(t, _Kind.backward, cb, srcRight: false, tgtLeft: false);
    }
    final existing = builds[key];
    if (existing != null) {
      existing.out.conns.add(c);
    } else {
      final t = make(SchematicTrunk(c.fromNodeId, [c], color));
      builds[key] = t;
      order.add(t);
    }
  }

  // ── Ports: spread each card edge's wires in the order of the far end ──
  final attaches = <String, List<_Attach>>{};
  var seq = 0;
  void attach(String nodeId, bool rightEdge, _Attach a) =>
      attaches.putIfAbsent('$nodeId|$rightEdge', () => []).add(a);
  for (final t in order) {
    if (t.kind == _Kind.vertical) continue;
    final targetsY = [for (final c in t.out.conns) centers[c.toNodeId]!.dy];
    attach(t.out.sourceId, t.srcRight,
        _Attach(t, null, targetsY.reduce((x, y) => x + y) / targetsY.length, seq++));
    for (final c in t.out.conns) {
      attach(c.toNodeId, !t.tgtLeft, _Attach(t, c, centers[c.fromNodeId]!.dy, seq++));
    }
  }
  attaches.forEach((key, list) {
    final sep = key.lastIndexOf('|');
    final nodeId = key.substring(0, sep);
    final rightEdge = key.substring(sep + 1) == 'true';
    final center = centers[nodeId]!;
    list.sort((x, y) {
      final d = x.otherY.compareTo(y.otherY);
      return d != 0 ? d : x.order.compareTo(y.order);
    });
    final k = list.length;
    final spacing = k <= 1 ? 0.0 : math.min(16.0, (kSchematicNodeH - 14) / (k - 1));
    for (var i = 0; i < k; i++) {
      final p = Offset(center.dx + (rightEdge ? _halfW : -_halfW),
          center.dy + (i - (k - 1) / 2) * spacing);
      final a = list[i];
      if (a.conn == null) {
        a.trunk.srcPort = p;
      } else {
        a.trunk.tgtPorts[a.conn!] = p;
      }
    }
  });

  // ── Lanes: per gap, the order with the fewest crossings ──
  final byGap = <int, List<_Build>>{};
  for (final t in order) {
    if (t.kind != _Kind.vertical) byGap.putIfAbsent(t.gap, () => []).add(t);
  }
  byGap.forEach((gap, list) {
    final best = _bestOrder(list);
    final left = colX(gap) + _halfW + 14, right = colX(gap + 1) - _halfW - 14;
    final n = best.length;
    final spacing = n <= 1 ? 0.0 : math.min(22.0, math.max(0.0, right - left) / (n - 1));
    final start = (left + right) / 2 - spacing * (n - 1) / 2;
    for (var i = 0; i < n; i++) {
      best[i].laneX = start + i * spacing;
    }
  });

  // ── Geometry ──
  for (final t in order) {
    final out = t.out;
    if (t.kind == _Kind.vertical) {
      final c = out.conns.first;
      final a = centers[c.fromNodeId]!, b = centers[c.toNodeId]!;
      final down = b.dy > a.dy;
      final p0 = Offset(a.dx, a.dy + (down ? _halfH : -_halfH));
      final p1 = Offset(b.dx, b.dy + (down ? -_halfH : _halfH));
      out.segments.add(WireSegment(p0, p1));
      out.branches.add([p0, p1]);
      out.arrows.add((p1, Offset(0, down ? 1 : -1)));
      final dir = Offset(0, down ? 1 : -1);
      if (c.fromPort != null) {
        out.portTags.add(PortTag(c.fromNodeId, c.fromPort!, p0, dir, atTarget: false));
      }
      if (c.toPort != null) {
        out.portTags.add(PortTag(c.toNodeId, c.toPort!, p1, -dir, atTarget: true));
      }
      continue;
    }
    final x = t.laneX;
    final src = t.srcPort!;
    out.segments.add(WireSegment(src, Offset(x, src.dy)));
    if (t.hi - t.lo >= 0.5) {
      out.segments.add(WireSegment(Offset(x, t.lo), Offset(x, t.hi)));
    }
    final fromPort = out.conns.first.fromPort; // part of the trunk key
    if (fromPort != null) {
      out.portTags.add(PortTag(out.sourceId, fromPort, src,
          Offset(t.srcRight ? 1 : -1, 0), atTarget: false));
    }
    for (final c in out.conns) {
      final p = t.tgtPorts[c]!;
      out.segments.add(WireSegment(Offset(x, p.dy), p));
      out.branches.add([src, Offset(x, src.dy), Offset(x, p.dy), p]);
      out.arrows.add((p, Offset(p.dx > x ? 1 : -1, 0)));
      if (c.toPort != null) {
        out.portTags.add(PortTag(c.toNodeId, c.toPort!, p,
            Offset(t.tgtLeft ? -1 : 1, 0), atTarget: true));
      }
    }
    // A junction where three or more runs meet on the lane.
    final ys = <double>{t.inY, ...t.outYs};
    for (final y in ys) {
      var deg = 0;
      if ((y - t.inY).abs() < 0.5) deg++;
      deg += t.outYs.where((o) => (o - y).abs() < 0.5).length;
      if (y > t.lo + 0.5) deg++;
      if (y < t.hi - 0.5) deg++;
      if (deg >= 3) out.junctions.add(Offset(x, y));
    }
  }

  // ── Crossings: a vertical run over another trunk's horizontal run ──
  var crossings = 0;
  for (final t in order) {
    for (final v in t.out.segments.where((s) => s.isVertical)) {
      final x = v.a.dx;
      final y0 = math.min(v.a.dy, v.b.dy), y1 = math.max(v.a.dy, v.b.dy);
      for (final u in order) {
        if (identical(u, t)) continue;
        for (final h in u.out.segments.where((s) => s.isHorizontal)) {
          final y = h.a.dy;
          final x0 = math.min(h.a.dx, h.b.dx), x1 = math.max(h.a.dx, h.b.dx);
          if (y > y0 + 0.5 && y < y1 - 0.5 && x > x0 + 0.5 && x < x1 - 0.5) {
            v.breaks.add(y);
            crossings++;
          }
        }
      }
    }
  }

  // ── Labels: only the ones that add something ──
  for (final t in order) {
    final out = t.out;
    final src = byId[out.sourceId];
    final texts = <String>[];
    for (final c in out.conns) {
      final l = c.label.trim();
      if (l.isNotEmpty && !texts.contains(l) && isInformativeLabel(l, src, byId[c.toNodeId])) {
        texts.add(l);
      }
    }
    if (texts.isEmpty) continue;
    out.label = texts.join(' · ');
    final first = out.segments.first;
    final vertical = out.segments.where((s) => s.isVertical).firstOrNull;
    if (first.length >= 36 || vertical == null) {
      out.labelAnchor = Offset.lerp(first.a, first.b, 0.5);
    } else {
      out.labelAnchor = Offset.lerp(vertical.a, vertical.b, 0.5);
    }
  }

  return SchematicRoutes([for (final t in order) t.out], powerFeeds, crossings);
}

/// Crossings inside one gap for a lane order (index = left to right).
int _gapCrossings(List<_Build> lanes) {
  var n = 0;
  bool inside(double y, _Build u) => y > u.lo + 0.5 && y < u.hi - 0.5;
  for (var i = 0; i < lanes.length; i++) {
    final t = lanes[i];
    final runs = <(double, bool)>[
      (t.inY, t.inGoesRight),
      for (final y in t.outYs) (y, t.outGoesRight),
    ];
    for (final (y, right) in runs) {
      if (right) {
        for (var j = i + 1; j < lanes.length; j++) {
          if (inside(y, lanes[j])) n++;
        }
      } else {
        for (var j = 0; j < i; j++) {
          if (inside(y, lanes[j])) n++;
        }
      }
    }
  }
  return n;
}

/// The lane order with the fewest crossings: every order for up to seven
/// lanes, otherwise by the source's height.
List<_Build> _bestOrder(List<_Build> list) {
  final start = [...list]..sort((a, b) => a.inY.compareTo(b.inY));
  if (start.length <= 1 || start.length > 7) return start;
  var best = start;
  var bestScore = _gapCrossings(start);
  void permute(List<_Build> prefix, List<_Build> rest) {
    if (bestScore == 0) return;
    if (rest.isEmpty) {
      final s = _gapCrossings(prefix);
      if (s < bestScore) {
        bestScore = s;
        best = [...prefix];
      }
      return;
    }
    for (var i = 0; i < rest.length; i++) {
      permute([...prefix, rest[i]], [...rest.sublist(0, i), ...rest.sublist(i + 1)]);
    }
  }

  permute([], start);
  return best;
}

/// Card centres in pixels: every card in its fixed left → right column
/// ([schematicColumn]), at its height fraction from [rows] (the template's
/// layout, by node id), else its own stored y, else spread evenly down the
/// column. The top 46 px are kept for the column headings.
Map<String, Offset> layoutSchematic(List<SchematicNode> nodes, double w, double h,
    {Map<String, double> rows = const {}}) {
  const topPad = 46.0;
  const botPad = 18.0;
  final usableH = (h - topPad - botPad).clamp(80.0, h);
  final colW = w / schematicColumnCount;

  final byCol = <int, List<SchematicNode>>{};
  for (final n in nodes) {
    byCol.putIfAbsent(schematicColumn(n), () => []).add(n);
  }
  final centers = <String, Offset>{};
  byCol.forEach((col, list) {
    list.sort((a, b) => schematicRow(a).compareTo(schematicRow(b)));
    final k = list.length;
    final cx = colW * (col + 0.5);
    for (var i = 0; i < k; i++) {
      final n = list[i];
      final frac = rows[n.id] ?? ((n.y > 0.0 && n.y < 1.0) ? n.y : (i + 0.5) / k);
      centers[n.id] = Offset(cx, topPad + usableH * frac);
    }
  });
  return centers;
}
