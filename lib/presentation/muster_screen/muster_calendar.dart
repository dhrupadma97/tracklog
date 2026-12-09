// One month of the muster as a calendar (9 Dec 2026), replacing a full-width
// tile per day: the month reads at a glance, a missing Tuesday shows as a gap
// in the row rather than as a tile that is not there, and older months fold
// down to their header.

import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/app_export.dart';
import '../../services/muster_service.dart';
import '../../services/project_catalog.dart';
import '../session_history_screen/dashboard_panels.dart' show inrFull;
import 'muster_fill.dart' show fillDayKey;
import 'muster_month.dart';
import 'muster_palette.dart';

/// The month header's tally. States only figures that exist — a month of
/// pure manpower does not read "0 workshop days".
String musterMonthTally(MonthFigures f) {
  final parts = <String>[];
  if (f.manRows > 0) {
    parts.add('${f.manDays} man-day${f.manDays == 1 ? '' : 's'}'
        ' over ${f.manRows} day${f.manRows == 1 ? '' : 's'}');
  }
  if (f.workshopDays > 0) {
    parts.add('${f.workshopDays} workshop day${f.workshopDays == 1 ? '' : 's'}');
  }
  if (f.deadWeightDays > 0) {
    parts.add('${f.deadWeightDays} dead weight day${f.deadWeightDays == 1 ? '' : 's'}');
  }
  if (f.otherEntries > 0) {
    parts.add('${f.otherEntries} other entr${f.otherEntries == 1 ? 'y' : 'ies'}');
  }
  return parts.join('  ·  ');
}

String _qty(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

/// One line describing an entry, for tooltips and the day list.
String musterEntryLine(MusterDay d) {
  final what = switch (d.kind) {
    MusterKind.workshop => 'Workshop · PO ${d.poNumber}',
    MusterKind.deadweight => 'Dead weight 250 kg · PO ${d.poNumber}',
    MusterKind.other => '${d.item}'
        '${d.quantity == 1 ? '' : ' × ${_qty(d.quantity)}'}'
        '${d.amount == null ? '' : ' · ${inrFull(d.amount!)}'}'
        '${d.poNumber.isEmpty ? '' : ' · PO ${d.poNumber}'}',
    _ => '${d.headCount} on site · PO ${d.poNumber}',
  };
  return '$what · ${ProjectCatalog.displayName(d.projectName)}'
      '${(d.notes ?? '').isEmpty ? '' : ' · ${d.notes}'}';
}

class MusterMonthSection extends StatelessWidget {
  /// 'YYYY-MM'.
  final String monthKey;

  /// This month's entries, already narrowed by the kind filter.
  final List<MusterDay> entries;
  final bool expanded;
  final VoidCallback onToggle;

  /// A day was tapped: its entries (possibly none).
  final void Function(DateTime day, List<MusterDay> entries)? onDayTap;

  /// Days with a billable track session, and the subset still owed a muster
  /// entry, as 'YYYY-MM-DD'.
  final Set<String> sessionDays;
  final Set<String> owedDays;
  final DateTime today;

  const MusterMonthSection({
    super.key,
    required this.monthKey,
    required this.entries,
    required this.expanded,
    required this.onToggle,
    required this.today,
    this.onDayTap,
    this.sessionDays = const {},
    this.owedDays = const {},
  });

  String get _label {
    final p = monthKey.split('-');
    final m = p.length == 2 ? int.tryParse(p[1]) : null;
    if (m == null || m < 1 || m > 12) return monthKey;
    return '${DateFormat('MMMM').format(DateTime(2000, m))} ${p[0]}';
  }

  @override
  Widget build(BuildContext context) {
    final mc = MusterColours.of(context);
    final figures = MonthFigures.of(entries, monthKey);
    return Container(
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: mc.panel.withAlpha(170),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: mc.edge.withAlpha(expanded ? 70 : 45)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(children: [
              AnimatedRotation(
                turns: expanded ? 0.25 : 0,
                duration: const Duration(milliseconds: 160),
                child: Icon(Icons.chevron_right, color: mc.muted, size: 18),
              ),
              const SizedBox(width: 6),
              Text(_label,
                  style: GoogleFonts.spaceGrotesk(
                      color: mc.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                    figures.isEmpty ? 'Nothing recorded' : musterMonthTally(figures),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(color: mc.muted, fontSize: 11)),
              ),
            ]),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: LayoutBuilder(builder: (context, c) {
              const gap = 18.0, sideMin = 260.0;
              final cell = ((c.maxWidth - sideMin - gap) / 7).clamp(64.0, 150.0);
              final side = c.maxWidth - cell * 7 - gap;
              final details = _MonthDetails(entries: entries, figures: figures);
              if (side >= 220) {
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _grid(mc, cell),
                  const SizedBox(width: gap),
                  Expanded(child: details),
                ]);
              }
              // A phone: seven 64 px days would run off the side, so the
              // days share the width instead.
              final fit = cell * 7 <= c.maxWidth ? cell : c.maxWidth / 7;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _grid(mc, fit),
                const SizedBox(height: 14),
                details,
              ]);
            }),
          ),
      ]),
    );
  }

  Widget _grid(MusterColours mc, double cell) {
    final p = monthKey.split('-');
    final year = int.parse(p[0]), month = int.parse(p[1]);
    final byDay = <String, List<MusterDay>>{};
    for (final d in entries) {
      byDay.putIfAbsent(d.dateKey, () => []).add(d);
    }
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return SizedBox(
      width: cell * 7,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          for (final n in names)
            SizedBox(
              width: cell,
              child: Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 6),
                child: Text(n.toUpperCase(),
                    style: GoogleFonts.spaceGrotesk(
                        color: mc.muted,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8)),
              ),
            ),
        ]),
        for (final week in calendarWeeks(year, month))
          Row(children: [
            for (final day in week)
              SizedBox(
                width: cell,
                height: cell >= 110 ? 82 : 70,
                child: day == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.all(2.5),
                        child: _DayCell(
                          day: day,
                          entries: byDay[fillDayKey(day)] ?? const [],
                          today: today,
                          session: sessionDays.contains(fillDayKey(day)),
                          owed: owedDays.contains(fillDayKey(day)),
                          onTap: onDayTap,
                        ),
                      ),
              ),
          ]),
      ]),
    );
  }
}

class _DayCell extends StatelessWidget {
  final DateTime day;
  final List<MusterDay> entries;
  final DateTime today;
  final bool session;
  final bool owed;
  final void Function(DateTime day, List<MusterDay> entries)? onTap;

  const _DayCell({
    required this.day,
    required this.entries,
    required this.today,
    required this.session,
    required this.owed,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final kinds = [
      for (final k in MusterKind.values)
        if (entries.any((e) => e.kind == k)) k,
    ];
    final isToday = day.year == today.year && day.month == today.month && day.day == today.day;
    final future = DateTime(day.year, day.month, day.day)
        .isAfter(DateTime(today.year, today.month, today.day));
    final mc = MusterColours.of(context);
    final lead = kinds.isEmpty ? null : mc.kind(kinds.first);
    // An amber manpower zero means "checked, nobody on site", as on the old
    // tiles; it must not read like an ordinary teal day.
    final manpower = entries.where((e) => e.kind == MusterKind.manpower).toList();
    final heads = manpower.fold<int>(0, (s, e) => s + e.headCount);
    final emptyManpower = manpower.isNotEmpty && heads == 0;
    final others = entries.where((e) => e.kind == MusterKind.other).length;

    // Pictures, not tags (the owner, 9 Dec 2026): a figure per person on
    // site, the workshop bay, the weight, the list; sized to the day, with a
    // caption in words where the day is wide enough.
    Widget art(double s) => Wrap(spacing: s * 0.3, runSpacing: 2, children: [
          if (manpower.isNotEmpty)
            MusterHeadsArt(heads: heads, colour: emptyManpower ? mc.amber : mc.teal, size: s),
          for (final k in kinds)
            if (k != MusterKind.manpower)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(musterKindIcon(k), size: s, color: mc.kind(k)),
                if (k == MusterKind.other && others > 1)
                  Text('$others',
                      style: GoogleFonts.spaceGrotesk(
                          color: mc.kind(k), fontSize: s * 0.62, fontWeight: FontWeight.w800)),
              ]),
        ]);
    final caption = [
      if (manpower.isNotEmpty) emptyManpower ? 'nobody' : '$heads on site',
      if (kinds.contains(MusterKind.workshop)) 'workshop',
      if (kinds.contains(MusterKind.deadweight)) 'dead wt',
      if (kinds.contains(MusterKind.other)) others == 1 ? 'other' : '$others other',
    ].join(' · ');

    final tip = [
      DateFormat('EEE, d MMM yyyy').format(day),
      for (final e in entries) '${e.kind.label}: ${musterEntryLine(e)}',
      if (owed) 'Track session ran, but manpower or workshop is not on the muster — see Fill from sessions',
      if (session && !owed) 'Track session ran',
    ].join('\n');

    final cell = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.fromLTRB(6, 5, 5, 4),
      decoration: BoxDecoration(
        color: lead == null
            ? mc.field.withAlpha(future ? 60 : 130)
            : lead.withAlpha(24),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: isToday
              ? mc.text.withAlpha(170)
              : owed
                  ? mc.amber.withAlpha(150)
                  : lead == null
                      ? mc.edge.withAlpha(future ? 20 : 40)
                      : lead.withAlpha(90),
          width: isToday || owed ? 1.3 : 1,
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          // Expanded rather than Text + Spacer: on a phone's narrow day the
          // flag may leave too little room, and the number is then cut off
          // instead of overflowing.
          Expanded(
            child: Text('${day.day}',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                style: GoogleFonts.spaceGrotesk(
                    color: kinds.isEmpty
                        ? (future ? (mc.isDark ? mc.muted.withAlpha(110) : mc.textFaint) : mc.muted)
                        : mc.text,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800)),
          ),
          if (session || owed)
            Icon(Icons.flag_rounded,
                size: 11, color: owed ? mc.amber : mc.muted.withAlpha(200)),
        ]),
        const SizedBox(height: 3),
        Expanded(
          child: ClipRect(
            child: LayoutBuilder(builder: (context, c) {
              final s = (c.maxWidth / 5.5).clamp(11.0, 20.0);
              final words = c.maxWidth >= 96 && caption.isNotEmpty && c.maxHeight >= s + 14;
              // A phone's narrow day may wrap its pictures past the cell's
              // foot: clipped (the ClipRect above), never an overflow. Each
              // entry is still named in the day's tooltip and its list.
              return OverflowBox(
                alignment: Alignment.topLeft,
                minHeight: 0,
                maxHeight: double.infinity,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                art(s),
                if (words) ...[
                  const SizedBox(height: 2),
                  Text(caption,
                      key: Key('muster-cell-caption-${fillDayKey(day)}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.spaceGrotesk(color: mc.muted, fontSize: 9.5, height: 1.2)),
                ],
              ]),
              );
            }),
          ),
        ),
      ]),
    );

    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 350),
      textStyle: GoogleFonts.spaceGrotesk(color: Colors.white, fontSize: 11, height: 1.45),
      decoration: BoxDecoration(
        color: mc.tip,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.edge.withAlpha(80)),
      ),
      child: onTap == null
          ? cell
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onTap!(day, entries),
                child: cell,
              ),
            ),
    );
  }
}

/// The month in words beside its calendar: each kind's figure, which PO it
/// sits on, which programme it was worked for, and the "other" items.
class _MonthDetails extends StatelessWidget {
  final List<MusterDay> entries;
  final MonthFigures figures;
  const _MonthDetails({required this.entries, required this.figures});

  @override
  Widget build(BuildContext context) {
    Map<String, int> by(MusterKind k, String Function(MusterDay) key, int Function(MusterDay) n) {
      final out = <String, int>{};
      for (final e in entries.where((e) => e.kind == k)) {
        out[key(e)] = (out[key(e)] ?? 0) + n(e);
      }
      return out;
    }

    final mc = MusterColours.of(context);
    String po(MusterDay e) => e.poNumber.trim().isEmpty ? 'no PO' : 'PO ${e.poNumber.trim()}';
    String prog(MusterDay e) => ProjectCatalog.displayName(e.projectName);
    String plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : (many ?? '${one}s')}';

    final blocks = <_Block>[];
    if (figures.manRows > 0) {
      blocks.add(_Block(
        kind: MusterKind.manpower,
        colour: mc.teal,
        title: 'Manpower',
        figure: '${plural(figures.manDays, 'man-day')} over ${plural(figures.manRows, 'day')}',
        lines: [
          for (final e in by(MusterKind.manpower, po, (d) => d.headCount).entries)
            '${e.key}: ${plural(e.value, 'man-day')}',
          for (final e in by(MusterKind.manpower, prog, (d) => d.headCount).entries)
            '${e.key}: ${plural(e.value, 'man-day')}',
        ],
      ));
    }
    if (figures.workshopDays > 0) {
      blocks.add(_Block(
        kind: MusterKind.workshop,
        colour: mc.amber,
        title: 'Workshop',
        figure: '${plural(figures.workshopDays, 'day')} · '
            '${inrFull(figures.workshopAccrued)} accrued (worst case)',
        lines: [
          for (final e in by(MusterKind.workshop, po, (_) => 1).entries)
            '${e.key}: ${plural(e.value, 'day')}',
          for (final e in by(MusterKind.workshop, prog, (_) => 1).entries)
            '${e.key}: ${plural(e.value, 'day')}',
        ],
      ));
    }
    if (figures.deadWeightDays > 0) {
      blocks.add(_Block(
        kind: MusterKind.deadweight,
        colour: mc.dead,
        title: 'Dead weight',
        figure: '${plural(figures.deadWeightDays, 'day')} · '
            '${inrFull(figures.deadWeightDays * kDeadWeightRatePerDay)}',
        lines: const [],
      ));
    }
    if (figures.otherEntries > 0) {
      final others = entries.where((e) => e.kind == MusterKind.other).toList()
        ..sort((a, b) => a.date.compareTo(b.date));
      blocks.add(_Block(
        kind: MusterKind.other,
        colour: mc.other,
        title: 'Other',
        figure: '${plural(figures.otherEntries, 'entry', 'entries')} · a record, not a cost',
        lines: [
          for (final e in others.take(6))
            '${DateFormat('d MMM').format(e.date)} · ${e.item}'
                '${e.quantity == 1 ? '' : ' × ${_qty(e.quantity)}'}',
          if (others.length > 6) 'and ${others.length - 6} more',
        ],
      ));
    }
    if (blocks.isEmpty) {
      return Text('Nothing recorded this month yet.',
          style: GoogleFonts.spaceGrotesk(color: mc.muted, fontSize: 11));
    }
    // A card per kind with its picture. Side by side where the panel is
    // wide (a big monitor left most of it empty, 9 Dec 2026); one under
    // another on a phone or a narrow window.
    return LayoutBuilder(builder: (context, c) {
      const gap = 12.0;
      final cols = (c.maxWidth / 270).floor().clamp(1, blocks.length);
      final w = cols == 1 ? c.maxWidth : (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(spacing: gap, runSpacing: gap, children: [
        for (final b in blocks) SizedBox(width: w, child: b.build(mc)),
      ]);
    });
  }
}

/// One kind's month: its picture, the figure, and where it went.
class _Block {
  final MusterKind kind;
  final Color colour;
  final String title;
  final String figure;
  final List<String> lines;
  const _Block({
    required this.kind,
    required this.colour,
    required this.title,
    required this.figure,
    required this.lines,
  });

  Widget build(MusterColours mc) => Container(
        key: Key('muster-month-card-${kind.name}'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colour.withAlpha(mc.isDark ? 18 : 14),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colour.withAlpha(70)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        MusterKindArt(kind: kind, colour: colour, size: 42),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title.toUpperCase(),
                style: GoogleFonts.spaceGrotesk(
                    color: mc.muted,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8)),
            const SizedBox(height: 2),
            Text(figure,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(
                    color: mc.text, fontSize: 12, fontWeight: FontWeight.w700)),
            for (final l in lines)
              Text(l,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(color: mc.muted, fontSize: 10.5, height: 1.45)),
          ]),
        ),
      ]),
      );
}
