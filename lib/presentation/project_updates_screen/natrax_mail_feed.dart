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
///
/// Every row is a snapshot taken when the email was processed. Nothing here
/// re-checks it later, which is why the attention panel says "as found when
/// each email arrived".
class NatraxMail {
  final String id;
  final DateTime receivedAt;
  final String fromName;
  final String fromEmail;
  final List<String> to;
  final List<String> cc;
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
    this.to = const [],
    this.cc = const [],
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
        to: _split(j['to_list']),
        cc: _split(j['cc_list']),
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

  /// to_list / cc_list are stored "a@x; b@y" by the ingest (_emails()).
  static List<String> _split(Object? v) => (v?.toString() ?? '')
      .split(';')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  bool get hasConcerns => status == 'concerns';
  String get sender => fromName.trim().isEmpty ? fromEmail : fromName.trim();

  static final _natrax = RegExp(r'@([a-z0-9-]+\.)*natrax\.in$', caseSensitive: false);

  /// One of ours to NATRAX, from Sent Items (8 Dec 2026). The table has no
  /// direction column: every row is NATRAX mail, so a sender who is not
  /// @natrax.in is us.
  bool get isSent => fromEmail.trim().isNotEmpty && !_natrax.hasMatch(fromEmail.trim());

  /// "You" for our own emails, the sender's name otherwise.
  String get who => isSent ? 'You' : sender;

  /// Replies and forwards only add [EXT] / RE: / FW: in front, so the bare
  /// subject is what ties a conversation together.
  String get threadKey => NatraxText.cleanSubject(subject).toLowerCase();
  List<String> get summaryLines => NatraxText.lines(summary);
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
          .select('id, received_at, from_name, from_email, to_list, cc_list, '
              'subject, body, kind, status, month, summary, concerns, attachments')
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

// ─── Reading the mail ─────────────────────────────────────────────────────────

/// Text helpers, kept apart from the widgets so they can be unit-tested.
/// The phrases matched here are the ones tool/natrax_ingest.dart writes
/// (_describeInvoice, _reconcileSheet) — change one, change the other.
class NatraxText {
  NatraxText._();

  static final _prefix = RegExp(
      r'^\s*(?:\[EXT\]|\(EXT\)|(?:RE|FW|FWD|AW|WG)\s*:)\s*',
      caseSensitive: false);

  /// "RE: [EXT] RE: New workshop space" → "New workshop space".
  static String cleanSubject(String raw) {
    var s = raw.trim();
    for (var m = _prefix.firstMatch(s); m != null; m = _prefix.firstMatch(s)) {
      s = s.substring(m.end);
    }
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s.isEmpty ? '(no subject)' : s;
  }

  /// NATRAX accounts send every bill under the same Hindi subject —
  /// "बिल संख्या INV/… दिनांक dd/mm/yyyy की सॉफ्ट कॉपी" (bill no. … dated …,
  /// soft copy). Longest phrase first, so "की सॉफ्ट कॉपी" goes whole.
  static const _hindi = <String, String>{
    'की सॉफ्ट कॉपी': '— soft copy',
    'बिल संख्या': 'Bill no.',
    'दिनांक': 'dated',
    ' और ': ' & ',
  };

  static String readableSubject(String raw) {
    var s = cleanSubject(raw);
    _hindi.forEach((k, v) => s = s.replaceAll(k, v));
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Devanagari block, U+0900 to U+097F.
  static final _devanagari = RegExp(
      '[${String.fromCharCode(0x0900)}-${String.fromCharCode(0x097F)}]');

  static bool hasHindi(String s) => _devanagari.hasMatch(s);

  /// The body as stored is already cut at the first quoted reply. This takes
  /// off Goodyear's external-mail warning, folds Outlook safelinks to
  /// "(link)" and squeezes the blank lines mail clients leave behind.
  static String cleanBody(String raw) {
    var s = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(String.fromCharCode(0xA0), ' '); // no-break space
    s = s.replaceFirst(
        RegExp(r'^\s*WARNING: This is an EXTERNAL email\.[^\n]*\n?',
            caseSensitive: false),
        '');
    s = s.replaceAllMapped(RegExp(r'<?https?://[^\s>]+>?'),
        (m) => m[0]!.length > 60 ? '(link)' : m[0]!);
    s = s.split('\n').map((l) => l.replaceAll('\t', ' ').trim()).join('\n');
    s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return s.trim();
  }

  static List<String> lines(String text) =>
      [for (final l in text.split('\n')) if (l.trim().isNotEmpty) l.trim()];

  /// What an invoice / credit-note line says about TrackLog: true = it is
  /// recorded, false = it is not, null = not an invoice line at all.
  static bool? inTrackLog(String line) {
    if (RegExp(r'\bNOT (?:yet )?recorded in TrackLog').hasMatch(line)) {
      return false;
    }
    if (RegExp(r'\b(?:Already|is) recorded in TrackLog').hasMatch(line)) {
      return true;
    }
    return null;
  }

  /// One key per document, so an invoice NATRAX send twice counts once.
  static String documentKey(String line) {
    final m = RegExp(r'INV/[\w-]+/\d+').firstMatch(line);
    if (m == null) return line;
    return '${line.startsWith('Credit note') ? 'credit' : 'invoice'} ${m[0]}';
  }

  /// "Asha Rao" → "AR"; "vik.mehta@natrax.in" → "VM".
  static String initials(String name) {
    final parts = name
        .split('@')
        .first
        .replaceAll(RegExp(r'[._\-]'), ' ')
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  static double? rupees(String s) =>
      double.tryParse(s.replaceAll(RegExp(r'[₹,\s]'), ''));
}

/// The headline figures of a reconciled sheet, read back out of the summary
/// line the ingest writes: "<label>: NATRAX ₹x vs our record ₹y. … n matched,
/// m in our favour.[ note]". Null when the line is anything else.
class SheetFigures {
  final String label;
  final double natrax;
  final double ours;
  final int? matched;
  final int? inOurFavour;
  final String note;

  const SheetFigures({
    required this.label,
    required this.natrax,
    required this.ours,
    required this.matched,
    required this.inOurFavour,
    required this.note,
  });

  static final _head = RegExp(
      r'^(.*?): NATRAX (₹[\d,]+(?:\.\d+)?) vs our record (₹[\d,]+(?:\.\d+)?)\.');
  static final _tail = RegExp(r'(\d+) matched, (\d+) in our favour\.');

  static SheetFigures? tryParse(String line) {
    final h = _head.firstMatch(line);
    if (h == null) return null;
    final t = _tail.firstMatch(line);
    return SheetFigures(
      label: h[1]!.trim(),
      natrax: NatraxText.rupees(h[2]!) ?? 0,
      ours: NatraxText.rupees(h[3]!) ?? 0,
      matched: t == null ? null : int.parse(t[1]!),
      inOurFavour: t == null ? null : int.parse(t[2]!),
      note: t == null ? '' : line.substring(t.end).trim(),
    );
  }
}

/// Emails that share a subject, newest first.
class NatraxThread {
  final List<NatraxMail> mails; // never empty
  const NatraxThread(this.mails);

  NatraxMail get latest => mails.first;
  NatraxMail get oldest => mails.last;
  String get key => latest.threadKey;

  /// The first email's subject reads best; replies only add prefixes.
  String get title => NatraxText.readableSubject(oldest.subject);

  List<NatraxMail> get results => [
        for (final m in mails)
          if (m.summary.trim().isNotEmpty || m.concerns.isNotEmpty) m,
      ];
  bool get hasSheet => mails.any((m) => m.kind == 'utilisation');
  bool get hasError => mails.any((m) => m.status == 'error');
  bool get hasInvoice => mails
      .any((m) => m.summaryLines.any((l) => NatraxText.inTrackLog(l) != null));

  List<String> get people {
    final seen = <String>{};
    return [
      for (final m in mails)
        if (seen.add(m.who.toLowerCase())) m.who,
    ];
  }

  bool get hasSent => mails.any((m) => m.isSent);

  static List<NatraxThread> group(Iterable<NatraxMail> mails) {
    final sorted = [...mails]
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    final by = <String, List<NatraxMail>>{};
    for (final m in sorted) {
      by.putIfAbsent(m.threadKey, () => []).add(m);
    }
    return [for (final l in by.values) NatraxThread(l)];
  }
}

typedef NatraxConcern = ({Map<String, dynamic> concern, NatraxMail mail});
typedef NatraxDocLine = ({String line, NatraxMail mail});

/// What the mail log says still needs doing. The newest email wins: a sheet
/// NATRAX re-send for a month replaces the earlier one (the ingest saves over
/// it too), and a later "already recorded" settles an earlier "not recorded".
class NatraxAttention {
  final List<NatraxConcern> concerns;
  final List<NatraxDocLine> unrecorded;

  /// Invoices and credit notes read, each document counted once.
  final int documentsRead;

  const NatraxAttention._(this.concerns, this.unrecorded, this.documentsRead);

  bool get isEmpty => concerns.isEmpty && unrecorded.isEmpty;

  /// Rupees NATRAX bill above our record — the same sum the ingest reports
  /// as "(₹x above our record)".
  double get atStake =>
      concerns.fold(0.0, (s, c) => s + excess(c.concern));

  static double excess(Map<String, dynamic> c) {
    final theirs = (c['theirs'] as num?)?.toDouble() ?? 0;
    final ours = (c['ours'] as num?)?.toDouble() ?? 0;
    return theirs > ours ? theirs - ours : 0;
  }

  factory NatraxAttention.from(Iterable<NatraxMail> mails) {
    final sorted = [...mails]
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    final months = <String>{};
    final docs = <String>{};
    final concerns = <NatraxConcern>[];
    final unrecorded = <NatraxDocLine>[];
    for (final m in sorted) {
      if (m.kind == 'utilisation' && months.add(m.month ?? m.id)) {
        for (final c in m.concerns) {
          concerns.add((concern: c, mail: m));
        }
      }
      for (final l in m.summaryLines) {
        final state = NatraxText.inTrackLog(l);
        if (state == null || !docs.add(NatraxText.documentKey(l))) continue;
        if (!state) unrecorded.add((line: l, mail: m));
      }
    }
    return NatraxAttention._(concerns, unrecorded, docs.length);
  }
}

// ─── Comments ─────────────────────────────────────────────────────────────────

/// A comment on one item in "Needs your attention" (8 Dec 2026).
///
/// Saved as an ordinary month note on Reconcile — recon_notes, kind 'note' —
/// with the item's label in brackets in front:
///   "[Some vehicle — not ours] Asked NATRAX to take it off the bill"
/// so it reads in that month's notes on Reconcile too, and nothing new had to
/// be set up in the database. Append-only, like every Reconcile note.
class NatraxComment {
  final String id;
  final String month;
  final String label;
  final String text;
  final String? by;
  final DateTime at;

  const NatraxComment({
    required this.id,
    required this.month,
    required this.label,
    required this.text,
    required this.by,
    required this.at,
  });

  String get key => '$month|$label';

  static final _tagged = RegExp(r'^\[([^\]\n]+)\]\s+([\s\S]+)$');

  /// Null for a note that is not tied to an item (a plain Reconcile note).
  static NatraxComment? tryParse(Map<String, dynamic> r) {
    final m = _tagged.firstMatch(('${r['note'] ?? ''}').trim());
    if (m == null) return null;
    return NatraxComment(
      id: '${r['id']}',
      month: '${r['month']}',
      label: m[1]!.trim(),
      text: m[2]!.trim(),
      by: r['created_by'] as String?,
      at: DateTime.tryParse('${r['created_at']}')?.toLocal() ?? DateTime.now(),
    );
  }
}

/// Where one item's comments live: a month's notes, under a label.
class CommentTarget {
  final String month; // yyyy-MM
  final String label;
  const CommentTarget(this.month, this.label);

  String get key => '$month|$label';
  String tag(String text) => '[$label] ${text.trim()}';

  String get monthName {
    final d = DateTime.tryParse('$month-01');
    return d == null ? month : DateFormat('MMMM yyyy').format(d);
  }

  static String _monthOf(DateTime d) => DateFormat('yyyy-MM').format(d);

  /// A concern: its own title, filed under the month of the sheet.
  static CommentTarget? forConcern(NatraxConcern c) {
    final title = '${c.concern['title'] ?? ''}'.replaceAll(RegExp(r'[\[\]\n]'), '').trim();
    if (title.isEmpty) return null;
    return CommentTarget(c.mail.month ?? _monthOf(c.mail.receivedAt), title);
  }

  /// An invoice or credit note: by its number, so the comment follows the
  /// document even if NATRAX send it again.
  static CommentTarget? forDoc(String line, NatraxMail m) {
    final inv = RegExp(r'INV/[\w-]+/\d+').firstMatch(line)?[0];
    if (inv == null) return null;
    final label =
        line.startsWith('Credit note') ? 'Credit note on $inv' : 'Invoice $inv';
    return CommentTarget(m.month ?? _monthOf(m.receivedAt), label);
  }
}

class NatraxCommentService {
  NatraxCommentService._();
  static final instance = NatraxCommentService._();

  /// Every item comment in [months], keyed by [CommentTarget.key], oldest
  /// first. Empty on any error: comments are extra, never a reason to fail
  /// the page.
  Future<Map<String, List<NatraxComment>>> forMonths(Set<String> months) async {
    if (months.isEmpty) return const {};
    try {
      final rows = await SupabaseService.instance.client
          .from('recon_notes')
          .select('id, month, note, created_at, created_by')
          .inFilter('month', months.toList())
          .eq('kind', 'note')
          .order('created_at');
      final out = <String, List<NatraxComment>>{};
      for (final r in (rows as List).cast<Map<String, dynamic>>()) {
        final c = NatraxComment.tryParse(r);
        if (c != null) out.putIfAbsent(c.key, () => []).add(c);
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  /// Same insert as the Reconcile tab's own "Add" (ReconciliationService.
  /// addNote), so author and kind match notes written there.
  Future<void> add(CommentTarget t, String text) async {
    if (text.trim().isEmpty) return;
    final u = SupabaseService.instance.client.auth.currentUser;
    await SupabaseService.instance.client.from('recon_notes').insert({
      'month': t.month,
      'note': t.tag(text),
      'kind': 'note',
      'created_by': u?.email ?? u?.id,
    });
  }

  /// Every month a comment could be filed under for these mails.
  static Set<String> monthsFor(Iterable<NatraxMail> mails) => {
        for (final m in mails) m.month ?? DateFormat('yyyy-MM').format(m.receivedAt),
      };
}

typedef NatraxMention = ({NatraxMail mail, String text});

/// What you already said about an item in your own emails to NATRAX: the
/// sentences of your sent mail that name it. A plain text match, so it is
/// shown as "mentioned in your email", never as an answer.
class NatraxMentions {
  NatraxMentions._();

  static const _months = [
    'jan', 'feb', 'mar', 'apr', 'may', 'jun',
    'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
  ];
  static const _monthNames = [
    'january', 'february', 'march', 'april', 'may', 'june',
    'july', 'august', 'september', 'october', 'november', 'december',
  ];

  /// "8 Sep", "8th Sept", "08-Sep", "08/09", "8.9.2026".
  static String _datePattern(DateTime d) {
    final mon = _months[d.month - 1];
    final long = _monthNames[d.month - 1];
    final sept = d.month == 9 ? '|sept' : '';
    return r'\b0?' '${d.day}' r'(?:st|nd|rd|th)?[\s\-./]*(?:' '$long|$mon$sept|0?${d.month}' r')\b';
  }

  /// A concern: a vehicle billed that is not ours by its name or booking
  /// number; a track or service line by its date.
  static RegExp? forConcern(Map<String, dynamic> c) {
    final parts = <String>[];
    final kind = '${c['stance'] ?? c['kind'] ?? ''}';
    if (kind == 'notOurs') {
      final name = '${c['title'] ?? ''}'.split(' — ').first.trim();
      if (name.length >= 3) parts.add(r'\b' '${RegExp.escape(name)}' r'\b');
      for (final m in RegExp(r'\d{4,}').allMatches('${c['subtitle'] ?? ''}')) {
        final n = m[0]!.replaceFirst(RegExp(r'^0+'), '');
        if (n.length >= 3) parts.add(r'\b0*' '$n' r'\b');
      }
    } else {
      final d = DateTime.tryParse('${c['date'] ?? ''}');
      if (d != null) parts.add(_datePattern(d));
    }
    return parts.isEmpty ? null : RegExp(parts.join('|'), caseSensitive: false);
  }

  /// An invoice or credit note, by its number next to "invoice" / "bill" /
  /// "INV" (a bare "123" would also hit rupee amounts).
  static RegExp? forDoc(String line) {
    final m = RegExp(r'INV/([\w-]+)/(\d+)').firstMatch(line);
    if (m == null) return null;
    final fy = RegExp.escape(m[1]!), no = m[2]!;
    // find() matches one sentence at a time, so no full-stop guard here —
    // "invoice no. 123" has to match.
    final parts = [
      r'INV\W*' '$fy' r'\W*' '$no' r'\b',
      r'\b(?:invoice|inv|bill)\b[^\n]{0,25}?\b' '$no' r'\b',
      if (line.startsWith('Credit note'))
        r'\bcredit\b[^\n]{0,40}?\b' '$no' r'\b',
    ];
    return RegExp(parts.join('|'), caseSensitive: false);
  }

  /// Your sentences that match, newest email first; at most [max].
  static List<NatraxMention> find(
      Iterable<NatraxMail> mails, RegExp? pattern, {int max = 3}) {
    if (pattern == null) return const [];
    final sent = [for (final m in mails) if (m.isSent) m]
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    final out = <NatraxMention>[];
    for (final m in sent) {
      final body = NatraxText.cleanBody(m.body);
      for (final s in body.split(RegExp(r'(?<=[.!?])\s+|\n+'))) {
        final t = s.trim();
        if (t.isEmpty || !pattern.hasMatch(t)) continue;
        out.add((mail: m, text: t.length > 260 ? '${t.substring(0, 257)}…' : t));
        if (out.length >= max) return out;
      }
    }
    return out;
  }

  /// Your replies in the conversation an item came from: each of your emails
  /// in that thread sent after NATRAX first wrote in it (so "please share the
  /// sheet" chasers before it don't count), oldest first. Real replies name a
  /// bill or sheet in the subject, rarely by number in the body — on 8 Dec
  /// 2026 [find] matched none of 26 sent emails, while the replies on the
  /// bill in question held the whole objection.
  static List<NatraxMention> replies(Iterable<NatraxMail> mails, NatraxMail source) {
    final key = source.threadKey;
    final thread = [for (final m in mails) if (m.threadKey == key) m];
    final natrax = [for (final m in thread) if (!m.isSent) m.receivedAt]..sort();
    if (natrax.isEmpty) return const [];
    final out = [
      for (final m in thread)
        if (m.isSent && m.receivedAt.isAfter(natrax.first)) (mail: m, text: gist(m.body)),
    ]
      ..removeWhere((r) => r.text.isEmpty)
      ..sort((a, b) => a.mail.receivedAt.compareTo(b.mail.receivedAt));
    return out;
  }

  static final _signOff = RegExp(
      r'^(?:(?:(?:best|kind|warm|with)\s+)?regards|thanks?(?:\s*(?:&|and)\s*regards)?'
      r'|thank\s+you|cheers)[\s,.!]*$|^sent from\b',
      caseSensitive: false);
  static final _greeting = RegExp(
      r'^(?:hi|hello|dear|respected|good\s+(?:morning|afternoon|evening))\b',
      caseSensitive: false);

  /// What you wrote, on one line: greeting, sign-off and everything after it
  /// (signature), bullets and fragments such as table cells ("Track hours
  /// (T9)", "12 Hrs") left out — a line stays if it has five words or
  /// ends like a sentence. If nothing else is left, the short lines are kept
  /// ("Not ours" is an answer).
  static String gist(String body) {
    final kept = <String>[], all = <String>[];
    for (final raw in NatraxText.cleanBody(body).split('\n')) {
      final l = raw.trim().replaceFirst(RegExp(r'^[*•·\-–]+\s*'), '');
      if (_signOff.hasMatch(l)) break;
      if (l.isEmpty || RegExp(r'^[_\-=*.\d\s]+$').hasMatch(l)) continue;
      if (_greeting.hasMatch(l) && (l.length < 25 || RegExp(r'[,!:]\s*$').hasMatch(l))) continue;
      all.add(l);
      final words = l.split(RegExp(r'\s+')).length;
      if (words >= 5 || (words >= 2 && RegExp(r'[.?!:]$').hasMatch(l))) kept.add(l);
    }
    return (kept.isNotEmpty ? kept : all).join(' ');
  }
}

/// What the comment boxes need: the comments loaded, who "you" are, and how
/// to save one. [onAdd] null = read-only (no box to write in).
class NatraxComments {
  final Map<String, List<NatraxComment>> byKey;
  final String? me;
  final Future<bool> Function(CommentTarget target, String text)? onAdd;

  const NatraxComments({this.byKey = const {}, this.me, this.onAdd});

  static const none = NatraxComments();

  List<NatraxComment> of(CommentTarget t) => byKey[t.key] ?? const [];
}

// ─── Look ─────────────────────────────────────────────────────────────────────

class _C {
  static const red = Color(0xFFFF5C5C);
  static const green = Color(0xFF00C97A);
  static const amber = Color(0xFFFFB547);
  static const blue = Color(0xFF4A9EFF);
  static const cyan = Color(0xFF00F3FF);
  static const purple = Color(0xFFA855F7);
  static const muted = Color(0xFF6B7490);
  static const soft = Color(0xFFA8B0C8);
  static const text = Color(0xFFDFE2F0);
  static const card = Color(0xFF0A1025);
  static const line = Color(0xFF849495);

  static const avatars = [cyan, blue, purple, amber, green, Color(0xFFFF7AB6)];
}

TextStyle _t(double size,
        {FontWeight w = FontWeight.w500,
        Color c = _C.text,
        double? h,
        double ls = 0}) =>
    GoogleFonts.spaceGrotesk(
        fontSize: size, fontWeight: w, color: c, height: h, letterSpacing: ls);

final _inr =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final _dayMonth = DateFormat('d MMM');
final _dayMonthYear = DateFormat('d MMM yyyy');
final _time = DateFormat('HH:mm');

String _when(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final gap = today.difference(day).inDays;
  if (gap == 0) return 'Today ${_time.format(d)}';
  if (gap == 1) return 'Yesterday ${_time.format(d)}';
  if (gap > 1 && gap < 7) return '$gap days ago';
  return d.year == now.year ? _dayMonth.format(d) : _dayMonthYear.format(d);
}

String _plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : (many ?? '${one}s')}';

/// Text with every rupee figure picked out in bold.
Widget _money(String text, TextStyle base, {Color? money}) {
  final spans = <TextSpan>[];
  var at = 0;
  for (final m in RegExp(r'₹[\d,]+(?:\.\d+)?').allMatches(text)) {
    if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
    spans.add(TextSpan(
        text: m[0],
        style: base.copyWith(
            fontWeight: FontWeight.w800, color: money ?? Colors.white)));
    at = m.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return Text.rich(TextSpan(style: base, children: spans));
}

// ─── The feed ─────────────────────────────────────────────────────────────────

enum _Filter { all, concerns, invoices, sheets, sent, other }

extension _FilterX on _Filter {
  String get label => switch (this) {
        _Filter.all => 'All',
        _Filter.concerns => 'Concerns',
        _Filter.invoices => 'Invoices',
        _Filter.sheets => 'Sheets',
        _Filter.sent => 'Sent by you',
        _Filter.other => 'Other mail',
      };
  Color get color => switch (this) {
        _Filter.all => _C.cyan,
        _Filter.concerns => _C.red,
        _Filter.invoices => _C.blue,
        _Filter.sheets => _C.green,
        _Filter.sent => const Color(0xFF7DD3FC),
        _Filter.other => _C.soft,
      };
  bool test(NatraxMail m) => switch (this) {
        _Filter.all => true,
        _Filter.concerns => m.hasConcerns,
        _Filter.invoices => m.kind == 'invoice',
        _Filter.sheets => m.kind == 'utilisation',
        _Filter.sent => m.isSent,
        _Filter.other => m.kind == 'general' && !m.isSent,
      };
}

/// The whole NATRAX Mail view: at-a-glance figures, what needs doing, then
/// every conversation by month. A plain box widget — the Updates screen puts
/// it in its scroll view.
class NatraxMailFeed extends StatefulWidget {
  final List<NatraxMail> mails;
  final bool loading;
  final bool tableMissing;
  final VoidCallback? onOpenReconcile;
  final NatraxComments comments;

  const NatraxMailFeed({
    super.key,
    required this.mails,
    this.loading = false,
    this.tableMissing = false,
    this.onOpenReconcile,
    this.comments = NatraxComments.none,
  });

  @override
  State<NatraxMailFeed> createState() => _NatraxMailFeedState();
}

class _NatraxMailFeedState extends State<NatraxMailFeed> {
  _Filter _filter = _Filter.all;
  String _query = '';
  final _search = TextEditingController();
  final Set<String> _open = {};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(NatraxMail m) {
    if (!_filter.test(m)) return false;
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return [
      m.subject,
      NatraxText.readableSubject(m.subject),
      m.sender,
      m.fromEmail,
      m.body,
      m.summary,
      for (final a in m.attachments) '${a['name'] ?? ''}',
    ].any((s) => s.toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    final mails = widget.mails;
    if (mails.isEmpty) {
      return widget.loading ? const _LoadingBlock() : _empty();
    }
    final attention = NatraxAttention.from(mails);
    final threads = NatraxThread.group(mails.where(_matches));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 18),
      _Overview(mails: mails, attention: attention),
      if (!attention.isEmpty) ...[
        const SizedBox(height: 16),
        _AttentionPanel(
          attention: attention,
          onOpenReconcile: widget.onOpenReconcile,
          mails: mails,
          comments: widget.comments,
        ),
      ],
      const SizedBox(height: 24),
      _toolbar(mails),
      if (threads.isEmpty) _noMatch() else ..._timeline(threads),
    ]);
  }

  Widget _toolbar(List<NatraxMail> mails) {
    final chips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final f in _Filter.values)
          _FilterPill(
            label: f.label,
            count: mails.where(f.test).length,
            color: f.color,
            selected: _filter == f,
            onTap: () => setState(() => _filter = f),
          ),
      ]),
    );
    final search = SizedBox(
      height: 38,
      child: TextField(
        controller: _search,
        onChanged: (v) => setState(() => _query = v),
        style: _t(13),
        cursorColor: _C.cyan,
        decoration: InputDecoration(
          isDense: true,
          hintText: 'Search NATRAX mail',
          hintStyle: _t(13, c: _C.muted),
          prefixIcon: const Icon(Icons.search_rounded, size: 18, color: _C.muted),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.close_rounded, size: 16, color: _C.muted),
                  onPressed: () => setState(() {
                    _search.clear();
                    _query = '';
                  }),
                ),
          filled: true,
          fillColor: _C.card.withAlpha(200),
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(19),
            borderSide: BorderSide(color: _C.line.withAlpha(70)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(19),
            borderSide: BorderSide(color: _C.cyan.withAlpha(150)),
          ),
        ),
      ),
    );
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= 680) {
        return Row(children: [
          Expanded(child: chips),
          const SizedBox(width: 12),
          SizedBox(width: 250, child: search),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        search,
        const SizedBox(height: 10),
        chips,
      ]);
    });
  }

  List<Widget> _timeline(List<NatraxThread> threads) {
    final byMonth = <String, List<NatraxThread>>{};
    for (final t in threads) {
      byMonth
          .putIfAbsent(DateFormat('MMMM yyyy').format(t.latest.receivedAt),
              () => [])
          .add(t);
    }
    var i = 0;
    return [
      for (final e in byMonth.entries) ...[
        _MonthHeader(label: e.key, threads: e.value),
        _Timeline(items: [
          for (final t in e.value)
            (
              color: _toneOf(t).color,
              child: _FadeSlideIn(
                index: i++,
                child: NatraxThreadCard(
                  key: ValueKey(t.key),
                  thread: t,
                  open: _open.contains(t.key),
                  onToggle: () => setState(() =>
                      _open.contains(t.key) ? _open.remove(t.key) : _open.add(t.key)),
                  onOpenReconcile: widget.onOpenReconcile,
                ),
              ),
            ),
        ]),
      ],
    ];
  }

  Widget _noMatch() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Column(children: [
          const Icon(Icons.search_off_rounded, color: _C.muted, size: 34),
          const SizedBox(height: 10),
          Text('No emails match', style: _t(15, w: FontWeight.w700, c: Colors.white)),
          const SizedBox(height: 4),
          Text('Try another filter or search word.', style: _t(12, c: _C.muted)),
        ]),
      );

  Widget _empty() {
    final missing = widget.tableMissing;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 80),
      child: Column(children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _C.cyan.withAlpha(18),
            border: Border.all(color: _C.cyan.withAlpha(60)),
          ),
          child: const Icon(Icons.mark_email_unread_outlined,
              color: _C.cyan, size: 32),
        ),
        const SizedBox(height: 16),
        Text(missing ? 'NATRAX mail log not set up yet' : 'No NATRAX mail yet',
            style: _t(17, w: FontWeight.w700, c: Colors.white)),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Text(
            missing
                ? 'Run supabase/migrations/20261207090000_natrax_mails.sql in the '
                    'Supabase SQL editor.'
                : 'Emails from @natrax.in appear here automatically, with any '
                    'utilisation sheet checked against what the team entered.',
            textAlign: TextAlign.center,
            style: _t(12.5, c: _C.muted, h: 1.5),
          ),
        ),
      ]),
    );
  }
}

// ─── At a glance ──────────────────────────────────────────────────────────────

class _Overview extends StatelessWidget {
  final List<NatraxMail> mails;
  final NatraxAttention attention;
  const _Overview({required this.mails, required this.attention});

  @override
  Widget build(BuildContext context) {
    final sorted = [...mails]
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    // "Latest" means the latest word from NATRAX, not our own reply.
    final latest = sorted.firstWhere((m) => !m.isSent, orElse: () => sorted.first);
    final sent = mails.where((m) => m.isSent).length;
    final senders = {
      for (final m in mails)
        if (!m.isSent) m.fromEmail.toLowerCase(),
    }.length;
    final concerns = attention.concerns.length;
    final unrecorded = attention.unrecorded.length;

    final tiles = [
      _StatTile(
        icon: Icons.mark_email_read_rounded,
        color: _C.cyan,
        value: '${mails.length}',
        label: 'EMAILS LOGGED',
        sub: sent > 0
            ? '${mails.length - sent} from NATRAX · $sent from you'
            : 'since ${_dayMonth.format(sorted.last.receivedAt)} · '
                '${_plural(senders, 'sender')}',
      ),
      _StatTile(
        icon: concerns > 0 ? Icons.flag_rounded : Icons.verified_rounded,
        color: concerns > 0 ? _C.red : _C.green,
        value: '$concerns',
        label: 'CONCERNS RAISED',
        sub: concerns > 0
            ? '${_inr.format(attention.atStake)} above our record'
            : 'Nothing billed above us',
      ),
      _StatTile(
        icon: Icons.receipt_long_rounded,
        color: unrecorded > 0 ? _C.amber : _C.blue,
        value: '${attention.documentsRead}',
        label: 'INVOICES & CREDITS',
        sub: attention.documentsRead == 0
            ? 'None received yet'
            : unrecorded > 0
                ? '$unrecorded not in TrackLog'
                : 'All in TrackLog',
      ),
      _StatTile(
        icon: Icons.schedule_rounded,
        color: _C.purple,
        value: _dayMonth.format(latest.receivedAt),
        label: latest.isSent ? 'LATEST EMAIL' : 'LATEST FROM NATRAX',
        sub: latest.who,
      ),
    ];

    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= 760) {
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(child: tiles[i]),
          ],
        ]);
      }
      final w = (c.maxWidth - 12) / 2;
      return Wrap(spacing: 12, runSpacing: 12, children: [
        for (final t in tiles) SizedBox(width: w, child: t),
      ]);
    });
  }
}

class _StatTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String value;
  final String label;
  final String sub;
  const _StatTile({
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 13),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withAlpha(34), _C.card.withAlpha(215)],
          stops: const [0, 0.7],
        ),
        border: Border.all(color: color.withAlpha(70)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color.withAlpha(36),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(value,
                  style: _t(24, w: FontWeight.w800, c: Colors.white, h: 1)),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _t(10, w: FontWeight.w700, c: color, ls: 1.2)),
        const SizedBox(height: 3),
        // Narrow tiles get two lines; every tile in a row is the same width,
        // so they stay the same height.
        LayoutBuilder(builder: (context, k) {
          final lines = k.maxWidth < 200 ? 2 : 1;
          return SizedBox(
            height: lines * 15.6,
            child: Text(sub,
                maxLines: lines,
                overflow: TextOverflow.ellipsis,
                style: _t(11.5, c: _C.soft, h: 1.35)),
          );
        }),
      ]),
    );
  }
}

// ─── Needs your attention ─────────────────────────────────────────────────────

class _AttentionPanel extends StatelessWidget {
  final NatraxAttention attention;
  final VoidCallback? onOpenReconcile;
  final List<NatraxMail> mails; // for "in your email" lines
  final NatraxComments comments;
  const _AttentionPanel({
    required this.attention,
    this.onOpenReconcile,
    required this.mails,
    required this.comments,
  });

  @override
  Widget build(BuildContext context) {
    final a = attention;
    final tone = a.concerns.isNotEmpty ? _C.red : _C.amber;
    final count = a.concerns.length + a.unrecorded.length;
    // Your replies show once per conversation, under the item from its
    // earliest email — the one they answered (a bill re-sent later in the
    // thread does not take them).
    final owner = <String, String>{};
    final firstAt = <String, DateTime>{};
    void claim(String item, NatraxMail m) {
      final k = m.threadKey;
      final at = firstAt[k];
      if (at == null || m.receivedAt.isBefore(at)) {
        firstAt[k] = m.receivedAt;
        owner[k] = item;
      }
    }

    for (final (i, c) in a.concerns.indexed) {
      claim('c$i', c.mail);
    }
    for (final (i, d) in a.unrecorded.indexed) {
      claim('d$i', d.mail);
    }
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tone.withAlpha(40), _C.card.withAlpha(225)],
          stops: const [0, 0.55],
        ),
        border: Border.all(color: tone.withAlpha(110)),
        boxShadow: [
          BoxShadow(color: tone.withAlpha(30), blurRadius: 28, offset: const Offset(0, 10)),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LayoutBuilder(builder: (context, k) {
          // Phones: the rupee total goes under the heading, not beside it.
          final narrow = k.maxWidth < 480;
          final stake = a.atStake <= 0
              ? null
              : Column(
                  crossAxisAlignment:
                      narrow ? CrossAxisAlignment.start : CrossAxisAlignment.end,
                  children: [
                    Text(_inr.format(a.atStake),
                        style: _t(20, w: FontWeight.w800, c: _C.red, h: 1.1)),
                    Text('billed above us', style: _t(11, c: _C.soft)),
                  ],
                );
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tone.withAlpha(40),
                border: Border.all(color: tone.withAlpha(120)),
              ),
              child: Icon(Icons.priority_high_rounded, color: tone, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Needs your attention · $count',
                    style: _t(16, w: FontWeight.w800, c: Colors.white)),
                const SizedBox(height: 3),
                Text('As found when each email arrived. Answer them on Reconcile '
                    '— invoices are uploaded there too.',
                    style: _t(12, c: _C.soft, h: 1.4)),
                if (narrow && stake != null) ...[
                  const SizedBox(height: 10),
                  stake,
                ],
              ]),
            ),
            if (!narrow && stake != null) ...[
              const SizedBox(width: 12),
              stake,
            ],
          ]);
        }),
        const SizedBox(height: 14),
        for (final (i, c) in a.concerns.indexed)
          _ConcernTile(
            concern: c.concern,
            source: 'From ${_sheetMonth(c.mail)} · emailed '
                '${_dayMonth.format(c.mail.receivedAt)} by ${c.mail.sender}',
            footer: _notes(
              CommentTarget.forConcern(c),
              NatraxMentions.forConcern(c.concern),
              c.mail,
              'YOUR REPLIES ON ${_sheetMonth(c.mail).toUpperCase()}',
              withReplies: owner[c.mail.threadKey] == 'c$i',
            ),
          ),
        for (final (i, d) in a.unrecorded.indexed)
          _DocLine(
            line: d.line,
            source: 'Emailed ${_dayMonth.format(d.mail.receivedAt)} by ${d.mail.sender}',
            footer: _notes(
              CommentTarget.forDoc(d.line, d.mail),
              NatraxMentions.forDoc(d.line),
              d.mail,
              'YOUR REPLIES ON THIS BILL',
              withReplies: owner[d.mail.threadKey] == 'd$i',
            ),
          ),
        if (onOpenReconcile != null) ...[
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: onOpenReconcile,
              style: FilledButton.styleFrom(
                backgroundColor: _C.cyan,
                foregroundColor: const Color(0xFF001A1C),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.fact_check_rounded, size: 18),
              label: Text('Open Reconcile', style: _t(13, w: FontWeight.w800, c: const Color(0xFF001A1C))),
            ),
          ),
        ],
      ]),
    );
  }

  static String _sheetMonth(NatraxMail m) {
    final d = DateTime.tryParse('${m.month}-01');
    return d == null ? 'NATRAX\'s sheet' : 'the ${DateFormat('MMMM yyyy').format(d)} sheet';
  }

  /// Your replies in the item's conversation (if this item carries them),
  /// then any other sentence of yours naming the item.
  Widget _notes(CommentTarget? target, RegExp? pattern, NatraxMail source,
      String repliesLabel, {required bool withReplies}) {
    final replies =
        withReplies ? NatraxMentions.replies(mails, source) : const <NatraxMention>[];
    final shown = {for (final r in replies) r.mail.id};
    return _ItemNotes(
      target: target,
      replies: replies,
      repliesLabel: repliesLabel,
      mentions: [
        for (final m in NatraxMentions.find(mails, pattern, max: 6))
          if (!shown.contains(m.mail.id)) m,
      ].take(3).toList(),
      comments: comments,
    );
  }
}

/// Under one attention item: what your own emails already said about it,
/// your comments, and a box to add one.
class _ItemNotes extends StatefulWidget {
  final CommentTarget? target;
  final List<NatraxMention> replies; // your replies in this conversation
  final String repliesLabel;
  final List<NatraxMention> mentions; // other sentences of yours naming it
  final NatraxComments comments;
  const _ItemNotes({
    required this.target,
    this.replies = const [],
    this.repliesLabel = 'YOUR REPLIES',
    required this.mentions,
    required this.comments,
  });

  @override
  State<_ItemNotes> createState() => _ItemNotesState();
}

class _ItemNotesState extends State<_ItemNotes> {
  final _ctrl = TextEditingController();
  bool _writing = false;
  bool _saving = false;
  bool _full = false; // replies shown in full, not clipped to 3 lines

  static const _clip = 3;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final t = widget.target;
    final add = widget.comments.onAdd;
    final text = _ctrl.text.trim();
    if (t == null || add == null || text.isEmpty || _saving) return;
    setState(() => _saving = true);
    final ok = await add(t, text);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) {
        _ctrl.clear();
        _writing = false;
      }
    });
  }

  Widget _row({
    required IconData icon,
    required Color color,
    required String head,
    required String text,
    bool quote = false,
    int? maxLines, // clipped with "…"; null = all of it, selectable
  }) =>
      Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
        decoration: BoxDecoration(
          color: color.withAlpha(14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withAlpha(50)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 14, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(head, style: _t(10.5, w: FontWeight.w700, c: color)),
              const SizedBox(height: 3),
              Builder(builder: (_) {
                final s = quote ? '“$text”' : text;
                final style = _t(12.5, c: _C.text, h: 1.45).copyWith(
                    fontStyle: quote ? FontStyle.italic : FontStyle.normal);
                return maxLines == null
                    ? SelectableText(s, style: style)
                    : Text(s, style: style, maxLines: maxLines, overflow: TextOverflow.ellipsis);
              }),
            ]),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final t = widget.target;
    final c = widget.comments;
    final list = t == null ? const <NatraxComment>[] : c.of(t);
    final canAdd = t != null && c.onAdd != null;
    final replies = widget.replies;
    if (replies.isEmpty && widget.mentions.isEmpty && list.isEmpty && !canAdd) {
      return const SizedBox.shrink();
    }
    final me = c.me?.toLowerCase();
    // Worth a toggle only if some reply is long enough to be clipped.
    final clipped = replies.any((r) => r.text.length > 140);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 10),
      Container(height: 1, color: Colors.white.withAlpha(16)),
      const SizedBox(height: 10),
      if (replies.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text('${widget.repliesLabel} · ${replies.length}',
              style: _t(10.5, w: FontWeight.w800, c: _C.cyan.withAlpha(200))),
        ),
        for (final r in replies)
          _row(
            icon: Icons.reply_rounded,
            color: _C.cyan,
            head: 'YOU · ${_dayMonth.format(r.mail.receivedAt)}',
            text: r.text,
            maxLines: _full ? null : _clip,
          ),
        if (clipped)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _full = !_full),
              style: TextButton.styleFrom(
                foregroundColor: _C.cyan,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(_full ? Icons.unfold_less_rounded : Icons.unfold_more_rounded, size: 16),
              label: Text(_full ? 'Show less' : 'Show full replies',
                  style: _t(12, w: FontWeight.w700, c: _C.cyan)),
            ),
          ),
        if (clipped) const SizedBox(height: 4),
      ],
      for (final m in widget.mentions)
        _row(
          icon: Icons.outbox_rounded,
          color: _C.cyan,
          head: 'IN YOUR EMAIL · ${_dayMonth.format(m.mail.receivedAt)}',
          text: m.text,
          quote: true,
        ),
      for (final n in list)
        _row(
          icon: Icons.chat_bubble_outline_rounded,
          color: _C.purple,
          head: '${n.by == null ? 'COMMENT' : (n.by!.toLowerCase() == me ? 'YOU' : n.by!)}'
              ' · ${DateFormat('d MMM, HH:mm').format(n.at)}',
          text: n.text,
        ),
      if (canAdd && !_writing)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _writing = true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFD8B4FE),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.add_comment_outlined, size: 16),
            label: Text(list.isEmpty ? 'Add a comment' : 'Add another comment',
                style: _t(12, w: FontWeight.w700, c: const Color(0xFFD8B4FE))),
          ),
        ),
      if (canAdd && _writing) ...[
        TextField(
          controller: _ctrl,
          autofocus: true,
          minLines: 1,
          maxLines: 4,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          style: _t(13),
          cursorColor: _C.purple,
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Your comment — e.g. "Asked NATRAX to take this off"',
            hintStyle: _t(12.5, c: _C.muted),
            filled: true,
            fillColor: Colors.black.withAlpha(60),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: _C.purple.withAlpha(90)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _C.purple),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                backgroundColor: _C.purple,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                minimumSize: Size.zero,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: _saving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check_rounded, size: 16),
              label: Text('Save', style: _t(12.5, w: FontWeight.w700, c: Colors.white)),
            ),
            TextButton(
              onPressed: _saving
                  ? null
                  : () => setState(() {
                        _writing = false;
                        _ctrl.clear();
                      }),
              child: Text('Cancel', style: _t(12.5, c: _C.soft)),
            ),
            Text('Also kept in the ${t.monthName} notes on Reconcile.',
                style: _t(10.5, c: _C.muted)),
          ],
        ),
      ],
    ]);
  }
}

/// One line NATRAX bill above us, with their figure against ours.
class _ConcernTile extends StatelessWidget {
  final Map<String, dynamic> concern;
  final String? source;
  final Widget? footer; // your emails and comments, on the attention panel
  const _ConcernTile({required this.concern, this.source, this.footer});

  @override
  Widget build(BuildContext context) {
    final c = concern;
    final theirs = (c['theirs'] as num?)?.toDouble() ?? 0;
    final ours = (c['ours'] as num?)?.toDouble() ?? 0;
    final extra = NatraxAttention.excess(c);
    final top = theirs > ours ? theirs : ours;
    final subtitle = '${c['subtitle'] ?? c['project'] ?? ''}'.trim();
    final icon = switch ('${c['stance'] ?? c['kind'] ?? ''}') {
      'notOurs' => Icons.block_rounded,
      'theirsOnly' => Icons.help_outline_rounded,
      _ => Icons.flag_rounded,
    };

    Widget bar(String who, double v, Color color) => Row(children: [
          SizedBox(width: 92, child: Text(who, style: _t(11, c: _C.soft))),
          Expanded(
            child: LayoutBuilder(builder: (context, k) {
              final f = top <= 0 ? 0.0 : (v / top).clamp(0.0, 1.0);
              return Stack(children: [
                Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: Colors.white.withAlpha(14),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                Container(
                  height: 6,
                  width: k.maxWidth * f,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ]);
            }),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 86,
            child: Text(_inr.format(v),
                textAlign: TextAlign.right,
                style: _t(11.5, w: FontWeight.w700, c: color)),
          ),
        ]);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: _C.red.withAlpha(14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _C.red.withAlpha(55)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: _C.red),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${c['title'] ?? ''}',
                  style: _t(13.5, w: FontWeight.w700, c: Colors.white)),
              if (subtitle.isNotEmpty)
                Text(subtitle, style: _t(11.5, c: _C.soft)),
            ]),
          ),
          if (extra > 0) ...[
            const SizedBox(width: 10),
            Text('+${_inr.format(extra)}',
                style: _t(15, w: FontWeight.w800, c: _C.red)),
          ],
        ]),
        if ('${c['why'] ?? ''}'.isNotEmpty) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Text('${c['why']}',
                style: _t(12, c: const Color(0xFFFFC4C4), h: 1.4)),
          ),
        ],
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(left: 28),
          child: Column(children: [
            bar('NATRAX billed', theirs, _C.amber),
            const SizedBox(height: 6),
            bar('Team entered', ours, const Color(0xFF7DD3FC)),
          ]),
        ),
        if (source != null) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Text(source!, style: _t(10.5, c: _C.muted)),
          ),
        ],
        if (footer != null)
          Padding(padding: const EdgeInsets.only(left: 28), child: footer!),
      ]),
    );
  }
}

/// An invoice or credit-note line from the automation, with a pill saying
/// whether TrackLog holds it.
class _DocLine extends StatelessWidget {
  final String line;
  final String? source;
  final Widget? footer; // your emails and comments, on the attention panel
  const _DocLine({required this.line, this.source, this.footer});

  @override
  Widget build(BuildContext context) {
    final held = NatraxText.inTrackLog(line) ?? false;
    final credit = line.startsWith('Credit note');
    final color = held ? _C.green : _C.amber;
    // On an invoice line the pill says it all; a credit note's last sentence
    // is about the invoice it reverses (and may say "reduce it"), so it stays.
    final text = credit
        ? line
        : line
            .replaceAll(RegExp(r'\s*(?:NOT yet|Already) recorded in TrackLog\.?'), '')
            .trim();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withAlpha(12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withAlpha(55)),
      ),
      child: LayoutBuilder(builder: (context, k) {
        // Phones: the pill sits under the text instead of squeezing it.
        final narrow = k.maxWidth < 440;
        final pill = _Pill(
          label: held ? 'IN TRACKLOG' : 'NOT IN TRACKLOG',
          color: color,
          icon: held ? Icons.check_rounded : Icons.close_rounded,
        );
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(credit ? Icons.currency_exchange_rounded : Icons.receipt_long_rounded,
                size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _money(text, _t(12.5, c: _C.text, h: 1.45)),
                if (source != null) ...[
                  const SizedBox(height: 4),
                  Text(source!, style: _t(10.5, c: _C.muted)),
                ],
                if (narrow) ...[const SizedBox(height: 8), pill],
              ]),
            ),
            if (!narrow) ...[const SizedBox(width: 10), pill],
          ]),
          if (footer != null)
            Padding(padding: const EdgeInsets.only(left: 28), child: footer!),
        ]);
      }),
    );
  }
}

// ─── Conversations ────────────────────────────────────────────────────────────

typedef _Tone = ({Color color, String? label, IconData icon, bool strong});

_Tone _toneOf(NatraxThread t) {
  final a = NatraxAttention.from(t.mails);
  final n = a.concerns.length;
  if (n > 0) {
    return (
      color: _C.red,
      label: '$n CONCERN${n == 1 ? '' : 'S'}',
      icon: Icons.report_gmailerrorred_rounded,
      strong: true,
    );
  }
  if (t.hasError) {
    return (color: _C.amber, label: "COULDN'T READ", icon: Icons.error_outline_rounded, strong: true);
  }
  if (a.unrecorded.isNotEmpty) {
    return (color: _C.amber, label: 'NOT IN TRACKLOG', icon: Icons.receipt_long_rounded, strong: true);
  }
  if (t.hasInvoice) {
    return (color: _C.blue, label: 'INVOICE · IN TRACKLOG', icon: Icons.receipt_long_rounded, strong: false);
  }
  if (t.hasSheet) {
    return (color: _C.green, label: 'NO CONCERNS', icon: Icons.verified_rounded, strong: false);
  }
  return (color: _C.cyan, label: null, icon: Icons.mail_outline_rounded, strong: false);
}

class _MonthHeader extends StatelessWidget {
  final String label;
  final List<NatraxThread> threads;
  const _MonthHeader({required this.label, required this.threads});

  @override
  Widget build(BuildContext context) {
    final emails = threads.fold<int>(0, (s, t) => s + t.mails.length);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 22, 0, 12),
      child: LayoutBuilder(builder: (context, c) => Row(children: [
        Text(label.toUpperCase(),
            style: _t(11.5, w: FontWeight.w800, c: _C.cyan, ls: 1.6)),
        const SizedBox(width: 12),
        Expanded(
          child: Container(
            height: 1,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                _C.cyan.withAlpha(90),
                _C.line.withAlpha(20),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 12),
        // Phones: the short form, so the month name keeps its room.
        Text(
            c.maxWidth < 440
                ? _plural(emails, 'email')
                : '${_plural(threads.length, 'conversation')} · '
                    '${_plural(emails, 'email')}',
            style: _t(11, c: _C.muted)),
      ])),
    );
  }
}

/// Cards hung on a vertical rail, one coloured node each.
class _Timeline extends StatelessWidget {
  final List<({Color color, Widget child})> items;
  const _Timeline({required this.items});

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      Positioned(
        left: 7,
        top: 10,
        bottom: 10,
        child: Container(
          width: 2,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [_C.cyan.withAlpha(80), _C.cyan.withAlpha(8)],
            ),
          ),
        ),
      ),
      Column(children: [
        for (final it in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF050811),
                    border: Border.all(color: it.color, width: 3),
                    boxShadow: [BoxShadow(color: it.color.withAlpha(110), blurRadius: 10)],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: it.child),
            ]),
          ),
      ]),
    ]);
  }
}

/// One conversation: headline, what the automation found, and — opened —
/// every email in it, newest first.
class NatraxThreadCard extends StatefulWidget {
  final NatraxThread thread;
  final bool open;
  final VoidCallback onToggle;
  final VoidCallback? onOpenReconcile;

  const NatraxThreadCard({
    super.key,
    required this.thread,
    required this.open,
    required this.onToggle,
    this.onOpenReconcile,
  });

  @override
  State<NatraxThreadCard> createState() => _NatraxThreadCardState();
}

class _NatraxThreadCardState extends State<NatraxThreadCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.thread;
    final open = widget.open;
    final tone = _toneOf(t);
    final attention = NatraxAttention.from(t.mails);
    final lit = _hover || open;

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(0, _hover && !open ? -2 : 0, 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tone.color.withAlpha(lit ? 34 : 20),
              _C.card.withAlpha(220),
              _C.card.withAlpha(235),
            ],
            stops: const [0, 0.4, 1],
          ),
          border: Border.all(
              color: tone.color.withAlpha(lit ? 130 : (tone.strong ? 95 : 45))),
          boxShadow: [
            BoxShadow(
              color: (tone.strong ? tone.color : Colors.black)
                  .withAlpha(_hover ? 45 : 22),
              blurRadius: _hover ? 26 : 14,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: widget.onToggle,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _head(t, tone, open),
                  ..._results(t, attention, open),
                  if (!open && t.results.isEmpty) _preview(t.latest),
                  if (!open) _attachmentStrip(t),
                ]),
              ),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final m in t.mails) _MessageTile(mail: m),
                ]),
              ),
            if (widget.onOpenReconcile != null &&
                (t.hasSheet || attention.unrecorded.isNotEmpty))
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 16, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: widget.onOpenReconcile,
                    style: TextButton.styleFrom(foregroundColor: _C.cyan),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                    label: Text('Open Reconcile',
                        style: _t(12.5, w: FontWeight.w700, c: _C.cyan)),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _head(NatraxThread t, _Tone tone, bool open) {
    final n = t.mails.length;
    final people = t.people;
    final who = people.length > 1
        ? '${people.first} +${people.length - 1}'
        : people.first;
    final from = _dayMonth.format(t.oldest.receivedAt);
    final to = _dayMonth.format(t.latest.receivedAt);
    final meta = n > 1
        ? '$who · $n emails · ${from == to ? from : '$from – $to'}'
        : '$who · ${DateFormat('d MMM yyyy, HH:mm').format(t.latest.receivedAt)}';

    final badge = tone.label == null
        ? null
        : _Pill(label: tone.label!, color: tone.color, icon: tone.icon);

    final chevron = AnimatedRotation(
      turns: open ? 0.5 : 0,
      duration: const Duration(milliseconds: 200),
      child: const Icon(Icons.expand_more_rounded, color: _C.muted, size: 20),
    );

    return LayoutBuilder(builder: (context, c) {
      // Phones: the title gets the width. The date is already in the line
      // under it, so the right-hand column shrinks to the arrow alone.
      final narrow = c.maxWidth < 520;
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Fixed width, so titles line up whether or not the "+n" tag shows.
        SizedBox(
          width: 42,
          child: _Avatar(name: t.latest.sender, extra: people.length - 1),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              t.title,
              maxLines: open ? null : (narrow ? 3 : 2),
              overflow: open ? null : TextOverflow.ellipsis,
              style: _t(15, w: FontWeight.w700, c: Colors.white, h: 1.3),
            ),
            const SizedBox(height: 4),
            Text(meta,
                maxLines: narrow ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: _t(11.5, c: _C.muted, h: 1.35)),
            if (narrow && badge != null) ...[
              const SizedBox(height: 8),
              badge,
            ],
          ]),
        ),
        const SizedBox(width: 8),
        if (narrow)
          chevron
        else
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (badge != null) ...[badge, const SizedBox(height: 8)],
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text(_when(t.latest.receivedAt), style: _t(11, c: _C.soft)),
              const SizedBox(width: 4),
              chevron,
            ]),
          ]),
      ]);
    });
  }

  /// What the automation found in this conversation. Folded: the sheet
  /// scorecard and invoice lines. Opened: the concerns too.
  List<Widget> _results(NatraxThread t, NatraxAttention attention, bool open) {
    final out = <Widget>[];
    final several = t.results.length > 1;
    for (final m in t.results) {
      if (several) {
        out.add(Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text('Email of ${_dayMonth.format(m.receivedAt)}',
              style: _t(10.5, w: FontWeight.w700, c: _C.muted, ls: 0.6)),
        ));
      }
      for (final line in m.summaryLines) {
        final sheet = SheetFigures.tryParse(line);
        if (sheet != null) {
          out.add(Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _SheetScore(sheet: sheet)));
        } else if (NatraxText.inTrackLog(line) != null) {
          out.add(Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _DocLine(line: line)));
        } else {
          out.add(Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _money(line, _t(12.5, c: _C.text, h: 1.45)),
          ));
        }
      }
      // An older sheet a newer one replaced has nothing open; say so rather
      // than repeat its concerns.
      final live = attention.concerns.where((c) => c.mail.id == m.id).toList();
      if (m.concerns.isNotEmpty && live.isEmpty) {
        out.add(Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('Replaced by a later sheet for the same month.',
              style: _t(11.5, c: _C.muted)),
        ));
      } else if (live.isNotEmpty && !open) {
        out.add(Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(children: [
            const Icon(Icons.flag_rounded, size: 14, color: _C.red),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                  '${_plural(live.length, 'concern')} — open to see '
                  '${live.length == 1 ? 'it' : 'them'}',
                  style: _t(12, w: FontWeight.w600, c: const Color(0xFFFF9A9A))),
            ),
          ]),
        ));
      } else if (live.isNotEmpty) {
        out.add(const SizedBox(height: 12));
        for (final c in live) {
          out.add(_ConcernTile(concern: c.concern));
        }
      }
    }
    return out;
  }

  Widget _preview(NatraxMail m) {
    final text = NatraxText.cleanBody(m.body).replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty) return const SizedBox.shrink();
    final base = _t(12.5, c: _C.soft, h: 1.45);
    return Padding(
      padding: const EdgeInsets.only(top: 10, left: 50),
      child: Text.rich(
        TextSpan(style: base, children: [
          if (m.isSent)
            TextSpan(
                text: 'You: ',
                style: base.copyWith(
                    fontWeight: FontWeight.w700, color: const Color(0xFF7DD3FC))),
          TextSpan(text: text),
        ]),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _attachmentStrip(NatraxThread t) {
    final names = <String>[];
    for (final m in t.mails) {
      for (final a in m.attachments) {
        final n = '${a['name'] ?? ''}'.trim();
        if (n.isNotEmpty && !names.contains(n)) names.add(n);
      }
    }
    if (names.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(spacing: 6, runSpacing: 6, children: [
        for (final n in names.take(3)) _AttachmentChip(name: n),
        if (names.length > 3)
          _Pill(label: '+${names.length - 3} MORE', color: _C.purple),
      ]),
    );
  }
}

/// A NATRAX sheet's headline: their total against ours, and how many lines
/// agreed.
class _SheetScore extends StatelessWidget {
  final SheetFigures sheet;
  const _SheetScore({required this.sheet});

  @override
  Widget build(BuildContext context) {
    final s = sheet;
    final top = s.natrax > s.ours ? s.natrax : s.ours;
    Widget metric(String label, String value, Color color) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: color.withAlpha(16),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withAlpha(50)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: _t(9.5, w: FontWeight.w700, c: color, ls: 1)),
            const SizedBox(height: 4),
            Text(value, style: _t(16, w: FontWeight.w800, c: Colors.white)),
          ]),
        );
    Widget bar(double v, Color color) => LayoutBuilder(
          builder: (context, k) => Stack(children: [
            Container(
              height: 5,
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(12),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Container(
              height: 5,
              width: top <= 0 ? 0 : k.maxWidth * (v / top).clamp(0.0, 1.0),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ]),
        );

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(45),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _C.line.withAlpha(35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.table_chart_rounded, size: 15, color: _C.green),
          const SizedBox(width: 6),
          Expanded(
            child: Text(s.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _t(12, w: FontWeight.w700, c: _C.text)),
          ),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          metric('NATRAX BILLED', _inr.format(s.natrax), _C.amber),
          metric('TEAM ENTERED', _inr.format(s.ours), const Color(0xFF7DD3FC)),
          if (s.matched != null) metric('MATCHED', '${s.matched}', _C.green),
          if (s.inOurFavour != null)
            metric('IN OUR FAVOUR', '${s.inOurFavour}', _C.cyan),
        ]),
        const SizedBox(height: 10),
        bar(s.natrax, _C.amber),
        const SizedBox(height: 4),
        bar(s.ours, const Color(0xFF7DD3FC)),
        if (s.note.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(s.note, style: _t(12, c: _C.amber, h: 1.4)),
        ],
      ]),
    );
  }
}

/// One email inside an opened conversation.
class _MessageTile extends StatelessWidget {
  final NatraxMail mail;
  const _MessageTile({required this.mail});

  @override
  Widget build(BuildContext context) {
    final m = mail;
    final body = NatraxText.cleanBody(m.body);
    final translated = NatraxText.hasHindi(m.subject);
    String people(List<String> l) =>
        l.length <= 2 ? l.join(', ') : '${l.take(2).join(', ')} +${l.length - 2}';

    const sky = Color(0xFF7DD3FC);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        // Our own emails tinted, so the two sides of a thread read apart.
        color: m.isSent ? sky.withAlpha(14) : Colors.black.withAlpha(55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: m.isSent ? sky.withAlpha(60) : _C.line.withAlpha(30)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _Avatar(name: m.sender, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(m.who, style: _t(13, w: FontWeight.w700, c: Colors.white)),
                  if (m.isSent)
                    const _Pill(
                        label: 'SENT BY YOU', color: sky, icon: Icons.outbox_rounded),
                ],
              ),
              Text(m.fromEmail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _t(11, c: _C.muted)),
            ]),
          ),
          Text(DateFormat('d MMM, HH:mm').format(m.receivedAt),
              style: _t(11, c: _C.soft)),
        ]),
        if (m.to.isNotEmpty || m.cc.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            [
              if (m.to.isNotEmpty) 'To ${people(m.to)}',
              if (m.cc.isNotEmpty) 'Cc ${people(m.cc)}',
            ].join('   ·   '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _t(11, c: _C.muted),
          ),
        ],
        if (translated) ...[
          const SizedBox(height: 6),
          Text('Subject: ${NatraxText.cleanSubject(m.subject)}',
              style: _t(11, c: _C.muted)),
        ],
        const SizedBox(height: 10),
        if (body.isEmpty)
          Text('(no text — attachments only)', style: _t(12, c: _C.muted))
        else
          SelectableText(body, style: _t(12.5, c: _C.text, h: 1.55)),
        if (m.attachments.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final a in m.attachments) _AttachmentChip(name: '${a['name'] ?? ''}'),
          ]),
        ],
      ]),
    );
  }
}

// ─── Small parts ──────────────────────────────────────────────────────────────

class _Avatar extends StatelessWidget {
  final String name;
  final double size;
  final int extra;
  const _Avatar({required this.name, this.size = 38, this.extra = 0});

  @override
  Widget build(BuildContext context) {
    final seed = name.toLowerCase().codeUnits.fold<int>(0, (s, c) => s + c);
    final color = _C.avatars[seed % _C.avatars.length];
    final circle = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withAlpha(90), color.withAlpha(30)],
        ),
        border: Border.all(color: color.withAlpha(140)),
      ),
      child: Text(NatraxText.initials(name),
          style: _t(size * 0.36, w: FontWeight.w800, c: Colors.white)),
    );
    if (extra <= 0) return circle;
    return SizedBox(
      width: size + 4,
      height: size + 4,
      child: Stack(children: [
        circle,
        Positioned(
          right: 0,
          bottom: 0,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: const Color(0xFF050811),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _C.line.withAlpha(120)),
            ),
            child: Text('+$extra', style: _t(9, w: FontWeight.w800, c: _C.text)),
          ),
        ),
      ]),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;
  const _Pill({required this.label, required this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(30),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(110)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _t(10, w: FontWeight.w800, c: color, ls: 0.8)),
        ),
      ]),
    );
  }
}

class _AttachmentChip extends StatelessWidget {
  final String name;
  const _AttachmentChip({required this.name});

  @override
  Widget build(BuildContext context) {
    final lower = name.toLowerCase();
    final (icon, color) = lower.endsWith('.pdf')
        ? (Icons.picture_as_pdf_rounded, const Color(0xFFFF8A8A))
        : (lower.endsWith('.xlsx') || lower.endsWith('.xlsm') || lower.endsWith('.xls'))
            ? (Icons.table_chart_rounded, _C.green)
            : (Icons.attach_file_rounded, _C.purple);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withAlpha(18),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withAlpha(50)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 5),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _t(11, c: _C.text)),
        ),
      ]),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  const _FilterPill({
    required this.label,
    required this.count,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
          decoration: BoxDecoration(
            color: selected ? color.withAlpha(40) : _C.card.withAlpha(200),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
                color: selected ? color.withAlpha(150) : _C.line.withAlpha(70)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(label,
                style: _t(12.5,
                    w: selected ? FontWeight.w700 : FontWeight.w500,
                    c: selected ? color : _C.soft)),
            const SizedBox(width: 7),
            Container(
              constraints: const BoxConstraints(minWidth: 20),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: (selected ? color : _C.line).withAlpha(selected ? 60 : 35),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('$count',
                  textAlign: TextAlign.center,
                  style: _t(10.5,
                      w: FontWeight.w800, c: selected ? Colors.white : _C.soft)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _FadeSlideIn extends StatelessWidget {
  final int index;
  final Widget child;
  const _FadeSlideIn({required this.index, required this.child});

  @override
  Widget build(BuildContext context) {
    final delay = 60 * index.clamp(0, 10);
    final total = 380 + delay;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(delay / total, 1, curve: Curves.easeOutCubic),
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, (1 - v) * 14), child: child),
      ),
      child: child,
    );
  }
}

class _LoadingBlock extends StatefulWidget {
  const _LoadingBlock();
  @override
  State<_LoadingBlock> createState() => _LoadingBlockState();
}

class _LoadingBlockState extends State<_LoadingBlock>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget box(double h) => Container(
          height: h,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: _C.card.withAlpha(200),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _C.line.withAlpha(40)),
          ),
        );
    return FadeTransition(
      opacity: Tween(begin: 0.45, end: 1.0).animate(_c),
      child: Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(children: [box(96), box(120), box(84), box(84)]),
      ),
    );
  }
}
