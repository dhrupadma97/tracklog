import 'package:intl/intl.dart';

/// How a NATRAX service is measured when it is logged.
enum NatraxServiceInput {
  /// A count: tests, coupons, units, hours.
  perQty,

  /// A hire from one day to another, billed per day.
  perDay,

  /// Units of energy at the EV charger.
  evCharger,

  /// Tons from one day to another, billed per ton per day.
  deadWeight,
}

/// One line of the NATRAX service rate card.
class NatraxService {
  final String code;
  final String name;
  final String unit;
  final double rate;
  final NatraxServiceInput input;
  const NatraxService(this.code, this.name, this.unit, this.rate, this.input);
}

/// The NATRAX service rate card, S01–S16.
///
/// The same names, units and rates as Manual Entry → Other Services
/// (`_natraxServices` in manual_entry_screen.dart), which they are tested
/// against (test/field_submission_test.dart). A line saved from the field
/// app must be indistinguishable from one typed in Manual Entry, because
/// reconciliation matches on the name and the database multiplies
/// quantity × rate.
const List<NatraxService> kNatraxServices = [
  NatraxService('S01', 'Weigh Bridge', 'Per Test', 1100, NatraxServiceInput.perQty),
  NatraxService('S02', 'Weighing Pads', 'Per Test', 600, NatraxServiceInput.perQty),
  NatraxService('S03', 'Small Workshop 2-9', 'Per Day', 9000, NatraxServiceInput.perDay),
  NatraxService('S04', 'FAT.3 Workshop', 'Per Day', 6000, NatraxServiceInput.perDay),
  NatraxService('S05', 'Dust Tunnel Test DTT-001', 'Per Test', 26000, NatraxServiceInput.perQty),
  NatraxService('S06', 'Big Conference Hall', 'Per Day', 11000, NatraxServiceInput.perDay),
  NatraxService('S07', 'Unskilled Labour', 'Per Day', 1100, NatraxServiceInput.perDay),
  NatraxService('S08', 'Refreshment / Lunch', 'Per Nos', 125, NatraxServiceInput.perQty),
  NatraxService('S09', 'Electricity Charges', 'Per Unit', 15, NatraxServiceInput.perQty),
  NatraxService('S10', 'Universal EV Charger', 'Per kWh', 25, NatraxServiceInput.evCharger),
  NatraxService('S11', 'Dead Weight', 'Per Ton/Day', 200, NatraxServiceInput.deadWeight),
  NatraxService('S12', 'JCB Hiring', 'Per Hour', 1200, NatraxServiceInput.perQty),
  NatraxService('S13', 'Sand Bags 20/50kg', 'Per Nos/Day', 150, NatraxServiceInput.perDay),
  NatraxService('S14', 'Vbox Battery Hiring', 'Per Day', 1000, NatraxServiceInput.perDay),
  NatraxService('S15', 'Vbox 3i Hiring', 'Per Day', 27000, NatraxServiceInput.perDay),
  NatraxService('S16', 'Bisleri Water 20L', 'Per Unit', 67.80, NatraxServiceInput.perQty),
];

NatraxService? natraxServiceByCode(String code) {
  for (final s in kNatraxServices) {
    if (s.code == code) return s;
  }
  return null;
}

/// The `quantity` and `notes` Manual Entry saves for one service line.
///
/// `total_cost` is generated in the database as quantity × rate, so
/// [quantity] must be the full billable quantity: days for a day hire,
/// bag-days for sand bags (S13, as NATRAX bill them: INV/26-27/205),
/// ton-days for dead weight. [count] is the number logged (tests, units,
/// bags); [from]/[to] the first and last day of a hire, both included.
({double quantity, String notes}) natraxServiceLine(
  NatraxService s, {
  double count = 0,
  DateTime? from,
  DateTime? to,
  double kwh = 0,
  double tons = 0,
  int bags = 0,
}) {
  int days() => to!.difference(from!).inDays + 1;
  switch (s.input) {
    case NatraxServiceInput.perQty:
      return (quantity: count, notes: '');
    case NatraxServiceInput.perDay:
      final d = days();
      final span = '${DateFormat('dd MMM').format(from!)} – '
          '${DateFormat('dd MMM yyyy').format(to!)}';
      if (s.code == 'S13') {
        final perDay = count <= 0 ? 1 : count.round();
        return (quantity: (perDay * d).toDouble(), notes: '$perDay bags/day · $span');
      }
      return (quantity: d.toDouble(), notes: span);
    case NatraxServiceInput.evCharger:
      return (
        quantity: kwh,
        notes: '${kwh.toStringAsFixed(1)} kWh × ₹${s.rate.toStringAsFixed(0)}/unit',
      );
    case NatraxServiceInput.deadWeight:
      final d = days();
      return (
        quantity: tons * d,
        notes: '${tons.toStringAsFixed(1)} tons × $d days${bags > 0 ? ' · $bags bags' : ''}',
      );
  }
}
