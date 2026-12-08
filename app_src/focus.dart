import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'civ.dart';
import 'logic.dart';
import 'main.dart';
import 'staircase.dart';
import 'today.dart';
import 'town.dart';

const _green = Color(0xFF10201C), _pale = Color(0xFFE9ECEA), _sky = Color(0xFFD8EDF2);
const _suggestions = [
  'Stand up. Reach for the ceiling.', 'Drink some water.', 'Look at something far away.',
  'Walk to the end of the room and back.', 'Ten slow breaths.',
];

class FocusPage extends StatefulWidget {
  const FocusPage({super.key});
  @override
  State<FocusPage> createState() => _FocusPageState();
}

class _FocusPageState extends State<FocusPage> {
  late final AppLifecycleListener _life;
  late final Timer _tick;
  List<String> events = [];
  bool ending = false, saveFailed = false;
  StepSource? runningSteps;
  FocusRun? stepsRun;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: _read);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      store.state.expireRest();
      final f = store.state.focus, here = WidgetsBinding.instance.lifecycleState;
      if (f != null && !clock().isBefore(f.end) && (here == null || here == AppLifecycleState.resumed)) unawaited(_end());
      if (mounted) setState(() {});
    });
    unawaited(_read());
  }

  @override
  void dispose() {
    _life.dispose();
    _tick.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    final e = await store.focusEvents();
    if (mounted) setState(() => events = e);
  }

  Future<void> _end() async {
    final s = store.state, f = s.focus;
    if ((ending && !saveFailed) || (f == null && s.reward == null)) return;
    setState(() { ending = true; saveFailed = false; });
    try {
      final e = f == null ? <String>[] : await store.focusEvents();
      // A second callback or a widget Go must never end a different run.
      if (s.focus == f) {
        if (f != null) s.endFocus(e);
        await store.stopFocus();
        unawaited(HapticFeedback.heavyImpact());
      }
      if (mounted) setState(() => ending = false);
    } catch (e) {
      debugPrint('Saving round failed: $e');
      if (mounted) {
        setState(() => saveFailed = true);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not save this round. Keep the app open and try again.')));
      }
    }
  }

  void _stop() {
    unawaited(store.releaseGuard());
    unawaited(_end());
  }

  ({String habit, String label}) _task() {
    final s = store.state, previous = s.focus ?? s.reward?.run;
    if (previous != null) return (habit: previous.habit, label: previous.label);
    final p = s.current;
    return p == null ? (habit: 'w1', label: 'One small thing') : (habit: p.habit, label: s.sessionLabel(p));
  }

  Future<void> _pick() async {
    await showTaskPicker(context);
  }

  void _start() {
    final task = _task();
    events = [];
    final steps = store.state.stepsFor(task.habit, dayOf(clock()), label: task.label);
    store.state.startRound(task.habit, steps.topic?.step ?? task.label, guarded: true);
    HapticFeedback.mediumImpact();
    store.startFocus();
  }

  Widget _shield(Color color) {
    final until = store.state.shieldUntil;
    if (!store.shield || until <= clock().millisecondsSinceEpoch) return const SizedBox.shrink();
    final at = TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(until));
    return Padding(padding: const EdgeInsets.only(top: 12),
        child: Text('Instagram and Snapchat are shut until ${MaterialLocalizations.of(context).formatTimeOfDay(at, alwaysUse24HourFormat: true)}.',
            textAlign: TextAlign.center, style: TextStyle(color: color)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: store, builder: (context, _) {
    final s = store.state, reward = s.reward;
    final f = s.focus ?? (ending ? reward?.run : null), rest = s.rest;
    if (f == null && reward != null) {
      return ResultPage(reward.run, reward.log, reward.before, result: reward,
          onBreak: () => unawaited(store.takeBreak()), onDone: () => unawaited(store.doneFocus()));
    }
    final onBreak = f == null && rest != null;
    final round = f?.round ?? rest?.nextRound ?? 1;
    final now = clock(), task = _task();
    if (f != stepsRun) {
      stepsRun = f;
      runningSteps = f == null ? null : s.stepsFor(f.habit, dayOf(f.start), label: f.task ?? f.label);
    }
    final steps = runningSteps ?? s.stepsFor(task.habit, dayOf(now), label: task.label);
    final current = steps.current;
    final left = max(0, (f?.end ?? rest?.until ?? now).difference(now).inSeconds);
    final t = f == null || s.focus == null ? null : splitSession(f.start, now, events);
    final w = t == null ? s.world : s.previewFocus(t.away.inMinutes, t.open.inMinutes);
    final color = onBreak ? ink : _pale;
    final big = FilledButton.styleFrom(backgroundColor: yellow, foregroundColor: ink, minimumSize: const Size.fromHeight(64));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) { if (!didPop && f == null && !onBreak) store.closeFocus(); },
      child: Scaffold(backgroundColor: onBreak ? _sky : _green, body: SafeArea(child: LayoutBuilder(builder: (context, box) =>
        SingleChildScrollView(child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight, minWidth: box.maxWidth),
          child: Padding(padding: const EdgeInsets.all(24),
            child: DefaultTextStyle.merge(style: TextStyle(color: color, fontSize: 17, height: 1.35), textAlign: TextAlign.center,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (f == null && !onBreak) Align(alignment: Alignment.centerRight, child: IconButton(
                    tooltip: 'Close focus', onPressed: store.closeFocus, icon: Icon(Icons.close, color: color))),
                if (!onBreak) TextButton(onPressed: _pick,
                    child: Text(steps.topic?.name ?? f?.label ?? task.label, textAlign: TextAlign.center,
                        style: const TextStyle(fontFamily: condensed, fontWeight: FontWeight.w700, fontSize: 24, color: _pale))),
                if (!onBreak && f == null) TextButton(onPressed: _pick, child: const Text('Choose task', style: TextStyle(color: _pale))),
                if (!onBreak) TextButton(onPressed: () => showStaircase(context, steps), child: const Text('Steps', style: TextStyle(color: _pale))),
                if (!onBreak && current != null && !steps.readOnly) ...[
                  Text('Now: ${current.title}'),
                  if (current.where.isNotEmpty) Text(current.where, style: const TextStyle(fontSize: 15)),
                  TextButton(onPressed: () => tickStep(context, steps, current, true),
                    child: const Text('Done, next step', style: TextStyle(color: _pale))),
                ],
                if (onBreak) Text(left == 0 ? 'Ready when you are' : 'Break. You earned it.',
                    style: const TextStyle(fontFamily: condensed, fontWeight: FontWeight.w700, fontSize: 28)),
                const SizedBox(height: 20),
                if (f == null && !onBreak)
                  Center(child: SizedBox.square(dimension: min(220, box.maxWidth - 48), child: const TreasureImage('chest')))
                else
                  Center(child: SizedBox.square(dimension: min(260, box.maxWidth - 60),
                    child: Stack(fit: StackFit.expand, children: [
                      CircularProgressIndicator(value: (left / ((f?.minutes ?? rest!.minutes) * 60)).clamp(0, 1).toDouble(),
                          strokeWidth: 12, color: onBreak ? const Color(0xFF438875) : yellow,
                          backgroundColor: onBreak ? const Color(0xFFBDDAE1) : const Color(0xFF29423B)),
                      Padding(padding: const EdgeInsets.all(48), child: onBreak || w.site == null
                          ? Stack(fit: StackFit.expand, children: [
                              Image.asset('assets/robots/starter.png', excludeFromSemantics: true,
                                  errorBuilder: (_, _, _) => Icon(Icons.smart_toy_outlined, size: 80, color: color)),
                              if (!onBreak) Align(alignment: Alignment.bottomRight, child: Icon(Icons.handyman_outlined, color: color, size: 32)),
                            ])
                          : w.site!.building == null ? UpgradeImage(upgradeFor(w.site!.id).sprite)
                          : BuildingImage(w.site!.building! ~/ 4, w.site!.building! % 4, w.progress)),
                    ]))),
                const SizedBox(height: 20),
                if (f == null || f.guarded)
                  _Rounds(round, completed: onBreak ? (round == 1 ? 4 : round - 1) : round - 1, color: color),
                if (f != null) ...[
                  if (s.site == null) const Text('The builders save their strength for your next choice.'),
                  if (f.guarded) Center(child: SizedBox.square(dimension: 64, child: TreasureImage(f.round == 4 ? 'gold' : 'chest'))),
                  Text('${(left / 60).ceil()} min left', style: const TextStyle(fontFamily: condensed, fontWeight: FontWeight.w700, fontSize: 34)),
                  const SizedBox(height: 10),
                  Text(events.any((e) => e.endsWith('out'))
                      ? 'You came back. That is the skill. Screen off, face down, carry on.'
                      : 'Switch the screen off and put me face down. The robots build twice as fast while you are away.'),
                  if (f.guarded) _shield(yellow),
                  const SizedBox(height: 20),
                  if (saveFailed)
                    TextButton(onPressed: _end, child: const Text('Retry saving session', style: TextStyle(color: _pale)))
                  else if (f.guarded)
                    _HoldStop(onStop: ending ? null : _stop)
                  else
                    TextButton(onPressed: ending ? null : _stop,
                        child: const Text('Stop here and keep what I built', style: TextStyle(color: _pale))),
                ] else if (onBreak) ...[
                  if (left > 0) Text('${(left / 60).ceil()} min left'),
                  const SizedBox(height: 20),
                  Text(_suggestions[(s.sessions.length - 1).clamp(0, 1 << 30) % _suggestions.length]),
                  _shield(const Color(0xFF285D50)),
                  const SizedBox(height: 24),
                  FilledButton(style: big, onPressed: _start, child: Text('Start round $round')),
                  TextButton(onPressed: store.doneFocus, child: const Text('Done for now', style: TextStyle(color: ink))),
                ] else ...[
                  const Text('Instagram, Snapchat and notifications stay out until you are done.'),
                  if (!store.shield) _access('Keep Instagram and Snapchat out', store.openShieldSettings),
                  if (!store.quiet) _access('Quiet notifications; calls and alarms still ring', store.openQuietSettings),
                  const SizedBox(height: 20),
                  Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                    for (final minutes in [10, 25, 50])
                      ChoiceChip(label: Text('$minutes / ${shortBreak(minutes)}'), selected: s.focusMinutes == minutes,
                          onSelected: (_) { s.focusMinutes = minutes; store.changed(0); }),
                  ]),
                  const SizedBox(height: 24),
                  FilledButton(style: big, onPressed: _start, child: Text('Start round $round')),
                  const SizedBox(height: 12),
                  const Text('Finish a round to open the chest.', style: TextStyle(fontSize: 14)),
                ],
              ]))))
        )))),
    );
  });

  Widget _access(String text, VoidCallback setup) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(children: [
        Expanded(child: Text(text, textAlign: TextAlign.start, style: const TextStyle(fontSize: 14))),
        TextButton(onPressed: setup, child: const Text('Set up', style: TextStyle(color: yellow))),
      ]));
}

class _HoldStop extends StatefulWidget {
  const _HoldStop({required this.onStop});
  final VoidCallback? onStop;
  @override
  State<_HoldStop> createState() => _HoldStopState();
}

class _HoldStopState extends State<_HoldStop> with SingleTickerProviderStateMixin {
  late final AnimationController _hold = AnimationController(vsync: this,
      duration: const Duration(seconds: 3), animationBehavior: AnimationBehavior.preserve)
    ..addStatusListener((status) { if (status == AnimationStatus.completed) widget.onStop?.call(); });
  int? _pointer;
  Offset _down = Offset.zero;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onInactive: () { _pointer = null; _hold.reset(); });
  }

  @override
  void dispose() { _life.dispose(); _hold.dispose(); super.dispose(); }

  void _explain() => ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Hold for 3 seconds to stop. Everything you built stays.')));

  Future<void> _confirm() async {
    final stop = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Stop Focus mode?'),
      content: const Text('Keep what you built and let apps and notifications back in.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep going')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Stop now')),
      ]));
    if (stop == true && mounted) widget.onStop?.call();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true, enabled: widget.onStop != null, label: 'Hold to stop',
    hint: 'Hold for 3 seconds, or long press to confirm',
    onTap: widget.onStop == null ? null : _explain,
    onLongPress: widget.onStop == null ? null : _confirm,
    child: ExcludeSemantics(child: Listener(
      onPointerDown: (e) {
        if (widget.onStop == null || _pointer != null) return;
        _pointer = e.pointer;
        _down = e.localPosition;
        _hold.forward(from: 0);
      },
      onPointerMove: (e) {
        if (_pointer == e.pointer && (e.localPosition - _down).distance > 18) {
          _pointer = null;
          _hold.reset();
        }
      },
      onPointerUp: (e) {
        if (_pointer != e.pointer) return;
        _pointer = null;
        if (!_hold.isCompleted) { _hold.reset(); _explain(); }
      },
      onPointerCancel: (e) { if (_pointer == e.pointer) { _pointer = null; _hold.reset(); } },
      child: Container(color: Colors.transparent, padding: const EdgeInsets.all(12),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox.square(dimension: 40, child: AnimatedBuilder(animation: _hold,
            builder: (_, _) => CircularProgressIndicator(value: _hold.value, color: yellow,
                backgroundColor: Colors.white24))),
          const SizedBox(width: 12),
          const Flexible(child: Text('Hold to stop', style: TextStyle(color: _pale))),
        ])),
    )));
}

class _Rounds extends StatelessWidget {
  const _Rounds(this.round, {required this.completed, required this.color});
  final int round, completed;
  final Color color;
  @override
  Widget build(BuildContext context) => Semantics(label: 'Round $round of 4', child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
    for (var i = 1; i <= 4; i++) Container(width: 12, height: 12, margin: const EdgeInsets.all(6),
        decoration: BoxDecoration(shape: BoxShape.circle, color: i <= completed ? yellow : Colors.transparent,
            border: Border.all(color: i == round ? yellow : color, width: 2))),
  ]));
}

class ResultPage extends StatelessWidget {
  const ResultPage(this.run, this.log, this.before, {super.key, this.result, this.onBreak, this.onDone});
  final FocusRun run;
  final FocusLog? log;
  final int before;
  final FocusResult? result;
  final VoidCallback? onBreak, onDone;

  @override
  Widget build(BuildContext context) {
    final s = store.state, w = s.world, text = Theme.of(context).textTheme;
    final full = run.guarded && (result?.full ?? false), prize = run.guarded ? result?.prize : null;
    final treasure = treasures.where((t) => t.id == prize).firstOrNull;
    final finished = result?.finishedSite == null ? null : BuildSite(result!.finishedSite!, 0, 0);
    final target = finished ?? s.site, building = target?.building;
    final Widget picture = building != null ? BuildingImage(building ~/ 4, building % 4, finished == null ? w.progress : 1)
        : target != null ? UpgradeImage(upgradeFor(target.id).sprite)
        : Image.asset('assets/robots/starter.png', excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const Icon(Icons.smart_toy_outlined, size: 80, color: ink));
    final title = finished != null ? '${finished.name} finished'
        : result?.cleared == true ? 'All clear. Everyone saw what you did.'
        : log == null ? (full ? 'Round finished' : 'That was a short one')
        : s.site == null ? (w.complete ? 'The city is humming' : 'The builders are ready for your next choice')
        : '${w.name} is ${(w.progress * 100).round()}% built';
    final h = s.habits.where((h) => h.id == run.habit).firstOrNull;
    final unfinished = h != null && (isWork(h.id) ? s.openWork.any((t) => t.text == run.label)
        : h.id == 'todo' ? s.openTodos.any((t) => t.text == run.label)
        : h.id == 'learn' ? s.openTopics.any((t) => t.name == run.task || t.step == run.label || t.steps.any((step) => step.title == run.label)) && !s.handled(h.id, dayOf(clock()))
        : !s.handled(h.id, dayOf(clock())));
    final button = FilledButton.styleFrom(minimumSize: const Size.fromHeight(60), backgroundColor: ink, foregroundColor: Colors.white);
    void leave() { if (onDone != null) { onDone!(); } else { Navigator.maybePop(context); } }
    Future<void> done() async {
      if (isWork(h!.id)) {
        s.finishWork(run.label);
        store.changed(daysAhead);
      } else if (h.id == 'todo') {
        final i = s.openTodos.indexWhere((t) => t.text == run.label);
        if (i >= 0) s.complete(h, 'full', target: Pick('own', run.label));
        store.changed(daysAhead);
      } else {
        await finish(context, h, 'full', target: h.id == 'learn' && run.task != null ? Pick('learn', run.task!) : null);
      }
      if (!full && context.mounted) leave();
    }

    return PopScope(canPop: onDone == null, onPopInvokedWithResult: (didPop, _) { if (!didPop) leave(); },
      child: Scaffold(backgroundColor: yellow, body: SafeArea(child: Center(child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: DefaultTextStyle.merge(style: const TextStyle(color: ink, fontSize: 18, height: 1.35), textAlign: TextAlign.center,
          child: TweenAnimationBuilder<double>(
            key: ValueKey(run.start), tween: Tween(begin: prize == null || MediaQuery.disableAnimationsOf(context) ? 1 : 0, end: 1),
            duration: Duration(milliseconds: prize == null || MediaQuery.disableAnimationsOf(context) ? 0 : 1200),
            builder: (_, v, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (prize != null) ...[
              Center(child: SizedBox.square(dimension: 200, child: Stack(fit: StackFit.expand, children: [
                  Transform.translate(offset: Offset(v < 0.45 ? sin(v * pi * 18) * 8 : 0, 0),
                      child: TreasureImage(run.round == 4 ? (v < 0.45 ? 'gold' : 'gold_open') : (v < 0.45 ? 'chest' : 'chest_open'))),
                  if (v > 0.45) Transform.translate(offset: Offset(0, -35 * ((v - 0.45) / 0.55)),
                      child: Transform.scale(scale: ((v - 0.45) / 0.55).clamp(0, 1).toDouble(), child: Padding(
                          padding: const EdgeInsets.all(36), child: treasure != null ? TreasureImage(treasure.id) : const Icon(Icons.view_module, size: 80, color: ink)))),
                ]))),
              Opacity(opacity: v < 0.45 ? 0 : 1, child: Column(children: [
                Text(treasure?.name ?? 'A crate of bricks', style: text.headlineMedium?.copyWith(color: ink)),
                if (treasure != null) Center(child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(color: _green, borderRadius: BorderRadius.circular(8)),
                    child: Text(treasure.rarity, style: TextStyle(color: rarityColor(treasure.rarity)))))
                else const Text('Worth 10 more minutes of focus'),
              ])),
              const SizedBox(height: 16),
            ] else if (run.guarded) ...[
              Text(full ? 'Too much of that round was in other apps.' : 'The chest waits for a full round.'),
              const SizedBox(height: 16),
            ],
            Opacity(opacity: v < 0.8 ? 0 : 1, child: IgnorePointer(ignoring: v < 0.8, child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: TweenAnimationBuilder<double>(
                tween: Tween(begin: prize != null || MediaQuery.disableAnimationsOf(context) ? 1 : 0.4, end: 1),
                duration: Duration(milliseconds: prize != null || MediaQuery.disableAnimationsOf(context) ? 0 : 700), curve: Curves.elasticOut,
                builder: (_, v, child) => Transform.scale(scale: v, alignment: Alignment.bottomCenter, child: child),
                child: SizedBox.square(dimension: prize == null ? 220 : 130, child: picture))),
            const SizedBox(height: 20),
            Text(title, style: text.displaySmall?.copyWith(color: ink)),
            const SizedBox(height: 10),
            if (finished != null && result?.cleared == true) const Text('All clear. Everyone saw what you did.'),
            if ((result?.earnedStars ?? 0) > 0) Text('+${result!.earnedStars} ${result!.earnedStars == 1 ? 'star' : 'stars'}'),
            if ((result?.work ?? 0) > 0) Text('${duration(s.focusFor(result!.work))} of building done.'),
            if (log == null) const Text('Nothing lost. Starting is the heavy part.')
            else Text('${names[max(0, s.sessions.length - 1) % names.length]} moved in to see it.'
                '${log!.away > 0 ? ' You were away from the phone for ${log!.away} min.' : ''}'),
            const SizedBox(height: 28),
            if (unfinished) ...[
              Text('${run.label}: finished?'),
              const SizedBox(height: 12),
              FilledButton(style: button, onPressed: done, child: Text(h.id == 'learn' ? 'Yes, set the next step' : 'Yes, finished')),
              if (!full) TextButton(onPressed: leave, child: const Text('Not yet', style: TextStyle(color: ink, fontSize: 18))),
              const SizedBox(height: 12),
            ],
            if (full) ...[
              FilledButton(style: button, onPressed: onBreak, child: Text('Take a break, ${run.breakMinutes} min')),
              TextButton(onPressed: leave, child: const Text('Done for now', style: TextStyle(color: ink))),
            ] else if (!unfinished)
              FilledButton(style: button, onPressed: leave, child: const Text('See the town')),
            ]))),
          ]))),
      )))),
    );
  }
}
