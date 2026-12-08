import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/civ.dart';
import 'package:habit_tracker/logic.dart';
import 'package:habit_tracker/seed.dart';
import 'package:habit_tracker/steps.dart';
import 'package:habit_tracker/training.dart';

void main() {
  var now = DateTime(2026, 12, 7, 12);
  setUp(() { now = DateTime(2026, 12, 7, 12); clock = () => now; });
  tearDown(() => clock = DateTime.now);
  AppState reload(AppState s) => AppState.fromJson(jsonDecode(jsonEncode(s.toJson())));
  StepSource task(AppState s, Todo t) => s.stepsFor(t.work ? 'w1' : 'todo', dayOf(clock()), todo: t);

  test('all starting tasks use the supplied steps; all topics have four to six concrete pieces', () {
    final s = AppState.fresh();
    expect(seedTopicSteps.keys.toSet(), seedTopics.map((s) => s.$1).toSet());
    for (final t in s.todos) {
      expect(t.steps.map((s) => (s.title, s.where)).toList(), seedSteps[t.text]);
    }
    for (final t in s.topics) {
      expect(t.steps.length, inInclusiveRange(4, 6));
      expect(t.steps.every((s) => s.title.isNotEmpty && s.where.isNotEmpty && !s.done), isTrue);
      expect(t.step, t.steps.first.title);
    }
  });

  test('old saves seed only open untouched tasks and original learning steps, once', () {
    final old = AppState.fresh().toJson()..['version'] = 9;
    final todos = old['todos'] as List;
    for (final t in todos) { (t as Map).remove('steps'); }
    todos[1]['doneAt'] = now.millisecondsSinceEpoch;
    final topics = old['topics'] as List;
    for (final (i, t) in topics.indexed) {
      (t as Map).remove('steps');
      t['step'] = seedTopics[i].$2;
    }
    topics[1]['step'] = 'My own next step';
    final s = AppState.fromJson(jsonDecode(jsonEncode(old)));
    expect(s.todos.first.steps, isNotEmpty);
    expect(s.todos[1].steps, isEmpty);
    expect(s.topics.first.steps, isNotEmpty);
    expect((s.topics[1].step, s.topics[1].steps.isEmpty), ('My own next step', true));
    s.todos.first.steps.clear();
    s.topics.first.steps.clear();
    final back = reload(s);
    expect(back.todos.first.steps, isEmpty);
    expect(back.topics.first.steps, isEmpty);
    expect(back.toJson()['version'], 12);
  });

  test('versions one through nine retain their data while receiving steps', () {
    for (var version = 1; version <= 9; version++) {
      final raw = AppState.fresh().toJson()..['version'] = version;
      raw['todos'] = [{'text': seedWork.first.$1, 'work': true}];
      raw['topics'] = [{'name': seedTopics.first.$1, 'step': seedTopics.first.$2, 'finish': 'Keep this'}];
      raw['testResults'] = {'0|Weight (kg)': '72'};
      final s = AppState.fromJson(jsonDecode(jsonEncode(raw)));
      expect(s.todos.single.steps.length, seedSteps[seedWork.first.$1]!.length);
      expect(s.topics.single.finish, 'Keep this');
      expect(s.testResults['0|Weight (kg)'], '72');
      expect(s.stepCredits, isEmpty);
    }
  });

  test('topic current follows first open after tick, untick, reorder, edit and split', () {
    final s = AppState.fresh(), t = s.topics.first;
    final source = s.stepsFor('learn', dayOf(now), topic: t), first = t.steps.first;
    source.setDone(first, true);
    expect(t.step, t.steps[1].title);
    t.step = 'My next small step';
    expect(t.steps[1].title, 'My next small step');
    t.steps.insert(1, TaskStep('Open the notebook', 'Only two minutes'));
    expect(t.step, 'Open the notebook');
    t.steps.insert(0, t.steps.removeLast());
    expect(t.step, t.steps.first.title);
    source.setDone(first, false);
    expect(t.step, t.steps.first.title);
    final back = reload(s).topics.first;
    expect(back.steps.map((s) => s.title), t.steps.map((s) => s.title));
  });

  test('last tick asks once and never silently finishes, including after restart or undo', () {
    final s = AppState.fresh(), t = Todo('Small task')..steps.add(TaskStep('One piece'));
    s.todos.add(t);
    final source = task(s, t);
    expect(source.claimFinishQuestion(), isFalse);
    source.setDone(t.steps.first, true);
    expect(t.doneAt, isNull);
    expect(source.claimFinishQuestion(), isTrue);
    expect(source.claimFinishQuestion(), isFalse);
    source.setDone(t.steps.first, false);
    source.setDone(t.steps.first, true);
    expect(source.claimFinishQuestion(), isFalse);
    final back = reload(s), saved = back.todos.last;
    expect(task(back, saved).claimFinishQuestion(), isFalse);
    task(back, saved).finish();
    expect(saved.doneAt, now);
    final topicSource = s.stepsFor('learn', dayOf(now), topic: s.topics.first);
    for (final step in topicSource.steps) { topicSource.setDone(step, true); }
    expect(topicSource.claimFinishQuestion(), isTrue);
    expect(s.topics.first.doneAt, isNull);
  });

  test('session and mobility sources share the original session ticks in both directions', () {
    now = DateTime(2026, 12, 14, 12);
    final s = AppState.fresh(), day = dayOf(now);
    for (final habit in ['training', 'mobility']) {
      final source = s.stepsFor(habit, day), step = source.steps.first;
      expect(source.steps.length, sessionFor(source.session!, 1).items.length);
      source.setDone(step, true);
      expect(s.ticks['$day|${source.session}'], contains(step.title));
      s.setExerciseTick(day, source.session!, step.title, false);
      expect(source.steps.first.done, isFalse);
      s.setExerciseTick(day, source.session!, step.title, true);
      expect(source.steps.first.done, isTrue);
    }
    final back = reload(s);
    expect(back.stepsFor('training', day).steps.first.done, isTrue);
    expect(back.stepsFor('mobility', day).steps.first.done, isTrue);
  });

  test('ten baseline results share all four weeks and survive the final result', () {
    final s = AppState.fresh();
    for (final week in testWeeks) {
      final source = s.stepsFor('training', s.startDay + (week - 1) * 7, testWeek: week);
      expect(source.steps.length, 10);
      expect(source.steps.map((s) => s.title).toSet(), tests.map((t) => t.$1).toSet());
      expect([for (var i = 0; i < 10; i++) source.testGroup(i)],
        ['Any morning', 'Any morning', ...List.filled(6, 'One evening'), 'Another day', 'Another day']);
      for (final step in source.steps) {
        expect(step.where, tests.firstWhere((t) => t.$1 == step.title).$2);
        s.setTestResult(week, step.title, ' 12 ');
      }
      expect(s.testsDone(week), isTrue);
      expect(source.doneCount, 10);
      expect(source.current, isNull);
      s.setTestResult(week, source.steps.first.title, '');
      expect(source.current!.title, 'Weight (kg)');
    }
    expect(reload(s).testResults, s.testResults);
  });

  test('other habits expose their versions read-only', () {
    final s = AppState.fresh(), source = s.stepsFor('body', dayOf(now));
    expect(source.steps.map((s) => s.title), s.habits.first.options);
    expect(source.readOnly, isTrue);
    source.setDone(source.steps.first, true);
    expect(source.doneCount, 0);
    expect(s.stepCredits, isEmpty);
  });

  test('smaller exercise and test pieces persist without changing their shared plan identities', () {
    now = DateTime(2026, 12, 14, 12);
    final s = AppState.fresh(), day = dayOf(now);
    for (final source in [s.stepsFor('training', day), s.stepsFor('mobility', day),
        s.stepsFor('training', s.startDay - 7, testWeek: 0)]) {
      final original = source.current!, piece = TaskStep('Set out what you need', 'Only two minutes');
      source.insertBefore(original, piece);
      expect(source.current, piece);
      expect(source.canEdit(piece), isTrue);
      expect(source.canEdit(original), isFalse);
      source.setDone(piece, true);
      expect(source.current!.title, original.title);
      if (source.isTests) {
        expect(source.isTestStep(piece), isFalse);
        expect(source.isTestStep(original), isTrue);
        expect(source.testGroup(0), 'Any morning');
        expect(s.testResults, isEmpty);
      } else {
        expect(s.ticks['$day|${source.session}'] ?? [], isEmpty);
      }
    }
    final back = reload(s);
    expect(back.smallerSteps.length, 3);
    expect(back.smallerSteps.values.every((pieces) => pieces.single.done), isTrue);
    expect(back.stepsFor('training', day).steps.first.title, 'Set out what you need');
    final source = back.stepsFor('training', day), piece = source.steps.first;
    source.setDone(piece, false);
    expect(source.current, piece);
    final list = source.listFor(piece)!;
    list.remove(piece);
    expect(source.current!.title, source.steps.first.title);
    list.insert(0, piece);
    source.setDone(piece, true);
    expect(back.stepCredits.length, 3);
  });

  test('ten rewards per four-am day, exact undo, no toggle farming or upgrade repricing', () {
    final s = AppState.fresh()..site = BuildSite('b0', 1000, 1000);
    final t = Todo('Pieces')..steps.addAll([for (var i = 0; i < 12; i++) TaskStep('Piece $i')]);
    s.todos.add(t);
    final source = task(s, t);
    for (final step in t.steps) { source.setDone(step, true); }
    expect(s.site!.left, 900);
    expect(s.stepCredits.length, 10);
    source.setDone(t.steps.first, false);
    expect(s.site!.left, 910);
    s.upgrades['school'] = 3;
    source.setDone(t.steps.first, true);
    expect(s.site!.left, 900);
    source.setDone(t.steps.last, false);
    source.setDone(t.steps.last, true);
    expect(s.site!.left, 900);
    final back = reload(s), saved = back.todos.last;
    task(back, saved).setDone(saved.steps.first, false);
    expect(back.site!.left, 910);
    expect(back.stepCredits.length, 10);
    now = DateTime(2026, 12, 8, 3, 59);
    back.workedAt = now.millisecondsSinceEpoch;
    task(back, saved).setDone(saved.steps.last, false);
    task(back, saved).setDone(saved.steps.last, true);
    expect(back.stepCredits.length, 10);
    now = DateTime(2026, 12, 8, 4);
    back.workedAt = now.millisecondsSinceEpoch;
    task(back, saved).setDone(saved.steps.last, false);
    task(back, saved).setDone(saved.steps.last, true);
    expect(back.stepCredits.length, 11);
  });

  test('removal and undo restore the same credit, including during trouble', () {
    final s = AppState.fresh()..site = BuildSite('b0', 1000, 1000)..troubleDay = dayOf(now);
    final t = Todo('Task')..steps.add(TaskStep('Piece'));
    s.todos.add(t);
    final source = task(s, t), step = t.steps.first;
    source.setDone(step, true);
    expect((s.heldWork, s.site!.left), (10, 1000));
    source.setDone(step, false);
    t.steps.remove(step);
    expect(s.heldWork, 0);
    t.steps.add(step);
    source.setDone(step, true);
    expect((s.heldWork, s.stepCredits.length), (10, 1));
    s.clearTrouble();
    expect(s.site!.left, 990);
    source.setDone(step, false);
    expect(s.site!.left, 1000);
  });

  test('undo after finishing a building carries the exact debt without demolishing it', () {
    final s = AppState.fresh()..site = BuildSite('b0', 10, 10);
    final t = Todo('Task')..steps.add(TaskStep('Piece'));
    final source = task(s, t), step = t.steps.first;
    source.setDone(step, true);
    expect(s.built, contains(0));
    source.setDone(step, false);
    expect(s.stepDebt, 10);
    expect(s.built, contains(0));
    source.setDone(step, true);
    expect((s.stepDebt, s.spareHands), (0, 0));
    expect(s.stepCredits.length, 1);
  });

  test('editing a nonempty test result never rewards it twice and clearing refunds once', () {
    final s = AppState.fresh()..site = BuildSite('b0', 1000, 1000);
    s.setTestResult(0, 'Weight (kg)', '7');
    s.setTestResult(0, 'Weight (kg)', '72');
    expect(s.site!.left, 990);
    s.setTestResult(0, 'Weight (kg)', '');
    s.setTestResult(0, 'Weight (kg)', '');
    expect(s.site!.left, 1000);
    s.setTestResult(0, 'Weight (kg)', '72');
    expect((s.site!.left, s.stepCredits.length), (990, 1));
  });

  test('restoring yesterday’s undone step also respects today’s ten slots', () {
    final s = AppState.fresh()..site = BuildSite('b0', 1000, 1000);
    s.rewardStep('yesterday', true);
    s.rewardStep('yesterday', false);
    now = DateTime(2026, 12, 8, 12);
    s.workedAt = s.lastLook = now.millisecondsSinceEpoch;
    for (var i = 0; i < 10; i++) { s.rewardStep('today-$i', true); }
    expect(s.site!.left, 900);
    s.rewardStep('yesterday', true);
    expect(s.site!.left, 900);
    expect(s.stepCredits['yesterday']!.active, isFalse);
    expect(reload(s).stepRewardDays['${dayOf(now)}']!.length, 10);
  });

  test('undo returns only work actually banked when spare work was nearly full', () {
    final s = AppState.fresh()..spareHands = spareLimit - 3;
    s.rewardStep('piece', true);
    expect(s.spareHands, spareLimit);
    s.rewardStep('piece', false);
    expect((s.spareHands, s.stepDebt), (spareLimit - 3, 0));
  });
}
