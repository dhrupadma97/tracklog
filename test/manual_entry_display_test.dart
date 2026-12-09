import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/manual_entry_screen/manual_entry_display.dart';
import 'package:tracklog/services/natrax_rate_card.dart';
import 'package:tracklog/services/project_manager.dart';
import 'package:tracklog/services/track_cost_rules.dart';

/// What Manual Entry shows about money and billed hours. The cost itself is
/// TrackCostRules (test/track_cost_rules_test.dart); these pin the words and
/// figures on screen to it.

Map<String, dynamic> _t(String code) =>
    NatraxRateCard.tracks.firstWhere((t) => t['code'] == code);

const _coastt = {'code': 'CO-INT', 'name': 'International Circuit', 'rate': 0.0, 'minHrs': 1.0};

/// The same-day loop exactly as it stood in manual_entry_screen.dart before
/// it moved to sameDayTotals, applied to what its query returned (rows whose
/// track_code is in the group). The reference for "nothing changed".
({int mins, double cost, double sibCeil}) _oldLoop(
    List<Map<String, dynamic>> rows, String trackCode, String project, String venueDb) {
  final group = TrackCostRules.groupFor(trackCode);
  final list = rows.where((r) => group.contains(r['track_code'])).toList();
  int totalMins = 0;
  double totalCost = 0.0;
  final siblingMins = <String, int>{};
  for (final r in list) {
    if (!ProjectManager.sessionBelongsTo(r['project_name'] as String?, project)) continue;
    final venue = (r['venue'] as String? ?? '').trim();
    if (venue.isNotEmpty && venue != venueDb) continue;
    final code = (r['track_code'] as String? ?? '').trim();
    final mins = (r['duration_minutes'] as int? ?? 0);
    if (code == trackCode) {
      totalMins += mins;
      totalCost += (r['total_cost'] as num? ?? 0).toDouble();
    } else {
      siblingMins[code] = (siblingMins[code] ?? 0) + mins;
    }
  }
  final sib = siblingMins.values.fold<double>(0.0, (s, m) => s + TrackCostRules.ceilHours(m));
  return (mins: totalMins, cost: totalCost, sibCeil: sib);
}

void main() {
  group('money on screen', () {
    test('Indian grouping, paise only when there are some', () {
      expect(inrMoney(21000), '₹21,000');
      expect(inrMoney(105000), '₹1,05,000');
      expect(inrMoney(180000), '₹1,80,000');
      expect(inrMoney(0), '₹0');
      // Bisleri, S16: ₹67.80 on the invoice, not ₹68.
      expect(inrMoney(67.80), '₹67.80');
      expect(inrMoney(7 * 67.80), '₹474.60');
      expect(inrMoney(105474.6), '₹1,05,474.60');
    });

    test('the cost box reads back exactly what it used to hold', () {
      // Save parses the box with the commas stripped. For every price a
      // session can carry, the grouped text must give the same number the
      // old toStringAsFixed(0) text gave.
      final rnd = math.Random(7);
      for (final t in NatraxRateCard.tracks) {
        final rate = (t['rate'] as num).toDouble();
        for (var i = 0; i < 300; i++) {
          final mins = 1 + rnd.nextInt(TrackCostRules.minutesInDay);
          final same = rnd.nextInt(400);
          final cost = t['blockHrs'] != null
              ? TrackCostRules.exclusiveCost(
                  totalMinutes: same + mins, blockPrice: rate, blockHours: (t['blockHrs'] as num).toDouble())
              : TrackCostRules.marginalCost(
                  entryMinutes: mins,
                  sameDayMinutes: same,
                  sameDayCost: TrackCostRules.dayCost(
                      totalMinutes: same, rate: rate, minHours: (t['minHrs'] as num).toDouble()),
                  rate: rate,
                  minHours: (t['minHrs'] as num).toDouble());
          final before = double.parse(cost.toStringAsFixed(0));
          final after = double.parse(groupedRupees(cost).replaceAll(',', ''));
          expect(after, before, reason: '${t['code']} $mins min');
        }
      }
      expect(groupedRupees(42000), '42,000');
      expect(groupedRupees(105000), '1,05,000');
      expect(groupedRupees(0), '0');
    });
  });

  group('track tiles', () {
    test('rate and minimum, and a block price never shown as hourly', () {
      expect(trackTileRate(_t('T3W')), '₹21,000/h · min 2 h');
      expect(trackTileRate(_t('T3D')), '₹19,000/h · min 2 h');
      expect(trackTileRate(_t('T7')), '₹15,000/h · min 1 h');
      expect(trackTileRate(_t('T8')), '₹10,500/h · min 1 h');
      // rate on an exclusive row is the price of a 2-hour block (quotation
      // NATRAX/Q/BIP/26-27/018): it used to read "₹180000/hr".
      expect(trackTileRate(_t('T1X')), '₹1,80,000 per 2 h block');
      expect(trackTileRate(_t('T8X')), '₹48,000 per 2 h block');
      expect(trackTileRate(_coastt, ratesPending: true), 'Rate not recorded · min 1 h');
    });

    test('summary rate line', () {
      expect(rateText(_t('T3W')), '₹21,000/h');
      expect(rateText(_t('T2X')), '₹1,20,000 per 2 h block');
      expect(rateText(_coastt, ratesPending: true), '— not recorded');
    });

    test('grouped by what the rate card says', () {
      List<String> codes(TrackBilling b) => [
            for (final t in NatraxRateCard.tracks)
              if (billingOf(t) == b) t['code'] as String
          ];
      expect(codes(TrackBilling.minimum), ['T3W', 'T3D', 'T1', 'T2', 'T12']);
      expect(codes(TrackBilling.block), ['T1X', 'T2X', 'T3X', 'T7X', 'T8X']);
      expect(codes(TrackBilling.hourly),
          ['T7', 'T16', 'T8', 'T9', 'T10', 'T11', 'T13', 'T4', 'T5', 'T6']);
      expect(billingOf(_coastt), TrackBilling.hourly);
    });

    test('recent tracks: newest first, once each, only this venue, no MISC', () {
      final entries = [
        {'track_code': 'T3W'},
        {'track_code': 'MISC'},
        {'track_code': 'T3W'},
        {'track_code': 'CO-INT'},
        {'track_code': 'T7'},
        {'track_code': 'T3D'},
        {'track_code': 'T11'},
        {'track_code': 'T8'},
      ];
      final natrax = NatraxRateCard.tracks.map((t) => t['code'] as String);
      expect(recentTrackCodes(entries, natrax), ['T3W', 'T7', 'T3D', 'T11']);
      expect(recentTrackCodes(entries, natrax, max: 2), ['T3W', 'T7']);
      expect(recentTrackCodes(entries, ['CO-INT', 'CO-NAT']), ['CO-INT']);
      expect(recentTrackCodes(const [], natrax), isEmpty);
    });
  });

  group('billed-hours note (bug: it ignored the minimum and the wet/dry pair)', () {
    test('45 min on T3W says the two hours it is charged', () {
      expect(billedNote(code: 'T3W', dayMinutes: 45, minHours: 2),
          'Day total 0h 45m → billed 2 h (2-hour minimum on T3W)');
    });

    test('60 min on T3W gets a note too (it had none)', () {
      expect(billedNote(code: 'T3W', dayMinutes: 60, minHours: 2),
          'Day total 1h 0m → billed 2 h (2-hour minimum on T3W)');
    });

    test('no note when the day bills exactly the time logged', () {
      expect(billedNote(code: 'T3W', dayMinutes: 120, minHours: 2), isNull);
      expect(billedNote(code: 'T7', dayMinutes: 60, minHours: 1), isNull);
      expect(billedNote(code: 'T1X', dayMinutes: 120, minHours: 0, blockHours: 2), isNull);
      expect(billedNote(code: 'T3W', dayMinutes: 0, minHours: 2), isNull);
    });

    test('rounding up, said as whole hours', () {
      expect(billedNote(code: 'T3W', dayMinutes: 125, minHours: 2),
          'Day total 2h 5m → billed 3 h (NATRAX bill whole hours)');
      expect(billedNote(code: 'T7', dayMinutes: 30, minHours: 1),
          'Day total 0h 30m → billed 1 h (NATRAX bill whole hours)');
    });

    test('T3 Dry after Wet: one hour, as INV/26-27/205 bills it', () {
      // April 2026: 49 min of dry on a day wet had already run two hours.
      expect(
          billedNote(code: 'T3D', dayMinutes: 49, minHours: 2, siblingCeilHours: 2, siblingCode: 'T3W'),
          'Day total 0h 49m → billed 1 h (whole hours; T3W already covers the 2-hour minimum)');
      // Dry alone still bills two.
      expect(billedNote(code: 'T3D', dayMinutes: 49, minHours: 2, siblingCode: 'T3W'),
          'Day total 0h 49m → billed 2 h (2-hour minimum on T3D)');
    });

    test('exclusive: whole blocks', () {
      expect(billedNote(code: 'T1X', dayMinutes: 45, minHours: 0, blockHours: 2),
          'Day total 0h 45m → billed 2 h (exclusive is sold in 2-hour blocks)');
      expect(billedNote(code: 'T1X', dayMinutes: 150, minHours: 0, blockHours: 2),
          'Day total 2h 30m → billed 4 h (exclusive is sold in 2-hour blocks)');
    });

    test('the worked example of 8 Sep 2026 (billing rules)', () {
      expect(billedHours(dayMinutes: 125, minHours: 2), 3);
      expect(billedHours(dayMinutes: 170, minHours: 2), 3);
      expect(billedHours(dayMinutes: 270, minHours: 2), 5);
    });

    test('billed hours x rate is exactly the price, for every track', () {
      // The note and the cost box can never disagree: both come from the
      // same rule. Checked across the whole card, both surfaces' sharing,
      // and every minute count up to ten hours.
      for (final t in NatraxRateCard.tracks) {
        final rate = (t['rate'] as num).toDouble();
        final minH = (t['minHrs'] as num).toDouble();
        final block = (t['blockHrs'] as num?)?.toDouble();
        for (final sib in [0.0, 1.0, 2.0]) {
          for (var m = 1; m <= 600; m++) {
            final hours = billedHours(
                dayMinutes: m, minHours: minH, blockHours: block, siblingCeilHours: sib);
            final price = block != null
                ? TrackCostRules.exclusiveCost(totalMinutes: m, blockPrice: rate, blockHours: block)
                : TrackCostRules.marginalCost(
                    entryMinutes: m,
                    sameDayMinutes: 0,
                    sameDayCost: 0,
                    rate: rate,
                    minHours: minH,
                    siblingCeilHours: sib);
            final charged = block != null ? (hours / block) * rate : hours * rate;
            expect(charged, price, reason: '${t['code']} $m min, sibling $sib h');
            final note = billedNote(
                code: t['code'] as String,
                dayMinutes: m,
                minHours: minH,
                blockHours: block,
                siblingCeilHours: sib,
                siblingCode: sib > 0 ? 'X' : null);
            // Shown exactly when billed time differs from logged time.
            expect(note == null, hours * 60 == m, reason: '${t['code']} $m min');
            if (note != null) expect(note, contains('billed ${fmtHours(hours)} '));
          }
        }
      }
    });
  });

  group('already logged beside the duration', () {
    test('the example asked for', () {
      // 70 min on T3W already carries the 2-hour minimum, ₹42,000; a 60 min
      // entry takes the day to 130 min = 3 h, so it adds ₹21,000.
      final adds = TrackCostRules.marginalCost(
          entryMinutes: 60, sameDayMinutes: 70, sameDayCost: 42000, rate: 21000, minHours: 2);
      expect(adds, 21000);
      expect(
          alreadyLoggedLine(
              code: 'T3W',
              when: 'today',
              sameDayMinutes: 70,
              sameDayCost: 42000,
              entryMinutes: 60,
              entryCost: adds),
          'Already on T3W today for this programme: 1h 10m, ₹42,000 · this entry adds ₹21,000');
    });

    test('first entry of the day, another day, the sibling, no rate card', () {
      expect(
          alreadyLoggedLine(
              code: 'T3W', when: 'on 12 Nov', sameDayMinutes: 0, sameDayCost: 0,
              entryMinutes: 45, entryCost: 42000),
          'Nothing on T3W yet on 12 Nov for this programme · this entry adds ₹42,000');
      expect(
          alreadyLoggedLine(
              code: 'T3D', when: 'today', sameDayMinutes: 0, sameDayCost: 0,
              entryMinutes: 0, entryCost: 0, siblingCode: 'T3W', siblingMinutes: 125),
          'Nothing on T3D yet today for this programme · T3W has 2h 5m (one shared minimum)');
      expect(
          alreadyLoggedLine(
              code: 'CO-INT', when: 'today', sameDayMinutes: 30, sameDayCost: 0,
              entryMinutes: 30, entryCost: 0, ratesPending: true),
          'Already on CO-INT today for this programme: 0h 30m');
    });

    test('day word', () {
      final now = DateTime(2026, 12, 9, 15);
      expect(dayWord(DateTime(2026, 12, 9), now), 'today');
      expect(dayWord(DateTime(2026, 11, 12), now), 'on 12 Nov');
      expect(dayWord(DateTime(2025, 11, 12), now), 'on 12 Nov 2025');
    });
  });

  group('same-day totals', () {
    final rows = <Map<String, dynamic>>[
      {'id': 'a', 'track_code': 'T3W', 'duration_minutes': 70, 'total_cost': 42000, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
      {'id': 'b', 'track_code': 'T3W', 'duration_minutes': 30, 'total_cost': 0, 'project_name': 'Mahindra ICE PoC', 'venue': ''},
      // Another programme on the same track: its own minimum, not ours.
      {'id': 'c', 'track_code': 'T3W', 'duration_minutes': 200, 'total_cost': 84000, 'project_name': 'Tata Harrier EV PoC', 'venue': 'NATRAX'},
      // Another venue sharing nothing.
      {'id': 'd', 'track_code': 'T3W', 'duration_minutes': 50, 'total_cost': 0, 'project_name': 'Mahindra ICE PoC', 'venue': 'COASTT'},
      {'id': 'e', 'track_code': 'T3D', 'duration_minutes': 49, 'total_cost': 19000, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
      {'id': 'f', 'track_code': 'T3D', 'duration_minutes': 20, 'total_cost': 0, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
      // Not in the group at all.
      {'id': 'g', 'track_code': 'T7', 'duration_minutes': 30, 'total_cost': 15000, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
      // Empty programme = Mahindra EV PoC.
      {'id': 'h', 'track_code': 'T3W', 'duration_minutes': 15, 'total_cost': 42000, 'project_name': '', 'venue': 'NATRAX'},
      {'id': 'i', 'track_code': 'T3W', 'duration_minutes': 25, 'total_cost': 0, 'project_name': 'General', 'venue': 'NATRAX'},
    ];

    test('scoped to programme, venue and the shared minimum', () {
      final t = sameDayTotals(rows, trackCode: 'T3W', project: 'Mahindra ICE PoC', venueDb: 'NATRAX');
      expect(t.minutes, 100);
      expect(t.cost, 42000);
      expect(t.count, 2);
      expect(t.siblingMinutes, {'T3D': 69});
      expect(t.siblingCeilHours, 2);
      final ev = sameDayTotals(rows, trackCode: 'T3W', project: 'Mahindra EV PoC', venueDb: 'NATRAX');
      expect(ev.minutes, 40);
      expect(ev.count, 2);
    });

    test('gives exactly what the old inline loop gave', () {
      final rnd = math.Random(11);
      const codes = ['T3W', 'T3D', 'T7', 'T1', 'T1X'];
      const projects = ['Mahindra ICE PoC', 'Mahindra EV PoC', '', 'General', 'Tata Harrier EV PoC'];
      const venues = ['NATRAX', '', 'COASTT', ' NATRAX '];
      for (var round = 0; round < 400; round++) {
        final day = [
          for (var i = 0; i < rnd.nextInt(8); i++)
            {
              'track_code': codes[rnd.nextInt(codes.length)],
              'duration_minutes': rnd.nextInt(300),
              'total_cost': rnd.nextInt(10) * 1000,
              'project_name': projects[rnd.nextInt(projects.length)],
              'venue': venues[rnd.nextInt(venues.length)],
            }
        ];
        for (final code in codes) {
          for (final p in ['Mahindra ICE PoC', 'Mahindra EV PoC']) {
            final old = _oldLoop(day, code, p, 'NATRAX');
            final now = sameDayTotals(day, trackCode: code, project: p, venueDb: 'NATRAX');
            expect(now.minutes, old.mins);
            expect(now.cost, old.cost);
            expect(now.siblingCeilHours, old.sibCeil);
          }
        }
      }
    });
  });

  group('delete dialog: what is left that day', () {
    test('priced with the minimum, not as bare hours', () {
      final day = <Map<String, dynamic>>[
        {'id': 'a', 'track_code': 'T3W', 'duration_minutes': 60, 'total_cost': 42000, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
        {'id': 'b', 'track_code': 'T3W', 'duration_minutes': 30, 'total_cost': 0, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
        {'id': 'c', 'track_code': 'T3W', 'duration_minutes': 90, 'total_cost': 42000, 'project_name': 'Tata Harrier EV PoC', 'venue': 'NATRAX'},
        {'id': 'd', 'track_code': 'T7', 'duration_minutes': 30, 'total_cost': 15000, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
      ];
      // Removing the 30 min run leaves 60 min, which bills the 2-hour
      // minimum — already carried, so nothing to settle. The old text said
      // "bills 1 hr at ₹21,000" and asked for a re-entry.
      expect(
          deleteRemainderText(dayEntries: day, removed: day[1], track: _t('T3W'), venueDb: 'NATRAX'),
          '1 session left on T3W that day for Mahindra ICE PoC: 1h 0m, which bills 2 h at ₹42,000.');
      // Removing the first leaves a run carrying ₹0 for a 2-hour day.
      expect(
          deleteRemainderText(dayEntries: day, removed: day[0], track: _t('T3W'), venueDb: 'NATRAX'),
          '1 session left on T3W that day for Mahindra ICE PoC: 0h 30m, which bills 2 h at ₹42,000. '
          'They currently carry ₹0 between them, so re-enter them to settle the difference.');
      // Only entry of its programme on that track: nothing left.
      expect(deleteRemainderText(dayEntries: day, removed: day[2], track: _t('T3W'), venueDb: 'NATRAX'),
          isNull);
      expect(deleteRemainderText(dayEntries: day, removed: day[3], track: _t('T7'), venueDb: 'NATRAX'),
          isNull);
    });

    test('T3 Dry left after Wet keeps its one hour', () {
      final day = <Map<String, dynamic>>[
        {'id': 'w', 'track_code': 'T3W', 'duration_minutes': 120, 'total_cost': 42000, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
        {'id': 'd1', 'track_code': 'T3D', 'duration_minutes': 30, 'total_cost': 19000, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
        {'id': 'd2', 'track_code': 'T3D', 'duration_minutes': 19, 'total_cost': 0, 'project_name': 'Mahindra ICE PoC', 'venue': 'NATRAX'},
      ];
      expect(
          deleteRemainderText(dayEntries: day, removed: day[2], track: _t('T3D'), venueDb: 'NATRAX'),
          '1 session left on T3D that day for Mahindra ICE PoC: 0h 30m, which bills 1 h at ₹19,000.');
    });
  });
}
