import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../services/supabase_service.dart';

/// The NATRAX mail log on the Updates tab.
///
/// Rows are written by the unattended automation (tools/outlook +
/// tool/natrax_ingest.dart): one per email from a @natrax.in address. A mail
/// that carried a utilisation / service sheet also carries the outcome of
/// reconciling it against what the team entered — `status` 'clear' or
/// 'concerns', with the concerns listed. Read-only here; answering a concern
/// is done on the Reconcile tab, which already holds the saved sheet.
class NatraxMail {
  final String id;
  final DateTime receivedAt;
  final String fromName;
  final String fromEmail;
  final String subject;
  final String body;
  final String kind; // general | utilisation | invoice
  final String status; // logged | clear | concerns | invoice | error
  final String? month;
  final String summary;
  final List<Map<String, dynamic>> concerns;
  final List<Map<String, dynamic>> attachments;

  const NatraxMail({
    required this.id,
    required this.receivedAt,
    required this.fromName,
    required this.fromEmail,
    required this.subject,
    required this.body,
    required this.kind,
    required this.status,
    required this.month,
    required this.summary,
    required this.concerns,
    required this.attachments,
  });

  factory NatraxMail.fromJson(Map<String, dynamic> j) => NatraxMail(
        id: j['id'] as String,
        receivedAt:
            DateTime.tryParse(j['received_at']?.toString() ?? '')?.toLocal() ??
                DateTime.now(),
        fromName: (j['from_name'] as String?) ?? '',
        fromEmail: (j['from_email'] as String?) ?? '',
        subject: (j['subject'] as String?) ?? '(no subject)',
        body: (j['body'] as String?) ?? '',
        kind: (j['kind'] as String?) ?? 'general',
        status: (j['status'] as String?) ?? 'logged',
        month: j['month'] as String?,
        summary: (j['summary'] as String?) ?? '',
        concerns: ((j['concerns'] as List?) ?? const [])
            .whereType<Map>()
            .map((m) => m.cast<String, dynamic>())
            .toList(),
        attachments: ((j['attachments'] as List?) ?? const [])
            .whereType<Map>()
            .map((m) => m.cast<String, dynamic>())
            .toList(),
      );

  bool get hasConcerns => status == 'concerns';
}

class NatraxMailService {
  NatraxMailService._();
  static final instance = NatraxMailService._();

  /// True once a read found natrax_mails missing — the migration
  /// 20261207090000_natrax_mails.sql not run yet.
  bool tableMissing = false;

  Future<List<NatraxMail>> list({int limit = 300}) async {
    try {
      final rows = await SupabaseService.instance.client
          .from('natrax_mails')
          .select('id, received_at, from_name, from_email, subject, body, kind, '
              'status, month, summary, concerns, attachments')
          .order('received_at', ascending: false)
          .limit(limit);
      tableMissing = false;
      return [
        for (final r in (rows as List).cast<Map<String, dynamic>>())
          NatraxMail.fromJson(r),
      ];
    } catch (e) {
      final s = e.toString();
      if (s.contains('PGRST205') || s.contains('natrax_mails')) {
        tableMissing = true;
      }
      return const [];
    }
  }
}

/// One email, collapsed to its headline; tap to read the body.
class NatraxMailCard extends StatefulWidget {
  final NatraxMail mail;
  const NatraxMailCard({super.key, required this.mail});

  @override
  State<NatraxMailCard> createState() => _NatraxMailCardState();
}

class _NatraxMailCardState extends State<NatraxMailCard> {
  bool _open = false;

  static final _when = DateFormat('d MMM yyyy · HH:mm');
  static final _inr =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  static const _red = Color(0xFFFF5C5C);
  static const _green = Color(0xFF4CAF50);
  static const _amber = Color(0xFFFFB547);
  static const _blue = Color(0xFF4A9EFF);
  static const _muted = Color(0xFF6B7490);

  ({String label, Color color, IconData icon}) get _badge =>
      switch (widget.mail.status) {
        'concerns' => (
            label: '${widget.mail.concerns.length} CONCERN'
                '${widget.mail.concerns.length == 1 ? '' : 'S'}',
            color: _red,
            icon: Icons.report_gmailerrorred_rounded,
          ),
        'clear' => (label: 'NO CONCERNS', color: _green, icon: Icons.verified_rounded),
        'invoice' => (label: 'INVOICE', color: _blue, icon: Icons.receipt_long_rounded),
        'error' => (label: 'NOT READ', color: _amber, icon: Icons.error_outline_rounded),
        _ => (label: 'MAIL', color: _muted, icon: Icons.mail_outline_rounded),
      };

  @override
  Widget build(BuildContext context) {
    final m = widget.mail;
    final b = _badge;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Material(
        color: const Color(0xFF0A1025).withAlpha(200),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => setState(() => _open = !_open),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: (m.hasConcerns ? _red : const Color(0xFF849495))
                      .withAlpha(m.hasConcerns ? 120 : 60)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: b.color.withAlpha(30),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: b.color.withAlpha(110)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(b.icon, size: 12, color: b.color),
                    const SizedBox(width: 4),
                    Text(b.label,
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            color: b.color)),
                  ]),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${m.fromName.isEmpty ? m.fromEmail : m.fromName} · ${_when.format(m.receivedAt)}',
                    style: GoogleFonts.spaceGrotesk(fontSize: 11, color: _muted),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    color: _muted, size: 18),
              ]),
              const SizedBox(height: 8),
              Text(m.subject,
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
              if (m.summary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(m.summary,
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 12, height: 1.45, color: const Color(0xFFC8CEE0))),
              ],
              if (m.concerns.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final c in m.concerns) _concernRow(c),
              ],
              if (m.attachments.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final a in m.attachments)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFA855F7).withAlpha(22),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.attach_file_rounded,
                            size: 12, color: Color(0xFFA855F7)),
                        const SizedBox(width: 3),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 260),
                          child: Text('${a['name'] ?? ''}',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.spaceGrotesk(
                                  fontSize: 10.5, color: const Color(0xFFD8B4FE))),
                        ),
                      ]),
                    ),
                ]),
              ],
              if (_open && m.body.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black.withAlpha(60),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(m.body.trim(),
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 12, height: 1.5, color: const Color(0xFFDFE2F0))),
                ),
              ],
              if (_open && m.kind == 'utilisation' && m.month != null) ...[
                const SizedBox(height: 8),
                Text('The sheet is saved on the Reconcile tab under ${m.month} — '
                    'answer each line there.',
                    style: GoogleFonts.spaceGrotesk(fontSize: 11, color: _muted)),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget _concernRow(Map<String, dynamic> c) {
    final theirs = (c['theirs'] as num?)?.toDouble() ?? 0;
    final ours = (c['ours'] as num?)?.toDouble() ?? 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: _red.withAlpha(16),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _red.withAlpha(60)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.flag_rounded, size: 14, color: _red),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              [
                if ((c['date'] as String?)?.isNotEmpty ?? false)
                  DateFormat('d MMM').format(DateTime.parse(c['date'] as String)),
                '${c['title'] ?? ''}',
              ].join(' · '),
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
            ),
            Text('${c['why'] ?? ''}',
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 11, height: 1.4, color: const Color(0xFFFFB4B4))),
          ]),
        ),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('NATRAX ${_inr.format(theirs)}',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 11, fontWeight: FontWeight.w700, color: _amber)),
          Text('entered ${_inr.format(ours)}',
              style: GoogleFonts.spaceGrotesk(fontSize: 11, color: const Color(0xFF7DD3FC))),
        ]),
      ]),
    );
  }
}
