import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/field_submission_service.dart' show FieldUser;
import 'approvals_backend.dart';
import 'approvals_style.dart';

/// Who may use the TrackLog Field app, and the names it offers for
/// attendance.
class ApprovalsTechnicians extends StatefulWidget {
  final ApprovalsBackend backend;
  const ApprovalsTechnicians({super.key, required this.backend});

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

  Future<void> _run(String key, Future<void> Function() f, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy.add(key));
    try {
      await f();
      messenger.showSnackBar(SnackBar(content: Text(done)));
      await _load();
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
        approve
            ? '${_who(u)} can now send entries from the field app.'
            : '${_who(u)} is blocked from the field app.',
      );

  Future<void> _addName() async {
    final name = _newName.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.isEmpty) return;
    await _run('add', () => widget.backend.addToRoster(name), 'Added $name to the attendance list.');
    if (mounted) _newName.clear();
  }

  static String _who(FieldUser u) =>
      u.displayName.trim().isNotEmpty ? u.displayName.trim() : (u.email ?? 'No name given');

  @override
  Widget build(BuildContext context) {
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
            const Text(
                'Technicians sign in to the TrackLog Field app with just their name. '
                'Each phone asks here, and can send entries only once you approve it.',
                style: TextStyle(color: kApMuted, fontSize: 13)),
            const SizedBox(height: 14),
            if (_usersError != null)
              apNotice(approvalsErrorText(_usersError!), kApRed, Icons.error_outline)
            else if (_users == null)
              const Center(child: CircularProgressIndicator(color: kApTeal))
            else ...[
              _section('ASKING FOR ACCESS (${asking.length})', [
                if (asking.isEmpty) _empty('Nobody is waiting.'),
                for (final u in asking)
                  _userRow(u, [
                    _btn('Approve', kApTeal, () => _decide(u, true), Key('approve-${u.id}'),
                        filled: true, busy: _busy.contains('u:${u.id}')),
                    _btn('Block', kApRed, () => _decide(u, false), Key('block-${u.id}'),
                        busy: _busy.contains('u:${u.id}')),
                  ]),
              ]),
              _section('CAN SEND ENTRIES (${approved.length})', [
                if (approved.isEmpty) _empty('No technicians yet.'),
                for (final u in approved)
                  _userRow(u, [
                    _btn('Block', kApRed, () => _decide(u, false), Key('block-${u.id}'),
                        busy: _busy.contains('u:${u.id}')),
                  ]),
              ]),
              if (blocked.isNotEmpty)
                _section('BLOCKED (${blocked.length})', [
                  for (final u in blocked)
                    _userRow(u, [
                      _btn('Let back in', kApTeal, () => _decide(u, true), Key('unblock-${u.id}'),
                          busy: _busy.contains('u:${u.id}')),
                    ]),
                ]),
            ],
            const SizedBox(height: 8),
            _section('NAMES ON THE ATTENDANCE LIST', [
              const Text(
                  'The field app shows these names to tick. A new name typed on the phone joins the list when you approve that entry.',
                  style: TextStyle(color: kApMuted, fontSize: 12)),
              const SizedBox(height: 10),
              if (_rosterError != null)
                apNotice(approvalsErrorText(_rosterError!), kApRed, Icons.error_outline)
              else if (_roster == null)
                const Center(child: CircularProgressIndicator(color: kApTeal))
              else if (_roster!.isEmpty)
                _empty('No names yet.')
              else
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final n in _roster!)
                    InputChip(
                      key: Key('roster-$n'),
                      label: Text(n, style: const TextStyle(color: kApText)),
                      backgroundColor: kApBg,
                      side: const BorderSide(color: kApLine),
                      deleteIcon: const Icon(Icons.visibility_off_outlined, size: 18, color: kApMuted),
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
                    style: const TextStyle(color: kApText),
                    textCapitalization: TextCapitalization.words,
                    decoration: apInput('Add a name'),
                    onSubmitted: (_) => _addName(),
                  ),
                ),
                const SizedBox(width: 10),
                _btn('Add', kApTeal, _addName, const Key('roster-add'),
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

  Widget _section(String title, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: apCard(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          apLabel(title),
          const SizedBox(height: 10),
          ...children,
        ]),
      );

  Widget _empty(String t) => Text(t, style: const TextStyle(color: kApMuted, fontSize: 13));

  /// Name, then phone if given, "asked on 8 Dec 2026", and the email only for
  /// an older email account (a name-only sign-in has none).
  Widget _userRow(FieldUser u, List<Widget> buttons) {
    final when = u.requestedAt == null ? null : DateFormat('d MMM yyyy').format(u.requestedAt!.toLocal());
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
              Text(_who(u), style: const TextStyle(color: kApText, fontSize: 15, fontWeight: FontWeight.w700)),
              Text(
                [
                  if ((u.phone ?? '').trim().isNotEmpty) u.phone!.trim(),
                  if (when != null) 'asked on $when',
                  if ((u.email ?? '').trim().isNotEmpty) u.email!.trim(),
                ].join(' · '),
                style: const TextStyle(color: kApMuted, fontSize: 12),
              ),
            ]),
          ),
          Wrap(spacing: 8, runSpacing: 8, children: buttons),
        ],
      ),
    );
  }

  Widget _btn(String label, Color c, VoidCallback onTap, Key key, {bool filled = false, bool busy = false}) {
    final child = busy
        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
        : Text(label);
    return filled
        ? FilledButton(
            key: key,
            onPressed: busy ? null : onTap,
            style: FilledButton.styleFrom(
                backgroundColor: c, foregroundColor: Colors.black, minimumSize: const Size(48, 44)),
            child: child,
          )
        : OutlinedButton(
            key: key,
            onPressed: busy ? null : onTap,
            style: OutlinedButton.styleFrom(
                foregroundColor: c, side: BorderSide(color: c), minimumSize: const Size(48, 44)),
            child: child,
          );
  }
}
