import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/field_submission.dart';
import '../../services/field_submission_service.dart' show ApprovalContext;
import '../session_history_screen/dashboard_panels.dart' show inrFull;
import 'approvals_backend.dart';
import 'approvals_style.dart';

/// One entry waiting for approval: who sent it, the attendance, and line
/// by line what approving writes and what it costs. Unticking a line
/// leaves it out (the plan is rebuilt without it).
class ApprovalCard extends StatefulWidget {
  final FieldSubmission sub;
  final ApprovalsBackend backend;
  final DateTime Function() clock;

  /// Called once the entry is approved or turned down, with what to say.
  final void Function(String message) onDecided;

  const ApprovalCard({
    super.key,
    required this.sub,
    required this.backend,
    required this.clock,
    required this.onDecided,
  });

  @override
  State<ApprovalCard> createState() => _ApprovalCardState();
}

class _ApprovalCardState extends State<ApprovalCard> {
  ApprovalContext? _ctx;
  Object? _ctxError;
  final Set<String> _leaveOut = {};
  bool _busy = false;
  String? _error;
  ({bool ok, String text})? _check;

  FieldSubmission get _sub => widget.sub;

  @override
  void initState() {
    super.initState();
    _loadContext();
  }

  Future<void> _loadContext() async {
    setState(() {
      _ctx = null;
      _ctxError = null;
    });
    try {
      final c = await widget.backend.contextFor(_sub.entryDate);
      if (mounted) setState(() => _ctx = c);
    } catch (e) {
      if (mounted) setState(() => _ctxError = e);
    }
  }

  FieldMergePlan? get _plan {
    final c = _ctx;
    if (c == null) return null;
    return FieldMergePlan.build(
      sub: _sub,
      manpowerPo: c.manpowerPo,
      manpowerRatePerDay: c.manpowerRatePerDay,
      existing: c.existing,
      alreadyPresent: c.alreadyPresent,
      leaveOut: _leaveOut,
      today: widget.clock(),
    );
  }

  Future<void> _approve(FieldMergePlan plan) async {
    final answer = await showDialog<({String note})>(
      context: context,
      builder: (_) => _ApproveDialog(
        heading: '${_dateLong(_sub.entryDate)} · ${_sub.projectName ?? 'no programme'}',
        total: plan.total,
        worstCase: plan.lines.any((l) => l.worstCase && !l.leftOut && (l.amount ?? 0) > 0),
      ),
    );
    if (answer == null || !mounted) return;
    final text = answer.note;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await widget.backend.approve(_sub, plan, note: text.isEmpty ? null : text);
      final saved = mergedSummary(res);
      widget.onDecided('Approved ${_dateShort(_sub.entryDate)}.${saved.isEmpty ? '' : ' Saved: $saved.'}');
    } catch (e) {
      if (mounted) setState(() => _error = approvalsErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject() async {
    final text = (await showDialog<String>(context: context, builder: (_) => const _RejectDialog()))
            ?.trim() ??
        '';
    if (text.isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.backend.reject(_sub, text);
      widget.onDecided('Marked ${_dateShort(_sub.entryDate)} as not approved. The technician sees your reason.');
    } catch (e) {
      if (mounted) setState(() => _error = approvalsErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _dryRun(FieldMergePlan plan) async {
    setState(() {
      _busy = true;
      _check = null;
      _error = null;
    });
    try {
      final res = await widget.backend.approve(_sub, plan, dryRun: true);
      final saved = mergedSummary(res);
      _check = (ok: true, text: 'All lines would save${saved.isEmpty ? '' : ': $saved'}. Nothing was changed.');
    } catch (e) {
      _check = (ok: false, text: approvalsErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return Container(
      decoration: apCard(),
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 760;
        final people = _people();
        final planCol = _planSection(plan, box.maxWidth);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _header(),
          const Divider(color: kApLine, height: 24),
          if (wide)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 270, child: people),
              const SizedBox(width: 20),
              Expanded(child: planCol),
            ])
          else ...[
            people,
            const SizedBox(height: 16),
            planCol,
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            apNotice(_error!, kApRed, Icons.error_outline, key: const Key('card-error')),
          ],
          if (_check != null) ...[
            const SizedBox(height: 12),
            apNotice(_check!.text, _check!.ok ? kApGreen : kApRed,
                _check!.ok ? Icons.check_circle_outline : Icons.error_outline,
                key: const Key('check-result')),
          ],
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.end, children: [
            TextButton.icon(
              key: const Key('check-only'),
              onPressed: _busy || plan == null || !plan.canApprove ? null : () => _dryRun(plan),
              icon: const Icon(Icons.fact_check_outlined, size: 18),
              label: const Text('Check only'),
              style: TextButton.styleFrom(foregroundColor: kApMuted, minimumSize: const Size(48, 44)),
            ),
            OutlinedButton.icon(
              key: const Key('reject'),
              onPressed: _busy ? null : _reject,
              icon: const Icon(Icons.close, size: 18),
              label: const Text('Not approved…'),
              style: OutlinedButton.styleFrom(
                foregroundColor: kApRed,
                side: const BorderSide(color: kApRed),
                minimumSize: const Size(48, 44),
              ),
            ),
            FilledButton.icon(
              key: const Key('approve'),
              onPressed: _busy || plan == null || !plan.canApprove ? null : () => _approve(plan),
              icon: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.check, size: 18),
              label: const Text('Approve'),
              style: FilledButton.styleFrom(
                backgroundColor: kApTeal,
                foregroundColor: Colors.black,
                disabledBackgroundColor: kApLine,
                minimumSize: const Size(48, 44),
              ),
            ),
          ]),
        ]);
      }),
    );
  }

  Widget _header() {
    final sentAt = _sub.submittedAt;
    final who = [
      if ((_sub.submittedName ?? '').trim().isNotEmpty) _sub.submittedName!.trim(),
      if ((_sub.submittedEmail ?? '').trim().isNotEmpty) _sub.submittedEmail!.trim(),
    ].join(' · ');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(_dateLong(_sub.entryDate),
            style: const TextStyle(color: kApText, fontSize: 18, fontWeight: FontWeight.w800)),
        apChip(_sub.projectName ?? 'No programme', _sub.projectName == null ? kApAmber : kApTeal),
      ]),
      const SizedBox(height: 4),
      Text(
        [
          if (who.isNotEmpty) 'From $who',
          if (sentAt != null) 'sent ${DateFormat('d MMM, HH:mm').format(sentAt.toLocal())}',
        ].join(' · '),
        style: const TextStyle(color: kApMuted, fontSize: 13),
      ),
    ]);
  }

  Widget _people() {
    final p = _sub.payload;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      apLabel('ATTENDANCE'),
      const SizedBox(height: 6),
      Text('Head count ${p.people.length}',
          key: const Key('card-head-count'),
          style: const TextStyle(color: kApText, fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      if (p.people.isEmpty)
        const Text('Nobody ticked.', style: TextStyle(color: kApMuted, fontSize: 13))
      else
        for (final person in p.people)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              const Icon(Icons.person, size: 16, color: kApTeal),
              const SizedBox(width: 6),
              Expanded(
                child: Text(person.name,
                    style: const TextStyle(color: kApText, fontSize: 14, fontWeight: FontWeight.w600)),
              ),
              Text('${person.timeIn ?? '—'} – ${person.timeOut ?? '—'}',
                  style: const TextStyle(color: kApMuted, fontSize: 13)),
            ]),
          ),
      if (p.note.trim().isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('“${p.note.trim()}”',
            style: const TextStyle(color: kApText, fontSize: 13, fontStyle: FontStyle.italic)),
      ],
    ]);
  }

  Widget _planSection(FieldMergePlan? plan, double width) {
    final narrow = width < 460;
    if (_ctxError != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        apNotice("Couldn't load the muster for this day. ${approvalsErrorText(_ctxError!)}", kApRed,
            Icons.error_outline),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(onPressed: _loadContext, child: const Text('Try again')),
        ),
      ]);
    }
    if (plan == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(
            child: SizedBox(
                width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: kApTeal))),
      );
    }
    final unpriced = plan.lines.any((l) => !l.leftOut && l.amount == null && !_isRecord(l));
    final worst = plan.lines.any((l) => !l.leftOut && l.worstCase && (l.amount ?? 0) > 0);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      apLabel('WHAT APPROVING WRITES'),
      const SizedBox(height: 6),
      if (plan.lines.isEmpty)
        const Text('Nothing in this entry to write.', style: TextStyle(color: kApMuted, fontSize: 13)),
      for (final l in plan.lines) _line(l, narrow),
      const Divider(color: kApLine, height: 20),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Total', style: TextStyle(color: kApText, fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(inrFull(plan.total),
                key: const Key('plan-total'),
                style: const TextStyle(color: kApTeal, fontSize: 20, fontWeight: FontWeight.w800)),
            Text(
              [
                'no GST (SEZ)',
                if (worst) 'workshop at worst case',
              ].join(' · '),
              textAlign: TextAlign.end,
              style: const TextStyle(color: kApMuted, fontSize: 11),
            ),
          ]),
        ),
      ]),
      if (unpriced)
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('Plus manpower: its day rate is not on record, so it is not in the total.',
              style: TextStyle(color: kApAmber, fontSize: 12)),
        ),
      for (final w in plan.warnings)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: apNotice(w, kApAmber, Icons.warning_amber_rounded),
        ),
      for (final b in plan.blockers)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: apNotice(b, kApRed, Icons.block, key: const Key('plan-blocker')),
        ),
    ]);
  }

  static bool _isRecord(PlanLine l) => l.key.startsWith('item:');

  Widget _line(PlanLine l, bool narrow) {
    final off = l.leftOut;
    final amount = l.amount == null
        ? (_isRecord(l) ? 'no cost' : 'rate not known')
        : inrFull(l.amount!);
    final sub = off
        ? 'left out'
        : l.worstCase
            ? 'accrued · worst case'
            : (_isRecord(l) ? 'record only' : null);
    final amountCol = Column(
      crossAxisAlignment: narrow ? CrossAxisAlignment.start : CrossAxisAlignment.end,
      children: [
        Text(amount,
            key: Key('amount-${l.key}'),
            style: TextStyle(
              color: off ? kApMuted : (l.amount == null ? kApMuted : kApText),
              fontSize: 15,
              fontWeight: FontWeight.w700,
              decoration: off ? TextDecoration.lineThrough : null,
            )),
        if (sub != null)
          Text(sub,
              textAlign: narrow ? TextAlign.start : TextAlign.end,
              style: const TextStyle(color: kApMuted, fontSize: 11)),
      ],
    );
    return InkWell(
      key: Key('line-${l.key}'),
      borderRadius: BorderRadius.circular(8),
      onTap: _busy
          ? null
          : () => setState(() {
                _check = null;
                off ? _leaveOut.remove(l.key) : _leaveOut.add(l.key);
              }),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 40,
            height: 40,
            child: Checkbox(
              key: Key('tick-${l.key}'),
              value: !off,
              activeColor: kApTeal,
              checkColor: Colors.black,
              side: const BorderSide(color: kApMuted, width: 1.5),
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                        _check = null;
                        v == true ? _leaveOut.remove(l.key) : _leaveOut.add(l.key);
                      }),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.title,
                    style: TextStyle(
                      color: off ? kApMuted : kApText,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      decoration: off ? TextDecoration.lineThrough : null,
                    )),
                if (l.detail.isNotEmpty)
                  Text(l.detail, style: const TextStyle(color: kApMuted, fontSize: 12)),
                if (narrow) ...[const SizedBox(height: 2), amountCol],
              ]),
            ),
          ),
          if (!narrow) ...[
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 170),
              child: Padding(padding: const EdgeInsets.only(top: 8), child: amountCol),
            ),
          ],
        ]),
      ),
    );
  }
}

String _dateLong(DateTime d) => DateFormat('EEE d MMM yyyy').format(d);
String _dateShort(DateTime d) => DateFormat('d MMM').format(d);

// The two dialogs own their text controllers, so a controller lives exactly
// as long as its field, closing animation included.

/// "Approve this entry?" with the total. Gives back the note (maybe empty)
/// on Approve, null on Cancel.
class _ApproveDialog extends StatefulWidget {
  final String heading;
  final double total;
  final bool worstCase;
  const _ApproveDialog({required this.heading, required this.total, required this.worstCase});

  @override
  State<_ApproveDialog> createState() => _ApproveDialogState();
}

class _ApproveDialogState extends State<_ApproveDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: kApSurface,
      title: const Text('Approve this entry?', style: TextStyle(color: kApText)),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.heading, style: const TextStyle(color: kApMuted, fontSize: 13)),
          const SizedBox(height: 12),
          Text('Adds ${inrFull(widget.total)} to the records.',
              key: const Key('approve-total'),
              style: const TextStyle(color: kApText, fontSize: 16, fontWeight: FontWeight.w700)),
          if (widget.worstCase)
            const Text('Workshop is counted at the full day rate (worst case).',
                style: TextStyle(color: kApMuted, fontSize: 12)),
          const SizedBox(height: 14),
          TextField(
            key: const Key('approve-note'),
            controller: _note,
            style: const TextStyle(color: kApText),
            decoration: apInput('Note (optional)'),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          key: const Key('approve-confirm'),
          style: FilledButton.styleFrom(backgroundColor: kApTeal, foregroundColor: Colors.black),
          onPressed: () => Navigator.of(context).pop((note: _note.text.trim())),
          child: const Text('Approve'),
        ),
      ],
    );
  }
}

/// "Not approved": the reason is required. Gives back the reason, or null.
class _RejectDialog extends StatefulWidget {
  const _RejectDialog();

  @override
  State<_RejectDialog> createState() => _RejectDialogState();
}

class _RejectDialogState extends State<_RejectDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final empty = _reason.text.trim().isEmpty;
    return AlertDialog(
      backgroundColor: kApSurface,
      title: const Text('Not approved', style: TextStyle(color: kApText)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Say why. The technician sees this on their phone.',
            style: TextStyle(color: kApMuted, fontSize: 13)),
        const SizedBox(height: 12),
        TextField(
          key: const Key('reject-reason'),
          controller: _reason,
          autofocus: true,
          maxLines: 3,
          minLines: 2,
          style: const TextStyle(color: kApText),
          decoration: apInput('Reason'),
          onChanged: (_) => setState(() {}),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          key: const Key('reject-confirm'),
          style: FilledButton.styleFrom(backgroundColor: kApRed, foregroundColor: Colors.black),
          onPressed: empty ? null : () => Navigator.of(context).pop(_reason.text.trim()),
          child: const Text('Not approved'),
        ),
      ],
    );
  }
}
