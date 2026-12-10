// The item register: tyres, vehicles, tools and anything else that comes in
// or goes out (the owner, 10 Dec 2026). Table public.item_register, photos in
// the private "item-photos" bucket; see
// supabase/migrations/20261210150000_item_register.sql.
//
// No approval step: a save goes straight into the register. The technician
// (TrackLog Field) logs tyres, vehicles and tools; the owner (Admin app and
// website) logs those and "other". No prices anywhere.

import 'dart:math';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

enum ItemKind { tyre, vehicle, tool, other }

/// What a technician may log; [ItemKind.other] is the owner's.
const kFieldItemKinds = [ItemKind.tyre, ItemKind.vehicle, ItemKind.tool];

enum ItemDirection {
  inward('in'),
  outward('out');

  final String db;
  const ItemDirection(this.db);
  static ItemDirection parse(String? s) => s == 'out' ? outward : inward;
}

ItemKind parseItemKind(String? s) =>
    ItemKind.values.firstWhere((k) => k.name == s, orElse: () => ItemKind.other);

/// Most photos one entry carries.
const kMaxItemPhotos = 6;

String? _blank(String? s) {
  final t = s?.trim();
  return t == null || t.isEmpty ? null : t;
}

String _key(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Serial / DOT numbers as typed: one per line, or split by commas or
/// semicolons. Blanks dropped, each number once, in the order typed.
List<String> parseSerials(String text) {
  final seen = <String>{};
  return [
    for (final p in text.split(RegExp(r'[\n,;]+')))
      if (p.trim() case final t when t.isNotEmpty && seen.add(t.toUpperCase())) t
  ];
}

/// 4 → '4', 2.5 → '2.5'.
String itemQty(double v) => v == v.roundToDouble()
    ? v.toStringAsFixed(0)
    : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');

class RegisterItem {
  final String? id;
  final String clientId;
  final DateTime entryDate;
  final ItemDirection direction;
  final ItemKind kind;

  /// Tyre: brand / pattern. Vehicle: make / model. Tool, other: its name.
  final String name;
  final String? tyreSize;

  /// Tyre spec or test code.
  final String? spec;
  final double quantity;
  final List<String> serials;
  final String? regNumber;
  final double? odometerKm;

  /// Received from (in) or sent to (out).
  final String? party;
  final String? projectName;
  final String? remarks;

  /// Storage paths in the item-photos bucket.
  final List<String> photos;
  final String? createdBy;
  final String? createdName;

  /// field | admin | web.
  final String source;
  final DateTime? createdAt;

  const RegisterItem({
    this.id,
    required this.clientId,
    required this.entryDate,
    required this.direction,
    required this.kind,
    this.name = '',
    this.tyreSize,
    this.spec,
    this.quantity = 1,
    this.serials = const [],
    this.regNumber,
    this.odometerKm,
    this.party,
    this.projectName,
    this.remarks,
    this.photos = const [],
    this.createdBy,
    this.createdName,
    this.source = 'web',
    this.createdAt,
  });

  String get dateKey => _key(entryDate);
  bool get isIn => direction == ItemDirection.inward;

  /// The line a list shows: what it is, without the quantity.
  /// Tyre "235/55 R19 · Assurance · TC-114", vehicle "MH12AB1234 · Nexon EV".
  String get title {
    final parts = switch (kind) {
      ItemKind.tyre => [tyreSize, _blank(name), spec],
      ItemKind.vehicle => [regNumber, _blank(name)],
      _ => [_blank(name)],
    };
    final t = [for (final p in parts) if (_blank(p) case final v?) v].join(' · ');
    return t.isEmpty ? '—' : t;
  }

  factory RegisterItem.fromJson(Map<String, dynamic> j) {
    double? num_(Object? v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
    List<String> list(Object? v) => v is List ? [for (final e in v) '$e'] : const [];
    return RegisterItem(
      id: j['id'] as String?,
      clientId: j['client_id'] as String? ?? '',
      entryDate: DateTime.parse(j['entry_date'] as String),
      direction: ItemDirection.parse(j['direction'] as String?),
      kind: parseItemKind(j['kind'] as String?),
      name: j['name'] as String? ?? '',
      tyreSize: j['tyre_size'] as String?,
      spec: j['spec'] as String?,
      quantity: num_(j['quantity']) ?? 1,
      serials: list(j['serials']),
      regNumber: j['reg_number'] as String?,
      odometerKm: num_(j['odometer_km']),
      party: j['party'] as String?,
      projectName: j['project_name'] as String?,
      remarks: j['remarks'] as String?,
      photos: list(j['photos']),
      createdBy: j['created_by'] as String?,
      createdName: j['created_name'] as String?,
      source: j['source'] as String? ?? 'web',
      createdAt: j['created_at'] == null ? null : DateTime.tryParse('${j['created_at']}')?.toLocal(),
    );
  }

  /// What is sent. created_by, created_at and id come from the database.
  /// A vehicle is always one.
  Map<String, dynamic> toInsertJson() => {
        'client_id': clientId,
        'entry_date': dateKey,
        'direction': direction.db,
        'kind': kind.name,
        'name': name.trim(),
        'tyre_size': kind == ItemKind.tyre ? _blank(tyreSize) : null,
        'spec': kind == ItemKind.tyre ? _blank(spec) : null,
        'quantity': kind == ItemKind.vehicle ? 1 : quantity,
        'serials': kind == ItemKind.tyre ? serials : const <String>[],
        'reg_number': kind == ItemKind.vehicle ? _blank(regNumber)?.toUpperCase() : null,
        'odometer_km': kind == ItemKind.vehicle ? odometerKm : null,
        'party': _blank(party),
        'project_name': _blank(projectName),
        'remarks': _blank(remarks),
        'photos': photos,
        'created_name': _blank(createdName),
        'source': source,
      };

  RegisterItem withPhotos(List<String> paths) => RegisterItem(
        id: id,
        clientId: clientId,
        entryDate: entryDate,
        direction: direction,
        kind: kind,
        name: name,
        tyreSize: tyreSize,
        spec: spec,
        quantity: quantity,
        serials: serials,
        regNumber: regNumber,
        odometerKm: odometerKm,
        party: party,
        projectName: projectName,
        remarks: remarks,
        photos: paths,
        createdBy: createdBy,
        createdName: createdName,
        source: source,
        createdAt: createdAt,
      );
}

/// Why an entry cannot be saved yet. The screens word these in their own
/// language.
enum ItemProblem { needSize, needVehicle, needName, needQuantity, futureDate }

List<ItemProblem> itemProblems(RegisterItem i, {required DateTime today}) => [
      if (i.kind == ItemKind.tyre && _blank(i.tyreSize) == null) ItemProblem.needSize,
      if (i.kind == ItemKind.vehicle && _blank(i.regNumber) == null && _blank(i.name) == null)
        ItemProblem.needVehicle,
      if ((i.kind == ItemKind.tool || i.kind == ItemKind.other) && _blank(i.name) == null)
        ItemProblem.needName,
      if (i.kind != ItemKind.vehicle && i.quantity <= 0) ItemProblem.needQuantity,
      if (DateTime(i.entryDate.year, i.entryDate.month, i.entryDate.day)
          .isAfter(DateTime(today.year, today.month, today.day)))
        ItemProblem.futureDate,
    ];

/// Serial numbers typed but not one per tyre: worth a look, not a stop.
bool serialCountOff(RegisterItem i) =>
    i.kind == ItemKind.tyre && i.serials.isNotEmpty && i.serials.length != i.quantity;

// ── What is still on site ──────────────────────────────────────────────────

/// One thing on site: all In minus all Out for the same item.
class OnSiteLine {
  final ItemKind kind;
  final String title;
  final double quantity;
  final DateTime lastMoved;
  const OnSiteLine(this.kind, this.title, this.quantity, this.lastMoved);

  /// More went out than came in: an In is missing from the register.
  bool get short => quantity < 0;
}

String _norm(String? s) => (s ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
String _tight(String? s) => (s ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9./]'), '');

/// Entries for the same item, however they were typed: tyres by size, brand
/// and spec ("235/55R19" is "235/55 R19"); vehicles by number ("MH 12 AB"
/// is "MH12AB"), else model; the rest by name.
String onSiteKey(RegisterItem i) => switch (i.kind) {
      ItemKind.tyre => 'tyre|${_tight(i.tyreSize)}|${_norm(i.name)}|${_norm(i.spec)}',
      ItemKind.vehicle => _tight(i.regNumber).isNotEmpty
          ? 'vehicle|${_tight(i.regNumber)}'
          : 'vehicle|model|${_norm(i.name)}',
      _ => '${i.kind.name}|${_norm(i.name)}',
    };

/// Everything with a balance, tyres first then vehicles, tools, other;
/// within a kind, most recently moved first. Items back to 0 drop off.
List<OnSiteLine> onSite(Iterable<RegisterItem> items) {
  final qty = <String, double>{};
  final latest = <String, RegisterItem>{};
  for (final i in items) {
    final k = onSiteKey(i);
    final q = i.kind == ItemKind.vehicle ? 1.0 : i.quantity;
    qty[k] = (qty[k] ?? 0) + (i.isIn ? q : -q);
    final l = latest[k];
    if (l == null || !i.entryDate.isBefore(l.entryDate)) latest[k] = i;
  }
  final lines = [
    for (final e in qty.entries)
      if (e.value.abs() > 1e-9)
        OnSiteLine(latest[e.key]!.kind, latest[e.key]!.title, e.value, latest[e.key]!.entryDate)
  ];
  lines.sort((a, b) {
    final k = a.kind.index.compareTo(b.kind.index);
    return k != 0 ? k : b.lastMoved.compareTo(a.lastMoved);
  });
  return lines;
}

// ── Storage ────────────────────────────────────────────────────────────────

/// A photo to send: its bytes and file ending ('jpg', 'png').
class ItemPhoto {
  final Uint8List bytes;
  final String ext;
  const ItemPhoto(this.bytes, this.ext);

  String get contentType => switch (ext.toLowerCase()) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
}

/// The register behind one interface, so the screens can be tested with a
/// fake.
abstract class ItemRegisterStore {
  /// The signed-in account, to tell own entries from others'.
  String? get userId;

  /// Who to sign an entry with on the website / Admin app.
  String? get userName;

  /// Newest first.
  Future<List<RegisterItem>> list({int limit = 1000});

  /// Sends the photos, then the entry. Safe to call again after a dropped
  /// connection: the same entry is never saved twice.
  Future<void> add(RegisterItem item, List<ItemPhoto> photos);
  Future<void> delete(RegisterItem item);

  /// A link the photo can be shown from, valid for an hour.
  Future<String> photoUrl(String path);
}

class LiveItemRegisterStore implements ItemRegisterStore {
  LiveItemRegisterStore._();
  static final instance = LiveItemRegisterStore._();

  static const bucket = 'item-photos';

  SupabaseClient get _db => SupabaseService.instance.client;
  final Map<String, (String, DateTime)> _urls = {};

  @override
  String? get userId => _db.auth.currentUser?.id;

  @override
  String? get userName {
    final u = _db.auth.currentUser;
    final meta = u?.userMetadata;
    final n = (meta?['full_name'] ?? meta?['name'] ?? meta?['display_name'])?.toString().trim();
    if (n != null && n.isNotEmpty) return n;
    final e = u?.email?.trim();
    return e == null || e.isEmpty ? null : e;
  }

  @override
  Future<List<RegisterItem>> list({int limit = 1000}) async {
    final rows = await _db
        .from('item_register')
        .select()
        .order('entry_date', ascending: false)
        .order('created_at', ascending: false)
        .limit(limit);
    return [for (final r in rows) RegisterItem.fromJson(r)];
  }

  /// `yyyy-mm/client_id/n.ext`: the same path on a re-send.
  static String photoPath(RegisterItem item, int n, String ext) =>
      '${item.dateKey.substring(0, 7)}/${item.clientId}/${n + 1}.${ext.toLowerCase()}';

  @override
  Future<void> add(RegisterItem item, List<ItemPhoto> photos) async {
    final paths = <String>[];
    for (var n = 0; n < photos.length && n < kMaxItemPhotos; n++) {
      final p = photos[n];
      final path = photoPath(item, n, p.ext);
      await _db.storage.from(bucket).uploadBinary(path, p.bytes,
          fileOptions: FileOptions(contentType: p.contentType, upsert: true));
      paths.add(path);
    }
    try {
      await _db.from('item_register').insert(item.withPhotos(paths).toInsertJson());
    } on PostgrestException catch (e) {
      // Already saved by an earlier try whose answer was lost.
      if (e.code == '23505') return;
      rethrow;
    }
  }

  @override
  Future<void> delete(RegisterItem item) async {
    final gone = await _db.from('item_register').delete().eq('client_id', item.clientId).select('id');
    if (gone.isEmpty) {
      throw const ItemRegisterRefused();
    }
    if (item.photos.isNotEmpty) {
      try {
        await _db.storage.from(bucket).remove(item.photos);
      } catch (_) {
        // The entry is gone; a photo left behind is only tidying.
      }
    }
  }

  @override
  Future<String> photoUrl(String path) async {
    final hit = _urls[path];
    if (hit != null && DateTime.now().isBefore(hit.$2)) return hit.$1;
    final url = await _db.storage.from(bucket).createSignedUrl(path, 3600);
    _urls[path] = (url, DateTime.now().add(const Duration(minutes: 50)));
    return url;
  }
}

/// The database would not delete it: not yours, or more than a day old.
class ItemRegisterRefused implements Exception {
  const ItemRegisterRefused();
  @override
  String toString() => 'ItemRegisterRefused';
}

/// A new entry id, made on the device.
String newItemClientId() {
  final r = Random.secure();
  final tail = List.generate(4, (_) => r.nextInt(1 << 16).toRadixString(16).padLeft(4, '0')).join();
  return 'it-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}-$tail';
}
