import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/monthly_invoices_screen/analyser_figures.dart';
import 'package:tracklog/services/natrax_invoice_parser.dart';
import 'package:tracklog/services/natrax_rate_card.dart';

// ── The rules as they stood in monthly_invoices_screen.dart before 9 Dec 2026,
// copied verbatim (only the session type swapped for a record), so the new
// shared function can be held against both copies it replaces.

typedef _Run = ({String day, String code, int minutes});

/// `_buildTrackTableCard`, lines 1797–1855: month billable per code.
Map<String, double> _legacyTrackTable(List<_Run> sessions) {
  const twoHourTracks = {'T1', 'T2', 'T3W', 'T3D', 'T12'};
  String groupOf(String code) {
    final c = code.toUpperCase();
    return (c == 'T3W' || c == 'T3D') ? 'T3' : c;
  }

  final perTrackDay = <String, int>{};
  final perGroupDayCeil = <String, double>{};
  for (final s in sessions) {
    final code = s.code.toUpperCase();
    if (code == 'MISC' || code.isEmpty) continue;
    final day = s.day;
    perTrackDay['$day|$code'] = (perTrackDay['$day|$code'] ?? 0) + s.minutes;
  }
  double ceilHrs(int m) => m <= 0 ? 0 : (m / 60.0).ceilToDouble();
  for (final e in perTrackDay.entries) {
    final p = e.key.split('|');
    final gk = '${p[0]}|${groupOf(p[1])}';
    perGroupDayCeil[gk] = (perGroupDayCeil[gk] ?? 0) + ceilHrs(e.value);
  }
  final billable = <String, double>{};
  final shortfallDone = <String>{};
  final dayKeys = perTrackDay.keys.toList()
    ..sort((a, b) {
      final da = a.split('|')[0], db = b.split('|')[0];
      return da == db
          ? perTrackDay[b]!.compareTo(perTrackDay[a]!)
          : da.compareTo(db);
    });
  for (final key in dayKeys) {
    final p = key.split('|');
    final code = p[1];
    final gk = '${p[0]}|${groupOf(code)}';
    var h = ceilHrs(perTrackDay[key]!);
    if (!shortfallDone.contains(gk)) {
      final floor = twoHourTracks.contains(code) ? 2.0 : 1.0;
      final short = floor - (perGroupDayCeil[gk] ?? 0);
      if (short > 0) {
        h += short;
        shortfallDone.add(gk);
      }
    }
    billable[code] = (billable[code] ?? 0) + h;
  }
  return billable;
}

/// `_buildDateTableCard`, lines 1464–1531: one day's billable per code.
Map<String, double> _legacyDay(Map<String, int> tracks) {
  const twoHourTracks = {'T1', 'T2', 'T3W', 'T3D', 'T12'};
  String groupOf(String c) => (c == 'T3W' || c == 'T3D') ? 'T3' : c;
  double ceilHrs(int m) => m <= 0 ? 0 : (m / 60.0).ceilToDouble();
  final bill = <String, double>{
    for (final e in tracks.entries) e.key: ceilHrs(e.value),
  };
  final longestInGroup = <String, String>{};
  final floorByGroup = <String, double>{};
  tracks.forEach((code, m) {
    final g = groupOf(code);
    final cur = longestInGroup[g];
    if (cur == null || m > tracks[cur]!) longestInGroup[g] = code;
    final f = twoHourTracks.contains(code) ? 2.0 : 1.0;
    if (f > (floorByGroup[g] ?? 0)) floorByGroup[g] = f;
  });
  floorByGroup.forEach((g, floor) {
    final covered = tracks.keys
        .where((c) => groupOf(c) == g)
        .fold<double>(0, (s, c) => s + bill[c]!);
    if (floor > covered) {
      final c = longestInGroup[g]!;
      bill[c] = bill[c]! + (floor - covered);
    }
  });
  return bill;
}

const _standard = [
  'T1', 'T2', 'T3W', 'T3D', 'T4', 'T5', 'T6', 'T7', 'T8', 'T9', 'T10', //
  'T11', 'T12', 'T13', 'T16', 'CO-INT', 'MISC',
];
const _exclusive = ['T1X', 'T2X', 'T3X', 'T7X', 'T8X'];

/// A month of runs, in logging order, from a fixed seed.
List<_Run> _month(int seed, {required int minMinutes, bool exclusive = false}) {
  final rnd = math.Random(seed);
  final codes = [..._standard, if (exclusive) ..._exclusive];
  final out = <_Run>[];
  for (var d = 1; d <= 28; d++) {
    if (rnd.nextInt(3) == 0) continue;
    final day = '2026-09-${d.toString().padLeft(2, '0')}';
    final n = 1 + rnd.nextInt(6);
    for (var i = 0; i < n; i++) {
      // Braking surfaces are common, so they share days often.
      final code = rnd.nextInt(3) == 0
          ? (rnd.nextBool() ? 'T3W' : 'T3D')
          : codes[rnd.nextInt(codes.length)];
      out.add((
        day: day,
        code: code,
        minutes: minMinutes + rnd.nextInt(181),
      ));
    }
  }
  return out;
}

List<TrackRun> _asRuns(List<_Run> m) => [
      for (final r in m)
        TrackRun(
            date: DateTime.parse(r.day), code: r.code, minutes: r.minutes, cost: 0),
    ];

Map<String, Map<String, int>> _byDay(List<_Run> m) {
  final out = <String, Map<String, int>>{};
  for (final r in m) {
    final c = r.code.toUpperCase();
    if (c == 'MISC' || c.isEmpty) continue;
    final d = out.putIfAbsent(r.day, () => {});
    d[c] = (d[c] ?? 0) + r.minutes;
  }
  return out;
}

void main() {
  group('billable hours: the shared function changes no figure', () {
    test('matches both old copies on 200 random months', () {
      for (var seed = 0; seed < 200; seed++) {
        final month = _month(seed, minMinutes: 1, exclusive: true);
        // BY TRACK: month totals per code.
        final table = TrackTable.of(_asRuns(month));
        final legacy = _legacyTrackTable(month);
        expect({for (final r in table.rows) r.code: r.billable}, legacy,
            reason: 'seed $seed, by track');
        // BY DATE: every day, every code.
        final days = DayTable.of(_asRuns(month));
        for (final d in days.days) {
          expect(d.billable, _legacyDay(_byDay(month)[d.key]!),
              reason: 'seed $seed, ${d.key}');
        }
      }
    });

    test('zero-minute runs: day totals still match', () {
      for (var seed = 0; seed < 200; seed++) {
        final month = _month(seed, minMinutes: 0, exclusive: true);
        final table = TrackTable.of(_asRuns(month));
        final legacy = _legacyTrackTable(month);
        expect(table.billable, legacy.values.fold<double>(0, (a, b) => a + b),
            reason: 'seed $seed');
        for (final e in _byDay(month).entries) {
          expect(billableHoursForDay(e.value), _legacyDay(e.value),
              reason: 'seed $seed, ${e.key}');
        }
      }
    });

    test('8 Sep 2026: T3W 125 + 45 + 100 min bills 5 h', () {
      expect(billableHoursForDay({'T3W': 270}), {'T3W': 5.0});
    });

    test('April dry days ride on wet: no second minimum', () {
      // 7 Apr 2026: wet ran, dry 49 min — dry bills its own hour only.
      expect(billableHoursForDay({'T3W': 130, 'T3D': 49}),
          {'T3W': 3.0, 'T3D': 1.0});
      // Dry alone still carries the two hours.
      expect(billableHoursForDay({'T3D': 49}), {'T3D': 2.0});
    });
  });

  group('TrackCostRules / NatraxRateCard instead of the screen\'s own floor', () {
    test('agree on every day of 200 months without exclusive codes', () {
      for (var seed = 0; seed < 200; seed++) {
        for (final day in _byDay(_month(seed, minMinutes: 0)).values) {
          expect(NatraxRateCard.billableForDay(day), billableHoursForDay(day));
        }
      }
    });

    test('agree on exclusive codes whenever time is logged', () {
      for (final c in _exclusive) {
        for (final m in [1, 30, 60, 61, 125]) {
          expect(NatraxRateCard.billableForDay({c: m}),
              billableHoursForDay({c: m}),
              reason: '$c $m min');
        }
      }
    });

    test('DIFFER on an exclusive code logged at 0 minutes — so not switched',
        () {
      for (final c in _exclusive) {
        expect(billableHoursForDay({c: 0}), {c: 1.0}, reason: 'screen, $c');
        expect(NatraxRateCard.billableForDay({c: 0}), {c: 0.0},
            reason: 'shared, $c');
      }
    });
  });

  group('track and day tables', () {
    final runs = [
      TrackRun(date: DateTime(2026, 9, 21, 9), code: 't1', minutes: 54, cost: 50000),
      TrackRun(date: DateTime(2026, 9, 21, 11), code: 'T3W', minutes: 125, cost: 63000),
      TrackRun(date: DateTime(2026, 9, 21, 14), code: 'T3W', minutes: 45, cost: 0),
      TrackRun(
          date: DateTime(2026, 9, 21, 16),
          code: 'MISC',
          minutes: 0,
          cost: 0,
          evUnits: 40,
          evCost: 600),
      TrackRun(date: DateTime(2026, 9, 22, 9), code: 'T3D', minutes: 30, cost: 38000,
          hasComment: true),
    ];

    test('by track: MISC left out, highest cost first, hours and billable', () {
      final t = TrackTable.of(runs);
      expect(t.rows.map((r) => r.code), ['T3W', 'T1', 'T3D']);
      final t3w = t.rows.first;
      expect(t3w.runs, 2);
      expect(t3w.hours, closeTo(170 / 60, 1e-9));
      expect(t3w.billable, 3);
      expect(t.rows[1].billable, 2); // 54 min on T1 bills the 2 h minimum
      expect(t.billable, 7);
      expect(t.cost, 151000);
      expect(t.byHours.first.code, 'T3W');
      // 170 of 54 + 170 + 30 minutes.
      expect(t.shareOf(t3w), closeTo(170 / 254 * 100, 1e-9));
    });

    test('by date: EV gathered from the MISC container, comments kept', () {
      final d = DayTable.of(runs);
      expect(d.days.map((x) => x.key), ['2026-09-21', '2026-09-22']);
      expect(d.days.first.evUnits, 40);
      expect(d.days.first.totalRuns, 3);
      expect(d.days.first.codesByMinutes, ['T3W', 'T1']);
      expect(d.days.last.hasComment, isTrue);
      expect(d.hasEv, isTrue);
      expect(d.trackDays, 2);
      expect(d.billable, 7);
    });
  });

  group('checking the month against the invoice', () {
    const lines = [
      ChargeLine('track:Mahindra ICE PoC:T3W', 400000, ChargeKind.track),
      ChargeLine('track:Mahindra ICE PoC:T1', 150000, ChargeKind.track),
      ChargeLine('service:EV charger', 2000, ChargeKind.service),
      ChargeLine('workshop', 100000, ChargeKind.workshopAccrued),
      ChargeLine('manpower', 36000, ChargeKind.manpower),
    ];

    test('nothing checked: no NATRAX figure is claimed', () {
      final c = InvoiceCheck.of(lines, (_) => null);
      expect(c.anyChecked, isFalse);
      expect(c.invoiced, 0);
      expect(c.oursUnchecked, 688000);
      final tiles = accountTiles(ourTotal: 688000, adjustment: 0, check: c);
      expect(tiles[1].value, '—');
      expect(tiles[1].caption, 'no line checked yet');
      expect(tiles[2].value, '—');
    });

    test('unchecked lines stay ours; workshop is not in the difference', () {
      final saved = {
        'track:Mahindra ICE PoC:T3W': 399000.0,
        'workshop': 55000.0,
      };
      final c = InvoiceCheck.of(lines, (k) => saved[k]);
      expect(c.checked, 2);
      expect(c.lines, 5);
      expect(c.invoiced, 454000); // NATRAX's figures only
      expect(c.oursUnchecked, 188000); // T1 + EV + manpower, still ours
      expect(c.difference, 1000); // T3W only — workshop left out
      expect(c.workshopAccrued, 100000);
      expect(c.workshopInvoiced, 55000);
      expect(c.workshopAbove, 45000);
      // Before 9 Dec 2026 the panel said "Invoiced by NATRAX ₹6,42,000" —
      // ₹1,88,000 of it our own figures — and "Difference +₹46,000", of
      // which ₹45,000 was the workshop accrual.
      expect(c.blendedTotal, 642000);
      expect(c.difference + c.workshopAbove, 46000);

      final tiles = accountTiles(ourTotal: 688000, adjustment: 0, check: c);
      expect(tiles[1].value, '₹4,54,000');
      expect(tiles[1].caption, '2 of 5 lines checked');
      expect(tiles[2].value, '+₹1,000');
      expect(tiles[2].caption, contains('workshop left out (worst case)'));
    });

    test('All Months adds the months up', () {
      final a = InvoiceCheck.of(lines, (k) => k == 'manpower' ? 36000 : null);
      final b = InvoiceCheck.of(lines, (k) => k == 'workshop' ? 90000 : null);
      final s = InvoiceCheck.sum([a, b]);
      expect(s.lines, 10);
      expect(s.checked, 2);
      expect(s.invoiced, 126000);
      expect(s.difference, 0);
      expect(s.workshopAbove, 10000);
    });
  });

  group('KPI tiles', () {
    test('workshop is labelled accrued, worst case', () {
      final t = vehicleTiles(
        hours: 12.42,
        billableHours: 16,
        sessions: 23,
        trackDays: 9,
        manDays: 18,
        workshopAccruedDays: 11,
        workshopPinnedDays: 0,
      );
      expect(t.map((x) => x.label),
          ['HOURS', 'SESSIONS', 'MAN-DAYS', 'WORKSHOP DAYS']);
      expect(t[0].value, '12.4 h');
      expect(t[0].second, '16 h billable');
      expect(t[1].caption, 'on 9 track days');
      expect(t[3].value, '11');
      expect(t[3].caption, 'accrued · worst case');
      // CountUp ends on exactly the text the tile shows.
      for (final x in t) {
        if (x.number != null) expect(x.format!(x.number!), x.value);
      }
    });

    test('a pinned month says its workshop came off the invoice', () {
      final t = vehicleTiles(
        hours: 0,
        billableHours: 0,
        sessions: 0,
        trackDays: 0,
        manDays: null,
        workshopAccruedDays: 0,
        workshopPinnedDays: 30,
      );
      expect(t[2].value, '—');
      expect(t[3].caption, 'from the invoice');
    });

    test('our total names an adjustment', () {
      final t = accountTiles(
          ourTotal: 772350, adjustment: -1250, check: InvoiceCheck.none);
      expect(t[0].value, '₹7,72,350');
      expect(t[0].caption, 'incl. -₹1,250 adjustment');
    });

    test('dollars always carry their rate', () {
      expect(usdText(772350), '\$9,305 USD at ₹83 = \$1');
    });
  });

  group('filling the NATRAX column from a stored invoice', () {
    const tracks = [
      OurTrackLine('Mahindra ICE PoC', 'T3W', 400000),
      OurTrackLine('Tata Harrier EV PoC', 'T3W', 63000),
      OurTrackLine('Mahindra ICE PoC', 'T1', 150000),
      OurTrackLine('Mahindra ICE PoC', 'T16', 9000),
    ];
    const services = [OurServiceLine('EV Charger (per unit)', 2000)];
    const invoice = [
      ParsedInvoiceLine(description: 'High Speed Track Testing', amount: 125000),
      ParsedInvoiceLine(
          description: 'Braking Track Testing - WET', amount: 441000),
      ParsedInvoiceLine(description: 'General Road Track Testing', amount: 9000),
      ParsedInvoiceLine(
          description: 'General Road Track Testing (2nd period)', amount: 9000),
      ParsedInvoiceLine(description: 'EV Charging', amount: 1950),
      ParsedInvoiceLine(description: 'Workshop Rental', amount: 55000),
      ParsedInvoiceLine(description: 'Round off', amount: 0.4),
    ];

    List<InvoiceMatch> match({double shop = 100000}) => matchInvoiceLines(
          invoice,
          tracks: tracks,
          services: services,
          workshopAccrued: shop,
          workshopPinned: 0,
        );

    test('matches lines; a shared track is left for the user', () {
      final m = match();
      expect(m[0].saveKey, 'track:Mahindra ICE PoC:T1');
      expect(m[1].saveKey, isNull);
      expect(m[1].note, 'split across 2 programmes — enter per line');
      expect(m[4].saveKey, 'service:EV Charger (per unit)');
      expect(m[5].saveKey, 'workshop');
      expect(m[6].note, 'not recognised');
    });

    test('a fill is a proposal: amounts summed per line, skips named', () {
      final shown = {
        'track:Mahindra ICE PoC:T1',
        'track:Mahindra ICE PoC:T3W',
        'track:Tata Harrier EV PoC:T3W',
        'track:Mahindra ICE PoC:T16',
        'service:EV Charger (per unit)',
        'workshop',
      };
      final f = InvoiceFill.from(match(),
          invoiceNumber: 'INV/26-27/802', shown: shown);
      expect(f.amounts, {
        'track:Mahindra ICE PoC:T1': 125000,
        'track:Mahindra ICE PoC:T16': 18000, // two lines, one of ours
        'service:EV Charger (per unit)': 1950,
        'workshop': 55000,
      });
      expect(f.notes['track:Mahindra ICE PoC:T16'],
          'From INV/26-27/802: General Road Track Testing + '
          'General Road Track Testing (2nd period)');
      expect(f.skipped.map((s) => s.line.description),
          ['Braking Track Testing - WET', 'Round off']);
    });

    test('a line the panel does not show is skipped, not filled unseen', () {
      final f = InvoiceFill.from(match(shop: 0),
          invoiceNumber: 'INV/1', shown: {'track:Mahindra ICE PoC:T1'});
      expect(f.amounts.keys, ['track:Mahindra ICE PoC:T1']);
      expect(f.skipped.firstWhere((s) => s.line.description == 'Workshop Rental').note,
          'nothing of ours this month');
    });
  });
}
