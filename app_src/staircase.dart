import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'home.dart';
import 'logic.dart';
import 'main.dart';
import 'pages.dart';
import 'today.dart';

Future<void> showStaircase(BuildContext context, StepSource source) => showModalBottomSheet<void>(
    context: context, isScrollControlled: true, useSafeArea: true,
    builder: (_) => SizedBox(height: MediaQuery.sizeOf(context).height, child: StaircasePage(source)));

Future<void> tickStep(BuildContext context, StepSource source, TaskStep step, bool done) async {
  if (source.isTestStep(step)) {
    final result = await ask(context, '${step.title} · Week ${source.week}',
        [('This week’s result', store.state.testResults['${source.week}|${step.title}'] ?? '')]);
    if (result == null) return;
    source.state.setTestResult(source.week, step.title, result.first);
    if (result.first.isNotEmpty && !step.done) HapticFeedback.lightImpact();
  } else {
    source.setDone(step, done);
    if (done && !source.readOnly) HapticFeedback.lightImpact();
  }
  store.changed(0);
  if (!context.mounted || !source.claimFinishQuestion()) return;
  store.changed(0); // Remember the question before showing it, including dismissal.
  if (!MediaQuery.disableAnimationsOf(context)) await Future<void>.delayed(const Duration(milliseconds: 620));
  if (!context.mounted) return;
  final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
    title: const Text('All steps done. Is the task finished?'),
    content: Text(source.name), actions: [
      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('More to do')),
      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Finished')),
    ]));
  if (yes == true) { source.finish(); store.changed(daysAhead); }
}

class StaircasePage extends StatefulWidget {
  const StaircasePage(this.source, {super.key});
  final StepSource source;
  @override
  State<StaircasePage> createState() => _StaircasePageState();
}

class _StaircasePageState extends State<StaircasePage> {
  late final first = TextEditingController(text: source.steps.isEmpty ? source.topic?.step : null);
  int stuck = 0;
  bool busy = false;
  StepSource get source => widget.source;
  @override
  void dispose() { first.dispose(); super.dispose(); }

  void _addFirst() {
    if (first.text.trim().isEmpty) return;
    source.steps.add(TaskStep(first.text.trim()));
    first.clear();
    store.changed(0);
  }

  Future<void> _stuck() async {
    final step = source.current;
    if (step == null) return;
    final choice = stuck++ % 4;
    if (choice == 2 && !source.readOnly) {
      final piece = await ask(context, 'Make the step smaller', [('Smaller first piece', ''), ('Where to start (optional)', '')]);
      if (piece == null || piece.first.isEmpty) return;
      source.insertBefore(step, TaskStep(piece.first, piece[1]));
      store.changed(0);
    } else {
      await showDialog<void>(context: context, builder: (c) => AlertDialog(
        content: Text(const ['Do only two minutes of it.', 'Say out loud what is in the way.',
          'Make the step smaller', 'Ask someone, then do the next step.'][choice]),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Okay'))]));
    }
  }

  Future<void> _tick(TaskStep step) async {
    if (busy) return;
    setState(() => busy = true);
    await tickStep(context, source, step, true);
    if (mounted) setState(() => busy = false);
  }

  void _go() {
    final s = source.state;
    if (s.focus != null) { Navigator.pop(context); return; }
    final h = s.habits.where((h) => h.id == source.habit).firstOrNull;
    if (h == null) return;
    if (timed(h)) {
      s.pick = s.choice(h, label: source.todo?.text ?? source.topic?.name);
      if (s.rest != null || s.reward?.run.guarded == true) { store.openFocus(); }
      else {
        s.startRound(h.id, source.todo?.text ?? source.topic?.step ?? s.task(h, source.day)!);
        store.startFocus();
      }
      Navigator.popUntil(context, (r) => r.isFirst);
    } else {
      final page = source.isTests ? const TestsPage() : detailsFor(h, source.day);
      if (page != null) { open(context, page); }
      else { finish(context, h, 'full'); }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis), leading: IconButton(
      tooltip: 'Close steps', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))),
    body: SafeArea(child: ListenableBuilder(listenable: store, builder: (context, _) {
      final steps = source.steps, current = source.current;
      return ListView(padding: EdgeInsets.zero, children: [
        StairScene(steps: steps, current: source.currentIndex),
        Padding(padding: const EdgeInsets.all(24), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (steps.isEmpty && source.editable) ...[
          Text('What is the first tiny thing? Two minutes at most.', style: Theme.of(context).textTheme.headlineSmall),
          TextField(controller: first, textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'First step'), onSubmitted: (_) => _addFirst()),
          FilledButton(onPressed: _addFirst, child: const Text('Add a step')),
        ] else if (current != null) ...[
          if (source.isTests) Text('${source.testGroup(source.currentIndex)} · Week ${source.week}'),
          Text(current.title, style: Theme.of(context).textTheme.headlineSmall),
          if (current.where.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(current.where, style: const TextStyle(fontSize: 17, height: 1.4))),
          const SizedBox(height: 20),
          if (!source.readOnly) FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(60)),
            onPressed: busy ? null : () => _tick(current),
            child: Text(source.isTestStep(current) ? 'Write this week’s result' : 'Done, next step')),
        ] else ...[
          Text('All steps done.', style: Theme.of(context).textTheme.headlineSmall),
          const Text('You can rest here, or open the checklist.'),
        ],
          const SizedBox(height: 8),
          Wrap(alignment: WrapAlignment.spaceBetween, children: [
            if (current != null) ...[
              TextButton(onPressed: _go, child: Text(source.habit == 'learn' || source.habit == 'todo' || isWork(source.habit)
                  ? 'Go' : 'Open it')),
              TextButton(onPressed: _stuck, child: const Text("I'm stuck")),
            ],
            TextButton(onPressed: () => open(context, AllStepsPage(source)), child: const Text('All steps')),
          ]),
        ])),
      ]);
    })));
}

class AllStepsPage extends StatefulWidget {
  const AllStepsPage(this.source, {super.key});
  final StepSource source;
  @override
  State<AllStepsPage> createState() => _AllStepsPageState();
}

class _AllStepsPageState extends State<AllStepsPage> {
  final title = TextEditingController(), where = TextEditingController();
  final inputFocus = FocusNode();
  StepSource get source => widget.source;
  @override
  void dispose() { title.dispose(); where.dispose(); inputFocus.dispose(); super.dispose(); }

  Future<void> _edit(TaskStep step) async {
    final result = await ask(context, 'Edit step', [('What to do', step.title), ('Where to start (optional)', step.where)]);
    if (result == null || result.first.isEmpty) return;
    step..title = result.first..where = result[1];
    store.changed(0);
  }

  void _remove(TaskStep step) {
    final list = source.listFor(step);
    if (list == null) return;
    final index = list.indexOf(step), done = step.done;
    if (done) source.setDone(step, false);
    list.removeAt(index);
    if (source.steps.isEmpty && source.topic != null) source.topic!.step = '';
    store.changed(0);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(persist: false, content: const Text('Step removed'),
      action: SnackBarAction(label: 'Undo', onPressed: () {
        list.insert(index.clamp(0, list.length), step);
        if (done) source.setDone(step, true);
        store.changed(0);
      })));
  }

  Widget _row(TaskStep step, int i) => Column(
    key: source.canEdit(step) ? ObjectKey(step) : ValueKey(step.title),
    children: [
      if (source.isTests && source.startsTestGroup(i))
        Padding(padding: const EdgeInsets.all(16), child: Text(source.testGroup(i), style: Theme.of(context).textTheme.titleMedium)),
      CheckboxListTile(controlAffinity: ListTileControlAffinity.leading,
        value: step.done,
        onChanged: source.readOnly ? null : (done) => tickStep(context, source, step, done!),
        title: Text(step.title), subtitle: Text([
          step.where, if (source.isTestStep(step)) source.state.testResults['${source.week}|${step.title}'] ?? '',
        ].where((s) => s.isNotEmpty).join('\n'))),
      if (source.canEdit(step)) Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        TextButton(onPressed: () => _edit(step), child: const Text('Edit')),
        IconButton(tooltip: 'Remove step', onPressed: () => _remove(step), icon: const Icon(Icons.delete_outline)),
        if (source.editable) ReorderableDragStartListener(index: i,
          child: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.drag_handle))),
      ]),
    ]);

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('All steps')),
    body: SafeArea(child: ListenableBuilder(listenable: store, builder: (context, _) {
      final steps = source.steps;
      return ReorderableListView(
        buildDefaultDragHandles: false, padding: const EdgeInsets.only(bottom: 24),
        onReorderItem: (old, next) {
          if (!source.editable) return;
          source.steps.insert(next, source.steps.removeAt(old));
          store.changed(0);
        },
        footer: !source.editable ? null : Padding(padding: const EdgeInsets.all(24), child: Column(children: [
          TextField(controller: title, focusNode: inputFocus, textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Add a step'), onSubmitted: (_) => _add()),
          TextField(controller: where, decoration: const InputDecoration(labelText: 'Where to start (optional)')),
          TextButton(onPressed: _add, child: const Text('Add a step')),
        ])),
        children: [for (final (i, step) in steps.indexed) _row(step, i)],
      );
    })));

  void _add() {
    if (title.text.trim().isEmpty) return;
    source.steps.add(TaskStep(title.text.trim(), where.text.trim()));
    title.clear(); where.clear(); inputFocus.requestFocus();
    store.changed(0);
  }
}

/// Seven blocks at most; the camera follows the hopping robot and can be dragged.
class StairScene extends StatefulWidget {
  const StairScene({super.key, required this.steps, required this.current});
  final List<TaskStep> steps;
  final int current;
  @override
  State<StairScene> createState() => _StairSceneState();
}

class _StairSceneState extends State<StairScene> with SingleTickerProviderStateMixin {
  late final animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  double from = -1, target = -1, pan = 0;
  bool started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!started) { started = true; _move(opening: true); }
    if (MediaQuery.disableAnimationsOf(context)) animation.value = 1;
  }
  @override
  void didUpdateWidget(StairScene old) {
    super.didUpdateWidget(old);
    if (widget.current != old.current || target != _target) _move();
  }
  double get _target => widget.steps.isEmpty ? -1 : min(widget.current, widget.steps.length - 1).toDouble();
  void _move({bool opening = false}) {
    from = opening ? -1 : target;
    target = _target; pan = 0;
    animation.duration = Duration(milliseconds: opening ? 1150 : 560);
    if (MediaQuery.disableAnimationsOf(context)) { animation.value = 1; }
    else { animation.forward(from: 0); }
  }
  @override
  void dispose() { animation.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Semantics(
    label: '${widget.steps.where((s) => s.done).length} of ${widget.steps.length} done. Staircase',
    child: SizedBox(height: MediaQuery.sizeOf(context).height < 620 ? 140 : 340, child: GestureDetector(
      onHorizontalDragUpdate: (d) => setState(() => pan = (pan - d.delta.dx / 40).clamp(-widget.steps.length.toDouble(), widget.steps.length.toDouble())),
      child: AnimatedBuilder(animation: animation, builder: (context, _) {
        final hops = max(1, (target - from).abs().ceil()), raw = animation.value * hops;
        final hop = animation.isCompleted ? 1.0 : raw % 1;
        final index = animation.isCompleted ? target : from + (target - from).sign * (raw.floor() + Curves.easeInOut.transform(hop));
        final camera = (index + pan).clamp(0, max(0, widget.steps.length - 1)).toDouble();
        return LayoutBuilder(builder: (context, box) {
          final g = StairGeometry(box.biggest), x = g.x(index, camera);
          final y = g.y(index, camera) - sin(hop * pi) * (animation.isCompleted ? 0 : g.rise * 1.1);
          final robot = g.stride * 1.15;
          final squash = !animation.isCompleted && (hop < 0.15 || hop > 0.85) ? 0.85 : 1.0;
          return ClipRect(child: Stack(children: [
            Positioned.fill(child: CustomPaint(painter: _StairsPainter(widget.steps, camera, hop,
                !animation.isCompleted, widget.current >= widget.steps.length && widget.steps.isNotEmpty))),
            if (x > -robot && x < box.maxWidth + robot) Positioned(left: x - robot / 2, top: y - robot,
              child: Transform.scale(scaleY: squash, alignment: Alignment.bottomCenter,
                // The art walks down-left; mirrored it climbs
                child: Transform.flip(flipX: true, child: Image.asset('assets/robots/starter.png', width: robot, height: robot,
                  excludeFromSemantics: true, errorBuilder: (_, _, _) => Icon(Icons.smart_toy, size: robot * 0.8, color: const Color(0xFF438875)))))),
          ]));
        });
      }),
    )));
}

/// Where things stand: the current step a little left of the middle, so the way ahead shows.
class StairGeometry {
  StairGeometry(this.size);
  final Size size;
  double get stride => min(size.width / 4.6, size.height / 3.4);
  double get rise => stride * 0.5;
  double x(double i, double camera) => size.width * 0.36 + (i - camera) * stride;
  double y(double i, double camera) => size.height * 0.66 - (i - camera) * rise;
}

class _StairsPainter extends CustomPainter {
  _StairsPainter(this.steps, this.camera, this.hop, this.moving, this.finished);
  final List<TaskStep> steps;
  final double camera, hop;
  final bool moving, finished;
  @override
  void paint(Canvas canvas, Size size) {
    final g = StairGeometry(size), w = g.stride, paint = Paint();
    void polygon(List<Offset> points, Color color) => canvas.drawPath(Path()..addPolygon(points, true), paint..color = color);
    canvas.drawRect(Offset.zero & size, Paint()
      ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Color(0xFF58B4E8), Color(0xFFCDEBF7)]).createShader(Offset.zero & size));
    // Block clouds drift past as the robot climbs
    for (final (cx, cy, s) in const [(0.12, 0.14, 1.0), (0.52, 0.08, 0.7), (0.86, 0.24, 0.85)]) {
      final x = (size.width * cx - camera * 14) % (size.width + w) - w / 2, y = size.height * cy;
      for (final (dx, dy, bw) in const [(0.0, 0.0, 0.9), (0.2, -0.16, 0.45)]) {
        canvas.drawRect(Rect.fromLTWH(x + dx * w * s, y + dy * w * s, bw * w * s, 0.18 * w * s), paint..color = const Color(0xE6FFFFFF));
      }
    }
    final ground = size.height * 0.88;
    canvas.drawRect(Rect.fromLTRB(0, ground, size.width, size.height), paint..color = const Color(0xFF7DBB4F));
    Path block(double x, double y) => Path()
      ..addPolygon([Offset(x - w / 2, y), Offset(x, y - w / 4), Offset(x + w / 2, y), Offset(x, y + w / 4)], true);
    if (steps.isEmpty) {
      for (var i = 0; i < 4; i++) {
        canvas.drawPath(block(g.x(i.toDouble(), 0), g.y(i.toDouble(), 0)), Paint()
          ..color = const Color(0x99FFFFFF)..style = PaintingStyle.stroke..strokeWidth = 2);
      }
      return;
    }
    final first = (camera.round() - 3).clamp(0, steps.length - 1), last = min(steps.length - 1, camera.round() + 3);
    for (var i = last; i >= first; i--) {
      final x = g.x(i.toDouble(), camera), y = g.y(i.toDouble(), camera), gold = steps[i].done;
      final a = Offset(x - w / 2, y), d = Offset(x, y + w / 4), c = Offset(x + w / 2, y);
      final foot = max(ground + w / 8, y + w / 2), lip = w * 0.12;
      final left = gold ? const Color(0xFFD9A021) : const Color(0xFFA5734A), right = gold ? const Color(0xFFB07C12) : const Color(0xFF7F5737);
      polygon([a, d, Offset(x, foot + w / 4), Offset(x - w / 2, foot)], left);
      polygon([d, c, Offset(x + w / 2, foot), Offset(x, foot + w / 4)], right);
      final top = gold ? const Color(0xFFFFD60A) : const Color(0xFF7DBB4F);
      if (!gold) {
        polygon([a, d, d + Offset(0, lip), a + Offset(0, lip)], const Color(0xFF69A341));
        polygon([d, c, c + Offset(0, lip), d + Offset(0, lip)], const Color(0xFF548735));
      }
      canvas.drawPath(block(x, y), paint..color = top);
      final number = TextPainter(textDirection: TextDirection.ltr, text: TextSpan(text: '${i + 1}',
          style: TextStyle(fontFamily: condensed, fontWeight: FontWeight.w700, fontSize: w * 0.26, color: const Color(0xCCFFFFFF))))..layout();
      number.paint(canvas, Offset(x - w / 4 - number.width / 2, y + w * 0.28));
      number.dispose();
      if (i == steps.length - 1) {
        final base = Offset(x + w * 0.26, y), up = finished ? (moving ? hop : 1.0) : 0.35;
        canvas.drawRect(Rect.fromLTWH(base.dx - 2, base.dy - w * 0.95, 4, w * 0.95), paint..color = const Color(0xFF5B4630));
        final flag = base - Offset(0, w * (0.32 + 0.6 * up));
        polygon([flag, flag + Offset(w * 0.42, w * 0.13), flag + Offset(0, w * 0.27)], const Color(0xFFFF4B14));
      }
    }
    if (moving && hop > 0.8) {
      final x = g.x(camera, camera), y = g.y(camera, camera);
      for (var i = 0; i < 6; i++) {
        canvas.drawRect(Rect.fromLTWH(x + (i - 2.5) * (hop - 0.8) * w, y - sin(i + hop) * w * 0.1, w * 0.07, w * 0.07),
            paint..color = const Color(0xFFFFE9A8));
      }
    }
  }
  @override
  bool shouldRepaint(_StairsPainter old) => true;
}
