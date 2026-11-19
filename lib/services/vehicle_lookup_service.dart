import 'package:dio/dio.dart';

/// What could be found about a vehicle online.
class VehicleFacts {
  final String title;
  final String description;
  final String summary;
  final String? imageUrl;
  final String? sourceUrl;
  final String vehicleType;

  /// 'bev' or 'ice'.
  final String powertrain;

  /// Up to three short chips for the card.
  final List<String> specs;

  /// Longer facts, one per line, for the card's hover panel.
  final List<String> details;

  const VehicleFacts({
    required this.title,
    required this.description,
    required this.summary,
    required this.vehicleType,
    required this.powertrain,
    this.imageUrl,
    this.sourceUrl,
    this.specs = const [],
    this.details = const [],
  });
}

/// Looks a vehicle up on Wikipedia: its summary, picture and the facts in
/// its infobox — engine or battery, transmission, power, layout.
///
/// Wikipedia because its API answers a browser directly (CORS, no key) and
/// its car articles carry a structured infobox. What comes back is a
/// starting point, shown in the form to be checked and edited before it is
/// saved — not a source of record. Only the vehicle's name is sent.
class VehicleLookupService {
  const VehicleLookupService._();

  static final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
  ));

  static const _api = 'https://en.wikipedia.org/w/api.php';

  /// Null when nothing usable was found.
  static Future<VehicleFacts?> lookup(String vehicle) async {
    final q = vehicle.trim();
    if (q.isEmpty) return null;
    final found = await _bestTitle(q);
    if (found == null) return null;
    String title = found;
    var (s, wikitext) = await _fetch(title);

    // An EV with its own article: the model's page says so with a "Main
    // article" link in its EV section ("Tata Harrier.ev" → Tata Harrier EV).
    if (wantsElectric(q)) {
      final evSection = section(wikitext, wantsElectric);
      final main = evSection == null ? null : mainArticle(evSection);
      if (main != null && main.toLowerCase() != title.toLowerCase()) {
        try {
          final (s2, w2) = await _fetch(main);
          if (w2.isNotEmpty) {
            title = main;
            s = s2;
            wikitext = w2;
          }
        } catch (_) {
          // Keep the model's page.
        }
      }
    }

    return fromArticle(
      query: q,
      wikitext: wikitext,
      title: (s['title'] as String?) ?? title,
      description: (s['description'] as String?) ?? '',
      extract: (s['extract'] as String?) ?? '',
      imageUrl: ((s['originalimage'] as Map?)?['source'] as String?) ??
          ((s['thumbnail'] as Map?)?['source'] as String?),
      sourceUrl: (((s['content_urls'] as Map?)?['desktop'] as Map?)?['page'] as String?),
    );
  }

  /// An article's summary and its whole wikitext — not just the lead: a page
  /// like "Tata Sierra" puts the 1991 car's box first and the 2025 car's,
  /// and the EV's prose, further down (19 Nov 2026: "TATA SIERRA EV 2026"
  /// came back as the 1991 SUV).
  static Future<(Map<String, dynamic>, String)> _fetch(String title) async {
    final summary = await _dio.get<Map<String, dynamic>>(
      'https://en.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent(title.replaceAll(' ', '_'))}',
    );
    var wikitext = '';
    try {
      final parse = await _dio.get<Map<String, dynamic>>(_api, queryParameters: {
        'action': 'parse',
        'page': title,
        'prop': 'wikitext',
        'redirects': '1',
        'format': 'json',
        'origin': '*',
      });
      wikitext = (((parse.data?['parse'] as Map?)?['wikitext'] as Map?)?['*'] as String?) ?? '';
    } catch (_) {
      // The summary alone is still worth having.
    }
    return (summary.data ?? const <String, dynamic>{}, wikitext);
  }

  /// The article a section points to with {{Main|…}}.
  static String? mainArticle(String sectionText) => RegExp(
          r'\{\{\s*main(?:\s+article)?\s*\|\s*([^|}]+)',
          caseSensitive: false)
      .firstMatch(sectionText)?[1]
      ?.trim();

  /// The words that say the electric model is wanted.
  static bool wantsElectric(String q) =>
      RegExp(r'\b(ev|bev|electric|e-?vehicle)\b|\.ev\b', caseSensitive: false).hasMatch(q);

  /// A model year written in the query, e.g. 2026.
  static int? yearIn(String q) {
    final m = RegExp(r'\b(19[5-9]\d|20[0-4]\d)\b').firstMatch(q);
    return m == null ? null : int.parse(m[1]!);
  }

  /// Every infobox in the article, with the heading of the section it sits
  /// under ('' for the lead).
  static List<({String heading, Map<String, String> box})> infoboxes(String wikitext) {
    final out = <({String heading, Map<String, String> box})>[];
    final lower = wikitext.toLowerCase();
    var from = 0;
    while (true) {
      final i = lower.indexOf('{{infobox', from);
      if (i < 0) break;
      final before = wikitext.substring(0, i);
      final heads = RegExp(r'^\s*==+\s*(.+?)\s*==+\s*$', multiLine: true).allMatches(before);
      final heading = heads.isEmpty ? '' : heads.last[1]!.trim();
      out.add((heading: heading, box: infobox(wikitext.substring(i))));
      from = i + 9;
    }
    return out;
  }

  /// The prose of the first section whose heading matches, up to the next
  /// heading.
  static String? section(String wikitext, bool Function(String heading) match) {
    final heads = RegExp(r'^\s*==+\s*(.+?)\s*==+\s*$', multiLine: true).allMatches(wikitext).toList();
    for (var k = 0; k < heads.length; k++) {
      if (!match(heads[k][1]!.trim())) continue;
      final end = k + 1 < heads.length ? heads[k + 1].start : wikitext.length;
      return wikitext.substring(heads[k].end, end);
    }
    return null;
  }

  static int _startYear(Map<String, String> box) {
    final m = RegExp(r'(19|20)\d\d').firstMatch(box['production'] ?? '');
    return m == null ? 0 : int.parse(m[0]!);
  }

  static int _endYear(Map<String, String> box) {
    final p = box['production'] ?? '';
    if (p.toLowerCase().contains('present')) return 9999;
    final all = RegExp(r'(19|20)\d\d').allMatches(p).toList();
    return all.isEmpty ? 0 : int.parse(all.last[0]!);
  }

  /// The infobox for the generation asked for: the year in the query first,
  /// then whatever is still in production, then an electric one when the
  /// query says EV, then the newest.
  static Map<String, String> pickBox(
      String query, List<({String heading, Map<String, String> box})> boxes) {
    if (boxes.isEmpty) return const {};
    final year = yearIn(query);
    final ev = wantsElectric(query);
    int score(({String heading, Map<String, String> box}) b) {
      final start = _startYear(b.box), end = _endYear(b.box);
      var s = start;
      if (end == 9999) s += 50;
      if (year != null && start > 0 && start <= year && end >= year) s += 200;
      if (ev &&
          (b.box.containsKey('battery') ||
              b.box.containsKey('motor') ||
              wantsElectric(b.heading))) {
        s += 100;
      }
      // A generation's own box beats the lead's, which on a page with several
      // generations spans them all ("1991–2003, 2025–present") and would
      // otherwise win every year.
      if (b.heading.isEmpty) s -= boxes.length > 1 ? 100 : 1;
      return s;
    }

    final sorted = List.of(boxes)..sort((a, b) => score(b).compareTo(score(a)));
    return sorted.first.box;
  }

  /// Battery, drive, range, platform and launch from an EV section's prose —
  /// where an article keeps them when the EV has no box of its own.
  static Map<String, String> evFromProse(String prose) {
    final t = plain(prose);
    final out = <String, String>{};
    final kwh = {
      for (final m in RegExp(r'(\d{2,3}(?:\.\d)?)\s*kWh').allMatches(t)) m[1]!,
    }.toList();
    if (kwh.isNotEmpty) out['battery'] = '${kwh.join(' / ')} kWh';
    final drives = <String>[];
    final l = t.toLowerCase();
    if (l.contains('rear-wheel') || RegExp(r'\bRWD\b').hasMatch(t)) drives.add('RWD');
    if (l.contains('front-wheel') || RegExp(r'\bFWD\b').hasMatch(t)) drives.add('FWD');
    if (l.contains('all-wheel') || RegExp(r'\bAWD\b').hasMatch(t)) {
      drives.add(l.contains('dual-motor') ? 'dual-motor AWD' : 'AWD');
    }
    if (drives.isNotEmpty) out['layout'] = drives.join(' / ');
    final range = RegExp(r'(\d{3,4})\s*km(?:\s*\(?(MIDC|ARAI|WLTP|EPA)\)?)?', caseSensitive: false)
        .firstMatch(t);
    final std = RegExp(r'\b(MIDC|ARAI|WLTP|EPA)\b').firstMatch(t);
    if (range != null) {
      out['electric_range'] = 'up to ${range[1]} km${(range[2] ?? std?[1]) == null ? '' : ' (${range[2] ?? std![1]})'}';
    }
    final platform = RegExp(r"on (?:[A-Z][a-z]+'s |the )?([A-Z0-9][\w.\- ]{1,30}?) (?:platform|architecture)")
        .firstMatch(t);
    if (platform != null) out['platform'] = platform[1]!.trim();
    final launched = RegExp(r'launched in [A-Z][a-z]+ on (\d{1,2} [A-Z][a-z]+ \d{4})').firstMatch(t);
    if (launched != null) out['launched'] = launched[1]!;
    return out;
  }

  /// Facts for [query] from a whole article.
  static VehicleFacts fromArticle({
    required String query,
    required String wikitext,
    required String title,
    required String description,
    required String extract,
    String? imageUrl,
    String? sourceUrl,
  }) {
    final boxes = infoboxes(wikitext);
    final lead = boxes.isEmpty ? const <String, String>{} : boxes.first.box;
    final chosen = Map<String, String>.from(pickBox(query, boxes));
    // Fields the generation's box leaves out come from the lead's.
    for (final k in ['manufacturer', 'class', 'body_style']) {
      if (!chosen.containsKey(k) && lead.containsKey(k)) chosen[k] = lead[k]!;
    }
    // A lead class covering every generation — "Mid-size SUV (1991-2003),
    // Subcompact crossover SUV (2025-Present)" — narrowed to the one asked for.
    final klass = chosen['class'];
    if (klass != null && klass.contains(',')) {
      final parts = klass.split(',').map((x) => x.trim()).toList();
      // The part whose years cover the chosen generation's start.
      final year = _startYear(chosen) > 0 ? _startYear(chosen) : yearIn(query);
      bool covers(String p) {
        if (year == null) return false;
        final ys = RegExp(r'(19|20)\d\d').allMatches(p).map((m) => int.parse(m[0]!)).toList();
        if (ys.isEmpty) return false;
        final end = p.toLowerCase().contains('present') ? 9999 : ys.last;
        return ys.first <= year && year <= end;
      }

      chosen['class'] = parts.firstWhere(covers,
          orElse: () => parts.firstWhere((p) => p.toLowerCase().contains('present'),
              orElse: () => parts.last));
    }
    if (chosen['class'] != null) {
      chosen['class'] = chosen['class']!.replaceAll(RegExp(r'\s*\([^)]*\d{4}[^)]*\)'), '').trim();
    }
    var summary = extract;
    if (wantsElectric(query) && !chosen.containsKey('battery')) {
      final prose = section(wikitext, wantsElectric);
      if (prose != null) {
        final ev = evFromProse(prose);
        // The EV replaces the ICE box's engine and gearbox, not just adds.
        if (ev.isNotEmpty) {
          chosen
            ..remove('engine')
            ..remove('transmission')
            ..addAll(ev);
          chosen['motor'] ??= ev['layout'] ?? 'Electric';
          final first = plain(prose).split(RegExp(r'(?<=\.)\s')).take(2).join(' ');
          if (first.isNotEmpty) summary = first;
        }
      }
    }
    final facts = build(
      title: title,
      description: description,
      extract: summary,
      infobox: chosen,
      imageUrl: imageUrl,
      sourceUrl: sourceUrl,
    );
    if (!wantsElectric(query) || facts.powertrain == 'bev') return facts;
    // The query said EV: trust it even where the article has no battery.
    return VehicleFacts(
      title: facts.title,
      description: facts.description,
      summary: facts.summary,
      imageUrl: facts.imageUrl,
      sourceUrl: facts.sourceUrl,
      vehicleType: facts.vehicleType.startsWith('Battery Electric')
          ? facts.vehicleType
          : 'Battery Electric ${facts.vehicleType}',
      powertrain: 'bev',
      specs: facts.specs,
      details: facts.details,
    );
  }

  /// The search result that best matches [q] — preferring a title that
  /// contains every word of it, so "Kia Sonet" finds the car and not a list.
  static Future<String?> _bestTitle(String q) async {
    final r = await _dio.get<Map<String, dynamic>>(_api, queryParameters: {
      'action': 'query',
      'list': 'search',
      // "Harrier.ev" searched as "Harrier ev", and a model year left out —
      // the year picks the generation, not the page.
      'srsearch': '${q.replaceAll('.', ' ').replaceAll(RegExp(r'\b(19|20)\d\d\b'), '').trim()} car',
      'srlimit': '8',
      'format': 'json',
      'origin': '*',
    });
    final hits = [
      for (final h in ((((r.data?['query'] as Map?)?['search']) as List?) ?? const []))
        ((h as Map)['title'] as String?) ?? '',
    ].where((t) => t.isNotEmpty).toList();
    if (hits.isEmpty) return null;
    return pickTitle(q, hits);
  }

  /// Exposed for tests: the hit whose title holds the most words of [q],
  /// avoiding lists and disambiguation pages.
  static String pickTitle(String q, List<String> hits) {
    final words = q
        .toLowerCase()
        .split(RegExp(r'[\s.\-]+'))
        .where((w) => w.length > 1)
        .toList();
    int score(String t) {
      final l = t.toLowerCase();
      var s = words.where(l.contains).length * 10;
      if (l.startsWith('list of') || l.contains('disambiguation')) s -= 50;
      s -= t.length ~/ 20;
      return s;
    }

    final sorted = List<String>.from(hits)
      ..sort((a, b) => score(b).compareTo(score(a)));
    return sorted.first;
  }

  /// The `{{Infobox automobile …}}` fields, as plain text.
  static Map<String, String> infobox(String wikitext) {
    final start = wikitext.toLowerCase().indexOf('{{infobox');
    if (start < 0) return const {};
    // Walk to the matching close of the infobox template.
    var depth = 0, end = wikitext.length;
    for (var i = start; i < wikitext.length - 1; i++) {
      if (wikitext.startsWith('{{', i)) {
        depth++;
        i++;
      } else if (wikitext.startsWith('}}', i)) {
        depth--;
        i++;
        if (depth == 0) {
          end = i + 1;
          break;
        }
      }
    }
    final body = wikitext.substring(start, end);
    final out = <String, String>{};
    // Split on top-level pipes only.
    final parts = <String>[];
    var buf = StringBuffer();
    var d = 0;
    for (var i = 2; i < body.length - 2; i++) {
      final two = body.substring(i, i + 2 > body.length ? body.length : i + 2);
      if (two == '{{' || two == '[[') {
        d++;
        buf.write(two);
        i++;
        continue;
      }
      if (two == '}}' || two == ']]') {
        d--;
        buf.write(two);
        i++;
        continue;
      }
      if (body[i] == '|' && d == 0) {
        parts.add(buf.toString());
        buf = StringBuffer();
        continue;
      }
      buf.write(body[i]);
    }
    parts.add(buf.toString());
    for (final p in parts) {
      final eq = p.indexOf('=');
      if (eq <= 0) continue;
      final k = p.substring(0, eq).trim().toLowerCase();
      final v = plain(p.substring(eq + 1));
      if (k.isNotEmpty && v.isNotEmpty) out[k] = v;
    }
    return out;
  }

  /// Wiki markup to plain text: links, conversions, lists and references.
  static String plain(String s) {
    var t = s
        .replaceAll(RegExp(r'<ref[^>]*/>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<ref[^>]*>.*?</ref>', caseSensitive: false, dotAll: true), '')
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ', ')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
    t = t
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&ndash;', '–')
        .replaceAll('&mdash;', '—')
        .replaceAll('&amp;', '&');
    // {{INRConvert|18.79|l}} -> ₹18.79 lakh
    t = t.replaceAllMapped(
        RegExp(r'\{\{\s*INRConvert\s*\|\s*([\d.]+)\s*(?:\|\s*(l|cr|k)\b)?[^}]*\}\}', caseSensitive: false),
        (m) => '₹${m[1]}${switch ((m[2] ?? '').toLowerCase()) { 'l' => ' lakh', 'cr' => ' crore', 'k' => ' thousand', _ => '' }}');
    // Links first, so the pipes inside them cannot split a list:
    // [[a|b]] -> b ; [[a]] -> a.
    t = t.replaceAllMapped(RegExp(r'\[\[(?:[^\]|]*\|)?([^\]]*)\]\]'), (m) => m[1]!);
    // Spacing templates, which would otherwise close a list early.
    t = t.replaceAll(RegExp(r'\{\{\s*(?:nbh|nbsp|nowrap\s*\|?|thinsp)\s*\}\}', caseSensitive: false), ' ');
    t = t.replaceAllMapped(RegExp(r'\{\{\s*nowrap\s*\|([^{}]*)\}\}', caseSensitive: false), (m) => m[1]!);
    // {{convert|1497|cc|...}} -> 1497 cc ; {{cvt|...}} likewise.
    t = t.replaceAllMapped(
        RegExp(r'\{\{\s*(?:convert|cvt)\s*\|([^|}]+)\|([^|}]+)[^}]*\}\}', caseSensitive: false),
        (m) => '${m[1]!.trim()} ${m[2]!.trim()}');
    // {{ubl|a|b}} / {{plainlist|...}} / {{hlist|a|b}} -> a, b
    t = t.replaceAllMapped(
        RegExp(r'\{\{\s*(?:ubl|unbulleted list|hlist|flatlist|plainlist)\s*\|([^{}]*)\}\}',
            caseSensitive: false, dotAll: true),
        (m) => m[1]!.split(RegExp(r'[|\n]')).map((x) => x.replaceAll('*', '').trim()).where((x) => x.isNotEmpty).join(', '));
    // Any other template: drop it.
    for (var i = 0; i < 4; i++) {
      t = t.replaceAll(RegExp(r'\{\{[^{}]*\}\}'), '');
    }
    t = t.replaceAll("'''", '').replaceAll("''", '');
    t = t.replaceAll(RegExp(r'^\s*\*\s*', multiLine: true), '');
    t = t.replaceAll(RegExp(r'\s*\n\s*'), ', ');
    t = t.replaceAll(RegExp(r'\s{2,}'), ' ').replaceAll(RegExp(r'(,\s*)+'), ', ');
    return t.trim().replaceAll(RegExp(r'^,\s*|,\s*$'), '');
  }

  /// First real item of a comma list, trimmed to a chip — skipping headings
  /// such as "Petrol:" and preferring one with a figure in it ("1.0 L …").
  static String _first(String v, [int max = 34]) {
    final items = v
        .split(',')
        .map((x) => x.trim())
        .where((x) => x.isNotEmpty && !x.endsWith(':'))
        .toList();
    if (items.isEmpty) return '';
    final f = items.firstWhere((x) => RegExp(r'\d').hasMatch(x), orElse: () => items.first);
    return f.length <= max ? f : '${f.substring(0, max - 1)}…';
  }

  /// Exposed for tests: facts from what was fetched.
  static VehicleFacts build({
    required String title,
    required String description,
    required String extract,
    required Map<String, String> infobox,
    String? imageUrl,
    String? sourceUrl,
  }) {
    String? f(List<String> keys) {
      for (final k in keys) {
        final v = infobox[k];
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    final engine = f(['engine']);
    final motor = f(['motor', 'electric motor']);
    final battery = f(['battery']);
    final transmission = f(['transmission']);
    final power = f(['power', 'power output']);
    final layout = f(['layout', 'drive']);
    final klass = f(['class']);
    final body = f(['body_style', 'body style']);
    final range = f(['electric_range', 'range']);
    final production = f(['production']);
    final manufacturer = f(['manufacturer']);
    final platform = f(['platform']);

    final text = '$description $extract ${klass ?? ''}'.toLowerCase();
    final electric = battery != null ||
        motor != null ||
        (text.contains('electric') && !text.contains('hybrid') && engine == null);
    final powertrain = electric ? 'bev' : 'ice';

    final type = [
      if (klass != null) _first(klass, 40),
      if (klass == null && body != null) _first(body, 40),
    ].join();
    final vehicleType = type.isNotEmpty
        ? '${electric ? 'Battery Electric ' : ''}$type'
        : (description.isNotEmpty ? description : (electric ? 'Battery Electric Vehicle' : 'Passenger vehicle'));

    // An EV's three chips are battery, drive and range; a combustion car's
    // are engine, gearbox and layout.
    final specs = <String>[
      if (electric) ...[
        if (battery != null) _first(battery),
        if (layout != null) _first(layout) else if (motor != null) _first(motor),
        if (range != null) _first(range) else if (power != null) _first(power),
      ] else ...[
        if (engine != null) _first(engine),
        if (transmission != null) _first(transmission) else if (motor != null) _first(motor),
        if (layout != null) _first(layout) else if (power != null) _first(power),
      ],
    ].where((s) => s.isNotEmpty).take(3).toList();
    final launched = f(['launched']);

    final details = <String>[
      if (manufacturer != null) 'Manufacturer: ${_first(manufacturer, 60)}',
      if (klass != null || body != null) 'Class: ${_first(klass ?? body!, 60)}',
      if (platform != null) 'Platform: ${_first(platform, 60)}',
      if (engine != null) 'Engine: ${_first(engine, 60)}',
      if (motor != null && motor != layout) 'Motor: ${_first(motor, 60)}',
      if (battery != null) 'Battery: ${_first(battery, 60)}',
      if (transmission != null) 'Transmission: ${_first(transmission, 60)}',
      if (power != null) 'Power: ${_first(power, 60)}',
      if (range != null) 'Range: ${_first(range, 60)}',
      if (layout != null) '${electric ? 'Drive' : 'Layout'}: ${_first(layout, 60)}',
      if (launched != null) 'Launched: $launched'
      else if (production != null) 'Production: ${_first(production, 60)}',
    ].take(7).toList();

    return VehicleFacts(
      title: title,
      description: description,
      summary: extract,
      imageUrl: imageUrl,
      sourceUrl: sourceUrl,
      vehicleType: vehicleType,
      powertrain: powertrain,
      specs: specs,
      details: details,
    );
  }
}
