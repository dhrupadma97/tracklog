// The reading rules behind Updates → NATRAX Mail. Made-up data only: the
// repo is public and real NATRAX correspondence must not land in it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/project_updates_screen/natrax_mail_feed.dart';

NatraxMail mail(
  String id,
  DateTime at, {
  String subject = 'Test',
  String kind = 'general',
  String status = 'logged',
  String? month,
  String summary = '',
  List<Map<String, dynamic>> concerns = const [],
  String from = 'Test Sender',
  String body = '',
}) =>
    NatraxMail(
      id: id,
      receivedAt: at,
      fromName: from,
      fromEmail: 'test.sender@natrax.in',
      subject: subject,
      body: body,
      kind: kind,
      status: status,
      month: month,
      summary: summary,
      concerns: concerns,
      attachments: const [],
    );

void main() {
  layoutTests();

  group('subjects', () {
    test('stacked RE / FW / EXT tags come off', () {
      expect(NatraxText.cleanSubject('RE: [EXT] RE: New workshop space'),
          'New workshop space');
      expect(NatraxText.cleanSubject('FW: (EXT) Fwd:  Track   booking'),
          'Track booking');
      expect(NatraxText.cleanSubject('Re: Rental'), 'Rental');
      expect(NatraxText.cleanSubject('Reply needed'), 'Reply needed');
      expect(NatraxText.cleanSubject('   '), '(no subject)');
    });

    test('the Hindi bill subject reads in English', () {
      expect(
          NatraxText.readableSubject(
              '[EXT] बिल संख्या INV/26-27/123  दिनांक 01/01/2026 की सॉफ्ट कॉपी'),
          'Bill no. INV/26-27/123 dated 01/01/2026 — soft copy');
      expect(
          NatraxText.readableSubject(
              'RE: [EXT] बिल संख्या INV/26-27/1 और 2 दिनांक 01/01/2026 की सॉफ्ट कॉपी'),
          'Bill no. INV/26-27/1 & 2 dated 01/01/2026 — soft copy');
      expect(NatraxText.hasHindi('बिल संख्या'), isTrue);
      expect(NatraxText.hasHindi('Bill no.'), isFalse);
    });
  });

  test('body: warning banner, long links and blank runs go', () {
    const raw = 'WARNING: This is an EXTERNAL email. THINK before you open '
        'attachments, click links or respond. USE the Outlook button to '
        'REPORT suspicious email.\t \r\nHi team\r\n\r\n\r\n\r\n\tPlease see '
        'the sheet.\r\nSent from Outlook <https://nam12.safelinks.protection.'
        'outlook.com/?url=https%3A%2F%2Fexample.com%2Fsome-long-path&data=00>\r\n'
        'Short https://natrax.in kept';
    expect(
        NatraxText.cleanBody(raw),
        'Hi team\n\nPlease see the sheet.\nSent from Outlook (link)\n'
        'Short https://natrax.in kept');
  });

  test('invoice lines: recorded, not recorded, or not an invoice line', () {
    expect(NatraxText.inTrackLog('Invoice INV/1/2. NOT yet recorded in TrackLog.'), isFalse);
    expect(NatraxText.inTrackLog('Credit note against invoice INV/1/2. '
        'That invoice is NOT recorded in TrackLog.'), isFalse);
    expect(NatraxText.inTrackLog('Invoice INV/1/2. Already recorded in TrackLog.'), isTrue);
    expect(NatraxText.inTrackLog('Credit note against invoice INV/1/2. That '
        'invoice is recorded in TrackLog — reduce it by this credit.'), isTrue);
    expect(NatraxText.inTrackLog('Some sheet: NATRAX ₹1 vs our record ₹1.'), isNull);
    expect(NatraxText.documentKey('Invoice INV/26-27/123 for May'), 'invoice INV/26-27/123');
    expect(NatraxText.documentKey('Credit note for ₹5 against invoice INV/26-27/9.'),
        'credit INV/26-27/9');
  });

  // The ingest writes these sentences; the page reads them. If this fails,
  // the ingest's wording changed and natrax_mail_feed.dart must follow.
  test('the phrases read here are the ones tool/natrax_ingest.dart writes', () {
    final src = File('tool/natrax_ingest.dart').readAsStringSync();
    for (final p in [
      'NOT yet recorded in TrackLog.',
      'Already recorded in TrackLog.',
      'That invoice is NOT recorded in TrackLog.',
      'That invoice is recorded in TrackLog',
      "'Credit note\$money against invoice",
      'sheet\$ref: NATRAX',
      "vs our '",
      "'record \${_inr.format(o.oursMoney)}. '",
      "matched, \${favour.length} in our favour.",
    ]) {
      expect(src, contains(p), reason: 'ingest no longer writes: $p');
    }
  });

  test('sheet figures come back out of the summary line', () {
    final s = SheetFigures.tryParse(
        'May 2026 sheet NAT/1: NATRAX ₹1,23,456 vs our record ₹2,00,000. '
        '1 concern (₹10,000 above our record). 7 matched, 2 in our favour. '
        'May 2026 is already settled.')!;
    expect(s.label, 'May 2026 sheet NAT/1');
    expect(s.natrax, 123456);
    expect(s.ours, 200000);
    expect(s.matched, 7);
    expect(s.inOurFavour, 2);
    expect(s.note, 'May 2026 is already settled.');
    expect(SheetFigures.tryParse('Invoice INV/1/2, total ₹5.'), isNull);
  });

  test('initials', () {
    expect(NatraxText.initials('Test Sender'), 'TS');
    expect(NatraxText.initials('test.sender@natrax.in'), 'TS');
    expect(NatraxText.initials('Solo'), 'S');
    expect(NatraxText.initials(''), '?');
  });

  test('replies fold into one conversation, newest first', () {
    final threads = NatraxThread.group([
      mail('a', DateTime(2026, 5, 1), subject: '[EXT] Workshop'),
      mail('b', DateTime(2026, 5, 9), subject: 'RE: [EXT] RE: Workshop'),
      mail('c', DateTime(2026, 5, 5), subject: 'Bill'),
      mail('d', DateTime(2026, 5, 3), subject: 'FW: [EXT] Workshop'),
    ]);
    expect(threads.map((t) => t.mails.map((m) => m.id).join()), ['bda', 'c']);
    expect(threads.first.title, 'Workshop');
  });

  group('attention', () {
    Map<String, dynamic> concern(double theirs, double ours) =>
        {'title': 'x', 'theirs': theirs, 'ours': ours};

    test('a re-sent sheet for the same month replaces the earlier one', () {
      final a = NatraxAttention.from([
        mail('old', DateTime(2026, 6, 1),
            kind: 'utilisation', status: 'concerns', month: '2026-05',
            concerns: [concern(100, 0), concern(50, 0)]),
        mail('new', DateTime(2026, 6, 9),
            kind: 'utilisation', status: 'concerns', month: '2026-05',
            concerns: [concern(30, 10)]),
        mail('apr', DateTime(2026, 5, 2),
            kind: 'utilisation', status: 'concerns', month: '2026-04',
            concerns: [concern(5, 1)]),
      ]);
      expect(a.concerns.map((c) => c.mail.id), ['new', 'apr']);
      expect(a.atStake, 20 + 4);
    });

    test('NATRAX billing less adds nothing to the sum at stake', () {
      expect(NatraxAttention.excess(concern(10, 40)), 0);
      expect(NatraxAttention.excess(concern(40, 10)), 30);
    });

    test('a later "already recorded" settles an earlier "not recorded"', () {
      final a = NatraxAttention.from([
        mail('first', DateTime(2026, 6, 1),
            kind: 'invoice',
            summary: 'Invoice INV/26-27/5 for May. NOT yet recorded in TrackLog.\n'
                'Credit note for ₹9 against invoice INV/26-27/4. '
                'That invoice is NOT recorded in TrackLog.'),
        mail('again', DateTime(2026, 6, 7),
            kind: 'invoice',
            summary: 'Invoice INV/26-27/5 for May. Already recorded in TrackLog.'),
      ]);
      expect(a.documentsRead, 2);
      expect(a.unrecorded.map((d) => d.line),
          [startsWith('Credit note for ₹9')]);
    });
  });
}

// ─── Layout ──────────────────────────────────────────────────────────────────
// Debug-mode layout at phone and desktop widths: any overflow fails here,
// where the release web build would hide it.

List<NatraxMail> sampleFeed() => [
      mail('w1', DateTime(2026, 5, 2, 9, 30),
          subject: '[EXT] RE: A rather long subject about the workshop space '
              'and the network connection for the event area',
          from: 'Test Sender',
          body: 'WARNING: This is an EXTERNAL email. THINK first.\r\nDear Sir,'
              '\r\n\r\nPlease see below.\r\n\r\nRegards,\r\nTest Sender'),
      mail('w2', DateTime(2026, 5, 9, 14, 6),
          subject: 'RE: [EXT] RE: A rather long subject about the workshop '
              'space and the network connection for the event area',
          from: 'Another Person'),
      mail('b1', DateTime(2026, 5, 6, 15, 16),
          kind: 'invoice',
          status: 'invoice',
          month: '2026-04',
          subject: 'RE: [EXT] बिल संख्या INV/26-27/1 और 2 दिनांक 01/05/2026 की सॉफ्ट कॉपी',
          summary: 'Invoice INV/26-27/3 for April 2026, PO 1234567890, total '
              '₹1,00,000. NOT yet recorded in TrackLog.\nCredit note for '
              '₹5,000 against invoice INV/26-27/2. That invoice is NOT '
              'recorded in TrackLog.'),
      mail('s1', DateTime(2026, 5, 3, 7, 21),
          kind: 'utilisation',
          status: 'concerns',
          month: '2026-04',
          subject: '[EXT] Re: April Track utilisation 2026',
          summary: 'April 2026 sheet NAT/USAGE/26-27/01: NATRAX ₹10,00,000 vs '
              'our record ₹12,00,000. 2 concerns (₹11,61,000 above our '
              'record). 9 matched, 3 in our favour.',
          concerns: [
            {
              'title': '8 Apr · T1 · High Speed Track',
              'subtitle': 'A Long Programme Name PoC',
              'stance': 'theirsOnly',
              'theirs': 1050000,
              'ours': 0,
              'why': 'On NATRAX\'s sheet but not in TrackLog — missing entry, '
                  'or not ours?',
            },
            {
              'title': 'Some vehicle — not ours',
              'subtitle': 'BUK/26-27/00001',
              'stance': 'notOurs',
              'theirs': 111000,
              'ours': 0,
              'why': 'Billed to Goodyear for a vehicle that is not ours.',
            },
          ]),
    ];

void layoutTests() {
  for (final width in [320.0, 360.0, 412.0, 1100.0]) {
    testWidgets('feed lays out without overflow at ${width.toInt()} px',
        (tester) async {
      tester.view.physicalSize = Size(width, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final mails = sampleFeed();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(children: [
                NatraxMailFeed(mails: mails, onOpenReconcile: () {}),
                for (final t in NatraxThread.group(mails))
                  NatraxThreadCard(
                      thread: t, open: true, onToggle: () {}, onOpenReconcile: () {}),
              ]),
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      expect(find.text('Needs your attention · 4'), findsOneWidget);
    });
  }
}
