// One PO on the PO Tracker, and how the POs are laid out (9 Dec 2026).
//
// Manpower and Track & Workshop sit side by side on a desktop screen instead
// of one long column. A used-up PO is one line until it is clicked: its
// invoices are history and stay findable, but it is not funding.
//
// No BackdropFilter anywhere: a blur behind every card re-read the whole
// page under it on each frame, and under Opacity (the old used-up cards) it
// was a second offscreen pass on top. A gradient gives the same glass look.

import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/app_export.dart';
import '../../services/invoice_service.dart' show NatraxInvoice;
import '../../services/muster_service.dart'
    show ManpowerPosition, WorkshopPosition;
import '../session_history_screen/dashboard_panels.dart' show inrFull;
import 'po_tracker_figures.dart';

const kPoManpowerAccent = Color(0xFF9C88FF);
const kPoTrackAccent = AppTheme.primary;
const kPoGood = Color(0xFF4CAF50);
const kPoWarn = Color(0xFFFFB547);
const kPoCritical = Color(0xFFFF6B6B);
const kPoMuted = Color(0xFF6B7490);
const kPoSoft = Color(0xFF8A94B0);

/// The panel every card on this page sits on: the old glass look, drawn as
/// a gradient. [dim] is the quieter version for used-up POs, in place of
/// the Opacity they used to sit under.
BoxDecoration poPanelDecoration({Color? edge, bool dim = false}) =>
    BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: dim
            ? const [Color(0xC40B1122), Color(0xD6070B17)]
            : const [Color(0xEB131C36), Color(0xF20A1025)],
      ),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(
          color: edge ??
              const Color(0xFF849495).withAlpha(dim ? 55 : 110)),
    );

/// A quiet expand/collapse row: one idea of "there is more here" for the
/// whole page.
class PoDisclosure extends StatelessWidget {
  final String label;
  final String hint;
  final bool open;
  final VoidCallback onTap;
  const PoDisclosure({
    super.key,
    required this.label,
    required this.hint,
    required this.open,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              size: 18, color: Colors.white54),
          const SizedBox(width: 8),
          Text(label,
              style: GoogleFonts.spaceGrotesk(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3)),
          const SizedBox(width: 12),
          if (!open && hint.isNotEmpty)
            Expanded(
              child: Text(hint,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                      color: kPoMuted, fontSize: 11)),
            )
          else
            const Spacer(),
        ]),
      ),
    );
  }
}

/// A PO's purpose as a chip, so "which PO paid for manpower" is answered at
/// a glance.
Widget poCategoryChip(String category) {
  final (label, color) = switch (category) {
    'track_booking' => ('TRACK BOOKING', AppTheme.primary),
    'manpower' => ('MANPOWER', kPoManpowerAccent),
    'workshop' => ('WORKSHOP', kPoWarn),
    'instrumentation' => ('INSTRUMENTATION', const Color(0xFFFF8A65)),
    _ => ('UNCATEGORISED', kPoMuted),
  };
  return _chip(label, color);
}

Widget _chip(String label, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withAlpha(28),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withAlpha(90)),
      ),
      child: Text(label,
          style: GoogleFonts.spaceGrotesk(
              color: color, fontSize: 8.5, fontWeight: FontWeight.w800)),
    );

String _categoryWords(String? category) => switch (category ?? '') {
      'track_booking' => 'Track booking',
      'manpower' => 'Manpower',
      'workshop' => 'Workshop',
      'instrumentation' => 'Instrumentation',
      _ => 'Other',
    };

/// Work done but not invoiced yet that will come off this PO.
typedef PoNotBilledYet = ({String months, double amount});

/// One PO: value, invoiced, left and a bar; days (manpower) or workshop
/// (track) from the muster; and the invoices behind it, folded away.
class PoCard extends StatelessWidget {
  final Map<String, dynamic> po;

  /// The invoices naming this PO, any order.
  final List<NatraxInvoice> invoices;
  final ManpowerPosition? manpower;
  final WorkshopPosition? workshop;

  /// The next muster day books against this PO.
  final bool isNextManpower;

  /// Used up: the quieter panel, and a "fold back" control.
  final bool dim;
  final bool detailOpen;
  final VoidCallback onToggleDetail;
  final VoidCallback? onEdit;
  final VoidCallback? onOpenDocument;

  /// Folds a used-up PO back to its one line.
  final VoidCallback? onCollapse;
  final PoNotBilledYet? notBilledYet;

  const PoCard({
    super.key,
    required this.po,
    required this.invoices,
    required this.detailOpen,
    required this.onToggleDetail,
    this.manpower,
    this.workshop,
    this.isNextManpower = false,
    this.dim = false,
    this.onEdit,
    this.onOpenDocument,
    this.onCollapse,
    this.notBilledYet,
  });

  String get _number => poNumberOf(po);
  double get _value => poValueOf(po);
  double get _drawn => invoices.fold(0.0, (s, i) => s + i.totalAmount);

  List<NatraxInvoice> get _newestFirst => List<NatraxInvoice>.from(invoices)
    ..sort((a, b) => (b.invoiceDate ?? DateTime(2000))
        .compareTo(a.invoiceDate ?? DateTime(2000)));

  @override
  Widget build(BuildContext context) {
    final due = DateTime.tryParse('${po['delivery_date'] ?? ''}');
    final vendor = (po['vendor_name'] as String? ?? '').trim();
    final issuedBy = (po['issued_by'] as String? ?? '').trim();
    final description = (po['description'] as String? ?? '').trim();
    final hasDoc = (po['storage_path'] as String? ?? '').isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      decoration: poPanelDecoration(dim: dim),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Wrap(
              spacing: 7,
              runSpacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0057e6).withAlpha(40),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: const Color(0xFF0057e6).withAlpha(100)),
                  ),
                  child: Text('PO # $_number',
                      style: GoogleFonts.spaceGrotesk(
                          color: const Color(0xFF4D9FFF),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5)),
                ),
                poCategoryChip(po['category'] as String? ?? 'other'),
                if (dim) _chip('USED UP', kPoMuted),
                if (hasDoc && onOpenDocument != null)
                  InkWell(
                    onTap: onOpenDocument,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.picture_as_pdf_rounded,
                            size: 13, color: AppTheme.primary.withAlpha(200)),
                        const SizedBox(width: 3),
                        Text('PO doc',
                            style: GoogleFonts.spaceGrotesk(
                                color: AppTheme.primary.withAlpha(200),
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  ),
                if (due != null)
                  Text('Due ${DateFormat('d MMM yyyy').format(due)}',
                      style: GoogleFonts.spaceGrotesk(
                          color: kPoMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w500)),
              ],
            ),
          ),
          // A PO's details change after it is added — an upcoming manpower
          // PO gets its days once it is in force.
          if (onEdit != null)
            IconButton(
              tooltip: 'Edit this PO',
              visualDensity: VisualDensity.compact,
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined, size: 16, color: kPoSoft),
            ),
          if (onCollapse != null)
            IconButton(
              tooltip: 'Fold back to one line',
              visualDensity: VisualDensity.compact,
              onPressed: onCollapse,
              icon: const Icon(Icons.unfold_less_rounded,
                  size: 17, color: kPoSoft),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: Text(vendor,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700)),
              ),
              // Which Goodyear entity raised it — GTCI and SATL are
              // different buying entities, not a label.
              if (issuedBy.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha(14),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.white.withAlpha(38)),
                    ),
                    child: Text('via $issuedBy',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.spaceGrotesk(
                            color: kPoSoft,
                            fontSize: 9,
                            fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ]),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                      color: kPoSoft, fontSize: 11, height: 1.45)),
            ],
            const SizedBox(height: 10),
            const Divider(color: Color(0xFF2A3450), height: 1),
            const SizedBox(height: 10),
            _moneyFace(),
            ..._daysPanel(),
            PoDisclosure(
              label: detailOpen ? 'HIDE DETAIL' : 'DETAIL',
              hint: invoices.isEmpty
                  ? 'no invoices yet'
                  : '${invoices.length} invoice${invoices.length == 1 ? '' : 's'}',
              open: detailOpen,
              onTap: onToggleDetail,
            ),
            if (detailOpen) _drawdown(),
          ]),
        ),
      ]),
    );
  }

  /// Value, invoiced, left — and a bar.
  Widget _moneyFace() {
    final value = _value;
    final drawn = _drawn;
    final left = value - drawn;
    final tax = (po['tax_amount'] as num?)?.toDouble() ?? 0;
    final pct = value > 0 ? (drawn / value).clamp(0.0, 1.0) : 0.0;
    final leftColour = value <= 0
        ? kPoMuted
        : left <= 1
            ? Colors.redAccent
            : (left < value * 0.2 ? const Color(0xFFFFB74D) : kPoGood);
    final pending = po['tax_pending'] == true;

    if (value <= 0) {
      return Text(
          'No value recorded on this PO yet, so what is left cannot be worked '
          'out. ${invoices.isEmpty ? 'No invoices against it.' : '${invoices.length} invoice${invoices.length == 1 ? '' : 's'}, ${inrFull(drawn)}.'}',
          style: GoogleFonts.spaceGrotesk(
              color: const Color(0xFFFFB74D), fontSize: 11.5, height: 1.4));
    }

    Widget stat(String label, String amount, String sub, Color c,
            {bool big = false}) =>
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label,
                style: GoogleFonts.spaceGrotesk(
                    color: kPoMuted,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8)),
            const SizedBox(height: 3),
            // Scaled down rather than wrapped: a figure is never split.
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(amount,
                  maxLines: 1,
                  style: GoogleFonts.spaceGrotesk(
                      color: c,
                      fontSize: big ? 19 : 16,
                      fontWeight: FontWeight.w800)),
            ),
            Text(sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(color: kPoMuted, fontSize: 10)),
          ]),
        );

    final last = invoices.isEmpty ? null : _newestFirst.first;
    final isManpower = poGroupOf(po) == 'manpower';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        stat(
            'PO VALUE',
            inrFull(value),
            pending
                ? 'GST not confirmed'
                : (tax > 0 ? 'incl. ${inrFull(tax)} GST' : 'no GST'),
            Colors.white),
        const SizedBox(width: 8),
        stat(
            'INVOICED',
            inrFull(drawn),
            invoices.isEmpty
                ? 'no invoices yet'
                : '${invoices.length} invoice${invoices.length == 1 ? '' : 's'}',
            Colors.white70),
        const SizedBox(width: 8),
        stat('LEFT', inrFull(left),
            '${(100 - pct * 100).toStringAsFixed(0)}% of the PO', leftColour,
            big: true),
      ]),
      const SizedBox(height: 10),
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
          value: pct,
          minHeight: 6,
          backgroundColor: Colors.white.withAlpha(20),
          valueColor: AlwaysStoppedAnimation(pct >= 0.8
              ? const Color(0xFFFFB74D)
              : (isManpower ? kPoManpowerAccent : kPoTrackAccent)),
        ),
      ),
      if (last != null) ...[
        const SizedBox(height: 6),
        Text(
            'Last invoice ${last.invoiceNumber}'
            '${last.invoiceDate == null ? '' : ', ${DateFormat('d MMM yyyy').format(last.invoiceDate!)}'}'
            ' · ${inrFull(last.totalAmount)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.spaceGrotesk(color: kPoMuted, fontSize: 10.5)),
      ],
    ]);
  }

  /// Days for a manpower PO; workshop days for a track PO. From the muster.
  List<Widget> _daysPanel() {
    Widget box(Color c, List<Widget> children) => Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.withAlpha(14),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.withAlpha(60)),
          ),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: children),
        );
    Widget line(String s, Color c, {bool bold = false}) => Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(s,
              style: GoogleFonts.spaceGrotesk(
                  color: c,
                  fontSize: 11.5,
                  height: 1.4,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
        );

    final group = poGroupOf(po);
    if (group == 'manpower') {
      final p = manpower;
      if (p == null) return const [];
      if (!p.isComplete) {
        return [
          box(kPoWarn, [
            line('Days not set on this PO', kPoWarn, bold: true),
            line(
                '${p.manDaysUsed.toStringAsFixed(0)} man-day${p.manDaysUsed == 1 ? '' : 's'} '
                'in the muster count against it. Add the contracted days to '
                'see how many are left.',
                Colors.white70),
          ]),
        ];
      }
      final daysPct = (p.manDaysUsed / p.daysContracted).clamp(0.0, 1.0);
      final leftColour = p.daysLeft <= 0
          ? Colors.redAccent
          : (p.daysLeft <= 10 ? const Color(0xFFFFB74D) : kPoGood);
      Widget d(String label, String v, Color c) => Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                      color: kPoMuted,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6)),
              Text(v,
                  style: GoogleFonts.spaceGrotesk(
                      color: c, fontSize: 16, fontWeight: FontWeight.w800)),
            ]),
          );
      return [
        box(kPoManpowerAccent, [
          Row(children: [
            const Icon(Icons.event_available,
                size: 14, color: kPoManpowerAccent),
            const SizedBox(width: 6),
            Text('DAYS',
                style: GoogleFonts.spaceGrotesk(
                    color: kPoManpowerAccent,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1)),
            const Spacer(),
            if (isNextManpower)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: kPoGood.withAlpha(30),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: kPoGood.withAlpha(110)),
                ),
                child: Text('next day books here',
                    style: GoogleFonts.spaceGrotesk(
                        color: kPoGood,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800)),
              ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            d('USED', p.manDaysUsed.toStringAsFixed(0), Colors.white),
            d('CONTRACTED', p.daysContracted.toStringAsFixed(0),
                Colors.white70),
            d('LEFT', p.daysLeft.toStringAsFixed(0), leftColour),
            d('INVOICED', p.manDaysInvoiced.toStringAsFixed(0),
                Colors.white70),
          ]),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: daysPct,
              minHeight: 5,
              backgroundColor: Colors.white.withAlpha(20),
              valueColor: AlwaysStoppedAnimation(p.isOverrun
                  ? Colors.redAccent
                  : (daysPct > 0.85
                      ? const Color(0xFFFFB74D)
                      : kPoManpowerAccent)),
            ),
          ),
          line(
              'At ${inrFull(p.ratePerDay)} a day'
              '${p.manDaysOpening > 0 ? ' · ${p.manDaysOpening.toStringAsFixed(0)} worked before the muster started' : ''}',
              kPoMuted),
          if (p.daysUnbilled > 0)
            line(
                '${dayCount(p.daysUnbilled)} worked but not invoiced yet: '
                '${inrFull(p.valueUnbilled)} before GST still to come.',
                const Color(0xFFFFB74D),
                bold: true),
          if (p.isOverrun)
            line(
                'Days worked are past the PO by '
                '${(p.manDaysUsed - p.daysContracted).toStringAsFixed(0)}. A new PO is '
                'needed before more manpower is booked.',
                Colors.redAccent,
                bold: true),
        ]),
      ];
    }

    if (group == 'track') {
      final w = workshop;
      if (w == null || w.daysRecorded == 0) return const [];
      return [
        box(const Color(0xFFFFB74D), [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.home_repair_service,
                  size: 14, color: Color(0xFFFFB74D)),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(workshopAccruedLine(w),
                  style: GoogleFonts.spaceGrotesk(
                      color: Colors.white,
                      fontSize: 11.5,
                      height: 1.35,
                      fontWeight: FontWeight.w700)),
            ),
          ]),
          // The billing rule: the day rate is a ceiling, and only an
          // invoice draws the PO down.
          line(
              'A ceiling, not a bill: NATRAX share the workshop and have left '
              'it off some months. Only their invoice takes money off this PO.',
              kPoMuted),
        ]),
      ];
    }
    return const [];
  }

  /// Which invoices drew this PO down.
  Widget _drawdown() {
    final total = _value;
    final drawn = _drawn;
    final balance = total - drawn;
    final pct = total <= 0 ? 0.0 : (drawn / total).clamp(0.0, 1.0);
    final over = balance < 0;
    final list = _newestFirst;

    Widget head(IconData icon, Color iconColour, String text, Color colour) =>
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 14, color: iconColour),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: GoogleFonts.spaceGrotesk(
                    color: colour,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    height: 1.4)),
          ),
        ]);

    // Spent POs are stated as spent: "we don't know" would be wrong, there
    // is nothing left.
    if (poIsClosed(po)) {
      // Cancelled (10 Dec 2026) is closed too, but not "used up": it was
      // stopped with value left on it, and is said so.
      final cancelled =
          (po['po_status'] as String? ?? '').toLowerCase().trim() == 'cancelled';
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 4),
        head(
            cancelled ? Icons.cancel_outlined : Icons.check_circle_outline_rounded,
            kPoMuted,
            cancelled
                ? 'Cancelled: nothing more is booked on it'
                : total > 0
                    ? 'Used up: nothing left to book against'
                    : 'Used up: nothing left to book against. No PO value '
                        'recorded, so its spend cannot be totalled.',
            kPoSoft),
        if (list.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
              '${inrFull(drawn)} invoiced across ${list.length} '
              'invoice${list.length == 1 ? '' : 's'}',
              style: GoogleFonts.spaceGrotesk(color: kPoMuted, fontSize: 10.5)),
          const SizedBox(height: 6),
          ...list.map(_invoiceLine),
        ],
      ]);
    }

    // A PO recorded before its value is known must not read as ₹0 of
    // funding.
    if (total <= 0) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 4),
        head(Icons.help_outline_rounded, kPoWarn,
            'PO value not recorded yet, so this PO is not counted in "left"',
            kPoWarn),
        if (drawn > 0) ...[
          const SizedBox(height: 6),
          Text('${inrFull(drawn)} already invoiced against it',
              style: GoogleFonts.spaceGrotesk(
                  color: kPoCritical,
                  fontSize: 11,
                  fontWeight: FontWeight.w700)),
        ],
      ]);
    }

    final barColour = over
        ? kPoCritical
        : pct > 0.85
            ? kPoWarn
            : AppTheme.primary;
    final nb = notBilledYet;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 4),
      Row(children: [
        Expanded(
          child: Text(
              list.isEmpty
                  ? 'Nothing invoiced against this PO yet'
                  : 'Drawn down by ${list.length} invoice'
                      '${list.length == 1 ? '' : 's'}',
              style: GoogleFonts.spaceGrotesk(
                  color: kPoSoft, fontSize: 10.5, fontWeight: FontWeight.w600)),
        ),
        Text('${(pct * 100).toStringAsFixed(0)}% used',
            style: GoogleFonts.spaceGrotesk(
                color: over ? kPoCritical : (pct > 0.85 ? kPoWarn : kPoGood),
                fontSize: 10.5,
                fontWeight: FontWeight.w800)),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
          value: pct,
          backgroundColor: const Color(0xFF2A3450),
          valueColor: AlwaysStoppedAnimation<Color>(barColour),
          minHeight: 6,
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: Text('Invoiced  ${inrFull(drawn)}',
              style: GoogleFonts.spaceGrotesk(
                  color: kPoSoft, fontSize: 11, fontWeight: FontWeight.w600)),
        ),
        Text('${over ? 'Over by' : 'Left'}  ${inrFull(balance.abs())}',
            style: GoogleFonts.spaceGrotesk(
                color: over ? kPoCritical : kPoGood,
                fontSize: 11.5,
                fontWeight: FontWeight.w800)),
      ]),
      // Work already done but not yet invoiced will come off this PO when
      // NATRAX raise it, so it sits beside the current figure.
      if (nb != null && nb.amount > 0) ...[
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: kPoWarn.withAlpha(18),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: kPoWarn.withAlpha(60)),
          ),
          child: Row(children: [
            const Icon(Icons.schedule_rounded, size: 13, color: kPoWarn),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                  '${nb.months} not invoiced yet: ${inrFull(nb.amount)}, no GST',
                  style: GoogleFonts.spaceGrotesk(
                      color: kPoWarn,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            Text('then ${inrFull(balance - nb.amount)}',
                style: GoogleFonts.spaceGrotesk(
                    color: (balance - nb.amount) < 0 ? kPoCritical : kPoGood,
                    fontSize: 11,
                    fontWeight: FontWeight.w800)),
          ]),
        ),
      ],
      if (list.isNotEmpty) ...[
        const SizedBox(height: 8),
        ...list.map(_invoiceLine),
      ],
    ]);
  }

  Widget _invoiceLine(NatraxInvoice i) => Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Row(children: [
          Icon(Icons.subdirectory_arrow_right_rounded,
              size: 11, color: Colors.white.withAlpha(60)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
                '${i.invoiceNumber}'
                '${(i.periodMonth ?? '').isEmpty ? '' : ' · ${monthShort(i.periodMonth!)}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(color: kPoMuted, fontSize: 10)),
          ),
          const SizedBox(width: 8),
          Text(inrFull(i.totalAmount),
              style: GoogleFonts.spaceGrotesk(
                  color: kPoSoft,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      );
}

/// A used-up PO on one line. Clicking it opens the full card in its place.
class PoUsedUpRow extends StatelessWidget {
  final Map<String, dynamic> po;
  final double invoiced;
  final int invoiceCount;
  final VoidCallback onTap;
  const PoUsedUpRow({
    super.key,
    required this.po,
    required this.invoiced,
    required this.invoiceCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final vendor = (po['vendor_name'] as String? ?? '').trim();
    final what = [
      _categoryWords(po['category'] as String?),
      if (vendor.isNotEmpty) vendor,
    ].join(' · ');
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: Colors.white.withAlpha(6),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withAlpha(18)),
          ),
          child: Row(children: [
            const Icon(Icons.check_circle_outline_rounded,
                size: 14, color: kPoMuted),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: 'PO ${poNumberOf(po)}',
                      style: GoogleFonts.spaceGrotesk(
                          color: Colors.white70, fontWeight: FontWeight.w700)),
                  TextSpan(text: '  $what'),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.spaceGrotesk(color: kPoMuted, fontSize: 11),
              ),
            ),
            const SizedBox(width: 10),
            Text(
                invoiceCount == 0
                    ? 'no invoices'
                    : '${inrFull(invoiced)} invoiced',
                style: GoogleFonts.spaceGrotesk(
                    color: kPoSoft,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(width: 6),
            const Icon(Icons.expand_more_rounded, size: 16, color: kPoMuted),
          ]),
        ),
      ),
    );
  }
}

/// One group of POs under its heading.
class PoSection extends StatelessWidget {
  final String title;
  final String subtitle;
  final Color accent;
  final IconData icon;
  final List<Widget> open;

  /// One line (or an opened card) per used-up PO.
  final List<Widget> usedUp;

  const PoSection({
    super.key,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.icon,
    required this.open,
    required this.usedUp,
  });

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: accent.withAlpha(28),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: accent.withAlpha(70)),
            ),
            child: Icon(icon, size: 15, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: GoogleFonts.spaceGrotesk(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w800)),
              Text(subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                      color: accent, fontSize: 10.5, fontWeight: FontWeight.w600)),
            ]),
          ),
        ]),
      ),
      for (final w in open)
        Padding(padding: const EdgeInsets.only(bottom: 12), child: w),
      if (usedUp.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
          child: Text(
              'USED UP · ${poCount(usedUp.length)}, history only. Click one to see it.',
              style: GoogleFonts.spaceGrotesk(
                  color: kPoMuted,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6)),
        ),
        for (final w in usedUp)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: w),
      ],
      const SizedBox(height: 10),
    ]);
  }
}

/// Manpower and Track & Workshop side by side once there is room for two
/// readable cards; one above the other below that. [below] (other POs) runs
/// the full width underneath.
class PoSectionsLayout extends StatelessWidget {
  final Widget? left;
  final Widget? right;
  final Widget? below;

  /// Two columns from this width. 900 px leaves each card ~440 px, enough
  /// for its three figures on one line; a 1280 px window (less the 220 px
  /// rail) gives ~1020.
  static const twoColumnsFrom = 900.0;

  const PoSectionsLayout({super.key, this.left, this.right, this.below});

  @override
  Widget build(BuildContext context) {
    final l = left, r = right;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      LayoutBuilder(builder: (_, c) {
        if (l != null && r != null && c.maxWidth >= twoColumnsFrom) {
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: l),
            const SizedBox(width: 16),
            Expanded(child: r),
          ]);
        }
        return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [if (l != null) l, if (r != null) r]);
      }),
      if (below != null) below!,
    ]);
  }
}
