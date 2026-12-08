// The robot civilisation. It grows from focused time and finished things, and never shrinks from a missed day.

/// Legacy units for history and island growth. Construction uses focusWork instead.
const awayRate = 2, openRate = 1;

/// A session keeps counting past its planned end, so a good run is not cut short, up to this many minutes.
const longestSession = 120;

class Age {
  const Age(this.id, this.name, this.arrival, this.buildings, [this.residents = const []]);
  final String id, name, arrival;
  final List<(String name, int cost)> buildings; // legacy costs; choices may be built in any order
  final List<String> residents; // special robots who move in with this age
}

/// Early buildings take minutes and later ones hours. Many places are South Indian.
const ages = [
  Age('stone', 'Stone age', 'One robot, one idea.', [('Campfire', 10), ('Leaf hut', 30), ('Stone circle', 40), ('Painted cave', 50)], ['starter']),
  Age('farm', 'Farming age', 'Millet is up. Nobody has to wander any more.', [('Millet field', 60), ('Well', 80), ('Granary', 100), ('Bullock cart', 120)]),
  Age('brick', 'Brick town', 'Like Keezhadi: kilns, drains and good pots.', [('Brick kiln', 150), ('Courtyard house', 170), ('Pottery', 190), ('Stepped tank', 210)]),
  Age('trade', 'Trading town', 'Ships on the river, pepper in the market.', [('Market', 240), ('Gate tower', 270), ('River port', 300), ('Banyan school', 330)], ['ledger']),
  Age('steam', 'Steam age', 'The first train is only a little late.', [('Railway station', 370), ('Cotton mill', 410), ('Clock tower', 450), ('Printing house', 490)], ['rider']),
  Age('electric', 'Electric age', 'Three phases, balanced. The lights are on.', [('Power house', 530), ('Panel workshop', 570), ('Football ground', 610), ('Cinema', 650)], ['sparky', 'striker']),
  Age('circular', 'Zero-waste city', 'Nothing is thrown away here. Not even bad days.', [('Recycling plant', 700), ('Solar farm', 750), ('Climbing tower', 800), ('Launch pad', 900)], ['sorter', 'climber', 'diver']),
];

// Pacing lives here, in builder minutes: 10 are one minute of phone-away focus. Only your own work builds.
// Without passive building, x5 left four working days between late buildings; x3 meets the two-day target.
const stoneFactor = 5, laterFactor = 3, spareLimit = 600.0, idleMinutes = 270;
int villageAge(Set<int> built) {
  for (var a = 0; a < ages.length; a++) {
    if (![for (var b = 0; b < 4; b++) a * 4 + b].every(built.contains)) return a;
  }
  return ages.length - 1;
}
int buildingTime(int id) => ages[id ~/ 4].buildings[id % 4].$2 * (id < 4 ? stoneFactor : laterFactor);
int upgradeTime(int age) => (ages[age].buildings.fold<int>(0, (n, b) => n + b.$2) *
    (age == 0 ? stoneFactor : laterFactor) * 0.6 / 4).round().clamp(60, 100000);
int stableHash(String text) {
  var n = text.codeUnits.fold<int>(1, (n, c) => (n * 31 + c) & 0x7fffffff);
  for (var i = 0; i < 2; i++) { n = ((n ^ (n >> 16)) * 0x45d9f3b) & 0x7fffffff; }
  return n ^ (n >> 16);
}
int buildingPrice(int age, {bool first = false}) => first ? 0 : age < 2 ? 1 : age < 5 ? 2 : 3;
double focusWork(int away, int open, int tools) => (away * 10 + open * 5) * (1 + tools * 0.1);
double deedWork(int oldUnits, String kind, int school, int ground) => oldUnits * 5 *
    (kind == 'training' || kind == 'mobility' ? 1 + ground * 0.5 : 1 + school * 0.25);

class Upgrade {
  const Upgrade(this.id, this.name, this.effect, this.sprite);
  final String id, name, effect, sprite;
}
const villageUpgrades = [
  Upgrade('tools', 'Sharper tools', 'Focus takes 10% more off per level', 'up1_0'),
  Upgrade('families', 'Big families', 'Each session brings one more resident per level', 'up1_1'),
  Upgrade('maps', 'Treasure maps', 'Rare finds: 40%, 55%, then 70%', 'up1_2'),
  Upgrade('school', 'Village school', 'Tasks and learning take 25% more off per level', 'up1_3'),
  Upgrade('ground', 'Training ground', 'Training and mobility take 50% more off per level', 'up2_0'),
  Upgrade('orchard', 'Orchard', 'A third more trees become fruit trees', 'up2_1'),
  Upgrade('lanterns', 'Lantern street', 'More warm lights beside the roads', 'up2_2'),
  Upgrade('festival', 'Festival', 'More chatter and fireworks after full rounds', 'up2_3'),
];
Upgrade upgradeFor(String id) => villageUpgrades.firstWhere((u) => u.id == id);

class BuildSite {
  BuildSite(this.id, this.total, this.left);
  final String id; // b0..b27, or an upgrade id
  final int total;
  double left;
  int? get building => id.startsWith('b') ? int.tryParse(id.substring(1)) : null;
  String get name => building == null ? upgradeFor(id).name : ages[building! ~/ 4].buildings[building! % 4].$1;
  BuildSite copy() => BuildSite(id, total, left);
  Map<String, dynamic> toJson() => {'id': id, 'total': total, 'left': left};
  factory BuildSite.fromJson(Map<String, dynamic> j) => BuildSite(j['id'], j['total'], (j['left'] as num).toDouble());
}

class BuildChoice {
  const BuildChoice(this.id, this.minutes, this.price);
  final String id;
  final int minutes, price;
  int? get building => id.startsWith('b') ? int.tryParse(id.substring(1)) : null;
  String get name => building == null ? upgradeFor(id).name : ages[building! ~/ 4].buildings[building! % 4].$1;
  String get effect => building == null ? upgradeFor(id).effect : 'One more robot moves in';
}

List<String> buildChoices(Set<int> built, Map<String, int> levels) {
  final age = villageAge(built), seed = stableHash('${(built.toList()..sort()).join(',')}|${[for (final u in villageUpgrades) levels[u.id] ?? 0].join(',')}');
  List<String> ranked(List<String> ids) => ids..sort((a, b) {
    final n = stableHash('$seed|$a').compareTo(stableHash('$seed|$b'));
    return n == 0 ? a.compareTo(b) : n;
  });
  final buildings = ranked([for (var i = age * 4; i < age * 4 + 4; i++) if (!built.contains(i)) 'b$i']).take(2).toList();
  return [...buildings, ...ranked([for (final u in villageUpgrades) if ((levels[u.id] ?? 0) < 3) u.id]).take(3 - buildings.length)];
}

const townCharacters = ['Garden', 'Market', 'Festival'];
const characterChatter = {
  'Garden': ['The flowers elected a mayor. It is a bee.', 'We water the plants. The goat waters nothing.',
    'That weed is an ambitious salad.', 'A slow day is good compost.'],
  'Market': ['Three mangoes for one very good joke.', 'The goat paid in buttons. Accepted.',
    'Our accountant counts tea breaks as assets.', 'Fresh ideas! Slightly wonky pots!'],
  'Festival': ['We rehearsed the parade. Backwards.', 'The drum has requested a quiet day.',
    'Confetti is just very small bunting.', 'Everyone gets a seat. Even the goat.'],
};
const festivalChatter = ['The goat is in charge of confetti.', 'One drum solo per brick, please.', 'The parade stops for tea.'];
const troubleNames = ['fire', 'flood', 'goats', 'crane'];
const troublePanels = ['The scaffolding caught fire', 'The site is a houseboat', 'Goats ate the scaffolding', 'The crane needs a hand'];
const troubleLines = ['Fire at the site. 10 minutes sorts it out.', 'Flood at the site. 10 minutes sorts it out.',
  'Goats on the roof. 10 minutes sorts it out.', 'Crane stuck. 10 minutes sorts it out.'];
int troubleKind(int day) => ((day % 4) + 4) % 4;

/// Activity belongs to the 4 am day, even outside its suggested work window.
int idleFrom(int now, int lastActive, int start) {
  final at = DateTime.fromMillisecondsSinceEpoch(now);
  final day = DateTime(at.year, at.month, at.day - (at.hour < 4 ? 1 : 0), 4);
  if (lastActive >= day.millisecondsSinceEpoch && lastActive > 0) return lastActive;
  final noon = DateTime(day.year, day.month, day.day, 12).millisecondsSinceEpoch;
  return start > noon ? start : noon;
}

/// Shared with Mood.kt: 270 idle minutes inside a work day's window; rounds and breaks stay quiet.
bool troubleDue(int now, int lastActive, int start, int end, bool workDay, int focusUntil, int restUntil) =>
    workDay && now >= start && now < end && now >= restUntil &&
    !(focusUntil > 0 && now < focusUntil + 120 * 60000) &&
    now - idleFrom(now, lastActive, start) >= idleMinutes * 60000;

/// Recurring local windows, including the tail after midnight. Calendar days preserve DST wall times.
({DateTime start, DateTime end}) plannedWindow(DateTime now, int startMinute, int endMinute) {
  ({DateTime start, DateTime end}) window(int offset) {
    final d = DateTime(now.year, now.month, now.day + offset);
    DateTime at(int m) => DateTime(d.year, d.month, d.day + m ~/ 1440, m % 1440 ~/ 60, m % 60);
    return (start: at(startMinute), end: at(endMinute <= startMinute ? endMinute + 1440 : endMinute));
  }
  final previous = window(-1);
  return !now.isBefore(previous.start) && now.isBefore(previous.end) ? previous : window(0);
}

const buildingTools = [(name: 'Golden hammer', minutes: 120, price: 2, age: 0, sprite: 'tools_0'),
  (name: 'Crane', minutes: 360, price: 4, age: 3, sprite: 'tools_1'),
  (name: 'Bulldozer', minutes: 900, price: 7, age: 5, sprite: 'tools_2')];

/// Legacy constructor is kept only for interpreting saves from versions 1 through 8.
class World {
  factory World(int units) {
    var left = units;
    for (final (a, age) in ages.indexed) {
      for (final (b, building) in age.buildings.indexed) {
        if (left < building.$2) return World._(a, b, left, building.$2);
        left -= building.$2;
      }
    }
    return World._(ages.length - 1, ages.last.buildings.length, 0, 0);
  }
  World._(this.age, this.building, this.done, this.cost)
      : built = {for (var i = 0; i < age * 4 + building; i++) i}, site = null;
  World.village(Set<int> finished, this.site)
      : built = Set.unmodifiable(finished),
        age = villageAge(finished),
        building = (site?.building ?? 0) % 4,
        done = site == null ? 0 : site.total - site.left,
        cost = site?.total ?? 0;
  final int age; // the age being built
  final int building; // the building under construction; equals the count once everything is built
  final num done, cost;
  final Set<int> built;
  final BuildSite? site;

  bool get complete => built.length == 28;
  bool get waiting => cost == 0 && !complete;
  double get progress => cost == 0 ? (complete ? 1 : 0) : (done / cost).clamp(0, 1).toDouble();
  String get name => site?.name ?? (cost == 0 ? '' : ages[age].buildings[building].$1);
  int get finished => built.length;
  int? get siteBuilding => site?.building ?? (cost > 0 && site == null ? age * 4 + building : null);
  int get landmark => siteBuilding ?? (built.isEmpty ? 0 : (built.toList()..sort()).last);

  /// Minutes left for this building with the phone away.
  int get minutesLeft => ((cost - done) / (site == null ? awayRate : 10)).ceil();

  /// How far along a building is: 1 is built, 0 not started.
  double stage(int a, int b) {
    final i = a * 4 + b;
    return built.contains(i) ? 1 : (i == siteBuilding ? progress : 0);
  }
}

/// A focus session in progress.
class FocusRun {
  FocusRun(this.start, this.minutes, this.habit, this.label, {this.fire = false, this.round = 1, this.guarded = false, this.task});
  final DateTime start;
  final int minutes;
  final String habit, label;
  final String? task; // Exact task text or topic name, even after its current step changes.
  final bool fire, guarded;
  final int round;

  DateTime get end => start.add(Duration(minutes: minutes));
  int get breakMinutes => round == 4 ? 20 : shortBreak(minutes);
  DateTime get shieldEnd => round == 4 ? end : end.add(Duration(minutes: breakMinutes));
  Map<String, dynamic> toJson() => {'start': start.millisecondsSinceEpoch, 'minutes': minutes, 'habit': habit, 'label': label, 'fire': fire, 'round': round, 'guarded': guarded, 'task': task};
  factory FocusRun.fromJson(Map<String, dynamic> j) =>
      FocusRun(DateTime.fromMillisecondsSinceEpoch(j['start']), j['minutes'], j['habit'], j['label'],
          fire: j['fire'] ?? false, round: (j['round'] as int? ?? 1).clamp(1, 4), guarded: j['guarded'] ?? false, task: j['task']);
}

int shortBreak(int minutes) => switch (minutes) { 10 => 3, 50 => 10, _ => 5 };

class FocusRest {
  const FocusRest(this.until, this.nextRound, this.minutes);
  final DateTime until;
  final int nextRound, minutes;
  Map<String, dynamic> toJson() => {'until': until.millisecondsSinceEpoch, 'nextRound': nextRound, 'minutes': minutes};
  factory FocusRest.fromJson(Map<String, dynamic> j) => FocusRest(DateTime.fromMillisecondsSinceEpoch(j['until']),
      (j['nextRound'] as int).clamp(1, 4), j['minutes'] ?? 5);
}

/// Saved with the session, before showing its animation. A resumed reward never draws again.
class FocusResult {
  const FocusResult(this.run, this.log, this.before, this.full, this.prize,
      {this.earnedStars = 0, this.work = 0, this.finishedSite, this.cleared = false});
  final FocusRun run;
  final FocusLog? log;
  final int before;
  final bool full;
  final String? prize; // treasure id, bricks, or no chest
  final int earnedStars;
  final double work;
  final String? finishedSite;
  final bool cleared;
  Map<String, dynamic> toJson() => {'run': run.toJson(), 'log': log?.toJson(), 'before': before, 'full': full, 'prize': prize,
    'earnedStars': earnedStars, 'work': work, 'finishedSite': finishedSite, 'cleared': cleared};
  factory FocusResult.fromJson(Map<String, dynamic> j) => FocusResult(FocusRun.fromJson(j['run']),
      j['log'] == null ? null : FocusLog.fromJson(j['log']), j['before'], j['full'], j['prize'],
      earnedStars: j['earnedStars'] ?? 0, work: (j['work'] as num? ?? 0).toDouble(),
      finishedSite: j['finishedSite'], cleared: j['cleared'] ?? false);
}

class Treasure {
  const Treasure(this.id, this.name, this.rarity);
  final String id, name, rarity;
  bool get animal => const {'t1_0', 't2_0', 't3_0', 't4_0', 't6_0', 't6_3'}.contains(id);
  String get line => id == 't1_0' ? 'I got more done than you today. Kidding.' : 'A little more life in the town, earned one round at a time.';
}

const treasures = [
  Treasure('t1_0', 'Goat', 'Common'), Treasure('t1_1', 'Bench', 'Common'),
  Treasure('t1_2', 'Lantern', 'Common'), Treasure('t1_3', 'Tulsi pot', 'Common'),
  Treasure('t2_0', 'Hen and chicks', 'Common'), Treasure('t2_1', 'Signpost', 'Common'),
  Treasure('t2_2', 'Beehive', 'Common'), Treasure('t2_3', 'Swing', 'Common'),
  Treasure('t3_0', 'Painted cow', 'Common'), Treasure('t3_1', 'Temple drum', 'Common'),
  Treasure('t3_2', 'Tea stall', 'Common'), Treasure('t3_3', 'Mango basket', 'Common'),
  Treasure('t4_0', 'Peacock', 'Rare'), Treasure('t4_1', 'Fountain', 'Rare'),
  Treasure('t4_2', 'Flower arch', 'Rare'), Treasure('t4_3', 'Kite', 'Rare'),
  Treasure('t5_0', 'Auto rickshaw', 'Rare'), Treasure('t5_1', 'Telescope', 'Rare'),
  Treasure('t5_2', 'Wind turbine', 'Rare'), Treasure('t5_3', 'Trophy', 'Rare'),
  Treasure('t6_0', 'Elephant', 'Epic'), Treasure('t6_1', 'Balloon', 'Epic'),
  Treasure('t6_2', 'Golden robot', 'Epic'), Treasure('t6_3', 'Small dragon', 'Epic'),
];

/// A stable draw from the number already found, with exhausted pools falling through.
Treasure? drawTreasure(Set<String> owned, {bool golden = false, int maps = 0}) {
  if (owned.isEmpty) return treasures.first;
  var hash = (owned.length * 0x45d9f3b) & 0x7fffffff;
  hash = ((hash ^ (hash >> 16)) * 0x45d9f3b) & 0x7fffffff;
  hash ^= hash >> 16;
  final pools = golden
      ? (hash % 2 == 0 ? ['Rare', 'Epic', 'Common'] : ['Epic', 'Rare', 'Common'])
      : (hash % 100 < 25 + 15 * maps.clamp(0, 3) ? ['Rare', 'Common', 'Epic'] : ['Common', 'Rare', 'Epic']);
  for (final rarity in pools) {
    final pool = treasures.where((t) => t.rarity == rarity && !owned.contains(t.id)).toList();
    if (pool.isNotEmpty) return pool[(hash ~/ 4) % pool.length];
  }
  return null;
}

/// Elsewhere never cancels a full round, but at least half its planned time must count.
bool earnsChest(FocusRun run, DateTime now, List<String> events) {
  if (!run.guarded || now.isBefore(run.end)) return false;
  final t = splitSession(run.start, run.end, events);
  return t.away + t.open >= Duration(seconds: run.minutes * 30);
}

/// A finished session: minutes with the phone away and minutes with the app open.
class FocusLog {
  // shortcut: old logs estimate their end from counted minutes; new sessions save the actual end.
  FocusLog(this.start, this.away, this.open, this.label, {DateTime? end})
      : end = end ?? start.add(Duration(minutes: away + open));
  final DateTime start;
  final DateTime end;
  final int away, open;
  final String label;

  int get units => away * awayRate + open * openRate;
  Map<String, dynamic> toJson() => {'start': start.millisecondsSinceEpoch, 'away': away, 'open': open, 'label': label, 'end': end.millisecondsSinceEpoch};
  factory FocusLog.fromJson(Map<String, dynamic> j) =>
      FocusLog(DateTime.fromMillisecondsSinceEpoch(j['start']), j['away'], j['open'], j['label'],
          end: j['end'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['end']));
}

/// Splits a session into away, open and elsewhere. Each event is "milliseconds|kind", written by the Android side:
/// "in" when the app comes to the front, "off" when the screen goes off over it, "out" when another app takes over.
({Duration away, Duration open}) splitSession(DateTime start, DateTime now, List<String> events) {
  var away = Duration.zero, open = Duration.zero, kind = 'in', at = start, left = const Duration(minutes: longestSession);
  void add(DateTime until) {
    var d = until.difference(at);
    if (d.isNegative) return;
    if (kind != 'out') {
      if (d > left) d = left;
      left -= d;
      kind == 'off' ? away += d : open += d;
    }
    at = until;
  }

  for (final e in events) {
    final [ms, next] = e.split('|');
    final t = DateTime.fromMillisecondsSinceEpoch(int.parse(ms));
    if (t.isAfter(now)) break;
    add(t);
    kind = next;
  }
  add(now);
  return (away: away, open: open);
}

const names = [
  'Arun', 'Meena', 'Kavi', 'Selvi', 'Muthu', 'Anbu', 'Thenu', 'Velu', 'Malar', 'Bala', 'Nila', 'Mani',
  'Ponni', 'Kumar', 'Yazhini', 'Raja', 'Amudha', 'Siva', 'Kani', 'Durai', 'Iniya', 'Maran', 'Poovi', 'Guna',
];

/// What robots say when tapped. No guilt, ever.
const chatter = [
  'You put the phone down and a wall went up.',
  'I carried one brick. It was a big brick.',
  'We saw you start. Starting is the heavy part.',
  'Ten minutes is a roof beam.',
  'I have one eye and it is on you. Kindly.',
  'Slow days still count here.',
  'My house has a door now. Two, if you work again.',
  'Got distracted? So did I. There was a goat.',
  'The kids want to know what you are building.',
  'Less phone, more town.',
];
