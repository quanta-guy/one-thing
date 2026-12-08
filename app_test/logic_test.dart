import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/day.dart';
import 'package:habit_tracker/logic.dart';
import 'package:habit_tracker/seed.dart';
import 'package:habit_tracker/training.dart';

void main() {
  setUp(() => clock = () => DateTime(2026, 12, 7, 12));
  tearDown(() => clock = DateTime.now);

  test('day rolls over at 4 am, including across a month end', () {
    expect(dayOf(DateTime(2026, 12, 1, 3, 59)), dayOf(DateTime(2026, 11, 30, 12)));
    expect(dayOf(DateTime(2026, 12, 1, 4)), dayOf(DateTime(2026, 11, 30, 12)) + 1);
  });

  AppState reload(AppState s) => AppState.fromJson(jsonDecode(jsonEncode(s.toJson())));

  test('an exact pick survives saving, block changes and night, then rolls into suggestions at 4 am', () {
    var now = DateTime(2026, 12, 14, 10);
    clock = () => now;
    var s = AppState.fresh();
    final text = s.openWork.last.text;
    s.pick = Pick('work', text);
    for (final time in [DateTime(2026, 12, 14, 16), DateTime(2026, 12, 14, 23), DateTime(2026, 12, 15, 2)]) {
      now = time;
      s = reload(s);
      expect(s.current!.text, text);
      expect(s.pick!.kind, 'work');
      expect(s.nudgeData['task'], text);
    }
    now = DateTime(2026, 12, 15, 4);
    s = reload(s);
    expect(s.pick, isNull);
    expect(s.suggestions.first.text, text);
    s.pick = Pick('work', text);
    s.todos.removeWhere((t) => t.text == text);
    expect(s.pick, isNull);
    s.pick = Pick('own', s.openTodos.first.text);
    s.setTodoDone(s.openTodos.first, true);
    expect(s.pick, isNull);
    final old = s.toJson()..remove('pick')..remove('lastPick')..remove('pickDay')..remove('lastStepAt')..['version'] = 10;
    expect(reload(AppState.fromJson(old)).pick, isNull);
  });

  test('work checks in in reverse order, outside blocks and more than five times, with exact saved undo', () {
    for (final hour in [6, 10, 23, 2]) {
      clock = () => DateTime(2026, 12, hour == 2 ? 15 : 14, hour);
      var s = AppState.fresh()..todos.clear();
      s.todos.addAll([for (var i = 0; i < 8; i++) Todo('Work $i', work: true, worked: i)]);
      final before = s.deeds, day = dayOf(clock());
      for (final t in s.openWork.reversed.toList()) {
        s.pick = Pick('work', t.text);
        final l = s.complete(s.habits.firstWhere((h) => h.id == 'w1'), 'full', worked: t, finished: t.worked.isEven, target: s.pick);
        expect(l.note, t.text);
        expect(dayOf(l.at), day);
        expect(s.pick, isNull);
      }
      final blocks = s.logs.map((l) => l.block).whereType<String>().toList();
      expect(blocks.length, 5);
      expect(blocks.toSet().length, 5);
      expect(s.logs.where((l) => l.block == null).length, 3);
      if (hour == 10) expect(s.logs.first.block, 'w1');
      s = reload(s);
      for (final l in s.logs.toList().reversed) { s.undo(l); }
      expect(s.todos.map((t) => t.worked), [for (var i = 0; i < 8; i++) i]);
      expect(s.openWork.length, 8);
      expect(s.deeds, before);
      expect(s.deedLedger, isEmpty);
    }
  });

  test('ordinary and Focus sessions and steps use the picked task instead of the planned task', () {
    for (final guarded in [false, true]) {
      var now = DateTime(2026, 12, 14, 10);
      clock = () => now;
      final s = AppState.fresh(), chosen = s.openWork.last;
      chosen.steps.add(TaskStep('Exact piece'));
      final planned = s.workFor('w1', dayOf(now))!;
      expect(planned, isNot(chosen));
      s.pick = Pick('work', chosen.text);
      expect(s.stepsFor('w2', dayOf(now)).todo, chosen);
      s.startRound('w1', planned.text, minutes: 10, guarded: guarded);
      expect(s.focus!.label, chosen.text);
      final source = s.stepsFor(s.focus!.habit, dayOf(now), label: s.focus!.label);
      expect(source.todo, chosen);
      source.setDone(source.steps.last, true);
      now = now.add(const Duration(minutes: 10));
      s.endFocus([]);
      expect(s.sessions.single.label, chosen.text);
      expect(s.pick!.text, chosen.text);
      s.finishWork(chosen.text);
      expect(s.pick, isNull);
      expect(planned.doneAt, isNull);
    }
  });

  test('checking in a picked work task uses its exact text when a different block was requested', () {
    clock = () => DateTime(2026, 12, 14, 10);
    final s = AppState.fresh(), task = s.openWork.last;
    s.pick = Pick('work', task.text);
    final log = s.complete(s.habits.firstWhere((h) => h.id == 'w4'), 'full', finished: true);
    expect((log.note, log.block, task.worked, task.doneAt), (task.text, 'w1', 1, clock()));
    expect(s.pick, isNull);
    s.undo(log);
    expect((task.worked, task.doneAt), (0, null));
  });

  test('check-ins fill the running block, then the next free block, then unused earlier blocks', () {
    clock = () => DateTime(2026, 12, 14, 15, 40);
    final s = AppState.fresh();
    for (final expected in ['w4', 'w5', 'w1']) {
      final t = s.openWork.last;
      final log = s.complete(s.habits.firstWhere((h) => h.id == 'w1'), 'full', worked: t, finished: true);
      expect(log.block, expected);
      expect(log.note, t.text);
    }
  });

  test('picker suggestions keep the last different task worked on today, including a step tick', () {
    clock = () => DateTime(2026, 12, 14, 10);
    final s = AppState.fresh(), a = s.openWork[1], b = s.openWork.last;
    s.pick = Pick('work', a.text);
    final steps = s.stepsForPick(s.pick!);
    steps.steps.add(TaskStep('Start here'));
    steps.setDone(steps.steps.last, true);
    s.pick = Pick('work', b.text);
    final back = reload(s);
    expect(back.suggestions.map((p) => p.text), [b.text, s.openWork.first.text, a.text]);
    expect(back.openChoices.where((p) => p.kind == 'work').length, s.openWork.length);
  });

  test('slot times land inside their own day, even after midnight', () {
    final day = dayOf(DateTime(2026, 12, 7, 12));
    expect(slotTime(day, 9 * 60 + 30), DateTime(2026, 12, 7, 9, 30));
    for (final m in [0, 60, 239, 240, 1439]) {
      expect(dayOf(slotTime(day, m)), day);
    }
  });

  test('each style meets each slot once in any 3 days', () {
    for (var slot = 0; slot < 3; slot++) {
      expect({for (var d = 100; d < 103; d++) styleFor(d, slot)}, styles.toSet());
    }
  });

  test('the day holds eight hours of work, no overlaps, and one evening block for learning and own things', () {
    final s = AppState.fresh(), day = dayOf(DateTime(2026, 12, 14, 12));
    final blocks = s.dayBlocks(day);
    expect(blocks.where((b) => b.cat == Cat.work).fold(0, (n, b) => n + b.minutes), 8 * 60);
    for (var i = 1; i < blocks.length; i++) {
      expect(blocks[i].start, greaterThanOrEqualTo(blocks[i - 1].start + blocks[i - 1].minutes), reason: blocks[i].id);
    }
    expect(s.itemsIn(s.blocks.firstWhere((b) => b.id == 'learn'), day).map((h) => h.id), ['learn', 'todo']);
    final sunday = s.dayBlocks(day + 6).map((b) => b.id);
    expect(sunday, ['body', 'lunch', 'dinner', 'learn', 'mobility']);
  });

  test('queue: current block, then ahead, then missed', () {
    final s = AppState.fresh(), now = DateTime(2026, 12, 14, 16);
    clock = () => now;
    expect(s.queue(now).map((h) => h.id), ['w4', 'w5', 'training', 'learn', 'todo', 'mobility', 'body', 'w1', 'w2', 'w3']);
    s.complete(s.habits.firstWhere((h) => h.id == 'w4'), 'skip');
    expect(s.queue(now).first.id, 'w5');
  });

  test('work tasks fill the blocks ahead by size, and a missed morning keeps the top task next', () {
    final s = AppState.fresh(), day = dayOf(DateTime(2026, 12, 14, 12));
    s.todos
      ..clear()
      ..addAll([Todo('Small', work: true), Todo('Big', work: true, blocks: 2), Todo('Own')]);
    List<String?> plan() => [for (final w in ['w1', 'w2', 'w3', 'w4', 'w5']) s.workFor(w, day)?.text];
    clock = () => DateTime(2026, 12, 14, 9, 5);
    expect(plan(), ['Small', 'Big', 'Big', null, null]);
    clock = () => DateTime(2026, 12, 14, 15, 40);
    expect(plan(), [null, null, null, 'Small', 'Big']);
    final late = s.complete(s.habits.firstWhere((h) => h.id == 'w1'), 'full', worked: s.todos[1]);
    expect((late.note, s.todos[1].worked), ('Big', 1));
    s.undo(late);
    s.complete(s.habits.firstWhere((h) => h.id == 'w4'), 'full', finished: true);
    expect(s.workFor('w5', day)!.text, 'Big');
    final log = s.complete(s.habits.firstWhere((h) => h.id == 'w5'), 'full');
    expect((s.todos[1].worked, s.todos[1].doneAt), (1, null));
    s.undo(log);
    expect(s.todos[1].worked, 0);
  });

  test('pushing back moves only what is left', () {
    final s = AppState.fresh(), day = dayOf(DateTime(2026, 12, 14, 12));
    clock = () => DateTime(2026, 12, 14, 15, 40);
    int at(String id) => s.startOf(s.blocks.firstWhere((b) => b.id == id), day);
    s.pushBack(day);
    s.pushBack(day);
    expect((at('w3'), at('w4'), at('learn')), (13 * 60 + 30, 16 * 60 + 30, 21 * 60));
    expect(s.startOf(s.blocks.firstWhere((b) => b.id == 'w4'), day + 1), 15 * 60 + 30);
  });

  test('deeds: earned by doing, returned exactly by undo, bonus for three phases', () {
    final s = AppState.fresh();
    clock = () => DateTime(2026, 12, 14, 18, 10);
    Habit h(String id) => s.habits.firstWhere((h) => h.id == id);
    s.complete(h('mobility'), 'skip');
    expect(s.deeds, 0);
    s.complete(h('training'), 'tiny');
    s.complete(h('w5'), 'full');
    expect(s.deeds, tinyDeed + fullDeed);
    final step = s.topics.first.step;
    final log = s.complete(h('learn'), 'full', learned: 'x', next: 'y');
    expect(s.deeds, tinyDeed + 2 * fullDeed + threePhaseDeed);
    s.undo(log);
    expect((s.deeds, s.topics.first.step), (tinyDeed + fullDeed, step));
    final todo = s.complete(h('todo'), 'full');
    expect(s.deeds, tinyDeed + 2 * fullDeed + todoDeed);
    s.undo(todo);
    expect(s.openTodos.length, AppState.fresh().openTodos.length);
    s.topics.first.doneAt = clock();
    s.topics[1].doneAt = clock();
  });

  test('spoken tasks: "for work" files under work, "work out" does not', () {
    expect((Todo.spoken('for work call the supplier').text, Todo.spoken('For work call').work), ('Call the supplier', true));
    expect((Todo.spoken('work out my budget').text, Todo.spoken('work out my budget').work), ('Work out my budget', false));
    expect(Todo.spoken('for work').work, false);
  });

  test('skips do not count as done', () {
    final s = AppState.fresh();
    final now = DateTime(2026, 12, 7, 14);
    s.logs.addAll([Log('learn', now, 'skip'), Log('body', now, 'tiny')]);
    expect(s.history('learn', dayOf(now)).last, false);
    expect(s.history('body', dayOf(now)).last, true);
    expect(s.history('body', dayOf(now)).length, historyDays);
  });

  test('results count only action inside the window, and only closed windows', () {
    final s = AppState.fresh();
    final at = DateTime(2026, 12, 7, 9, 30);
    s.nudges[1] = Nudge(at, 'plain', ['body']);
    s.nudges[2] = Nudge(at, 'tiny', ['move']);
    s.nudges[3] = Nudge(at, 'sticky', ['home']);
    s.logs.addAll([
      Log('body', at.add(const Duration(minutes: 20)), 'tiny'),
      Log('move', at.add(const Duration(minutes: 91)), 'full'),
      Log('home', at.add(const Duration(minutes: 5)), 'skip'),
    ]);
    expect(s.results(at.add(const Duration(minutes: 30)))['plain'], (0, 0));
    final r = s.results(at.add(const Duration(hours: 3)));
    expect(r, {'plain': (1, 1), 'tiny': (0, 1), 'sticky': (0, 1)});
  });

  test('state survives saving and loading', () {
    final s = AppState.fresh();
    s.logs.add(Log('learn', DateTime(2026, 12, 7, 14), 'full', 'Octopuses have three hearts'));
    s.todos.first.doneAt = DateTime(2026, 12, 7);
    s.topics.first.doneAt = DateTime(2026, 12, 7);
    s.shiftHard(dayOf(DateTime(2026, 12, 14, 12)));
    s.testResults['0|Push-ups'] = '20';
    s.lastTime['Plank'] = '60 s';
    s.ticks['1|a'] = ['Plank'];
    s.blocks[1].start = 600;
    s.workDays.remove(6);
    s.starts['1|w1'] = 615;
    s.nudges[5] = Nudge(DateTime(2026, 12, 7, 9, 30), 'tiny', ['body']);
    final text = jsonEncode(s.toJson());
    expect(jsonEncode(AppState.fromJson(jsonDecode(text)).toJson()), text);
  });

  int d(int month, int date, [int year = 2026]) => dayOf(DateTime(year, month, date, 12));

  test('training follows the plan from baseline week to the end', () {
    final s = AppState.fresh();
    expect(s.sessionKey(d(12, 6)), null);
    expect(s.sessionKey(d(12, 7)), 'tests');
    expect([for (var i = 14; i <= 20; i++) s.sessionKey(d(12, i))], weekPlan);
    expect(s.weekOf(d(12, 20)), 1);
    expect(s.weekOf(d(12, 21)), 2);
    expect(s.weekOf(d(3, 7, 2027)), 12);
    expect(s.sessionKey(d(3, 8, 2027)), null);
    for (final (name, _) in tests) {
      s.testResults['0|$name'] = '1';
    }
    expect(s.sessionKey(d(12, 8)), null);
  });

  test('doses change by phase', () {
    expect(sessionFor('intervals', 2).name, 'Intervals: 4 x 2 min');
    expect(sessionFor('intervals', 3).name, 'Intervals: 4 x 4 min');
    expect([for (final w in [4, 5, 9]) sessionFor('sprints', w).items[1].dose], ['1 x 6', '2 x 6', '3 x 6']);
    expect(sessionFor('a', 11).items.first.dose, '3 x 5');
    expect(sessionFor('a', 12).items.first.dose, '2 x 5');
    expect(sessionFor('b', 12).items[4].dose, '2 x 8 to 15');
  });

  test('low recovery shifts hard sessions without losing any', () {
    List<String?> week(AppState s) => [for (var i = 14; i <= 20; i++) s.sessionKey(d(12, i))];
    final monday = AppState.fresh()..shiftHard(d(12, 14));
    expect(week(monday), ['easy', 'a', 'intervals', 'b', 'easyFri', 'sprints', 'rest']);
    final saturday = AppState.fresh()..shiftHard(d(12, 19));
    expect(week(saturday).sublist(5), ['easy', 'sprints']);
    final last = AppState.fresh()..shiftHard(d(3, 6, 2027));
    expect(last.sessionKey(d(3, 7, 2027)), 'sprints');
    monday.shiftHard(d(12, 15));
    expect(week(monday), ['easy', 'easy', 'a', 'intervals', 'b', 'sprints', 'rest']);
  });

  test('only the first unfinished topic is active', () {
    final s = AppState.fresh();
    final learn = s.habits.firstWhere((h) => h.id == 'learn');
    s.topics.first.doneAt = DateTime(2026, 12, 8);
    expect(s.task(learn, d(12, 8)), s.topics[1].step);
    for (final t in s.topics) {
      t.doneAt = DateTime(2026, 12, 8);
    }
    expect(s.task(learn, d(12, 8)), null);
  });

  test('version 2 data upgrades: lists, history and own habits kept, work added', () {
    clock = () => DateTime(2026, 12, 7, 12);
    final v2 = AppState.fresh().toJson();
    v2.remove('built');
    for (final k in ['blocks', 'workDays', 'starts', 'sessions', 'focus', 'focusMinutes', 'seenAge', 'places']) {
      v2.remove(k);
    }
    Map<String, dynamic> h(String id, int slot) => {'id': id, 'name': id, 'tiny': 't', 'options': <String>[], 'slot': slot, 'note': false};
    v2['habits'] = [h('learn', 0), h('body', 0), h('todo', 1), h('training', 2), h('mobility', 2), h('cat', 1)];
    v2['todos'] = [
      {'text': 'Mine', 'doneAt': null},
      {'text': seedWork.last.$1, 'doneAt': null},
    ];
    v2['topics'] = [
      {'name': 'Climbing', 'step': 'x', 'finish': '', 'doneAt': null},
    ];
    v2['logs'] = [{'habit': 'body', 'at': DateTime(2026, 12, 7, 9).millisecondsSinceEpoch, 'kind': 'full', 'note': ''}];
    v2['nudges'] = {
      '1': Nudge(DateTime(2026, 12, 7, 9), 'tiny', ['body']).toJson(),
      '2': Nudge(DateTime(2026, 12, 7, 18), 'tiny', ['body']).toJson(),
    };
    final s = AppState.fromJson(jsonDecode(jsonEncode(v2)));
    expect({for (final x in s.habits) x.id: x.block}, {
      for (var i = 1; i <= 5; i++) 'w$i': 'w$i',
      'learn': 'learn', 'body': 'body', 'todo': 'learn', 'training': 'training', 'mobility': 'mobility', 'cat': 'learn',
    });
    expect(s.openTodos.map((t) => t.text), ['Mine']);
    expect(s.openWork.where((t) => t.text == seedWork.last.$1).length, 1);
    expect(s.topics.map((t) => t.name), ['Climbing']);
    expect((s.nudges.keys.toList().toString(), s.upgraded, s.deeds), ('[1]', true, fullDeed));
    final again = AppState.fromJson(jsonDecode(jsonEncode(s.toJson())));
    expect((again.upgraded, again.openWork.length), (false, s.openWork.length));
  });
}
