// The Analyser's newer pieces (9 Dec 2026): the KPI strip, the programme
// chips, the small doughnut and the "filled from invoice" banner. They take
// plain figures, so they can be laid out in a test on their own; the screen
// (monthly_invoices_screen.dart) owns the data and the saves.

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/project_catalog.dart';
import '../../theme/app_theme.dart';
import '../session_history_screen/dashboard_panels.dart'
    show CountUp, EntranceReveal, glassPanel, kInkMuted, kInkPrimary, kInkSecondary;
import 'analyser_figures.dart';

const _teal = AppTheme.primary;
const _amber = Color(0xFFFFB547);

// ── KPI strip ────────────────────────────────────────────────────────────────

/// The selected month at a glance, above both columns.
///
/// Two groups, each named, because they cover different things on purpose:
/// money is the whole NATRAX account (one invoice covers every programme),
/// hours and days are the vehicle picked on this screen.
class AnalyserKpiStrip extends StatelessWidget {
  final String monthLabel;
  final String vehicle;
  final List<KpiTile> account;
  final List<KpiTile> vehicleTiles;

  const AnalyserKpiStrip({
    super.key,
    required this.monthLabel,
    required this.vehicle,
    required this.account,
    required this.vehicleTiles,
  });

  @override
  Widget build(BuildContext context) {
    return EntranceReveal(
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: glassPanel(edge: _teal.withValues(alpha: .22)),
        child: LayoutBuilder(builder: (context, c) {
          final a = _group('WHOLE NATRAX ACCOUNT · ${monthLabel.toUpperCase()}',
              account);
          final b = _group('${vehicle.toUpperCase()} ONLY', vehicleTiles);
          if (c.maxWidth < 940) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [a, const SizedBox(height: 12), b],
            );
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: account.length, child: a),
            Container(
              width: 1,
              height: 92,
              margin: const EdgeInsets.symmetric(horizontal: 14),
              color: Colors.white.withValues(alpha: .08),
            ),
            Expanded(flex: vehicleTiles.length, child: b),
          ]);
        }),
      ),
    );
  }

  Widget _group(String title, List<KpiTile> tiles) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                  color: _teal.withValues(alpha: .8))),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < tiles.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: KpiTileView(tile: tiles[i])),
            ],
          ]),
        ],
      );
}

class KpiTileView extends StatelessWidget {
  final KpiTile tile;
  const KpiTileView({super.key, required this.tile});

  @override
  Widget build(BuildContext context) {
    final valueStyle = GoogleFonts.spaceGrotesk(
        fontSize: 19, fontWeight: FontWeight.w800, color: kInkPrimary);
    final t = tile;
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .035),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: .06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(t.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1,
                  color: kInkMuted)),
          const SizedBox(height: 4),
          // Scaled down rather than cut: a figure is never shown in half.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: t.number != null && t.format != null
                ? CountUp(value: t.number!, format: t.format!, style: valueStyle)
                : Text(t.value, style: valueStyle),
          ),
          if (t.second != null)
            Text(t.second!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 10.5, fontWeight: FontWeight.w700, color: _teal)),
          const SizedBox(height: 3),
          Text(t.caption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 9.5, height: 1.3, color: kInkSecondary)),
        ],
      ),
    );
  }
}

// ── Programme chips ──────────────────────────────────────────────────────────

/// Which vehicle the Analyser is looking at, always in view.
///
/// Its own choice, independent of the programme selected elsewhere in the
/// app: tapping a chip never calls ProjectManager.
class AnalyserProgrammeChips extends StatelessWidget {
  final List<Programme> programmes;
  final String selected;
  final ValueChanged<String> onPick;

  const AnalyserProgrammeChips({
    super.key,
    required this.programmes,
    required this.selected,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final key = selected.toLowerCase().trim();
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final p in programmes)
        _chip(p, p.displayName.toLowerCase().trim() == key),
    ]);
  }

  Widget _chip(Programme p, bool on) {
    final c = on ? _teal : kInkSecondary;
    return Tooltip(
      message: '${p.vehicle} · ${p.powertrain.label}',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: on ? null : () => onPick(p.displayName),
          borderRadius: BorderRadius.circular(16),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: on
                  ? _teal.withValues(alpha: .15)
                  : Colors.white.withValues(alpha: .03),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: on
                      ? _teal.withValues(alpha: .6)
                      : Colors.white.withValues(alpha: .12)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                  p.powertrain.isIce
                      ? Icons.local_fire_department
                      : Icons.electric_bolt,
                  size: 12,
                  color: c),
              const SizedBox(width: 5),
              Text(p.displayName,
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 11, fontWeight: FontWeight.w700, color: c)),
              if (on) ...[
                const SizedBox(width: 4),
                const Icon(Icons.check_rounded, size: 12, color: _teal),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

// ── Small doughnut ───────────────────────────────────────────────────────────

/// Share of the month's track hours, drawn small beside the BY TRACK table.
/// The table is its legend: each row carries the slice's colour dot, the
/// hours and the share, so no number lives only in the ring.
class AnalyserDoughnut extends StatelessWidget {
  final List<double> values;
  final List<Color> colors;
  final double totalHours;
  final double size;

  const AnalyserDoughnut({
    super.key,
    required this.values,
    required this.colors,
    required this.totalHours,
    this.size = 104,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(children: [
          CustomPaint(
            size: Size(size, size),
            painter: DoughnutChartPainter(
                values: values, colors: colors, strokeWidth: 10),
          ),
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(totalHours.toStringAsFixed(1),
                    style: GoogleFonts.spaceGrotesk(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: kInkPrimary)),
              ),
              Text('hours',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w700,
                      color: kInkMuted)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class DoughnutChartPainter extends CustomPainter {
  final List<double> values;
  final List<Color> colors;
  final double strokeWidth;

  DoughnutChartPainter({
    required this.values,
    required this.colors,
    this.strokeWidth = 10,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    double startAngle = -3.141592653589793 / 2; // start from top
    final total = values.fold(0.0, (sum, val) => sum + val);

    if (total == 0) {
      paint.color = Colors.white.withValues(alpha: 0.05);
      canvas.drawCircle(center, radius, paint);
      return;
    }

    final bgPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.white.withValues(alpha: 0.03);
    canvas.drawCircle(center, radius, bgPaint);

    for (int i = 0; i < values.length; i++) {
      if (values[i] <= 0) continue;
      final sweepAngle = (values[i] / total) * 3.141592653589793 * 2;
      final gap = sweepAngle > 0.15 ? 0.04 : 0.0;
      paint.color = colors[i % colors.length];
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle + gap,
        sweepAngle - (gap * 2),
        false,
        paint,
      );
      startAngle += sweepAngle;
    }
  }

  /// By value. The screen hands over freshly built lists on every rebuild,
  /// so comparing the lists themselves (as this used to) always said
  /// "changed" and repainted the ring for nothing.
  @override
  bool shouldRepaint(covariant DoughnutChartPainter oldDelegate) =>
      !listEquals(oldDelegate.values, values) ||
      !listEquals(oldDelegate.colors, colors) ||
      oldDelegate.strokeWidth != strokeWidth;
}

// ── Filled from invoice, not saved yet ───────────────────────────────────────

/// Sits over the invoice lines while figures read off an invoice are waiting
/// in the NATRAX column. They are proposals: nothing is saved until Save.
class AnalyserFillBanner extends StatelessWidget {
  final String invoiceNumber;
  final int filled;

  /// How many of [filled] would replace a figure already saved.
  final int replacing;

  /// "Braking Track Testing - WET — split across 2 programmes — enter per line".
  final List<String> skipped;
  final bool saving;
  final VoidCallback onSave;
  final VoidCallback onDiscard;

  const AnalyserFillBanner({
    super.key,
    required this.invoiceNumber,
    required this.filled,
    required this.replacing,
    required this.skipped,
    required this.saving,
    required this.onSave,
    required this.onDiscard,
  });

  @override
  Widget build(BuildContext context) {
    final lines = filled == 1 ? '1 line' : '$filled lines';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: _amber.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _amber.withValues(alpha: .35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.edit_note_rounded, size: 16, color: _amber),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$lines filled from $invoiceNumber — not saved yet. Check the '
              'amber figures in the NATRAX column, then save. The totals '
              'change once you save.'
              '${replacing > 0 ? ' $replacing of them replace a figure already saved.' : ''}',
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 10.5,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFFFD79A)),
            ),
          ),
        ]),
        if (skipped.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'Left for you to enter by hand:',
            style: GoogleFonts.spaceGrotesk(
                fontSize: 9.5, fontWeight: FontWeight.w700, color: kInkSecondary),
          ),
          for (final s in skipped)
            Padding(
              padding: const EdgeInsets.only(top: 2, left: 6),
              child: Text('• $s',
                  style: GoogleFonts.spaceGrotesk(
                      fontSize: 9.5, height: 1.35, color: kInkSecondary)),
            ),
        ],
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          ElevatedButton.icon(
            onPressed: saving ? null : onSave,
            icon: saving
                ? const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.6))
                : const Icon(Icons.check_rounded, size: 14),
            label: Text(saving ? 'Saving...' : 'Save $lines'),
            style: ElevatedButton.styleFrom(
              backgroundColor: _amber,
              foregroundColor: const Color(0xFF1A1205),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle: GoogleFonts.spaceGrotesk(
                  fontSize: 11, fontWeight: FontWeight.w800),
            ),
          ),
          TextButton(
            onPressed: saving ? null : onDiscard,
            style: TextButton.styleFrom(
              foregroundColor: kInkSecondary,
              textStyle: GoogleFonts.spaceGrotesk(
                  fontSize: 11, fontWeight: FontWeight.w700),
            ),
            child: const Text('Discard'),
          ),
        ]),
      ]),
    );
  }
}
