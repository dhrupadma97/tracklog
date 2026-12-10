// The Items tab (10 Dec 2026): log a tyre lot, a vehicle or a tool that came
// in or went out, with remarks and photos. No approval step: a save goes
// straight into the register (the owner's choice). No prices.

import 'package:flutter/material.dart';

import '../../services/item_photo_picker.dart';
import '../../services/item_register.dart';
import 'field_backend.dart';
import 'field_draft.dart' show dayOf;
import 'field_scope.dart';
import 'field_strings.dart';
import 'field_widgets.dart';

class FieldItems extends StatefulWidget {
  final List<FieldProgramme> programmes;
  final ItemRegisterStore? store;
  final ItemPhotoPicker? picker;
  final DateTime Function()? clock;

  const FieldItems({super.key, required this.programmes, this.store, this.picker, this.clock});

  @override
  State<FieldItems> createState() => _FieldItemsState();
}

IconData itemKindIcon(ItemKind k) => switch (k) {
      ItemKind.tyre => Icons.tire_repair,
      ItemKind.vehicle => Icons.directions_car_filled,
      ItemKind.tool => Icons.handyman,
      ItemKind.other => Icons.inventory_2,
    };

class _FieldItemsState extends State<FieldItems> {
  ItemRegisterStore get _store => widget.store ?? LiveItemRegisterStore.instance;
  ItemPhotoPicker get _picker => widget.picker ?? pickItemPhoto;
  /// The app's clock (the tests' fixed day), as the other tabs use.
  DateTime get _now => widget.clock?.call() ?? context.fieldNow;

  var _dir = ItemDirection.inward;
  var _kind = ItemKind.tyre;
  late DateTime _date = dayOf(_now);
  double _qty = 1;
  String? _programme;
  final _photos = <ItemPhoto>[];

  final _size = TextEditingController();
  final _name = TextEditingController();
  final _spec = TextEditingController();
  final _serials = TextEditingController();
  final _reg = TextEditingController();
  final _odo = TextEditingController();
  final _party = TextEditingController();
  final _remarks = TextEditingController();

  /// Kept across tries, so a save re-sent after a dropped answer is not
  /// saved twice; a fresh one after each save.
  String? _clientId;
  bool _tried = false;
  bool _saving = false;

  List<RegisterItem> _items = const [];
  bool _loaded = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_size, _name, _spec, _serials, _reg, _odo, _party, _remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final items = await _store.list(limit: 200);
      if (!mounted) return;
      setState(() {
        _items = items;
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _failed = true;
      });
    }
  }

  RegisterItem _draft(String? who) => RegisterItem(
        clientId: _clientId ?? '',
        entryDate: _date,
        direction: _dir,
        kind: _kind,
        name: _name.text,
        tyreSize: _size.text,
        spec: _spec.text,
        quantity: _qty,
        serials: _kind == ItemKind.tyre ? parseSerials(_serials.text) : const [],
        regNumber: _reg.text,
        odometerKm: double.tryParse(_odo.text.trim().replaceAll(',', '')),
        party: _party.text,
        projectName: _programme,
        remarks: _remarks.text,
        createdName: who,
        source: 'field',
      );

  String _problemText(FieldStrings s, ItemProblem p) => switch (p) {
        ItemProblem.needSize => s.needSize,
        ItemProblem.needVehicle => s.needVehicle,
        ItemProblem.needName => s.needToolName,
        ItemProblem.needQuantity => s.needQuantity,
        ItemProblem.futureDate => s.notFuture,
      };

  Future<void> _save() async {
    final s = context.fs;
    final who = context.fieldBackend.accountName;
    setState(() => _tried = true);
    if (itemProblems(_draft(who), today: _now).isNotEmpty) return;
    _clientId ??= newItemClientId();
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _store.add(_draft(who), List.of(_photos));
      if (!mounted) return;
      setState(() {
        _saving = false;
        _tried = false;
        _clientId = null;
        _photos.clear();
        _qty = 1;
        for (final c in [_size, _name, _spec, _serials, _reg, _odo, _party, _remarks]) {
          c.clear();
        }
      });
      messenger.showSnackBar(SnackBar(
          key: const Key('item-saved'),
          content: Text(s.itemSaved, style: const TextStyle(fontSize: 17))));
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      final msg = classifyFieldError(e) == FieldErrorKind.noSignal ? s.itemNeedsSignal : fieldErrorText(s, e);
      messenger.showSnackBar(SnackBar(
          key: const Key('item-save-failed'),
          backgroundColor: FieldColors.red,
          content: Text(msg, style: const TextStyle(fontSize: 17))));
    }
  }

  Future<void> _addPhoto({required bool camera}) async {
    try {
      final p = await _picker(camera: camera);
      if (p == null || !mounted) return;
      setState(() {
        if (_photos.length < kMaxItemPhotos) _photos.add(p);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(fieldErrorText(context.fs, e))));
    }
  }

  bool _canDelete(RegisterItem i) =>
      i.createdBy != null &&
      i.createdBy == _store.userId &&
      i.createdAt != null &&
      _now.difference(i.createdAt!) < const Duration(hours: 24);

  Future<void> _delete(RegisterItem i) async {
    final s = context.fs;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.deleteItemQ),
        content: Text('${i.title}\n\n${s.deleteItemBody}', style: const TextStyle(fontSize: 17)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.cancel)),
          FilledButton(
              key: const Key('item-delete-yes'),
              style: FilledButton.styleFrom(backgroundColor: FieldColors.red, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.deleteItem)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _store.delete(i);
      messenger.showSnackBar(SnackBar(content: Text(s.itemDeleted)));
      await _load();
    } on ItemRegisterRefused {
      messenger.showSnackBar(SnackBar(backgroundColor: FieldColors.red, content: Text(s.itemDeleteRefused)));
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(backgroundColor: FieldColors.red, content: Text(fieldErrorText(s, e))));
    }
  }

  // ── Building blocks ────────────────────────────────────────────────────

  Widget _bigChoice<T>(T value, T current, IconData icon, String label, Color fg, Color bg,
      ValueChanged<T> onPick, Key key) {
    final on = value == current;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: on ? bg : FieldColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: on ? fg : FieldColors.border, width: on ? 2.5 : 1),
          ),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(14),
            onTap: () => onPick(value),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 34, color: on ? fg : FieldColors.inkSoft),
                const SizedBox(height: 6),
                Text(label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                        color: on ? fg : FieldColors.ink)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _text(TextEditingController c, String label, Key key,
          {String? hint, bool caps = false, bool number = false, int lines = 1}) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: TextField(
          key: key,
          controller: c,
          minLines: lines,
          maxLines: lines == 1 ? 1 : lines + 2,
          textCapitalization: caps ? TextCapitalization.characters : TextCapitalization.sentences,
          keyboardType: number
              ? const TextInputType.numberWithOptions(decimal: true)
              : (lines > 1 ? TextInputType.multiline : TextInputType.text),
          style: const TextStyle(fontSize: 19),
          onChanged: (_) {
            if (_tried) setState(() {});
          },
          decoration: InputDecoration(labelText: label, hintText: hint),
        ),
      );

  List<Widget> _kindFields(FieldStrings s) => switch (_kind) {
        ItemKind.tyre => [
            _text(_size, s.tyreSize, const Key('item-size'), hint: '235/55 R19', caps: true),
            _text(_name, s.brandPattern, const Key('item-name')),
            _text(_spec, s.specCode, const Key('item-spec'), caps: true),
            FieldLabel(s.howManyTyres),
            QtyStepper(
                value: _qty, onChanged: (v) => setState(() => _qty = v), unit: s.unitTyres, keyPrefix: 'item-qty'),
            _text(_serials, s.serials, const Key('item-serials'), hint: s.serialsHint, caps: true, lines: 2),
          ],
        ItemKind.vehicle => [
            _text(_reg, s.regNumber, const Key('item-reg'), hint: 'MH12AB1234', caps: true),
            _text(_name, s.makeModel, const Key('item-name')),
            _text(_odo, s.odometer, const Key('item-odo'), number: true),
          ],
        _ => [
            _text(_name, s.toolName, const Key('item-name')),
            FieldLabel(s.howManyTools),
            QtyStepper(
                value: _qty, onChanged: (v) => setState(() => _qty = v), unit: s.unitPieces, keyPrefix: 'item-qty'),
          ],
      };

  Widget _photoStrip(FieldStrings s) {
    final full = _photos.length >= kMaxItemPhotos;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_photos.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (var n = 0; n < _photos.length; n++)
            Stack(key: Key('item-photo-$n'), children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.memory(_photos[n].bytes, width: 92, height: 92, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                        width: 92, height: 92, color: FieldColors.greySoft,
                        child: const Icon(Icons.image, color: FieldColors.grey))),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: InkWell(
                  key: Key('item-photo-remove-$n'),
                  onTap: () => setState(() => _photos.removeAt(n)),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                    child: const Icon(Icons.close, size: 20, color: Colors.white),
                  ),
                ),
              ),
            ]),
        ]),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('item-camera'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: full ? null : () => _addPhoto(camera: true),
            icon: const Icon(Icons.photo_camera, size: 26),
            label: Text(s.takePhoto, style: const TextStyle(fontSize: 18)),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('item-gallery'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: full ? null : () => _addPhoto(camera: false),
            icon: const Icon(Icons.photo_library, size: 26),
            label: Text(s.fromGallery, style: const TextStyle(fontSize: 18)),
          ),
        ),
      ]),
      if (full)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(s.photosLimit(kMaxItemPhotos),
              style: const TextStyle(fontSize: 15, color: FieldColors.inkSoft)),
        ),
    ]);
  }

  Widget _row(FieldStrings s, RegisterItem i) {
    final qty = i.kind == ItemKind.vehicle
        ? ''
        : ' · ${itemQty(i.quantity)} ${i.kind == ItemKind.tyre ? s.unitTyres : s.unitPieces}';
    final party = (i.party ?? '').trim().isEmpty ? '' : ' · ${i.isIn ? s.fromWhom : s.toWhom}: ${i.party}';
    return Card(
      key: Key('item-row-${i.clientId}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        onTap: () => _details(i),
        leading: CircleAvatar(
          radius: 24,
          backgroundColor: i.isIn ? FieldColors.greenSoft : FieldColors.amberSoft,
          child: Icon(itemKindIcon(i.kind), color: i.isIn ? FieldColors.green : FieldColors.amber),
        ),
        title: Text(i.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        subtitle: Text(
          '${i.isIn ? s.itemIn : s.itemOut}$qty · ${s.shortDate(i.entryDate)}$party',
          style: const TextStyle(fontSize: 15, color: FieldColors.inkSoft),
        ),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (i.photos.isNotEmpty) ...[
            const Icon(Icons.photo_camera_outlined, size: 20, color: FieldColors.inkSoft),
            Text(' ${i.photos.length}', style: const TextStyle(fontSize: 15, color: FieldColors.inkSoft)),
          ],
          if (_canDelete(i))
            IconButton(
              key: Key('item-delete-${i.clientId}'),
              tooltip: s.deleteItem,
              icon: const Icon(Icons.delete_outline, color: FieldColors.red, size: 28),
              onPressed: () => _delete(i),
            ),
        ]),
      ),
    );
  }

  void _details(RegisterItem i) {
    final s = context.fs;
    final lines = <(String, String)>[
      (i.isIn ? s.itemIn : s.itemOut, s.date(i.entryDate)),
      if (i.kind == ItemKind.tyre) ...[
        if ((i.tyreSize ?? '').isNotEmpty) (s.tyreSize, i.tyreSize!),
        if (i.name.isNotEmpty) (s.brandPattern, i.name),
        if ((i.spec ?? '').isNotEmpty) (s.specCode, i.spec!),
        (s.howManyTyres, itemQty(i.quantity)),
        if (i.serials.isNotEmpty) (s.serials, i.serials.join(', ')),
      ] else if (i.kind == ItemKind.vehicle) ...[
        if ((i.regNumber ?? '').isNotEmpty) (s.regNumber, i.regNumber!),
        if (i.name.isNotEmpty) (s.makeModel, i.name),
        if (i.odometerKm != null) (s.odometer, itemQty(i.odometerKm!)),
      ] else ...[
        (s.toolName, i.name),
        (s.howManyTools, itemQty(i.quantity)),
      ],
      if ((i.party ?? '').isNotEmpty) (i.isIn ? s.fromWhom : s.toWhom, i.party!),
      if ((i.projectName ?? '').isNotEmpty) (s.itemProgramme, i.projectName!),
      if ((i.remarks ?? '').isNotEmpty) (s.remarks, i.remarks!),
      if ((i.createdName ?? '').isNotEmpty) ('', s.itemBy(i.createdName!)),
    ];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          maxChildSize: 0.95,
          builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsets.all(16), children: [
            Text(i.title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            for (final (k, v) in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text.rich(TextSpan(children: [
                  if (k.isNotEmpty)
                    TextSpan(text: '$k: ', style: const TextStyle(color: FieldColors.inkSoft)),
                  TextSpan(text: v, style: const TextStyle(fontWeight: FontWeight.w600)),
                ]), style: const TextStyle(fontSize: 17)),
              ),
            for (final p in i.photos)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: ItemPhotoView(path: p, store: _store),
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    final problems = _tried ? itemProblems(_draft(null), today: _now) : const <ItemProblem>[];
    final draft = _draft(null);
    final today = dayOf(_now);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const Key('items-list'),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 32),
        children: [
          SectionTitle(s.itemsTitle),
          Row(children: [
            _bigChoice(ItemDirection.inward, _dir, Icons.call_received, s.itemIn, FieldColors.green,
                FieldColors.greenSoft, (v) => setState(() => _dir = v), const Key('item-dir-in')),
            _bigChoice(ItemDirection.outward, _dir, Icons.call_made, s.itemOut, FieldColors.amber,
                FieldColors.amberSoft, (v) => setState(() => _dir = v), const Key('item-dir-out')),
          ]),
          SectionTitle(s.itemWhat),
          Row(children: [
            for (final k in kFieldItemKinds)
              _bigChoice(
                  k,
                  _kind,
                  itemKindIcon(k),
                  switch (k) {
                    ItemKind.tyre => s.kindTyre,
                    ItemKind.vehicle => s.kindVehicle,
                    _ => s.kindTool,
                  },
                  FieldColors.tealDark,
                  FieldColors.tealSoft,
                  (v) => setState(() => _kind = v),
                  Key('item-kind-${k.name}')),
          ]),
          const SizedBox(height: 14),
          DateStepper(
            value: _date,
            first: today.subtract(const Duration(days: 90)),
            last: today,
            onChanged: (d) => setState(() => _date = d),
            keyPrefix: 'item-date',
            label: s.itemDate,
          ),
          ..._kindFields(s),
          _text(_party, _dir == ItemDirection.inward ? s.fromWhom : s.toWhom, const Key('item-party')),
          if (widget.programmes.isNotEmpty) ...[
            FieldLabel(s.itemProgramme),
            ProgrammeChips(
              programmes: widget.programmes,
              current: _programme,
              onPick: (p) => setState(() => _programme = _programme == p ? null : p),
              keyPrefix: 'item-programme',
            ),
          ],
          _text(_remarks, s.remarks, const Key('item-remarks'), lines: 2),
          FieldLabel(s.photos),
          _photoStrip(s),
          if (problems.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Notice(
                key: const Key('item-problems'),
                icon: Icons.error_outline,
                text: [for (final p in problems) _problemText(s, p)].join('\n'),
                fg: FieldColors.red,
                bg: FieldColors.redSoft,
              ),
            ),
          if (serialCountOff(draft))
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Notice(
                key: const Key('item-serial-count'),
                icon: Icons.info_outline,
                text: s.serialCountOff(draft.serials.length, itemQty(draft.quantity)),
                fg: FieldColors.amber,
                bg: FieldColors.amberSoft,
              ),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('item-save'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(62),
              backgroundColor: FieldColors.teal,
              foregroundColor: FieldColors.onTeal,
            ),
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
                : const Icon(Icons.save, size: 28),
            label: Text(s.saveItem, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          ),
          SectionTitle(s.recentItems),
          if (!_loaded)
            const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
          else if (_failed)
            Notice(
                key: const Key('items-load-failed'),
                icon: Icons.cloud_off,
                text: s.itemsLoadFailed,
                fg: FieldColors.amber,
                bg: FieldColors.amberSoft)
          else if (_items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(s.noItemsYet, style: const TextStyle(fontSize: 17, color: FieldColors.inkSoft)),
            )
          else
            for (final i in _items.take(40)) _row(s, i),
        ],
      ),
    );
  }
}

/// One stored photo, fetched through a short-lived link.
class ItemPhotoView extends StatelessWidget {
  final String path;
  final ItemRegisterStore store;
  final double? height;
  const ItemPhotoView({super.key, required this.path, required this.store, this.height});

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
        future: store.photoUrl(path),
        builder: (context, snap) {
          final box = height ?? 220;
          if (snap.hasError) {
            return SizedBox(height: 60, child: Center(child: Icon(Icons.broken_image, color: Colors.grey.shade600)));
          }
          if (!snap.hasData) {
            return SizedBox(height: box, child: const Center(child: CircularProgressIndicator()));
          }
          return ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(snap.data!,
                height: height,
                fit: height == null ? BoxFit.fitWidth : BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    SizedBox(height: 60, child: Center(child: Icon(Icons.broken_image, color: Colors.grey.shade600)))),
          );
        },
      );
}
