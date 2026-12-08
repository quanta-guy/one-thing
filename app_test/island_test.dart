import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/civ.dart';
import 'package:habit_tracker/island.dart';
import 'package:habit_tracker/logic.dart';

void main() {
  final now = DateTime(2026, 12, 14, 11);
  setUp(() => clock = () => now);
  tearDown(() => clock = DateTime.now);
  final costs = ages.expand((a) => a.buildings).map((b) => b.$2).toList();
  final total = costs.reduce((a, b) => a + b);
  void units(AppState s, int n) {
    s.sessions..clear()..add(FocusLog(now, 0, n, 'test'));
    final old = World(n);
    s.built..clear()..addAll(old.built);
    s.site = old.complete ? null : BuildSite('b${old.siteBuilding}', buildingTime(old.siteBuilding!),
        buildingTime(old.siteBuilding!) * (1 - old.progress));
    s.settle();
  }

  test('land grows monotonically, early sessions add cells, and the grid has a margin', () {
    expect(landOrder.length, 21 * 21);
    expect(landOrder.toSet().length, landOrder.length);
    expect(landOrder.every((c) => c.$1 >= 2 && c.$2 >= 2 && c.$1 < size - 2 && c.$2 < size - 2), true);
    var previous = land(0, {});
    for (var n = 1; n <= total; n++) {
      final next = land(n, {});
      expect(next.containsAll(previous), true, reason: '$n units');
      expect(next.length, landCount(n));
      previous = next;
    }
    expect(landCount(1), greaterThan(landCount(0)));
    expect(landCount(10), greaterThan(landCount(1)));
    expect(landCount(1 << 30), landOrder.length);
  });

  test('automatic placement reaches the end with gaps and connected roads', () {
    final s = AppState.fresh(), other = AppState.fresh();
    var earned = 0;
    for (var step = 0; step <= costs.length; step++) {
      units(s, earned);
      units(other, earned);
      final ground = land(s.units, s.places), paths = roads(s.places, land(s.units, s.places));
      expect(s.places.length, step == 28 ? 28 : step + 1);
      expect(s.places, other.places);
      for (final e in s.places.entries) {
        expect(fits(e.value, e.key, ground, s.places), true, reason: 'building ${e.key} at step $step');
        expect(paths.contains(front(e.value)), true);
        final path = route(paths, front(s.places[0]!), front(e.value));
        expect(path, isNotEmpty, reason: 'road to ${e.key} at step $step');
        for (var i = 1; i < path.length; i++) {
          expect(neighbors(path[i - 1]).contains(path[i]), true);
        }
      }
      final occupied = {for (final p in s.places.values) ...footprint(p)};
      expect(occupied.length, s.places.length * 4);
      expect(paths.intersection(occupied), isEmpty);
      expect(ground.containsAll(paths), true);
      expect(roads(Map.fromEntries(s.places.entries.toList().reversed), ground), paths);
      if (step < costs.length) earned += costs[step];
    }
    expect(s.world.complete, true);
  });

  test('placement, routes, decoration and coast are deterministic', () {
    final s = AppState.fresh();
    units(s, 4500);
    final ground = land(s.units, s.places), paths = roads(s.places, land(s.units, s.places));
    expect(land(s.units, Map.of(s.places)), ground);
    expect(roads(Map.of(s.places), Set.of(ground)), paths);
    final first = front(s.places[0]!), last = front(s.places.values.last);
    expect(route(paths, first, last), route(Set.of(paths), first, last));
    expect(route(paths, (-1, -1), last), isEmpty);
    final decorations = [for (final c in landOrder) decor(c)];
    expect(decorations, [for (final c in landOrder) decor(c)]);
    expect(decorations.every((n) => n >= 0 && n <= 4), true);
    expect(decorations.where((n) => n != 0).length / decorations.length, inInclusiveRange(0.25, 0.35));
  });

  test('fits and moves require land, ownership and a full cell gap', () {
    final allLand = landOrder.toSet(), places = <int, Cell>{0: (10, 10)};
    expect(fits((10, 10), 0, allLand, places), true);
    expect(fits((10, 10), 1, allLand, places), false);
    expect(fits((12, 10), 1, allLand, places), false);
    expect(fits((12, 12), 1, allLand, places), false);
    expect(fits((13, 10), 1, allLand, places), true);
    expect(fits((20, 20), 1, allLand.difference({(21, 21)}), places), false);
    expect(fits((-1, 0), 1, allLand, places), false);
    final s = AppState.fresh();
    units(s, 100000);
    final before = Map.of(s.places);
    expect(s.move(0, s.places[1]!), false);
    expect(s.move(0, (0, 0)), false);
    expect(s.move(27, s.places[0]!), false);
    expect(s.places, before);
    final target = freeSpot(0, land(s.units, s.places), {for (final e in s.places.entries) e.key: e.value, 99: s.places[0]!});
    expect(target, isNotNull);
    expect(s.move(0, target!), true);
    expect(s.places[0], target);
  });

  test('undo keeps placed buildings and their rings on land', () {
    final s = AppState.fresh();
    units(s, total);
    final places = Map.of(s.places);
    s.sessions.clear();
    s.settle();
    expect(s.units, 0);
    expect(s.places, places);
    final ground = land(s.units, s.places);
    for (final at in places.values) {
      for (var x = at.$1 - 1; x <= at.$1 + 2; x++) {
        for (var y = at.$2 - 1; y <= at.$2 + 2; y++) {
          expect(ground.contains((x, y)), true);
        }
      }
    }
  });

  test('saved placements round-trip, and version 4 settles without losing progress', () {
    final s = AppState.fresh();
    units(s, 100000);
    final target = freeSpot(0, land(s.units, s.places), {for (final e in s.places.entries) e.key: e.value, 99: s.places[0]!})!;
    expect(s.move(0, target), true);
    s.focus = FocusRun(now, 50, 'learn', 'Read');
    s.logs.add(Log('body', now, 'tiny'));
    s.seenAge = s.world.age;
    final raw = jsonEncode(s.toJson()), back = AppState.fromJson(jsonDecode(raw));
    expect(jsonEncode(back.toJson()), raw);
    expect(back.places, s.places);
    for (final n in [5000, 100000]) {
      final source = n == 100000 ? s : AppState.fresh();
      if (n == 5000) units(source, n);
      final old = source.toJson()..remove('places')..remove('built');
      final migrated = AppState.fromJson(jsonDecode(jsonEncode(old)));
      expect(migrated.places.length, migrated.world.finished + (migrated.world.complete ? 0 : 1));
      expect(migrated.units, source.units);
    }
  });
}
