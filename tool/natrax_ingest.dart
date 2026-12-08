// NATRAX ingest — the unattended half of the NATRAX mail automation.
//
//   dart run tool/natrax_ingest.dart --inbox "<GYProjects>\NATRAX Inbox"
//
// tools/outlook/Get-NatraxMail.ps1 saves every @natrax.in email into the
// inbox folder (mail.json + attachments). This reads each one not yet
// processed and:
//
//   1. Utilisation / service sheet (.xlsx): reads it with the app's own
//      NatraxUtilisationSheet, saves it to recon_months exactly as the
//      Reconcile tab's upload does, then reconciles it against what the team
//      entered (sessions, their services, workshop days) with the app's own
//      NatraxReconciler. Anything NATRAX bills above our record, bills for a
//      vehicle that is not ours, or that cannot be placed becomes a concern.
//   2. Invoice (.pdf): reads it with the app's NatraxInvoiceParser and says
//      whether TrackLog already holds it.
//   3. Every email: one row in natrax_mails, listed on the Updates tab.
//
// For each processed email it writes, beside mail.json:
//   processed.json   status, summary, concerns (read by the PowerShell
//                    runner, which emails the report)
//   report.html      the "entered vs NATRAX" report, for sheet emails
//
// Sign-in: TRACKLOG_EMAIL / TRACKLOG_PASSWORD in the environment, put there
// by tools/outlook/Invoke-NatraxAutomation.ps1 from the DPAPI-encrypted file
// Set-TrackLogLogin.ps1 writes. Never on the command line, never in a file.
//
// Pure Dart: everything it imports from lib/ is free of Flutter. The four
// Supabase reads/writes below mirror ReconciliationService (saveSheet, load,
// vehicles, ourMonth), which cannot be imported here because it depends on
// supabase_flutter. A change to how that service stores a month belongs in
// both places.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:supabase/supabase.dart';
import 'package:tracklog/services/natrax_invoice_parser.dart';
import 'package:tracklog/services/natrax_reconciler.dart';
import 'package:tracklog/services/natrax_utilisation_sheet.dart';
import 'package:tracklog/services/project_catalog.dart';
import 'package:tracklog/services/session_status.dart';

final _inr = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final _day = DateFormat('d MMM');
final _monthFmt = DateFormat('MMMM yyyy');

late final SupabaseClient db;
late final String who;
var writeEnabled = true;

Future<void> main(List<String> argv) async {
  final args = _Args(argv);
  final inbox = args.value('--inbox');
  if (inbox == null || !Directory(inbox).existsSync()) {
    stderr.writeln('usage: dart run tool/natrax_ingest.dart --inbox <dir> '
        '[--reprocess] [--no-write]');
    exit(64);
  }
  writeEnabled = !args.flag('--no-write');

  final email = Platform.environment['TRACKLOG_EMAIL'] ?? '';
  final password = Platform.environment['TRACKLOG_PASSWORD'] ?? '';
  if (email.isEmpty || password.isEmpty) {
    stderr.writeln('TRACKLOG_EMAIL / TRACKLOG_PASSWORD not set. Run '
        'tools/outlook/Set-TrackLogLogin.ps1 once, then use '
        'Invoke-NatraxAutomation.ps1.');
    exit(65);
  }

  final env = _readEnv();
  db = SupabaseClient(env['SUPABASE_URL']!, env['SUPABASE_ANON_KEY']!,
      authOptions: const AuthClientOptions(autoRefreshToken: false));
  try {
    await db.auth.signInWithPassword(email: email, password: password);
  } on AuthException catch (e) {
    stderr.writeln('TrackLog sign-in failed: ${e.message}');
    exit(66);
  }
  who = email;
  await _loadAddedProgrammes();

  final mails = Directory(inbox)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.uri.pathSegments.last == 'mail.json')
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path)); // oldest month first

  var done = 0, failed = 0;
  for (final f in mails) {
    final dir = f.parent;
    final processed = File('${dir.path}${Platform.pathSeparator}processed.json');
    if (processed.existsSync() && !args.flag('--reprocess')) continue;
    try {
      final result = await _processMail(dir, _readJson(f));
      if (writeEnabled) {
        processed.writeAsStringSync(
            const JsonEncoder.withIndent('  ').convert(result.toJson()));
      }
      stdout.writeln('${result.status.padRight(9)} ${result.subject}');
      if (result.summary.isNotEmpty) stdout.writeln('          ${result.summary}');
      done++;
    } catch (e, st) {
      failed++;
      stderr.writeln('ERROR     ${dir.path}: $e\n$st');
    }
  }
  stdout.writeln('ingest: $done processed, $failed failed');
  await db.dispose();
  exit(failed == 0 ? 0 : 1);
}

// ── One email ──────────────────────────────────────────────────────────────

Future<_Result> _processMail(Directory dir, Map<String, dynamic> mail) async {
  final subject = (mail['subject'] as String?) ?? '';
  final attachments = ((mail['attachments'] as List?) ?? const [])
      .cast<Map<String, dynamic>>();
  // Mail the owner SENT to NATRAX (Sent Items, 8 Dec 2026) is logged so the
  // conversation reads both ways, but its attachments are never read: a sheet
  // sent back with our workshop days added would otherwise be saved over
  // NATRAX's own sheet for that month.
  final sent = (mail['direction'] as String?) == 'sent';

  var kind = 'general';
  var status = 'logged';
  String? month;
  final summary = <String>[];
  final concerns = <Map<String, dynamic>>[];
  final html = StringBuffer();

  for (final a in sent ? const <Map<String, dynamic>>[] : attachments) {
    final name = (a['saved_as'] as String?) ?? (a['file_name'] as String? ?? '');
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    if (!file.existsSync()) continue;
    final lower = name.toLowerCase();
    final bytes = file.readAsBytesSync();

    if (lower.endsWith('.xlsx') || lower.endsWith('.xlsm')) {
      NatraxUtilisationSheet sheet;
      try {
        sheet = NatraxUtilisationSheet.fromXlsx(bytes);
      } catch (e) {
        summary.add('$name is not a sheet TrackLog can read ($e).');
        if (status == 'logged') status = 'error';
        continue;
      }
      kind = 'utilisation';
      month = sheet.monthKey;
      final r = await _reconcileSheet(sheet, a['file_name'] as String? ?? name);
      summary.add(r.summary);
      concerns.addAll(r.concerns);
      html.write(r.html);
      status = r.concerns.isEmpty
          ? (status == 'concerns' ? status : 'clear')
          : 'concerns';
    } else if (lower.endsWith('.pdf')) {
      final inv = NatraxInvoiceParser.parse(Uint8List.fromList(bytes));
      if (inv.invoiceNumber == null) continue; // a letter or credit note scan
      if (kind == 'general') kind = 'invoice';
      month ??= inv.periodMonth;
      if (status == 'logged') status = 'invoice';
      summary.add(await _describeInvoice(inv, name));
    }
  }

  if (html.isNotEmpty) {
    File('${dir.path}${Platform.pathSeparator}report.html')
        .writeAsStringSync(_wrapHtml(subject, html.toString()));
  }

  final row = {
    'entry_id': mail['entry_id'],
    'received_at': _utc(mail['received_at'] as String?),
    'from_name': mail['from_name'],
    'from_email': mail['from_email'] ?? '',
    'to_list': _emails(mail['to']),
    'cc_list': _emails(mail['cc']),
    'subject': subject,
    'conversation': mail['conversation'],
    'body': _trimBody(mail['body'] as String?),
    'attachments': [
      for (final a in attachments)
        {'name': a['file_name'], 'kind': a['kind'], 'size': a['size_bytes']},
    ],
    'kind': kind,
    'month': month,
    'status': status,
    'summary': summary.join('\n'),
    'concerns': concerns,
    'processed_at': DateTime.now().toUtc().toIso8601String(),
    'processed_by': '$who (automation)',
  };
  if (writeEnabled) {
    await db.from('natrax_mails').upsert(row, onConflict: 'entry_id');
  }

  return _Result(
    subject: subject,
    status: status,
    kind: kind,
    month: month,
    summary: summary.join('\n'),
    concerns: concerns,
    hasReport: html.isNotEmpty,
  );
}

// ── Sheet: save, then reconcile against what the team entered ──────────────

Future<({String summary, List<Map<String, dynamic>> concerns, String html})>
    _reconcileSheet(NatraxUtilisationSheet sheet, String fileName) async {
  final month = sheet.monthKey;
  final label = _monthFmt.format(sheet.month);
  final existing = await db
      .from('recon_months')
      .select('sheet_reference, sheet_file, settled_at')
      .eq('month', month)
      .maybeSingle();
  final settled = existing?['settled_at'] != null;
  final same = existing?['sheet_file'] == fileName &&
      (existing?['sheet_reference'] ?? '') == sheet.reference;

  final notes = <String>[];
  if (settled) {
    // A settled month is frozen; replacing its sheet would silently reopen
    // figures somebody signed off. Reconcile for the report, store nothing.
    notes.add('$label is already settled in TrackLog, so this sheet was NOT '
        'saved over it. Reopen the month on the Reconcile tab to use it.');
  } else if (!same && writeEnabled) {
    await _saveSheet(sheet, fileName);
  }

  final answers = await _answers(month);
  final vehicles = await _vehicles();
  final ours = await _ourMonth(month);
  final o = NatraxReconciler.run(
      sheet: sheet, ours: ours, vehicles: vehicles, answers: answers);

  // A concern is what needs raising or deciding: NATRAX above our record,
  // a line only on their sheet, more hours than their own gate log, a
  // vehicle that is not ours or not yet placed. Lines where NATRAX bill LESS
  // are settled at their figure by standing rule (12 Nov 2026), so they are
  // reported as a count, not raised.
  final concernItems = [
    for (final i in o.items)
      if (i.kind == ReconKind.notOurs || (i.isOpen && !i.bulkOk)) i,
  ];
  final favour = [for (final i in o.items) if (i.isOpen && i.bulkOk) i];
  final concerns = [for (final i in concernItems) _concern(i)];
  final concernMoney = concernItems.fold<double>(
      0, (s, i) => s + (i.theirsMoney - i.oursMoney).clamp(0, double.infinity));

  final ref = sheet.reference.isEmpty ? '' : ' ${sheet.reference}';
  final summary = StringBuffer()
    ..write('$label sheet$ref: NATRAX ${_inr.format(o.natraxMoney)} vs our '
        'record ${_inr.format(o.oursMoney)}. ')
    ..write(concerns.isEmpty
        ? 'No concerns — nothing billed above what the team entered. '
        : '${concerns.length} concern${concerns.length == 1 ? '' : 's'} '
            '(${_inr.format(concernMoney)} above our record). ')
    ..write('${o.matched} matched, ${favour.length} in our favour.');
  for (final n in notes) {
    summary.write(' $n');
  }

  return (
    summary: summary.toString(),
    concerns: concerns,
    html: _reportHtml(label, sheet, o, concernItems, favour, notes),
  );
}

Map<String, dynamic> _concern(ReconItem i) => {
      'title': i.title,
      'subtitle': i.subtitle,
      'stance': i.stance.name,
      'kind': i.kind.name,
      'date': i.date?.toIso8601String().substring(0, 10),
      'project': i.project,
      'theirs': i.theirsMoney.round(),
      'ours': i.oursMoney.round(),
      'why': _why(i),
    };

String _why(ReconItem i) {
  if (i.kind == ReconKind.notOurs) {
    return 'Billed to Goodyear for a vehicle that is not ours.';
  }
  return switch (i.stance) {
    ReconStance.theirsMore =>
      'NATRAX bill ${_inr.format(i.theirsMoney - i.oursMoney)} more than the team entered.',
    ReconStance.theirsOnly =>
      'On NATRAX\'s sheet but not in TrackLog — missing entry, or not ours?',
    ReconStance.overcharge =>
      'NATRAX charge more hours than their own gate log shows.',
    ReconStance.unknown =>
      'Cannot be priced or placed yet (unassigned vehicle or no rate).',
    ReconStance.oursOnly =>
      'In TrackLog but not on NATRAX\'s sheet.',
    _ => i.autoComment.isNotEmpty ? i.autoComment : 'Needs a decision.',
  };
}

Future<void> _saveSheet(NatraxUtilisationSheet sheet, String fileName) async {
  // Mirrors ReconciliationService.saveSheet.
  final now = DateTime.now().toUtc().toIso8601String();
  await db.from('recon_months').upsert({
    'month': sheet.monthKey,
    'sheet_json': sheet.toJson(),
    'sheet_file': fileName,
    'sheet_reference': sheet.reference,
    'sheet_uploaded_at': now,
    'sheet_uploaded_by': '$who (from email)',
    'updated_at': now,
  }, onConflict: 'month');
  final h = sheet.chargedHours;
  final hours = h == h.roundToDouble() ? '${h.toInt()}' : h.toStringAsFixed(1);
  await db.from('recon_notes').insert({
    'month': sheet.monthKey,
    'note': 'Utilisation sheet ${sheet.reference.isEmpty ? '' : '${sheet.reference} '}'
        'received by email and saved automatically ($fileName): '
        '${sheet.blocks.length} track lines, ${sheet.runCount} runs, $hours h charged.',
    'kind': 'sheet',
    'created_by': who,
  });
  try {
    await db.from('recon_history').insert({
      'month': sheet.monthKey,
      'action': 'sheet uploaded',
      'title': sheet.reference.isEmpty ? fileName : sheet.reference,
      'comment': 'From email (automation): ${sheet.blocks.length} track lines, $hours h charged',
      'created_by': who,
    });
  } catch (_) {
    // recon_history may not exist yet; the app tolerates that too.
  }
}

Future<Map<String, ReconAnswer>> _answers(String month) async {
  final rows = await db.from('recon_answers').select().eq('month', month);
  return {
    for (final a in rows)
      a['item_key'] as String: ReconAnswer(
        itemKey: a['item_key'] as String,
        choice: a['choice'] as String,
        comment: (a['comment'] as String?) ?? '',
        snapshot: (a['snapshot'] as String?) ?? '',
        at: DateTime.tryParse(a['answered_at']?.toString() ?? ''),
        by: a['answered_by'] as String?,
      ),
  };
}

Future<Map<String, VehicleDecision>> _vehicles() async {
  final rows = await db.from('recon_vehicles').select();
  return {
    for (final r in rows)
      r['vehicle_key'] as String: VehicleDecision(
        vehicleKey: r['vehicle_key'] as String,
        label: (r['label'] as String?) ?? r['vehicle_key'] as String,
        project: r['project_name'] as String?,
        notOurs: (r['not_ours'] as bool?) ?? false,
      ),
  };
}

/// What the team entered for [monthKey]: mirrors ReconciliationService.ourMonth.
Future<OurMonth> _ourMonth(String monthKey) async {
  final p = monthKey.split('-');
  final from = DateTime(int.parse(p[0]), int.parse(p[1]));
  final to = DateTime(from.year, from.month + 1);
  final rows = await db
      .from('engineer_sessions')
      .select('id, started_at, track_code, project_name, duration_minutes, '
          'total_cost, session_status, venue')
      .gte('started_at', from.toIso8601String())
      .lt('started_at', to.toIso8601String());

  final runs = <OurRun>[];
  final ids = <String>[];
  final projectOf = <String, String>{};
  final dateOf = <String, DateTime>{};
  for (final r in rows) {
    final venue = ((r['venue'] as String?) ?? 'NATRAX').toUpperCase();
    if (venue != 'NATRAX') continue;
    final status = ((r['session_status'] as String?) ?? '').toLowerCase();
    if (!kBillableSessionStatuses.contains(status)) continue;
    final started = DateTime.tryParse(r['started_at'] as String? ?? '');
    if (started == null) continue;
    final id = r['id'] as String;
    final project = ProjectCatalog.displayName(r['project_name'] as String?);
    final date = DateTime(started.year, started.month, started.day);
    ids.add(id);
    projectOf[id] = project;
    dateOf[id] = date;
    // Wall clock as entered — see the note in ReconciliationService.ourMonth.
    runs.add(OurRun(
      id: id,
      date: date,
      startMin: started.hour * 60 + started.minute,
      minutes: (r['duration_minutes'] as num?)?.toInt() ?? 0,
      code: ((r['track_code'] as String?) ?? '').trim().toUpperCase(),
      project: project,
      cost: (r['total_cost'] as num?)?.toDouble() ?? 0,
    ));
  }

  final services = <OurService>[];
  if (ids.isNotEmpty) {
    final svc = await db
        .from('session_additional_services')
        .select('session_id, service_name, quantity, total_cost')
        .inFilter('session_id', ids);
    for (final s in svc) {
      final sid = s['session_id'] as String;
      services.add(OurService(
        name: (s['service_name'] as String?) ?? '',
        quantity: (s['quantity'] as num?)?.toDouble() ?? 0,
        cost: (s['total_cost'] as num?)?.toDouble() ?? 0,
        project: projectOf[sid] ?? '',
        date: dateOf[sid],
      ));
    }
  }

  final workshop = <DateTime>{};
  try {
    final rows = await db
        .from('manpower_muster')
        .select('muster_date')
        .eq('kind', 'workshop')
        .gte('muster_date', DateFormat('yyyy-MM-dd').format(from))
        .lt('muster_date', DateFormat('yyyy-MM-dd').format(to));
    for (final r in rows) {
      final d = DateTime.parse(r['muster_date'] as String);
      workshop.add(DateTime(d.year, d.month, d.day));
    }
  } catch (_) {
    // As in the app: an unreadable muster shows the bay as "ours: 0".
  }

  return OurMonth(runs: runs, services: services, workshopDays: workshop);
}

Future<void> _loadAddedProgrammes() async {
  // Programmes added from the app live in public.projects; without them the
  // reconciler cannot guess an owner for their vehicles.
  try {
    final rows = await db.from('projects').select('key, display_name, vehicle, powertrain');
    ProjectCatalog.setAdded([
      for (final r in rows)
        if (((r['key'] as String?) ?? '').isNotEmpty)
          Programme(
            key: r['key'] as String,
            displayName: (r['display_name'] as String?) ?? r['key'] as String,
            vehicle: (r['vehicle'] as String?) ?? '',
            powertrain: r['powertrain'] == 'bev' ? Powertrain.bev : Powertrain.ice,
            status: ProgrammeStatus.active,
          ),
    ]);
  } catch (_) {
    // Built-in programmes still work.
  }
}

// ── Invoice ────────────────────────────────────────────────────────────────

Future<String> _describeInvoice(ParsedInvoice inv, String fileName) async {
  final rows = await db
      .from('natrax_invoices')
      .select('project_name')
      .eq('invoice_number', inv.invoiceNumber!);
  final held = rows.isNotEmpty;

  // A NATRAX credit note is laid out like an invoice and quotes the invoice
  // it reverses ("Sales Credit Note Against Invoice No. INV/26-27/803"), so
  // the parser reads that number as its own. Seen 6 Nov 2026: reported as
  // "invoice 803, ₹62,226" when it was a ₹62,226 CREDIT against 803.
  if (RegExp(r'^\s*credit note\s*$', caseSensitive: false, multiLine: true)
          .hasMatch(inv.rawText) ||
      fileName.toLowerCase().contains('credit note')) {
    final money = inv.totalAmount == null ? '' : ' for ${_inr.format(inv.totalAmount)}';
    return 'Credit note$money against invoice ${inv.invoiceNumber}. '
        '${held ? 'That invoice is recorded in TrackLog — reduce it by this credit.' : 'That invoice is NOT recorded in TrackLog.'}';
  }
  final period = inv.periodMonth == null
      ? ''
      : ' for ${_monthFmt.format(DateTime.parse('${inv.periodMonth}-01'))}';
  final po = inv.poNumber == null ? '' : ', PO ${inv.poNumber}';
  final money = inv.totalAmount == null ? '' : ', total ${_inr.format(inv.totalAmount)}';
  return 'Invoice ${inv.invoiceNumber}$period$po$money. '
      '${held ? 'Already recorded in TrackLog.' : 'NOT yet recorded in TrackLog.'}';
}

// ── Report ─────────────────────────────────────────────────────────────────

String _reportHtml(String label, NatraxUtilisationSheet sheet, ReconOutcome o,
    List<ReconItem> concerns, List<ReconItem> favour, List<String> notes) {
  String esc(String s) => const HtmlEscape().convert(s);
  final b = StringBuffer()
    ..write('<h2 style="margin:0 0 4px">NATRAX sheet vs TrackLog — ${esc(label)}</h2>')
    ..write('<div style="color:#555">Sheet ${esc(sheet.reference)} · '
        '${sheet.blocks.length} track lines · ${sheet.runCount} runs</div>')
    ..write('<table style="margin:14px 0;border-collapse:collapse">'
        '<tr><td style="padding:4px 16px 4px 0">NATRAX recorded</td>'
        '<td style="padding:4px 0"><b>${_inr.format(o.natraxMoney)}</b></td></tr>'
        '<tr><td style="padding:4px 16px 4px 0">Team entered</td>'
        '<td style="padding:4px 0"><b>${_inr.format(o.oursMoney)}</b></td></tr>'
        '<tr><td style="padding:4px 16px 4px 0">Matched / in our favour</td>'
        '<td style="padding:4px 0">${o.matched} / ${favour.length}</td></tr></table>');
  for (final n in notes) {
    b.write('<p style="color:#b45309"><b>Note:</b> ${esc(n)}</p>');
  }
  if (concerns.isEmpty) {
    b.write('<p style="color:#15803d"><b>No concerns.</b> NATRAX have not '
        'billed anything above what the team entered.</p>');
  } else {
    b.write('<h3 style="color:#b91c1c;margin:18px 0 6px">Concerns to raise '
        '(${concerns.length})</h3>'
        '<table style="border-collapse:collapse;font-size:13px">'
        '<tr style="background:#f1f5f9"><th align="left" style="padding:6px">Date</th>'
        '<th align="left" style="padding:6px">Line</th>'
        '<th align="right" style="padding:6px">NATRAX</th>'
        '<th align="right" style="padding:6px">Entered</th>'
        '<th align="left" style="padding:6px">Why</th></tr>');
    for (final i in concerns) {
      b.write('<tr style="border-top:1px solid #e2e8f0">'
          '<td style="padding:6px">${i.date == null ? '' : _day.format(i.date!)}</td>'
          '<td style="padding:6px">${esc(i.title)}<br><span style="color:#64748b">'
          '${esc(i.subtitle)}</span></td>'
          '<td align="right" style="padding:6px">${_inr.format(i.theirsMoney)}</td>'
          '<td align="right" style="padding:6px">${_inr.format(i.oursMoney)}</td>'
          '<td style="padding:6px">${esc(_why(i))}</td></tr>');
    }
    b.write('</table>');
  }
  b.write('<p style="color:#64748b;font-size:12px;margin-top:18px">Open the '
      'Reconcile tab in TrackLog for ${esc(label)} to answer each line and '
      'export the full PDF: https://sightlinevalidation.web.app/</p>');
  return b.toString();
}

String _wrapHtml(String subject, String body) =>
    '<!doctype html><html><head><meta charset="utf-8"><title>'
    '${const HtmlEscape().convert(subject)}</title></head>'
    '<body style="font-family:Segoe UI,Arial,sans-serif;color:#0f172a">$body</body></html>';

// ── Helpers ────────────────────────────────────────────────────────────────

Map<String, dynamic> _readJson(File f) {
  var s = f.readAsStringSync();
  if (s.startsWith('﻿')) s = s.substring(1); // PowerShell 5.1 writes a BOM
  return (jsonDecode(s) as Map).cast<String, dynamic>();
}

Map<String, String> _readEnv() {
  // env.json at the repo root holds the public Supabase URL and anon key.
  final root = File.fromUri(Platform.script).parent.parent;
  final j = _readJson(File('${root.path}${Platform.pathSeparator}env.json'));
  return {
    'SUPABASE_URL': j['SUPABASE_URL'] as String,
    'SUPABASE_ANON_KEY': j['SUPABASE_ANON_KEY'] as String,
  };
}

String? _emails(dynamic list) {
  if (list == null) return null;
  final items = list is List ? list : [list];
  return items
      .whereType<Map>()
      .map((m) => (m['email'] ?? '').toString())
      .where((e) => e.isNotEmpty)
      .join('; ');
}

/// Local wall-clock ISO (as PowerShell writes it) to UTC for timestamptz.
String _utc(String? local) =>
    (DateTime.tryParse(local ?? '') ?? DateTime.now()).toUtc().toIso8601String();

/// Replies quote the whole thread; keep the log readable and the row small.
String? _trimBody(String? body) {
  if (body == null) return null;
  final cut = RegExp(r'\r?\n(From:|-----Original Message-----|On .{5,80} wrote:)')
      .firstMatch(body);
  var s = (cut == null ? body : body.substring(0, cut.start)).trim();
  if (s.length > 8000) s = '${s.substring(0, 8000)}…';
  return s;
}

class _Result {
  final String subject, status, kind, summary;
  final String? month;
  final List<Map<String, dynamic>> concerns;
  final bool hasReport;
  _Result({
    required this.subject,
    required this.status,
    required this.kind,
    required this.month,
    required this.summary,
    required this.concerns,
    required this.hasReport,
  });
  Map<String, dynamic> toJson() => {
        'status': status,
        'kind': kind,
        'month': month,
        'summary': summary,
        'concerns': concerns,
        'has_report': hasReport,
        'processed_at': DateTime.now().toIso8601String(),
      };
}

class _Args {
  final List<String> _a;
  _Args(this._a);
  bool flag(String name) => _a.contains(name);
  String? value(String name) {
    final i = _a.indexOf(name);
    return i >= 0 && i + 1 < _a.length ? _a[i + 1] : null;
  }
}
