// Approvals: entries sent from the TrackLog Field app, waiting for the
// owner (9 Dec 2026). Each shows the attendance and, line by line, what
// approving writes and what it costs. Approving merges it into the muster,
// Other Services and the attendance list exactly as if typed in by hand.
//
// Tabs: Waiting (n) · Decided (last 30 days) · Technicians.
// Prices are shown here and only here; the field app shows quantities.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/field_submission.dart';
import 'approval_card.dart';
import 'approvals_backend.dart';
import 'approvals_style.dart';
import 'approvals_technicians.dart';

class ApprovalsScreen extends StatefulWidget {
  /// Null in the app (LiveApprovalsBackend); a fake in tests.
  final ApprovalsBackend? backend;
  final DateTime Function()? clock;
  const ApprovalsScreen({super.key, this.backend, this.clock});

  @override
  State<ApprovalsScreen> createState() => _ApprovalsScreenState();
}

class _ApprovalsScreenState extends State<ApprovalsScreen> with SingleTickerProviderStateMixin {
  late final ApprovalsBackend _backend = widget.backend ?? const LiveApprovalsBackend();
  late final TabController _tabs = TabController(length: 3, vsync: this);
  DateTime _now() => (widget.clock ?? DateTime.now)();

  bool? _canWrite;
  List<FieldSubmission>? _waiting;
  Object? _waitingError;
  List<FieldSubmission>? _decided;
  Object? _decidedError;

  /// Bumped after a decision, so every card re-reads the muster (another
  /// entry for the same day now sees what was just written).
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    bool ok;
    try {
      ok = await _backend.canWrite();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _canWrite = ok);
    if (ok) await _reload();
  }

  Future<void> _reload() async {
    final (w, d) = await (_attempt(_backend.waiting()), _attempt(_backend.decided())).wait;
    if (!mounted) return;
    setState(() {
      if (w.$1 != null) _waiting = w.$1;
      _waitingError = w.$2;
      if (d.$1 != null) _decided = d.$1;
      _decidedError = d.$2;
      _epoch++;
    });
  }

  static Future<(T?, Object?)> _attempt<T>(Future<T> f) async {
    try {
      return (await f, null);
    } catch (e) {
      return (null, e);
    }
  }

  void _onDecided(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kApBg,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _header(),
          if (_canWrite == null)
            const Expanded(child: Center(child: CircularProgressIndicator(color: kApTeal)))
          else if (_canWrite == false)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: apNotice('Only TrackLog owners can approve field entries.', kApAmber,
                      Icons.lock_outline,
                      key: const Key('not-writer')),
                ),
              ),
            )
          else ...[
            TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: kApTeal,
              unselectedLabelColor: kApMuted,
              indicatorColor: kApTeal,
              dividerColor: kApLine,
              labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              tabs: [
                Tab(
                    key: const Key('tab-waiting'),
                    text: _waiting == null ? 'Waiting' : 'Waiting (${_waiting!.length})'),
                const Tab(key: Key('tab-decided'), text: 'Decided'),
                const Tab(key: Key('tab-technicians'), text: 'Technicians'),
              ],
            ),
            Expanded(
              child: TabBarView(controller: _tabs, children: [
                _waitingTab(),
                _decidedTab(),
                ApprovalsTechnicians(backend: _backend),
              ]),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _header() {
    final narrow = MediaQuery.of(context).size.width < 520;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
      child: Row(children: [
        const Icon(Icons.approval_outlined, color: kApTeal, size: 22),
        const SizedBox(width: 10),
        const Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('APPROVALS',
                style: TextStyle(
                    color: kApTeal, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.6)),
            Text('Entries from the TrackLog Field app', style: TextStyle(color: kApMuted, fontSize: 12)),
          ]),
        ),
        if (_canWrite == true)
          narrow
              ? IconButton(
                  key: const Key('reload'),
                  tooltip: 'Reload',
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh, color: kApMuted))
              : TextButton.icon(
                  key: const Key('reload'),
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Reload'),
                  style: TextButton.styleFrom(foregroundColor: kApMuted),
                ),
      ]),
    );
  }

  Widget _list({required Key key, required List<Widget> children}) => RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          key: key,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 80),
          children: [
            for (final c in children)
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1000),
                  child: Padding(padding: const EdgeInsets.only(bottom: 14), child: c),
                ),
              ),
          ],
        ),
      );

  Widget _waitingTab() {
    final list = _waiting;
    if (_waitingError != null && list == null) {
      return _list(key: const Key('waiting-list'), children: [
        apNotice(approvalsErrorText(_waitingError!), kApRed, Icons.error_outline,
            key: const Key('waiting-error')),
      ]);
    }
    if (list == null) return const Center(child: CircularProgressIndicator(color: kApTeal));
    return _list(key: const Key('waiting-list'), children: [
      if (_waitingError != null)
        apNotice(approvalsErrorText(_waitingError!), kApRed, Icons.error_outline),
      if (list.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 40),
          child: Text('Nothing waiting. Entries sent from the field app appear here.',
              key: Key('waiting-empty'),
              textAlign: TextAlign.center,
              style: TextStyle(color: kApMuted, fontSize: 14)),
        ),
      for (final s in list)
        ApprovalCard(
          key: ValueKey('${s.id ?? s.clientId}-$_epoch'),
          sub: s,
          backend: _backend,
          clock: _now,
          onDecided: _onDecided,
        ),
    ]);
  }

  Widget _decidedTab() {
    final list = _decided;
    if (_decidedError != null && list == null) {
      return _list(key: const Key('decided-list'), children: [
        apNotice(approvalsErrorText(_decidedError!), kApRed, Icons.error_outline),
      ]);
    }
    if (list == null) return const Center(child: CircularProgressIndicator(color: kApTeal));
    return _list(key: const Key('decided-list'), children: [
      if (list.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 40),
          child: Text('Nothing decided in the last 30 days.',
              textAlign: TextAlign.center, style: TextStyle(color: kApMuted, fontSize: 14)),
        ),
      for (final s in list) _DecidedRow(sub: s),
    ]);
  }
}

class _DecidedRow extends StatelessWidget {
  final FieldSubmission sub;
  const _DecidedRow({required this.sub});

  @override
  Widget build(BuildContext context) {
    final (label, colour) = switch (sub.status) {
      FieldStatus.approved => ('Approved', kApGreen),
      FieldStatus.rejected => ('Not approved', kApRed),
      FieldStatus.withdrawn => ('Withdrawn by the technician', kApMuted),
      FieldStatus.pending => ('Waiting', kApAmber),
    };
    final who = (sub.submittedName ?? sub.submittedEmail ?? '').trim();
    final when = sub.reviewedAt == null ? null : DateFormat('d MMM, HH:mm').format(sub.reviewedAt!.toLocal());
    final saved = mergedSummary(sub.merged);
    final p = sub.payload;
    return Container(
      decoration: apCard(),
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(DateFormat('EEE d MMM yyyy').format(sub.entryDate),
              style: const TextStyle(color: kApText, fontSize: 15, fontWeight: FontWeight.w800)),
          apChip(label, colour, key: Key('decided-${sub.clientId}')),
          if ((sub.projectName ?? '').isNotEmpty) apChip(sub.projectName!, kApTeal),
        ]),
        const SizedBox(height: 6),
        Text(
          [
            if (who.isNotEmpty) 'From $who',
            'head count ${p.people.length}',
            if (sub.reviewedBy != null) 'decided by ${sub.reviewedBy}',
            if (when != null) when,
          ].join(' · '),
          style: const TextStyle(color: kApMuted, fontSize: 12),
        ),
        if ((sub.reviewNote ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text('“${sub.reviewNote!.trim()}”',
              style: const TextStyle(color: kApText, fontSize: 13, fontStyle: FontStyle.italic)),
        ],
        if (saved.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text('Saved: $saved', style: const TextStyle(color: kApMuted, fontSize: 12)),
        ],
      ]),
    );
  }
}
