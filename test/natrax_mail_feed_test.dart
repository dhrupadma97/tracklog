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
  String fromEmail = 'test.sender@natrax.in',
  String body = '',
}) =>
    NatraxMail(
      id: id,
      receivedAt: at,
      fromName: from,
      fromEmail: fromEmail,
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
  sentAndCommentTests();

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
              'date': '2026-04-08',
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
      mail('me1', DateTime(2026, 5, 10, 9, 0),
          subject: 'Re: [EXT] Re: April Track utilisation 2026',
          from: 'Me',
          fromEmail: 'me@example.com',
          body: 'Dear Sir,\nWe did not use the track on 8th April, please '
              'check your gate log and take that line off the sheet. Some '
              'vehicle is not ours either.\nAlso please hold invoice '
              'INV/26-27/3 until the sheet is revised.\nRegards'),
      // The bill re-sent later in the same conversation: its line comes first
      // on the panel, but your reply answered b1 and stays under b1's line.
      mail('b2', DateTime(2026, 5, 8, 10, 0),
          kind: 'invoice',
          status: 'invoice',
          month: '2026-04',
          subject: 'RE: [EXT] बिल संख्या INV/26-27/1 और 2 दिनांक 01/05/2026 की सॉफ्ट कॉपी',
          summary: 'Invoice INV/26-27/9 for April 2026, PO 1234567890, total '
              '₹90,000. NOT yet recorded in TrackLog.'),
      mail('me2', DateTime(2026, 5, 7, 11, 0),
          subject: 'Re: [EXT] बिल संख्या INV/26-27/1 और 2 दिनांक 01/05/2026 की सॉफ्ट कॉपी',
          from: 'Me',
          fromEmail: 'me@example.com',
          body: 'Hi Sir,\nWe checked both invoices against our record.\nFood coupons'
              '\n10 Nos\n12 Nos\nThe invoice shows 12 food coupons while only 10 '
              'are ours; please revise it and re-share the invoice. Until then we '
              'are unable to accept it.\nRegards\nMe\nSome Team, Some Company'),
    ];

NatraxComments sampleComments() => NatraxComments(
      me: 'me@example.com',
      onAdd: (_, __) async => true,
      byKey: {
        '2026-04|Some vehicle — not ours': [
          NatraxComment(
            id: 'c1',
            month: '2026-04',
            label: 'Some vehicle — not ours',
            text: 'Told them on the phone too; they agreed to remove it from '
                'the next revision of the sheet.',
            by: 'me@example.com',
            at: DateTime(2026, 5, 11, 15, 30),
          ),
        ],
      },
    );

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
                NatraxMailFeed(
                    mails: mails, onOpenReconcile: () {}, comments: sampleComments()),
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
      expect(find.text('Needs your attention · 5'), findsOneWidget);
      // Your replies, once per conversation: under the first line of the
      // April sheet, and under the bill email they answered (b1's first line,
      // not the re-sent b2 listed above it).
      expect(find.text('YOUR REPLIES ON THE APRIL 2026 SHEET · 1'), findsOneWidget);
      expect(find.text('YOUR REPLIES ON THIS BILL · 1'), findsOneWidget);
      double y(Finder f) => tester.getTopLeft(f.first).dy;
      final billReplies = y(find.text('YOUR REPLIES ON THIS BILL · 1'));
      expect(billReplies, greaterThan(y(find.textContaining('Invoice INV/26-27/9 for April'))));
      expect(billReplies, greaterThan(y(find.textContaining('Invoice INV/26-27/3 for April'))));
      expect(billReplies, lessThan(y(find.textContaining('Credit note for ₹5,000'))));
      // Sentences naming an item, from an email not already shown as a reply
      // there: the vehicle, and the invoice (named in the sheet reply).
      expect(find.textContaining('IN YOUR EMAIL'), findsNWidgets(2));
      expect(find.textContaining('Told them on the phone too'), findsOneWidget);
      expect(find.text('SENT BY YOU'), findsNWidgets(2));

      // Long replies clip to three lines; opening them in full still fits.
      expect(find.text('Show full replies'), findsNWidgets(2));
      await tester.ensureVisible(find.text('Show full replies').first);
      await tester.tap(find.text('Show full replies').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Show less'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Open a comment box: still no overflow with the field and buttons.
      await tester.ensureVisible(find.text('Add a comment').first);
      await tester.tap(find.text('Add a comment').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Save'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

void sentAndCommentTests() {
  NatraxMail mine(String id, DateTime at, String body) => mail(id, at,
      subject: 'Re: [EXT] Something', from: 'Me', fromEmail: 'me@example.com',
      body: body);

  test('our own emails are told from NATRAX\'s by the sender domain', () {
    expect(mail('a', DateTime(2026)).isSent, isFalse);
    expect(mail('b', DateTime(2026), fromEmail: 'x@mail.natrax.in').isSent, isFalse);
    expect(mine('c', DateTime(2026), '').isSent, isTrue);
    expect(mine('c', DateTime(2026), '').who, 'You');
  });

  test('a comment is a tagged month note and reads back; plain notes do not', () {
    const t = CommentTarget('2026-05', 'Some vehicle — not ours');
    expect(t.tag('  Asked them to remove it '),
        '[Some vehicle — not ours] Asked them to remove it');
    final c = NatraxComment.tryParse({
      'id': '1',
      'month': '2026-05',
      'note': t.tag('Asked them to remove it\nand to resend the sheet'),
      'created_by': 'me@example.com',
      'created_at': '2026-06-01T10:00:00Z',
    })!;
    expect(c.key, t.key);
    expect(c.text, 'Asked them to remove it\nand to resend the sheet');
    expect(NatraxComment.tryParse({'id': '2', 'month': '2026-05', 'note': 'A call with NATRAX'}),
        isNull);
    expect(t.monthName, 'May 2026');
  });

  test('comment targets: concern by title and sheet month, document by number', () {
    final sheet = mail('s', DateTime(2026, 6, 3), kind: 'utilisation', month: '2026-05');
    final c = CommentTarget.forConcern(
        (concern: {'title': '8 May · T1 · High Speed Track'}, mail: sheet))!;
    expect(c.key, '2026-05|8 May · T1 · High Speed Track');
    final inv = mail('i', DateTime(2026, 6, 9), kind: 'invoice');
    expect(CommentTarget.forDoc('Invoice INV/26-27/5 for May.', inv)!.key,
        '2026-06|Invoice INV/26-27/5');
    expect(CommentTarget.forDoc('Credit note for ₹9 against invoice INV/26-27/4.', inv)!.label,
        'Credit note on INV/26-27/4');
  });

  group('what your emails already said', () {
    test('a dated line matches the date however it is written', () {
      final p = NatraxMentions.forConcern(
          {'title': '8 Sep · T1 · High Speed Track', 'date': '2026-09-08'})!;
      for (final s in ['We did not run on 8 Sep.', 'the 8th Sept booking',
          'on 08/09 only', 'On 08-Sep-2026 we', 'dated 8.9.2026']) {
        expect(p.hasMatch(s), isTrue, reason: s);
      }
      for (final s in ['on 18 Sep', 'on 8 Oct', '28/09', 'total 8,900']) {
        expect(p.hasMatch(s), isFalse, reason: s);
      }
    });

    test('a vehicle that is not ours matches by name or booking number', () {
      final p = NatraxMentions.forConcern({
        'title': 'Swift — not ours',
        'subtitle': 'BUK/26-27/00042',
        'stance': 'notOurs',
      })!;
      expect(p.hasMatch('The Swift is not our vehicle'), isTrue);
      expect(p.hasMatch('booking 42 is not ours'), isFalse); // too short to trust
      final q = NatraxMentions.forConcern({
        'title': 'Swift — not ours',
        'subtitle': 'BUK/26-27/01234',
        'stance': 'notOurs',
      })!;
      expect(q.hasMatch('booking 1234 is not ours'), isTrue);
      expect(q.hasMatch('booking 01234 is not ours'), isTrue);
    });

    test('an invoice matches by its number beside invoice / bill / INV', () {
      final p = NatraxMentions.forDoc('Invoice INV/26-27/123 for May, total ₹5.')!;
      for (final s in ['Please hold INV/26-27/123', 'invoice no. 123 is wrong',
          'Bill 123 received']) {
        expect(p.hasMatch(s), isTrue, reason: s);
      }
      expect(p.hasMatch('Total ₹4,07,123 paid'), isFalse);
      final c = NatraxMentions.forDoc(
          'Credit note for ₹9 against invoice INV/26-27/77. That invoice is NOT recorded in TrackLog.')!;
      expect(c.hasMatch('Thanks for the credit note on 77'), isTrue);
    });

    test('a reply reads as what you wrote: no greeting, table cells or signature', () {
      expect(
          NatraxMentions.gist('Hi @Some Person <mailto:some.person@example.com> ,\n'
              'We reviewed invoice 123 against the sheet.\nDescription\nOur usage\n'
              '12 Hrs\nTrack hours (T9)\nTo be corrected\n10.5 units\n'
              '1.\n\tFood coupons: the invoice shows 12, only 10 are ours.\n'
              'Thank you sir for the quick action.\n'
              'Regards,\nSome Name\nSome Team | Some Company Ltd'),
          'We reviewed invoice 123 against the sheet. Food coupons: the invoice '
          'shows 12, only 10 are ours. Thank you sir for the quick action.');
      expect(NatraxMentions.gist('Dear Sir,\nNot ours.\nThanks'), 'Not ours.');
      expect(NatraxMentions.gist('Sent from Outlook for Android'), '');
    });

    test('replies: yours, in the item\'s conversation, after NATRAX wrote, oldest first', () {
      NatraxMail reply(String id, DateTime at, String subject, String body) => mail(id, at,
          subject: subject, from: 'Me', fromEmail: 'me@example.com', body: body);
      final bill = mail('bill', DateTime(2026, 6, 2, 10), subject: '[EXT] Bill INV/26-27/5 soft copy');
      final r = NatraxMentions.replies([
        reply('early', DateTime(2026, 6, 1), 'Bill INV/26-27/5 soft copy',
            'Please send the May bill soon.'),
        bill,
        reply('second', DateTime(2026, 6, 4), 'Re: [EXT] Bill INV/26-27/5 soft copy',
            'Ok. Please share the updated invoice.'),
        reply('first', DateTime(2026, 6, 3), 'RE: [EXT] RE: Bill INV/26-27/5 soft copy',
            'Dear Sir,\nThe coupons are 10, not 12. Please revise it.\nRegards'),
        reply('other', DateTime(2026, 6, 5), 'Re: [EXT] Workshop',
            'The workshop needs cleaning today please.'),
        mail('theirs', DateTime(2026, 6, 6), subject: 'RE: [EXT] Bill INV/26-27/5 soft copy',
            body: 'Revised bill attached for you.'),
      ], bill);
      expect(r.map((x) => x.mail.id), ['first', 'second']);
      expect(r.first.text, 'The coupons are 10, not 12. Please revise it.');
    });

    test('only our own emails count, newest first, one sentence each', () {
      final p = NatraxMentions.forDoc('Invoice INV/26-27/123 for May.');
      final found = NatraxMentions.find([
        mail('n', DateTime(2026, 6, 5), body: 'Invoice 123 attached.'), // NATRAX's
        mine('old', DateTime(2026, 6, 1), 'Hi. Invoice 123 is on hold. Thanks'),
        mine('new', DateTime(2026, 6, 8), 'Dear Sir,\nPlease revise bill 123 as discussed.\nRegards'),
      ], p);
      expect(found.map((f) => f.mail.id), ['new', 'old']);
      expect(found.map((f) => f.text),
          ['Please revise bill 123 as discussed.', 'Invoice 123 is on hold.']);
    });
  });
}
