import 'package:flutter/material.dart';

import '../../services/field_submission.dart';
import '../../services/field_submission_service.dart' show FieldRefusedException, FieldSubmissionService;
import 'field_backend.dart';
import 'field_draft.dart';
import 'field_scope.dart';
import 'field_strings.dart';
import 'field_week_plan.dart';
import 'field_widgets.dart';

/// The Week tab: a whole week's attendance on one screen (the owner, 9 Dec
/// 2026). Each day starts at head count 1 (the main technician), Sunday
/// excepted; a tap on a name adds a 2nd or 3rd person, and Send asks once
/// more whether any day had more people. One entry per day goes for
/// approval, exactly as the Today tab sends it. Times are the usual
/// 8:30–5:30; "Open day" opens a day on Today for anything else.
class FieldWeekForm extends StatefulWidget {
  final List<String> roster;
  final List<FieldProgramme> programmes;
  final String? lastProgramme;

  /// This account's entries, phone copies included, newest first.
  final List<FieldSubmission> entries;
  final Future<void> Function() onRefresh;

  /// Called after a send, to read the entries again.
  final Future<void> Function() onSent;

  /// "Open day": the day on the Today tab.
  final ValueChanged<DateTime> onOpenDay;

  const FieldWeekForm({
    super.key,
    required this.roster,
    required this.programmes,
    required this.lastProgramme,
    required this.entries,
    required this.onRefresh,
    required this.onSent,
    required this.onOpenDay,
  });

  @override
  State<FieldWeekForm> createState() => _FieldWeekFormState();
}

/// How far back the week bar goes: the same window as the Today tab.
const int kWeekDaysBack = 60;

class _FieldWeekFormState extends State<FieldWeekForm> {
  late DateTime _anyDay;
  String? _programme;
  late WeekPlan _plan;

  /// Names typed on this tab that are not on the roster.
  final List<String> _added = [];
  bool _sending = false;
  bool _started = false;

  DateTime get _today => dayOf(context.fieldNow);
  DateTime get _first => DateTime(_today.year, _today.month, _today.day - kWeekDaysBack);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _anyDay = _today;
    _programme = _defaultProgramme();
    _rebuild();
  }

  String? _defaultProgramme() {
    final names = [for (final p in widget.programmes) p.name];
    final last = widget.lastProgramme;
    if (last != null && (names.contains(last) || names.isEmpty)) return last;
    return names.isEmpty ? null : names.first;
  }

  void _rebuild() {
    _plan = WeekPlan.build(
      anyDay: _anyDay,
      programme: _programme,
      entries: widget.entries,
      today: _today,
      first: _first,
      mainTechnician: mainTechnicianIn(widget.roster),
    );
  }

  @override
  void didUpdateWidget(FieldWeekForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    _programme ??= _defaultProgramme();
    // New entries or roster: lay the week out again, unless a tick would be lost.
    if (!_plan.edited && !_sending) _rebuild();
  }

  Future<bool> _confirmLeave() async {
    if (!_plan.edited) return true;
    final s = context.fs;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.leaveTitle),
        content: Text(s.leaveBody, style: const TextStyle(fontSize: 17)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(s.stay)),
          FilledButton(
              key: const Key('week-leave-ok'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(s.leave)),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _goWeek(DateTime day) async {
    if (weekStartOf(day) == _plan.start) return;
    if (!await _confirmLeave() || !mounted) return;
    setState(() {
      _anyDay = day;
      _rebuild();
    });
  }

  Future<void> _pickProgramme(String name) async {
    if (name == _programme) return;
    final backend = context.fieldBackend;
    if (!await _confirmLeave() || !mounted) return;
    setState(() {
      _programme = name;
      _rebuild();
    });
    backend.rememberProgramme(name).ignore();
  }

  Future<void> _addName(WeekDay day) async {
    final s = context.fs;
    final name = await showTextPrompt(context, title: s.addNameTitle, label: s.personName, okText: s.add);
    if (!mounted) return;
    final clean = (name ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) return;
    setState(() {
      // A name already on the list is ticked, not added twice.
      final known = _plan.names(widget.roster, _added);
      final same = known.where((n) => n.trim().toLowerCase() == clean.toLowerCase());
      final use = same.isEmpty ? clean : same.first;
      if (same.isEmpty) _added.add(use);
      if (!day.isTicked(use)) day.toggle(use);
    });
  }

  /// "Was anyone else there?", with each day's head count. True to send.
  Future<bool> _askExtra(List<WeekDay> days) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final s = ctx.fs;
        return AlertDialog(
          key: const Key('week-ask'),
          icon: const Icon(Icons.groups, size: 44, color: FieldColors.tealDark),
          title: Text(s.askExtraTitle, textAlign: TextAlign.center),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(s.askExtraBody, style: const TextStyle(fontSize: 17)),
              const SizedBox(height: 10),
              for (final d in days)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(
                      width: 96,
                      child: Text(s.date(d.date),
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                    Expanded(
                      child: Text('${s.peopleOn(d.headCount)} · ${d.ticked.join(', ')}',
                          style: const TextStyle(fontSize: 16)),
                    ),
                  ]),
                ),
            ]),
          ),
          actions: [
            OutlinedButton(
                key: const Key('week-ask-fix'),
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(s.askExtraFix)),
            FilledButton(
                key: const Key('week-ask-send'),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(s.askExtraSend)),
          ],
        );
      },
    );
    return ok ?? false;
  }

  Future<void> _send() async {
    final s = context.fs;
    final backend = context.fieldBackend;
    final messenger = ScaffoldMessenger.of(context);
    final programme = _programme;
    if (programme == null || programme.trim().isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(s.pickProgramme)));
      return;
    }
    final days = _plan.sending;
    if (days.isEmpty) return;
    if (!await _askExtra(days) || !mounted) return;
    setState(() => _sending = true);
    final email = backend.email ?? '';
    final who = backend.accountName ?? (email.contains('@') ? email.split('@').first : null);
    var sent = 0;
    var saved = 0;
    Object? refused;
    for (final day in days) {
      final d = day.draft(programme);
      if (d.issues().isNotEmpty) continue;
      final clientId = d.clientId ?? FieldSubmissionService.newClientId();
      d.clientId = clientId;
      try {
        if (await backend.send(d.toSubmission(clientId: clientId, submittedName: who))) {
          sent++;
        } else {
          saved++;
        }
      } on FieldRefusedException catch (e) {
        refused ??= e;
      } catch (_) {
        saved++; // On the phone; it goes when the signal does.
      }
    }
    backend.rememberProgramme(programme).ignore();
    await widget.onSent();
    if (!mounted) return;
    setState(() {
      _sending = false;
      _rebuild();
    });
    final online = saved == 0;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final s = ctx.fs;
        return AlertDialog(
          key: Key(online ? 'week-sent-dialog' : 'week-saved-dialog'),
          icon: Icon(online ? Icons.check_circle : Icons.cloud_upload_outlined,
              size: 56, color: online ? FieldColors.green : FieldColors.amber),
          title: Text(
              [if (sent > 0) s.weekSent(sent), if (saved > 0) s.weekSaved(saved)].join('\n'),
              textAlign: TextAlign.center),
          content: Text(
              [
                online ? s.sentBody : s.savedBody,
                if (refused != null) fieldErrorText(s, refused),
              ].join('\n\n'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17)),
          actions: [
            FilledButton(
              key: const Key('week-sent-ok'),
              onPressed: () => Navigator.of(ctx).pop(),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: Text(s.ok),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    final today = _today;
    final plan = _plan;
    final names = plan.names(widget.roster, _added);
    final sending = plan.sending;
    final sundayFresh = plan.days.any((d) => d.date.weekday == DateTime.sunday && d.kind == WeekDayKind.fresh);
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView(
        key: const Key('week-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 40),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: DateStepper(
                keyPrefix: 'week',
                value: plan.start,
                first: weekStartOf(_first),
                last: weekStartOf(today),
                step: 7,
                text: s.weekRange(plan.start, plan.end),
                pickFirst: _first,
                pickLast: today,
                onChanged: _goWeek,
              ),
            ),
          ),
          SectionTitle(s.programme),
          ProgrammeChips(
            keyPrefix: 'week-programme',
            programmes: widget.programmes,
            current: _programme,
            onPick: _pickProgramme,
          ),
          SectionTitle(s.attendance),
          Notice(
            icon: Icons.info_outline,
            text: [s.weekHint(mainTechnicianIn(widget.roster)), if (sundayFresh) s.sundayHint].join(' '),
            fg: FieldColors.blue,
            bg: FieldColors.blueSoft,
          ),
          const SizedBox(height: 8),
          Text(s.weekTotal(plan.headDays),
              key: const Key('week-total'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: FieldColors.ink)),
          const SizedBox(height: 8),
          for (final d in plan.days)
            Padding(padding: const EdgeInsets.only(bottom: 10), child: _dayCard(s, d, names, today)),
          Text(s.weekTimesHint, style: const TextStyle(fontSize: 16, color: FieldColors.inkSoft)),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('week-send'),
            onPressed: _sending || sending.isEmpty ? null : _send,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(62),
              textStyle: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
            ),
            icon: _sending
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
                : const Icon(Icons.send, size: 26),
            label: Text(
                _sending ? s.sending : (sending.isEmpty ? s.weekNothing : s.weekSend(sending.length)),
                textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }

  Widget _dayCard(FieldStrings s, WeekDay day, List<String> names, DateTime today) {
    final key = dateKeyOf(day.date);
    final (tag, fg, bg) = switch (day.kind) {
      WeekDayKind.fresh => (s.dayNew, FieldColors.blue, FieldColors.blueSoft),
      WeekDayKind.waiting => (s.dayWaiting, FieldColors.amber, FieldColors.amberSoft),
      WeekDayKind.approved => (s.dayApproved, FieldColors.green, FieldColors.greenSoft),
      WeekDayKind.otherProgramme =>
        (s.dayOther(day.entry?.projectName ?? '—'), FieldColors.grey, FieldColors.greySoft),
      WeekDayKind.outside =>
        (day.date.isAfter(today) ? s.dayNotYet : s.dayTooOld, FieldColors.grey, FieldColors.greySoft),
    };
    final on = day.editable && day.headCount > 0;
    return Card(
      key: Key('week-day-$key'),
      color: day.kind == WeekDayKind.outside ? FieldColors.page : FieldColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: on ? FieldColors.tealDark : FieldColors.border, width: on ? 2 : 1),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.dayLabel(day.date, today),
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
                  child: Text(tag,
                      key: Key('week-tag-$key'),
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: fg)),
                ),
              ]),
            ),
            if (day.kind != WeekDayKind.outside)
              Container(
                key: Key('week-count-$key'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: on ? FieldColors.tealSoft : FieldColors.greySoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.groups, size: 24, color: on ? FieldColors.tealDark : FieldColors.grey),
                  const SizedBox(width: 6),
                  Text('${day.headCount}',
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: FieldColors.ink)),
                ]),
              ),
          ]),
          if (day.kind != WeekDayKind.outside) ...[
            const SizedBox(height: 8),
            if (day.editable)
              Wrap(spacing: 8, runSpacing: 4, children: [
                for (final n in names)
                  FilterChip(
                    key: Key('week-$key-$n'),
                    label: Text(n, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    selected: day.isTicked(n),
                    selectedColor: FieldColors.tealSoft,
                    checkmarkColor: FieldColors.tealDark,
                    side: BorderSide(color: day.isTicked(n) ? FieldColors.tealDark : FieldColors.line),
                    onSelected: (_) => setState(() => day.toggle(n)),
                  ),
                ActionChip(
                  key: Key('week-$key-add'),
                  avatar: const Icon(Icons.person_add_alt_1, size: 20, color: FieldColors.tealDark),
                  label: Text(s.add, style: const TextStyle(fontSize: 17)),
                  onPressed: () => _addName(day),
                ),
              ])
            else
              Text(day.ticked.isEmpty ? '—' : day.ticked.join(', '),
                  style: const TextStyle(fontSize: 17, color: FieldColors.inkSoft)),
            if (day.emptied)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(s.dayEmptied,
                    style: const TextStyle(fontSize: 15, color: FieldColors.red, fontWeight: FontWeight.w700)),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: Key('week-$key-open'),
                onPressed: () => widget.onOpenDay(day.date),
                icon: const Icon(Icons.edit_note, size: 22),
                label: Text(s.openDay),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}
