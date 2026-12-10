import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/field_submission.dart';
import '../../services/field_submission_service.dart' show FieldRefusal;
import 'field_backend.dart';
import 'field_entry_form.dart';
import 'field_items.dart';
import 'field_my_entries.dart';
import 'field_scope.dart';
import 'field_week.dart';
import 'field_widgets.dart';

/// Four tabs: Today (the day's entry), Week, My entries and Items (the
/// tyre / vehicle / tool register, 10 Dec 2026). Holds what they read,
/// and sends anything left on the phone on start, on resume, when the
/// signal comes back, and on pull-to-refresh.
class FieldHome extends StatefulWidget {
  final VoidCallback onSignOut;
  const FieldHome({super.key, required this.onSignOut});

  @override
  State<FieldHome> createState() => _FieldHomeState();
}

class _FieldHomeState extends State<FieldHome> with WidgetsBindingObserver {
  final _formKey = GlobalKey<FieldEntryFormState>();
  int _tab = 0;

  List<String> _roster = const [];
  bool _rosterFailed = false;
  List<FieldProgramme> _programmes = const [];
  String? _lastProgramme;
  List<FieldSubmission> _mine = const [];
  bool _mineFailed = false;
  List<FieldSubmission> _outbox = const [];
  List<FieldRefusal> _refused = const [];
  bool _loaded = false;
  bool _started = false;
  StreamSubscription<void>? _online;

  late FieldBackend _backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _backend = context.fieldBackend;
    _online = _backend.backOnline.listen((_) => _sync());
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _online?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  /// Sends what is waiting on the phone, then reads everything again.
  Future<void> _sync() async {
    try {
      await _backend.flush();
    } catch (_) {
      // No signal: it stays on the phone and the banner says so.
    }
    await _reload();
  }

  Future<void> _reload() async {
    final rosterF = _backend.roster().then<List<String>?>((v) => v, onError: (_) => null);
    final progF = _backend.programmes().then<List<FieldProgramme>?>((v) => v, onError: (_) => null);
    final lastF = _backend.lastProgramme().then<String?>((v) => v, onError: (_) => null);
    final mineF = _backend.mine().then<List<FieldSubmission>?>((v) => v, onError: (_) => null);
    final outF = _backend.outbox().then<List<FieldSubmission>?>((v) => v, onError: (_) => null);
    final refusedF = _backend.refused().then<List<FieldRefusal>?>((v) => v, onError: (_) => null);
    final roster = await rosterF;
    final prog = await progF;
    final last = await lastF;
    final mine = await mineF;
    final out = await outF;
    final refused = await refusedF;
    if (!mounted) return;
    setState(() {
      _rosterFailed = roster == null;
      if (roster != null) _roster = roster;
      if (prog != null) _programmes = prog;
      _lastProgramme = last ?? _lastProgramme;
      _mineFailed = mine == null;
      if (mine != null) _mine = mine;
      if (out != null) _outbox = out;
      if (refused != null) _refused = refused;
      _loaded = true;
    });
  }

  Set<String> get _outboxIds => {for (final o in _outbox) o.clientId};

  /// What is on the phone, then what the database has, newest day first.
  /// An entry being corrected on the phone shows as its phone copy.
  List<FieldSubmission> get _entries {
    final ids = _outboxIds;
    final all = [..._outbox, for (final m in _mine) if (!ids.contains(m.clientId)) m];
    all.sort((a, b) {
      final d = b.entryDate.compareTo(a.entryDate);
      if (d != 0) return d;
      return (b.submittedAt ?? DateTime(2100)).compareTo(a.submittedAt ?? DateTime(2100));
    });
    return all;
  }

  void _correct(FieldSubmission sub) {
    setState(() => _tab = 0);
    _formKey.currentState?.open(sub);
  }

  /// The Week tab's "Open day": that day on Today.
  void _openDay(DateTime day) {
    setState(() => _tab = 0);
    _formKey.currentState?.openDay(day);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(
        title: const FieldAppBarTitle(),
        actions: [
          const LangSwitch(),
          PopupMenuButton<String>(
            key: const Key('home-menu'),
            iconSize: 30,
            tooltip: s.signOut,
            // Sign out asks first (the gate's onSignOut): the phone would
            // need approval again.
            onSelected: (v) {
              if (v == 'out') widget.onSignOut();
            },
            itemBuilder: (ctx) => [
              // A name-only sign-in has no email: show the name instead.
              if ((_backend.email ?? _backend.accountName) case final who?)
                PopupMenuItem<String>(
                  enabled: false,
                  child: Text(s.signedInAs(who), style: const TextStyle(fontSize: 15)),
                ),
              PopupMenuItem<String>(
                key: const Key('home-sign-out'),
                value: 'out',
                height: 52,
                child: Row(children: [
                  const Icon(Icons.logout),
                  const SizedBox(width: 12),
                  Text(s.signOut, style: const TextStyle(fontSize: 18)),
                ]),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          if (kFieldTrialBuild) const TrialStrip(),
          ValueListenableBuilder<int>(
            valueListenable: _backend.outboxCount,
            builder: (context, n, _) => n <= 0
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    child: Notice(
                      key: const Key('outbox-banner'),
                      icon: Icons.cloud_upload_outlined,
                      text: s.outboxBanner(n),
                      fg: FieldColors.amber,
                      bg: FieldColors.amberSoft,
                      action: TextButton(onPressed: _sync, child: Text(s.sendNow)),
                    ),
                  ),
          ),
          // Turned down for good: says why, stays until removed.
          for (final r in _refused)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Notice(
                key: Key('refused-${r.sub.clientId}'),
                icon: Icons.error_outline,
                text: s.refusedBanner(r.sub.entryDate, r.reason),
                fg: FieldColors.red,
                bg: FieldColors.redSoft,
                action: TextButton(
                  onPressed: () async {
                    await _backend.discardRefused(r.sub.clientId);
                    await _reload();
                  },
                  child: Text(s.remove),
                ),
              ),
            ),
          Expanded(
            child: IndexedStack(index: _tab, children: [
              FieldEntryForm(
                key: _formKey,
                loaded: _loaded,
                roster: _roster,
                rosterFailed: _rosterFailed,
                programmes: _programmes,
                lastProgramme: _lastProgramme,
                entries: entries,
                onRefresh: _sync,
                onSent: _reload,
              ),
              FieldWeekForm(
                roster: _roster,
                programmes: _programmes,
                lastProgramme: _lastProgramme,
                entries: entries,
                onRefresh: _sync,
                onSent: _reload,
                onOpenDay: _openDay,
              ),
              FieldMyEntries(
                entries: entries,
                onPhone: _outboxIds,
                loaded: _loaded,
                loadFailed: _mineFailed,
                onRefresh: _sync,
                onCorrect: _correct,
              ),
              FieldItems(programmes: _programmes, store: _backend.items, picker: _backend.pickPhoto),
            ]),
          ),
        ]),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        height: 72,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
              key: const Key('tab-today'),
              icon: const Icon(Icons.edit_calendar_outlined, size: 30),
              selectedIcon: const Icon(Icons.edit_calendar, size: 30),
              label: s.tabToday),
          NavigationDestination(
              key: const Key('tab-week'),
              icon: const Icon(Icons.date_range_outlined, size: 30),
              selectedIcon: const Icon(Icons.date_range, size: 30),
              label: s.tabWeek),
          NavigationDestination(
              key: const Key('tab-mine'),
              icon: const Icon(Icons.list_alt_outlined, size: 30),
              selectedIcon: const Icon(Icons.list_alt, size: 30),
              label: s.tabMine),
          NavigationDestination(
              key: const Key('tab-items'),
              icon: const Icon(Icons.inventory_2_outlined, size: 30),
              selectedIcon: const Icon(Icons.inventory_2, size: 30),
              label: s.tabItems),
        ],
      ),
    );
  }
}
