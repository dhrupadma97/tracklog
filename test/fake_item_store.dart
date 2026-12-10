import 'dart:typed_data';

import 'package:tracklog/services/item_register.dart';

/// The item register in memory, for widget tests. Keeps what was sent
/// (photos included) and refuses a delete the database would refuse.
class FakeItemStore implements ItemRegisterStore {
  FakeItemStore({List<RegisterItem>? items, this.userId = 'me', this.now, this.owner = false})
      : items = items ?? [];

  /// The owner may delete anything; a technician only their own.
  final bool owner;

  final List<RegisterItem> items;
  final List<List<ItemPhoto>> sentPhotos = [];
  @override
  final String? userId;
  @override
  String? get userName => 'Dhrupad';
  final DateTime Function()? now;

  /// Set to make the next add fail, as with no signal.
  Object? failNextAdd;
  int addCalls = 0;

  @override
  Future<List<RegisterItem>> list({int limit = 1000}) async {
    final sorted = List.of(items)
      ..sort((a, b) {
        final d = b.entryDate.compareTo(a.entryDate);
        return d != 0 ? d : (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0));
      });
    return sorted.take(limit).toList();
  }

  @override
  Future<void> add(RegisterItem item, List<ItemPhoto> photos) async {
    addCalls++;
    if (failNextAdd case final e?) {
      failNextAdd = null;
      throw e;
    }
    if (items.any((i) => i.clientId == item.clientId)) return;
    sentPhotos.add(photos);
    final paths = [
      for (var n = 0; n < photos.length; n++) LiveItemRegisterStore.photoPath(item, n, photos[n].ext)
    ];
    items.add(RegisterItem.fromJson({
      ...item.withPhotos(paths).toInsertJson(),
      'id': 'id-${items.length + 1}',
      'created_by': userId,
      'created_at': (now ?? DateTime.now)().toUtc().toIso8601String(),
    }));
  }

  @override
  Future<void> delete(RegisterItem item) async {
    if (!owner && item.createdBy != userId) throw const ItemRegisterRefused();
    items.removeWhere((i) => i.clientId == item.clientId);
  }

  @override
  Future<String> photoUrl(String path) async => 'https://example.invalid/$path';
}

/// A tiny valid PNG (1×1), so Image.memory has something real to decode.
final kTinyPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
  0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);
