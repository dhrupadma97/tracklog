import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/field_submission_service.dart' show FieldUser;
import 'approvals_backend.dart';
import 'approvals_style.dart';

/// The name to show for a request: the name typed on the phone, else the
/// email of an older account.
String fieldUserName(FieldUser u) =>
    u.displayName.trim().isNotEmpty ? u.displayName.trim() : (u.email ?? 'No name given');

/// "98765 43210 · asked on 8 Dec 2026", plus the email only for an older
/// email account (a name-only sign-in has none).
String fieldUserFacts(FieldUser u) {
  final when = u.requestedAt == null ? null : DateFormat('d MMM yyyy').format(u.requestedAt!.toLocal());
  return [
    if ((u.phone ?? '').trim().isNotEmpty) u.phone!.trim(),
    if (when != null) 'asked on $when',
    if ((u.email ?? '').trim().isNotEmpty) u.email!.trim(),
  ].join(' · ');
}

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
    return Container(
      decoration: apCard(c),
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.phone_android, color: c.teal, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(fieldUserName(u),
                  style: TextStyle(color: c.text, fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text('Wants to send entries from the TrackLog Field app.',
                  style: TextStyle(color: c.text, fontSize: 13)),
              if (facts.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(facts, key: Key('ask-facts-${u.id}'), style: TextStyle(color: c.muted, fontSize: 12)),
              ],
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.end, children: [
          apButton(c, 'Block', c.red, () => _decide(false), Key('ask-block-${u.id}'), busy: _busy),
          apButton(c, 'Approve', c.teal, () => _decide(true), Key('ask-approve-${u.id}'),
              filled: true, busy: _busy),
        ]),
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
    final (users, roster) =
        await (_attempt(widget.backend.fieldUsers()), _attempt(widget.backend.roster())).wait;
    if (!mounted) return;
    setState(() {
      if (users.$1 != null) _users = users.$1;
      _usersError = users.$2;
      if (roster.$1 != null) _roster = roster.$1;
      _rosterError = roster.$2;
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
            Text(
                'Technicians sign in to the TrackLog Field app with just their name. '
                'Each phone asks here, and can send entries only once you approve it.',
                style: TextStyle(color: c.muted, fontSize: 13)),
            const SizedBox(height: 14),
            if (_usersError != null)
              apNotice(approvalsErrorText(_usersError!), c.red, Icons.error_outline)
            else if (_users == null)
              Center(child: CircularProgressIndicator(color: c.teal))
            else ...[
              _section(c, 'ASKING FOR ACCESS (${asking.length})', [
                if (asking.isEmpty) _empty(c, 'Nobody is waiting.'),
                for (final u in asking)
                  _userRow(c, u, [
                    apButton(c, 'Approve', c.teal, () => _decide(u, true), Key('approve-${u.id}'),
                        filled: true, busy: _busy.contains('u:${u.id}')),
                    apButton(c, 'Block', c.red, () => _decide(u, false), Key('block-${u.id}'),
                        busy: _busy.contains('u:${u.id}')),
                  ]),
              ]),
              _section(c, 'CAN SEND ENTRIES (${approved.length})', [
                if (approved.isEmpty) _empty(c, 'No technicians yet.'),
                for (final u in approved)
                  _userRow(c, u, [
                    apButton(c, 'Block', c.red, () => _decide(u, false), Key('block-${u.id}'),
                        busy: _busy.contains('u:${u.id}')),
                  ]),
              ]),
              if (blocked.isNotEmpty)
                _section(c, 'BLOCKED (${blocked.length})', [
                  for (final u in blocked)
                    _userRow(c, u, [
                      apButton(c, 'Let back in', c.teal, () => _decide(u, true), Key('unblock-${u.id}'),
                          busy: _busy.contains('u:${u.id}')),
                    ]),
                ]),
            ],
            const SizedBox(height: 8),
            _section(c, 'NAMES ON THE ATTENDANCE LIST', [
              Text(
                  'The field app shows these names to tick. A new name typed on the phone joins the list when you approve that entry.',
                  style: TextStyle(color: c.muted, fontSize: 12)),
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
        padding: const EdgeInsets.all(14),
        decoration: apCard(c),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          apLabel(c, title),
          const SizedBox(height: 10),
          ...children,
        ]),
      );

  Widget _empty(ApColors c, String t) => Text(t, style: TextStyle(color: c.muted, fontSize: 13));

  /// Name, then phone if given, "asked on 8 Dec 2026", and the email only for
  /// an older email account (a name-only sign-in has none).
  Widget _userRow(ApColors c, FieldUser u, List<Widget> buttons) {
    return Padding(
      key: Key('user-${u.id}'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 200, maxWidth: 520),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(fieldUserName(u), style: TextStyle(color: c.text, fontSize: 15, fontWeight: FontWeight.w700)),
              Text(fieldUserFacts(u), style: TextStyle(color: c.muted, fontSize: 12)),
            ]),
          ),
          Wrap(spacing: 8, runSpacing: 8, children: buttons),
        ],
      ),
    );
  }
}
