// Approvals: entries sent from the TrackLog Field app, waiting for the
// owner (9 Dec 2026). Each shows the attendance and, line by line, what
// approving writes and what it costs. Approving merges it into the muster,
// Other Services and the attendance list exactly as if typed in by hand.
//
// Tabs: Waiting (n) · Decided (last 30 days) · Technicians.
// Waiting starts with any phone asking for access (a name-only sign-in in
// the field app), then the entries; n counts both, as the nav badge does.
// Prices are shown here and only here; the field app shows quantities.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/field_submission.dart';
import '../../services/field_submission_service.dart' show FieldUser;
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

class _ApprovalsScreenState extends State<ApprovalsScreen> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final ApprovalsBackend _backend = widget.backend ?? const LiveApprovalsBackend();
  late final TabController _tabs = TabController(length: 3, vsync: this);
  DateTime _now() => (widget.clock ?? DateTime.now)();

  bool? _canWrite;
  List<FieldSubmission>? _waiting;
  Object? _waitingError;
  List<FieldSubmission>? _decided;
  Object? _decidedError;

  /// Every access request; the Waiting tab shows those still asking.
  List<FieldUser>? _users;
  Object? _usersError;

  /// Bumped after a decision, so every card re-reads the muster (another
  /// entry for the same day now sees what was just written).
  int _epoch = 0;

  /// Reads again by itself every [refreshEvery] while the app is open, and
  /// on every return to it, so a new entry or phone shows without a tap
  /// (11 Dec 2026). Cards being worked on keep their ticks: see [_cardKey].
  Timer? _poll;
  static const refreshEvery = Duration(seconds: 30);
  DateTime? _updatedAt;

  List<FieldUser>? get _asking =>
      _users == null ? null : [for (final u in _users!) if (u.status == 'requested') u];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _canWrite == true) _reload(keepCards: true);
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
    if (!ok) return;
    await _reload();
    _poll ??= Timer.periodic(refreshEvery, (_) {
      final life = WidgetsBinding.instance.lifecycleState;
      if (mounted && (life == null || life == AppLifecycleState.resumed)) _reload(keepCards: true);
    });
  }

  /// [keepCards]: a refresh by itself. A card stays as the owner left it
  /// unless its entry changed; after a decision every card starts afresh.
  Future<void> _reload({bool keepCards = false}) async {
    final (w, d, u) =
        await (_attempt(_backend.waiting()), _attempt(_backend.decided()), _attempt(_backend.fieldUsers())).wait;
    if (!mounted) return;
    setState(() {
      if (w.$1 != null) _waiting = w.$1;
      _waitingError = w.$2;
      if (d.$1 != null) _decided = d.$1;
      _decidedError = d.$2;
      if (u.$1 != null) _users = u.$1;
      _usersError = u.$2;
      if (!keepCards) _epoch++;
      if (w.$2 == null) _updatedAt = _now();
    });
  }

  /// Same entry, same content, same key: its ticks and notes stay. A day
  /// the technician corrected gets a fresh card.
  String _cardKey(FieldSubmission s) =>
      '${s.id ?? s.clientId}-${jsonEncode(s.payload.toJson()).hashCode}-$_epoch';

  /// After a request is decided on the Technicians tab: only the requests
  /// changed, so the entry cards keep their ticks.
  Future<void> _reloadUsers() async {
    final u = await _attempt(_backend.fieldUsers());
    if (!mounted) return;
    setState(() {
      if (u.$1 != null) _users = u.$1;
      _usersError = u.$2;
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

  void _onRequestDecided(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    _reloadUsers();
  }

  String _waitingLabel() {
    final entries = _waiting?.length;
    final asking = _asking?.length;
    if (entries == null && asking == null) return 'Waiting';
    return 'Waiting (${(entries ?? 0) + (asking ?? 0)})';
  }

  String _techniciansLabel() {
    final asking = _asking?.length ?? 0;
    return asking == 0 ? 'Technicians' : 'Technicians ($asking)';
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
          if (_canWrite == null)
            Expanded(child: Center(child: CircularProgressIndicator(color: c.teal)))
          else if (_canWrite == false)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: apNotice('Only TrackLog owners can approve field entries.', c.amber,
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
              labelColor: c.teal,
              unselectedLabelColor: c.muted,
              indicatorColor: c.teal,
              dividerColor: c.line,
              labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              tabs: [
                Tab(key: const Key('tab-waiting'), text: _waitingLabel()),
                const Tab(key: Key('tab-decided'), text: 'Decided'),
                Tab(key: const Key('tab-technicians'), text: _techniciansLabel()),
              ],
            ),
            Expanded(
              child: TabBarView(controller: _tabs, children: [
                _waitingTab(c),
                _decidedTab(c),
                ApprovalsTechnicians(backend: _backend, onChanged: _reloadUsers),
              ]),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _header(ApColors c) {
    final narrow = MediaQuery.of(context).size.width < 520;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
      child: Row(children: [
        Icon(Icons.approval_outlined, color: c.teal, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('APPROVALS',
                style: TextStyle(
                    color: c.teal, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.6)),
            Text('Entries and phone sign-ins from the TrackLog Field app',
                style: TextStyle(color: c.muted, fontSize: 12)),
            if (_updatedAt != null)
              Text('Updated ${DateFormat('HH:mm').format(_updatedAt!)} · refreshes by itself',
                  key: const Key('updated-at'), style: TextStyle(color: c.muted, fontSize: 11)),
          ]),
        ),
        if (_canWrite == true)
          narrow
              ? IconButton(
                  key: const Key('reload'),
                  tooltip: 'Reload',
                  onPressed: _reload,
                  icon: Icon(Icons.refresh, color: c.muted))
              : TextButton.icon(
                  key: const Key('reload'),
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Reload'),
                  style: TextButton.styleFrom(foregroundColor: c.muted),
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

  Widget _waitingTab(ApColors c) {
    final list = _waiting;
    final asking = _asking;
    if (_waitingError != null && list == null && asking == null) {
      return _list(key: const Key('waiting-list'), children: [
        apNotice(approvalsErrorText(_waitingError!), c.red, Icons.error_outline,
            key: const Key('waiting-error')),
        if (_sayUsersError) _usersNotice(c),
      ]);
    }
    if (list == null && asking == null && _usersError == null) {
      return Center(child: CircularProgressIndicator(color: c.teal));
    }
    final entries = list ?? const <FieldSubmission>[];
    final phones = asking ?? const <FieldUser>[];
    // Honest: "nothing waiting" only when both lists were read and are empty.
    final nothing = list != null && asking != null && entries.isEmpty && phones.isEmpty;
    return _list(key: const Key('waiting-list'), children: [
      if (_waitingError != null)
        apNotice(approvalsErrorText(_waitingError!), c.red, Icons.error_outline,
            key: const Key('waiting-error')),
      if (_sayUsersError) _usersNotice(c),
      if (phones.isNotEmpty) ...[
        _heading(c, 'PHONES ASKING TO JOIN (${phones.length})', const Key('asking-heading')),
        for (final u in phones)
          AccessRequestCard(
            key: ValueKey('ask-${u.id}'),
            user: u,
            backend: _backend,
            onDecided: _onRequestDecided,
          ),
        if (entries.isNotEmpty) _heading(c, 'ENTRIES (${entries.length})', const Key('entries-heading')),
      ],
      if (nothing)
        Padding(
          padding: const EdgeInsets.only(top: 36),
          child: Column(children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: c.green.withAlpha(30), shape: BoxShape.circle),
              child: Icon(Icons.task_alt, size: 38, color: c.green),
            ),
            const SizedBox(height: 14),
            Text('All caught up',
                style: TextStyle(color: c.text, fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
                'Nothing waiting. Entries sent from the field app, and phones asking to join, appear here.',
                key: const Key('waiting-empty'),
                textAlign: TextAlign.center,
                style: TextStyle(color: c.muted, fontSize: 14, height: 1.35)),
            const SizedBox(height: 4),
            Text('This page checks by itself every 30 seconds.',
                textAlign: TextAlign.center, style: TextStyle(color: c.muted, fontSize: 12)),
          ]),
        ),
      for (final s in entries)
        ApprovalCard(
          key: ValueKey(_cardKey(s)),
          sub: s,
          backend: _backend,
          clock: _now,
          onDecided: _onDecided,
        ),
    ]);
  }

  /// Not said twice when neither table is there yet (the same plain words).
  bool get _sayUsersError =>
      _usersError != null &&
      !(_waitingError != null && isMissingTable(_waitingError!) && isMissingTable(_usersError!));

  Widget _usersNotice(ApColors c) => apNotice(
      "Couldn't check for phones asking to join. ${approvalsErrorText(_usersError!)}", c.red, Icons.error_outline,
      key: const Key('asking-error'));

  /// Full width, so it sits at the cards' left edge rather than centred.
  Widget _heading(ApColors c, String text, Key key) => SizedBox(
      key: key,
      width: double.infinity,
      child: Padding(padding: const EdgeInsets.only(left: 2), child: apLabel(c, text)));

  Widget _decidedTab(ApColors c) {
    final list = _decided;
    if (_decidedError != null && list == null) {
      return _list(key: const Key('decided-list'), children: [
        apNotice(approvalsErrorText(_decidedError!), c.red, Icons.error_outline),
      ]);
    }
    if (list == null) return Center(child: CircularProgressIndicator(color: c.teal));
    // Phones approved or blocked in the same 30 days, in among the entries,
    // newest decision first.
    final since = _now().subtract(const Duration(days: 30));
    final rows = <(DateTime?, Widget)>[
      for (final s in list) (s.reviewedAt, _DecidedRow(sub: s)),
      for (final u in _users ?? const <FieldUser>[])
        if (u.status != 'requested' && u.decidedAt != null && u.decidedAt!.isAfter(since))
          (u.decidedAt, _DecidedAccessRow(user: u)),
    ]..sort((a, b) => (b.$1 ?? DateTime(0)).compareTo(a.$1 ?? DateTime(0)));
    return _list(key: const Key('decided-list'), children: [
      if (rows.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 40),
          child: Text('Nothing decided in the last 30 days.',
              textAlign: TextAlign.center, style: TextStyle(color: c.muted, fontSize: 14)),
        ),
      for (final r in rows) r.$2,
    ]);
  }
}

/// A phone's access request, once approved or blocked.
class _DecidedAccessRow extends StatelessWidget {
  final FieldUser user;
  const _DecidedAccessRow({required this.user});

  @override
  Widget build(BuildContext context) {
    final c = ApColors.of(context);
    final blocked = user.status == 'blocked';
    final facts = fieldUserFacts(user);
    return Container(
      key: Key('decided-access-${user.id}'),
      decoration: apCard(c),
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Icon(Icons.phone_android, size: 18, color: c.teal),
          Text("${fieldUserName(user)}'s phone",
              style: TextStyle(color: c.text, fontSize: 15, fontWeight: FontWeight.w800)),
          apChip(blocked ? 'Access blocked' : 'Access approved', blocked ? c.red : c.green),
        ]),
        const SizedBox(height: 6),
        Text(
            blocked
                ? 'Asked to use the TrackLog Field app. Blocked: it cannot send anything.'
                : 'Asked to use the TrackLog Field app. It can now send attendance, '
                    'NATRAX services and items.',
            style: TextStyle(color: c.text, fontSize: 13)),
        const SizedBox(height: 4),
        Text([if (facts.isNotEmpty) facts, fieldUserDecision(user)].join(' · '),
            style: TextStyle(color: c.muted, fontSize: 12)),
      ]),
    );
  }
}

class _DecidedRow extends StatelessWidget {
  final FieldSubmission sub;
  const _DecidedRow({required this.sub});

  @override
  Widget build(BuildContext context) {
    final c = ApColors.of(context);
    final (label, colour) = switch (sub.status) {
      FieldStatus.approved => ('Approved', c.green),
      FieldStatus.rejected => ('Not approved', c.red),
      FieldStatus.withdrawn => ('Withdrawn by the technician', c.muted),
      FieldStatus.pending => ('Waiting', c.amber),
    };
    final who = (sub.submittedName ?? sub.submittedEmail ?? '').trim();
    final when = sub.reviewedAt == null ? null : DateFormat('d MMM, HH:mm').format(sub.reviewedAt!.toLocal());
    final saved = mergedSummary(sub.merged);
    final p = sub.payload;
    return Container(
      decoration: apCard(c),
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(DateFormat('EEE d MMM yyyy').format(sub.entryDate),
              style: TextStyle(color: c.text, fontSize: 15, fontWeight: FontWeight.w800)),
          apChip(label, colour, key: Key('decided-${sub.clientId}')),
          if ((sub.projectName ?? '').isNotEmpty) apChip(sub.projectName!, c.teal),
        ]),
        const SizedBox(height: 6),
        Text(
          [
            if (who.isNotEmpty) 'From $who',
            'head count ${p.people.length}',
            if (sub.reviewedBy != null) 'decided by ${sub.reviewedBy}',
            if (when != null) when,
          ].join(' · '),
          style: TextStyle(color: c.muted, fontSize: 12),
        ),
        if ((sub.reviewNote ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text('“${sub.reviewNote!.trim()}”',
              style: TextStyle(color: c.text, fontSize: 13, fontStyle: FontStyle.italic)),
        ],
        if (saved.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text('Saved: $saved', style: TextStyle(color: c.muted, fontSize: 12)),
        ],
      ]),
    );
  }
}
