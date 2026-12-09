// The two tiles at the top of the PO Tracker (9 Dec 2026): what is left for
// manpower and for track & workshop. The old Balance Summary card below the
// PO list said "left" a third time; its figures now sit in these tiles.
//
// The TRACK & WORKSHOP tile also carries the run-out date, the work logged
// but not billed yet, and the next PO — from PoBudgetLoader, the same call
// the Projects page makes, so the two pages say the same thing.

import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/app_export.dart';
import '../../services/dashboard_insights.dart' show PoBudget, PoForecast;
import '../session_history_screen/dashboard_panels.dart'
    show CountUp, inrFull, nextPoRequestText;
import 'po_card.dart' show kPoManpowerAccent, kPoMuted, kPoTrackAccent, kPoWarn,
    kPoCritical, poPanelDecoration;
import 'po_tracker_figures.dart';

class PoSummaryTiles extends StatelessWidget {
  final ManpowerSummary manpower;
  final TrackSummary track;

  /// The shared NATRAX budget, once it has loaded; null while loading or if
  /// it could not be worked out.
  final PoBudget? budget;
  final PoForecast? forecast;
  final bool budgetLoading;

  /// One plain line under both tiles: how "left" is worked out.
  final String footnote;

  const PoSummaryTiles({
    super.key,
    required this.manpower,
    required this.track,
    required this.budget,
    required this.forecast,
    required this.budgetLoading,
    required this.footnote,
  });

  @override
  Widget build(BuildContext context) {
    final man = _ManpowerTile(s: manpower);
    final tr = _TrackTile(
        s: track, budget: budget, forecast: forecast, loading: budgetLoading);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      LayoutBuilder(
        builder: (_, c) => c.maxWidth >= 760
            // Equal heights read as one row. Nothing inside a tile measures
            // its own width, so IntrinsicHeight is safe here.
            ? IntrinsicHeight(
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: man),
                      const SizedBox(width: 14),
                      Expanded(child: tr),
                    ]),
              )
            : Column(children: [man, const SizedBox(height: 12), tr]),
      ),
      const SizedBox(height: 8),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(footnote,
            style: GoogleFonts.spaceGrotesk(
                color: kPoMuted, fontSize: 10.5, height: 1.45)),
      ),
    ]);
  }
}

Widget _tileFrame(
        {required String title,
        required IconData icon,
        required Color accent,
        required List<Widget> children}) =>
    Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: poPanelDecoration(edge: accent.withAlpha(80)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: accent, size: 16),
          const SizedBox(width: 8),
          Text(title,
              style: GoogleFonts.spaceGrotesk(
                  color: accent,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1)),
        ]),
        const SizedBox(height: 10),
        ...children,
      ]),
    );

/// The headline figure: counts up once when the page first shows, then
/// glides to a new value on refresh. Scaled down rather than cut if it ever
/// does not fit.
Widget _big(double value, String Function(double) format, {Color? colour}) =>
    FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: CountUp(
        value: value,
        format: format,
        maxLines: 1,
        style: GoogleFonts.spaceGrotesk(
            color: colour ?? Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w800,
            height: 1.15),
      ),
    );

Widget _sub(String s) => Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(s,
          style: GoogleFonts.spaceGrotesk(color: kPoMuted, fontSize: 11)),
    );

Widget _line(String s, {Color colour = Colors.white70, bool bold = false}) =>
    Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Text(s,
          style: GoogleFonts.spaceGrotesk(
              color: colour,
              fontSize: 11.5,
              height: 1.35,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
    );

/// A label on the left, its figure on the right.
Widget _figureRow(String label, String figure,
        {String? note, Color figureColour = Colors.white, bool strong = false}) =>
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: label),
              if (note != null)
                TextSpan(
                    text: '  $note',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 10.5, color: kPoMuted)),
            ]),
            style: GoogleFonts.spaceGrotesk(
                fontSize: 11.5,
                height: 1.35,
                color: strong ? Colors.white : Colors.white70,
                fontWeight: strong ? FontWeight.w700 : FontWeight.w500),
          ),
        ),
        const SizedBox(width: 10),
        Text(figure,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                height: 1.35,
                color: figureColour,
                fontWeight: strong ? FontWeight.w800 : FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()])),
      ]),
    );

Widget _rule() => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(height: 1, color: Colors.white.withAlpha(16)),
    );

class _ManpowerTile extends StatelessWidget {
  final ManpowerSummary s;
  const _ManpowerTile({required this.s});

  @override
  Widget build(BuildContext context) {
    final days = s.daysLeft;
    return _tileFrame(
      title: 'MANPOWER',
      icon: Icons.groups_outlined,
      accent: kPoManpowerAccent,
      children: [
        days != null
            ? _big(days, (v) => '${v.toStringAsFixed(0)} days left')
            : _big(s.moneyLeft, (v) => '${inrFull(v)} left'),
        _sub(days != null
            ? '${inrFull(s.moneyLeft)} left on ${poCount(s.openCount)}'
            : 'on ${poCount(s.openCount)} · days not recorded'),
        const SizedBox(height: 8),
        _figureRow('Invoiced so far', inrFull(s.invoiced),
            note: 'all manpower POs'),
        if (s.nextPo != null) _line('Next muster day books to PO ${s.nextPo}'),
        if (s.daysUnbilled > 0)
          _line('${dayCount(s.daysUnbilled)} worked, not invoiced yet',
              colour: kPoWarn, bold: true),
      ],
    );
  }
}

class _TrackTile extends StatelessWidget {
  final TrackSummary s;
  final PoBudget? budget;
  final PoForecast? forecast;
  final bool loading;
  const _TrackTile(
      {required this.s,
      required this.budget,
      required this.forecast,
      required this.loading});

  @override
  Widget build(BuildContext context) {
    final b = budget;
    return _tileFrame(
      title: 'TRACK & WORKSHOP',
      icon: Icons.route_outlined,
      accent: kPoTrackAccent,
      children: [
        _big(s.moneyLeft, (v) => '${inrFull(v)} left'),
        _sub('on ${poCount(s.openCount)} · ${inrFull(s.invoiced)} invoiced so far'),
        const SizedBox(height: 8),
        if (b != null)
          ..._budgetLines(context, b)
        else if (loading)
          Row(children: [
            const SizedBox(
                width: 11,
                height: 11,
                child: CircularProgressIndicator(
                    strokeWidth: 1.6, color: kPoTrackAccent)),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Working out when the money runs out…',
                  style: GoogleFonts.spaceGrotesk(
                      color: kPoMuted, fontSize: 11)),
            ),
          ])
        else
          _line(
              'Run-out date and next PO not shown: the logged work could not '
              'be read. Refresh to try again.',
              colour: kPoMuted),
        if (s.workshopDays > 0)
          _line(
              '${dayCount(s.workshopDays)} of workshop in the muster, accrued '
              'at ₹5,000 a day (worst case)',
              colour: kPoMuted),
      ],
    );
  }

  List<Widget> _budgetLines(BuildContext context, PoBudget b) {
    final w = TrackBudgetWords.of(b);
    final f = forecast;
    return [
      _figureRow('Logged, not billed yet', inrFull(b.unbilled),
          note: w.unbilledWhen),
      if (w.workshopNote != null)
        Padding(
          padding: const EdgeInsets.only(left: 10, bottom: 1),
          child: Text(w.workshopNote!,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 10.5, color: kPoMuted, height: 1.35)),
        ),
      _figureRow(w.freeLabel, inrFull(b.free.abs()),
          figureColour: b.isShort ? kPoCritical : Colors.white, strong: true),
      const SizedBox(height: 4),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
              w.runOutIsWarning
                  ? Icons.warning_amber_rounded
                  : Icons.event_outlined,
              size: 13,
              color: w.runOutIsWarning ? kPoWarn : kPoMuted),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(w.runOut,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 11.5,
                  height: 1.35,
                  color: w.runOutIsWarning ? kPoWarn : Colors.white)),
        ),
      ]),
      if (f != null) ...[
        _rule(),
        _NextPo(forecast: f, budget: b),
      ],
      const SizedBox(height: 6),
    ];
  }
}

class _NextPo extends StatelessWidget {
  final PoForecast forecast;
  final PoBudget budget;
  const _NextPo({required this.forecast, required this.budget});

  @override
  Widget build(BuildContext context) {
    final w = NextPoWords.of(forecast, budget);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text('NEXT PO',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 10,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w800,
                color: Colors.white70)),
        const SizedBox(width: 6),
        Text('estimate',
            style: GoogleFonts.spaceGrotesk(fontSize: 10, color: kPoMuted)),
        const Spacer(),
        Tooltip(
          message: 'Copy the working, for a PO request email',
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () async {
              // Looked up before the wait: the tile may rebuild meanwhile.
              final messenger = ScaffoldMessenger.maybeOf(context);
              await Clipboard.setData(ClipboardData(
                  text: nextPoRequestText(forecast, budget)));
              messenger?.showSnackBar(const SnackBar(
                content: Text('Copied. Paste it into your PO request.'),
                duration: Duration(seconds: 3),
              ));
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.copy_rounded,
                    size: 13, color: AppTheme.primary),
                const SizedBox(width: 4),
                Text('Copy',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 11,
                        color: AppTheme.primary,
                        fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        ),
      ]),
      const SizedBox(height: 4),
      if (w.ask != null)
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 8,
          runSpacing: 2,
          children: [
            Text(w.ask!,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: kPoWarn,
                    height: 1.1)),
            Padding(
              padding: const EdgeInsets.only(bottom: 1),
              child: Text(w.when,
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 11.5,
                      color: Colors.white,
                      fontWeight: FontWeight.w600)),
            ),
          ],
        )
      else
        _line(w.when, colour: Colors.white),
      const SizedBox(height: 3),
      Text(w.basis,
          style: GoogleFonts.spaceGrotesk(
              fontSize: 10.5, color: kPoMuted, height: 1.35)),
    ]);
  }
}
