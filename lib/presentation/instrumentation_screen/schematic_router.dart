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
//  • power is a wire like any other (a reviewer, 9 Dec 2026: "power
//    distribution box is there but connection is not shown");
//  • a device whose wires name its channels ([SchematicConnection.fromPort] /
//    [SchematicConnection.toPort]) is a taller card listing those channels
//    inside it ([PortBlock]); each wire ends on the card's border at its own
//    channel's row (the reviewer: "CAN channels should be denoted inside the
//    raptor block and the connections lines to be terminated at the block
//    borders");
//  • a CAN line between devices has a 120 Ω terminator at each of its two
//    ends ([Termination]); the vehicle's own buses are terminated inside the
//    vehicle, so nothing is added on them.

import 'dart:math' as math;
import 'dart:ui';

import '../../data/instrumentation_data.dart';

const double kSchematicNodeW = 116;
const double kSchematicNodeH = 54;
const double _halfW = kSchematicNodeW / 2;

/// A [PortBlock] card: its title band, then one row per channel.
const double kPortHeadH = 26;
const double kPortRowH = 13;
const double kPortFootH = 5;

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

  SchematicTrunk(this.sourceId, this.conns, this.color);

  bool touches(String nodeId) =>
      sourceId == nodeId || conns.any((c) => c.toNodeId == nodeId);
}

/// One channel listed inside a [PortBlock] card ('CAN 3 · Display').
class PortRow {
  /// As the wires name it: 'CAN 3', '12 V'.
  final String channel;

  /// What the row reads: the channel and the line on it.
  final String caption;

  /// Which card edge its wire meets (a channel used from both sides has
  /// both).
  final bool left;
  final bool right;

  /// The row's centre, from the card's centre.
  final double dy;

  /// A 12 V feed, not a channel.
  final bool power;

  const PortRow(this.channel, this.caption,
      {required this.left, required this.right, required this.dy, this.power = false});
}

/// A device drawn with its channels listed inside its card.
class PortBlock {
  final List<PortRow> rows;
  const PortBlock(this.rows);

  double get height => kPortHeadH + rows.length * kPortRowH + kPortFootH;

  PortRow? row(String? channel, {required bool rightEdge}) => channel == null
      ? null
      : rows
          .where((r) => r.channel == channel && (rightEdge ? r.right : r.left))
          .firstOrNull;
}

/// One end of a CAN line between devices, where a 120 Ω terminating resistor
/// belongs. [channel] is the row on a [PortBlock] card; null on a plain card.
class Termination {
  final String nodeId;
  final String? channel;

  /// The line it ends: 'TMS_CAN', 'Display CAN'.
  final String network;

  const Termination(this.nodeId, this.channel, this.network);
}

class SchematicRoutes {
  final List<SchematicTrunk> trunks;

  /// Places a wire crosses another without connecting.
  final int crossings;

  /// Cards that list their channels, by node id.
  final Map<String, PortBlock> blocks;

  /// Where each device CAN line needs its 120 Ω terminators.
  final List<Termination> terminations;

  const SchematicRoutes(this.trunks, this.crossings,
      {this.blocks = const {}, this.terminations = const []});

  /// The terminator at [nodeId] (on its [channel] row, if a [PortBlock]).
  Termination? terminationAt(String nodeId, [String? channel]) => terminations
      .where((t) => t.nodeId == nodeId && t.channel == channel)
      .firstOrNull;
}

/// A 12 V feed rather than a signal.
bool isPowerWire(SchematicConnection c, Map<String, SchematicNode> byId) =>
    byId[c.fromNodeId]?.nodeType == InstrumentCategory.power ||
    wireLegendKey(c) == 'Power';

/// The card's size: a [PortBlock] is as tall as its rows need.
Size schematicCardSize(PortBlock? block) =>
    Size(kSchematicNodeW, block?.height ?? kSchematicNodeH);

Rect schematicCardRect(Offset center, PortBlock? block) {
  final s = schematicCardSize(block);
  return Rect.fromCenter(center: center, width: s.width, height: s.height);
}

/// 'CAN 2' before 'CAN 10': digit runs compare as numbers.
int _naturalCompare(String a, String b) {
  final re = RegExp(r'\d+|\D+');
  final ta = re.allMatches(a).map((m) => m[0]!).toList();
  final tb = re.allMatches(b).map((m) => m[0]!).toList();
  for (var i = 0; i < math.min(ta.length, tb.length); i++) {
    final x = int.tryParse(ta[i]), y = int.tryParse(tb[i]);
    final d = x != null && y != null ? x.compareTo(y) : ta[i].compareTo(tb[i]);
    if (d != 0) return d;
  }
  return ta.length.compareTo(tb.length);
}

/// The cards that list their channels: every card a wire between columns
/// names a channel on. Rows go in channel order, power last; each says the
/// line on it ('CAN 2 · TMS_CAN', '12 V in').
Map<String, PortBlock> schematicPortBlocks(List<SchematicNode> nodes,
    List<SchematicConnection> connections, Map<String, int> columnOf) {
  final byId = {for (final n in nodes) n.id: n};
  final found = <String, Map<String, ({String caption, bool left, bool right, bool power})>>{};
  void add(String nodeId, String? channel, bool rightEdge, SchematicConnection c, String otherId) {
    final ch = channel?.trim();
    if (ch == null || ch.isEmpty || byId[nodeId] == null) return;
    final power = isPowerWire(c, byId);
    final label = c.label.trim();
    final net = power
        ? 'in'
        : isInformativeLabel(label, byId[c.fromNodeId], byId[c.toNodeId])
            ? label
            : byId[otherId]?.label;
    final rows = found.putIfAbsent(nodeId, () => {});
    final was = rows[ch];
    rows[ch] = (
      caption: was?.caption ?? (net == null || net.isEmpty ? ch : '$ch${power ? ' ' : ' · '}$net'),
      left: (was?.left ?? false) || !rightEdge,
      right: (was?.right ?? false) || rightEdge,
      power: (was?.power ?? false) || power,
    );
  }

  for (final c in connections) {
    final ca = columnOf[c.fromNodeId], cb = columnOf[c.toNodeId];
    if (ca == null || cb == null || ca == cb) continue; // stacked: top / bottom edge
    add(c.fromNodeId, c.fromPort, cb > ca, c, c.toNodeId);
    add(c.toNodeId, c.toPort, cb < ca, c, c.fromNodeId);
  }
  return found.map((id, rows) {
    final keys = rows.keys.toList()
      ..sort((a, b) {
        final pa = rows[a]!.power, pb = rows[b]!.power;
        return pa != pb ? (pa ? 1 : -1) : _naturalCompare(a, b);
      });
    final h = kPortHeadH + keys.length * kPortRowH + kPortFootH;
    return MapEntry(
        id,
        PortBlock([
          for (var i = 0; i < keys.length; i++)
            PortRow(keys[i], rows[keys[i]]!.caption,
                left: rows[keys[i]]!.left,
                right: rows[keys[i]]!.right,
                dy: -h / 2 + kPortHeadH + kPortRowH * (i + 0.5),
                power: rows[keys[i]]!.power),
        ]));
  });
}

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
  final blocks = schematicPortBlocks(nodes, connections, columnOf);
  double halfH(String id) => (blocks[id]?.height ?? kSchematicNodeH) / 2;

  final builds = <String, _Build>{};
  final order = <_Build>[];

  for (final c in connections) {
    final a = centers[c.fromNodeId], b = centers[c.toNodeId];
    final ca = columnOf[c.fromNodeId], cb = columnOf[c.toNodeId];
    if (a == null || b == null || ca == null || cb == null) continue;
    if (c.fromNodeId == c.toNodeId) continue;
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
    final edgeX = center.dx + (rightEdge ? _halfW : -_halfW);
    void place(_Attach a, Offset p) {
      if (a.conn == null) {
        a.trunk.srcPort = p;
      } else {
        a.trunk.tgtPorts[a.conn!] = p;
      }
    }

    // On a card that lists its channels, a wire ends at its channel's row;
    // any other wire on that edge shares the title band.
    final block = blocks[nodeId];
    final free = <_Attach>[];
    for (final a in list) {
      final channel = a.conn == null ? a.trunk.out.conns.first.fromPort : a.conn!.toPort;
      final row = block?.row(channel?.trim(), rightEdge: rightEdge);
      if (row == null) {
        free.add(a);
      } else {
        place(a, Offset(edgeX, center.dy + row.dy));
      }
    }
    free.sort((x, y) {
      final d = x.otherY.compareTo(y.otherY);
      return d != 0 ? d : x.order.compareTo(y.order);
    });
    final k = free.length;
    final bandMid = block == null ? center.dy : center.dy - block.height / 2 + kPortHeadH / 2;
    final bandH = block == null ? kSchematicNodeH : kPortHeadH + 8;
    final spacing = k <= 1 ? 0.0 : math.min(16.0, (bandH - 14) / (k - 1));
    for (var i = 0; i < k; i++) {
      place(free[i], Offset(edgeX, bandMid + (i - (k - 1) / 2) * spacing));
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
      final p0 = Offset(a.dx, a.dy + (down ? halfH(c.fromNodeId) : -halfH(c.fromNodeId)));
      final p1 = Offset(b.dx, b.dy + (down ? -halfH(c.toNodeId) : halfH(c.toNodeId)));
      out.segments.add(WireSegment(p0, p1));
      out.branches.add([p0, p1]);
      out.arrows.add((p1, Offset(0, down ? 1 : -1)));
      continue;
    }
    final x = t.laneX;
    final src = t.srcPort!;
    out.segments.add(WireSegment(src, Offset(x, src.dy)));
    if (t.hi - t.lo >= 0.5) {
      out.segments.add(WireSegment(Offset(x, t.lo), Offset(x, t.hi)));
    }
    for (final c in out.conns) {
      final p = t.tgtPorts[c]!;
      out.segments.add(WireSegment(Offset(x, p.dy), p));
      out.branches.add([src, Offset(x, src.dy), Offset(x, p.dy), p]);
      out.arrows.add((p, Offset(p.dx > x ? 1 : -1, 0)));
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

  return SchematicRoutes([for (final t in order) t.out], crossings,
      blocks: blocks, terminations: _terminations(order, connections, byId, blocks));
}

/// The two ends of every CAN line between devices: the source, and the
/// target farthest along the line (a device in between is a stub off it and
/// gets none). A line on a vehicle bus — from a bus card, or on a bus the
/// vehicle connector carries (the Raptor's output on PT CAN) — is already
/// terminated inside the vehicle.
List<Termination> _terminations(List<_Build> order, List<SchematicConnection> connections,
    Map<String, SchematicNode> byId, Map<String, PortBlock> blocks) {
  bool fedBySomething(String id) => connections.any((d) => d.toNodeId == id);
  final vehicleBuses = {
    for (final c in connections)
      if (c.busIndex != null &&
          byId[c.fromNodeId]?.nodeType == InstrumentCategory.connector &&
          !fedBySomething(c.fromNodeId))
        c.busIndex!,
  };
  const can = {BusProtocol.can2A, BusProtocol.can2B, BusProtocol.canFD};
  final out = <Termination>[];
  void add(String nodeId, String? channel, String network, {required bool rightEdge, required bool vertical}) {
    final row = vertical ? null : blocks[nodeId]?.row(channel?.trim(), rightEdge: rightEdge);
    final t = Termination(nodeId, row?.channel, network);
    if (!out.any((o) => o.nodeId == t.nodeId && o.channel == t.channel)) out.add(t);
  }

  for (final t in order) {
    final first = t.out.conns.first;
    if (!can.contains(first.protocol) || isPowerWire(first, byId)) continue;
    if (byId[t.out.sourceId]?.nodeType == InstrumentCategory.connector) continue;
    if (first.busIndex != null && vehicleBuses.contains(first.busIndex)) continue;
    final network = first.label.trim().isEmpty ? '${byId[t.out.sourceId]?.label ?? t.out.sourceId} line' : first.label.trim();
    final vertical = t.kind == _Kind.vertical;
    var far = t.out.conns.first;
    if (!vertical) {
      final y0 = t.srcPort!.dy;
      for (final c in t.out.conns) {
        if ((t.tgtPorts[c]!.dy - y0).abs() >= (t.tgtPorts[far]!.dy - y0).abs()) far = c;
      }
    }
    add(t.out.sourceId, first.fromPort, network, rightEdge: t.srcRight, vertical: vertical);
    add(far.toNodeId, far.toPort, network, rightEdge: !t.tgtLeft, vertical: vertical);
  }
  return out;
}

/// Where the "before flashing" notes sit on the canvas: the foot of the two
/// left columns, which the wiring leaves empty.
Rect schematicNotesRect(double w, double h) {
  const topPad = 46.0, botPad = 18.0;
  final usableH = (h - topPad - botPad).clamp(80.0, h);
  final colW = w / schematicColumnCount;
  return Rect.fromLTRB(14, topPad + usableH * 0.62, colW * 2 - 14, h - 14);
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
///
/// With [connections], a plain card with one wire to another column, ending
/// on a [PortBlock] row, is moved level with that row so the wire is
/// straight (the Display with the Raptor's CAN 3, the VBOX with the GL2000's
/// CAN 4); a card wired only to it in its own column (the VBOX's supply)
/// moves with it.
Map<String, Offset> layoutSchematic(List<SchematicNode> nodes, double w, double h,
    {Map<String, double> rows = const {}, List<SchematicConnection> connections = const []}) {
  final centers = _placeCards(nodes, w, h, rows);
  if (connections.isEmpty) return centers;
  final columnOf = {for (final n in nodes) n.id: schematicColumn(n)};
  final blocks = schematicPortBlocks(nodes, connections, columnOf);
  final moves = <String, double>{};
  for (final n in nodes) {
    if (blocks.containsKey(n.id) || centers[n.id] == null) continue;
    final across = connections
        .where((c) =>
            (c.fromNodeId == n.id || c.toNodeId == n.id) &&
            columnOf[c.fromNodeId] != columnOf[c.toNodeId])
        .toList();
    if (across.length != 1) continue;
    final c = across.single;
    final outgoing = c.fromNodeId == n.id;
    final otherId = outgoing ? c.toNodeId : c.fromNodeId;
    final other = centers[otherId];
    if (other == null) continue;
    final otherOnRight = columnOf[otherId]! > columnOf[n.id]!;
    final row = blocks[otherId]?.row((outgoing ? c.toPort : c.fromPort)?.trim(), rightEdge: !otherOnRight);
    if (row != null) moves[n.id] = other.dy + row.dy - centers[n.id]!.dy;
  }
  moves.forEach((id, d) {
    centers[id] = centers[id]!.translate(0, d);
    for (final m in nodes) {
      if (m.id == id || moves.containsKey(m.id) || columnOf[m.id] != columnOf[id]) continue;
      final mine = connections.where((c) => c.fromNodeId == m.id || c.toNodeId == m.id);
      if (mine.isNotEmpty && mine.every((c) => c.fromNodeId == id || c.toNodeId == id)) {
        centers[m.id] = centers[m.id]!.translate(0, d);
      }
    }
  });
  return centers;
}

Map<String, Offset> _placeCards(
    List<SchematicNode> nodes, double w, double h, Map<String, double> rows) {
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
