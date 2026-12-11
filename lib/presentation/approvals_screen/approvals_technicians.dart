import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/field_submission_service.dart' show FieldActivity, FieldUser;
import 'approvals_backend.dart';
import 'approvals_style.dart';

/// The name to show for a request: the name typed on the phone, else the
/// email of an older account.
String fieldUserName(FieldUser u) =>
    u.displayName.trim().isNotEmpty ? u.displayName.trim() : (u.email ?? 'No name given');

String _at(DateTime t) => DateFormat('d MMM yyyy, HH:mm').format(t.toLocal());

/// "98765 43210 · asked on 8 Dec 2026, 15:41", plus the email only for an
/// older email account (a name-only sign-in has none).
String fieldUserFacts(FieldUser u) => [
      if ((u.phone ?? '').trim().isNotEmpty) u.phone!.trim(),
      if (u.requestedAt != null) 'asked on ${_at(u.requestedAt!)}',
      if ((u.email ?? '').trim().isNotEmpty) u.email!.trim(),
    ].join(' · ');

/// "Approved on 11 Dec 2026, 15:43 by dhrupad_ma@goodyear.com"; empty while
/// it still asks.
String fieldUserDecision(FieldUser u) {
  if (u.status == 'requested') return '';
  final what = u.status == 'blocked' ? 'Blocked' : 'Approved';
  return [
    if (u.decidedAt != null) '$what on ${_at(u.decidedAt!)}' else what,
    if ((u.decidedBy ?? '').trim().isNotEmpty) 'by ${u.decidedBy!.trim()}',
  ].join(' ');
}

/// What a technician has sent: "Nothing sent yet", or "3 days sent (1
/// waiting for you) · 2 items logged · last day sent 10 Dec 2026, 18:20".
String fieldActivityText(FieldActivity? a) {
  if (a == null || (a.days == 0 && a.items == 0)) return 'Nothing sent yet';
  String n(int v, String one, String many) => '$v ${v == 1 ? one : many}';
  return [
    if (a.days > 0) '${n(a.days, 'day', 'days')} sent${a.waiting > 0 ? ' (${a.waiting} waiting for you)' : ''}',
    if (a.items > 0) '${n(a.items, 'item', 'items')} logged',
    if (a.lastSent != null) 'last day sent ${_at(a.lastSent!)}',
  ].join(' · ');
}

/// What approving a phone lets it do, for the request card.
const kAccessAsks = [
  (Icons.groups_outlined, 'Attendance, in and out times'),
  (Icons.local_drink_outlined, 'NATRAX services: Bisleri, EV charging, dead weight'),
  (Icons.inventory_2_outlined, 'Tyres, vehicles, tools in and out'),
];

const kAccessNote = 'Each day still waits here for your approval; items go straight into the register. '
    'Block it if you do not know who this is.';

/// What to say once a request is approved or blocked.
String fieldUserDecidedText(FieldUser u, {required bool approve}) => approve
    ? '${fieldUserName(u)} can now send entries from the field app.'
    : '${fieldUserName(u)} is blocked from the field app.';

/// A phone asking to use the TrackLog Field app, as a card with Approve and
/// Block, for the top of the Waiting tab. Acts by the row's id, as the
/// Technicians tab does: a name-only sign-in has no email.
class AccessRequestCard extends StatefulWidget {
  final FieldUser user;
  final ApprovalsBackend backend;

  /// Called once approved or blocked, with what to say.
  final void Function(String message) onDecided;

  const AccessRequestCard({super.key, required this.user, required this.backend, required this.onDecided});

  @override
  State<AccessRequestCard> createState() => _AccessRequestCardState();
}

class _AccessRequestCardState extends State<AccessRequestCard> {
  bool _busy = false;

  Future<void> _decide(bool approve) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await widget.backend.decideFieldUser(widget.user.id, approve: approve);
      widget.onDecided(fieldUserDecidedText(widget.user, approve: approve));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(approvalsErrorText(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ApColors.of(context);
    final u = widget.user;
    final facts = fieldUserFacts(u);
    final name = fieldUserName(u);
    return Container(
      decoration: apCard(c),
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          apAvatar(name, c.amber, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: TextStyle(color: c.text, fontSize: 17, fontWeight: FontWeight.w800)),
              if (facts.isNotEmpty)
                apInfoLine(c, Icons.schedule, facts, key: Key('ask-facts-${u.id}')),
            ]),
          ),
          const SizedBox(width: 8),
          apChip('Asks for access', c.amber),
        ]),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          decoration: BoxDecoration(color: c.teal.withAlpha(16), borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Signed in to TrackLog Field with this name. Wants to send:',
                key: Key('ask-what-${u.id}'),
                style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final (icon, text) in kAccessAsks)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: c.line)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 15, color: c.teal),
                    const SizedBox(width: 5),
                    Flexible(child: Text(text, style: TextStyle(color: c.text, fontSize: 12))),
                  ]),
                ),
            ]),
          ]),
        ),
        const SizedBox(height: 6),
        apInfoLine(c, Icons.info_outline, kAccessNote),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Row(children: [
              Expanded(
                child: apButton(c, 'Block', c.red, () => _decide(false), Key('ask-block-${u.id}'), busy: _busy),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  key: Key('ask-approve-${u.id}'),
                  onPressed: _busy ? null : () => _decide(true),
                  style: FilledButton.styleFrom(
                      backgroundColor: c.teal, foregroundColor: c.onAccent, minimumSize: const Size(48, 46)),
                  icon: _busy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.check, size: 20),
                  label: const Text('Approve'),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Who may use the TrackLog Field app, and the names it offers for
/// attendance.
class ApprovalsTechnicians extends StatefulWidget {
  final ApprovalsBackend backend;

  /// Called after a request is approved or blocked here, so the tab labels
  /// and the Waiting tab catch up.
  final VoidCallback? onChanged;

  const ApprovalsTechnicians({super.key, required this.backend, this.onChanged});

  @override
  State<ApprovalsTechnicians> createState() => _ApprovalsTechniciansState();
}

class _ApprovalsTechniciansState extends State<ApprovalsTechnicians> {
  List<FieldUser>? _users;
  List<String>? _roster;
  /// Days and items sent per sign-in. Empty when it could not be read: the
  /// rows then just leave it out.
  Map<String, FieldActivity> _activity = const {};
  Object? _usersError;
  Object? _rosterError;
  final Set<String> _busy = {};
  final _newName = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _newName.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // Both at once, each with its own error, so one failing does not hide
    // the other.
    final (users, roster, activity) = await (
      _attempt(widget.backend.fieldUsers()),
      _attempt(widget.backend.roster()),
      _attempt(widget.backend.fieldActivity()),
    ).wait;
    if (!mounted) return;
    setState(() {
      if (users.$1 != null) _users = users.$1;
      _usersError = users.$2;
      if (roster.$1 != null) _roster = roster.$1;
      _rosterError = roster.$2;
      if (activity.$1 != null) _activity = activity.$1!;
    });
  }

  static Future<(T?, Object?)> _attempt<T>(Future<T> f) async {
    try {
      return (await f, null);
    } catch (e) {
      return (null, e);
    }
  }

  Future<void> _run(String key, Future<void> Function() f, String done, {bool tell = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy.add(key));
    try {
      await f();
      messenger.showSnackBar(SnackBar(content: Text(done)));
      await _load();
      if (tell) widget.onChanged?.call();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(approvalsErrorText(e))));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  /// By the row's id: a name-only sign-in has no email.
  void _decide(FieldUser u, bool approve) => _run(
        'u:${u.id}',
        () => widget.backend.decideFieldUser(u.id, approve: approve),
        fieldUserDecidedText(u, approve: approve),
        tell: true,
      );

  Future<void> _addName() async {
    final name = _newName.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.isEmpty) return;
    await _run('add', () => widget.backend.addToRoster(name), 'Added $name to the attendance list.');
    if (mounted) _newName.clear();
  }

  @override
  Widget build(BuildContext context) {
    final c = ApColors.of(context);
    final users = _users ?? const <FieldUser>[];
    final asking = [for (final u in users) if (u.status == 'requested') u];
    final approved = [for (final u in users) if (u.status == 'approved') u];
    final blocked = [for (final u in users) if (u.status == 'blocked') u];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const Key('technicians-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 60),
        children: [
          _centre(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: c.teal.withAlpha(16), borderRadius: BorderRadius.circular(12)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.phone_android, size: 20, color: c.teal),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                      'Technicians sign in to the TrackLog Field app with just their name. '
                      'A phone can send entries only after you approve it here.',
                      style: TextStyle(color: c.text, fontSize: 13, height: 1.35)),
                ),
              ]),
            ),
            const SizedBox(height: 12),
            if (_usersError != null)
              apNotice(approvalsErrorText(_usersError!), c.red, Icons.error_outline)
            else if (_users == null)
              Center(child: CircularProgressIndicator(color: c.teal))
            else ...[
              Wrap(spacing: 8, runSpacing: 8, children: [
                apChip('${approved.length} can send', c.green),
                apChip('${asking.length} asking', asking.isEmpty ? c.muted : c.amber),
                if (blocked.isNotEmpty) apChip('${blocked.length} blocked', c.red),
              ]),
              const SizedBox(height: 12),
              if (asking.isNotEmpty)
                _section(c, 'ASKING FOR ACCESS (${asking.length})', [
                  for (final u in asking)
                    _userRow(c, u, [
                      apButton(c, 'Block', c.red, () => _decide(u, false), Key('block-${u.id}'),
                          busy: _busy.contains('u:${u.id}')),
                      apButton(c, 'Approve', c.teal, () => _decide(u, true), Key('approve-${u.id}'),
                          filled: true, busy: _busy.contains('u:${u.id}')),
                    ]),
                ]),
              _section(c, 'CAN SEND ENTRIES (${approved.length})', [
                if (approved.isEmpty) _empty(c, 'No technicians yet. Approve a phone to add one.'),
                for (final u in approved)
                  _userRow(c, u, [
                    _quietButton(c, 'Block', Icons.block, c.red, () => _decide(u, false), Key('block-${u.id}'),
                        busy: _busy.contains('u:${u.id}')),
                  ]),
              ]),
              if (blocked.isNotEmpty)
                _section(c, 'BLOCKED (${blocked.length})', [
                  for (final u in blocked)
                    _userRow(c, u, [
                      _quietButton(c, 'Let back in', Icons.undo, c.teal, () => _decide(u, true),
                          Key('unblock-${u.id}'),
                          busy: _busy.contains('u:${u.id}')),
                    ]),
                ]),
            ],
            const SizedBox(height: 4),
            _section(c, 'NAMES ON THE ATTENDANCE LIST', [
              Text('The field app shows these names to tick. A new name typed on the phone joins the list '
                  'when you approve that entry.',
                  style: TextStyle(color: c.muted, fontSize: 12, height: 1.35)),
              const SizedBox(height: 10),
              if (_rosterError != null)
                apNotice(approvalsErrorText(_rosterError!), c.red, Icons.error_outline)
              else if (_roster == null)
                Center(child: CircularProgressIndicator(color: c.teal))
              else if (_roster!.isEmpty)
                _empty(c, 'No names yet.')
              else
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final n in _roster!)
                    InputChip(
                      key: Key('roster-$n'),
                      avatar: apAvatar(n, c.teal, size: 24),
                      label: Text(n, style: TextStyle(color: c.text)),
                      backgroundColor: c.bg,
                      side: BorderSide(color: c.line),
                      deleteIcon: Icon(Icons.visibility_off_outlined, size: 18, color: c.muted),
                      deleteButtonTooltipMessage: 'Hide $n',
                      onDeleted: _busy.contains('r:$n')
                          ? null
                          : () => _run('r:$n', () => widget.backend.hideFromRoster(n),
                              'Hid $n. Approved days keep the name.'),
                    ),
                ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextField(
                    key: const Key('roster-new'),
                    controller: _newName,
                    style: TextStyle(color: c.text),
                    textCapitalization: TextCapitalization.words,
                    decoration: apInput(c, 'Add a name'),
                    onSubmitted: (_) => _addName(),
                  ),
                ),
                const SizedBox(width: 10),
                apButton(c, 'Add', c.teal, _addName, const Key('roster-add'),
                    filled: true, busy: _busy.contains('add')),
              ]),
            ]),
          ])),
        ],
      ),
    );
  }

  Widget _centre(Widget child) => Center(
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1000), child: child),
      );

  Widget _section(ApColors c, String title, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
        decoration: apCard(c),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          apLabel(c, title),
          const SizedBox(height: 10),
          ...children,
        ]),
      );

  Widget _empty(ApColors c, String t) =>
      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t, style: TextStyle(color: c.muted, fontSize: 13)));

  /// A small text button (Block, Let back in), so the one on every row does
  /// not shout.
  Widget _quietButton(ApColors c, String label, IconData icon, Color colour, VoidCallback onTap, Key key,
          {bool busy = false}) =>
      TextButton.icon(
        key: key,
        onPressed: busy ? null : onTap,
        style: TextButton.styleFrom(foregroundColor: colour, minimumSize: const Size(48, 40)),
        icon: busy
            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(icon, size: 18),
        label: Text(label),
      );

  /// Name and status, then phone if given, "asked on 8 Dec 2026, 15:41", and
  /// the email only for an older email account (a name-only sign-in has
  /// none). Then who decided and when, and what has been sent since. The
  /// buttons are always at the right, under the facts.
  Widget _userRow(ApColors c, FieldUser u, List<Widget> buttons) {
    final decision = fieldUserDecision(u);
    final asking = u.status == 'requested';
    final blocked = u.status == 'blocked';
    final colour = asking ? c.amber : (blocked ? c.red : c.green);
    final sent = u.userId == null ? null : fieldActivityText(_activity[u.userId]);
    final facts = fieldUserFacts(u);
    return Container(
      key: Key('user-${u.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 12, 8, 4),
      decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          apAvatar(fieldUserName(u), colour),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(fieldUserName(u), style: TextStyle(color: c.text, fontSize: 16, fontWeight: FontWeight.w800)),
              if (facts.isNotEmpty) apInfoLine(c, Icons.schedule, facts),
              if (asking)
                apInfoLine(c, Icons.outbox_outlined,
                    'Asks to send attendance, NATRAX services and items from TrackLog Field.',
                    strong: true),
              if (decision.isNotEmpty)
                apInfoLine(c, blocked ? Icons.block : Icons.verified_outlined, decision,
                    key: Key('user-decision-${u.id}'), colour: blocked ? c.red : c.green),
              if (!asking && sent != null)
                apInfoLine(c, Icons.send_outlined, sent, key: Key('user-sent-${u.id}'), strong: true),
            ]),
          ),
        ]),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Wrap(spacing: 8, runSpacing: 8, children: buttons),
          ),
        ),
      ]),
    );
  }
}
