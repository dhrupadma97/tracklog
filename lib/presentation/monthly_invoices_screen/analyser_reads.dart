// Every read the Analyser makes, in one place.
//
// The screen takes one of these, so a widget test can hand it rows shaped
// like the real ones and lay the page out without Supabase (the same pattern
// as ReconcileScreen's `service`). Nothing here writes: saves stay in the
// screen, behind a button the user presses.

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/invoice_service.dart';
import '../../services/muster_service.dart';
import '../../services/natrax_invoice_parser.dart';
import '../../services/reconciliation_service.dart';
import '../../services/session_status.dart';

/// An invoice whose lines are stored somewhere TrackLog can read them.
class StoredInvoice {
  final String month; // 'YYYY-MM'
  final String number;

  /// Already read — set against the month on Reconcile (`recon_months`).
  final ParsedInvoice? parsed;

  /// Recorded with its PDF (`natrax_invoices`); read when asked for.
  final NatraxInvoice? record;

  const StoredInvoice({
    required this.month,
    required this.number,
    this.parsed,
    this.record,
  });

  /// "read on Reconcile" / "PDF stored".
  String get source => parsed != null ? 'read on Reconcile' : 'PDF stored';
}

class AnalyserReads {
  const AnalyserReads();

  SupabaseClient get _db => Supabase.instance.client;

  /// Billable sessions, newest first.
  Future<List<Map<String, dynamic>>> sessions() async {
    final rows = await _db
        .from('engineer_sessions')
        .select('id, track_name, track_code, started_at, duration_minutes, '
            'total_cost, session_status, project_name, notes')
        .inFilter('session_status', kBillableSessionStatuses)
        .order('started_at', ascending: false);
    return (rows as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> services(List<String> sessionIds) async {
    if (sessionIds.isEmpty) return const [];
    final rows = await _db
        .from('session_additional_services')
        .select('session_id, service_name, quantity, total_cost')
        .inFilter('session_id', sessionIds);
    return (rows as List).cast<Map<String, dynamic>>();
  }

  /// Manpower and workshop money from the muster, one shared rule.
  /// Null totals every programme.
  Future<ProjectCharges> charges(String? project) =>
      MusterService.instance.chargesForProject(project);

  /// Every muster day — for man-days per month, which the charges above
  /// carry only in rupees.
  Future<List<MusterDay>> musterDays() => MusterService.instance.list();

  /// Throws when the table does not exist yet; the caller treats that as
  /// "none recorded".
  Future<List<Map<String, dynamic>>> adjustments() async {
    final rows =
        await _db.from('month_adjustments').select('month, amount, reason');
    return (rows as List).cast<Map<String, dynamic>>();
  }

  /// What NATRAX invoiced per line, as saved on this screen. Throws when the
  /// table does not exist yet.
  Future<List<Map<String, dynamic>>> invoiceLines() async {
    final rows =
        await _db.from('invoice_lines').select('month, line_key, invoiced, note');
    return (rows as List).cast<Map<String, dynamic>>();
  }

  /// Invoices whose lines can be read back, by month: the one set against
  /// the month on Reconcile (already read, lines and all), and any NATRAX
  /// invoice recorded with its PDF. MOICARS (manpower) invoices are left
  /// out, as Reconcile leaves them out — they are not NATRAX lines.
  Future<Map<String, List<StoredInvoice>>> storedInvoices() async {
    final out = <String, List<StoredInvoice>>{};
    final seen = <String>{};
    try {
      final rows = await _db
          .from('recon_months')
          .select('month, invoice_number, invoice_json');
      for (final r in (rows as List).cast<Map<String, dynamic>>()) {
        final month = (r['month'] as String?)?.trim() ?? '';
        final j = r['invoice_json'];
        if (month.isEmpty || j is! Map) continue;
        final parsed = ReconciliationService.invoiceFromJson(j.cast());
        if (parsed.lines.isEmpty) continue;
        final number = (r['invoice_number'] as String?)?.trim() ??
            parsed.invoiceNumber ??
            'Invoice';
        seen.add('$month|${number.toUpperCase()}');
        out.putIfAbsent(month, () => []).add(
            StoredInvoice(month: month, number: number, parsed: parsed));
      }
    } catch (_) {
      // No Reconcile tables yet: no stored lines from there.
    }
    try {
      for (final inv in await InvoiceService.instance.list()) {
        final month = inv.periodMonth ?? '';
        if (month.isEmpty || !inv.hasFile) continue;
        if (inv.invoiceNumber.toUpperCase().startsWith('MOI')) continue;
        if (!seen.add('$month|${inv.invoiceNumber.toUpperCase()}')) continue;
        out.putIfAbsent(month, () => []).add(StoredInvoice(
            month: month, number: inv.invoiceNumber, record: inv));
      }
    } catch (_) {
      // Invoices unreadable: Reconcile's copies above still serve.
    }
    return out;
  }

  /// The lines of a stored invoice: as stored, or read off its PDF.
  Future<ParsedInvoice?> readStored(StoredInvoice s) async {
    if (s.parsed != null) return s.parsed;
    if (s.record == null) return null;
    return ReconciliationService.instance.readInvoice(s.record!);
  }
}
