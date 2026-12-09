import 'package:supabase_flutter/supabase_flutter.dart';

import 'dashboard_insights.dart';
import 'invoice_service.dart';
import 'muster_service.dart';
import 'project_catalog.dart';
import 'project_status_service.dart';
import 'spend_breakdown_service.dart';

/// What the NATRAX PO budget is built from.
typedef PoBudgetInputs = ({
  List<Map<String, dynamic>> pos,
  List<PoInvoice> invoices,
  List<ManpowerPosition> manpower,
  String? nextManpowerPo,
});

/// The NATRAX PO budget and the next-PO forecast, read and built one way for
/// every page that shows them — the Projects page and the PO Tracker — so the
/// two can never disagree (9 Dec 2026; the Projects page had it privately).
class PoBudgetLoader {
  PoBudgetLoader._();

  /// The POs, every invoice, and the manpower positions, read in parallel.
  /// Null if any of it fails: a budget with a hole in it would overstate
  /// what is free, so callers leave it out instead.
  static Future<PoBudgetInputs?> loadInputs() async {
    try {
      final results = await Future.wait<Object>([
        Supabase.instance.client
            .from('po_trackers')
            .select('po_number, total_po_value, tax_amount, category, po_status'),
        InvoiceService.instance.list(),
      ]);
      final pos = (results[0] as List).cast<Map<String, dynamic>>();
      final invoices = results[1] as List<NatraxInvoice>;
      // The PO Tracker hands the muster what has been invoiced per PO, ex
      // GST, so its day figures count billing the same way. So does this.
      final invoicedExcl = <String, double>{};
      for (final i in invoices) {
        final po = (i.poNumber ?? '').trim();
        if (po.isEmpty) continue;
        invoicedExcl[po] = (invoicedExcl[po] ?? 0) + i.amountExclGst;
      }
      var manpower = const <ManpowerPosition>[];
      String? next;
      try {
        manpower = await MusterService.instance
            .positions(invoicedExclGstByPo: invoicedExcl);
        next = MusterService.instance.nextManpowerPo(manpower);
      } catch (_) {
        // Costs the manpower line, not the budget.
      }
      return (
        pos: pos,
        invoices: [
          for (final i in invoices)
            PoInvoice(
              poNumber: i.poNumber ?? '',
              periodMonth: i.periodMonth,
              invoiceDate: i.invoiceDate,
              total: i.totalAmount,
            ),
        ],
        manpower: manpower,
        nextManpowerPo: next,
      );
    } catch (_) {
      return null;
    }
  }

  /// The budget from loaded [inputs] and the programmes' [spend].
  static PoBudget build(PoBudgetInputs inputs, SpendBreakdown spend, {DateTime? now}) =>
      PoBudget.build(
        pos: inputs.pos,
        invoices: inputs.invoices,
        natraxByMonth: spend.natraxByMonth,
        workshopAccrualByMonth: spend.workshopAccrualByMonth,
        now: now ?? DateTime.now(),
        manpower: inputs.manpower,
        nextManpowerPo: inputs.nextManpowerPo,
      );

  /// Everything in one call, for a page that has not loaded the spend
  /// breakdown itself. Null when either half fails.
  static Future<PoBudget?> load({DateTime? now}) async {
    final spendF = SpendBreakdownService.load()
        .then<SpendBreakdown?>((s) => s)
        .catchError((Object _) => null);
    final inputs = await loadInputs();
    final spend = await spendF;
    if (inputs == null || spend == null) return null;
    return build(inputs, spend, now: now);
  }

  /// The programmes still waiting for their vehicle, by vehicle name
  /// ("Hyundai Bayon PoC" → "Hyundai Bayon"), in catalogue order. Each one
  /// adds a vehicle campaign to the next PO.
  static List<String> upcomingVehicles() => [
        for (final p in ProjectCatalog.all)
          if (ProjectStatusService.instance.statusFor(p.key) == ProgrammeStatus.upcoming)
            p.displayName.replaceFirst(RegExp(r'\s+PoC$', caseSensitive: false), ''),
      ];

  /// The next PO to raise, given [budget]. Worked out on each call, so a
  /// programme whose status changes moves it at once.
  static PoForecast forecast(PoBudget budget) =>
      PoForecast.build(budget: budget, upcoming: upcomingVehicles());
}
