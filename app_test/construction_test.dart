import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/civ.dart';
import 'package:habit_tracker/island.dart';
import 'package:habit_tracker/logic.dart';

void main() {
  late DateTime now;
  setUp(() { now = DateTime(2026, 12, 7, 8, 30); clock = () => now; });
  tearDown(() => clock = DateTime.now);
  AppState reload(AppState s) => AppState.fromJson(jsonDecode(jsonEncode(s.toJson())));
  AppState site() => AppState.fresh()..site = BuildSite('b0', 10000, 10000);

  test('time alone never builds: not in the plan, on days off, after a clock jump, or into spare hands', () {
    final s = site()..workDays.clear(), empty = AppState.fresh()..workDays.clear();
    for (final at in [DateTime(2026, 12, 7, 9, 30), DateTime(2026, 12, 7, 23), DateTime(2027, 12, 7, 23), DateTime(2026, 12, 7, 8, 30)]) {
      now = at;
      s.settle();
      empty.settle();
      expect((s.site!.left, empty.spareHands), (10000, 0), reason: '$at');
    }
  });

  test('a save from before version 12 keeps the fraction built at the new cost', () {
    AppState old(String id, int total, double left) => AppState.fromJson(jsonDecode(jsonEncode(
        (AppState.fresh()..built.addAll([0, 1, 2, 3])..site = BuildSite(id, total, left)).toJson()..['version'] = 11)));
    final field = old('b4', 300, 75);
    expect((field.site!.total, field.site!.left), (180, 45));
    expect((reload(field).site!.total, reload(field).site!.left), (180, 45));
    final upgrade = old('tools', 270, 135);
    expect((upgrade.site!.total, upgrade.site!.left), (upgradeTime(1), upgradeTime(1) / 2));
  });

  test('costs are shown as minutes of focus', () {
    final s = AppState.fresh();
    expect([for (final t in buildingTools) s.focusFor(t.minutes)], [12, 36, 90]);
    expect(s.focusFor(buildingTime(4)), 18);
    s.upgrades['tools'] = 2;
    expect(s.focusFor(120), 10);
  });

  test('focus and deed rates, including every functional upgrade', () {
    expect(focusWork(1, 1, 0), 15);
    expect(focusWork(1, 1, 3), 19.5);
    expect(focusWork(0, 0, 3), 0);
    expect(deedWork(20, 'todo', 0, 0), 100);
    expect(deedWork(20, 'learn', 2, 0), 150);
    expect(deedWork(20, 'training', 3, 2), 200);
    expect(deedWork(20, 'mobility', 0, 3), 250);
    final s = site()..upgrades['school'] = 1;
    final log = s.complete(s.habits.firstWhere((h) => h.id == 'body'), 'full');
    expect(s.site!.left, 9875);
    s.upgrades['school'] = 3;
    s.settle();
    expect(s.site!.left, 9875, reason: 'An upgrade never repays old deeds');
    s.undo(log);
    expect(s.site!.left, 10000);
  });

  test('spare hands cap at ten hours, flow into choices, and undo never un-finishes', () {
    final s = AppState.fresh()..spareHands = 90;
    expect(s.choose('b0'), true);
    expect(s.built, {0});
    expect(s.site, isNull);
    expect(s.spareHands, 40);
    final log = s.complete(s.habits.firstWhere((h) => h.id == 'body'), 'full');
    s.undo(log);
    expect(s.built, {0});
    expect(s.spareHands, 40);
    s.spareHands = 600;
    final back = reload(s);
    expect(back.spareHands, 600);
    final choice = back.choices.firstWhere((c) => c.building != null);
    expect(back.choose(choice.id), true);
    expect(back.built.length, 2);
    expect(back.spareHands, 600 - choice.minutes);
  });

  test('identical task names finished at the same time have independent, exact undo credits', () {
    final s = site()..todos.clear();
    final a = Todo('Same'), b = Todo('Same');
    s.todos.addAll([a, b]);
    s.setTodoDone(a, true);
    s.setTodoDone(b, true);
    expect(s.site!.left, 9900);
    expect(a.creditId, isNot(b.creditId));
    s.setTodoDone(a, false);
    expect(s.site!.left, 9950);
    s.upgrades['school'] = 3;
    final back = reload(s);
    back.setTodoDone(back.todos.last, false);
    expect(back.site!.left, 10000);
  });

  test('check-in undo returns only its credited work at the cap and keeps finished buildings with exact debt', () {
    final capped = AppState.fresh()..spareHands = 595;
    final t = capped.openWork.last;
    final log = capped.complete(capped.habits.firstWhere((h) => h.id == 'w1'), 'full', worked: t, finished: true);
    expect(capped.spareHands, 600);
    capped.undo(log);
    expect((capped.spareHands, capped.stepDebt, t.worked, t.doneAt), (595, 0, 0, null));
    final s = AppState.fresh()..site = BuildSite('b0', 50, 10);
    final task = s.openWork.first;
    final built = s.complete(s.habits.firstWhere((h) => h.id == 'w1'), 'full', worked: task);
    expect(s.built, {0});
    final back = reload(s);
    back.undo(back.logs.single);
    expect(back.built, {0});
    expect((back.spareHands, back.stepDebt), (0, 10));
    expect(back.todos.first.worked, 0);
    expect(s.complete(s.habits.firstWhere((h) => h.id == 'w1'), 'full', worked: task), same(built));
    expect(task.worked, 1, reason: 'A repeated check-in cannot pay or spend a block twice');
  });

  test('choices persist across looks and saves; all buildings remain reachable in any order', () {
    var s = AppState.fresh();
    final ids = s.choices.map((c) => c.id).toList();
    expect(ids.length, 3);
    expect(ids.where((id) => id.startsWith('b')).length, 2);
    expect(s.choices.firstWhere((c) => c.building != null).price, 0);
    now = now.add(const Duration(minutes: 1));
    s = reload(s);
    expect(s.choices.map((c) => c.id), ids);
    expect(buildChoices({0, 1, 2}, {}), contains('b3'));
    expect(buildChoices({for (var i = 0; i < 28; i++) i}, {for (final u in villageUpgrades) u.id: 3}), isEmpty);
    expect([for (var age = 0; age < 7; age++) buildingPrice(age)], [1, 1, 2, 2, 2, 3, 3]);
    for (var age = 0; age < 7; age++) {
      expect(buildingPrice(age), lessThanOrEqualTo(3));
      expect(upgradeTime(age), greaterThanOrEqualTo(60));
    }
    s.stars = 0;
    expect(s.choose('tools'), false);
    final pick = s.choices.where((c) => c.building != null).last;
    expect(s.choose(pick.id), true);
    expect(s.site!.id, pick.id);
  });

  test('stars, family residents and reward work are paid once for ordinary and guarded sessions', () {
    for (final guarded in [false, true]) {
      for (final minutes in [10, 25]) {
        final s = AppState.fresh()..upgrades['families'] = 2;
        s.startRound('w1', 'Work', minutes: minutes, guarded: guarded);
        final f = s.focus!;
        now = f.end;
        s.endFocus(['${f.start.millisecondsSinceEpoch}|off']);
        expect(s.reward!.earnedStars, guarded || minutes >= 25 ? 1 : 0);
        expect(s.reward!.work, minutes * 10);
        expect(s.residents, 4);
        final back = reload(s), stars = s.stars;
        back.endFocus([]);
        expect(back.stars, stars);
      }
    }
    final s = AppState.fresh()..rest = FocusRest(now, 4, 5);
    s.startRound('w1', 'Work', minutes: 10, guarded: true);
    now = s.focus!.end;
    s.endFocus([]);
    expect(s.reward!.earnedStars, 3);
  });

  test('character choice is free and required once on entering each new age', () {
    final s = AppState.fresh()..built.addAll([0, 1, 2, 3]);
    expect(s.characterPending, true);
    expect(s.choose(s.choices.first.id), false);
    final stars = s.stars;
    expect(s.chooseCharacter('Garden'), true);
    expect((s.character, s.stars, s.characterPending), ('Garden', stars, false));
    expect(reload(s).character, 'Garden');
    s.built.addAll([4, 5, 6, 7]);
    expect(s.chooseCharacter('Market'), true);
    for (final name in townCharacters) { expect(characterChatter[name]!.length, 4); }
  });

  test('an upgrade finished by a round keeps its identity in the saved reward', () {
    final s = AppState.fresh()..site = BuildSite('tools', 100, 100);
    s.startRound('w1', 'Work', minutes: 10, guarded: true);
    final f = s.focus!;
    now = f.end;
    s.endFocus(['${f.start.millisecondsSinceEpoch}|off']);
    expect(s.level('tools'), 1);
    expect(s.reward!.finishedSite, 'tools');
    expect(reload(s).reward!.finishedSite, 'tools');
    expect(s.stars, 5);
  });

  test('tools unlock at the right ages and cannot waste more than half', () {
    final s = site()..stars = 20;
    expect(s.canUseTool(0), true);
    expect(s.canUseTool(1), false);
    expect(s.useTool(0), true);
    expect((s.site!.left, s.stars), (9880, 18));
    s.site!.left = 59;
    expect(s.useTool(0), false);
    s.built.addAll([for (var i = 0; i < 12; i++) i]);
    s.site = BuildSite('b12', 1000, 1000);
    expect(s.canUseTool(1), true);
    expect(s.canUseTool(2), false);
    s.built.addAll([for (var i = 12; i < 20; i++) i]);
    expect(s.canUseTool(2), true);
    s.site = null;
    expect(s.canUseTool(0), false);
  });

  test('Dart and Kotlin share the exact trouble threshold and day hash vectors', () {
    final file = File('test/trouble_vectors.csv');
    for (final line in file.readAsLinesSync().skip(1)) {
      final v = line.split(',').map(int.parse).toList();
      int local(int ms) {
        if (ms == 0) return 0;
        final t = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
        return DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second, t.millisecond).millisecondsSinceEpoch;
      }
      expect(troubleDue(local(v[0]), local(v[1]), local(v[2]), local(v[3]), v[4] == 1, local(v[5]), local(v[6])), v[7] == 1, reason: line);
      expect(idleFrom(local(v[0]), local(v[1]), local(v[2])), local(v[10]), reason: line);
      expect(troubleKind(v[8]), v[9], reason: line);
    }
  });

  test('trouble starts exactly with fire-level idle, stalls without losses and stays single after a week', () {
    final s = site();
    now = DateTime(2026, 12, 7, 16, 29);
    s.settle();
    expect(s.trouble, isNull);
    now = now.add(const Duration(minutes: 1));
    s.settle();
    expect(s.trouble, troubleKind(dayOf(now)));
    expect(s.site!.left, 10000);
    final day = s.troubleDay, stars = s.stars;
    now = now.add(const Duration(days: 7));
    s.settle();
    expect((s.troubleDay, s.site!.left, s.stars), (day, 10000, stars));
    expect(s.greeting, 'You are back! We kept the fire going.');
    expect(reload(s).troubleDay, day);
  });

  test('days off, rounds and breaks never start trouble', () {
    final s = site()..workDays.clear();
    now = now.add(const Duration(hours: 8));
    s.settle();
    expect(s.trouble, isNull);
    s.workDays.addAll([1, 2, 3, 4, 5, 6, 7]);
    s.focus = FocusRun(now, 10, 'w1', 'Work', guarded: true);
    now = now.add(const Duration(hours: 5));
    s.settle();
    expect(s.trouble, isNull);
    s.focus = null;
    s.rest = FocusRest(now.add(const Duration(minutes: 20)), 2, 20);
    s.settle();
    expect(s.trouble, isNull);
  });

  test('early activity can reach the idle threshold before the plan, but trouble waits for the planned start', () {
    now = DateTime(2026, 12, 7, 8);
    final s = site()..lastStepAt = now.millisecondsSinceEpoch;
    for (final b in s.blocks) { b.start = 14 * 60; b.minutes = 120; }
    now = DateTime(2026, 12, 7, 13, 59);
    s.settle();
    expect(s.trouble, isNull);
    now = DateTime(2026, 12, 7, 14);
    s.settle();
    expect(s.trouble, troubleKind(dayOf(now)));
    expect(s.site!.left, 10000);
  });

  test('ordinary ten counted minutes or a full ten-minute round clear all four troubles', () {
    for (var kind = 0; kind < 4; kind++) {
      for (final guarded in [false, true]) {
        final s = site()..troubleDay = 20800 + kind;
        s.startRound('w1', 'Work', minutes: 10, guarded: guarded);
        now = s.focus!.end;
        s.endFocus([]);
        expect(s.troubleDay, isNull);
        expect(s.reward!.cleared, true);
        expect(s.greeting, 'All clear. Everyone saw what you did.');
      }
    }
    final s = site()..troubleDay = 20800;
    s.startRound('w1', 'Work', minutes: 10, guarded: true);
    now = now.add(const Duration(minutes: 9));
    s.endFocus([]);
    expect(s.troubleDay, isNotNull);
    final full = site()..troubleDay = 20800;
    full.startRound('w1', 'Work', minutes: 10, guarded: true);
    final f = full.focus!;
    now = f.end;
    full.endFocus(['${f.start.millisecondsSinceEpoch}|out']);
    expect(full.troubleDay, isNull, reason: 'A completed guarded round is a full round; chest eligibility is separate');
  });

  test('two finished things clear trouble; a task and its log are only one thing', () {
    final s = site()..troubleDay = 20800;
    final before = s.site!.left;
    s.complete(s.habits.firstWhere((h) => h.id == 'todo'), 'full');
    expect(s.site!.left, before, reason: 'A stalled site holds earned work until trouble clears');
    expect(s.troubleDeeds, 1);
    expect(s.trouble, isNotNull);
    s.finishWork(s.openWork.first.text);
    expect(s.trouble, isNull);
  });

  test('undo removes a recovery deed and a finished work task is counted only once', () {
    final s = site()..troubleDay = 20800;
    final first = s.complete(s.habits.firstWhere((h) => h.id == 'body'), 'full');
    expect(s.troubleDeeds, 1);
    s.undo(first);
    expect((s.troubleDeeds, s.heldWork), (0, 0));
    s.complete(s.habits.firstWhere((h) => h.id == 'w1'), 'full', worked: s.openWork.first, finished: true);
    expect(s.troubleDeeds, 1);
    expect(reload(s).troubleDeeds, 1);
    s.finishWork(s.openWork.first.text);
    expect(s.trouble, isNull);
  });

  test('every legacy save version keeps its fraction, placements, treasures, history and baseline earnings', () {
    for (var version = 1; version <= 8; version++) {
      final s = AppState.fresh();
      if (version > 2) s.sessions.add(FocusLog(now.subtract(const Duration(days: 1)), 27, 3, 'History'));
      s.logs.add(Log('body', now.subtract(const Duration(days: 1)), 'full'));
      s.found.add(FoundTreasure('t1_0', now, (11, 11)));
      final old = World(s.units), data = s.toJson()..remove('built')..['version'] = version;
      if (version <= 2) {
        data.remove('blocks');
        (data['habits'] as List).removeWhere((h) => isWork(h['id']));
      }
      final back = AppState.fromJson(jsonDecode(jsonEncode(data)));
      expect(back.built, old.built, reason: 'v$version');
      expect(back.site!.left / back.site!.total, closeTo(1 - old.progress, 0.000001));
      expect(back.stars, (3 + s.sessions.length ~/ 5).clamp(3, 10));
      expect(back.found.single.id, 't1_0');
      expect(back.logs.single.toJson(), s.logs.single.toJson());
      final left = back.site!.left;
      expect(reload(back).site!.left, left, reason: 'Old deeds must never be paid again');
      expect(back.sessions.length, s.sessions.length);
    }
  });

  test('the island holds 28 buildings, 24 treasures and eight independently movable upgrades', () {
    final s = AppState.fresh()..built.addAll([for (var i = 0; i < 28; i++) i]);
    s.upgrades.addAll({for (final u in villageUpgrades) u.id: 3});
    s.found.addAll([for (final t in treasures) FoundTreasure(t.id, now, (-1, -1))]);
    s.settle();
    expect((s.places.length, s.found.length, s.upgradePlaces.length), (28, 24, 8));
    final free = treasureLand(land(s.landUnits, s.places), s.places);
    final occupied = {...s.found.map((t) => t.place), ...s.upgradePlaces.values};
    expect(occupied.length, 32);
    expect(free.containsAll(occupied), true);
    final target = free.difference(occupied).first;
    expect(s.move(52, target), true);
    expect(s.move(28, target), false);
    expect(reload(s).upgradePlaces, s.upgradePlaces);
  });

  test('three full rounds a day, six days a week meet every pacing target', () {
    final s = AppState.fresh();
    final start = now;
    var workDay = 0, lastBuiltDay = 0, lastCount = 0, maxGap = 0, wait = 0, maxWait = 0;
    int? farmingDay, finishedDay;
    void record(int day) {
      final count = s.built.length + s.upgrades.values.fold<int>(0, (n, v) => n + v);
      if (count > lastCount) {
        final gap = workDay - lastBuiltDay;
        if (gap > maxGap) maxGap = gap;
        lastBuiltDay = workDay; lastCount = count;
      }
      if (s.world.age >= 1) farmingDay ??= day + 1;
    }
    for (var day = 0; day < 98 && finishedDay == null; day++) {
      if (day % 7 < 6) workDay++;
      for (var minute = 510; minute <= 1305; minute += 5) {
        now = DateTime(start.year, start.month, start.day + day, minute ~/ 60, minute % 60);
        s.settle();
        record(day);
        if (day % 7 < 6 && [540, 780, 1020].contains(minute)) {
          s.startRound('w1', 'Work', minutes: 25, guarded: true);
        }
        final f = s.focus;
        if (f != null && !now.isBefore(f.end)) {
          if (s.site == null) wait++;
          s.endFocus(['${f.start.millisecondsSinceEpoch}|off']);
          s.reward = null; s.rest = null;
          record(day);
        }
        if (s.focus == null) {
          if (s.characterPending) s.chooseCharacter('Garden');
          while (s.site == null && s.choices.isNotEmpty) {
            final affordable = s.choices.where((c) => c.price <= s.stars).toList()..sort((a, b) {
              final d = a.minutes.compareTo(b.minutes);
              return d == 0 ? a.id.compareTo(b.id) : d;
            });
            if (affordable.isEmpty) break;
            expect(s.choose(affordable.first.id), true);
            if (wait > maxWait) maxWait = wait;
            wait = 0;
            record(day);
          }
        }
        if (s.built.length == 28 && s.upgrades.values.fold<int>(0, (n, v) => n + v) == 24 && s.site == null) {
          finishedDay = day + 1;
          break;
        }
      }
    }
    expect(farmingDay, lessThanOrEqualTo(2));
    expect(maxGap, lessThanOrEqualTo(2));
    expect(maxWait, lessThanOrEqualTo(3));
    expect(finishedDay, isNotNull);
    final days = finishedDay!;
    expect(days / 7, inInclusiveRange(6, 14));
    // Printed by the external Flutter harness, alongside the source-derived Python model.
    // ignore: avoid_print
    print('Village simulation: $days days, ${days / 7} weeks, farming day $farmingDay, max gap $maxGap work days, max wait $maxWait rounds');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
