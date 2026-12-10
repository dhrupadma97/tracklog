// Items in / out (10 Dec 2026): the owner's view of the item register, on
// the website (dark) and in the TrackLog Admin app (light). Tyres, vehicles,
// tools and "other", received or sent out, with remarks and photos. "On site"
// is everything with a balance (all In minus all Out per item).
//
// No approval step (the owner's choice): the technician's entries from
// TrackLog Field arrive here as they are saved. No prices.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/item_photo_picker.dart';
import '../../services/item_register.dart';
import '../../services/project_catalog.dart';
import '../approvals_screen/approvals_style.dart';

final _day = DateFormat('d MMM yyyy');

String kindLabel(ItemKind k, {bool plural = false}) => switch (k) {
      ItemKind.tyre => plural ? 'Tyres' : 'Tyre',
      ItemKind.vehicle => plural ? 'Vehicles' : 'Vehicle',
      ItemKind.tool => plural ? 'Tools' : 'Tool',
      ItemKind.other => 'Other',
    };

IconData _kindIcon(ItemKind k) => switch (k) {
      ItemKind.tyre => Icons.tire_repair,
      ItemKind.vehicle => Icons.directions_car_filled,
      ItemKind.tool => Icons.handyman,
      ItemKind.other => Icons.inventory_2,
    };

/// '12 tyres', '1 vehicle', '3 pcs'.
String qtyLabel(ItemKind k, double q) {
  final n = itemQty(q);
  return switch (k) {
    ItemKind.tyre => '$n ${q == 1 ? 'tyre' : 'tyres'}',
    ItemKind.vehicle => '$n ${q.abs() == 1 ? 'vehicle' : 'vehicles'}',
    _ => '$n pcs',
  };
}

class ItemRegisterScreen extends StatefulWidget {
  final ItemRegisterStore? store;
  final ItemPhotoPicker? picker;
  final DateTime Function()? clock;
  const ItemRegisterScreen({super.key, this.store, this.picker, this.clock});

  @override
  State<ItemRegisterScreen> createState() => _ItemRegisterScreenState();
}

class _ItemRegisterScreenState extends State<ItemRegisterScreen> with SingleTickerProviderStateMixin {
  ItemRegisterStore get _store => widget.store ?? LiveItemRegisterStore.instance;
  late final _tabs = TabController(length: 2, vsync: this);

  List<RegisterItem> _items = const [];
  bool _loading = true;
  Object? _error;
  ItemKind? _kind;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final items = await _store.list();
      if (!mounted) return;
      setState(() {
        _items = items;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  bool _matches(String text) => _search.isEmpty || text.toLowerCase().contains(_search.toLowerCase());

  List<RegisterItem> get _shown => [
        for (final i in _items)
          if ((_kind == null || i.kind == _kind) &&
              _matches([
                i.title,
                i.party ?? '',
                i.projectName ?? '',
                i.remarks ?? '',
                i.createdName ?? '',
                ...i.serials,
              ].join(' ')))
            i
      ];

  Future<void> _add() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => apTheme(
          ctx,
          ItemEntryDialog(
            store: _store,
            picker: widget.picker ?? pickItemPhoto,
            clock: widget.clock ?? DateTime.now,
          )),
    );
    if (saved == true) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(key: Key('item-saved'), content: Text('Saved in the register')));
      }
      await _load();
    }
  }

  Future<void> _delete(RegisterItem i) async {
    final c = ApColors.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        title: Text('Delete this entry?', style: TextStyle(color: c.text)),
        content: Text(
            '${i.isIn ? 'Received' : 'Sent out'} · ${i.title} · ${_day.format(i.entryDate)}\n\n'
            'It comes off the register and out of "On site". Its photos are deleted too.',
            style: TextStyle(color: c.muted)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
              key: const Key('item-delete-yes'),
              style: FilledButton.styleFrom(backgroundColor: c.red, foregroundColor: c.onAccent),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _store.delete(i);
      messenger.showSnackBar(const SnackBar(content: Text('Deleted')));
      await _load();
    } on ItemRegisterRefused {
      messenger.showSnackBar(const SnackBar(content: Text('Not deleted: the database refused it.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Not deleted: ${_plain(e)}')));
    }
  }

  @override
  Widget build(BuildContext context) => apTheme(context, Builder(builder: _build));

  Widget _build(BuildContext context) {
    final c = ApColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _header(c),
          TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: c.teal,
            unselectedLabelColor: c.muted,
            indicatorColor: c.teal,
            dividerColor: c.line,
            labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            tabs: const [
              Tab(key: Key('tab-on-site'), text: 'On site'),
              Tab(key: Key('tab-register'), text: 'All entries'),
            ],
          ),
          _filters(c),
          Expanded(
            child: _loading && _items.isEmpty
                ? Center(child: CircularProgressIndicator(color: c.teal))
                : _error != null && _items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: apNotice(
                              'Could not load the register: ${_plain(_error!)}. '
                              'If this is new, the database change for it may not be applied yet.',
                              c.amber,
                              Icons.cloud_off,
                              key: const Key('items-load-failed')),
                        ),
                      )
                    : TabBarView(controller: _tabs, children: [_onSiteTab(c), _registerTab(c)]),
          ),
        ]),
      ),
    );
  }

  Widget _header(ApColors c) {
    final narrow = MediaQuery.of(context).size.width < 520;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
      child: Row(children: [
        Icon(Icons.inventory_2_outlined, color: c.teal, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('ITEMS IN / OUT',
                style: TextStyle(color: c.teal, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.6)),
            Text('Tyres, vehicles, tools and anything else received or sent out',
                style: TextStyle(color: c.muted, fontSize: 12)),
          ]),
        ),
        IconButton(
            key: const Key('items-reload'),
            tooltip: 'Reload',
            onPressed: _load,
            icon: Icon(Icons.refresh, color: c.muted)),
        const SizedBox(width: 4),
        narrow
            ? IconButton.filled(
                key: const Key('item-add'),
                tooltip: 'Add entry',
                style: IconButton.styleFrom(backgroundColor: c.teal, foregroundColor: c.onAccent),
                onPressed: _add,
                icon: const Icon(Icons.add))
            : FilledButton.icon(
                key: const Key('item-add'),
                style: FilledButton.styleFrom(backgroundColor: c.teal, foregroundColor: c.onAccent),
                onPressed: _add,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add entry'),
              ),
      ]),
    );
  }

  Widget _filters(ApColors c) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final k in <ItemKind?>[null, ...ItemKind.values])
            ChoiceChip(
              key: Key('item-filter-${k?.name ?? 'all'}'),
              label: Text(k == null ? 'All' : kindLabel(k, plural: true)),
              selected: _kind == k,
              onSelected: (_) => setState(() => _kind = k),
              selectedColor: c.teal.withAlpha(40),
              labelStyle: TextStyle(color: _kind == k ? c.teal : c.text, fontWeight: FontWeight.w600),
              side: BorderSide(color: _kind == k ? c.teal : c.line),
              backgroundColor: c.surface,
              showCheckmark: false,
            ),
          SizedBox(
            width: 260,
            child: TextField(
              key: const Key('item-search'),
              onChanged: (v) => setState(() => _search = v.trim()),
              style: TextStyle(color: c.text, fontSize: 14),
              decoration: apInput(c, 'Search: size, number, name, serial…').copyWith(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18, color: c.muted),
              ),
            ),
          ),
        ]),
      );

  Widget _onSiteTab(ApColors c) {
    final lines = [
      for (final l in onSite(_items))
        if ((_kind == null || l.kind == _kind) && _matches(l.title)) l
    ];
    if (lines.isEmpty) {
      return _empty(c, _items.isEmpty ? 'Nothing logged yet. Add the first entry with "Add entry".' : 'Nothing on site.');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        for (final l in lines)
          Container(
            key: Key('on-site-${l.kind.name}-${l.title}'),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: apCard(c),
            child: Row(children: [
              Icon(_kindIcon(l.kind), color: c.teal),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.title, style: TextStyle(color: c.text, fontSize: 15, fontWeight: FontWeight.w700)),
                  Text('${kindLabel(l.kind)} · last moved ${_day.format(l.lastMoved)}',
                      style: TextStyle(color: c.muted, fontSize: 12)),
                  if (l.short)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: apChip('More sent out than received: an "In" may be missing', c.red),
                    ),
                ]),
              ),
              Text(qtyLabel(l.kind, l.quantity),
                  style: TextStyle(
                      color: l.short ? c.red : c.text, fontSize: 16, fontWeight: FontWeight.w800)),
            ]),
          ),
      ]),
    );
  }

  Widget _registerTab(ApColors c) {
    final shown = _shown;
    if (shown.isEmpty) {
      return _empty(c, _items.isEmpty ? 'Nothing logged yet. Add the first entry with "Add entry".' : 'No entries match.');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(key: const Key('items-register-list'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        for (final i in shown) _entryCard(c, i),
      ]),
    );
  }

  Widget _empty(ApColors c, String text) => ListView(children: [
        Padding(
          padding: const EdgeInsets.all(32),
          child: Center(child: Text(text, key: const Key('items-empty'), style: TextStyle(color: c.muted))),
        ),
      ]);

  Widget _entryCard(ApColors c, RegisterItem i) {
    final colour = i.isIn ? c.green : c.amber;
    final facts = <String>[
      if (i.kind != ItemKind.vehicle) qtyLabel(i.kind, i.quantity),
      if (i.odometerKm != null) '${NumberFormat.decimalPattern('en_IN').format(i.odometerKm)} km',
      if ((i.party ?? '').isNotEmpty) '${i.isIn ? 'from' : 'to'} ${i.party}',
      if ((i.projectName ?? '').isNotEmpty) i.projectName!,
    ];
    final by = [
      if ((i.createdName ?? '').isNotEmpty) i.createdName!,
      switch (i.source) { 'field' => 'Field app', 'admin' => 'Admin app', _ => 'website' },
    ].join(' · ');
    return Container(
      key: Key('item-row-${i.clientId}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: apCard(c),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(_kindIcon(i.kind), color: c.teal),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                apChip(i.isIn ? 'IN' : 'OUT', colour),
                Text(i.title, style: TextStyle(color: c.text, fontSize: 15, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 4),
              Text([_day.format(i.entryDate), ...facts].join(' · '),
                  style: TextStyle(color: c.muted, fontSize: 13)),
              if (i.serials.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('Serial / DOT: ${i.serials.join(', ')}',
                      style: TextStyle(color: c.muted, fontSize: 12)),
                ),
              if ((i.remarks ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(i.remarks!, style: TextStyle(color: c.text, fontSize: 13)),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Logged by $by', style: TextStyle(color: c.muted, fontSize: 11)),
              ),
              if (i.photos.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final p in i.photos)
                      InkWell(
                        key: Key('item-thumb-$p'),
                        onTap: () => _openPhoto(p),
                        child: SizedBox(
                            width: 72, height: 72, child: _StoredPhoto(path: p, store: _store, fit: BoxFit.cover)),
                      ),
                  ]),
                ),
            ]),
          ),
          IconButton(
            key: Key('item-delete-${i.clientId}'),
            tooltip: 'Delete',
            onPressed: () => _delete(i),
            icon: Icon(Icons.delete_outline, color: c.muted),
          ),
        ]),
      ]),
    );
  }

  void _openPhoto(String path) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: Stack(children: [
          InteractiveViewer(child: _StoredPhoto(path: path, store: _store, fit: BoxFit.contain)),
          Positioned(
            right: 4,
            top: 4,
            child: IconButton.filled(
                onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close), tooltip: 'Close'),
          ),
        ]),
      ),
    );
  }
}

String _plain(Object e) {
  final t = e.toString();
  if (t.contains('SocketException') || t.contains('Failed host lookup') || t.contains('ClientException')) {
    return 'no connection';
  }
  if (t.contains('42501') || t.toLowerCase().contains('row-level security')) return 'not allowed';
  if (t.contains('42P01') || t.contains('item_register') && t.contains('does not exist')) {
    return 'the register table is not set up yet';
  }
  return t.length > 140 ? '${t.substring(0, 140)}…' : t;
}

class _StoredPhoto extends StatefulWidget {
  final String path;
  final ItemRegisterStore store;
  final BoxFit fit;
  const _StoredPhoto({required this.path, required this.store, required this.fit});

  @override
  State<_StoredPhoto> createState() => _StoredPhotoState();
}

class _StoredPhotoState extends State<_StoredPhoto> {
  late final Future<String> _url = widget.store.photoUrl(widget.path);

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: FutureBuilder<String>(
          future: _url,
          builder: (context, snap) {
            if (snap.hasError) return const Center(child: Icon(Icons.broken_image));
            if (!snap.hasData) return const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)));
            return Image.network(snap.data!,
                fit: widget.fit, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image)));
          },
        ),
      );
}

// ── Add an entry ───────────────────────────────────────────────────────────

class ItemEntryDialog extends StatefulWidget {
  final ItemRegisterStore store;
  final ItemPhotoPicker picker;
  final DateTime Function() clock;
  const ItemEntryDialog({super.key, required this.store, required this.picker, required this.clock});

  @override
  State<ItemEntryDialog> createState() => _ItemEntryDialogState();
}

class _ItemEntryDialogState extends State<ItemEntryDialog> {
  var _dir = ItemDirection.inward;
  var _kind = ItemKind.tyre;
  late DateTime _date = _today;
  String? _programme;
  final _photos = <ItemPhoto>[];
  final _size = TextEditingController();
  final _name = TextEditingController();
  final _spec = TextEditingController();
  final _qty = TextEditingController(text: '1');
  final _serials = TextEditingController();
  final _reg = TextEditingController();
  final _odo = TextEditingController();
  final _party = TextEditingController();
  final _remarks = TextEditingController();
  String? _clientId;
  bool _tried = false;
  bool _saving = false;
  String? _failed;

  DateTime get _today {
    final n = widget.clock();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void dispose() {
    for (final c in [_size, _name, _spec, _qty, _serials, _reg, _odo, _party, _remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  RegisterItem get _draft => RegisterItem(
        clientId: _clientId ?? '',
        entryDate: _date,
        direction: _dir,
        kind: _kind,
        name: _name.text,
        tyreSize: _size.text,
        spec: _spec.text,
        quantity: double.tryParse(_qty.text.trim()) ?? 0,
        serials: _kind == ItemKind.tyre ? parseSerials(_serials.text) : const [],
        regNumber: _reg.text,
        odometerKm: double.tryParse(_odo.text.trim().replaceAll(',', '')),
        party: _party.text,
        projectName: _programme,
        remarks: _remarks.text,
        createdName: widget.store.userName,
        source: kIsWeb ? 'web' : 'admin',
      );

  static String _problem(ItemProblem p) => switch (p) {
        ItemProblem.needSize => 'Type the tyre size.',
        ItemProblem.needVehicle => 'Type the vehicle number or its make / model.',
        ItemProblem.needName => 'Type what the item is.',
        ItemProblem.needQuantity => 'Quantity must be more than 0.',
        ItemProblem.futureDate => 'The day cannot be in the future.',
      };

  Future<void> _save() async {
    setState(() {
      _tried = true;
      _failed = null;
    });
    if (itemProblems(_draft, today: widget.clock()).isNotEmpty) return;
    _clientId ??= newItemClientId();
    setState(() => _saving = true);
    try {
      await widget.store.add(_draft, List.of(_photos));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _failed = 'Not saved: ${_plain(e)}. What you typed is still here; try again.';
      });
    }
  }

  Future<void> _addPhoto({required bool camera}) async {
    try {
      final p = await widget.picker(camera: camera);
      if (p != null && mounted && _photos.length < kMaxItemPhotos) setState(() => _photos.add(p));
    } catch (e) {
      if (mounted) setState(() => _failed = 'Could not add the photo: ${_plain(e)}');
    }
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: _today.subtract(const Duration(days: 730)),
      lastDate: _today,
    );
    if (d != null) setState(() => _date = d);
  }

  Widget _field(ApColors c, TextEditingController ctrl, String label, Key key,
          {String? hint, bool number = false, int lines = 1, bool caps = false}) =>
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: TextField(
          key: key,
          controller: ctrl,
          minLines: lines,
          maxLines: lines == 1 ? 1 : lines + 2,
          textCapitalization: caps ? TextCapitalization.characters : TextCapitalization.sentences,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
          style: TextStyle(color: c.text),
          onChanged: (_) {
            if (_tried) setState(() {});
          },
          decoration: apInput(c, label).copyWith(hintText: hint, hintStyle: TextStyle(color: c.muted.withAlpha(150))),
        ),
      );

  List<Widget> _kindFields(ApColors c) => switch (_kind) {
        ItemKind.tyre => [
            _field(c, _size, 'Tyre size', const Key('item-size'), hint: '235/55 R19', caps: true),
            _field(c, _name, 'Brand / pattern', const Key('item-name')),
            _field(c, _spec, 'Spec / test code', const Key('item-spec'), caps: true),
            _field(c, _qty, 'How many tyres', const Key('item-qty'), number: true),
            _field(c, _serials, 'Serial / DOT numbers (optional, one per line or with commas)',
                const Key('item-serials'), lines: 2, caps: true),
          ],
        ItemKind.vehicle => [
            _field(c, _reg, 'Vehicle number', const Key('item-reg'), hint: 'MH12AB1234', caps: true),
            _field(c, _name, 'Make / model', const Key('item-name')),
            _field(c, _odo, 'Odometer, km (optional)', const Key('item-odo'), number: true),
          ],
        ItemKind.tool => [
            _field(c, _name, 'Tool name', const Key('item-name')),
            _field(c, _qty, 'How many', const Key('item-qty'), number: true),
          ],
        ItemKind.other => [
            _field(c, _name, 'What is it?', const Key('item-name'), hint: 'e.g. Rims, wheel weights, data logger'),
            _field(c, _qty, 'How many', const Key('item-qty'), number: true),
          ],
      };

  @override
  Widget build(BuildContext context) {
    final c = ApColors.of(context);
    final draft = _draft;
    final problems = _tried ? itemProblems(draft, today: widget.clock()) : const <ItemProblem>[];
    final programmes = [for (final p in ProjectCatalog.all) p.displayName];
    final narrow = MediaQuery.of(context).size.width < 600;
    // A short form: every field built at once (a lazy list would drop the
    // notices at the bottom until scrolled to).
    final body = SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      SegmentedButton<ItemDirection>(
        key: const Key('item-dir'),
        segments: const [
          ButtonSegment(value: ItemDirection.inward, label: Text('Received'), icon: Icon(Icons.call_received)),
          ButtonSegment(value: ItemDirection.outward, label: Text('Sent out'), icon: Icon(Icons.call_made)),
        ],
        selected: {_dir},
        onSelectionChanged: (v) => setState(() => _dir = v.first),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final k in ItemKind.values)
          ChoiceChip(
            key: Key('item-kind-${k.name}'),
            avatar: Icon(_kindIcon(k), size: 18, color: _kind == k ? c.teal : c.muted),
            label: Text(kindLabel(k)),
            selected: _kind == k,
            onSelected: (_) => setState(() => _kind = k),
            selectedColor: c.teal.withAlpha(40),
            labelStyle: TextStyle(color: _kind == k ? c.teal : c.text, fontWeight: FontWeight.w600),
            side: BorderSide(color: _kind == k ? c.teal : c.line),
            backgroundColor: c.surface,
            showCheckmark: false,
          ),
      ]),
      const SizedBox(height: 6),
      OutlinedButton.icon(
        key: const Key('item-date'),
        onPressed: _pickDate,
        icon: const Icon(Icons.event, size: 18),
        label: Text('Day: ${_day.format(_date)}'),
        style: OutlinedButton.styleFrom(
            foregroundColor: c.text, side: BorderSide(color: c.line), alignment: Alignment.centerLeft),
      ),
      ..._kindFields(c),
      _field(c, _party, _dir == ItemDirection.inward ? 'Received from' : 'Sent to', const Key('item-party')),
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: DropdownButtonFormField<String?>(
          key: const Key('item-programme'),
          initialValue: _programme,
          isExpanded: true,
          dropdownColor: c.surface,
          style: TextStyle(color: c.text),
          decoration: apInput(c, 'Programme (optional)'),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('None')),
            for (final p in programmes) DropdownMenuItem<String?>(value: p, child: Text(p)),
          ],
          onChanged: (v) => setState(() => _programme = v),
        ),
      ),
      _field(c, _remarks, 'Remarks', const Key('item-remarks'), lines: 2),
      const SizedBox(height: 12),
      apLabel(c, 'PHOTOS'),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (var n = 0; n < _photos.length; n++)
          Stack(key: Key('item-photo-$n'), children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(_photos[n].bytes, width: 72, height: 72, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => SizedBox(width: 72, height: 72, child: Icon(Icons.image, color: c.muted))),
            ),
            Positioned(
              right: 0,
              top: 0,
              child: InkWell(
                key: Key('item-photo-remove-$n'),
                onTap: () => setState(() => _photos.removeAt(n)),
                child: const CircleAvatar(
                    radius: 11, backgroundColor: Colors.black54, child: Icon(Icons.close, size: 14, color: Colors.white)),
              ),
            ),
          ]),
        if (_photos.length < kMaxItemPhotos) ...[
          if (!kIsWeb)
            OutlinedButton.icon(
              key: const Key('item-camera'),
              onPressed: () => _addPhoto(camera: true),
              icon: const Icon(Icons.photo_camera, size: 18),
              label: const Text('Camera'),
            ),
          OutlinedButton.icon(
            key: const Key('item-gallery'),
            onPressed: () => _addPhoto(camera: false),
            icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
            label: Text(kIsWeb ? 'Add photo' : 'Gallery'),
          ),
        ] else
          Text('Up to $kMaxItemPhotos photos', style: TextStyle(color: c.muted, fontSize: 12)),
      ]),
      if (problems.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: apNotice([for (final p in problems) _problem(p)].join('\n'), c.red, Icons.error_outline,
              key: const Key('item-problems')),
        ),
      if (serialCountOff(draft))
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: apNotice(
              '${draft.serials.length} serial numbers for ${itemQty(draft.quantity)} tyres. Check before saving.',
              c.amber,
              Icons.info_outline,
              key: const Key('item-serial-count')),
        ),
      if (_failed != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: apNotice(_failed!, c.red, Icons.cloud_off, key: const Key('item-save-failed')),
        ),
    ]));
    final actions = [
      TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: c.muted))),
      apButton(c, 'Save', c.teal, _save, const Key('item-save'), filled: true, busy: _saving),
    ];
    final title = Text('Add to the register', style: TextStyle(color: c.text, fontWeight: FontWeight.w700));
    if (narrow) {
      return Dialog.fullscreen(
        backgroundColor: c.bg,
        child: Scaffold(
          backgroundColor: c.bg,
          appBar: AppBar(
            backgroundColor: c.surface,
            foregroundColor: c.text,
            title: title,
            leading: IconButton(
                icon: const Icon(Icons.close), onPressed: _saving ? null : () => Navigator.pop(context, false)),
          ),
          body: body,
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [actions[0], const SizedBox(width: 8), actions[1]]),
            ),
          ),
        ),
      );
    }
    return AlertDialog(
      backgroundColor: c.surface,
      title: title,
      contentPadding: const EdgeInsets.only(top: 12),
      content: SizedBox(width: 520, child: body),
      actions: actions,
    );
  }
}
