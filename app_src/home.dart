import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'civ.dart';
import 'focus.dart';
import 'logic.dart';
import 'main.dart';
import 'pages.dart';
import 'staircase.dart';
import 'today.dart';
import 'town.dart';

/// Cards that are worked on with the timer. The rest are simply done.
bool timed(Habit h) => isWork(h.id) || h.id == 'learn' || h.id == 'todo';

/// The whole app at rest: the town, one thing to do, one button.
class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  late final AppLifecycleListener _life;
  late final Timer _tick;
  final _scene = GlobalKey();
  Timer? _snap;
  bool celebrating = false;
  bool buildMode = false;
  bool treasureTab = false;
  bool choicesOpen = true;
  String choiceKey = '';
  int? selected;
  int focusRequest = 0;

  void _select(int i) => setState(() { selected = i; focusRequest++; });

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: _resume);
    _tick = Timer.periodic(const Duration(minutes: 1), (_) => store.changed(0));
    store.addListener(_onStore);
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeGo());
    WidgetsBinding.instance.addPostFrameCallback((_) => _celebrateAge());
    WidgetsBinding.instance.addPostFrameCallback((_) => _restored());
  }

  @override
  void dispose() {
    _life.dispose();
    _tick.cancel();
    _snap?.cancel();
    store.removeListener(_onStore);
    super.dispose();
  }

  Future<void> _resume() async {
    await store.refresh();
    _restored();
    await _takeGo();
  }

  void _restored() {
    if (!mounted || !store.restored) return;
    store.restored = false;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('We had to restore an earlier village.')));
  }

  /// The widget's button opens the app straight into a session.
  Future<void> _takeGo() async {
    final request = await store.takeGo();
    if (request == null || !mounted) return;
    Navigator.popUntil(context, (r) => r.isFirst);
    if (store.state.focus != null) return;
    if (store.state.rest != null || store.state.reward?.run.guarded == true) {
      store.openFocus();
      return;
    }
    final p = store.state.current;
    final h = p == null ? null : store.state.habits.where((h) => h.id == p.habit).firstOrNull;
    if (h != null) _go(h, minutes: request.minutes, fire: request.fire);
  }

  void _onStore() {
    if (!mounted) return;
    setState(() { if (store.state.focus != null) { buildMode = false; selected = null; } });
    _snap?.cancel();
    _snap = Timer(const Duration(seconds: 1), _updateWidget);
    _celebrateAge();
  }

  Future<void> _celebrateAge() async {
    final s = store.state, age = s.world.age;
    if (celebrating || age <= s.seenAge || s.focus != null || s.reward != null || store.focusScreen || ModalRoute.of(context)?.isCurrent != true) return;
    celebrating = true;
    s.seenAge = age;
    store.changed(0);
    await showDialog<void>(context: context, builder: (_) => AgeDialog(age));
    celebrating = false;
  }

  void _ageSheet() {
    showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true,
      builder: (c) => SafeArea(child: ListenableBuilder(listenable: store, builder: (context, _) {
        final s = store.state, w = s.world;
        return SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(ages[w.age].name, style: Theme.of(context).textTheme.headlineSmall),
            Text('${w.finished} buildings stand${s.character == null ? '' : ' · ${s.character}'}'),
            const SizedBox(height: 12),
            if (s.site != null) ...[
              Text('${s.site!.name}: ${duration(s.focusFor(s.site!.left))} of focus left'),
              if (s.trouble == null) const Text('The builders are sitting down until you start.'),
              if (s.trouble != null) Text(troublePanels[s.trouble!]),
              const SizedBox(height: 12),
              StarCount(s.stars),
              const SizedBox(height: 8),
              _Tools(),
            ] else if (s.choicesWaiting || s.characterPending)
              TextButton(onPressed: () { Navigator.pop(c); setState(() => choicesOpen = true); }, child: const Text('Choose'))
            else const Text('Everything is built. The town is yours.'),
          ]));
      })));
  }

  /// Sends the home screen widget a picture of the town and the next task.
  Future<void> _updateWidget() async {
    if (!await store.hasWidget() || !mounted) return;
    final box = _scene.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary) return;
    final p = store.state.current;
    final image = await box.toImage(pixelRatio: 720 / box.size.width);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await store.sendWidget(png!.buffer.asUint8List(), p == null ? 'All done for today' : store.state.sessionLabel(p),
        p == null ? 'Open' : 'Go, ${store.state.focusMinutes} min');
  }

  void _go(Habit h, {int? minutes, bool fire = false}) {
    final s = store.state;
    if (s.rest != null || s.reward?.run.guarded == true) {
      store.openFocus();
      return;
    }
    setState(() { buildMode = false; selected = null; });
    final p = s.current;
    s.startRound(h.id, p == null ? s.task(h, dayOf(clock()))! : s.sessionLabel(p), minutes: minutes, fire: fire);
    HapticFeedback.mediumImpact();
    store.startFocus();
  }

  bool _night(DateTime now) {
    final day = dayOf(now), blocks = store.state.dayBlocks(day);
    return blocks.isNotEmpty && blocks.every((b) => now.isAfter(store.state.endTime(b, day)));
  }

  @override
  Widget build(BuildContext context) {
    final s = store.state, now = clock();
    s.settle();
    final world = s.world, current = s.current;
    final h = current == null ? null : s.habits.where((h) => h.id == current.habit).firstOrNull;
    if (s.focus != null || s.reward != null || s.rest != null || store.focusScreen) {
      return FocusPage(key: ValueKey(s.focus?.guarded ?? s.reward?.run.guarded ?? true));
    }
    final asleep = s.pick == null && _night(now);
    final key = '${s.characterPending}|${s.choices.map((c) => c.id).join(',')}';
    if (key != choiceKey) { choiceKey = key; choicesOpen = true; }
    final waiting = s.characterPending || s.choicesWaiting;
    return Scaffold(
      body: Stack(children: [
        Positioned.fill(
          child: WorldView(world: world, units: s.landUnits, places: s.places, residents: s.residents,
              treasures: s.treasurePlaces,
              upgrades: s.upgrades, upgradePlaces: s.upgradePlaces, trouble: s.trouble, character: s.character,
              fireworks: s.lastFullRound > 0 && now.millisecondsSinceEpoch - s.lastFullRound < 60000,
              onSite: _ageSheet, greeting: s.greeting,
              hour: now.hour + now.minute / 60, buildMode: buildMode, selected: selected, snapshotKey: _scene,
              focusRequest: focusRequest,
              bottomInset: buildMode ? 230 : 250,
              onSelect: _select,
              onMove: (i, cell) {
                if (!s.move(i, cell)) return false;
                store.changed(0);
                return true;
              }),
        ),
        SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                SizedBox.square(dimension: 48, child: IconButton(
                    tooltip: 'Menu',
                    style: IconButton.styleFrom(backgroundColor: const Color(0xDC172522),
                        foregroundColor: Colors.white, shape: const CircleBorder(), padding: EdgeInsets.zero),
                    icon: const Icon(Icons.menu), onPressed: () => showMenuSheet(context))),
                const SizedBox(width: 8),
                Expanded(child: _ChoicePulse(active: waiting && !buildMode, child: InkWell(
                  onTap: _ageSheet, borderRadius: BorderRadius.circular(14), child: Container(
                  key: const ValueKey('age-panel'),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xDC172522), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    Image.asset('assets/robots/${ages[world.age].residents.firstOrNull ?? 'starter'}.png', width: 32, height: 32,
                        excludeFromSemantics: true, errorBuilder: (_, _, _) => const SizedBox.square(dimension: 32)),
                    const SizedBox(width: 6),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(ages[world.age].name, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontFamily: condensed, fontWeight: FontWeight.w700, fontSize: 14, color: Colors.white)),
                      const SizedBox(height: 5),
                      LinearProgressIndicator(value: world.progress, minHeight: 3, color: yellow, backgroundColor: Colors.white24),
                      const SizedBox(height: 4),
                      Text(s.greeting == 'You are back! We kept the fire going.' ? 'You are back!' : s.trouble != null ? troublePanels[s.trouble!] : s.site != null ? '${world.name} ${(world.progress * 100).round()}%'
                          : world.complete && !waiting ? 'City complete' : 'Choose what to build', maxLines: 2,
                          overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.white)),
                    ])),
                  ]),
                )))),
                const SizedBox(width: 8),
                SizedBox.square(dimension: 48, child: IconButton(
                    tooltip: buildMode ? 'Done editing' : 'Edit village',
                    style: IconButton.styleFrom(backgroundColor: buildMode ? yellow : const Color(0xDC172522),
                        foregroundColor: buildMode ? ink : Colors.white, shape: const CircleBorder(), padding: EdgeInsets.zero),
                    icon: Icon(buildMode ? Icons.check : Icons.edit),
                    onPressed: () => setState(() { buildMode = !buildMode; selected = null; }))),
              ]),
            ),
            Expanded(child: buildMode ? Align(alignment: Alignment.bottomCenter,
                child: _BuildingStrip(world, selected, _select, treasuresTab: treasureTab,
                    onTab: (v) => setState(() { treasureTab = v; selected = null; }))) : LayoutBuilder(builder: (context, box) => Column(
                mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (waiting && choicesOpen) Flexible(flex: 5, child: TweenAnimationBuilder<double>(
                  key: ValueKey(choiceKey), tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0, end: 1),
                  duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 350),
                  builder: (_, v, child) => Transform.translate(offset: Offset(0, (1 - v) * -24), child: Opacity(opacity: v, child: child)),
                  child: Container(key: const ValueKey('construction-choices'), margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainer, borderRadius: BorderRadius.circular(20)),
                    child: SingleChildScrollView(padding: const EdgeInsets.all(14),
                      child: _Choices(onClose: () => setState(() => choicesOpen = false))))))
                else if (waiting) Align(alignment: Alignment.center, child: ActionChip(
                    label: const Text('Choose'), onPressed: () => setState(() => choicesOpen = true)))
                else const Spacer(),
                Flexible(flex: 6, child: Container(
                  width: double.infinity,
                  margin: const EdgeInsets.all(12),
                  padding: EdgeInsets.fromLTRB(20, waiting && choicesOpen ? 12 : 18, 20, 8),
                  decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainer, borderRadius: BorderRadius.circular(24)),
                  child: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (s.greeting != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(s.greeting!)),
                      if (asleep)
                        _Quiet('The town is asleep.', 'Work anyway', () => showTaskPicker(context))
                      else if (h == null)
                        _Quiet('All done. Go and enjoy something.', 'Add a task', () => addTodo(context, work: true))
                      else _TaskCard(h, onGo: _go, compact: waiting && choicesOpen,
                          onSkip: () => showTaskPicker(context)),
                    ]),
                  ),
                )),
              ]))),
          ]),
        ),
      ]),
    );
  }
}

class StarCount extends StatelessWidget {
  const StarCount(this.count, {super.key});
  final int count;
  @override
  Widget build(BuildContext context) => Semantics(label: '$count stars', child: Row(mainAxisSize: MainAxisSize.min, children: [
    const SizedBox.square(dimension: 24, child: UpgradeImage('tools_3')),
    const SizedBox(width: 6), Text('$count'),
  ]));
}

class _Choices extends StatelessWidget {
  const _Choices({required this.onClose});
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) {
    final s = store.state, text = Theme.of(context).textTheme;
    final character = s.characterPending;
    // One row per choice: three narrow columns broke words on a phone
    Widget row(String key, Widget picture, String name, String effect, Widget price, VoidCallback? pick) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: OutlinedButton(
          key: ValueKey(key),
          onPressed: pick,
          style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(10)),
          child: Row(children: [
            SizedBox.square(dimension: 52, child: Opacity(opacity: pick == null ? 0.5 : 1, child: picture)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              Text(effect, style: text.bodySmall),
            ])),
            const SizedBox(width: 8),
            price,
          ]),
        ));
    final cards = character
        ? [
            for (final (name, icon, effect) in const [
              ('Garden', Icons.local_florist_outlined, 'Flower boxes and greener grass'),
              ('Market', Icons.storefront, 'Market bunting beside the roads'),
              ('Festival', Icons.celebration_outlined, 'Bunting and a little more fanfare'),
            ])
              row('character-$name', Icon(icon, size: 32), name, effect, const Text('Free'), () {
                if (s.chooseCharacter(name)) store.changed(0);
              })
          ]
        : [
            for (final c in s.choices)
              row(
                  'choice-${c.id}',
                  c.building == null ? UpgradeImage(upgradeFor(c.id).sprite) : BuildingImage(c.building! ~/ 4, c.building! % 4, 1),
                  '${c.name}${c.building == null ? ' ${s.level(c.id) + 1}' : ''}',
                  '${c.effect}\n${duration(s.focusFor(c.minutes))} of focus',
                  c.price == 0 ? const Text('Free') : StarCount(c.price),
                  s.stars < c.price
                      ? null
                      : () {
                          if (s.choose(c.id)) store.changed(0);
                        })
          ];
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(character ? 'What kind of town is this?' : 'Hurray! What shall we build?', style: text.titleLarge)),
        if (!character) IconButton(tooltip: 'Close choices', onPressed: onClose, icon: const Icon(Icons.close)),
      ]),
      if (!character) ...[
        Row(children: [StarCount(s.stars), const Text(' to spend')]),
        if (s.choices.every((c) => c.price > s.stars)) const Text('One more round and we can start.'),
      ],
      ...cards,
    ]);
  }
}

class _Tools extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final s = store.state;
    if (s.site == null) return const SizedBox.shrink();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (final (i, tool) in buildingTools.indexed)
        if (s.world.age >= tool.age) ListTile(
          key: ValueKey('tool-$i'),
          leading: SizedBox.square(dimension: 36, child: UpgradeImage(tool.sprite)),
          title: Text('${tool.name}, saves ${duration(s.focusFor(tool.minutes))}, ${tool.price} stars'),
          subtitle: s.site!.left < tool.minutes / 2 ? const Text('Nearly done anyway')
              : s.trouble != null ? const Text('10 minutes sorts it out.') : null,
          enabled: s.canUseTool(i), onTap: s.canUseTool(i) ? () { if (s.useTool(i)) store.changed(0); } : null),
    ]);
  }
}

class _ChoicePulse extends StatefulWidget {
  const _ChoicePulse({required this.active, required this.child});
  final bool active;
  final Widget child;
  @override
  State<_ChoicePulse> createState() => _ChoicePulseState();
}
class _ChoicePulseState extends State<_ChoicePulse> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(seconds: 3));
  void _sync() {
    if (widget.active && !MediaQuery.disableAnimationsOf(context)) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }
  @override
  void didChangeDependencies() { super.didChangeDependencies(); _sync(); }
  @override
  void didUpdateWidget(_ChoicePulse old) { super.didUpdateWidget(old); _sync(); }
  @override
  void dispose() { _pulse.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: _pulse, child: widget.child,
    builder: (_, child) => DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(14),
      boxShadow: widget.active ? [BoxShadow(color: yellow.withValues(alpha: 0.15 + _pulse.value * 0.25), blurRadius: 4 + _pulse.value * 9)] : null),
      child: child));
}

class _BuildingStrip extends StatelessWidget {
  const _BuildingStrip(this.world, this.selected, this.onSelect, {required this.treasuresTab, required this.onTab});
  final World world;
  final int? selected;
  final ValueChanged<int> onSelect;
  final bool treasuresTab;
  final ValueChanged<bool> onTab;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: const Color(0xDC172522), borderRadius: BorderRadius.circular(10)),
        child: Text('Pick ${treasuresTab ? 'a treasure' : 'a building'}, then tap the ground to move it.', textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Colors.white))),
      const SizedBox(height: 8),
      Container(
        decoration: BoxDecoration(color: const Color(0xEE172522), borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          for (final (tab, label) in [(false, 'Buildings'), (true, 'Treasures (${store.state.found.length} of 24)')])
            Expanded(child: TextButton(onPressed: () => onTab(tab),
                style: TextButton.styleFrom(foregroundColor: treasuresTab == tab ? yellow : Colors.white),
                child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)))),
        ])),
      const SizedBox(height: 4),
      if (treasuresTab && store.state.upgrades.isNotEmpty) SizedBox(height: 64, child: ListView(
        key: const ValueKey('upgrade-strip'), scrollDirection: Axis.horizontal, children: [
          for (final (i, u) in villageUpgrades.indexed)
            if (store.state.level(u.id) > 0) Semantics(selected: selected == 52 + i, button: true,
              label: 'Select ${u.name}, level ${store.state.level(u.id)}', child: TextButton.icon(
                onPressed: () => onSelect(52 + i), icon: SizedBox.square(dimension: 32, child: UpgradeImage(u.sprite)),
                label: Text('${u.name} ${store.state.level(u.id)}', style: const TextStyle(color: Colors.white)))),
        ])),
      Container(
        height: 128,
        decoration: BoxDecoration(color: const Color(0xEE172522), borderRadius: BorderRadius.circular(14)),
        child: treasuresTab ? ListView.builder(
          key: const ValueKey('treasure-strip'), scrollDirection: Axis.horizontal, itemCount: treasures.length,
          itemBuilder: (context, i) {
            final t = treasures[i], owned = store.state.found.any((x) => x.id == t.id);
            return SizedBox(width: 124, child: Semantics(
              label: '${owned ? 'Select ${t.name}' : 'Locked treasure'}, ${t.rarity}', selected: selected == i + 28, button: owned,
              child: InkWell(key: ValueKey('treasure-$i'), onTap: owned ? () => onSelect(i + 28) : null,
                child: Container(
                  margin: const EdgeInsets.all(4), padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: selected == i + 28 ? yellow : Colors.transparent, width: 2)),
                  child: Column(children: [
                    Expanded(child: owned ? TreasureImage(t.id) : ColorFiltered(
                        colorFilter: const ColorFilter.mode(Color(0xFF09110F), BlendMode.srcIn), child: TreasureImage(t.id))),
                    if (owned) Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white)),
                    Text(t.rarity, style: TextStyle(fontSize: 12, color: rarityColor(t.rarity))),
                  ])),
              ),
            ));
          }) : ListView.builder(
          key: const ValueKey('building-strip'), scrollDirection: Axis.horizontal, itemCount: 28,
          itemBuilder: (context, i) {
            final done = world.built.contains(i), current = i == world.siteBuilding;
            final a = i ~/ 4, b = i % 4, stage = world.stage(a, b);
            final label = done ? ages[a].buildings[b].$1 : current ? '${world.name} ${(stage * 100).round()}%'
                : a == min(world.age + 1, 6) ? ages[a].name : '';
            final image = BuildingImage(a, b, done ? 1 : current ? stage : 1);
            return SizedBox(width: 124, child: Semantics(
              label: done ? 'Select $label' : current ? label : 'Locked building${label.isEmpty ? '' : ', $label'}',
              selected: selected == i, button: done,
              child: InkWell(
                key: ValueKey('building-$i'), onTap: done ? () => onSelect(i) : null,
                child: Container(
                  margin: const EdgeInsets.all(4), padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: selected == i ? yellow : Colors.transparent, width: 2)),
                  child: Column(children: [
                    Expanded(child: Stack(fit: StackFit.expand, children: [
                      done || current ? image : ColorFiltered(colorFilter: const ColorFilter.mode(Color(0xFF09110F), BlendMode.srcIn), child: image),
                      if (!done && !current) const Align(alignment: Alignment.bottomRight, child: Icon(Icons.lock, size: 14, color: Colors.white54)),
                    ])),
                    Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.1)),
                  ]),
                ),
              ),
            ));
          }),
      ),
    ]),
  );
}

class _Quiet extends StatelessWidget {
  const _Quiet(this.text, this.action, this.onTap);
  final String text, action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        TextButton(onPressed: onTap, child: Text(action)),
      ]);
}

/// The details page for cards that have one.
Widget? detailsFor(Habit h, int day) {
  final s = store.state;
  return switch (h.id) {
    'training' when s.sessionKey(day) == 'tests' => const TestsPage(),
    'training' => SessionPage(day: day, sessionKey: s.sessionKey(day)!),
    'mobility' => SessionPage(day: day, sessionKey: (day - s.startDay) % 7 == 6 ? 'mobilityLong' : 'mobility'),
    _ => null,
  };
}

class _TaskCard extends StatelessWidget {
  const _TaskCard(this.h, {required this.onGo, this.onSkip, this.compact = false});
  final Habit h;
  final void Function(Habit) onGo;
  final VoidCallback? onSkip;
  final bool compact;

  Future<void> _more(BuildContext context) async {
    final kind = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final (id, icon, label) in [
                  ('full', Icons.check, 'Already did it'),
                  ('tiny', Icons.compress, 'Did the tiny version: ${h.tiny}'),
                  ('skip', Icons.nights_stay_outlined, 'Not today'),
                ])
                  ListTile(leading: Icon(icon), title: Text(label), onTap: () => Navigator.pop(c, id)),
              ]),
            ));
    if (kind != null && context.mounted) await finish(context, h, kind, target: store.state.current);
  }

  @override
  Widget build(BuildContext context) {
    final s = store.state, day = dayOf(clock()), details = detailsFor(h, day);
    final text = Theme.of(context).textTheme;
    final p = s.current;
    final steps = p == null ? s.stepsFor(h.id, day) : s.stepsForPick(p);
    final smallButton = compact ? TextButton.styleFrom(textStyle: text.labelMedium, padding: const EdgeInsets.symmetric(horizontal: 8)) : null;
    final big = FilledButton.styleFrom(
        backgroundColor: yellow,
        foregroundColor: ink,
        minimumSize: const Size.fromHeight(64),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)));
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(key: const ValueKey('task-steps'), onTap: () => showStaircase(context, steps), child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (s.pick == null) Text('Suggested for now', style: text.bodySmall),
          Text(p == null ? s.task(h, day)! : s.sessionLabel(p), maxLines: compact ? 2 : null, overflow: compact ? TextOverflow.ellipsis : TextOverflow.clip,
              style: (compact ? text.titleMedium : text.headlineSmall)?.copyWith(height: 1.15)),
          if (steps.steps.isNotEmpty) Text('${steps.doneCount} of ${steps.steps.length} done', style: text.bodySmall),
        ])),
        const Icon(Icons.chevron_right),
      ])),
      SizedBox(height: compact ? 8 : 14),
      if (s.trouble != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(troubleLines[s.trouble!])),
      if (timed(h))
        Row(children: [
          Expanded(child: FilledButton(style: big, onPressed: () => onGo(h), child: Text('Go, ${s.focusMinutes} min'))),
          const SizedBox(width: 8),
          IconButton.outlined(
              tooltip: 'Focus screen',
              constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
              icon: const Icon(Icons.timer_outlined),
              onPressed: () => store.openFocus()),
        ])
      else
        FilledButton(
            style: big,
            onPressed: () => details == null ? finish(context, h, 'full', target: p) : open(context, details),
            child: Text(details == null ? 'Did it' : 'Open it')),
      Wrap(alignment: WrapAlignment.spaceBetween, children: [
        TextButton(style: smallButton, onPressed: onSkip, child: const Text('Something else')),
        TextButton(style: smallButton, onPressed: () => _more(context), child: const Text('More')),
      ]),
    ]);
  }
}

/// A page behind the menu. It redraws when anything changes.
class SubPage extends StatelessWidget {
  const SubPage(this.title, this.body, {super.key});
  final String title;
  final Widget Function() body;
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: Text(title)), body: SafeArea(child: ListenableBuilder(listenable: store, builder: (_, _) => body())));
}

void showMenuSheet(BuildContext context) {
  final items = <(IconData, String, void Function())>[
    (Icons.local_fire_department_outlined, 'Focus', () {
      Navigator.popUntil(context, (r) => r.isFirst);
      store.openFocus();
    }),
    (Icons.today, 'Plan', () => open(context, SubPage('Today', () => TodayPage()))),
    (Icons.checklist, 'Tasks', () => open(context, SubPage('Tasks', () => TodoPage()))),
    (Icons.emoji_events_outlined, 'Done', () => open(context, SubPage('Tasks', () => const TodoPage(tab: 2)))),
    (Icons.school_outlined, 'Learn', () => open(context, SubPage('Learn', () => LearnPage()))),
    (Icons.fitness_center, 'Train', () => open(context, SubPage('Train', () => TrainPage()))),
    (Icons.mic, 'Say a task', store.speak),
    (Icons.widgets_outlined, 'Widgets', () => _widgets(context)),
    (Icons.tune, 'Setup', () => open(context, const SetupPage())),
  ];
  showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                for (final (icon, label, go) in items)
                  SizedBox(
                    width: (MediaQuery.sizeOf(c).width - 40) / 2,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () {
                        Navigator.pop(c);
                        go();
                      },
                      child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Column(children: [Icon(icon, size: 30), const SizedBox(height: 8), Text(label, textAlign: TextAlign.center)])),
                    ),
                  ),
              ]),
            ),
          ));
}

Future<void> _widgets(BuildContext context) async {
  final which = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(title: const Text('Add to your home screen'), children: [
            SimpleDialogOption(onPressed: () => Navigator.pop(c, 'world'), child: const Text('Town: your world, the next task and Go')),
            SimpleDialogOption(onPressed: () => Navigator.pop(c, 'mic'), child: const Text('Mic: say a task')),
            SimpleDialogOption(onPressed: () => Navigator.pop(c, 'nudge'), child: const Text('Nudge: robots who notice when you vanish')),
          ]));
  if (which == null) return;
  final ok = await store.pinWidget(which);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Hold an empty spot on your home screen, then pick Widgets and One Thing.')));
  }
}

class AgeDialog extends StatelessWidget {
  const AgeDialog(this.age, {super.key});
  final int age;
  @override
  Widget build(BuildContext context) => Dialog(
        backgroundColor: yellow,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox.square(dimension: 170, child: Image.asset('assets/robots/${ages[age].residents.firstOrNull ?? 'starter'}.png',
                errorBuilder: (_, _, _) => const SizedBox.shrink())),
            const SizedBox(height: 12),
            Text(ages[age].name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.displaySmall?.copyWith(color: ink)),
            const SizedBox(height: 6),
            Text(ages[age].arrival, textAlign: TextAlign.center, style: const TextStyle(color: ink, fontSize: 17)),
            const SizedBox(height: 16),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: ink, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(context),
                child: const Text('Move in')),
          ]),
        ),
      );
}
