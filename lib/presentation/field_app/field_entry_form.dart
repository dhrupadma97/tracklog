import 'package:flutter/material.dart';

import '../../services/field_submission.dart';
import '../../services/field_submission_service.dart' show FieldRefusedException, FieldSubmissionService;
import '../../services/natrax_service_catalog.dart';
import '../../services/project_catalog.dart' show ProgrammeStatus;
import 'field_backend.dart';
import 'field_draft.dart';
import 'field_scope.dart';
import 'field_strings.dart';
import 'field_widgets.dart';

/// How far back the date bar goes: the same window as My entries.
const int kFieldDaysBack = 60;

/// One day's entry on one scrolling screen: date and programme, who came,
/// what was used, a note, and Send for approval. Quantities only.
///
/// The form is keyed by the day. Opening a day that already has an entry
/// waiting for approval opens that entry, so sending again corrects it
/// (same id and client id) instead of making a second one.
class FieldEntryForm extends StatefulWidget {
  final bool loaded;
  final List<String> roster;
  final bool rosterFailed;
  final List<FieldProgramme> programmes;
  final String? lastProgramme;

  /// This account's entries, phone copies included, newest first.
  final List<FieldSubmission> entries;
  final Future<void> Function() onRefresh;

  /// Called after a send, to read the entries again.
  final Future<void> Function() onSent;

  const FieldEntryForm({
    super.key,
    required this.loaded,
    required this.roster,
    required this.rosterFailed,
    required this.programmes,
    required this.lastProgramme,
    required this.entries,
    required this.onRefresh,
    required this.onSent,
  });

  @override
  State<FieldEntryForm> createState() => FieldEntryFormState();
}

class FieldEntryFormState extends State<FieldEntryForm> {
  late FieldDraft _d;
  late String _baseline;
  final Set<String> _open = {};
  bool _allProgrammes = false;
  bool _sending = false;
  bool _tried = false;

  /// This draft reached the database in this session, but its row id has
  /// not been read back yet.
  bool _sentWithoutId = false;
  bool _started = false;
  final _scroll = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _d = FieldDraft(date: context.fieldNow, programme: _defaultProgramme());
    _baseline = _d.signature;
    _loadDay(_d.date);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool get _dirty => _d.signature != _baseline;
  bool get _editing => _d.id != null || _d.clientId != null;

  String? _defaultProgramme() {
    final names = [for (final p in widget.programmes) p.name];
    final last = widget.lastProgramme;
    if (last != null && (names.contains(last) || names.isEmpty)) return last;
    return names.isEmpty ? null : names.first;
  }

  List<FieldSubmission> _waitingOn(DateTime day) {
    final key = dateKeyOf(day);
    return [
      for (final e in widget.entries)
        if (e.status == FieldStatus.pending && e.dateKey == key) e
    ];
  }

  /// Opens [day]: its waiting entry if it has one (this programme's first),
  /// otherwise a blank form on the same programme.
  void _loadDay(DateTime day) {
    final waiting = _waitingOn(day);
    final programme = _d.programme ?? _defaultProgramme();
    FieldSubmission? match;
    for (final e in waiting) {
      if (e.projectName == programme) match = e;
    }
    match ??= waiting.isEmpty ? null : waiting.first;
    _d = match != null ? FieldDraft.fromSubmission(match) : FieldDraft(date: day, programme: programme);
    _baseline = _d.signature;
    _sentWithoutId = false;
    _tried = false;
    _open
      ..clear()
      ..addAll(_filledTiles());
  }

  /// Called by My entries → "Correct it".
  void open(FieldSubmission sub) {
    setState(() {
      _d = FieldDraft.fromSubmission(sub);
      _baseline = _d.signature;
      _sentWithoutId = false;
      _tried = false;
      _open
        ..clear()
        ..addAll(_filledTiles());
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void didUpdateWidget(FieldEntryForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The programme list arrived after the form was made.
    if (_d.programme == null) {
      final p = _defaultProgramme();
      if (p != null) {
        final clean = !_dirty;
        _d.programme = p;
        if (clean) _baseline = _d.signature;
      }
    }
    // A sent entry's row id, once the database has it.
    if (_d.id == null && _d.clientId != null) {
      for (final e in widget.entries) {
        if (e.clientId == _d.clientId && e.id != null) {
          _d.id = e.id;
          _sentWithoutId = false;
        }
      }
    }
    // The entry being corrected was approved, turned down or withdrawn in
    // the meantime. Sending it again would change nothing (only a waiting
    // entry can be corrected), so it becomes a new entry instead.
    if (_editing) {
      for (final e in widget.entries) {
        if (e.clientId == _d.clientId && e.status != FieldStatus.pending) {
          if (_dirty) {
            _d
              ..id = null
              ..clientId = null;
            _sentWithoutId = false;
          } else {
            _loadDay(_d.date);
          }
          break;
        }
      }
    }
    // The entries arrived after the form was made: open the day's waiting one.
    if (!_editing && !_dirty && _waitingKey(oldWidget.entries) != _waitingKey(widget.entries)) {
      _loadDay(_d.date);
    }
  }

  /// Which entries wait on the form's day, to tell whether a reload changed it.
  String _waitingKey(List<FieldSubmission> entries) {
    final key = dateKeyOf(_d.date);
    return [
      for (final e in entries)
        if (e.status == FieldStatus.pending && e.dateKey == key) '${e.clientId}/${e.id}'
    ].join(',');
  }

  Set<String> _filledTiles() => {
        if (_d.bisleri > 0) 'bisleri',
        if (_d.evKwh > 0) 'ev',
        if (_d.moicars || _d.natraxDeadWeight) 'deadweight',
        if (_d.rims > 0) 'rims',
        if (_d.workshop) 'workshop',
        if (_d.more.values.any((m) => m.on || m.count > 0)) 'more',
        if (_d.other.isNotEmpty) 'other',
      };

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final s = context.fs;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.leaveTitle),
        content: Text(s.leaveBody, style: const TextStyle(fontSize: 17)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(s.stay)),
          FilledButton(
              key: const Key('leave-ok'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(s.leave)),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _goTo(DateTime day) async {
    if (!await _confirmLeave()) return;
    setState(() => _loadDay(day));
  }

  Future<void> _pickProgramme(String name) async {
    if (name == _d.programme) return;
    final backend = context.fieldBackend;
    if (_editing) {
      // The open entry belongs to another programme. Picking this one opens
      // this programme's own entry, or a blank one; it never moves the open
      // entry across, which would leave the first programme's day unrecorded.
      if (!await _confirmLeave() || !mounted) return;
      FieldSubmission? match;
      for (final e in _waitingOn(_d.date)) {
        if (e.projectName == name) match = e;
      }
      if (match != null) {
        open(match);
      } else {
        setState(() {
          _d = FieldDraft(date: _d.date, programme: name);
          _baseline = _d.signature;
          _sentWithoutId = false;
          _tried = false;
          _open.clear();
        });
      }
    } else {
      setState(() {
        _d.programme = name;
        // A waiting entry for this day and programme is corrected, not doubled.
        for (final e in _waitingOn(_d.date)) {
          if (e.projectName == name) {
            _d
              ..id = e.id
              ..clientId = e.clientId;
          }
        }
      });
    }
    backend.rememberProgramme(name).ignore();
  }

  Future<void> _pickTime(PersonTimes t, bool isIn) async {
    final s = context.fs;
    final cur = isIn ? t.timeIn : t.timeOut;
    final m = minutesOf(cur);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
      helpText: s.pickTime,
      cancelText: s.cancel,
      confirmText: s.ok,
      hourLabelText: s.hour,
      minuteLabelText: s.minute,
    );
    if (picked == null) return;
    setState(() {
      final v = hhmm(picked.hour, picked.minute);
      if (isIn) {
        t.timeIn = v;
      } else {
        t.timeOut = v;
      }
    });
  }

  Future<void> _addName() async {
    final s = context.fs;
    final name = await showTextPrompt(context,
        title: s.addNameTitle, label: s.personName, okText: s.add);
    if (!mounted) return;
    final clean = (name ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) return;
    setState(() {
      // A name already on the list is ticked, not added twice.
      final known = [...widget.roster, ..._d.addedNames, ..._d.people.keys];
      final same = known.where((n) => n.trim().toLowerCase() == clean.toLowerCase());
      final use = same.isEmpty ? clean : same.first;
      if (same.isEmpty) _d.addedNames.add(use);
      _d.tick(use, true);
    });
  }

  String _issueText(FieldStrings s, DraftIssue i) => switch (i.problem) {
        DraftProblem.nothing => s.nothingToSend,
        DraftProblem.noProgramme => s.pickProgramme,
        DraftProblem.outBeforeIn => s.outBeforeIn(i.subject ?? ''),
        DraftProblem.deadWeightTons => s.dwNeedsTons,
        DraftProblem.hireDays => s.daysWrong(_serviceLabel(s, i.subject)),
        DraftProblem.otherName => s.otherNeedsName,
      };

  String _serviceLabel(FieldStrings s, String? code) {
    if (code == kNatraxDeadWeightCode) return s.natraxDw;
    final svc = code == null ? null : natraxServiceByCode(code);
    return svc == null ? '' : s.serviceName(svc);
  }

  Future<void> _send() async {
    final s = context.fs;
    final backend = context.fieldBackend;
    setState(() => _tried = true);
    if (_d.issues().isNotEmpty) return;
    if (_sentWithoutId && _d.id == null) {
      // Sent already, but its row has not been read back. Sending blind
      // would be refused as a duplicate and the change lost.
      await widget.onSent();
      if (!mounted) return;
      if (_d.id == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.earlierNotLoaded)));
        return;
      }
    }
    setState(() => _sending = true);
    final clientId = _d.clientId ?? FieldSubmissionService.newClientId();
    _d.clientId = clientId;
    final email = backend.email ?? '';
    final who = backend.accountName ?? (email.contains('@') ? email.split('@').first : null);
    final sub = _d.toSubmission(clientId: clientId, submittedName: who);
    if (sub.projectName != null) backend.rememberProgramme(sub.projectName!).ignore();
    bool online;
    try {
      online = await backend.send(sub);
    } on FieldRefusedException catch (e) {
      // Turned down for good: not "saved on the phone", which promises it
      // will go later. Today shows the reason until it is removed.
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(fieldErrorText(context.fs, e))));
      await widget.onRefresh();
      return;
    } catch (_) {
      online = false; // It is on the phone; it goes when the signal does.
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _baseline = _d.signature;
      _tried = false;
      if (online && _d.id == null) _sentWithoutId = true;
    });
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final s = ctx.fs;
        return AlertDialog(
          key: Key(online ? 'sent-dialog' : 'saved-dialog'),
          icon: Icon(online ? Icons.check_circle : Icons.cloud_upload_outlined,
              size: 56, color: online ? FieldColors.green : FieldColors.amber),
          title: Text(online ? s.sentTitle : s.savedTitle, textAlign: TextAlign.center),
          content: Text(online ? s.sentBody : s.savedBody,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 18)),
          actions: [
            FilledButton(
              key: const Key('sent-ok'),
              onPressed: () => Navigator.of(ctx).pop(),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              child: Text(s.ok),
            ),
          ],
        );
      },
    );
    await widget.onSent();
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    final now = context.fieldNow;
    final today = dayOf(now);
    final first = DateTime(today.year, today.month, today.day - kFieldDaysBack);
    final issues = _tried ? _d.issues() : const <DraftIssue>[];
    final approvedThatDay = widget.entries
        .any((e) => e.status == FieldStatus.approved && e.dateKey == dateKeyOf(_d.date));

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView(
        key: const Key('entry-list'),
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 40),
        children: [
          if (_editing)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Notice(
                  key: const Key('editing-banner'),
                  icon: Icons.edit_note,
                  text: s.editingBanner,
                  fg: FieldColors.tealDark,
                  bg: FieldColors.tealSoft),
            )
          else if (approvedThatDay)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Notice(
                  key: const Key('approved-banner'),
                  icon: Icons.verified_outlined,
                  text: s.approvedBanner,
                  fg: FieldColors.green,
                  bg: FieldColors.greenSoft),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: Column(children: [
                Text(s.dayLabel(_d.date, now),
                    key: const Key('day-title'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                DateStepper(
                  keyPrefix: 'day',
                  value: _d.date,
                  first: first,
                  last: today,
                  onChanged: _goTo,
                ),
              ]),
            ),
          ),
          SectionTitle(s.programme),
          _programmeChips(s),
          SectionTitle(s.attendance),
          _attendance(s),
          SectionTitle(s.usedToday),
          ..._tiles(s, first, today),
          SectionTitle(s.note),
          TextFormField(
            key: ObjectKey(_d),
            initialValue: _d.note,
            minLines: 2,
            maxLines: 4,
            style: const TextStyle(fontSize: 18),
            decoration: InputDecoration(hintText: s.noteHint),
            onChanged: (v) => setState(() => _d.note = v),
          ),
          const SizedBox(height: 18),
          for (final i in issues)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Notice(
                  icon: Icons.error_outline,
                  text: _issueText(s, i),
                  fg: FieldColors.red,
                  bg: FieldColors.redSoft),
            ),
          FilledButton.icon(
            key: const Key('send-button'),
            onPressed: _sending ? null : _send,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(66),
              textStyle: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
            ),
            icon: _sending
                ? const SizedBox(
                    width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
                : const Icon(Icons.send, size: 28),
            label: Text(_sending ? s.sending : (_editing ? s.sendChanges : s.send),
                textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }

  Widget _programmeChips(FieldStrings s) {
    final all = widget.programmes;
    final main = [for (final p in all) if (p.status != ProgrammeStatus.upcoming) p];
    final shown = _allProgrammes || main.isEmpty ? all : main;
    final names = [for (final p in shown) p.name];
    // The entry's own programme always shows, even when it is not offered.
    final current = _d.programme;
    if (current != null && !names.contains(current)) names.add(current);
    final hidden = all.length > shown.length;
    return Wrap(spacing: 10, runSpacing: 10, children: [
      for (final n in names) _bigChoice(n, n == current, () => _pickProgramme(n)),
      if (hidden && !_allProgrammes)
        _bigChoice('${s.moreProgrammes} …', false, () => setState(() => _allProgrammes = true),
            key: const Key('programme-more')),
    ]);
  }

  Widget _bigChoice(String label, bool on, VoidCallback onTap, {Key? key}) {
    return Material(
      color: on ? FieldColors.teal : FieldColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: on ? FieldColors.teal : FieldColors.line, width: 2),
      ),
      child: InkWell(
        key: key ?? Key('programme-$label'),
        borderRadius: BorderRadius.circular(28),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (on) ...[const Icon(Icons.check, color: FieldColors.onTeal, size: 22), const SizedBox(width: 6)],
            Flexible(
              child: Text(label,
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: on ? FieldColors.onTeal : FieldColors.ink)),
            ),
          ]),
        ),
      ),
    );
  }

  // ── Attendance ─────────────────────────────────────────────────────────

  List<String> get _names {
    final out = <String>[];
    bool has(String n) => out.any((o) => o.trim().toLowerCase() == n.trim().toLowerCase());
    for (final n in [...widget.roster, ..._d.people.keys, ..._d.addedNames]) {
      if (!has(n)) out.add(n);
    }
    return out;
  }

  Widget _attendance(FieldStrings s) {
    final names = _names;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        key: const Key('head-count'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        // A glass card with a cyan edge, as the web shows a headline figure.
        decoration: BoxDecoration(
          color: FieldColors.tealSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: FieldColors.tealDark, width: 1.5),
        ),
        child: Row(children: [
          const Icon(Icons.groups, color: FieldColors.tealDark, size: 34),
          const SizedBox(width: 12),
          Expanded(
            child: Text(s.headCount(_d.headCount),
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: FieldColors.ink)),
          ),
        ]),
      ),
      const SizedBox(height: 8),
      Text(s.attendanceHint, style: const TextStyle(fontSize: 17, color: FieldColors.inkSoft)),
      const SizedBox(height: 8),
      if (widget.rosterFailed && widget.roster.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Notice(
              icon: Icons.cloud_off,
              text: s.rosterOffline,
              fg: FieldColors.amber,
              bg: FieldColors.amberSoft),
        )
      else if (names.isEmpty && widget.loaded)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(s.noRoster, style: const TextStyle(fontSize: 17)),
        ),
      for (final n in names)
        Padding(padding: const EdgeInsets.only(bottom: 10), child: _personCard(s, n)),
      OutlinedButton.icon(
        key: const Key('add-name'),
        onPressed: _addName,
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        icon: const Icon(Icons.person_add_alt_1, size: 26),
        label: Text(s.addName),
      ),
    ]);
  }

  Widget _personCard(FieldStrings s, String name) {
    final t = _d.timesOf(name);
    final on = t != null;
    final bad = on && minutesOf(t.timeOut) <= minutesOf(t.timeIn);
    return Card(
      color: on ? FieldColors.tealSoft : FieldColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: on ? FieldColors.tealDark : FieldColors.border, width: on ? 2.5 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          checked: on,
          child: InkWell(
            key: Key('person-$name'),
            onTap: () => setState(() => _d.tick(name, !on)),
            child: Container(
              constraints: const BoxConstraints(minHeight: 68),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                Icon(on ? Icons.check_box : Icons.check_box_outline_blank,
                    size: 38, color: on ? FieldColors.tealDark : FieldColors.line),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(name,
                      style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ),
        ),
        if (on) ...[
          _timeRow(s, s.timeIn, t.timeIn, () => _pickTime(t, true), Key('time-in-$name')),
          _timeRow(s, s.timeOut, t.timeOut, () => _pickTime(t, false), Key('time-out-$name')),
          if (bad)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: Text(s.outBeforeIn(name),
                  style: const TextStyle(
                      fontSize: 16, color: FieldColors.red, fontWeight: FontWeight.w700)),
            ),
        ],
      ]),
    );
  }

  Widget _timeRow(FieldStrings s, String label, String value, VoidCallback onTap, Key key) {
    return InkWell(
      key: key,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.fromLTRB(62, 6, 12, 6),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: FieldColors.border)),
        ),
        child: Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 17, color: FieldColors.inkSoft))),
          Text(s.time(value),
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: FieldColors.tealDark)),
          const SizedBox(width: 6),
          const Icon(Icons.access_time, size: 24, color: FieldColors.tealDark),
        ]),
      ),
    );
  }

  // ── What was used ──────────────────────────────────────────────────────

  Widget _tile(String key, IconData icon, String title, String? summary, Widget child) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: UsedTile(
        tileKey: key,
        icon: icon,
        title: title,
        summary: summary,
        open: _open.contains(key),
        onToggle: () => setState(() => _open.contains(key) ? _open.remove(key) : _open.add(key)),
        child: child,
      ),
    );
  }

  List<Widget> _tiles(FieldStrings s, DateTime first, DateTime today) {
    final d = _d;
    final dwParts = [
      if (d.moicars) 'MOICARS',
      if (d.natraxDeadWeight)
        'NATRAX ${s.tonsValue(qtyText(d.dwTons))} · ${s.days(d.dwTo.difference(d.dwFrom).inDays + 1)}',
    ];
    final moreUsed = [
      for (final svc in moreNatraxServices)
        if (d.more[svc.code] != null && (d.more[svc.code]!.on || d.more[svc.code]!.count > 0))
          s.serviceName(svc),
    ];
    final others = [
      for (final o in d.other)
        if (o.name.trim().isNotEmpty) '${o.name.trim()} × ${o.count}',
    ];
    return [
      _tile('bisleri', Icons.water_drop, s.bisleri, d.bisleri > 0 ? s.jars(d.bisleri) : null,
          QtyStepper(
            keyPrefix: 'bisleri',
            value: d.bisleri.toDouble(),
            max: 200,
            onChanged: (v) => setState(() => d.bisleri = v.round()),
          )),
      _tile('ev', Icons.ev_station, s.ev, d.evKwh > 0 ? s.kwh(qtyText(d.evKwh)) : null,
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(s.kwhHint, style: const TextStyle(fontSize: 16, color: FieldColors.inkSoft)),
            const SizedBox(height: 8),
            QtyStepper(
              keyPrefix: 'ev',
              value: d.evKwh,
              decimals: true,
              max: 5000,
              unit: 'kWh',
              onChanged: (v) => setState(() => d.evKwh = v),
            ),
          ])),
      _tile('deadweight', Icons.fitness_center, s.deadWeight,
          dwParts.isEmpty ? null : dwParts.join(' · '),
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FieldLabel(s.moicarsBlock),
            YesNo(
                keyPrefix: 'moicars',
                value: d.moicars,
                onChanged: (v) => setState(() => d.moicars = v)),
            const SizedBox(height: 6),
            FieldLabel(s.natraxDw),
            YesNo(
                keyPrefix: 'natraxdw',
                value: d.natraxDeadWeight,
                onChanged: (v) => setState(() => d.natraxDeadWeight = v)),
            if (d.natraxDeadWeight) ...[
              FieldLabel(s.tons),
              QtyStepper(
                keyPrefix: 'dw-tons',
                value: d.dwTons,
                step: 0.5,
                decimals: true,
                max: 100,
                onChanged: (v) => setState(() => d.dwTons = v),
              ),
              FieldLabel(s.firstDay),
              DateStepper(
                keyPrefix: 'dw-from',
                value: d.dwFrom,
                first: first,
                last: d.dwTo,
                onChanged: (v) => setState(() => d.dwFrom = v),
              ),
              FieldLabel(s.lastDay),
              DateStepper(
                keyPrefix: 'dw-to',
                value: d.dwTo,
                first: d.dwFrom,
                last: today,
                onChanged: (v) => setState(() => d.dwTo = v),
              ),
              FieldLabel(s.bags),
              QtyStepper(
                keyPrefix: 'dw-bags',
                value: d.dwBags.toDouble(),
                max: 2000,
                onChanged: (v) => setState(() => d.dwBags = v.round()),
              ),
            ],
          ])),
      _tile('rims', Icons.tire_repair, s.rims, d.rims > 0 ? s.rimsValue(d.rims) : null,
          QtyStepper(
            keyPrefix: 'rims',
            value: d.rims.toDouble(),
            max: 200,
            onChanged: (v) => setState(() => d.rims = v.round()),
          )),
      _tile('workshop', Icons.garage, s.workshop, d.workshop ? s.used : null,
          YesNo(
              keyPrefix: 'workshop',
              value: d.workshop,
              onChanged: (v) => setState(() => d.workshop = v))),
      _tile('more', Icons.miscellaneous_services, s.moreServices,
          moreUsed.isEmpty ? null : moreUsed.join(', '),
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final svc in moreNatraxServices) _moreRow(s, svc, first, today),
          ])),
      _tile('other', Icons.add_box_outlined, s.somethingElse,
          others.isEmpty ? null : others.join(', '),
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < d.other.length; i++) _otherRow(s, i),
            OutlinedButton(
              key: const Key('other-add'),
              onPressed: () => setState(() => d.other.add(OtherItem())),
              child: Text(s.addAnother),
            ),
          ])),
    ];
  }

  Widget _moreRow(FieldStrings s, NatraxService svc, DateTime first, DateTime today) {
    final m = _d.moreOf(svc.code);
    final perDay = svc.input == NatraxServiceInput.perDay;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: FieldColors.border)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.serviceName(svc), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Text(s.serviceSubtitle(svc),
                  style: const TextStyle(fontSize: 15, color: FieldColors.inkSoft)),
            ]),
          ),
          if (perDay)
            Switch(
              key: Key('svc-${svc.code}-on'),
              value: m.on,
              onChanged: (v) => setState(() {
                m.on = v;
                if (v && svc.code == kSandBagsCode && m.count <= 0) m.count = 1;
              }),
            ),
        ]),
        if (!perDay) ...[
          const SizedBox(height: 6),
          QtyStepper(
            keyPrefix: 'svc-${svc.code}',
            value: m.count,
            decimals: true,
            max: 10000,
            onChanged: (v) => setState(() => m.count = v),
          ),
        ],
        if (perDay && m.on) ...[
          if (svc.code == kSandBagsCode) ...[
            FieldLabel(s.bagsPerDay),
            QtyStepper(
              keyPrefix: 'svc-${svc.code}',
              value: m.count,
              max: 2000,
              onChanged: (v) => setState(() => m.count = v),
            ),
          ],
          FieldLabel(s.firstDay),
          DateStepper(
            keyPrefix: 'svc-${svc.code}-from',
            value: m.from,
            first: first,
            last: m.to,
            onChanged: (v) => setState(() => m.from = v),
          ),
          FieldLabel(s.lastDay),
          DateStepper(
            keyPrefix: 'svc-${svc.code}-to',
            value: m.to,
            first: m.from,
            last: today,
            onChanged: (v) => setState(() => m.to = v),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(s.days(m.to.difference(m.from).inDays + 1),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ),
        ],
      ]),
    );
  }

  Widget _otherRow(FieldStrings s, int i) {
    final o = _d.other[i];
    return Container(
      key: ObjectKey(o),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: FieldColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextFormField(
          key: Key('other-name-$i'),
          initialValue: o.name,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(fontSize: 18),
          decoration: InputDecoration(labelText: s.itemName),
          onChanged: (v) => setState(() => o.name = v),
        ),
        FieldLabel(s.howMany),
        QtyStepper(
          keyPrefix: 'other-$i',
          value: o.count.toDouble(),
          max: 1000,
          onChanged: (v) => setState(() => o.count = v.round()),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: Key('other-remove-$i'),
            onPressed: () => setState(() => _d.other.removeAt(i)),
            icon: const Icon(Icons.delete_outline),
            label: Text(s.remove),
          ),
        ),
      ]),
    );
  }
}
