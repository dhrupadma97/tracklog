// Big, plain controls for the field app: number steppers instead of typing,
// yes/no buttons, day arrows, expanding tiles. Every touch target is at
// least 48 dp.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/project_catalog.dart' show ProgrammeStatus;
import 'field_backend.dart';
import 'field_draft.dart';
import 'field_scope.dart';
import 'field_strings.dart';

/// EN | हिं, one tap, in the app bar.
class LangSwitch extends StatelessWidget {
  const LangSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = FieldScope.of(context);
    final lang = scope.lang.value;
    Widget seg(FieldLang l, String label) {
      final on = lang == l;
      return Semantics(
        button: true,
        selected: on,
        label: l == FieldLang.en ? 'English' : 'हिंदी',
        child: InkWell(
          key: Key('lang-${l.name}'),
          onTap: on ? null : () => scope.lang.set(l),
          child: Container(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: on ? FieldColors.teal : Colors.transparent,
            child: Text(label,
                style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: on ? FieldColors.onTeal : FieldColors.ink)),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: FieldColors.tealDark, width: 2),
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          seg(FieldLang.en, 'EN'),
          seg(FieldLang.hi, 'हिं'),
        ]),
      ),
    );
  }
}

/// The Goodyear SightLine logo, black on the app's light page: the same
/// file the login and splash screens show. (Both logo files are black on
/// clear; the web's dark header turns its copy white.)
class FieldLogo extends StatelessWidget {
  final double height;
  const FieldLogo({super.key, this.height = 40});

  static const asset = 'assets/images/goodyear-sightline-logo-single-black-1779279917234.png';

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      asset,
      height: height,
      fit: BoxFit.contain,
      semanticLabel: 'Goodyear SightLine',
    );
  }
}

/// The app bar's title: the logo, small, over the app's name. Used by the
/// home screen and the access pages (waiting, blocked, ask, errors).
class FieldAppBarTitle extends StatelessWidget {
  const FieldAppBarTitle({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    return Column(
      key: const Key('appbar-brand'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLogo(height: 14),
        const SizedBox(height: 3),
        Text(s.appTitle, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Key? buttonKey;
  const _RoundButton(this.icon, this.label, this.onTap, {this.buttonKey});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 56,
      height: 56,
      child: IconButton.filled(
        key: buttonKey,
        tooltip: label,
        onPressed: onTap,
        iconSize: 30,
        style: IconButton.styleFrom(
          backgroundColor: FieldColors.teal,
          foregroundColor: FieldColors.onTeal,
          disabledBackgroundColor: FieldColors.greySoft,
          disabledForegroundColor: FieldColors.line,
        ),
        icon: Icon(icon),
      ),
    );
  }
}

/// – value +, for a count or a quantity. The number itself can be tapped to
/// type an exact value (42.5 kWh, 150 units).
class QtyStepper extends StatelessWidget {
  final double value;
  final ValueChanged<double> onChanged;
  final double step;
  final double max;
  final bool decimals;

  /// Shown after the number: 'jars', 'kWh'.
  final String? unit;
  final String keyPrefix;

  const QtyStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.step = 1,
    this.max = 9999,
    this.decimals = false,
    this.unit,
    required this.keyPrefix,
  });

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    return Row(children: [
      _RoundButton(Icons.remove, s.less, value <= 0 ? null : () => onChanged(_clamp(value - step)),
          buttonKey: Key('$keyPrefix-minus')),
      Expanded(
        child: InkWell(
          key: Key('$keyPrefix-value'),
          borderRadius: BorderRadius.circular(10),
          onTap: () async {
            final v = await showNumberDialog(context, value, decimals: decimals);
            if (v != null) onChanged(_clamp(v));
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: qtyText(value),
                    style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
                if (unit != null)
                  TextSpan(
                      text: '  $unit',
                      style: const TextStyle(fontSize: 17, color: FieldColors.inkSoft)),
              ]),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
      _RoundButton(Icons.add, s.more, value >= max ? null : () => onChanged(_clamp(value + step)),
          buttonKey: Key('$keyPrefix-plus')),
    ]);
  }

  double _clamp(double v) {
    final r = decimals ? (v * 100).roundToDouble() / 100 : v.roundToDouble();
    return r < 0 ? 0 : (r > max ? max : r);
  }
}

/// Asks for an exact number. Null when cancelled.
Future<double?> showNumberDialog(BuildContext context, double initial,
        {bool decimals = false}) =>
    showDialog<double>(
      context: context,
      builder: (_) => _NumberDialog(initial: initial, decimals: decimals),
    );

// The dialogs own their text controllers, so a controller lives exactly as
// long as its field, closing animation included.
class _NumberDialog extends StatefulWidget {
  final double initial;
  final bool decimals;
  const _NumberDialog({required this.initial, required this.decimals});

  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  late final _ctrl =
      TextEditingController(text: widget.initial == 0 ? '' : qtyText(widget.initial));
  bool _bad = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _done() {
    final t = _ctrl.text.trim().replaceAll(',', '.');
    final v = t.isEmpty ? 0.0 : double.tryParse(t);
    if (v == null || v < 0) {
      setState(() => _bad = true);
      return;
    }
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    return AlertDialog(
      title: Text(s.typeNumber),
      content: TextField(
        key: const Key('number-field'),
        controller: _ctrl,
        autofocus: true,
        keyboardType: TextInputType.numberWithOptions(decimal: widget.decimals),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(widget.decimals ? r'[0-9.,]' : r'[0-9]')),
        ],
        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
        decoration: InputDecoration(errorText: _bad ? s.badNumber : null),
        onSubmitted: (_) => _done(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.cancel)),
        FilledButton(key: const Key('number-ok'), onPressed: _done, child: Text(s.ok)),
      ],
    );
  }
}

/// Asks for one line of text (a name). Null when cancelled.
Future<String?> showTextPrompt(BuildContext context,
        {required String title, required String label, required String okText}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextPromptDialog(title: title, label: label, okText: okText),
    );

class _TextPromptDialog extends StatefulWidget {
  final String title;
  final String label;
  final String okText;
  const _TextPromptDialog({required this.title, required this.label, required this.okText});

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const Key('add-name-field'),
        controller: _ctrl,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        style: const TextStyle(fontSize: 20),
        decoration: InputDecoration(labelText: widget.label),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.cancel)),
        FilledButton(
            key: const Key('add-name-ok'),
            onPressed: () => Navigator.of(context).pop(_ctrl.text),
            child: Text(widget.okText)),
      ],
    );
  }
}

/// ‹ date ›, never past [last] (today) and never before [first]. Tapping
/// the date opens a calendar (the owner, 9 Dec 2026: "the technician should
/// be able to access the calendar").
class DateStepper extends StatelessWidget {
  final DateTime value;
  final DateTime first;
  final DateTime last;
  final ValueChanged<DateTime> onChanged;
  final String keyPrefix;
  final String? label;

  /// Days per ‹ ›: 7 for the Week tab.
  final int step;

  /// What the middle says; the date by default.
  final String? text;

  /// The calendar's range, when wider than [first]–[last] (the Week tab
  /// steps between Mondays, but any day can be picked).
  final DateTime? pickFirst;
  final DateTime? pickLast;

  const DateStepper({
    super.key,
    required this.value,
    required this.first,
    required this.last,
    required this.onChanged,
    required this.keyPrefix,
    this.label,
    this.step = 1,
    this.text,
    this.pickFirst,
    this.pickLast,
  });

  Future<void> _pick(BuildContext context) async {
    final s = context.fs;
    final lo = dayOf(pickFirst ?? first);
    final hi = dayOf(pickLast ?? last);
    var init = dayOf(value);
    if (init.isBefore(lo)) init = lo;
    if (init.isAfter(hi)) init = hi;
    final picked = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: lo,
      lastDate: hi,
      helpText: s.pickDate,
      cancelText: s.cancel,
      confirmText: s.ok,
    );
    if (picked != null) onChanged(dayOf(picked));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    final v = dayOf(value);
    final canBack = v.isAfter(dayOf(first));
    final canFwd = v.isBefore(dayOf(last));
    return Row(children: [
      _RoundButton(Icons.chevron_left, step == 7 ? s.prevWeek : s.prevDay,
          canBack ? () => onChanged(DateTime(v.year, v.month, v.day - step)) : null,
          buttonKey: Key('$keyPrefix-back')),
      Expanded(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: Key('$keyPrefix-calendar'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => _pick(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (label != null)
                  Text(label!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.calendar_month, size: 20, color: FieldColors.tealDark),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(text ?? s.date(v),
                        key: Key('$keyPrefix-label'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                  ),
                ]),
              ]),
            ),
          ),
        ),
      ),
      _RoundButton(Icons.chevron_right, step == 7 ? s.nextWeek : s.nextDay,
          canFwd ? () => onChanged(DateTime(v.year, v.month, v.day + step)) : null,
          buttonKey: Key('$keyPrefix-fwd')),
    ]);
  }
}

/// The programme the day (or week) is filed under: big pills, the
/// upcoming ones behind "More".
class ProgrammeChips extends StatefulWidget {
  final List<FieldProgramme> programmes;
  final String? current;
  final ValueChanged<String> onPick;

  /// Each pill's key is `$keyPrefix-name`, and More's `$keyPrefix-more`.
  final String keyPrefix;
  const ProgrammeChips({
    super.key,
    required this.programmes,
    required this.current,
    required this.onPick,
    this.keyPrefix = 'programme',
  });

  @override
  State<ProgrammeChips> createState() => _ProgrammeChipsState();
}

class _ProgrammeChipsState extends State<ProgrammeChips> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    final all = widget.programmes;
    final main = [for (final p in all) if (p.status != ProgrammeStatus.upcoming) p];
    final shown = _all || main.isEmpty ? all : main;
    final names = [for (final p in shown) p.name];
    // The entry's own programme always shows, even when it is not offered.
    final current = widget.current;
    if (current != null && !names.contains(current)) names.add(current);
    final hidden = all.length > shown.length;
    return Wrap(spacing: 10, runSpacing: 10, children: [
      for (final n in names)
        _pill(n, n == current, () => widget.onPick(n), Key('${widget.keyPrefix}-$n')),
      if (hidden && !_all)
        _pill('${s.moreProgrammes} …', false, () => setState(() => _all = true),
            Key('${widget.keyPrefix}-more')),
    ]);
  }

  Widget _pill(String label, bool on, VoidCallback onTap, Key key) {
    return Material(
      color: on ? FieldColors.teal : FieldColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: on ? FieldColors.teal : FieldColors.line, width: 2),
      ),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(28),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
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
}

/// A trial build says so on every screen: nothing it sends is added to the
/// records.
class TrialStrip extends StatelessWidget {
  const TrialStrip({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('trial-strip'),
      width: double.infinity,
      color: FieldColors.amberSoft,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(children: [
        const Icon(Icons.science_outlined, size: 20, color: FieldColors.amber),
        const SizedBox(width: 8),
        Expanded(
          child: Text(context.fs.trialStrip,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: FieldColors.amber)),
        ),
      ]),
    );
  }
}

/// Two big buttons, Yes and No.
class YesNo extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final String keyPrefix;
  const YesNo({super.key, required this.value, required this.onChanged, required this.keyPrefix});

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    Widget b(bool v, String label) {
      final on = value == v;
      return Expanded(
        child: Padding(
          padding: EdgeInsets.only(left: v ? 0 : 6, right: v ? 6 : 0),
          child: on
              ? FilledButton.icon(
                  key: Key('$keyPrefix-${v ? 'yes' : 'no'}'),
                  onPressed: () {},
                  icon: const Icon(Icons.check),
                  label: Text(label),
                )
              : OutlinedButton(
                  key: Key('$keyPrefix-${v ? 'yes' : 'no'}'),
                  onPressed: () => onChanged(v),
                  child: Text(label),
                ),
        ),
      );
    }

    return Row(children: [b(true, s.yes), b(false, s.no)]);
  }
}

/// A coloured message across the form: amber for "saved on the phone",
/// red for a problem, teal for "you are correcting an entry".
class Notice extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color fg;
  final Color bg;
  final Widget? action;
  const Notice(
      {super.key, required this.icon, required this.text, required this.fg, required this.bg, this.action});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: fg.withAlpha(110)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: fg, size: 26),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: TextStyle(fontSize: 17, color: fg, fontWeight: FontWeight.w600)),
          ),
        ]),
        if (action != null) Align(alignment: Alignment.centerRight, child: action),
      ]),
    );
  }
}

/// A heading over a part of the form.
class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: Text(text,
              style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.w800, color: FieldColors.tealDark)),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// One thing that may have been used today. The header shows what is
/// filled in; tapping it opens the controls in place.
class UsedTile extends StatelessWidget {
  final IconData icon;
  final String title;

  /// What is filled in, or null when nothing is ('None' is shown).
  final String? summary;
  final bool open;
  final VoidCallback onToggle;
  final Widget child;
  final String tileKey;

  const UsedTile({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.open,
    required this.onToggle,
    required this.child,
    required this.tileKey,
  });

  @override
  Widget build(BuildContext context) {
    final s = context.fs;
    final filled = summary != null;
    return Card(
      color: filled ? FieldColors.tealSoft : FieldColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
            color: filled ? FieldColors.tealDark : FieldColors.border, width: filled ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        InkWell(
          key: Key('tile-$tileKey'),
          onTap: onToggle,
          child: Container(
            constraints: const BoxConstraints(minHeight: 72),
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(children: [
              Icon(icon, size: 34, color: FieldColors.tealDark),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(summary ?? s.none,
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: filled ? FontWeight.w700 : FontWeight.w400,
                          color: filled ? FieldColors.tealDark : FieldColors.inkSoft)),
                ]),
              ),
              Icon(open ? Icons.expand_less : Icons.expand_more, size: 32, color: FieldColors.inkSoft),
            ]),
          ),
        ),
        if (open)
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              color: FieldColors.card,
              border: Border(top: BorderSide(color: FieldColors.border)),
            ),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
            child: child,
          ),
      ]),
    );
  }
}

/// A label over a control, inside a tile.
class FieldLabel extends StatelessWidget {
  final String text;
  const FieldLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 6),
        child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      );
}

/// Big centred message with an icon, for the access screens and empty lists.
class BigMessage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? body;
  final List<Widget> actions;
  final Color colour;
  const BigMessage({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.actions = const [],
    this.colour = FieldColors.tealDark,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 72, color: colour),
            const SizedBox(height: 16),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            if (body != null) ...[
              const SizedBox(height: 12),
              Text(body!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 18, color: FieldColors.inkSoft)),
            ],
            const SizedBox(height: 24),
            for (final a in actions)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SizedBox(width: double.infinity, child: a),
              ),
          ]),
        ),
      ),
    );
  }
}

/// A failure, said in the chosen language.
String fieldErrorText(FieldStrings s, Object e) => switch (classifyFieldError(e)) {
      FieldErrorKind.noSignal => s.noSignal,
      FieldErrorKind.signInOff => s.signInOff,
      FieldErrorKind.tooManyTries => s.tooManyTries,
      FieldErrorKind.notSetUp => s.notSetUp,
      FieldErrorKind.notAllowed => s.notAllowed,
      FieldErrorKind.alreadyDecided => s.alreadyDecided,
      FieldErrorKind.other => s.somethingWrong,
    };
