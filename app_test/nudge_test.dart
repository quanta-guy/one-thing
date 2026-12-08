import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/civ.dart';
import 'package:habit_tracker/logic.dart';
import 'package:habit_tracker/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => clock = DateTime.now);
  final now = DateTime(2026, 12, 14, 14);
  setUp(() => clock = () => now);

  test('nudge data includes recurring times and the latest meaningful activity', () {
    final s = AppState.fresh();
    expect(s.nudgeData, {'lastActive': 0, 'startMinute': 510, 'endMinute': 1305,
      'workDays': [1, 2, 3, 4, 5, 6], 'focusUntil': 0, 'restUntil': 0, 'troubleDay': -1, 'focusActive': false,
      'task': s.sessionLabel(s.current!), 'hideTaskNames': false, 'pickDay': -1, 'minutes': 25});
    s.sessions.add(FocusLog(now, 1, 0, 'work', end: now.add(const Duration(minutes: 20))));
    expect(s.nudgeData['lastActive'], now.add(const Duration(minutes: 20)).millisecondsSinceEpoch);
    s.logs.add(Log('body', now.add(const Duration(minutes: 21)), 'tiny'));
    expect(s.nudgeData['lastActive'], now.add(const Duration(minutes: 21)).millisecondsSinceEpoch);
    s.todos.first.doneAt = now.add(const Duration(minutes: 22));
    expect(s.nudgeData['lastActive'], now.add(const Duration(minutes: 22)).millisecondsSinceEpoch);
    s.topics.first.doneAt = now.add(const Duration(minutes: 23));
    s.logs.add(Log('body', now.add(const Duration(hours: 1)), 'skip'));
    expect(s.nudgeData['lastActive'], now.add(const Duration(minutes: 23)).millisecondsSinceEpoch);
    s.blocks.last
      ..start = 23 * 60 + 30
      ..minutes = 120;
    s.workDays
      ..clear()
      ..addAll([7, 1]);
    s.focus = FocusRun(now, 10, 'learn', 'Learn', fire: true);
    expect(s.nudgeData['endMinute'], 25 * 60 + 30);
    expect(s.nudgeData['workDays'], [1, 7]);
    expect(s.nudgeData['focusUntil'], now.add(const Duration(minutes: 10)).millisecondsSinceEpoch);
    expect(s.nudgeData['restUntil'], 0);
    s.focus = FocusRun(now, 10, 'learn', 'Learn', guarded: true);
    expect(s.nudgeData['restUntil'], now.add(const Duration(minutes: 13)).millisecondsSinceEpoch);
  });

  test('recent check-ins, even short sessions, steps and running work or breaks drop nudges', () {
    final s = AppState.fresh();
    expect(s.dropNudge(now), false);
    s.pick = Pick('work', s.openWork.last.text);
    expect(s.nudgeData['task'], s.pick!.text);
    final source = s.stepsForPick(s.pick!);
    source.steps.add(TaskStep('First piece'));
    source.setDone(source.steps.last, true);
    expect(s.lastActivity, now.millisecondsSinceEpoch);
    expect(s.dropNudge(now.add(const Duration(minutes: 59, seconds: 59))), true);
    expect(s.dropNudge(now.add(const Duration(minutes: 60))), false);
    expect(AppState.fromJson(jsonDecode(jsonEncode(s.toJson()))).lastStepAt, s.lastStepAt);
    s.focus = FocusRun(now, 10, 'w1', s.pick!.text);
    expect(s.dropNudge(now.add(const Duration(minutes: 5))), true);
    expect(s.dropNudge(now.add(const Duration(hours: 2))), false);
    clock = () => now.add(const Duration(seconds: 2));
    s.endFocus([]);
    expect(s.dropNudge(clock().add(const Duration(minutes: 59))), true);
    s.rest = FocusRest(clock().add(const Duration(minutes: 5)), 2, 5);
    expect(s.dropNudge(clock()), true);
    s.rest = null;
    clock = () => now.add(const Duration(hours: 2));
    s.complete(s.habits.firstWhere((h) => h.id == 'body'), 'full');
    expect(s.dropNudge(clock().add(const Duration(minutes: 59))), true);
  });

  test('nudge sends changes once, including session starts and stops; failed sends retry', () async {
    final calls = <Map<Object?, Object?>>[];
    var fail = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('inbox'), (c) async {
      expect(c.method, 'nudge');
      if (fail) throw PlatformException(code: 'unavailable');
      calls.add(Map<Object?, Object?>.from(c.arguments as Map));
      return null;
    });
    final local = Store();
    await Future.wait([local.sendNudge(), local.sendNudge(), local.sendNudge()]);
    expect(calls.length, 1);
    local.state.todos.add(Todo('Open task'));
    await local.sendNudge();
    expect(calls.length, 1);
    local.state.focus = FocusRun(now, 10, 'w1', 'Work');
    await local.sendNudge();
    expect(calls.last['focusUntil'], now.add(const Duration(minutes: 10)).millisecondsSinceEpoch);
    clock = () => now.add(const Duration(seconds: 10));
    expect(local.state.endFocus([]), isNull);
    await local.sendNudge();
    expect(calls.last['focusUntil'], 0);
    expect(calls.last['lastActive'], clock().millisecondsSinceEpoch);
    expect(calls.length, 3);
    local.state.blocks.first.start++;
    fail = true;
    await local.sendNudge();
    fail = false;
    await local.sendNudge();
    await local.sendNudge();
    expect(calls.length, 4);
  });

  test('new saves retain fire and session ends; version 5 saves load with safe defaults', () {
    final s = AppState.fresh()..focus = FocusRun(now, 10, 'learn', 'Learn', fire: true);
    final saved = jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>;
    expect(AppState.fromJson(saved).focus!.fire, true);
    (saved['focus'] as Map).remove('fire');
    saved.remove('lastSessionEnd');
    saved['sessions'] = [FocusLog(now, 10, 5, 'Work').toJson()..remove('end')];
    final old = AppState.fromJson(saved);
    expect(old.focus!.fire, false);
    expect(old.sessions.single.end, now.add(const Duration(minutes: 15)));
    expect(old.lastSessionEnd, 0);
    clock = () => now.add(const Duration(minutes: 18));
    old.endFocus([]);
    final back = AppState.fromJson(jsonDecode(jsonEncode(old.toJson())));
    expect(back.sessions.last.end, clock());
    expect(back.nudgeData['lastActive'], clock().millisecondsSinceEpoch);
  });

  test('GO accepts supported lengths and ignores other extras without changing the saved length', () async {
    Object request = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('inbox'), (_) async => request);
    final local = Store()..state.focusMinutes = 50;
    expect(await local.takeGo(), isNull);
    request = true; // the original town widget handoff still works
    expect(await local.takeGo(), (minutes: null, fire: false));
    for (final value in [10, 25, 50, 0, -10, 120, '10', 10.0, null]) {
      request = {'minutes': value, 'fire': true};
      expect((await local.takeGo())!.minutes, value is int && [10, 25, 50].contains(value) ? value : null);
    }
    expect(local.state.focusMinutes, 50);
  });
}
