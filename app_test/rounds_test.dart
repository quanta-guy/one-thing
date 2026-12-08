import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/civ.dart';
import 'package:habit_tracker/island.dart';
import 'package:habit_tracker/logic.dart';

void main() {
  final start = DateTime(2026, 12, 14, 11);
  var now = start;
  setUp(() { now = start; clock = () => now; });
  tearDown(() => clock = DateTime.now);
  AppState reload(AppState s) => AppState.fromJson(jsonDecode(jsonEncode(s.toJson())));
  String at(int seconds, String kind) => '${start.add(Duration(seconds: seconds)).millisecondsSinceEpoch}|$kind';

  test('ordinary sessions build and add residents without rounds, rest, shields or treasure', () {
    final s = AppState.fresh()..startRound('w1', 'Work', minutes: 10);
    final run = s.focus!;
    expect(run.guarded, false);
    expect(s.shieldUntil, 0);
    expect(reload(s).focus!.guarded, false);
    now = run.end;
    expect(earnsChest(run, now, []), false);
    s.endFocus([]);
    expect((s.units, s.sessions.length, s.residents), (10, 1, 2));
    expect((s.rest, s.reward!.full, s.reward!.prize, s.shieldUntil), (null, false, null, 0));
    expect(s.found, isEmpty);
  });

  test('guarded runs survive reload and ordinary Go cannot replace a break or reward', () {
    final s = AppState.fresh()..startRound('w1', 'Work', minutes: 10, guarded: true);
    expect(reload(s).focus!.guarded, true);
    expect(s.shieldUntil, s.focus!.shieldEnd.millisecondsSinceEpoch);
    now = s.focus!.end;
    s.endFocus([]);
    final raw = jsonEncode(s.toJson());
    s.startRound('todo', 'Own');
    expect(jsonEncode(s.toJson()), raw);
    expect(reload(s).reward!.run.guarded, true);
  });

  test('only a full round with at least half its planned time counted earns a chest', () {
    final f = FocusRun(start, 10, 'w1', 'Work', guarded: true);
    expect(earnsChest(f, f.end.subtract(const Duration(seconds: 1)), []), false);
    expect(earnsChest(f, f.end, []), true);
    expect(earnsChest(f, f.end, [at(0, 'off')]), true);
    expect(earnsChest(f, f.end, [at(300, 'out')]), true);
    expect(earnsChest(f, f.end, [at(299, 'out')]), false);
    // Returning late cannot turn time after the planned end into a chest.
    expect(earnsChest(f, f.end.add(const Duration(hours: 1)), [at(0, 'out'), at(600, 'in')]), false);
    expect(earnsChest(f, f.end, [at(0, 'out'), at(300, 'off')]), true);
  });

  test('chests give the goat first, draw deterministically, never repeat, then give bricks', () {
    expect(treasures.length, 24);
    expect(treasures.map((t) => t.id).toSet().length, 24);
    expect(drawTreasure({})!.name, 'Goat');
    expect(drawTreasure({}, golden: true)!.id, 't1_0');
    for (final golden in [false, true]) {
      final owned = <String>{};
      for (var i = 0; i < 24; i++) {
        final a = drawTreasure(owned, golden: golden)!, b = drawTreasure(Set.of(owned), golden: golden)!;
        expect(a.id, b.id);
        expect(owned.contains(a.id), false);
        if (golden && i > 0 && treasures.any((t) => t.rarity != 'Common' && !owned.contains(t.id))) {
          expect(a.rarity, isNot('Common'));
        }
        owned.add(a.id);
      }
      expect(drawTreasure(owned, golden: golden), isNull);
    }
    final commons = {for (final t in treasures) if (t.rarity == 'Common') t.id};
    expect(drawTreasure(commons)!.rarity, isNot('Common'));
    final rareAndEpic = {for (final t in treasures) if (t.rarity != 'Common') t.id};
    expect(drawTreasure(rareAndEpic, golden: true)!.rarity, 'Common');
    // With both pools available, normal chests favour common without excluding rare.
    final rarities = {for (var n = 1; n < 12; n++) drawTreasure(treasures.take(n).map((t) => t.id).toSet())!.rarity};
    expect(rarities, containsAll(['Common', 'Rare']));
  });

  test('session, prize, placement and pending reward are saved together and never paid twice', () {
    var s = AppState.fresh()..startRound('w1', 'Work', minutes: 10, guarded: true);
    now = s.focus!.end;
    s.endFocus([]);
    expect((s.found.single.id, s.reward!.prize, s.focus, s.rest!.nextRound), ('t1_0', 't1_0', null, 2));
    final raw = jsonEncode(s.toJson());
    s = reload(s);
    expect(s.endFocus([]), isNull);
    expect(jsonEncode(s.toJson()), raw);
    expect((s.found.single.at, s.found.single.place), (now, reload(s).found.single.place));
  });

  test('short rounds keep their work and mostly-elsewhere full rounds still advance', () {
    final s = AppState.fresh()..startRound('w1', 'Work', minutes: 10, guarded: true);
    now = start.add(const Duration(minutes: 4));
    s.endFocus([]);
    expect((s.units, s.found.length, s.reward!.full, s.reward!.prize, s.rest), (4, 0, false, null, null));
    s.startRound('w1', 'Work', minutes: 10, guarded: true);
    final f = s.focus!;
    now = f.end;
    s.endFocus(['${f.start.millisecondsSinceEpoch}|out']);
    expect((s.found.length, s.reward!.full, s.reward!.prize, s.rest!.nextRound), (0, true, null, 2));
  });

  test('rounds 1 through 4, each rhythm, early break skips, long break and the new set', () {
    for (final minutes in [10, 25, 50]) {
      final s = AppState.fresh()..focusMinutes = minutes;
      for (var round = 1; round <= 5; round++) {
        s.startRound('w1', 'Work', guarded: true);
        final f = s.focus!;
        expect(f.round, (round - 1) % 4 + 1);
        expect(f.shieldEnd, f.end.add(Duration(minutes: round == 4 ? 0 : shortBreak(minutes))));
        expect(s.rest, isNull);
        now = f.end;
        s.endFocus([]);
        final rest = s.rest!;
        expect(rest.minutes, round == 4 ? 20 : shortBreak(minutes));
        expect(rest.until, now.add(Duration(minutes: rest.minutes)));
        expect(rest.nextRound, round % 4 + 1);
        // Immediately starting again is allowed and keeps the counter.
        s.reward = null;
      }
    }
  });

  test('rest survives reload up to 60 minutes after its end, then the counter resets', () {
    var s = AppState.fresh()..startRound('todo', 'Own', minutes: 10, guarded: true);
    now = s.focus!.end;
    s.endFocus([]);
    final until = s.rest!.until;
    now = until.add(const Duration(minutes: 60));
    s = reload(s);
    expect(s.rest!.nextRound, 2);
    now = now.add(const Duration(seconds: 1));
    s = reload(s);
    expect(s.rest, isNull);
    s.startRound('todo', 'Own', guarded: true);
    expect(s.focus!.round, 1);
  });

  test('every full round after 24 treasures gives exactly 20 saved world units', () {
    var s = AppState.fresh();
    for (var i = 0; i < 26; i++) {
      s.startRound('w1', 'Work', minutes: 10, guarded: true);
      now = s.focus!.end;
      s.endFocus([]);
      s = reload(s);
    }
    expect((s.found.length, s.bricks, s.units, s.reward!.prize), (24, 40, 300, 'bricks'));
    s.endFocus([]);
    expect(s.bricks, 40);
  });

  test('old saves keep all progress, task data, running session and placements', () {
    final s = AppState.fresh()..startRound('learn', 'Read', guarded: true);
    s.sessions.add(FocusLog(start, 20, 4, 'Earlier'));
    s.todos.first.doneAt = start;
    s.logs.add(Log('body', start, 'full'));
    s.settle();
    final old = s.toJson();
    old.remove('built');
    for (final key in ['rest', 'reward', 'treasures', 'bricks', 'shieldUntil']) { old.remove(key); }
    (old['focus'] as Map)..remove('round')..remove('guarded');
    old['shieldUntil'] = start.add(const Duration(hours: 1)).millisecondsSinceEpoch;
    final back = AppState.fromJson(jsonDecode(jsonEncode(old)));
    expect(back.units, s.units);
    expect(back.places.entries, containsAll(s.places.entries));
    expect(back.todos.first.doneAt, start);
    expect(back.sessions.single.toJson(), s.sessions.single.toJson());
    expect((back.focus!.round, back.rest, back.reward, back.bricks), (1, null, null, 0));
    expect(back.found, isEmpty);
    expect((back.focus!.guarded, back.shieldUntil), (false, 0));
    now = back.focus!.end;
    back.endFocus([]);
    expect((back.rest, back.reward!.prize, back.found.length), (null, null, 0));
  });

  test('all 24 treasures fit from the first land to all 28 buildings and yield automatically', () {
    final s = AppState.fresh();
    s.found.addAll([for (final t in treasures) FoundTreasure(t.id, start, (-1, -1))]);
    var earned = 0;
    final costs = ages.expand((a) => a.buildings).map((b) => b.$2).toList();
    for (var step = 0; step <= 28; step++) {
      s.sessions..clear()..add(FocusLog(start, 0, earned, 'World'));
      final old = World(earned);
      s.built..clear()..addAll(old.built);
      s.site = old.complete ? null : BuildSite('b${old.siteBuilding}', buildingTime(old.siteBuilding!),
          buildingTime(old.siteBuilding!) * (1 - old.progress));
      s.settle();
      final free = treasureLand(land(s.units, s.places), s.places);
      expect(s.found.map((t) => t.place).toSet().length, 24);
      expect(s.found.every((t) => free.contains(t.place)), true, reason: 'step $step');
      expect(s.places.length, step == 28 ? 28 : step + 1);
      if (step < 28) earned += costs[step];
    }
    final ground = land(s.units, s.places);
    final target = ground.where((c) => fits(c, 0, ground, s.places) && c != s.places[0]).first;
    final occupied = footprint(target).first;
    s.found.first.place = occupied;
    final oldPlace = s.places[0]!;
    final newRoads = roads({...s.places, 0: target}, ground).difference(roads(s.places, ground));
    expect(newRoads, isNotEmpty);
    s.found.last.place = newRoads.first;
    expect(s.move(0, target), true);
    expect(s.places[0], target);
    expect(s.found.last.place, isNot(newRoads.first));
    final t = s.found.first;
    final free = treasureLand(land(s.units, s.places), s.places)..removeAll(s.found.skip(1).map((t) => t.place));
    int distance(Cell c) => (c.$1 - occupied.$1).abs() + (c.$2 - occupied.$2).abs();
    expect(distance(t.place), free.map(distance).reduce((a, b) => a < b ? a : b));
    expect(s.moveTreasure(0, target), false);
    expect(s.moveTreasure(0, roads(s.places, land(s.units, s.places)).first), false);
    expect(s.moveTreasure(0, s.found[1].place), false);
    expect(s.moveTreasure(23, (-1, -1)), false);
    expect(s.moveTreasure(24, oldPlace), false);
    final valid = free.where((c) => c != t.place).first;
    expect(s.moveTreasure(0, valid), true);
    expect(s.found.first.place, valid);
    expect(AppState.fresh().moveTreasure(0, valid), false);
    expect(reload(s).treasurePlaces, s.treasurePlaces);
  });
}
