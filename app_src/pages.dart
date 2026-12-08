import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'logic.dart';
import 'main.dart';
import 'staircase.dart';
import 'training.dart';

void open(BuildContext context, Widget page) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => page)).then((_) => store.changed(daysAhead));

/// Asks for one or more lines of text. Returns null when cancelled.
Future<List<String>?> ask(BuildContext context, String title, List<(String, String)> fields, {String ok = 'Save'}) =>
    showDialog<List<String>>(context: context, builder: (_) => _AskDialog(title, fields, ok));

class _AskDialog extends StatefulWidget {
  const _AskDialog(this.title, this.fields, this.ok);
  final String title, ok;
  final List<(String label, String value)> fields;
  @override
  State<_AskDialog> createState() => _AskDialogState();
}

class _AskDialogState extends State<_AskDialog> {
  late final inputs = [for (final f in widget.fields) TextEditingController(text: f.$2)];

  @override
  void dispose() {
    for (final c in inputs) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(widget.title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (i, f) in widget.fields.indexed)
            TextField(
                controller: inputs[i],
                autofocus: i == 0,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: f.$1)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, [for (final c in inputs) c.text.trim()]), child: Text(widget.ok)),
        ],
      );
}

// ---------------------------------------------------------------- Train

class TrainPage extends StatelessWidget {
  const TrainPage({super.key});

  Future<void> _pickStart(BuildContext context) async {
    final s = store.state;
    final picked = await showDatePicker(
        context: context,
        helpText: 'Monday of week 1',
        initialDate: slotTime(s.startDay, 12 * 60),
        firstDate: DateTime(2026, 11, 30),
        lastDate: DateTime(2028),
        selectableDayPredicate: (d) => d.weekday == DateTime.monday);
    if (picked == null) return;
    s.startDay = dayOf(picked.add(const Duration(hours: 12)));
    s.moved.clear();
    store.changed(daysAhead);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, colors = Theme.of(context).colorScheme, s = store.state;
    final today = dayOf(DateTime.now()), week = s.weekOf(today), monday = s.startDay + (week - 1) * 7;
    final (phaseName, phaseText) = phase(week);
    final dates = MaterialLocalizations.of(context);
    return ListView(padding: const EdgeInsets.symmetric(vertical: 24), children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (week < 0 || week > lastWeek)
            Text(week < 0 ? 'The plan has not started' : 'All 12 weeks done', style: text.headlineSmall)
          else ...[
            Text(week == 0 ? 'Week 0: $phaseName' : 'Week $week of $lastWeek: $phaseName', style: text.headlineSmall),
            const SizedBox(height: 8),
            Text(phaseText),
            if (week > 0) Text('\n${s.sessionsDone(week)} of 6 sessions done this week', style: text.titleMedium),
          ],
        ]),
      ),
      const SizedBox(height: 12),
      if (week >= 0 && week <= lastWeek)
        for (var d = monday; d < monday + 7; d++)
          if (s.sessionKey(d) case final key?)
            if (week > 0 || d == today)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                selected: d == today,
                leading: Icon(s.logs.any((l) => l.habit == 'training' && l.kind != 'skip' && dayOf(l.at) == d)
                    ? Icons.check_circle
                    : Icons.circle_outlined),
                title: Text(sessionFor(key, week).name),
                subtitle: Text([dates.formatMediumDate(slotTime(d, 720)), sessionFor(key, week).time].where((x) => x.isNotEmpty).join(', ')),
                onTap: key == 'rest' ? null : () => open(context, key == 'tests' ? const TestsPage() : SessionPage(day: d, sessionKey: key)),
              ),
      const Divider(),
      ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: const Icon(Icons.straighten),
          title: const Text('Progress tests'),
          subtitle: const Text('Weeks 0, 4, 8 and 12'),
          onTap: () => open(context, const TestsPage())),
      ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: const Icon(Icons.event),
          title: const Text('Week 1 starts'),
          subtitle: Text(dates.formatMediumDate(slotTime(s.startDay, 720))),
          onTap: () => _pickStart(context)),
      ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 24),
        leading: const Icon(Icons.restaurant),
        title: const Text('Food and sleep targets'),
        children: [for (final (name, how) in food) ListTile(title: Text(name), subtitle: Text(how))],
      ),
      for (final rule in [recoveryRule, progressRule, painRule])
        Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text(rule, style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant))),
    ]);
  }
}

class SessionPage extends StatefulWidget {
  const SessionPage({super.key, required this.day, required this.sessionKey});
  final int day;
  final String sessionKey;
  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  String get habit => widget.sessionKey.startsWith('mobility') ? 'mobility' : 'training';

  Future<void> _record(String exercise) async {
    final r = await ask(context, exercise, [('What you managed, e.g. 12, 10, 9 with 5 kg', store.state.lastTime[exercise] ?? '')]);
    if (r == null) return;
    r.first.isEmpty ? store.state.lastTime.remove(exercise) : store.state.lastTime[exercise] = r.first;
    store.changed();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: store, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final s = store.state, text = Theme.of(context).textTheme, week = s.weekOf(widget.day);
    final session = sessionFor(widget.sessionKey, week);
    final live = widget.day == dayOf(clock()) && !s.handled(habit, widget.day);
    final key = '${widget.day}|${widget.sessionKey}', ticked = s.ticks[key] ?? const <String>[];
    final strength = widget.sessionKey == 'a' || widget.sessionKey == 'b';
    return Scaffold(
      appBar: AppBar(title: Text(session.name)),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(habit == 'mobility' ? session.time : '${session.time}. ${phase(week).$2}'),
              for (final n in session.notes) Padding(padding: const EdgeInsets.only(top: 10), child: Text(n)),
            ]),
          ),
          for (final i in session.items)
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              value: ticked.contains(i.name),
              onChanged: !live
                  ? null
                  : (on) {
                      s.setExerciseTick(widget.day, widget.sessionKey, i.name, on!);
                      if (on) HapticFeedback.lightImpact();
                      store.changed();
                      setState(() {});
                    },
              title: Text(i.name),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([i.dose, if (i.rest.isNotEmpty) 'rest ${i.rest}'].join(', '), style: text.titleSmall),
                if (i.why.isNotEmpty) Text(i.why),
                if (s.lastTime[i.name] case final last?) Text('Last time: $last'),
              ]),
              secondary: strength
                  ? IconButton(tooltip: 'Write down what you managed', icon: const Icon(Icons.edit_outlined), onPressed: () => _record(i.name))
                  : null,
            ),
          if (live)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
              child: Column(children: [
                FilledButton(
                    onPressed: () {
                      s.complete(s.habits.firstWhere((h) => h.id == habit), 'full');
                      HapticFeedback.mediumImpact();
                      Navigator.pop(context);
                    },
                    child: const Text('Finish session')),
                if (habit == 'training' && s.isHard(widget.day)) ...[
                  const SizedBox(height: 20),
                  const Text(recoveryRule),
                  TextButton(
                      onPressed: () {
                        s.shiftHard(widget.day);
                        Navigator.pop(context);
                      },
                      child: const Text('Low recovery: ride easy today')),
                ],
              ]),
            ),
        ]),
      ),
    );
  }
}

class TestsPage extends StatelessWidget {
  const TestsPage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: store, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final text = Theme.of(context).textTheme, s = store.state;
    return Scaffold(
      appBar: AppBar(title: const Text('Progress tests')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(24), children: [
          const Text('Test on a fresh day after a warm-up. Take front, side and back photos in the same spot and light.'),
          Wrap(spacing: 8, children: [for (final week in testWeeks)
            TextButton(onPressed: () => showStaircase(context, s.stepsFor('training',
                s.startDay + (week - 1) * 7, testWeek: week)), child: Text('Week $week steps'))]),
          for (final (name, how) in tests) ...[
            const SizedBox(height: 24),
            Text(name, style: text.titleMedium),
            Text(how),
            Wrap(spacing: 12, runSpacing: 12, children: [
              for (final w in testWeeks)
                SizedBox(width: 160,
                    child: _TestResultField(key: ValueKey('test-$w|$name'), week: w, name: name,
                      value: s.testResults['$w|$name'] ?? ''),
                ),
            ]),
          ],
        ]),
      ),
    );
  }
}

class _TestResultField extends StatefulWidget {
  const _TestResultField({super.key, required this.week, required this.name, required this.value});
  final int week;
  final String name, value;
  @override
  State<_TestResultField> createState() => _TestResultFieldState();
}

class _TestResultFieldState extends State<_TestResultField> {
  late final controller = TextEditingController(text: widget.value);
  @override
  void didUpdateWidget(_TestResultField old) {
    super.didUpdateWidget(old);
    if (controller.text.trim() != widget.value) {
      controller.value = TextEditingValue(
          text: widget.value, selection: TextSelection.collapsed(offset: widget.value.length));
    }
  }
  @override
  void dispose() { controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => TextFormField(controller: controller,
    decoration: InputDecoration(labelText: 'Wk ${widget.week}'), onChanged: (value) {
      final wasDone = (store.state.testResults['${widget.week}|${widget.name}'] ?? '').isNotEmpty;
      store.state.setTestResult(widget.week, widget.name, value);
      if (!wasDone && value.trim().isNotEmpty) HapticFeedback.lightImpact();
      store.changed(0);
    });
}

// ---------------------------------------------------------------- Learn

class LearnPage extends StatelessWidget {
  const LearnPage({super.key});

  Future<void> _add(BuildContext context) async {
    final r = await ask(context, 'Park a topic', [('Topic', ''), ('First small step', ''), ('Finished when', '')], ok: 'Park it');
    if (r == null || r[0].isEmpty) return;
    store.state.topics.add(Topic(r[0], r[1].isEmpty ? 'Decide the first small step' : r[1], r[2]));
    store.changed(daysAhead);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, colors = Theme.of(context).colorScheme, s = store.state;
    final waiting = s.openTopics, finished = [for (final t in s.topics) if (t.doneAt != null) t];
    return ListView(padding: const EdgeInsets.symmetric(vertical: 24), children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${finished.length} of ${s.topics.length} finished', style: text.headlineSmall),
          const SizedBox(height: 10),
          LinearProgressIndicator(
              value: s.topics.isEmpty ? 0 : finished.length / s.topics.length, minHeight: 8, borderRadius: BorderRadius.circular(4)),
        ]),
      ),
      if (waiting.isNotEmpty)
        Card(
          margin: const EdgeInsets.all(20),
          color: colors.primaryContainer,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => open(context, TopicPage(waiting.first)),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Learning now', style: text.titleSmall),
                const SizedBox(height: 4),
                Text(waiting.first.name, style: text.headlineSmall),
                const SizedBox(height: 12),
                Text('Next: ${waiting.first.step}'),
                if (waiting.first.finish.isNotEmpty) Text('Finished when: ${waiting.first.finish}'),
              ]),
            ),
          ),
        ),
      ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: const Icon(Icons.add),
          title: const Text('Park a new topic'),
          subtitle: const Text('It waits here, so it does not interrupt'),
          onTap: () => _add(context)),
      for (final t in waiting.skip(1))
        ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            title: Text(t.name),
            subtitle: Text(t.step),
            onTap: () => open(context, TopicPage(t))),
      if (finished.isNotEmpty)
        ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 24),
            title: const Text('Finished'),
            children: [for (final t in finished) ListTile(title: Text(t.name), onTap: () => open(context, TopicPage(t)))]),
    ]);
  }
}

class TopicPage extends StatefulWidget {
  const TopicPage(this.topic, {super.key});
  final Topic topic;
  @override
  State<TopicPage> createState() => _TopicPageState();
}

class _TopicPageState extends State<TopicPage> {
  Topic get t => widget.topic;

  Future<void> _activate() async {
    final s = store.state, current = s.openTopics.first;
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text('Park ${current.name}?'),
              content: Text('It is not finished yet. Its next step is: ${current.step}'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Park it')),
                FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('Stay with it')),
              ],
            ));
    if (yes != true || !mounted) return;
    s.topics
      ..remove(t)
      ..insert(0, t);
    Navigator.pop(context);
  }

  void _remove() {
    final topics = store.state.topics, i = topics.indexOf(t);
    topics.removeAt(i);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        persist: false,
        content: Text('${t.name} removed'),
        action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              topics.insert(i.clamp(0, topics.length), t);
              store.changed(daysAhead);
            })));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = store.state, notes = [for (final l in s.logs.reversed) if (l.note.startsWith('${t.name}: ')) l];
    Widget field(String label, String value, void Function(String) set) => Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: TextFormField(
            initialValue: value,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(labelText: label),
            onChanged: (v) {
              set(v.trim());
              store.changed(0);
            }));
    return Scaffold(
      appBar: AppBar(title: Text(t.name), actions: [
        IconButton(onPressed: _remove, tooltip: 'Remove', icon: const Icon(Icons.delete_outline)),
      ]),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(24), children: [
          TextButton(onPressed: () => showStaircase(context, s.stepsFor('learn', dayOf(clock()), topic: t)),
            child: const Text('Steps')),
          field('Next small step', t.step, (v) => t.step = v.isEmpty ? 'Decide the next small step' : v),
          field('Finished when', t.finish, (v) => t.finish = v),
          if (t.doneAt != null)
            OutlinedButton(
                onPressed: () {
                  s.setTopicDone(t, false);
                  Navigator.pop(context);
                },
                child: const Text('Reopen'))
          else ...[
            if (s.openTopics.first != t)
              FilledButton.tonal(onPressed: _activate, child: const Text('Make this my one topic')),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: () {
                  s.setTopicDone(t, true);
                  Navigator.pop(context);
                },
                child: const Text('Finished')),
          ],
          const SizedBox(height: 24),
          for (final l in notes)
            ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l.note.substring(t.name.length + 2)),
                subtitle: Text(MaterialLocalizations.of(context).formatMediumDate(l.at))),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- Tasks

Future<Todo?> addTodo(BuildContext context, {bool work = false}) async {
  final r = await ask(context, work ? 'New work task' : 'New to-do',
      [('What needs doing?', ''), if (work) ('How many work blocks?', '1')], ok: 'Add');
  if (r == null || r.first.isEmpty) return null;
  final task = Todo(r.first, work: work, blocks: work ? (int.tryParse(r[1]) ?? 1).clamp(1, 50) : 1);
  store.state.todos.insert(0, task);
  store.changed(daysAhead);
  return task;
}

class TodoPage extends StatefulWidget {
  const TodoPage({super.key, this.tab = 0});
  final int tab; // Work, Own, Done
  @override
  State<TodoPage> createState() => _TodoPageState();
}

class _TodoPageState extends State<TodoPage> {
  late int tab = widget.tab;
  bool get work => tab == 0;

  Future<void> _edit(Todo t) async {
    final todos = store.state.todos;
    final choice = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final (id, icon, label) in [
                  ('top', Icons.vertical_align_top, 'Do this one next'),
                  ('edit', Icons.edit_outlined, 'Edit'),
                  ('move', Icons.swap_horiz, t.work ? 'Move to own' : 'Move to work'),
                  ('remove', Icons.delete_outline, 'Remove'),
                ])
                  ListTile(leading: Icon(icon), title: Text(label), onTap: () => Navigator.pop(c, id)),
              ]),
            ));
    if (choice == null || !mounted) return;
    final i = todos.indexOf(t);
    switch (choice) {
      case 'edit':
        final r = await ask(context, 'Edit', [('What needs doing?', t.text), if (t.work) ('Work blocks left', '${t.left}')]);
        if (r == null || r.first.isEmpty) return;
        final selected = store.state.pick;
        if (selected != null && selected.text == t.text && selected.kind == (t.work ? 'work' : 'own')) {
          store.state.pick = Pick(selected.kind, r.first);
        }
        t.text = r.first;
        if (t.work) t.blocks = t.worked + (int.tryParse(r[1]) ?? t.left).clamp(1, 50);
      case 'move':
        t.work = !t.work;
      case 'top':
        store.state.pick = Pick(t.work ? 'work' : 'own', t.text);
        todos
          ..removeAt(i)
          ..insert(0, t);
      case 'remove':
        todos.removeAt(i);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            persist: false,
            content: const Text('Task removed'),
            action: SnackBarAction(
                label: 'Undo',
                onPressed: () {
                  todos.insert(i.clamp(0, todos.length), t);
                  store.changed(daysAhead);
                })));
    }
    store.changed(daysAhead);
  }

  @override
  Widget build(BuildContext context) {
    final s = store.state;
    final list = work ? s.openWork : s.openTodos, blocks = s.openWork.fold(0, (n, t) => n + t.left);
    final days = s.doneDays, finished = days.fold(0, (n, d) => n + d.items.length);
    Widget row(Todo t) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        leading: Checkbox(
            value: t.doneAt != null,
            onChanged: (on) {
              s.setTodoDone(t, on!);
              if (on) HapticFeedback.mediumImpact();
              store.changed(daysAhead);
            }),
        title: Text(t.text),
        subtitle: t.work && t.doneAt == null ? Text('${t.left} ${t.left == 1 ? 'block' : 'blocks'} left') : null,
        trailing: IconButton(tooltip: 'Task options', onPressed: () => _edit(t), icon: const Icon(Icons.more_horiz)),
        onTap: () => showStaircase(context, s.stepsFor(t.work ? 'w1' : 'todo', dayOf(clock()), todo: t)));
    final header = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SegmentedButton<int>(
              expandedInsets: EdgeInsets.zero,
              showSelectedIcon: false,
              segments: [
                for (final (i, name, count) in [(0, 'Work', s.openWork.length), (1, 'Own', s.openTodos.length), (2, 'Done', finished)])
                  ButtonSegment(value: i, label: Column(mainAxisSize: MainAxisSize.min, children: [Text(name), Text('($count)')])),
              ],
              selected: {tab},
              onSelectionChanged: (v) => setState(() => tab = v.first)),
          const SizedBox(height: 16),
          if (tab == 2) Text('$finished finished in all') else ...[
          Row(children: [
            Expanded(child: FilledButton.icon(onPressed: store.speak, icon: const Icon(Icons.mic), label: const Text('Say it'))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton.tonalIcon(onPressed: () => addTodo(context, work: work), icon: const Icon(Icons.add), label: const Text('Type it'))),
          ]),
          const SizedBox(height: 10),
          Text(work
              ? '$blocks blocks planned, about ${(blocks / 5).ceil()} work days. They fill your work blocks from the top. By voice, start with "for work".'
              : 'One of these joins your evening block each day. Use the mic widget, or Menu > Say a task.'),
          ],
        ]),
      );
    final entries = tab == 2 ? <Object>[for (final d in days) ...[d, ...d.items.map((e) => e.$2)]] : list;
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 24),
      itemCount: 1 + entries.length + (tab == 2 && entries.isEmpty ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == 0) return header;
        if (entries.isEmpty) {
          return const Padding(padding: EdgeInsets.all(24), child: Text('Nothing here yet. The first one is the best one.'));
        }
        final item = entries[i - 1];
        if (tab != 2) return row(item as Todo);
        if (item is DoneDay) {
          final today = dayOf(clock());
          final label = item.day == today ? 'Today' : item.day == today - 1 ? 'Yesterday'
              : MaterialLocalizations.of(context).formatMediumDate(slotTime(item.day, 720));
          return ListTile(title: Text(label, style: Theme.of(context).textTheme.titleLarge),
              subtitle: Text('${item.items.length} done${item.minutes > 0 ? ', ${item.minutes} min of focus' : ''}'));
        }
        final (label, kind) = switch (item) {
          Todo t => (t.text, t.work ? 'Work' : 'Own'),
          Topic t => (t.name, 'Learn'),
          _ => throw StateError('Unknown finished item'),
        };
        return CheckboxListTile(
          controlAffinity: ListTileControlAffinity.leading,
          value: true, title: Text(label), subtitle: Text(kind),
          onChanged: (_) {
            if (item is Todo) s.setTodoDone(item, false);
            if (item is Topic) s.setTopicDone(item, false);
            setState(() {}); // also redraws when the page was created const
            store.changed(daysAhead);
          });
      });
  }
}
