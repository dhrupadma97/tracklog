import 'supabase_service.dart';

/// A purchase order, as much of one as a picker needs to name it.
class PoOption {
  const PoOption({
    required this.poNumber,
    required this.category,
    required this.vendorName,
    required this.status,
    required this.valueInclTax,
  });

  final String poNumber;

  /// track_booking | manpower | workshop | instrumentation | other
  final String category;
  final String vendorName;

  /// active | used | upcoming | closed
  final String status;
  final double valueInclTax;

  factory PoOption.fromRow(Map<String, dynamic> row) => PoOption(
        poNumber: (row['po_number'] as String? ?? '').trim(),
        category: (row['category'] as String? ?? 'other').trim(),
        vendorName: (row['vendor_name'] as String? ?? '').trim(),
        status: (row['po_status'] as String? ?? 'active').trim(),
        valueInclTax: ((row['total_po_value'] as num?)?.toDouble() ?? 0) +
            ((row['tax_amount'] as num?)?.toDouble() ?? 0),
      );

  String get categoryLabel => switch (category) {
        'track_booking' => 'Track booking',
        'manpower' => 'Manpower',
        'workshop' => 'Workshop',
        'instrumentation' => 'Instrumentation',
        _ => 'Uncategorised',
      };

  /// What the picker shows on one line.
  String get label =>
      vendorName.isEmpty ? poNumber : '$poNumber · $vendorName';
}

/// Reads the PO pool so a booking can name the PO it draws against.
///
/// POs are an open pool rather than project-allocated, so this deliberately
/// does not filter by project — only by what the PO is for.
class PoService {
  PoService._();
  static final PoService instance = PoService._();

  List<PoOption>? _cache;

  /// Categories worth floating to the top of the picker, best match first.
  ///
  /// Deliberately wider than [_exactCategory]: no PO is categorised for the
  /// workshop — the workshop lines ride on the track POs — so those are worth
  /// offering for a workshop booking. Offering is not the same as assuming,
  /// which is what [suggestedFor] enforces.
  static const _preferredCategories = <String, List<String>>{
    'track': ['track_booking'],
    'workshop': ['workshop', 'track_booking'],
    'manpower': ['manpower'],
  };

  /// The category that actually means "this PO is for this kind of booking".
  ///
  /// Only an exact match is ever preselected. Falling back across categories
  /// would silently attribute, say, workshop days to a PO nobody marked as
  /// covering the workshop — and a wrong default is worse than no default,
  /// because it still books when the engineer simply does not touch it.
  static const _exactCategory = <String, String>{
    'track': 'track_booking',
    'workshop': 'workshop',
    'manpower': 'manpower',
  };

  /// Categories that fit [bookingKind], best first. Callers use this to sort a
  /// picker rather than to filter it — see [forBooking].
  static List<String> preferredCategoriesFor(String bookingKind) =>
      _preferredCategories[bookingKind] ?? const <String>[];

  Future<List<PoOption>> all({bool refresh = false}) async {
    if (_cache != null && !refresh) return _cache!;
    final rows = await SupabaseService.instance.client
        .from('po_trackers')
        .select('po_number, category, vendor_name, po_status, '
            'total_po_value, tax_amount')
        .order('category');
    _cache = List<Map<String, dynamic>>.from(rows)
        .map(PoOption.fromRow)
        .where((p) => p.poNumber.isNotEmpty)
        .toList();
    return _cache!;
  }

  /// POs worth offering for [bookingKind] — 'track', 'workshop' or 'manpower'.
  ///
  /// Closed POs are dropped; anything else is offered, with the categories that
  /// fit the booking first so the likely choice is at the top. Everything else
  /// still follows, because a PO can be spent against before it has been
  /// categorised.
  Future<List<PoOption>> forBooking(String bookingKind,
      {bool refresh = false}) async {
    final pos = await all(refresh: refresh);
    final preferred = _preferredCategories[bookingKind] ?? const <String>[];
    final open = pos.where((p) => p.status != 'closed').toList();

    int rank(PoOption p) {
      final i = preferred.indexOf(p.category);
      return i < 0 ? preferred.length : i;
    }

    open.sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      return byRank != 0 ? byRank : a.poNumber.compareTo(b.poNumber);
    });
    return open;
  }

  /// The PO to preselect, or null to leave the picker unset.
  ///
  /// Only an active PO carrying the booking's own category qualifies. Where
  /// none does — no workshop PO exists today — the picker stays on "not
  /// linked" and the engineer chooses, rather than the booking being attributed
  /// by whatever happened to sort first.
  Future<String?> suggestedFor(String bookingKind) async {
    final exact = _exactCategory[bookingKind];
    if (exact == null) return null;
    final pos = await forBooking(bookingKind);
    for (final p in pos) {
      if (p.category == exact && p.status == 'active') return p.poNumber;
    }
    return null;
  }

  void invalidate() => _cache = null;
}
