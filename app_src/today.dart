import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'day.dart';
import 'logic.dart';
import 'main.dart';
import 'pages.dart';

String duration(int minutes) => [if (minutes >= 60) '${minutes ~/ 60} h', if (minutes % 60 > 0) '${minutes % 60} min'].join(' ');

String clockText(BuildContext context, int minutes) =>
    MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay(hour: minutes ~/ 60 % 24, minute: minutes % 60));

String doneTime(BuildContext context, DateTime at) => 'Done ${MaterialLocalizations.of(context)
    .formatTimeOfDay(TimeOfDay.fromDateTime(at), alwaysUse24HourFormat: true)}';

/// Finishes, shrinks or skips a card, asking only what that card needs.
Future<void> finish(BuildContext context, Habit h, String kind, {int pick = 0, Pick? target}) async {
  final s = store.state, messenger = ScaffoldMessenger.of(context);
  var learned = '', next = '', finished = false;
  Todo? worked;
  if (kind == 'full') {
    if (h.id == 'learn') {
      final t = target == null ? s.openTopics.first : s.topics.firstWhere((t) => t.name == target!.text);
      target = Pick('learn', t.name);
      final r = await ask(context, t.name, [('What did you learn? One line', ''), ('Next small step', t.step)]);
      if (r == null) return;
      learned = r[0];
      next = r[1];
    } else if (h.id == 'todo' && s.openTodos.isEmpty) {
      await addTodo(context);
      return;
    } else if (isWork(h.id)) {
      if (s.openWork.isEmpty) { await addTodo(context, work: true); return; }
      final t = worked = (target == null ? s.workFor(h.id, dayOf(clock()))
          : s.openWork.where((t) => t.text == target!.text).firstOrNull) ??
          await showDialog<Todo>(
              context: context,
              builder: (c) => SimpleDialog(title: const Text('What did you work on?'), children: [
                    for (final t in s.openWork) SimpleDialogOption(onPressed: () => Navigator.pop(c, t), child: Text(t.text)),
                  ]));
      if (t == null || !context.mounted) return;
      final r = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                title: const Text('Is the task finished?'),
                content: Text(t.text),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('More to do')),
                  TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Finished')),
                ],
              ));
      if (r == null) return;
      finished = r;
      target = Pick('work', t.text);
    } else if (h.note) {
      final r = await ask(context, 'What did you learn?', [('One line is plenty. Blank is fine', '')]);
      if (r == null) return;
      learned = r.first;
    }
  }
  target ??= h.id == 'todo' && s.openTodos.isNotEmpty ? Pick('own', s.openTodos[pick % s.openTodos.length].text) : s.choice(h);
  if (!s.available(target) || s.checked(target)) return;
  final log = s.complete(h, kind, learned: learned, next: next, finished: finished, pick: pick, worked: worked, target: target);
  if (kind != 'skip') unawaited(HapticFeedback.mediumImpact());
  store.changed(daysAhead);
  messenger
    ..clearSnackBars()
    ..showSnackBar(SnackBar(
      persist: false,
      content: Text(kind == 'skip' ? '${h.name}: not today' : 'Done. The town grew a little.'),
      action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            s.undo(log);
            store.changed(daysAhead);
          }),
    ));
}

/// One picker shared by Home and Focus. Checking a row never dismisses the sheet.
Future<void> showTaskPicker(BuildContext context) => showModalBottomSheet<void>(
  context: context, showDragHandle: true, isScrollControlled: true,
  builder: (c) => const _TaskPicker());

class _TaskPicker extends StatefulWidget {
  const _TaskPicker();
  @override
  State<_TaskPicker> createState() => _TaskPickerState();
}

class _TaskPickerState extends State<_TaskPicker> {
  bool busy = false;
  String tab = 'For you';

  static String _section(Pick p) => switch (p.kind) {
        'work' => 'Work',
        'learn' => 'Learn',
        'own' => 'Own',
        _ => p.text == 'training' || p.text == 'mobility' ? 'Train' : 'Life',
      };

  Future<void> _check(Pick p) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final h = store.state.habits.firstWhere((h) => h.id == p.habit);
      await finish(context, h, 'full', target: p);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _new() async {
    final work = await showDialog<bool>(context: context, builder: (c) => SimpleDialog(
      title: const Text('Something new'), children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(c, true), child: const Text('Work task')),
        SimpleDialogOption(onPressed: () => Navigator.pop(c, false), child: const Text('Own to-do')),
      ]));
    if (work == null || !mounted) return;
    final task = await addTodo(context, work: work);
    if (task == null || !mounted) return;
    store.state.pick = Pick(work ? 'work' : 'own', task.text);
    store.changed(daysAhead);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => SafeArea(child: SizedBox(
    height: MediaQuery.sizeOf(context).height * 0.85,
    child: ListenableBuilder(listenable: store, builder: (context, _) {
      final s = store.state, all = s.openChoices.where((p) => !s.checked(p)).toList();
      Widget row(Pick p) {
        final steps = s.stepsForPick(p);
        return ListTile(
          title: Text(s.labelFor(p)),
          subtitle: steps.steps.isEmpty ? null : Text('${steps.doneCount} of ${steps.steps.length} done'),
          onTap: busy ? null : () { s.pick = p; store.changed(daysAhead); Navigator.pop(context); },
          trailing: IconButton(tooltip: 'Check in ${s.labelFor(p)}',
            onPressed: busy ? null : () => _check(p), icon: const Icon(Icons.circle_outlined, size: 28)),
        );
      }
      final done = s.logs.reversed.where((l) => dayOf(l.at) == dayOf(clock()) && l.kind != 'skip').toList();
      const sections = ['Work', 'Learn', 'Train', 'Own', 'Life'];
      // A short mixed list first. All forty things at once would be the wall this app is meant to avoid.
      final forYou = [...s.suggestions];
      for (final name in sections) {
        final first = all.where((p) => _section(p) == name && !forYou.any((q) => q.kind == p.kind && q.text == p.text)).firstOrNull;
        if (first != null && !forYou.any((q) => _section(q) == name)) forYou.add(first);
      }
      final doneRows = <Widget>[
          for (final l in done) ListTile(
            title: Text(l.target != null && l.target!.kind != 'habit' ? l.target!.text
                : l.note.isNotEmpty ? l.note : s.habits.where((h) => h.id == l.habit).firstOrNull?.name ?? l.habit),
            subtitle: Text(doneTime(context, l.at)),
            trailing: IconButton(tooltip: 'Undo check-in', icon: const Icon(Icons.undo), onPressed: busy ? null : () {
              s.undo(l); store.changed(daysAhead);
            })),
          for (final d in s.doneDays.where((d) => d.day == dayOf(clock())))
            for (final (at, item) in d.items.where((e) => !done.any((l) => l.at == e.$1 &&
                l.target?.text == (e.$2 is Todo ? (e.$2 as Todo).text : (e.$2 as Topic).name))))
              ListTile(title: Text(item is Todo ? item.text : (item as Topic).name),
                subtitle: Text(doneTime(context, at)),
                trailing: IconButton(tooltip: 'Undo check-in', icon: const Icon(Icons.undo), onPressed: () {
                  if (item is Todo) { s.setTodoDone(item, false); } else { s.setTopicDone(item as Topic, false); }
                  store.changed(daysAhead);
                })),
        ];
      final rows = tab == 'Done' ? doneRows : [for (final p in tab == 'For you' ? forYou : all.where((p) => _section(p) == tab)) row(p)];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('What are you on now?', style: Theme.of(context).textTheme.headlineSmall)),
        SingleChildScrollView(
          key: const ValueKey('picker-tabs'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(children: [
            for (final name in ['For you', ...sections, 'Done'])
              Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(label: Text(name), selected: tab == name, showCheckmark: false, onSelected: (_) => setState(() => tab = name))),
          ]),
        ),
        Expanded(child: ListView(key: ValueKey('picker-$tab'), children: [
          if (rows.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(tab == 'Done' ? 'Nothing yet today. Any start counts.' : 'Nothing open here.')),
          ...rows,
        ])),
        const Divider(height: 1),
        ListTile(leading: const Icon(Icons.add), title: const Text('Something new'), onTap: busy ? null : _new),
      ]);
    }),
  ));
}

class TodayPage extends StatefulWidget {
  const TodayPage({super.key});
  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> {
  Cat? cat;
  late final Timer _tick;

  /// Makes a card the one thing on the home screen.
  void _pick(Habit h) {
    store.state.pick = store.state.choice(h);
    store.changed(daysAhead);
    Navigator.popUntil(context, (r) => r.isFirst);
  }

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = store.state, now = clock(), day = dayOf(now), lit = s.lit(day);
    final blocks = [for (final b in s.dayBlocks(day)) if (cat == null || b.cat == cat || s.itemsIn(b, day).any((h) => s.catOf(h) == cat)) b];
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      const Padding(padding: EdgeInsets.all(16), child: Text('A suggestion. Check things in whenever you do them.')),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Row(children: [
          for (final c in [null, ...Cat.values])
            Expanded(child: _LampTab(cat: c, on: c == null ? lit.isNotEmpty : lit.contains(c), selected: c == cat, onTap: () => setState(() => cat = c))),
        ]),
      ),
      for (final b in blocks) _BlockRow(block: b, day: day, now: now, only: cat, onPick: _pick),
      if (blocks.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nothing planned here today.')),
      if (s.queue(now).isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: OutlinedButton.icon(
              onPressed: () {
                s.pushBack(day);
                store.changed(daysAhead);
              },
              icon: const Icon(Icons.more_time),
              label: const Text('Running late? Push the rest 30 min')),
        ),
    ]);
  }
}

/// A category tab shaped like a panel lamp. It lights up once something in it is done today.
class _LampTab extends StatelessWidget {
  const _LampTab({required this.cat, required this.on, required this.selected, required this.onTap});
  final Cat? cat;
  final bool on, selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme, color = cat == null ? const Color(0xFFFF4B14) : Color(cat!.color), label = cat?.label ?? 'All';
    return Semantics(
      button: true,
      selected: selected,
      label: '$label, ${on ? 'lit' : 'not lit yet'}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(color: selected ? colors.surfaceContainer : null, borderRadius: BorderRadius.circular(10)),
          child: Column(children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: on ? color : Color.lerp(color, colors.surface, 0.72),
                  border: Border.all(color: const Color(0xFF6D7370), width: 3),
                  boxShadow: on ? [BoxShadow(color: color.withValues(alpha: 0.65), blurRadius: 14, spreadRadius: 1)] : null),
            ),
            const SizedBox(height: 6),
            FittedBox(child: Text(label, style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w400))),
          ]),
        ),
      ),
    );
  }
}

/// One stretch of the day: time, wire in the category colour, and a breaker for each thing to do.
class _BlockRow extends StatelessWidget {
  const _BlockRow({required this.block, required this.day, required this.now, required this.onPick, this.only});
  final Block block;
  final int day;
  final DateTime now;
  final Cat? only;
  final void Function(Habit) onPick;

  @override
  Widget build(BuildContext context) {
    final s = store.state, text = Theme.of(context).textTheme, colors = Theme.of(context).colorScheme;
    final items = [for (final h in s.itemsIn(block, day)) if (only == null || s.catOf(h) == only) h];
    final running = !s.startTime(block, day).isAfter(now) && s.endTime(block, day).isAfter(now), meal = items.isEmpty;
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 64,
          child: Padding(
            padding: const EdgeInsets.only(top: 12, left: 8, right: 8),
            child: Align(
              alignment: Alignment.topRight,
              child: FittedBox(
                child: Text(clockText(context, s.startOf(block, day)),
                    style: TextStyle(fontFamily: condensed, fontSize: 17, fontWeight: running ? FontWeight.w700 : FontWeight.w400)),
              ),
            ),
          ),
        ),
        Container(width: meal ? 3 : 8, margin: EdgeInsets.symmetric(horizontal: meal ? 2.5 : 0), color: meal ? colors.outlineVariant : Color(block.cat.color)),
        Expanded(
          child: Container(
            constraints: BoxConstraints(minHeight: meal ? 40 : 56 + block.minutes * 0.35),
            margin: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            decoration: meal
                ? null
                : BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(6),
                    border: running ? Border.all(color: colors.onSurface, width: 2) : null),
            child: Column(mainAxisAlignment: meal ? MainAxisAlignment.center : MainAxisAlignment.start, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${block.name}, ${duration(block.minutes)}', style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
              for (final h in items) _item(context, h),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _item(BuildContext context, Habit h) {
    final s = store.state, colors = Theme.of(context).colorScheme, log = s.logFor(h.id, day);
    final done = log != null && log.kind != 'skip';
    final name = log != null && (h.id == 'todo' || isWork(h.id)) && log.note.isNotEmpty ? log.note : s.task(h, day)!;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(children: [
        Expanded(
          child: InkWell(
            onTap: log == null ? () => onPick(h) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(done ? '$name\n${doneTime(context, log.at)}'
                  : log?.kind == 'skip' ? '$name (not today)' : name,
                  style: TextStyle(fontSize: 16, height: 1.25, color: log == null ? colors.onSurface : colors.onSurfaceVariant)),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Breaker(
            on: done,
            color: Color(s.catOf(h).color),
            label: name,
            onTap: () {
              if (log == null) {
                finish(context, h, 'full');
              } else {
                s.undo(log);
                store.changed(daysAhead);
              }
            }),
      ]),
    );
  }
}

/// A miniature circuit breaker: lever down is open, lever up and coloured is done.
class Breaker extends StatelessWidget {
  const Breaker({super.key, required this.on, required this.color, required this.label, required this.onTap});
  final bool on;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      toggled: on,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 60,
          child: Center(
            child: Container(
              width: 34,
              height: 56,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(color: const Color(0xFF34393A), borderRadius: BorderRadius.circular(5)),
              child: AnimatedAlign(
                duration: Duration(milliseconds: still ? 0 : 160),
                curve: Curves.easeOutBack,
                alignment: on ? Alignment.topCenter : Alignment.bottomCenter,
                child: AnimatedContainer(
                  duration: Duration(milliseconds: still ? 0 : 160),
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: on ? color : const Color(0xFFAEB5B1), borderRadius: BorderRadius.circular(3)),
                  child: Container(width: 14, height: 3, color: const Color(0x66000000)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
