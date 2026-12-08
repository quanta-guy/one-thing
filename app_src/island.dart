import 'dart:collection';
import 'dart:math';

typedef Cell = (int, int);
const size = 25;

int _hash(Cell c) => ((c.$1 * 73856093) ^ (c.$2 * 19349663) ^ 83492791) & 0x7fffffff;
double _distance(Cell c) => pow(c.$1 - 11.5, 2).toDouble() + pow(c.$2 - 11.5, 2).toDouble();
int _compare(Cell a, Cell b) {
  final d = _distance(a).compareTo(_distance(b));
  return d != 0 ? d : (a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
}

final List<Cell> landOrder = List.unmodifiable([
  for (var x = 2; x < size - 2; x++)
    for (var y = 2; y < size - 2; y++) (x, y),
]..sort((a, b) {
    double score(Cell c) => sqrt(pow(c.$1 - 12, 2) + pow(c.$2 - 12, 2)) + (_hash(c) % 100) / 500;
    final d = score(a).compareTo(score(b));
    return d != 0 ? d : _compare(a, b);
  }));

int landCount(int units) => min(landOrder.length, (45 + 3.1 * sqrt(max(0, units))).floor());

Iterable<Cell> footprint(Cell at) sync* {
  for (var x = at.$1; x <= at.$1 + 1; x++) {
    for (var y = at.$2; y <= at.$2 + 1; y++) {
      yield (x, y);
    }
  }
}

Cell front(Cell at) => (at.$1 + 1, at.$2 + 2);
Iterable<Cell> neighbors(Cell c) => [(c.$1 - 1, c.$2), (c.$1, c.$2 - 1), (c.$1 + 1, c.$2), (c.$1, c.$2 + 1)];

Set<Cell> land(int units, Map<int, Cell> places) => {
  ...landOrder.take(landCount(units)),
  for (final at in places.values)
    for (var x = at.$1 - 1; x <= at.$1 + 2; x++)
      for (var y = at.$2 - 1; y <= at.$2 + 2; y++)
        if (x >= 0 && y >= 0 && x < size && y < size) (x, y),
};

bool fits(Cell at, int building, Set<Cell> land, Map<int, Cell> places) {
  if (at.$1 < 1 || at.$2 < 1 || at.$1 > size - 3 || at.$2 > size - 3 || !footprint(at).every(land.contains)) return false;
  for (final e in places.entries) {
    if (e.key != building && (at.$1 - e.value.$1).abs() < 3 && (at.$2 - e.value.$2).abs() < 3) return false;
  }
  return true;
}

Cell? freeSpot(int building, Set<Cell> land, Map<int, Cell> places) {
  final spots = land.toList()..sort(_compare);
  for (final c in spots) {
    if (fits(c, building, land, places)) return c;
  }
  return null;
}

List<Cell> _path(Set<Cell> cells, Cell from, bool Function(Cell) goal) {
  if (!cells.contains(from)) return [];
  final queue = Queue<Cell>()..add(from), previous = <Cell, Cell?>{from: null};
  while (queue.isNotEmpty) {
    final c = queue.removeFirst();
    if (goal(c)) {
      final path = <Cell>[];
      Cell? at = c;
      while (at != null) {
        path.add(at);
        at = previous[at];
      }
      return path.reversed.toList();
    }
    for (final n in neighbors(c)) {
      if (cells.contains(n) && !previous.containsKey(n)) {
        previous[n] = c;
        queue.add(n);
      }
    }
  }
  return [];
}

Set<Cell> roads(Map<int, Cell> places, Set<Cell> land) {
  if (places.isEmpty) return {};
  final walkable = land.difference({for (final p in places.values) ...footprint(p)});
  final keys = places.keys.toList()..sort();
  final out = <Cell>{front(places[keys.first]!)};
  for (final key in keys.skip(1)) {
    out.addAll(_path(walkable, front(places[key]!), out.contains));
  }
  // With just one building there is still a little path to potter along.
  if (keys.length == 1) out.addAll(neighbors(out.first).where(walkable.contains));
  return out;
}

List<Cell> route(Set<Cell> roads, Cell from, Cell to) => _path(roads, from, (c) => c == to);

/// One-cell treasures yield to roads and footprints; new finds prefer the roadside.
Set<Cell> treasureLand(Set<Cell> land, Map<int, Cell> places) =>
    land.difference({...roads(places, land), for (final p in places.values) ...footprint(p)});

Cell? treasureSpot(Set<Cell> free, Set<Cell> roads, {Cell? near}) {
  int distance(Cell a, Cell b) => (a.$1 - b.$1).abs() + (a.$2 - b.$2).abs();
  int score(Cell c) => near != null ? distance(c, near) : roads.fold(size * 2, (n, r) => min(n, distance(c, r)));
  final spots = free.toList()..sort((a, b) {
    final d = score(a).compareTo(score(b));
    return d == 0 ? _compare(a, b) : d;
  });
  return spots.firstOrNull;
}

int decor(Cell c) {
  final h = _hash(c);
  return h % 10 < 3 ? 1 + (h ~/ 10) % 4 : 0;
}
