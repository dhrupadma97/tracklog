// The Projects dashboard's new pieces (8 Dec 2026): the spend trend on each
// card, the programme timeline, and the NATRAX PO budget. The figures come
// from services/dashboard_insights.dart; this file only draws them.
//
// Chart rules followed here (the dataviz checklist): text is always in the
// text inks, never in a series colour; each timeline row is named, so a
// programme is never told apart by colour alone; marks are thin with 2px
// gaps; every hover value is also printed or reachable another way.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../services/dashboard_insights.dart';
import '../../services/project_catalog.dart';
import '../../theme/admin_tone.dart';

const kInkPrimary = Colors.white;
const kInkSecondary = Color(0xFF94A3B8);
const kInkMuted = Color(0xFF6B7490);
const kCyan = Color(0xFF00F3FF);
const _warn = Color(0xFFFFB547);
const _critical = Color(0xFFFF6B6B);

/// The inks above by theme. On the website (dark) each is exactly the
/// constant above; in the light Android Admin app (lib/theme/admin_tone.dart)
/// each reads at 4.5:1 or better on white. Other screens still use the
/// constants, which are unchanged.
class PanelInk {
  const PanelInk._(this.light);
  factory PanelInk.of(BuildContext context) => PanelInk._(context.isLight);

  final bool light;
  Color get primary => light ? LightTone.ink : kInkPrimary;
  Color get secondary => light ? LightTone.inkSoft : kInkSecondary;
  Color get muted => light ? LightTone.faint : kInkMuted;
  Color get cyan => light ? LightTone.teal : kCyan;
  Color get warn => light ? LightTone.amber : _warn;
  Color get critical => light ? LightTone.red : _critical;

  /// Hairlines and faint fills, always at a low alpha: white on dark, the
  /// navy ink on light.
  Color get hair => light ? const Color(0xFF0A1025) : Colors.white;

  /// The small chips that sit on the chart (Today, a waiting slot).
  Color get chip => light ? LightTone.card : const Color(0xFF0B1220);
}

final _inrCompact =
    NumberFormat.compactCurrency(locale: 'en_IN', symbol: '₹', decimalDigits: 1);
final _inrFull =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

/// ₹14.2L / ₹48K / ₹0.
String inrShort(double v) => v == 0 ? '₹0' : _inrCompact.format(v);

/// ₹14,87,719.
String inrFull(double v) => _inrFull.format(v);

String monthName(String key, {bool year = false}) =>
    DateFormat(year ? 'MMM yyyy' : 'MMM').format(monthStartOf(key));

/// Months as a reader says them: 'Nov–Dec 2026', 'Aug, Nov–Dec 2026',
/// 'Dec 2026–Jan 2027'. Runs of consecutive months collapse; the year is
/// said once when every month shares it. More than three runs read as a
/// count from the oldest.
String monthRunsText(List<String> months) {
  if (months.isEmpty) return '';
  final sorted = months.toSet().toList()..sort();
  final runs = <List<String>>[];
  for (final m in sorted) {
    if (runs.isNotEmpty && addMonths(runs.last.last, 1) == m) {
      runs.last.add(m);
    } else {
      runs.add([m]);
    }
  }
  if (runs.length > 3) {
    return '${sorted.length} months, oldest ${monthName(sorted.first, year: true)}';
  }
  final oneYear = sorted.first.substring(0, 4) == sorted.last.substring(0, 4);
  String name(String m) => monthName(m, year: !oneYear);
  final text = runs
      .map((r) => r.length == 1 ? name(r.first) : '${name(r.first)}–${name(r.last)}')
      .join(', ');
  return oneYear ? '$text ${sorted.first.substring(0, 4)}' : text;
}

/// One line of text in the first of [options] that fits, longest first.
/// Measured rather than ellipsised, so a figure is never cut in half; the
/// last option still ellipsises if even it does not fit. A little room is
/// held back because Google Fonts can arrive after the first measurement.
class FittedCaption extends StatelessWidget {
  final List<String> options;
  final TextStyle style;
  const FittedCaption({super.key, required this.options, required this.style});

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    return LayoutBuilder(builder: (_, c) {
      var chosen = options.last;
      for (final o in options) {
        final tp = TextPainter(
          text: TextSpan(text: o, style: style),
          maxLines: 1,
          textDirection: direction,
          textScaler: scaler,
        )..layout();
        final fits = tp.width <= c.maxWidth * 0.94;
        tp.dispose();
        if (fits) {
          chosen = o;
          break;
        }
      }
      return Text(chosen,
          maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: style);
    });
  }
}

/// The glass panel every dashboard section sits on. [light]: a white card
/// with a thin edge and a soft shadow, for the light Android app.
BoxDecoration glassPanel({Color? edge, bool light = false}) => light
    ? BoxDecoration(
        color: LightTone.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: edge ?? LightTone.line),
        boxShadow: [
          BoxShadow(color: const Color(0xFF0A1025).withAlpha(14), blurRadius: 18, offset: const Offset(0, 4)),
        ],
      )
    : BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withOpacity(0.045),
          const Color(0xFF0B1220).withOpacity(0.78),
        ],
      ),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: edge ?? Colors.white.withOpacity(0.08)),
      boxShadow: [
        BoxShadow(color: Colors.black.withOpacity(0.35), blurRadius: 24),
      ],
    );

Widget _panelIcon(IconData icon, PanelInk ink) => Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: ink.cyan.withOpacity(0.08),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: ink.cyan.withOpacity(0.25)),
      ),
      child: Icon(icon, size: 15, color: ink.cyan),
    );

Widget _panelHeader(PanelInk ink, IconData icon, String title, String subtitle,
    {Widget? trailing}) {
  return Row(children: [
    _panelIcon(icon, ink),
    const SizedBox(width: 10),
    Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 14, fontWeight: FontWeight.w800, color: ink.primary)),
        Text(subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: ink.secondary)),
      ]),
    ),
    if (trailing != null) trailing,
  ]);
}

/// A section folded to one line, opened in place with a tap: the light
/// Android app's phone layout (the owner, 9 Dec 2026: "admin apk is very
/// cluttered"). [summary] is the section's main figure in words, so the
/// folded line still answers the question; [child] is the section itself.
class FoldPanel extends StatefulWidget {
  final IconData icon;
  final String title;
  final String summary;

  /// The summary in the alert red (a PO already short).
  final bool alert;
  final bool initiallyOpen;
  final Widget child;

  const FoldPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.child,
    this.alert = false,
    this.initiallyOpen = false,
  });

  @override
  State<FoldPanel> createState() => _FoldPanelState();
}

class _FoldPanelState extends State<FoldPanel> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final ink = PanelInk.of(context);
    return Container(
      decoration: glassPanel(light: ink.light),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => setState(() => _open = !_open),
            child: Semantics(
              button: true,
              expanded: _open,
              child: Padding(
                // At least 48 px tall, a thumb's width.
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Row(children: [
                  _panelIcon(widget.icon, ink),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 13.5, fontWeight: FontWeight.w800, color: ink.primary)),
                      const SizedBox(height: 2),
                      Text(widget.summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: widget.alert ? ink.critical : ink.secondary)),
                    ]),
                  ),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: _open ? 0.25 : 0,
                    duration: motionOf(context, const Duration(milliseconds: 200)),
                    child: Icon(Icons.chevron_right_rounded, size: 24, color: ink.secondary),
                  ),
                ]),
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: motionOf(context, const Duration(milliseconds: 240)),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _open
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: widget.child,
                )
              : const SizedBox(width: double.infinity),
        ),
      ]),
    );
  }
}

// ─── Spend trend (on each card) ──────────────────────────────────────────────

/// Six months of a programme's spend: a caption on the left, the line on the
/// right. The line is in the de-emphasis grey and only the latest point wears
/// the card's colour, so it reads as "where it is now".
class SpendTrendRow extends StatelessWidget {
  final SpendTrend trend;
  final Color accent;

  /// Words for a programme with nothing logged yet.
  final String emptyText;

  const SpendTrendRow({
    super.key,
    required this.trend,
    required this.accent,
    this.emptyText = 'No spend logged yet',
  });

  @override
  Widget build(BuildContext context) {
    final ink = PanelInk.of(context);
    if (trend.isEmpty) {
      return SizedBox(
        height: 40,
        child: Row(children: [
          Icon(Icons.hourglass_empty_rounded, size: 13, color: ink.muted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(emptyText,
                maxLines: 2,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 11, color: ink.secondary, height: 1.3)),
          ),
        ]),
      );
    }
    final change = trend.change;
    final arrow = change == null
        ? ''
        : change > 0.005
            ? '▲ '
            : change < -0.005
                ? '▼ '
                : '';
    // A closed programme reads as its peak and the window it ran in; a live
    // one as last month against the month before, plus this month so far.
    final headlineText = trend.live
        ? '  in ${monthName(trend.headlineMonth)}'
        : '  peak, ${monthName(trend.headlineMonth)}';
    // Longest first: the caption takes the first that fits the card. With
    // three or four cards across, the full line does not (8 Dec 2026), and
    // an ellipsis cut the "so far" figure in half. This month's figure is
    // also on the last point's tooltip, so the shortest form loses nothing.
    // A closed programme has no compare month (''), so nothing to say.
    final vs = !trend.live
        ? null
        : change != null
            ? '$arrow${(change.abs() * 100).round()}% vs ${monthName(trend.compareMonth)}'
            : trend.headline > 0
                ? 'none in ${monthName(trend.compareMonth)}'
                : null;
    final soFar = inrShort(trend.soFar);
    final secondLines = trend.live
        ? [
            [if (vs != null) vs, '$soFar so far in ${monthName(trend.months.last)}']
                .join('  ·  '),
            [if (vs != null) vs, '$soFar so far'].join(' · '),
            vs ?? '$soFar so far',
          ]
        : [
            '6 months to ${monthName(trend.months.last, year: true)}',
            'to ${monthName(trend.months.last, year: true)}',
          ];
    return SizedBox(
      height: 40,
      child: Row(children: [
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                    text: inrShort(trend.headline),
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 13, fontWeight: FontWeight.w800, color: ink.primary),
                  ),
                  TextSpan(
                    text: headlineText,
                    style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: ink.secondary),
                  ),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              FittedCaption(
                options: secondLines,
                style: GoogleFonts.spaceGrotesk(fontSize: 9.5, color: ink.secondary),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(flex: 4, child: Sparkline(trend: trend, accent: accent)),
      ]),
    );
  }
}

class Sparkline extends StatelessWidget {
  final SpendTrend trend;
  final Color accent;
  const Sparkline({super.key, required this.trend, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      // The line draws itself left to right once, then its latest point
      // pops in: the eye lands on "where it is now" last.
      Positioned.fill(
        child: RepaintBoundary(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: motionOf(context, const Duration(milliseconds: 1000)),
            curve: Curves.easeOutCubic,
            builder: (_, p, __) => CustomPaint(
                painter: _SparkPainter(trend.values, accent, trend.live,
                    progress: p, light: context.isLight)),
          ),
        ),
      ),
      // One hover target per month, the full height: far bigger than the
      // point it describes.
      Positioned.fill(
        child: Row(children: [
          for (var i = 0; i < trend.months.length; i++)
            Expanded(
              child: Tooltip(
                message: '${monthName(trend.months[i], year: true)}'
                    '${trend.live && i == trend.months.length - 1 ? ' (so far)' : ''}'
                    ' · ${inrFull(trend.values[i])}',
                waitDuration: const Duration(milliseconds: 150),
                child: const SizedBox.expand(),
              ),
            ),
        ]),
      ),
    ]);
  }
}

class _SparkPainter extends CustomPainter {
  final List<double> values;
  final Color accent;

  /// The last point is a month still running: drawn as a ring, not a dot.
  final bool lastIsPartial;

  /// How much of the line is drawn, 0..1 (the draw-in on first show).
  final double progress;

  /// The light Android app: the line in the navy ink on a white card.
  final bool light;

  _SparkPainter(this.values, this.accent, this.lastIsPartial,
      {this.progress = 1, this.light = false});

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final hair = light ? const Color(0xFF0A1025) : Colors.white;
    const pad = 5.0;
    final top = values.fold<double>(0, (s, v) => v > s ? v : s);
    final step = values.length == 1 ? 0.0 : size.width / values.length;
    Offset at(int i) {
      final x = step / 2 + step * i;
      final y = top <= 0
          ? size.height - pad
          : size.height - pad - (values[i] / top) * (size.height - pad * 2);
      return Offset(x, y);
    }

    // Baseline hairline.
    canvas.drawLine(
      Offset(0, size.height - pad + 0.5),
      Offset(size.width, size.height - pad + 0.5),
      Paint()
        ..color = hair.withOpacity(light ? 0.12 : 0.08)
        ..strokeWidth = 1,
    );

    final line = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }
    final area = Path.from(line)
      ..lineTo(at(values.length - 1).dx, size.height - pad)
      ..lineTo(at(0).dx, size.height - pad)
      ..close();
    canvas.save();
    if (progress < 1) {
      canvas.clipRect(Rect.fromLTWH(-4, -4, size.width * progress + 4, size.height + 8));
    }
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [hair.withOpacity(0.10), hair.withOpacity(0.0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = hair.withOpacity(0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();

    // The latest point grows in over the last tenth of the draw.
    final pop = ((progress - 0.9) / 0.1).clamp(0.0, 1.0);
    if (pop <= 0) return;
    final last = at(values.length - 1);
    // A 2px ring in the card's surface keeps the marker off the line.
    canvas.drawCircle(last, 5.5 * pop,
        Paint()..color = light ? LightTone.card : const Color(0xFF0D1520));
    if (lastIsPartial) {
      canvas.drawCircle(
          last,
          3.5 * pop,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2);
    } else {
      canvas.drawCircle(last, 4 * pop, Paint()..color = accent);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.values != values ||
      old.accent != accent ||
      old.lastIsPartial != lastIsPartial ||
      old.progress != progress ||
      old.light != light;
}

// ─── Programme timeline ──────────────────────────────────────────────────────

/// Every programme on one time axis: when it ran, how busy each month was,
/// and what is still waiting for its vehicle.
class ProgrammeTimelinePanel extends StatelessWidget {
  final ProgrammeTimeline timeline;
  final Color Function(String key) accentFor;

  /// Inside a [FoldPanel], which has the card and the title: the chart
  /// alone, under its one-line note.
  final bool bare;

  const ProgrammeTimelinePanel({
    super.key,
    required this.timeline,
    required this.accentFor,
    this.bare = false,
  });

  static const _note = 'Billable track sessions by month. The darker the month, the busier.';

  static const _gutter = 176.0;
  static const _rowHeight = 38.0;
  static const _barHeight = 12.0;

  /// Narrower than this (a phone, 9 Dec 2026), each name goes on its own
  /// line above its row and the chart takes the full width. Beside the
  /// 176 px name column, a 360 px phone left the chart about 120 px for
  /// fifteen months.
  static const _stackBelow = 480.0;

  /// A stacked row's chart band: room for the dot and the 20 px slot.
  static const _stackedRowHeight = 26.0;

  @override
  Widget build(BuildContext context) {
    final t = timeline;
    final ink = PanelInk.of(context);
    final chart = LayoutBuilder(builder: (ctx, c) {
          final stacked = c.maxWidth < _stackBelow;
          final gutter = stacked ? 0.0 : _gutter;
          final w = (c.maxWidth - gutter).clamp(120.0, double.infinity);
          double x(DateTime d) => t.position(d) * w;
          final todayX = x(t.today);
          final months = t.months;
          final gridXs = [for (final m in months) x(monthStartOf(m))];
          // Every month named while there is room ("Jan '27" needs about
          // 40px), else every second or third; the gridlines stay monthly.
          final spacing = months.isEmpty ? w : w / months.length;
          final step = spacing >= 42 ? 1 : (spacing >= 24 ? 2 : 3);
          return Column(children: [
            // Month axis.
            SizedBox(
              height: 18,
              child: Row(children: [
                SizedBox(width: gutter),
                SizedBox(
                  width: w,
                  child: Stack(clipBehavior: Clip.none, children: [
                    for (var i = 0; i < months.length; i += step)
                      Positioned(
                        left: x(monthStartOf(months[i])) + 4,
                        top: 0,
                        child: Text(
                          monthStartOf(months[i]).month == 1 || i == 0
                              ? DateFormat("MMM ''yy").format(monthStartOf(months[i]))
                              : monthName(months[i]),
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 9.5, color: ink.muted, fontWeight: FontWeight.w600),
                        ),
                      ),
                    Positioned(
                      left: todayX - 18,
                      top: 0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: ink.chip,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: ink.hair.withOpacity(0.25)),
                        ),
                        child: Text('Today',
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 8.5,
                                color: ink.primary,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 6),
            // The chart sweeps in from the left once, the names already in
            // place. Built once and only clipped while it plays.
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: motionOf(ctx, const Duration(milliseconds: 1100)),
              curve: Curves.easeInOutCubic,
              child: Stack(children: [
                // Month gridlines and the today line, behind every row.
                // Stacked, each row draws its own, so none crosses a name.
                if (!stacked)
                  Positioned.fill(
                    left: _gutter,
                    child: CustomPaint(
                      painter: _GridPainter(gridXs, todayX, hair: ink.hair),
                    ),
                  ),
                Column(children: [
                  for (final r in t.rows)
                    _row(r, w, x, todayX, t.from, ink,
                        stacked: stacked, gridXs: gridXs),
                ]),
              ]),
              builder: (_, v, chart) => v >= 1
                  ? chart!
                  : ClipRect(clipper: _RevealClipper(v, from: gutter), child: chart),
            ),
          ]);
        });
    if (bare) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_note, style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: ink.secondary)),
        const SizedBox(height: 12),
        chart,
      ]);
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      decoration: glassPanel(light: ink.light),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _panelHeader(
          ink,
          Icons.view_timeline_outlined,
          'Programme timeline',
          _note,
        ),
        const SizedBox(height: 14),
        chart,
      ]),
    );
  }

  /// [stacked]: the phone layout, the name above a full-width band with its
  /// own [gridXs] gridlines. Otherwise the name sits in the gutter.
  Widget _row(TimelineRow r, double w, double Function(DateTime) x, double todayX,
      DateTime from, PanelInk ink,
      {bool stacked = false, List<double> gridXs = const []}) {
    final accent = accentFor(r.key);
    final rh = stacked ? _stackedRowHeight : _rowHeight;
    final status = switch (r.status) {
      ProgrammeStatus.active when r.idle =>
        'Idle ${daysSince(r.lastSession!, timeline.today)}d',
      ProgrammeStatus.active => 'Active',
      ProgrammeStatus.paused => 'Paused',
      ProgrammeStatus.upcoming => 'Upcoming',
      ProgrammeStatus.completed => 'Closed',
    };
    final marks = <Widget>[];
    String? endLabel;
    double endLabelX = 0;
    // The count sits under the name, in the gutter, where it always has
    // room. On the chart it could only go after the line's end, and for a
    // running programme that is today: once the axis filled up the label
    // was pushed back over today's own marks (8 Dec 2026).
    var subtitle = status;
    String? detail;

    if (r.hasStarted) {
      final first = r.firstSession!;
      final lastExclusive = r.lastSession!.add(const Duration(days: 1));
      final fmt = DateFormat('d MMM yyyy');
      final count = '${r.sessions} session${r.sessions == 1 ? '' : 's'}';
      subtitle = '$status · $count';
      detail = '${r.name} · $status · $count, '
          '${fmt.format(first)} to ${fmt.format(r.lastSession!)}';
      // A running or paused programme's line runs on to today; anything
      // else stops at its end (last session, or for a closed one the
      // completion date if later). Idle is Active but stopped: it ends at
      // its last session, so the chart shows the gap since.
      final live = (r.status == ProgrammeStatus.active && !r.idle) ||
          r.status == ProgrammeStatus.paused;
      final endDay = r.barEnd!.add(const Duration(days: 1));
      final lineEndX = live ? todayX : x(endDay);
      final busiest = r.busiestMonth;
      final top = (rh - _barHeight) / 2;

      // The thin line first, underneath: the programme's span, quiet months
      // included. Without it a stray entry months after the work stopped
      // would draw as one long block, as though it ran the whole time. A
      // programme that ended before the axis starts has no line at all.
      final lineLeft = x(first);
      if (live || endDay.isAfter(from)) {
        marks.add(Positioned(
          left: lineLeft,
          top: rh / 2 - 1,
          child: Container(
            width: (lineEndX - lineLeft).clamp(1.0, w),
            height: 2,
            color: accent.withOpacity(0.35),
          ),
        ));
      }
      if (live) {
        // Running now pulses; paused holds still.
        marks.add(Positioned(
          left: todayX - 9,
          top: rh / 2 - 9,
          child: PulseDot(
            color: accent,
            pulsing: r.status == ProgrammeStatus.active,
          ),
        ));
      }

      // Then one block per month that had sessions, from its first worked
      // day to its last, darker when busier.
      final months = r.sessionsByMonth.keys.toList()..sort();
      for (var i = 0; i < months.length; i++) {
        final span = r.daysByMonth[months[i]];
        final ms = monthStartOf(months[i]);
        final me = monthStartOf(addMonths(months[i], 1));
        final s = span?.first ?? (ms.isBefore(first) ? first : ms);
        final e = span == null
            ? (me.isAfter(lastExclusive) ? lastExclusive : me)
            : span.last.add(const Duration(days: 1));
        // Before the axis starts: not drawn, rather than piled up as 4px
        // stubs at its left edge. It is still in the count and the tooltip.
        if (!e.isAfter(from)) continue;
        final left = x(s);
        // A 2px surface gap at the end of each block, so two busy months
        // never merge into one; never thinner than 4px.
        final width = math.max(4.0, x(e) - left - 2);
        final n = r.sessionsByMonth[months[i]]!;
        final opacity = 0.4 + 0.6 * (n / (busiest == 0 ? 1 : busiest));
        marks.add(Positioned(
          left: left,
          top: top,
          child: Tooltip(
            message: '${r.name} · ${monthName(months[i], year: true)} · '
                '$n session${n == 1 ? '' : 's'}',
            waitDuration: const Duration(milliseconds: 120),
            child: Container(
              width: width,
              height: _barHeight,
              decoration: BoxDecoration(
                color: accent.withOpacity(opacity),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ));
      }
      // "Ended" only for a closed programme: one marked upcoming or paused
      // that has a session logged has not ended, it has a last day.
      endLabel = r.status == ProgrammeStatus.completed
          ? 'ended ${DateFormat("MMM ''yy").format(r.barEnd!)}'
          : 'last ${DateFormat('d MMM').format(r.lastSession!)}';
      endLabelX = (endDay.isAfter(from) || live ? lineEndX : 0) + 8;
    } else {
      // Waiting for the vehicle: a slot just after today, no dates claimed.
      // Not "Next": with two programmes waiting, both would claim it.
      // Shorter words where the chart is narrow, and never past its edge.
      // The slot is capped at the room it has, so whatever the font it
      // cannot cross the panel's edge.
      final room = w - (todayX + 6);
      final long = room >= 170;
      const shortWidth = 84.0;
      final fitsRight = room >= shortWidth;
      marks.add(Positioned(
        left: fitsRight ? todayX + 6 : math.max(0.0, w - shortWidth),
        top: (rh - 20) / 2,
        child: Container(
          height: 20,
          constraints: BoxConstraints(maxWidth: fitsRight ? room : shortWidth),
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: ink.light ? LightTone.card : const Color(0xFF0D1524),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: accent.withOpacity(0.55)),
          ),
          // As wide as its words, no wider: a slot stretched to the edge read
          // as a planned Dec-Mar run, a date range nobody has given.
          child: Align(
            widthFactor: 1,
            child: Text(long ? 'Start date to be confirmed' : 'Date TBC',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 9.5, color: ink.primary, fontWeight: FontWeight.w600)),
          ),
        ),
      ));
    }

    // The end date, just after the line, only where it fits: never moved
    // back over the marks it describes. Today's line leaves at least ~90px
    // after it at the narrowest side-by-side layout, enough for "last 22
    // Nov"; where even that is missing, the date is in the name's tooltip.
    if (endLabel != null) {
      const labelWidth = 80.0;
      if (endLabelX + labelWidth <= w) {
        marks.add(Positioned(
          left: endLabelX,
          top: (rh - 16) / 2,
          child: SizedBox(
            width: labelWidth,
            height: 16,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(endLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(fontSize: 10, color: ink.secondary)),
            ),
          ),
        ));
      } else if (stacked) {
        // No room after the line on a phone, but the name's line has it.
        subtitle = '$subtitle · $endLabel';
      }
    }

    if (stacked) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Tooltip(
                message: detail ?? '${r.name} · $status · nothing logged yet',
                waitDuration: const Duration(milliseconds: 200),
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: r.name,
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: ink.primary)),
                    TextSpan(
                        text: '   $subtitle',
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 10.5, color: ink.secondary)),
                  ]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ]),
        ),
        SizedBox(
          width: w,
          height: rh,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              child: CustomPaint(
                  painter: _GridPainter(gridXs, todayX, todayFrom: 0, hair: ink.hair)),
            ),
            ...marks,
          ]),
        ),
      ]);
    }

    return SizedBox(
      height: _rowHeight,
      child: Row(children: [
        SizedBox(
          width: _gutter,
          child: Row(children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Tooltip(
                message: detail ?? '${r.name} · $status · nothing logged yet',
                waitDuration: const Duration(milliseconds: 200),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(r.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: ink.primary)),
                    Text(subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.spaceGrotesk(fontSize: 9.5, color: ink.secondary)),
                  ],
                ),
              ),
            ),
          ]),
        ),
        SizedBox(
          width: w,
          height: _rowHeight,
          child: Stack(clipBehavior: Clip.none, children: marks),
        ),
      ]),
    );
  }
}

class _GridPainter extends CustomPainter {
  final List<double> xs;
  final double todayX;

  /// Where the today line starts: 6 px above the rows, up to the axis, or
  /// at 0 for a stacked row's own band.
  final double todayFrom;

  /// The lines' colour, at a low alpha: white on dark, navy on light.
  final Color hair;
  _GridPainter(this.xs, this.todayX, {this.todayFrom = -6, this.hair = Colors.white});

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = hair.withOpacity(0.06)
      ..strokeWidth = 1;
    for (final x in xs) {
      canvas.drawLine(Offset(x + 0.5, 0), Offset(x + 0.5, size.height), grid);
    }
    canvas.drawLine(
      Offset(todayX, todayFrom),
      Offset(todayX, size.height),
      Paint()
        ..color = hair.withOpacity(0.35)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.todayX != todayX ||
      old.xs != xs ||
      old.todayFrom != todayFrom ||
      old.hair != hair;
}

// ─── PO budget ───────────────────────────────────────────────────────────────

/// The NATRAX track & workshop PO pool: what is invoiced, what is logged but
/// not billed yet, what is free, and roughly when it runs out.
class PoBudgetPanel extends StatelessWidget {
  final PoBudget budget;
  final VoidCallback? onOpen;

  /// The next PO to raise; the section is left out when null.
  final PoForecast? forecast;

  /// Inside a [FoldPanel], which has the card and the title: the figures
  /// alone, and a plain link to the PO Tracker in place of tapping the
  /// whole panel.
  final bool bare;

  const PoBudgetPanel(
      {super.key, required this.budget, this.onOpen, this.forecast, this.bare = false});

  @override
  Widget build(BuildContext context) {
    final ink = PanelInk.of(context);
    final b = budget;
    final value = b.value;
    final usedShare = value <= 0 ? 1.0 : ((b.invoiced + b.unbilled) / value);
    // The fill carries severity: calm until 80% is committed, amber to 95%,
    // red past it or once logged work exceeds what is left.
    final fill = b.isShort || usedShare >= 0.95
        ? ink.critical
        : usedShare >= 0.8
            ? ink.warn
            : ink.cyan;
    final pos = b.openPos.isEmpty
        ? 'No open PO on record'
        : b.openPos.length <= 2
            ? 'PO ${b.openPos.join(' + ')}'
            : '${b.openPos.length} open POs';

    // Which months, by name: a month left out of the invoices shows up here
    // as an odd one out ("Aug, Nov–Dec 2026") rather than hiding in a total.
    final unbilledWhen = b.unbilled == 0
        ? null
        : b.lastBilledMonth == null
            ? 'nothing invoiced yet'
            : monthRunsText(b.unbilledMonths);

    String runOut;
    IconData runIcon = Icons.event_outlined;
    Color runInk = ink.secondary;
    if (b.isShort) {
      // Worst case: muster workshop days count at the full ₹5,000.
      runOut = 'Logged work is already ${inrShort(-b.free)} more than is left'
          '${b.unbilledWorkshop > 0 ? ', counting workshop at the full day rate' : ''}. '
          'A new PO may be needed before it is billed.';
      runIcon = Icons.error_outline_rounded;
      runInk = ink.critical;
    } else if (b.runsOutAround == null) {
      runOut = 'No NATRAX spend in ${monthName(b.burnMonths.first)}–'
          '${monthName(b.burnMonths.last)}, so no run-out date yet.';
    } else {
      runOut = 'At ${inrShort(b.burnPerMonth)} a month (${monthName(b.burnMonths.first)}–'
          '${monthName(b.burnMonths.last)} average), this lasts until about '
          '${DateFormat('MMM yyyy').format(b.runsOutAround!)}.';
      if ((b.monthsLeft ?? 99) < 2) {
        runIcon = Icons.warning_amber_rounded;
        runInk = ink.warn;
      }
    }

    final figures = <Widget>[
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          CountUp(value: b.free.abs(), format: inrShort,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: b.isShort ? ink.critical : ink.primary,
                  height: 1)),
          const SizedBox(width: 8),
          // Flexible: on a phone a large figure and these words can need
          // more than the line; the words wrap instead of running off it.
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(b.isShort ? 'short' : 'free to book',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 12, color: ink.secondary, fontWeight: FontWeight.w600)),
            ),
          ),
        ]),
        const SizedBox(height: 4),
        Text('once the work already logged is billed · an estimate',
            style: GoogleFonts.spaceGrotesk(fontSize: 10, color: ink.muted)),
        const SizedBox(height: 14),
        _meter(fill, ink),
        const SizedBox(height: 12),
        _line(ink, fill, 'Invoiced on open POs', inrFull(b.invoiced)),
        _line(ink, fill.withOpacity(0.45), 'Logged, not billed yet', inrFull(b.unbilled),
            note: unbilledWhen),
        // The billing rule: workshop accrued at ₹5,000 a day is a ceiling,
        // and is said to be one wherever it is shown.
        if (b.unbilledWorkshop > 0)
          Padding(
            padding: const EdgeInsets.only(left: 18, bottom: 2),
            child: Text(
                'incl. ${inrFull(b.unbilledWorkshop)} workshop at ₹5,000 a day, '
                'worst case',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(fontSize: 10, color: ink.muted)),
          ),
        _line(ink, fill.withOpacity(0.12), 'Free to book', inrFull(b.free), outline: true),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Container(height: 1, color: ink.hair.withOpacity(0.06)),
        ),
        // The PO Tracker's own "left" figure, so the two screens can be
        // checked against each other at a glance.
        _line(ink, null, 'Left on open POs', inrFull(b.left), note: 'as PO Tracker'),
        // Each PO's own balance under it, oldest first: asked for on 9 Dec
        // 2026 ("let me know all the track PO balance").
        for (final p in b.openPoBalances)
          Padding(
            padding: const EdgeInsets.only(left: 18, top: 1, bottom: 1),
            child: Row(children: [
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: 'PO ${p.po}'),
                    TextSpan(
                        text: '  of ${inrFull(p.value)}',
                        style: GoogleFonts.spaceGrotesk(fontSize: 10, color: ink.muted)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(fontSize: 11, color: ink.secondary),
                ),
              ),
              Text(inrFull(p.value - p.invoiced),
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      color: ink.secondary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
          ),
        _line(ink, null, 'PO value (open POs)', inrFull(value), strong: true),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(runIcon, size: 14, color: runInk),
          const SizedBox(width: 6),
          Expanded(
            child: Text(runOut,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 11, color: runInk == ink.secondary ? ink.primary : runInk,
                    height: 1.35)),
          ),
        ]),
        if (forecast != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Container(height: 1, color: ink.hair.withOpacity(0.06)),
          ),
          _NextPoSection(forecast: forecast!, budget: b),
        ],
        if (b.manpowerDaysLeft != null) ...[
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.groups_outlined, size: 14, color: ink.secondary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                  'Manpower: ${b.manpowerDaysLeft!.toStringAsFixed(0)} days left'
                  '${b.nextManpowerPo == null ? '' : ' · next day books to PO ${b.nextManpowerPo}'}',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 11, color: ink.primary, height: 1.35)),
            ),
          ]),
        ],
    ];
    if (bare) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Track & workshop · $pos',
            style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: ink.secondary)),
        const SizedBox(height: 12),
        ...figures,
        if (onOpen != null) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onOpen,
              style: TextButton.styleFrom(
                foregroundColor: ink.cyan,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                textStyle: GoogleFonts.spaceGrotesk(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              child: const Text('Open PO Tracker ›'),
            ),
          ),
        ],
      ]);
    }

    final panel = Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: glassPanel(light: ink.light),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _panelHeader(
          ink,
          Icons.account_balance_wallet_outlined,
          'NATRAX PO budget',
          'Track & workshop · $pos',
          trailing: onOpen == null
              ? null
              : Icon(Icons.arrow_forward_rounded, size: 16, color: ink.secondary),
        ),
        const SizedBox(height: 16),
        ...figures,
      ]),
    );
    if (onOpen == null) return panel;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onOpen, child: panel),
    );
  }

  /// One whole (the open POs' value) split three ways. Thin, no text on it:
  /// the list below carries the figures.
  Widget _meter(Color fill, PanelInk ink) {
    final b = budget;
    final v = b.value <= 0 ? 1.0 : b.value;
    final inv = (b.invoiced / v).clamp(0.0, 1.0);
    final unb = (b.unbilled / v).clamp(0.0, 1.0 - inv);
    // Shares as flex in thousandths, so the parts always add up to the
    // width: a fixed minimum per part overflowed the row when one share was
    // a sliver. A part under 0.1% is left out; the list below has its
    // figure.
    final parts = [
      (flex: (inv * 1000).round(), color: fill),
      (flex: (unb * 1000).round(), color: fill.withOpacity(0.45)),
      (flex: ((1 - inv - unb) * 1000).round(), color: fill.withOpacity(0.12)),
    ].where((p) => p.flex > 0).toList();
    final children = <Widget>[];
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) children.add(const SizedBox(width: 2));
      children.add(Expanded(
        flex: parts[i].flex,
        child: Container(
          height: 8,
          decoration: BoxDecoration(
            color: parts[i].color,
            borderRadius: BorderRadius.horizontal(
              left: Radius.circular(i == 0 ? 4 : 0),
              right: Radius.circular(i == parts.length - 1 ? 4 : 0),
            ),
          ),
        ),
      ));
    }
    final bar = SizedBox(height: 8, child: Row(children: children));
    // Fills from the left once, over an empty rail, when the panel appears.
    return Builder(
      builder: (context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: motionOf(context, const Duration(milliseconds: 1000)),
        curve: Curves.easeOutCubic,
        child: bar,
        builder: (_, v, child) => SizedBox(
          height: 8,
          width: double.infinity,
          child: Stack(children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: ink.hair.withOpacity(ink.light ? 0.07 : 0.04),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            ClipRect(
              child: Align(alignment: Alignment.centerLeft, widthFactor: v, child: child),
            ),
          ]),
        ),
      ),
    );
  }

  /// One figure under the meter. [swatch] names its part of the bar; the
  /// free part is drawn as an outline ([outline]); the total has neither.
  Widget _line(PanelInk ink, Color? swatch, String label, String figure,
      {String? note, bool strong = false, bool outline = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(children: [
        Container(
          width: 10,
          height: 10,
          decoration: swatch == null && !outline
              ? null
              : BoxDecoration(
                  color: swatch,
                  borderRadius: BorderRadius.circular(3),
                  border: outline
                      ? Border.all(color: ink.hair.withOpacity(0.25))
                      : null,
                ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: label),
              if (note != null)
                TextSpan(
                    text: '  $note',
                    style: GoogleFonts.spaceGrotesk(fontSize: 10, color: ink.muted)),
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 11.5,
                color: strong ? ink.primary : ink.secondary,
                fontWeight: strong ? FontWeight.w700 : FontWeight.w500),
          ),
        ),
        Text(figure,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                color: ink.primary,
                fontWeight: strong ? FontWeight.w800 : FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()])),
      ]),
    );
  }
}

// ─── Next PO ─────────────────────────────────────────────────────────────────

/// "Hyundai Bayon" → "Bayon", "Tata Sierra EV" → "Sierra EV": the model
/// alone, where the line is short.
String _model(String name) {
  final words = name.trim().split(RegExp(r'\s+'));
  return words.length > 1 ? words.skip(1).join(' ') : name.trim();
}

String _joinOr(List<String> xs) => xs.length <= 1
    ? xs.join()
    : '${xs.sublist(0, xs.length - 1).join(', ')} or ${xs.last}';

String _joinAnd(List<String> xs) => xs.length <= 1
    ? xs.join()
    : '${xs.sublist(0, xs.length - 1).join(', ')} and ${xs.last}';

/// The working behind the next PO, as plain lines to paste into a PO
/// request email. Every figure is in full rupees, Indian grouping.
String nextPoRequestText(PoForecast f, PoBudget b, {DateTime? today}) {
  final d = DateFormat('d MMM yyyy');
  final asOf = today ?? b.asOf;
  final lines = <String>[
    'Next NATRAX track & workshop PO: estimate from TrackLog, ${d.format(asOf)}',
    'Running programmes, ${f.planningMonths} months at ${inrFull(f.burnPerMonth)} a month '
        '(${monthName(b.burnMonths.first)}–${monthName(b.burnMonths.last, year: true)} average): '
        '${inrFull(f.runningNeed)}',
    if (f.upcoming.isNotEmpty)
      '${_joinAnd(f.upcoming)}: ${f.upcoming.length} × ${inrFull(f.perVehicle)} per vehicle campaign: '
          '${inrFull(f.upcomingNeed)}',
    'Less free on the open POs once the work already logged is billed: −${inrFull(f.free)}',
  ];
  if (f.isNeeded) {
    lines.add('Shortfall ${inrFull(f.need)}, so PO value sought ${inrFull(f.ask)} '
        '(before GST; nil under SEZ / LUT)');
    if (f.raiseBy != null) {
      lines.add(b.runsOutAround == null || !f.raiseBy!.isAfter(b.asOf)
          ? 'Raise it now.'
          : 'Raise by about ${d.format(f.raiseBy!)}, ${f.leadDays ~/ 7} weeks before the open POs '
              'run out at today\'s rate (about ${d.format(b.runsOutAround!)})'
              '${f.upcoming.isEmpty ? '.' : ', or before ${_joinOr(f.upcoming)} arrives if that is sooner.'}');
    }
  } else {
    lines.add('No new PO needed within ${f.planningMonths} months on these figures.');
  }
  if (b.openPoBalances.isNotEmpty) {
    lines.add('');
    lines.add('Open track & workshop POs today (value, invoiced, left):');
    for (final p in b.openPoBalances) {
      lines.add('PO ${p.po}: ${inrFull(p.value)}, invoiced ${inrFull(p.invoiced)}, '
          'left ${inrFull(p.value - p.invoiced)}');
    }
    lines.add('Total left ${inrFull(b.left)}, of which ${inrFull(b.unbilled)} is work logged '
        'but not yet billed${b.unbilledMonths.isEmpty ? '' : ' (${monthRunsText(b.unbilledMonths)})'}');
  }
  return lines.join('\n');
}

/// The next PO on its own, for the light Android app's folded layout, where
/// it has a fold of its own instead of sitting at the foot of
/// [PoBudgetPanel]. The same section and figures.
class NextPoPanel extends StatelessWidget {
  final PoForecast forecast;
  final PoBudget budget;

  /// Inside a [FoldPanel], which has the card: the section alone.
  final bool bare;

  const NextPoPanel({super.key, required this.forecast, required this.budget, this.bare = false});

  @override
  Widget build(BuildContext context) {
    final section = _NextPoSection(forecast: forecast, budget: budget);
    if (bare) return section;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: glassPanel(light: context.isLight),
      child: section,
    );
  }
}

class _NextPoSection extends StatelessWidget {
  final PoForecast forecast;
  final PoBudget budget;
  const _NextPoSection({required this.forecast, required this.budget});

  @override
  Widget build(BuildContext context) {
    final ink = PanelInk.of(context);
    final f = forecast;
    final b = budget;
    final d = DateFormat('d MMM yyyy');
    final models = f.upcoming.map(_model).toList();

    Widget row(String label, String figure, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      color: strong ? ink.primary : ink.secondary,
                      fontWeight: strong ? FontWeight.w700 : FontWeight.w500)),
            ),
            const SizedBox(width: 8),
            Text(figure,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 11.5,
                    color: ink.primary,
                    fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        );

    final when = f.raiseBy == null
        ? null
        : !f.raiseBy!.isAfter(b.asOf)
            ? 'to raise now'
            : 'to raise by ~${d.format(f.raiseBy!)}';
    // The note under the figures: when, and what could make it sooner.
    final note = !f.isNeeded
        ? 'No new PO needed within ${f.planningMonths} months on these figures.'
        : [
            if (f.raiseBy != null && b.runsOutAround != null && f.raiseBy!.isAfter(b.asOf))
              '${f.leadDays ~/ 7} weeks before the open POs run out at today\'s rate.',
            if (f.upcoming.isNotEmpty)
              'Sooner if ${_joinOr(models)} arrives first: '
                  '${models.length == 1 ? 'it needs' : 'together they need'} '
                  '${inrShort(f.upcomingNeed)} of the ${inrShort(f.free)} free.',
          ].join(' ');

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text('NEXT PO',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 10,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w800,
                color: ink.secondary)),
        const SizedBox(width: 6),
        Text('estimate',
            style: GoogleFonts.spaceGrotesk(fontSize: 10, color: ink.muted)),
        const Spacer(),
        Tooltip(
          message: 'Copy the working, for a PO request email',
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () async {
              // Looked up before the wait: the panel may rebuild meanwhile.
              final messenger = ScaffoldMessenger.maybeOf(context);
              await Clipboard.setData(
                  ClipboardData(text: nextPoRequestText(f, b)));
              messenger?.showSnackBar(const SnackBar(
                content: Text('Copied. Paste it into your PO request.'),
                duration: Duration(seconds: 3),
              ));
            },
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.copy_rounded, size: 13, color: ink.secondary),
                const SizedBox(width: 4),
                Text('Copy',
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 10.5, color: ink.secondary, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      ]),
      const SizedBox(height: 6),
      if (f.isNeeded)
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          CountUp(value: f.ask, format: inrFull,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 20, fontWeight: FontWeight.w800, color: ink.warn, height: 1)),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(when ?? 'to raise',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 11, color: ink.primary, fontWeight: FontWeight.w600)),
            ),
          ),
        ]),
      if (f.isNeeded) const SizedBox(height: 8),
      row('Running work, ${f.planningMonths} months at ${inrShort(f.burnPerMonth)}',
          inrFull(f.runningNeed)),
      if (f.upcoming.isNotEmpty)
        row('${models.join(' + ')}, ${inrShort(f.perVehicle)} each', inrFull(f.upcomingNeed)),
      row('Less free on open POs', '−${inrFull(f.free)}'),
      row(f.isNeeded ? 'Short by' : 'Left over', inrFull(f.need.abs()), strong: true),
      const SizedBox(height: 6),
      Text(note,
          style: GoogleFonts.spaceGrotesk(fontSize: 10.5, color: ink.secondary, height: 1.35)),
    ]);
  }
}

// ─── Motion ──────────────────────────────────────────────────────────────────
//
// Added 9 Dec 2026 ("more animated styling on this front page not disturbing
// the current information"). Everything here either plays once when the page
// loads or answers the pointer; the only thing that repeats is the small
// "running now" pulse, which repaints an 18px box and nothing else. When the
// system asks for reduced motion, every one of them is instant or still.

/// [d], or nothing when the system asks for reduced motion.
Duration motionOf(BuildContext context, Duration d) =>
    MediaQuery.maybeDisableAnimationsOf(context) == true ? Duration.zero : d;

/// Fades [child] in and lifts it 12px into place, [delay] after it first
/// appears: cards and panels arrive one after another instead of all at once.
/// One controller per widget, timed with an Interval rather than a Timer, so
/// nothing is left pending if the page is closed mid-way.
class EntranceReveal extends StatefulWidget {
  final Duration delay;
  final Widget child;
  const EntranceReveal({super.key, this.delay = Duration.zero, required this.child});

  @override
  State<EntranceReveal> createState() => _EntranceRevealState();
}

class _EntranceRevealState extends State<EntranceReveal>
    with SingleTickerProviderStateMixin {
  static const _run = Duration(milliseconds: 520);
  AnimationController? _ctrl;
  Animation<double>? _t;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ctrl != null) return;
    final still = MediaQuery.maybeDisableAnimationsOf(context) == true;
    final total = widget.delay + _run;
    _ctrl = AnimationController(vsync: this, duration: still ? Duration.zero : total);
    final start = total.inMicroseconds == 0
        ? 0.0
        : widget.delay.inMicroseconds / total.inMicroseconds;
    _t = CurvedAnimation(
        parent: _ctrl!, curve: Interval(start, 1, curve: Curves.easeOutCubic));
    _ctrl!.forward();
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = _t!;
    return AnimatedBuilder(
      animation: t,
      child: widget.child,
      builder: (_, child) => Opacity(
        opacity: t.value,
        child: Transform.translate(offset: Offset(0, 12 * (1 - t.value)), child: child),
      ),
    );
  }
}

/// A figure that counts up to [value] when it first shows, and glides to a
/// new value when it changes. [format] is the figure's own formatter, so the
/// final frame is exactly the text it replaces.
class CountUp extends StatelessWidget {
  final double value;
  final String Function(double v) format;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  const CountUp({
    super.key,
    required this.value,
    required this.format,
    this.style,
    this.maxLines,
    this.overflow,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value),
      duration: motionOf(context, const Duration(milliseconds: 900)),
      curve: Curves.easeOutCubic,
      builder: (_, v, __) =>
          Text(format(v), style: style, maxLines: maxLines, overflow: overflow),
    );
  }
}

/// A dot for "running now", with a ring that widens and fades every 1.8s.
/// [pulsing] false (or reduced motion) is the plain dot. Lays out as a
/// [box]×[box] square (18 by default) with the dot at its centre.
class PulseDot extends StatefulWidget {
  final Color color;
  final bool pulsing;
  final double size;
  final double box;
  const PulseDot(
      {super.key, required this.color, this.pulsing = true, this.size = 6, this.box = 18});

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PulseDot old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final on = widget.pulsing && MediaQuery.maybeDisableAnimationsOf(context) != true;
    if (on && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!on && _ctrl.isAnimating) {
      _ctrl.stop();
      _ctrl.value = 0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: widget.box,
        height: widget.box,
        child: CustomPaint(
          painter: _PulsePainter(_ctrl, widget.color, widget.size, widget.pulsing),
        ),
      ),
    );
  }
}

class _PulsePainter extends CustomPainter {
  final Animation<double> t;
  final Color color;
  final double size;
  final bool pulsing;
  _PulsePainter(this.t, this.color, this.size, this.pulsing) : super(repaint: t);

  @override
  void paint(Canvas canvas, Size s) {
    final c = s.center(Offset.zero);
    if (pulsing && t.value > 0) {
      final r = size / 2 + (s.width / 2 - size / 2) * t.value;
      canvas.drawCircle(
          c,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = color.withOpacity(0.55 * (1 - t.value)));
    }
    canvas.drawCircle(c, size / 2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PulsePainter old) =>
      old.color != color || old.size != size || old.pulsing != pulsing;
}

/// Shows [child] from its left edge up to [fraction] of its width, starting
/// at [from] px (so a name gutter can stay visible while the chart sweeps in).
class _RevealClipper extends CustomClipper<Rect> {
  final double fraction;
  final double from;
  _RevealClipper(this.fraction, {this.from = 0});

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
      -20, -20, from + (size.width - from) * fraction + (fraction >= 1 ? 40 : 0), size.height + 20);

  @override
  bool shouldReclip(_RevealClipper old) => old.fraction != fraction || old.from != from;
}
