// The this-month strip at the top of the muster (9 Dec 2026): man-days,
// workshop days with what they accrue (worst case), days left on the manpower
// PO the next day draws, and how many track days still lack a muster entry.

import 'package:google_fonts/google_fonts.dart';

import '../../core/app_export.dart';
import '../../services/muster_service.dart';
import '../session_history_screen/dashboard_panels.dart'
    show CountUp, FittedCaption, inrFull, inrShort;
import 'muster_month.dart';
import 'muster_palette.dart';

class MusterMonthStrip extends StatelessWidget {
  final MonthFigures month;

  /// 'December 2026'.
  final String monthLabel;

  /// The PO the next manpower day draws, and its position. Null position
  /// with a null PO means none has days left.
  final String? nextPo;
  final ManpowerPosition? nextPosition;
  final VoidCallback onOpenPoTracker;

  /// Track days with no muster entry, across programmes. Null while the
  /// sessions have not been read (or could not be).
  final int? toCheck;

  /// Opens "Fill from sessions". Null hides the button (read-only users).
  final VoidCallback? onFill;

  const MusterMonthStrip({
    super.key,
    required this.month,
    required this.monthLabel,
    required this.nextPo,
    required this.nextPosition,
    required this.onOpenPoTracker,
    this.toCheck,
    this.onFill,
  });

  static String _n(double v) => v.round().toString();

  @override
  Widget build(BuildContext context) {
    final mc = MusterColours.of(context);
    final pos = nextPosition;
    final left = pos?.daysLeft ?? 0;
    final poColour = pos == null || (pos.isComplete && left <= 0)
        ? mc.red
        : (pos.isComplete && left <= 10 ? mc.amber : mc.teal);

    final tiles = <Widget>[
      _Tile(
        label: 'Man-days',
        value: month.manDays.toDouble(),
        unit: month.manDays == 1 ? 'man-day' : 'man-days',
        colour: mc.teal,
        caption: ['over ${month.manRows} day${month.manRows == 1 ? '' : 's'}'],
      ),
      _Tile(
        label: 'Workshop',
        value: month.workshopDays.toDouble(),
        unit: month.workshopDays == 1 ? 'day' : 'days',
        colour: mc.amber,
        caption: [
          '${inrFull(month.workshopAccrued)} accrued · worst case',
          '${inrFull(month.workshopAccrued)} · worst case',
          '${inrShort(month.workshopAccrued)} worst case',
        ],
      ),
      _Tile(
        label: 'Next manpower PO',
        value: pos == null || !pos.isComplete ? null : left,
        missing: pos == null ? 'None' : '—',
        unit: pos == null || !pos.isComplete
            ? ''
            : (left.round() == 1 ? 'day left' : 'days left'),
        colour: poColour,
        caption: pos == null
            ? const ['No manpower PO with days left', 'No PO with days left']
            : pos.isComplete
                ? ['on PO ${pos.poNumber}', pos.poNumber]
                : ['Days not set on PO ${pos.poNumber}', 'Days not set'],
        action: _Link(label: 'PO Tracker →', onTap: onOpenPoTracker),
      ),
      if (onFill != null)
        _Tile(
          label: 'Track days to fill in',
          value: toCheck?.toDouble(),
          missing: '…',
          unit: toCheck == null ? '' : (toCheck == 1 ? 'day' : 'days'),
          colour: (toCheck ?? 0) > 0 ? mc.amber : mc.green,
          caption: toCheck == null
              ? const ['Reading the track sessions']
              : toCheck == 0
                  ? const ['Every track day is on the muster', 'All on the muster']
                  : const ['Manpower or workshop not recorded', 'Not recorded yet'],
          action: _Link(label: 'Fill from sessions →', onTap: onFill!, strong: true),
        ),
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: mc.glass(edge: mc.teal.withAlpha(46)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.calendar_month, color: mc.teal, size: 15),
          const SizedBox(width: 8),
          Text('THIS MONTH',
              style: GoogleFonts.spaceGrotesk(
                  color: mc.teal,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2)),
          const SizedBox(width: 8),
          Expanded(
            child: Text('$monthLabel · all programmes',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(color: mc.muted, fontSize: 11)),
          ),
        ]),
        const SizedBox(height: 12),
        // No IntrinsicHeight: FittedCaption measures with a LayoutBuilder,
        // which cannot report an intrinsic size. The dividers are a fixed
        // height instead.
        LayoutBuilder(builder: (context, box) {
          Widget line(List<Widget> row) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var i = 0; i < row.length; i++) ...[
                  if (i > 0)
                    Container(
                      width: 1,
                      height: 78,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: mc.edge.withAlpha(40),
                    ),
                  Expanded(child: row[i]),
                ],
              ]);
          if (box.maxWidth >= 480) return line(tiles);
          // A phone: two by two, so each figure, caption and link has room.
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            line(tiles.sublist(0, 2)),
            Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 12), color: mc.edge.withAlpha(40)),
            line(tiles.sublist(2)),
          ]);
        }),
      ]),
    );
  }
}

class _Tile extends StatelessWidget {
  final String label;

  /// Null shows [missing] instead of a figure.
  final double? value;
  final String missing;
  final String unit;
  final Color colour;

  /// Longest first; the first that fits is shown.
  final List<String> caption;
  final Widget? action;

  const _Tile({
    required this.label,
    required this.value,
    required this.unit,
    required this.colour,
    required this.caption,
    this.missing = '—',
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final mc = MusterColours.of(context);
    final big = GoogleFonts.spaceGrotesk(
        color: colour, fontSize: 24, fontWeight: FontWeight.w800, height: 1.1);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.spaceGrotesk(
              color: mc.muted,
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7)),
      const SizedBox(height: 4),
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        value == null
            ? Text(missing, style: big)
            : CountUp(value: value!, format: MusterMonthStrip._n, style: big),
        if (unit.isNotEmpty) ...[
          const SizedBox(width: 5),
          Flexible(
            child: Text(unit,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(color: mc.muted, fontSize: 10.5)),
          ),
        ],
      ]),
      const SizedBox(height: 2),
      FittedCaption(
          options: caption,
          style: GoogleFonts.spaceGrotesk(color: mc.textSoft, fontSize: 10.5)),
      if (action != null) ...[
        const SizedBox(height: 8),
        action!,
      ],
    ]);
  }
}

class _Link extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool strong;
  const _Link({required this.label, required this.onTap, this.strong = false});

  @override
  Widget build(BuildContext context) {
    final mc = MusterColours.of(context);
    return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: strong
                ? const EdgeInsets.symmetric(horizontal: 10, vertical: 5)
                : EdgeInsets.zero,
            decoration: strong
                ? BoxDecoration(
                    color: mc.teal.withAlpha(30),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: mc.teal.withAlpha(120)),
                  )
                : null,
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(
                    color: mc.teal, fontSize: 11.5, fontWeight: FontWeight.w700)),
          ),
        ),
      );
  }
}
