import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/civ.dart';
import 'package:habit_tracker/logic.dart';

void main() {
  setUp(() => clock = () => DateTime(2026, 12, 14, 11));
  tearDown(() => clock = DateTime.now);
  final start = DateTime(2026, 12, 14, 11);
  String at(int minute, String kind) => '${start.add(Duration(minutes: minute)).millisecondsSinceEpoch}|$kind';
  (int, int) split(int minutes, List<String> events) {
    final t = splitSession(start, start.add(Duration(minutes: minutes)), events);
    return (t.away.inMinutes, t.open.inMinutes);
  }

  test('the world grows building by building, age by age, and has an end', () {
    expect((World(0).age, World(0).building, World(0).name), (0, 0, 'Campfire'));
    expect((World(9).finished, World(10).finished, World(10).name), (0, 1, 'Leaf hut'));
    expect((World(25).progress, World(25).minutesLeft, World(25).stage(0, 0), World(25).stage(0, 2)), (0.5, 8, 1, 0));
    final stoneAge = ages.first.buildings.fold(0, (n, b) => n + b.$2);
    expect((World(stoneAge).age, World(stoneAge).building), (1, 0));
    final all = ages.expand((a) => a.buildings).fold(0, (n, b) => n + b.$2);
    expect((World(all - 1).complete, World(all).complete, World(all + 999).finished, World(all).stage(6, 3)), (false, true, 28, 1));
  });

  test('pacing: a building on the first session, the stone age within a first good day', () {
    expect(World(25 * awayRate).finished, greaterThanOrEqualTo(2));
    expect(World(3 * 25 * awayRate).age, 1);
  });

  test('every building has a picture', () {
    for (final a in ages) {
      expect(a.buildings.length, 4);
      for (var i = 0; i < 4; i++) {
        expect(File('assets/world/${a.id}_$i.png').existsSync(), true, reason: '${a.id} $i');
      }
    }
  });

  test('screen off counts as away, the open app as open, other apps as nothing', () {
    expect(split(25, []), (0, 25));
    expect(split(25, [at(1, 'off')]), (24, 1));
    expect(split(25, [at(1, 'off'), at(11, 'in'), at(12, 'out'), at(20, 'in'), at(21, 'off')]), (14, 3));
    expect(split(25, [at(5, 'out')]), (0, 5));
  });

  test('a long run keeps counting past the end, up to the limit', () {
    expect(split(60, [at(0, 'off')]), (60, 0));
    expect(split(600, [at(0, 'off')]), (longestSession, 0));
  });

  test('odd clocks and leftover events do no harm', () {
    expect(split(10, [at(-5, 'off'), at(2, 'in')]), (2, 8));
    expect(split(10, [at(50, 'off')]), (0, 10));
  });

  test('ending a session keeps what it earned, however short, and survives a restart', () {
    var s = AppState.fresh()..choose('b0');
    clock = () => start;
    s.focus = FocusRun(start, 25, 'w1', 'Email');
    s = AppState.fromJson(jsonDecode(jsonEncode(s.toJson())));
    clock = () => start.add(const Duration(minutes: 8));
    final log = s.endFocus([at(1, 'off')])!;
    expect((log.away, log.open, log.units, s.units, s.focus), (7, 1, 15, 15, null));
    expect(s.world.finished, 1);
    expect(s.reward!.finishedSite, 'b0');
    s.settle();
    expect(s.places.length, 1);
    expect(AppState.fromJson(jsonDecode(jsonEncode(s.toJson()))).units, 15);
    s.focus = FocusRun(clock(), 25, 'w1', 'Email');
    expect((s.endFocus([]), s.sessions.length), (null, 1));
  });

  test('finishing a work task after a session leaves the day blocks alone', () {
    final s = AppState.fresh();
    clock = () => start;
    final t = s.openWork.first;
    s.finishWork(t.text);
    expect((t.doneAt, s.logs.length, s.workFor('w2', dayOf(start))!.text == t.text), (start, 0, false));
  });

  test('version 3 data keeps its progress and does not celebrate old ages', () {
    final s = AppState.fresh();
    for (var i = 0; i < 12; i++) {
      s.logs.add(Log('body', start.subtract(Duration(days: i)), 'full'));
    }
    final v3 = s.toJson()
      ..remove('built')
      ..remove('sessions')
      ..remove('focus')
      ..remove('focusMinutes')
      ..remove('seenAge')
      ..remove('places');
    final back = AppState.fromJson(jsonDecode(jsonEncode(v3)));
    expect((back.units, back.world.age, back.seenAge, back.focusMinutes), (240, 1, 1, 25));
    expect(back.places.length, back.world.finished + 1);
  });
}
