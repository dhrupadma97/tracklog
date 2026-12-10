// "Fill from sessions" (9 Dec 2026): pick the track days to put on the
// muster, book manpower and/or workshop for all of them at once, check, then
// confirm.
//
// This widget writes nothing. It returns a [FillRequest] when — and only
// when — the user presses the final Book button on the review step; the
// screen then books it through MusterService.saveRange, the manual-entry path.

import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/app_export.dart';
import '../../services/day_note_service.dart';
import '../../services/muster_service.dart';
import '../session_history_screen/dashboard_panels.dart' show inrFull;
import 'muster_fill.dart';
import 'muster_palette.dart';

/// A PO the dialog can offer.
class FillPoOption {
  final String number;
  final String status;

  /// When the PO comes into force; days before it are not booked to it.
  final DateTime? validFrom;

  const FillPoOption({required this.number, this.status = 'active', this.validFrom});
}

/// What the user confirmed. [plan] is already final: the days, kind by kind.
class FillRequest {
  final String programme;
  final int headCount;
  final String manpowerPo;
  final String workshopPo;
  final FillPlan plan;

  const FillRequest({
    required this.programme,
    required this.headCount,
    required this.manpowerPo,
    required this.workshopPo,
    required this.plan,
  });

  /// The rows this writes — see [fillRows].
  List<MusterDay> get rows => fillRows(
        plan: plan,
        programme: programme,
        headCount: headCount,
        manpowerPo: manpowerPo,
        workshopPo: workshopPo,
      );
}

class FillFromSessionsDialog extends StatefulWidget {
  /// One scan per programme (programmes with no days may be left out).
  final Map<String, FillScan> scans;
  final String? initialProgramme;
  final int initialHeadCount;
  final List<FillPoOption> manpowerPos;
  final String defaultManpowerPo;
  final List<FillPoOption> workshopPos;
  final String defaultWorkshopPo;

  /// '12 of 60 days left on PO 8242399275', for the picked manpower PO.
  final String? Function(String po)? manpowerPoStanding;

  /// Contracted days left on a manpower PO; null when its days are not set.
  final double? Function(String po)? manpowerDaysLeft;

  /// The first day the scan looked at.
  final DateTime from;

  /// Set when the track sessions could not be read: nothing is offered.
  final String? loadError;

  const FillFromSessionsDialog({
    super.key,
    required this.scans,
    required this.from,
    this.initialProgramme,
    this.initialHeadCount = 1,
    this.manpowerPos = const [],
    this.defaultManpowerPo = '',
    this.workshopPos = const [],
    this.defaultWorkshopPo = '',
    this.manpowerPoStanding,
    this.manpowerDaysLeft,
    this.loadError,
  });

  @override
  State<FillFromSessionsDialog> createState() => _FillFromSessionsDialogState();
}

class _FillFromSessionsDialogState extends State<FillFromSessionsDialog> {
  MusterColours get _mc => MusterColours.of(context);

  /// A phone: rows stack instead of sitting side by side (the wide layout
  /// needs about 700 px).
  bool get _narrow => MediaQuery.sizeOf(context).width < 600;
  late String _programme;
  late int _heads;
  bool _manpower = true;
  bool _workshop = true;
  late String _manpowerPo;
  late String _workshopPo;
  bool _reviewing = false;

  /// Ticked days per programme, so switching programme keeps each list.
  final _ticked = <String, Set<String>>{};

  List<String> get _programmes {
    final withDays = [
      for (final e in widget.scans.entries)
        if (e.value.days.isNotEmpty) e.key,
    ];
    withDays.sort((a, b) =>
        widget.scans[b]!.toCheck.compareTo(widget.scans[a]!.toCheck));
    return withDays;
  }

  @override
  void initState() {
    super.initState();
    final progs = _programmes;
    final wanted = widget.initialProgramme;
    _programme = wanted != null && progs.contains(wanted)
        ? wanted
        : (progs.isNotEmpty ? progs.first : (wanted ?? ''));
    _heads = widget.initialHeadCount.clamp(1, 50);
    _manpowerPo = widget.manpowerPos.any((p) => p.number == widget.defaultManpowerPo)
        ? widget.defaultManpowerPo
        : (widget.manpowerPos.isEmpty ? '' : widget.manpowerPos.first.number);
    _workshopPo = widget.workshopPos.any((p) => p.number == widget.defaultWorkshopPo)
        ? widget.defaultWorkshopPo
        : (widget.workshopPos.isEmpty ? '' : widget.workshopPos.first.number);
    if (_manpowerPo.isEmpty) _manpower = false;
    if (_workshopPo.isEmpty) _workshop = false;
  }

  FillScan? get _scan => widget.scans[_programme];

  Set<String> get _tickedHere => _ticked.putIfAbsent(_programme, () => {
        for (final d in _scan?.days ?? const <FillDay>[])
          if (d.startsTicked) d.dateKey,
      });

  DateTime? _startOf(List<FillPoOption> list, String po) {
    for (final p in list) {
      if (p.number == po) return p.validFrom;
    }
    return null;
  }

  FillPlan get _plan => planFill(
        days: _scan?.days ?? const [],
        ticked: _tickedHere,
        manpower: _manpower && _manpowerPo.isNotEmpty,
        workshop: _workshop && _workshopPo.isNotEmpty,
        manpowerPoStart: _startOf(widget.manpowerPos, _manpowerPo),
        // From August 2026 every resource books to the current track PO, so
        // that is its start whatever valid_from says.
        workshopPoStart: _workshopPo == MusterService.kCurrentTrackBookingPo
            ? MusterService.kCurrentTrackPoFrom
            : _startOf(widget.workshopPos, _workshopPo),
      );

  TextStyle _t(double size, {Color? colour, FontWeight w = FontWeight.w500, double? height}) =>
      GoogleFonts.spaceGrotesk(color: colour ?? _mc.text, fontSize: size, fontWeight: w, height: height);

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return Dialog(
      backgroundColor: _mc.panel,
      insetPadding: _narrow
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 20)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 28),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: _mc.teal.withAlpha(60)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 780, maxHeight: size.height * 0.88),
        child: Padding(
          padding: _narrow ? const EdgeInsets.fromLTRB(14, 14, 14, 12) : const EdgeInsets.fromLTRB(22, 18, 22, 16),
          // A phone: the whole dialog scrolls, so the day list keeps its height.
          child: _narrow
              ? SingleChildScrollView(child: _reviewing ? _review() : _pick())
              : (_reviewing ? _review() : _pick()),
        ),
      ),
    );
  }

  Widget _title(String text, String sub) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: _mc.teal.withAlpha(26),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _mc.teal.withAlpha(77)),
          ),
          child: Icon(Icons.auto_fix_high, color: _mc.teal, size: 17),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, style: _t(16, w: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(sub, style: _t(11, colour: _mc.muted, height: 1.4)),
          ]),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.close, color: _mc.muted, size: 18),
        ),
      ]);

  // ─── Step 1: pick ──────────────────────────────────────────────────────────

  Widget _pick() {
    final from = DateFormat('d MMM yyyy').format(widget.from);
    final header = _title(
      'Fill from sessions',
      'Days a programme ran on the track at NATRAX but its manpower or workshop '
          'is not on the muster, from $from. Tick the days to book, then check '
          'and confirm.',
    );

    if (widget.loadError != null) {
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        header,
        const SizedBox(height: 18),
        Text("Couldn't read the track sessions, so nothing can be filled in yet.",
            style: _t(13, colour: _mc.amber, w: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(widget.loadError!, style: _t(11, colour: _mc.muted)),
      ]);
    }

    final progs = _programmes;
    final scan = _scan;
    if (progs.isEmpty || scan == null) {
      final held = widget.scans.values.fold<int>(0, (s, x) => s + x.heldElsewhere.length);
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        header,
        const SizedBox(height: 22),
        Row(children: [
          Icon(Icons.check_circle_outline, color: _mc.green, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Every track day since $from is on the muster.',
                style: _t(13.5, w: FontWeight.w700)),
          ),
        ]),
        if (held > 0) ...[
          const SizedBox(height: 6),
          Text(_heldLine(held), style: _t(11, colour: _mc.muted, height: 1.4)),
        ],
        const SizedBox(height: 8),
      ]);
    }

    final plan = _plan;
    final ticked = _tickedHere;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      header,
      const SizedBox(height: 14),
      // Which programme.
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final p in progs) _programmeChip(p),
      ]),
      const SizedBox(height: 14),
      _kindRow(
        on: _manpower,
        onChanged: _manpowerPo.isEmpty ? null : (v) => setState(() => _manpower = v),
        colour: _mc.teal,
        icon: Icons.groups,
        label: 'Manpower',
        middle: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('On site', style: _t(12, colour: _mc.textSoft)),
          const SizedBox(width: 8),
          _step(Icons.remove, () => setState(() => _heads = _heads > 1 ? _heads - 1 : 1)),
          SizedBox(
            width: 38,
            child: Text('$_heads',
                textAlign: TextAlign.center, style: _t(16, w: FontWeight.w800)),
          ),
          _step(Icons.add, () => setState(() => _heads = _heads < 50 ? _heads + 1 : 50)),
        ]),
        po: _poPicker(widget.manpowerPos, _manpowerPo, 'Manpower PO',
            (v) => setState(() => _manpowerPo = v)),
        hint: _manpowerPo.isEmpty
            ? 'No manpower PO is open. Add one in the PO Tracker.'
            : widget.manpowerPoStanding?.call(_manpowerPo),
      ),
      const SizedBox(height: 8),
      _kindRow(
        on: _workshop,
        onChanged: _workshopPo.isEmpty ? null : (v) => setState(() => _workshop = v),
        colour: _mc.amber,
        icon: Icons.home_repair_service,
        label: 'Workshop',
        middle: Text('${inrFull(kWorkshopRatePerDay)} a day, worst case',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: _t(12, colour: _mc.textSoft)),
        po: _poPicker(widget.workshopPos, _workshopPo, 'Track PO',
            (v) => setState(() => _workshopPo = v)),
        hint: _workshopPo.isEmpty ? 'The track PO is not open. Check the PO Tracker.' : null,
      ),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(
          child: Text(
              '${ticked.length} of ${scan.days.length} day${scan.days.length == 1 ? '' : 's'} ticked',
              style: _t(12, colour: _mc.textSoft, w: FontWeight.w600)),
        ),
        _mini('All', () => setState(() => ticked
          ..clear()
          ..addAll(scan.days.map((d) => d.dateKey)))),
        const SizedBox(width: 6),
        _mini('None', () => setState(ticked.clear)),
      ]),
      const SizedBox(height: 6),
      if (_narrow) _dayList(scan, ticked) else Flexible(child: _dayList(scan, ticked)),
      if (scan.heldElsewhere.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(_heldLine(scan.heldElsewhere.length), style: _t(10.5, colour: _mc.muted, height: 1.4)),
      ],
      const SizedBox(height: 12),
      _summary(plan),
      const SizedBox(height: 12),
      _buttons(
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: _t(13, colour: _mc.muted)),
        ),
        ElevatedButton(
          key: const Key('fill-review'),
          onPressed: plan.isEmpty ? null : () => setState(() => _reviewing = true),
          style: ElevatedButton.styleFrom(
            backgroundColor: _mc.teal,
            disabledBackgroundColor: _mc.edge.withAlpha(50),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
          ),
          child: Text('Check and book…', style: _t(13, colour: _mc.onTeal, w: FontWeight.w800)),
        ),
      ),
    ]);
  }

  String _heldLine(int n) =>
      'Not listed: $n day${n == 1 ? '' : 's'} already on the muster under another '
      'programme. The muster takes one entry per day, so booking '
      '${n == 1 ? 'it' : 'them'} again would overwrite that programme\'s entry.';

  Widget _programmeChip(String p) {
    final on = p == _programme;
    final n = widget.scans[p]!.toCheck;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => setState(() => _programme = p),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: on ? _mc.teal.withAlpha(34) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: on ? _mc.teal.withAlpha(150) : _mc.edge.withAlpha(70)),
          ),
          child: Text('$p  ·  $n',
              style: _t(12, colour: on ? _mc.teal : _mc.textSoft, w: on ? FontWeight.w700 : FontWeight.w600)),
        ),
      ),
    );
  }

  Widget _kindRow({
    required bool on,
    required ValueChanged<bool>? onChanged,
    required Color colour,
    required IconData icon,
    required String label,
    required Widget middle,
    required Widget po,
    String? hint,
  }) {
    final lead = <Widget>[
      Checkbox(
        value: on,
        onChanged: onChanged == null ? null : (v) => onChanged(v ?? false),
        activeColor: colour,
        checkColor: _mc.onTeal,
        side: BorderSide(color: _mc.edge.withAlpha(160)),
      ),
      Icon(icon, size: 16, color: on ? colour : _mc.muted),
      const SizedBox(width: 6),
    ];
    final name = Text(label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _t(13, colour: on ? _mc.text : _mc.textDim, w: FontWeight.w700));
    return Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
        decoration: BoxDecoration(
          color: on ? colour.withAlpha(16) : _mc.field.withAlpha(150),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: on ? colour.withAlpha(90) : _mc.edge.withAlpha(60)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // A phone: the head count and the PO go under the name.
          if (_narrow) ...[
            Row(children: [...lead, Expanded(child: name)]),
            Padding(padding: const EdgeInsets.only(left: 12), child: middle),
            const SizedBox(height: 6),
            Padding(padding: const EdgeInsets.only(left: 12), child: po),
          ] else
            Row(children: [
              ...lead,
              SizedBox(width: 96, child: name),
              Expanded(child: Align(alignment: Alignment.centerLeft, child: middle)),
              const SizedBox(width: 10),
              SizedBox(width: 230, child: po),
            ]),
          if (hint != null)
            Padding(
              padding: EdgeInsets.only(left: _narrow ? 12 : 48, bottom: 2),
              child: Text(hint,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _t(10.5, colour: _mc.muted, height: 1.35)),
            ),
        ]),
      );
  }

  Widget _poPicker(List<FillPoOption> list, String value, String hint, ValueChanged<String> onChanged) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: _mc.field.withAlpha(170),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _mc.edge.withAlpha(90)),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: value.isEmpty ? null : value,
            isExpanded: true,
            isDense: true,
            dropdownColor: _mc.panel,
            hint: Text(hint, style: _t(12, colour: _mc.muted)),
            icon: Icon(Icons.arrow_drop_down, color: _mc.muted),
            items: [
              for (final p in list)
                DropdownMenuItem(
                  value: p.number,
                  child: Text(p.number == kWaitingForPo ? 'Waiting for PO' : 'PO ${p.number}${p.status == 'active' ? '' : ' (${p.status})'}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: _t(12.5)),
                ),
            ],
            onChanged: list.isEmpty ? null : (v) => onChanged(v ?? ''),
          ),
        ),
      );

  Widget _step(IconData icon, VoidCallback onTap) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _mc.teal.withAlpha(26),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _mc.teal.withAlpha(70)),
            ),
            child: Icon(icon, color: _mc.teal, size: 15),
          ),
        ),
      );

  Widget _mini(String label, VoidCallback onTap) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: _mc.edge.withAlpha(80)),
            ),
            child: Text(label, style: _t(10, colour: _mc.textSoft, w: FontWeight.w700)),
          ),
        ),
      );

  /// Newest first, a month label above each month's days. Built lazily: a
  /// programme catching up a quarter is a long list.
  Widget _dayList(FillScan scan, Set<String> ticked) {
    final items = <Object>[]; // String = month header, FillDay = row
    String? month;
    for (final d in scan.days) {
      final m = DateFormat('MMMM yyyy').format(d.date);
      if (m != month) {
        items.add(m);
        month = m;
      }
      items.add(d);
    }
    return Container(
      decoration: BoxDecoration(
        color: _mc.field.withAlpha(140),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _mc.edge.withAlpha(50)),
      ),
      child: ListView.builder(
        key: const Key('fill-days'),
        shrinkWrap: true,
        physics: _narrow ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.symmetric(vertical: 6),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final it = items[i];
          if (it is String) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
              child: Text(it.toUpperCase(),
                  style: _t(9, colour: _mc.muted, w: FontWeight.w800).copyWith(letterSpacing: 1.1)),
            );
          }
          return _dayRow(it as FillDay, ticked);
        },
      ),
    );
  }

  Widget _dayRow(FillDay d, Set<String> ticked) {
    final on = ticked.contains(d.dateKey);
    final note = d.note;
    final needs = <Widget>[
      if (d.manpowerOpen) _need('Manpower', _mc.teal, active: _manpower),
      if (d.workshopOpen) _need('Workshop', _mc.amber, active: _workshop),
    ];
    final held = [
      if (d.hasManpower) 'manpower already booked',
      if (d.manpowerHeldBy != null) 'manpower booked to ${d.manpowerHeldBy}',
      if (d.hasWorkshop) 'workshop already booked',
      if (d.workshopHeldBy != null) 'workshop booked to ${d.workshopHeldBy}',
    ];
    final tick = Checkbox(
      value: on,
      onChanged: (v) => setState(() => v == true ? ticked.add(d.dateKey) : ticked.remove(d.dateKey)),
      activeColor: _mc.teal,
      checkColor: _mc.onTeal,
      side: BorderSide(color: _mc.edge.withAlpha(160)),
    );
    final when = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(DateFormat('EEE, d MMM yyyy').format(d.date),
          maxLines: 1, overflow: TextOverflow.ellipsis, style: _t(12.5, w: FontWeight.w700)),
      Text(
          '${d.sessions} session${d.sessions == 1 ? '' : 's'}'
          '${d.tracks.isEmpty ? '' : ' · ${d.tracks.join(', ')}'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _t(10.5, colour: _mc.muted)),
    ]);
    final what = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Wrap(spacing: 5, runSpacing: 4, children: needs),
      if (held.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(held.join(' · '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: _t(10, colour: _mc.muted)),
        ),
    ]);
    final why = note == null
        ? null
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(note.reason.meansEntryMissing ? Icons.error_outline : Icons.sticky_note_2_outlined,
                size: 13, color: note.reason.meansEntryMissing ? _mc.amber : _mc.muted),
            const SizedBox(width: 5),
            Expanded(
              child: Text(fillNoteText(note),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _t(10.5,
                      colour: note.reason.meansEntryMissing ? _mc.amber : _mc.textSoft,
                      height: 1.35)),
            ),
          ]);
    return InkWell(
      onTap: () => setState(() => on ? ticked.remove(d.dateKey) : ticked.add(d.dateKey)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        // A phone: the day, what it needs and its note, one under another.
        child: _narrow
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                tick,
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      when,
                      const SizedBox(height: 4),
                      what,
                      if (why != null) ...[const SizedBox(height: 4), why],
                    ]),
                  ),
                ),
              ])
            : Row(children: [
                tick,
                SizedBox(width: 170, child: when),
                const SizedBox(width: 10),
                Expanded(child: what),
                const SizedBox(width: 10),
                SizedBox(width: 220, child: why ?? const SizedBox.shrink()),
              ]),
      ),
    );
  }

  Widget _need(String label, Color colour, {required bool active}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: active ? colour.withAlpha(30) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: active ? colour.withAlpha(120) : _mc.edge.withAlpha(60)),
        ),
        child: Text('No ${label.toLowerCase()}',
            style: _t(10, colour: active ? colour : _mc.muted, w: FontWeight.w700)),
      );

  Widget _summary(FillPlan plan) {
    final lines = <String>[];
    if (plan.manpowerDays.isNotEmpty) {
      final md = plan.manDays(_heads);
      lines.add('Manpower: ${plan.manpowerDays.length} day${plan.manpowerDays.length == 1 ? '' : 's'}'
          ' × $_heads on site = $md man-day${md == 1 ? '' : 's'} on PO $_manpowerPo');
    }
    if (plan.workshopDays.isNotEmpty) {
      lines.add('Workshop: ${plan.workshopDays.length} day${plan.workshopDays.length == 1 ? '' : 's'}'
          ' = ${inrFull(plan.workshopAccrued)} accrued (worst case) on PO $_workshopPo');
    }
    final left = plan.manpowerDays.isEmpty ? null : widget.manpowerDaysLeft?.call(_manpowerPo);
    final warn = <String>[
      if (left != null && plan.manDays(_heads) > left)
        'PO $_manpowerPo has ${left <= 0 ? 'no' : left.toStringAsFixed(0)} day${left.round() == 1 ? '' : 's'} '
            'left. You will be asked where the rest go before anything is saved.',
      if (plan.manpowerBeforePo.isNotEmpty)
        '${fillDayRuns(plan.manpowerBeforePo)}: before PO $_manpowerPo starts, so no manpower is booked on '
            '${plan.manpowerBeforePo.length == 1 ? 'it' : 'them'}.',
      if (plan.workshopBeforePo.isNotEmpty)
        '${fillDayRuns(plan.workshopBeforePo)}: before PO $_workshopPo starts, so no workshop is booked on '
            '${plan.workshopBeforePo.length == 1 ? 'it' : 'them'}.',
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _mc.teal.withAlpha(plan.isEmpty ? 8 : 16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _mc.teal.withAlpha(plan.isEmpty ? 30 : 70)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            plan.isEmpty
                ? 'Nothing to book yet — tick a day and switch on manpower or workshop.'
                : 'Will book for $_programme:',
            style: _t(12, colour: plan.isEmpty ? _mc.muted : _mc.text, w: FontWeight.w700)),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(l, style: _t(11.5, colour: _mc.textSoft, height: 1.35)),
          ),
        for (final w in warn)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(w, style: _t(11, colour: _mc.amber, height: 1.35)),
          ),
      ]),
    );
  }

  // ─── Step 2: review and confirm ────────────────────────────────────────────

  Widget _review() {
    final plan = _plan;
    final rows = <List<String>>[
      if (plan.manpowerDays.isNotEmpty)
        [
          'Manpower, $_heads on site',
          '${fillDayRuns(plan.manpowerDays)}\n'
              '${plan.manpowerDays.length} day${plan.manpowerDays.length == 1 ? '' : 's'}'
              ' = ${plan.manDays(_heads)} man-day${plan.manDays(_heads) == 1 ? '' : 's'}',
          musterPoLabel(_manpowerPo),
        ],
      if (plan.workshopDays.isNotEmpty)
        [
          'Workshop, ${inrFull(kWorkshopRatePerDay)} a day',
          '${fillDayRuns(plan.workshopDays)}\n'
              '${plan.workshopDays.length} day${plan.workshopDays.length == 1 ? '' : 's'}'
              ' = ${inrFull(plan.workshopAccrued)}, worst case',
          'PO $_workshopPo',
        ],
    ];
    final n = plan.manpowerDays.length + plan.workshopDays.length;
    TableRow row(List<String> cells, {bool head = false}) => TableRow(
          decoration: head
              ? BoxDecoration(border: Border(bottom: BorderSide(color: _mc.edge.withAlpha(60))))
              : null,
          children: [
            for (final c in cells)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                child: Text(c,
                    style: head
                        ? _t(9.5, colour: _mc.muted, w: FontWeight.w800).copyWith(letterSpacing: 0.8)
                        : _t(12, colour: _mc.text, height: 1.45)),
              ),
          ],
        );
    final table = Container(
      decoration: BoxDecoration(
        color: _mc.field.withAlpha(150),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _mc.edge.withAlpha(60)),
      ),
      child: Table(
        columnWidths: const {
          0: FlexColumnWidth(1.1),
          1: FlexColumnWidth(2),
          2: FlexColumnWidth(0.9),
        },
        children: [
          row(const ['WHAT', 'DAYS', 'PO'], head: true),
          for (final r in rows) row(r),
        ],
      ),
    );

    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Check before booking',
          'This adds $n entr${n == 1 ? 'y' : 'ies'} to the muster for $_programme, the same as marking '
              'each day by hand. Nothing is saved until you press Book.'),
      const SizedBox(height: 16),
      // A phone scrolls the whole dialog (see build), so no inner scroll.
      if (_narrow)
        table
      else
        Flexible(
          child: SingleChildScrollView(child: table),
        ),
      if (plan.workshopDays.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text(
            'Workshop is booked at the full rate as a ceiling. NATRAX often bill less '
            '(the bay is shared), so this is not money owed.',
            style: _t(11, colour: _mc.muted, height: 1.4)),
      ],
      const SizedBox(height: 16),
      _buttons(
        apart: true,
        TextButton.icon(
          onPressed: () => setState(() => _reviewing = false),
          icon: Icon(Icons.arrow_back, size: 15, color: _mc.muted),
          label: Text('Back', style: _t(13, colour: _mc.muted)),
        ),
        ElevatedButton(
          key: const Key('fill-book'),
          onPressed: plan.isEmpty
              ? null
              : () => Navigator.of(context).pop(FillRequest(
                    programme: _programme,
                    headCount: _heads,
                    manpowerPo: _manpowerPo,
                    workshopPo: _workshopPo,
                    plan: plan,
                  )),
          style: ElevatedButton.styleFrom(
            backgroundColor: _mc.teal,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
          ),
          child: Text('Book $n entr${n == 1 ? 'y' : 'ies'}',
              style: _t(13, colour: _mc.onTeal, w: FontWeight.w800)),
        ),
      ),
    ]);
  }

  /// The two buttons at the foot: on the right ([apart]: at either end). On
  /// a phone they wrap rather than run off the side.
  Widget _buttons(Widget first, Widget second, {bool apart = false}) => _narrow
      ? SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: apart ? WrapAlignment.spaceBetween : WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [first, second],
          ),
        )
      : Row(children: apart
          ? [first, const Spacer(), second]
          : [const Spacer(), first, const SizedBox(width: 8), second]);
}

/// The note's reason, as the day list shows it.
String fillNoteText(DayNote n) =>
    '${n.reason.label}${(n.comment ?? '').trim().isEmpty ? '' : ' — ${n.comment!.trim()}'}';
