import 'package:flutter/material.dart';

import '../../services/field_submission.dart';
import '../../services/natrax_service_catalog.dart';
import 'field_draft.dart';
import 'field_scope.dart';
import 'field_strings.dart';
import 'field_widgets.dart';

/// The last 60 days of this account's entries and where each stands. A
/// waiting one opens to correct or withdraw it.
class FieldMyEntries extends StatelessWidget {
  final List<FieldSubmission> entries;

  /// Client ids of entries still only on the phone.
  final Set<String> onPhone;
  final bool loaded;
  final bool loadFailed;
  final Future<void> Function() onRefresh;
  final void Function(FieldSubmission) onCorrect;

  const FieldMyEntries({
    super.key,
    required this.entries,
    required this.onPhone,
    required this.loaded,
    required this.loadFailed,
    required this.onRefresh,
    required this.onCorrect,
  });

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        key: const Key('mine-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 40),
        children: [
          Text(s.mineIntro,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: FieldColors.tealDark)),
          const SizedBox(height: 10),
          if (loadFailed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Notice(
                  icon: Icons.cloud_off,
                  text: s.mineLoadFailed,
                  fg: FieldColors.amber,
                  bg: FieldColors.amberSoft),
            ),
          if (entries.isEmpty && loaded && !loadFailed)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Text(s.noEntries,
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 19)),
            ),
          if (!loaded)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: Center(child: CircularProgressIndicator()),
            ),
          for (final e in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _EntryCard(
                sub: e,
                phoneOnly: onPhone.contains(e.clientId),
                onTap: e.status == FieldStatus.pending ? () => _openSheet(context, e) : null,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openSheet(BuildContext context, FieldSubmission sub) async {
    final backend = context.fieldBackend;
    final messenger = ScaffoldMessenger.of(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final s = ctx.fs;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(s.date(sub.entryDate),
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                if ((sub.projectName ?? '').isNotEmpty)
                  Text(sub.projectName!, style: const TextStyle(fontSize: 18, color: FieldColors.inkSoft)),
                const SizedBox(height: 12),
                for (final line in entryDetailLines(s, sub.payload))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 3, right: 8),
                        child: Icon(Icons.circle, size: 9, color: FieldColors.tealDark),
                      ),
                      Expanded(child: Text(line, style: const TextStyle(fontSize: 18))),
                    ]),
                  ),
                if (sub.payload.note.trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('“${sub.payload.note.trim()}”',
                      style: const TextStyle(fontSize: 17, fontStyle: FontStyle.italic)),
                ],
                const SizedBox(height: 20),
                FilledButton.icon(
                  key: const Key('sheet-correct'),
                  onPressed: () => Navigator.of(ctx).pop('correct'),
                  icon: const Icon(Icons.edit),
                  label: Text(s.correct),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('sheet-withdraw'),
                  onPressed: () => Navigator.of(ctx).pop('withdraw'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: FieldColors.red,
                    side: const BorderSide(color: FieldColors.red, width: 2),
                  ),
                  icon: const Icon(Icons.undo),
                  label: Text(s.withdraw),
                ),
              ]),
            ),
          ),
        );
      },
    );
    if (!context.mounted) return;
    if (action == 'correct') {
      onCorrect(sub);
    } else if (action == 'withdraw') {
      final s = context.fs;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.withdrawTitle),
          content: Text(s.withdrawBody, style: const TextStyle(fontSize: 17)),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(s.cancel)),
            FilledButton(
              key: const Key('withdraw-ok'),
              // White on this red is 5.8:1 (the theme's text on cyan is dark).
              style: FilledButton.styleFrom(
                  backgroundColor: FieldColors.red, foregroundColor: Colors.white),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(s.withdraw),
            ),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
      try {
        await backend.withdraw(sub);
        messenger.showSnackBar(SnackBar(content: Text(s.withdrawnDone)));
        await onRefresh();
      } catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(fieldErrorText(s, e))));
      }
    }
  }
}

class _EntryCard extends StatelessWidget {
  final FieldSubmission sub;
  final bool phoneOnly;
  final VoidCallback? onTap;
  const _EntryCard({required this.sub, required this.phoneOnly, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    final (label, fg, bg, icon) = phoneOnly
        ? (s.statusOnPhone, FieldColors.blue, FieldColors.blueSoft, Icons.cloud_upload_outlined)
        : switch (sub.status) {
            FieldStatus.pending => (s.statusWaiting, FieldColors.amber, FieldColors.amberSoft, Icons.hourglass_top),
            FieldStatus.approved => (s.statusApproved, FieldColors.green, FieldColors.greenSoft, Icons.check_circle),
            FieldStatus.rejected => (s.statusRejected, FieldColors.red, FieldColors.redSoft, Icons.cancel),
            FieldStatus.withdrawn => (s.statusWithdrawn, FieldColors.grey, FieldColors.greySoft, Icons.undo),
          };
    final summary = entrySummary(s, sub.payload);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('entry-${sub.clientId}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Text(s.date(sub.entryDate),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ),
              if (onTap != null) const Icon(Icons.chevron_right, size: 30, color: FieldColors.inkSoft),
            ]),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 20, color: fg),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(label,
                      key: Key('status-${sub.clientId}'),
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: fg)),
                ),
              ]),
            ),
            if ((sub.projectName ?? '').isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(sub.projectName!, style: const TextStyle(fontSize: 17, color: FieldColors.inkSoft)),
            ],
            const SizedBox(height: 4),
            Text(summary.isEmpty ? s.nothingLogged : summary.join(' · '),
                style: const TextStyle(fontSize: 17)),
            if (sub.status == FieldStatus.rejected && (sub.reviewNote ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(s.reason(sub.reviewNote!.trim()),
                  key: Key('reason-${sub.clientId}'),
                  style: const TextStyle(fontSize: 17, color: FieldColors.red, fontWeight: FontWeight.w700)),
            ],
          ]),
        ),
      ),
    );
  }
}

/// A short line of what an entry holds, quantities only:
/// '2 people · 3 jars · 42.5 kWh · Workshop'.
List<String> entrySummary(FieldStrings s, FieldPayload p) {
  final out = <String>[];
  if (p.people.isNotEmpty) out.add(s.people(p.people.length));
  for (final f in p.services) {
    switch (f.code) {
      case kBisleriCode:
        out.add(s.jars(f.count.round()));
      case kEvCode:
        out.add(s.kwh(qtyText(f.kwh)));
      case kNatraxDeadWeightCode:
        out.add('${s.deadWeight} ${s.tonsValue(qtyText(f.tons))}');
      default:
        final svc = natraxServiceByCode(f.code);
        if (svc != null) out.add(s.serviceName(svc));
    }
  }
  if (p.moicarsDeadWeight) out.add('MOICARS');
  if (p.workshop) out.add(s.workshopShort);
  for (final i in p.items) {
    out.add(i.item.toLowerCase() == kRimsRentalItem.toLowerCase()
        ? s.rimsValue(i.quantity.round())
        : '${i.item} × ${qtyText(i.quantity)}');
  }
  return out;
}

/// One line per thing in an entry, for the detail sheet.
List<String> entryDetailLines(FieldStrings s, FieldPayload p) {
  String span(DateTime? a, DateTime? b) {
    if (a == null || b == null) return '';
    final n = dayOf(b).difference(dayOf(a)).inDays + 1;
    return '${s.shortDate(a)} – ${s.shortDate(b)} (${s.days(n)})';
  }

  final out = <String>[
    if (p.people.isNotEmpty) s.headCount(p.people.length),
    for (final person in p.people)
      '${person.name}: ${s.time(person.timeIn ?? kDefaultTimeIn)} – ${s.time(person.timeOut ?? kDefaultTimeOut)}',
  ];
  for (final f in p.services) {
    final svc = natraxServiceByCode(f.code);
    switch (f.code) {
      case kBisleriCode:
        out.add('${s.bisleri}: ${s.jars(f.count.round())}');
      case kEvCode:
        out.add('${s.ev}: ${s.kwh(qtyText(f.kwh))}');
      case kNatraxDeadWeightCode:
        out.add('${s.natraxDw}: ${s.tonsValue(qtyText(f.tons))}, ${span(f.from, f.to)}'
            '${f.bags > 0 ? ', ${s.bagsValue(f.bags)}' : ''}');
      default:
        if (svc == null) continue;
        if (svc.input == NatraxServiceInput.perDay) {
          final bags = svc.code == kSandBagsCode ? '${s.bagsValue(f.count.round())} · ' : '';
          out.add('${s.serviceName(svc)}: $bags${span(f.from, f.to)}');
        } else {
          out.add('${s.serviceName(svc)}: ${qtyText(f.count)}');
        }
    }
  }
  if (p.moicarsDeadWeight) out.add(s.moicarsBlock);
  if (p.workshop) out.add(s.workshop);
  for (final i in p.items) {
    out.add(i.item.toLowerCase() == kRimsRentalItem.toLowerCase()
        ? '${s.rims}: ${qtyText(i.quantity)}'
        : '${i.item}: ${qtyText(i.quantity)}');
  }
  return out;
}
