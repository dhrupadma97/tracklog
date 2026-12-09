// Every read the Projects page makes, in one place.
//
// The screen takes one of these, so a widget test can lay the page out (at a
// phone's width, say) with rows shaped like the real ones and no Supabase -
// the same pattern as AnalyserReads. Nothing here writes, and nothing here
// works anything out: the page does that, exactly as before.

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/po_budget_loader.dart';
import '../../services/project_registry.dart';
import '../../services/session_status.dart';
import '../../services/spend_breakdown_service.dart';

class ProjectsPageReads {
  const ProjectsPageReads();

  /// Programmes added from the app (public.projects), merged into the
  /// catalogue. Never throws: the built-ins still work without it.
  Future<void> registry() => ProjectRegistry.instance.load();

  /// Every programme's spend by kind, before GST.
  Future<SpendBreakdown> spend() => SpendBreakdownService.load();

  /// What the NATRAX PO budget is built from; null if any of it failed.
  Future<PoBudgetInputs?> poInputs() => PoBudgetLoader.loadInputs();

  /// Billable sessions, newest first. The one read the page cannot do
  /// without: if it fails, the page says so and offers a retry.
  Future<List<Map<String, dynamic>>> sessions() async {
    final rows = await Supabase.instance.client
        .from('engineer_sessions')
        .select('id, started_at, total_cost, project_name, session_status')
        .inFilter('session_status', kBillableSessionStatuses)
        .order('started_at', ascending: false);
    return (rows as List).cast<Map<String, dynamic>>();
  }

  /// The sessions' service lines. Only read when the spend breakdown failed.
  Future<List<Map<String, dynamic>>> services(List<String> sessionIds) async {
    final rows = await Supabase.instance.client
        .from('session_additional_services')
        .select('session_id, total_cost')
        .inFilter('session_id', sessionIds);
    return (rows as List).cast<Map<String, dynamic>>();
  }
}
