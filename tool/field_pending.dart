// Lists the field-app entries waiting for the owner's approval, for the hourly
// mail check (tools/outlook/Invoke-NatraxAutomation.ps1), which emails the
// owner once about each new one. Read-only: it never changes an entry.
//
//   dart run tool/field_pending.dart --out <file.json>
//
// Sign-in as natrax_ingest.dart: TRACKLOG_EMAIL / TRACKLOG_PASSWORD in the
// environment, put there by the script from the DPAPI-protected login. The
// owner is a writer, so the database shows every entry, not just their own.
//
// Writes {"ok": true, "pending": [...]} with one row per waiting entry:
// id, date, project, who, summary (plain words, no money), sent_at. On a
// failure it writes {"ok": false, "error": "..."} and exits non-zero, and the
// script skips the email that run.
//
// field_submission.dart is not used here: it imports MusterService, which
// needs Flutter, and this runs under plain `dart run`.

import 'dart:convert';
import 'dart:io';

import 'package:supabase/supabase.dart';
import 'package:tracklog/services/natrax_service_catalog.dart';

Future<void> main(List<String> argv) async {
  final at = argv.indexOf('--out');
  if (at < 0 || at + 1 >= argv.length) {
    stderr.writeln('usage: dart run tool/field_pending.dart --out <file.json>');
    exit(64);
  }
  final out = File(argv[at + 1]);
  void write(Map<String, dynamic> j) =>
      out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(j));

  final email = Platform.environment['TRACKLOG_EMAIL'] ?? '';
  final password = Platform.environment['TRACKLOG_PASSWORD'] ?? '';
  if (email.isEmpty || password.isEmpty) {
    write({'ok': false, 'error': 'TRACKLOG_EMAIL / TRACKLOG_PASSWORD not set'});
    exit(65);
  }

  final env = jsonDecode(File('env.json').readAsStringSync()) as Map<String, dynamic>;
  final db = SupabaseClient(env['SUPABASE_URL'] as String, env['SUPABASE_ANON_KEY'] as String,
      authOptions: const AuthClientOptions(autoRefreshToken: false));
  try {
    await db.auth.signInWithPassword(email: email, password: password);
    final rows = await db
        .from('field_submissions')
        .select('id, entry_date, project_name, submitted_name, submitted_email, payload, submitted_at')
        .eq('status', 'pending')
        .order('submitted_at');
    // Phones asking for access (a name-only sign-in, or an older email one).
    final asks = await db
        .from('field_users')
        .select('id, email, display_name, phone, requested_at')
        .eq('status', 'requested')
        .order('requested_at');
    write({
      'ok': true,
      'requests': [
        for (final r in asks)
          {
            'id': r['id'],
            'who': ((r['display_name'] ?? '') as String).trim().isNotEmpty
                ? r['display_name']
                : (r['email'] ?? ''),
            'phone': r['phone'] ?? '',
            'asked_at': r['requested_at'],
          }
      ],
      'pending': [
        for (final r in rows)
          {
            'id': r['id'],
            'date': r['entry_date'],
            'project': r['project_name'] ?? '',
            'who': ((r['submitted_name'] ?? '') as String).trim().isNotEmpty
                ? r['submitted_name']
                : (r['submitted_email'] ?? ''),
            'summary': summarise((r['payload'] as Map?)?.cast<String, dynamic>() ?? const {}),
            'sent_at': r['submitted_at'],
          }
      ],
    });
  } catch (e) {
    write({'ok': false, 'error': '$e'});
    exit(1);
  } finally {
    await db.auth.signOut().catchError((_) {});
    db.dispose();
  }
  exit(0);
}

/// One line in plain words, e.g. "2 people (Ramesh, Suresh) · workshop ·
/// Bisleri water bottle × 24 · Rims rental × 4". Never a price.
String summarise(Map<String, dynamic> p) {
  final parts = <String>[if (p['trial'] == true) 'TRIAL (not added to the records)'];
  final people = [
    for (final x in (p['people'] as List? ?? const []))
      if (x is Map && '${x['name'] ?? ''}'.trim().isNotEmpty) '${x['name']}'.trim()
  ];
  if (people.isNotEmpty) {
    parts.add('${people.length} ${people.length == 1 ? 'person' : 'people'} (${people.join(', ')})');
  }
  if (p['workshop'] == true) parts.add('workshop');
  if (p['moicars_dead_weight'] == true) parts.add('MOICARS dead weight');
  for (final s in (p['services'] as List? ?? const [])) {
    if (s is! Map) continue;
    final svc = natraxServiceByCode('${s['code']}');
    final name = svc?.name ?? '${s['code']}';
    final count = s['count'];
    final kwh = s['kwh'];
    final tons = s['tons'];
    parts.add(kwh != null
        ? '$name $kwh kWh'
        : tons != null
            ? '$name $tons t'
            : count != null
                ? '$name × $count'
                : name);
  }
  for (final i in (p['items'] as List? ?? const [])) {
    if (i is Map) parts.add('${i['item']} × ${i['qty']}');
  }
  final note = '${p['note'] ?? ''}'.trim();
  if (note.isNotEmpty) parts.add('note: "$note"');
  return parts.isEmpty ? 'nothing filled in' : parts.join(' · ');
}
