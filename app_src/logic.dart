// Pure logic: no Flutter, no plugins. Checked by app_test/logic_test.dart.

import 'civ.dart';
import 'day.dart';
import 'island.dart';
import 'seed.dart';
import 'steps.dart';
import 'training.dart';

/// Both replaced in tests.
DateTime Function() clock = DateTime.now;
DateTime? planStart = seedPlanStart;

int _nextMonday(int day) => day + 8 - weekdayOf(day);

// Bound collections before indexing or constructing models; older saves may omit fields.
void _validateState(Map<String, dynamic> j) {
  void jsonValue(Object? value, int depth) {
    if (depth > 30) throw const FormatException('State is nested too deeply');
    if (value is List) {
      if (value.length > 100000) throw const FormatException('State list is too long');
      for (final item in value) { jsonValue(item, depth + 1); }
    } else if (value is Map) {
      if (value.length > 100000 || value.keys.any((k) => k is! String)) throw const FormatException('Invalid state map');
      for (final item in value.values) { jsonValue(item, depth + 1); }
    } else if (value != null && value is! String && value is! bool && (value is! num || !value.isFinite)) {
      throw const FormatException('Invalid state value');
    }
  }
  jsonValue(j, 0);
  for (final key in ['habits', 'logs', 'topics', 'todos', 'sessions', 'treasures', 'recentWork', 'built', 'offers', 'troubleTasks']) {
    final value = j[key];
    final limit = switch (key) { 'built' => 28, 'recentWork' => 2, 'offers' => 3, 'habits' => 1000, _ => 100000 };
    if (value != null && (value is! List || value.length > limit)) throw FormatException('Invalid $key list');
  }
  final blocks = j['blocks'];
  if (blocks != null) {
    final defaults = defaultBlocks();
    if (blocks is! List || blocks.length != defaults.length) throw const FormatException('Invalid blocks');
    for (final (i, b) in blocks.indexed) {
      if (b is! Map || b['start'] is! int || b['minutes'] is! int || b['nudge'] is! bool ||
          b['start'] < 0 || b['start'] >= 1440 || b['minutes'] < 1 || b['minutes'] > 1440 ||
          b['id'] != defaults[i].id) { throw const FormatException('Invalid block'); }
    }
    final days = j['workDays'];
    if (days is! List || days.length > 7 || days.any((d) => d is! int || d < 1 || d > 7)) {
      throw const FormatException('Invalid work days');
    }
  }
  if (j['revision'] != null && (j['revision'] is! int || j['revision'] < 0)) throw const FormatException('Invalid revision');
}

const styles = ['plain', 'tiny', 'sticky'];
const historyDays = 14;
const responseWindow = Duration(minutes: 90);
const minNudgesPerStyle = 15;

/// Days roll over at 4 am, so a late night still counts as the same day.
const dayStartHour = 4;

int dayOf(DateTime t) {
  final s = DateTime(t.year, t.month, t.hour < dayStartHour ? t.day - 1 : t.day);
  return DateTime.utc(s.year, s.month, s.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
}

/// One view of the original data: every screen reads and writes the same ticks.
class StepSource {
  StepSource(this.state, this.habit, this.day, {this.todo, this.topic, this.testWeek})
      : _session = habit == 'mobility' ? ((day - state.startDay) % 7 == 6 ? 'mobilityLong' : 'mobility')
          : habit == 'training' ? state.sessionKey(day) : null;
  final AppState state;
  final String habit;
  final int day;
  final Todo? todo;
  final Topic? topic;
  final int? testWeek;
  final String? _session;
  int get week => testWeek ?? state.weekOf(day);
  String? get session => testWeek != null || _session == 'tests' ? 'tests'
      : habit == 'training' ? state.sessionKey(day) : _session;
  bool get isTests => session == 'tests';
  bool get editable => todo != null || topic != null;
  bool get readOnly => !editable && session == null;
  String get name => todo?.text ?? topic?.name ?? (isTests ? 'Baseline tests · Week $week' : null)
      ?? state.habits.where((h) => h.id == habit).firstOrNull?.name ?? 'Steps';
  List<TaskStep> get steps {
    if (todo != null) return todo!.steps;
    if (topic != null) return topic!.steps;
    if (isTests) {
      return _withSmallerPieces([for (final i in [8, 9, 2, 3, 0, 1, 7, 6, 4, 5])
      TaskStep(tests[i].$1, tests[i].$2, (state.testResults['$week|${tests[i].$1}'] ?? '').isNotEmpty)
        ..binding = 'test|$week|${tests[i].$1}']);
    }
    if (session != null) {
      return _withSmallerPieces([for (final i in sessionFor(session!, week).items)
      TaskStep(i.name, [i.dose, if (i.rest.isNotEmpty) 'Rest ${i.rest}', i.why].where((v) => v.isNotEmpty).join('. '),
        (state.ticks['$day|$session'] ?? []).contains(i.name))..binding = 'exercise|$day|$session|${i.name}']);
    }
    final h = state.habits.where((h) => h.id == habit).firstOrNull;
    return h == null ? [] : [for (final v in h.options.isEmpty ? [h.tiny] : h.options) TaskStep(v, h.tiny)];
  }
  List<TaskStep> _withSmallerPieces(List<TaskStep> base) => [for (final s in base) ...[
    ...(state.smallerSteps[s.binding] ?? <TaskStep>[]), s,
  ]];
  List<TaskStep>? listFor(TaskStep step) => editable ? steps
      : state.smallerSteps.values.where((list) => list.contains(step)).firstOrNull;
  bool canEdit(TaskStep step) => !readOnly && listFor(step) != null;
  bool isTestStep(TaskStep step) => isTests && step.binding != null;
  String? _bindingFor(TaskStep step) => step.binding ?? state.smallerSteps.entries
      .where((e) => e.value.contains(step)).firstOrNull?.key;
  void insertBefore(TaskStep step, TaskStep piece) {
    if (readOnly) return;
    if (editable) { steps.insert(steps.indexOf(step), piece); return; }
    final binding = _bindingFor(step);
    if (binding == null) return;
    final list = state.smallerSteps.putIfAbsent(binding, () => []);
    list.insert(step.binding == null ? list.indexOf(step) : list.length, piece);
  }
  TaskStep? get current => steps.where((s) => !s.done).firstOrNull;
  int get currentIndex { final list = steps, index = list.indexWhere((s) => !s.done); return index < 0 ? list.length : index; }
  int get doneCount => steps.where((s) => s.done).length;
  bool get finishAsked => todo?.finishAsked ?? topic?.finishAsked ?? true;
  bool claimFinishQuestion() {
    if (!editable || steps.isEmpty || current != null || finishAsked) return false;
    if (todo != null) todo!.finishAsked = true;
    if (topic != null) topic!.finishAsked = true;
    return true;
  }
  void finish() {
    if (todo != null) state.setTodoDone(todo!, true);
    if (topic != null) state.setTopicDone(topic!, true);
  }
  void setDone(TaskStep step, bool done) {
    if (readOnly || isTestStep(step) || step.done == done) return;
    if (canEdit(step)) {
      if (step.id == 0) step.id = state.nextDeedId++;
      state.rewardStep('step|${step.id}', done, task: todo != null ? Pick(todo!.work ? 'work' : 'own', todo!.text)
          : topic != null ? Pick('learn', topic!.name) : Pick('habit', habit));
      step.done = done;
    } else {
      state.setExerciseTick(day, session!, step.title, done);
    }
  }
  int _testGroupIndex(int index) {
    final name = _bindingFor(steps[index])?.split('|').last;
    return name == tests[8].$1 || name == tests[9].$1 ? 0
        : name == tests[4].$1 ? 2 : name == tests[5].$1 ? 3 : 1;
  }
  String testGroup(int index) => const ['Any morning', 'One evening', 'Another day', 'Another day'][_testGroupIndex(index)];
  bool startsTestGroup(int index) => index == 0 || _testGroupIndex(index) != _testGroupIndex(index - 1);
}

/// Local time of a slot on a given day. Times before 4 am belong to the night after.
DateTime slotTime(int day, int minutes) {
  final d = DateTime.fromMillisecondsSinceEpoch(day * Duration.millisecondsPerDay, isUtc: true);
  final extra = minutes < dayStartHour * 60 ? 1 : 0;
  return DateTime(d.year, d.month, d.day + extra, minutes ~/ 60, minutes % 60);
}

int weekdayOf(int day) => DateTime.fromMillisecondsSinceEpoch(day * Duration.millisecondsPerDay, isUtc: true).weekday;

int nudgeId(int day, int block) => day * 20 + block;

/// Rotates so every style meets every block once in each 3-day run.
String styleFor(int day, int block) => styles[(day + block) % 3];

bool isWork(String habit) => RegExp(r'^w\d$').hasMatch(habit);

/// Work and own choices carry exact task text; learning carries the topic name.
class Pick {
  const Pick(this.kind, this.text);
  final String kind, text;
  String get habit => kind == 'work' ? 'w1' : kind == 'own' ? 'todo' : kind == 'learn' ? 'learn' : text;
  Map<String, String> toJson() => {'kind': kind, 'text': text};
  static Pick? read(dynamic value) => value is Map && value['kind'] is String && value['text'] is String
      ? Pick(value['kind'] as String, value['text'] as String) : null;
  bool same(Pick? other) => other != null && kind == other.kind && text == other.text;
}

class Habit {
  Habit({required this.id, required this.name, required this.tiny, required this.options, required this.block, this.note = false});
  final String id;
  String name;
  String tiny;
  List<String> options;
  String block;
  bool note; // ask for one line when done

  String option(int day, [int swaps = 0]) => options.isEmpty ? name : options[(day + swaps) % options.length];

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'tiny': tiny, 'options': options, 'block': block, 'note': note};
  factory Habit.fromJson(Map<String, dynamic> j) => Habit(
      id: j['id'], name: j['name'], tiny: j['tiny'] ?? 'Do two minutes', options: List<String>.from(j['options'] ?? []),
      block: j['block'] ?? _v2Block(j), note: j['note'] ?? false);
}

/// Version 2 had three slots instead of blocks.
String _v2Block(Map<String, dynamic> j) => switch (j['id']) {
      'training' || 'mobility' => j['id'],
      'learn' || 'todo' => 'learn',
      _ => j['slot'] == 0 ? 'body' : 'learn',
    };

class Log {
  Log(this.habit, this.at, this.kind, [this.note = '', this.before = '']);
  final String habit;
  final DateTime at;
  final String kind; // full | tiny | skip
  final String note;
  final String before; // the topic's step before this log, for undo
  int creditId = 0;

  Pick? target;
  String? block; // Null means work was checked in without a free planned block.

  Map<String, dynamic> toJson() => {'habit': habit, 'at': at.millisecondsSinceEpoch, 'kind': kind, 'note': note, 'before': before, 'creditId': creditId,
    'target': target?.toJson(), 'block': block};
  factory Log.fromJson(Map<String, dynamic> j) =>
      Log(j['habit'], DateTime.fromMillisecondsSinceEpoch(j['at']), j['kind'], j['note'], j['before'] ?? '')
        ..creditId = j['creditId'] ?? 0
        ..target = Pick.read(j['target'])
        ..block = j['block'];
}

/// Something to learn. The first unfinished topic in the list is the active one.
class TaskStep {
  TaskStep(this.title, [this.where = '', this.done = false]);
  String title, where;
  bool done;
  int id = 0;
  String? binding; // Virtual plan rows keep their original exercise or test identity.
  Map<String, dynamic> toJson() => {'title': title, 'where': where, 'done': done, 'id': id};
  factory TaskStep.fromJson(Map<String, dynamic> j) =>
      TaskStep(j['title'], j['where'] ?? '', j['done'] ?? false)..id = j['id'] ?? 0;
}

class Topic {
  Topic(this.name, this._step, this.finish, [this.doneAt]);
  String name, _step, finish;
  final List<TaskStep> steps = [];
  bool finishAsked = false;
  String get step => steps.isEmpty ? _step : steps.where((s) => !s.done).firstOrNull?.title ?? '';
  set step(String value) {
    _step = value;
    if (steps.isNotEmpty) {
      final current = steps.where((s) => !s.done).firstOrNull;
      if (current != null) { current.title = value; }
      else if (value.isNotEmpty) { steps.add(TaskStep(value)); }
    }
  }
  DateTime? doneAt;
  int creditId = 0;

  Map<String, dynamic> toJson() => {'name': name, 'step': step, 'finish': finish, 'doneAt': doneAt?.millisecondsSinceEpoch, 'creditId': creditId,
    'steps': [for (final s in steps) s.toJson()], 'finishAsked': finishAsked};
  factory Topic.fromJson(Map<String, dynamic> j) =>
      Topic(j['name'], j['step'], j['finish'], j['doneAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['doneAt']))
        ..creditId = j['creditId'] ?? 0
        ..finishAsked = j['finishAsked'] ?? false
        ..steps.addAll([for (final s in j['steps'] ?? []) TaskStep.fromJson(s)]);
}

class Todo {
  Todo(this.text, {this.doneAt, this.work = false, this.blocks = 1, this.worked = 0});
  String text;
  DateTime? doneAt;
  bool work;
  int blocks, worked; // blocks expected and blocks spent, for work
  int creditId = 0;

  int get left => blocks - worked < 1 ? 1 : blocks - worked;
  final List<TaskStep> steps = [];
  bool finishAsked = false;

  Map<String, dynamic> toJson() =>
      {'text': text, 'doneAt': doneAt?.millisecondsSinceEpoch, 'work': work, 'blocks': blocks, 'worked': worked, 'creditId': creditId,
        'steps': [for (final s in steps) s.toJson()], 'finishAsked': finishAsked};
  factory Todo.fromJson(Map<String, dynamic> j) => Todo(j['text'],
      doneAt: j['doneAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['doneAt']),
      work: j['work'] ?? false,
      blocks: j['blocks'] ?? 1,
      worked: j['worked'] ?? 0)..creditId = j['creditId'] ?? 0
        ..finishAsked = j['finishAsked'] ?? false
        ..steps.addAll([for (final s in j['steps'] ?? []) TaskStep.fromJson(s)]);

  /// "For work call the supplier" goes to the work list, anything else to your own.
  factory Todo.spoken(String said) {
    final m = RegExp(r'^for work\b[\s:,.-]*(.+)$', caseSensitive: false).firstMatch(said);
    final text = m?[1] ?? said;
    return Todo(text[0].toUpperCase() + text.substring(1), work: m != null);
  }
}

/// Cards whose text comes from the plan, the topics or the to-dos instead of their own options.
const builtIn = {'training', 'mobility', 'learn', 'todo'};

/// A nudge that was scheduled: what style, when, and which habits it covered.
class Nudge {
  Nudge(this.at, this.style, this.habits);
  final DateTime at;
  final String style;
  final List<String> habits;

  Map<String, dynamic> toJson() => {'at': at.millisecondsSinceEpoch, 'style': style, 'habits': habits};
  factory Nudge.fromJson(Map<String, dynamic> j) =>
      Nudge(DateTime.fromMillisecondsSinceEpoch(j['at']), j['style'], List<String>.from(j['habits']));
}

/// A day's finished tasks and topics, and focus time (including days with only focus).
class DoneDay {
  DoneDay(this.day);
  final int day;
  final items = <(DateTime, Object)>[];
  int minutes = 0;
}

class FoundTreasure {
  FoundTreasure(this.id, this.at, this.place);
  final String id;
  final DateTime at;
  Cell place;
  Map<String, dynamic> toJson() => {'id': id, 'at': at.millisecondsSinceEpoch, 'place': [place.$1, place.$2]};
  factory FoundTreasure.fromJson(Map<String, dynamic> j) =>
      FoundTreasure(j['id'], DateTime.fromMillisecondsSinceEpoch(j['at']), (j['place'][0], j['place'][1]));
}

class AppState {
  AppState({
    required this.habits,
    required this.logs,
    required this.nudges,
    required this.blocks,
    required this.workDays,
    required this.starts,
    required this.topics,
    required this.todos,
    required this.startDay,
    required this.moved,
    required this.testResults,
    required this.lastTime,
    required this.ticks,
  });
  final List<Habit> habits;
  final List<Log> logs;
  final Map<int, Nudge> nudges;
  final List<Block> blocks;
  final Set<int> workDays; // 1 is Monday
  final Map<String, int> starts; // "day|block" -> start, where a day was pushed back
  final List<FocusLog> sessions = [];
  final Map<int, Cell> places = {};
  FocusRun? focus;
  FocusRest? rest;
  FocusResult? reward;
  final List<FoundTreasure> found = [];
  int bricks = 0; // units from chests after the collection is complete
  int shieldUntil = 0;
  int revision = 0;
  bool hideTaskNames = false;
  int focusMinutes = 25;
  int lastSessionEnd = 0; // includes sessions too short to earn a focus log
  int lastStepAt = 0;
  final List<Pick> recentWork = [];
  int recentWorkDay = dayOf(clock());
  void workedOn(Pick p) {
    if (recentWorkDay != dayOf(clock())) recentWork.clear();
    recentWorkDay = dayOf(clock());
    recentWork.removeWhere(p.same);
    recentWork.insert(0, p);
    if (recentWork.length > 2) recentWork.removeLast();
  }
  Pick? _pick, lastPick;
  int pickDay = dayOf(clock());

  Pick? get pick { _syncPick(); return _pick; }
  set pick(Pick? value) {
    _pick = value;
    pickDay = dayOf(clock());
    if (value != null) lastPick = value;
  }

  bool available(Pick p) => switch (p.kind) {
    'work' => openWork.any((t) => t.text == p.text),
    'own' => openTodos.any((t) => t.text == p.text),
    'learn' => openTopics.any((t) => t.name == p.text),
    'habit' => habits.any((h) => h.id == p.text && task(h, dayOf(clock())) != null),
    _ => false,
  };

  void _syncPick() {
    if (pickDay != dayOf(clock()) || _pick != null && (!available(_pick!) || checked(_pick!))) _pick = null;
    pickDay = dayOf(clock());
  }

  Pick choice(Habit h, {String? label}) => isWork(h.id) ? Pick('work', label ?? task(h, dayOf(clock()))!)
      : h.id == 'todo' ? Pick('own', label ?? task(h, dayOf(clock()))!)
      : h.id == 'learn' ? Pick('learn', label == null ? openTopics.firstOrNull?.name ?? ''
          : stepsFor('learn', dayOf(clock()), label: label).topic?.name ?? '')
      : Pick('habit', h.id);

  String labelFor(Pick p) => p.kind == 'habit' ? task(habits.firstWhere((h) => h.id == p.habit), dayOf(clock()))!
      : p.text;
  String sessionLabel(Pick p) => p.kind == 'learn' ? topics.firstWhere((t) => t.name == p.text).step : labelFor(p);
  StepSource stepsForPick(Pick p) => stepsFor(p.habit, dayOf(clock()), label: p.text);

  Log? checkInFor(Pick p) => logs.reversed.where((l) => dayOf(l.at) == dayOf(clock()) &&
      (l.target?.same(p) ?? (p.kind == 'work' ? isWork(l.habit) && l.note == p.text
          : p.kind == 'own' ? l.habit == 'todo' && l.note == p.text
          : p.kind == 'learn' ? l.habit == 'learn' && (l.note.startsWith('${p.text}: ') || l.note.isEmpty)
          : l.habit == p.habit))).firstOrNull;
  bool checked(Pick p) => checkInFor(p) != null;

  List<Pick> get openChoices => [
    for (final t in openWork) Pick('work', t.text),
    if (openTopics.isNotEmpty) Pick('learn', openTopics.first.name),
    for (final h in habits.where((h) => h.id == 'training' || h.id == 'mobility'))
      if (task(h, dayOf(clock())) != null) Pick('habit', h.id),
    for (final t in openTodos) Pick('own', t.text),
    for (final h in habits.where((h) => !isWork(h.id) && !builtIn.contains(h.id))) Pick('habit', h.id),
  ];

  Pick? get suggestion {
    final h = queue(clock()).firstOrNull;
    final planned = h == null ? null : choice(h);
    if (planned != null && available(planned) && !checked(planned)) return planned;
    return openChoices.where((p) => !checked(p)).firstOrNull;
  }
  Pick? get current => pick ?? suggestion;
  List<Pick> get suggestions {
    final out = <Pick>[];
    void add(Pick? p) {
      if (p != null && available(p) && !checked(p) && !out.any(p.same)) out.add(p);
    }
    add(pick ?? lastPick ?? current);
    add(suggestion);
    if (recentWorkDay == dayOf(clock())) {
      for (final p in recentWork) {
        if (!p.same(current) && available(p) && !checked(p)) { add(p); break; }
      }
    }
    for (final f in sessions.reversed.where((f) => dayOf(f.start) == dayOf(clock()))) {
      final p = openChoices.where((p) => sessionLabel(p) == f.label).firstOrNull;
      if (p != null && !p.same(pick)) { add(p); break; }
    }
    return out.take(3).toList();
  }

  int get lastActivity => nudgeData['lastActive'] as int;
  bool dropNudge(DateTime at) => focus != null && at.isBefore(focus!.end) || rest != null && at.isBefore(rest!.until) ||
      lastActivity > 0 && !at.isBefore(DateTime.fromMillisecondsSinceEpoch(lastActivity)) &&
          at.difference(DateTime.fromMillisecondsSinceEpoch(lastActivity)) < const Duration(minutes: 60);
  int seenAge = 0;
  final Set<int> built = {};
  final Map<String, int> upgrades = {};
  final Map<int, Cell> upgradePlaces = {};
  BuildSite? site;
  int stars = 3;
  double spareHands = 0;
  double heldWork = 0; // Effort during trouble waits for the all-clear; it is never lost.
  int workedAt = clock().millisecondsSinceEpoch;
  int lastLook = clock().millisecondsSinceEpoch;
  int characterAge = 0;
  String? character;
  int? troubleDay;
  final Set<String> troubleTasks = {};
  int get troubleDeeds => troubleTasks.length;
  String? greeting;
  int lastFullRound = 0;
  int familyResidents = 0;
  String? lastFinished; // site id, so out-of-order finishes keep the right reward picture
  int finishedAt = 0;
  final List<String> offers = [];
  final Map<String, double> deedLedger = {};
  int nextDeedId = 1;
  // Keep spent slots after undo, so toggling or splitting cannot mint extra rewards.
  final Map<String, ({int day, double amount, bool active})> stepCredits = {};
  final Map<String, List<String>> stepRewardDays = {};
  final Map<String, List<TaskStep>> smallerSteps = {};
  double stepDebt = 0; // Undo after a building finishes is repaid by the next earned work.
  bool upgraded = false; // set when old notifications must be cleared
  final List<Topic> topics;
  final List<Todo> todos;
  int startDay; // Monday of training week 1
  final Map<int, String> moved; // day -> session, where a session was shifted
  final Map<String, String> testResults; // "week|test" -> result
  final Map<String, String> lastTime; // exercise -> what you managed
  final Map<String, List<String>> ticks; // "day|session" -> exercises ticked

  factory AppState.fresh() => AppState(
        logs: [],
        nudges: {},
        blocks: defaultBlocks(),
        workDays: {1, 2, 3, 4, 5, 6},
        starts: {},
        topics: [for (final (n, s, f) in seedTopics) Topic(n, s, f)],
        todos: [
          for (final (t, n) in seedWork) Todo(t, work: true, blocks: n),
          for (final t in seedTodos) Todo(t),
        ],
        startDay: planStart == null ? _nextMonday(dayOf(clock())) : dayOf(planStart!.add(const Duration(hours: 12))),
        moved: {},
        testResults: {},
        lastTime: {},
        ticks: {},
        habits: [
          Habit(id: 'body', name: 'Body basics', block: 'body', tiny: 'Take three sips of water',
              options: ['Drink a full glass of water', 'Eat a proper breakfast', 'Shower and get dressed']),
          ..._workHabits(),
          Habit(id: 'training', name: 'Training', block: 'training', tiny: 'Just the warm-up', options: []),
          Habit(id: 'learn', name: 'Learn', block: 'learn', tiny: 'Open it and look for two minutes', options: []),
          Habit(id: 'todo', name: 'Own to-do', block: 'learn', tiny: 'Do the first two minutes of it', options: []),
          Habit(id: 'mobility', name: 'Mobility', block: 'mobility', tiny: 'One deep squat hold', options: []),
        ],
      ).._seedBacklog()..settle();

  void _seedBacklog() {
    for (final t in todos) {
      if (t.doneAt == null && t.steps.isEmpty) {
        t.steps.addAll([for (final s in seedSteps[t.text] ?? <(String, String)>[]) TaskStep(s.$1, s.$2)]);
      }
    }
    for (final t in topics) {
      if (t.doneAt == null && t.steps.isEmpty && seedTopics.any((s) => s.$1 == t.name && s.$2 == t.step)) {
        t.steps.addAll([for (final s in seedTopicSteps[t.name] ?? <(String, String)>[]) TaskStep(s.$1, s.$2)]);
      }
    }
  }

  static List<Habit> _workHabits() => [
        for (var i = 1; i <= 5; i++) Habit(id: 'w$i', name: 'Work', block: 'w$i', tiny: 'Work on it for ten minutes', options: [])
      ];

  Map<String, dynamic> toJson() {
    settle();
    return {
        'version': 12,
        'revision': revision, 'hideTaskNames': hideTaskNames,
        'pick': pick?.toJson(), 'lastPick': lastPick?.toJson(), 'pickDay': pickDay, 'lastStepAt': lastStepAt,
        'recentWork': [for (final p in recentWork) p.toJson()], 'recentWorkDay': recentWorkDay,
        'stepDebt': stepDebt,
        'stepRewardDays': stepRewardDays,
        'smallerSteps': {for (final e in smallerSteps.entries) e.key: [for (final s in e.value) s.toJson()]},
        'stepCredits': {for (final e in stepCredits.entries) e.key: {'day': e.value.day, 'amount': e.value.amount, 'active': e.value.active}},
        'built': built.toList()..sort(),
        'upgrades': upgrades,
        'upgradePlaces': {for (final e in upgradePlaces.entries) '${e.key}': [e.value.$1, e.value.$2]},
        'site': site?.toJson(), 'stars': stars, 'spareHands': spareHands, 'heldWork': heldWork,
        'workedAt': workedAt, 'lastLook': lastLook, 'characterAge': characterAge, 'character': character,
        'troubleDay': troubleDay, 'troubleTasks': troubleTasks.toList(), 'deedLedger': deedLedger,
        'offers': offers, 'lastFullRound': lastFullRound, 'lastFinished': lastFinished, 'finishedAt': finishedAt,
        'familyResidents': familyResidents,
        'nextDeedId': nextDeedId,
        'habits': [for (final h in habits) h.toJson()],
        'logs': [for (final l in logs) l.toJson()],
        'nudges': {for (final e in nudges.entries) '${e.key}': e.value.toJson()},
        'blocks': [for (final b in blocks) b.toJson()],
        'workDays': workDays.toList(),
        'starts': starts,
        'sessions': [for (final x in sessions) x.toJson()],
        'focus': focus?.toJson(),
        'rest': rest?.toJson(),
        'reward': reward?.toJson(),
        'treasures': [for (final t in found) t.toJson()],
        'bricks': bricks,
        'shieldUntil': shieldUntil,
        'focusMinutes': focusMinutes,
        'lastSessionEnd': lastSessionEnd,
        'seenAge': seenAge,
        'places': {for (final e in places.entries) '${e.key}': [e.value.$1, e.value.$2]},
        'topics': [for (final t in topics) t.toJson()],
        'todos': [for (final t in todos) t.toJson()],
        'startDay': startDay,
        'moved': {for (final e in moved.entries) '${e.key}': e.value},
        'testResults': testResults,
        'lastTime': lastTime,
        'ticks': ticks,
      };
  }

  factory AppState.fromJson(Map<String, dynamic> j) {
    _validateState(j);
    final s = AppState.fresh();
    s.revision = j['revision'] as int? ?? 0;
    s.hideTaskNames = j['hideTaskNames'] as bool? ?? false;
    final saved = [for (final h in j['habits'] ?? [for (final h in s.habits) h.toJson()]) Habit.fromJson(h)];
    s.logs.addAll([for (final l in j['logs'] ?? []) Log.fromJson(l)]);
    s.nudges.addAll({for (final e in (j['nudges'] as Map? ?? {}).entries) int.parse(e.key): Nudge.fromJson(e.value)});
    s.habits
      ..clear()
      ..addAll(saved);
    if (j['topics'] != null) {
      s.topics..clear()..addAll([for (final t in j['topics']) Topic.fromJson(t)]);
    }
    if (j['todos'] != null) {
      s.todos..clear()..addAll([for (final t in j['todos']) Todo.fromJson(t)]);
    }
    s.stepDebt = (j['stepDebt'] as num? ?? 0).clamp(0, 1 << 30).toDouble();
    for (final e in (j['stepCredits'] as Map? ?? {}).entries) {
      final v = e.value;
      if (v is Map && v['day'] is int && v['amount'] is num && (v['amount'] as num).isFinite && v['amount'] >= 0) {
        s.stepCredits[e.key as String] = (day: v['day'] as int, amount: (v['amount'] as num).toDouble(), active: v['active'] == true);
      }
    }
    s.stepRewardDays.addAll({for (final e in (j['stepRewardDays'] as Map? ?? {}).entries)
      e.key as String: List<String>.from(e.value)});
    s.smallerSteps.addAll({for (final e in (j['smallerSteps'] as Map? ?? {}).entries)
      e.key as String: [for (final step in e.value) TaskStep.fromJson(step)]});
    s.startDay = j['startDay'] ?? s.startDay;
    s.moved.addAll({for (final e in (j['moved'] as Map? ?? {}).entries) int.parse(e.key): e.value as String});
    s.testResults.addAll(Map<String, String>.from(j['testResults'] ?? {}));
    s.lastTime.addAll(Map<String, String>.from(j['lastTime'] ?? {}));
    s.ticks.addAll({for (final e in (j['ticks'] as Map? ?? {}).entries) e.key as String: List<String>.from(e.value)});
    s.nextDeedId = [j['nextDeedId'] as int? ?? 1,
      ...s.logs.map((l) => l.creditId + 1), ...s.todos.map((t) => t.creditId + 1), ...s.topics.map((t) => t.creditId + 1),
      ...s.todos.expand((t) => t.steps).map((s) => s.id + 1), ...s.topics.expand((t) => t.steps).map((s) => s.id + 1),
      ...s.smallerSteps.values.expand((steps) => steps).map((s) => s.id + 1),
    ].fold<int>(1, (n, id) => n > id ? n : id);
    if (j['blocks'] == null) {
      s._upgradeFromV2();
    } else {
      for (final (i, b) in (j['blocks'] as List).indexed) {
        s.blocks[i]
          ..start = b['start']
          ..minutes = b['minutes']
          ..nudge = b['nudge'];
      }
      s.workDays..clear()..addAll(List<int>.from(j['workDays']));
      s.starts.addAll(Map<String, int>.from(j['starts']));
    }
    if ((j['version'] as int? ?? 0) < 10) s._seedBacklog();
    for (final x in j['sessions'] ?? []) {
      s.sessions.add(FocusLog.fromJson(x));
    }
    if (j['focus'] != null) s.focus = FocusRun.fromJson(j['focus']);
    if (j['rest'] != null) s.rest = FocusRest.fromJson(j['rest']);
    if (j['reward'] != null) s.reward = FocusResult.fromJson(j['reward']);
    for (final t in j['treasures'] ?? []) {
      if (treasures.any((x) => x.id == t['id']) && !s.found.any((x) => x.id == t['id'])) {
        s.found.add(FoundTreasure.fromJson(t));
      }
    }
    s.bricks = j['bricks'] ?? 0;
    final guarded = s.focus?.guarded ?? s.reward?.run.guarded ?? (s.rest != null);
    if (!guarded) s.rest = null;
    s.shieldUntil = guarded ? j['shieldUntil'] ?? s.focus?.shieldEnd.millisecondsSinceEpoch ?? 0 : 0;
    s.focusMinutes = j['focusMinutes'] ?? 25;
    s.lastSessionEnd = j['lastSessionEnd'] ?? 0;
    s.lastStepAt = j['lastStepAt'] ?? 0;
    s.recentWork.addAll([for (final raw in j['recentWork'] ?? []) if (Pick.read(raw) != null) Pick.read(raw)!]);
    s.recentWorkDay = j['recentWorkDay'] ?? dayOf(clock());
    s._pick = Pick.read(j['pick']);
    s.lastPick = Pick.read(j['lastPick']);
    s.pickDay = j['pickDay'] ?? dayOf(clock());
    s.seenAge = j['seenAge'] ?? World(s.units).age;
    s.places.clear();
    for (final e in (j['places'] as Map? ?? {}).entries) {
      final id = int.tryParse(e.key.toString()), value = e.value;
      if (id != null && id >= 0 && id < 28 && value is List && value.length == 2 && value.every((v) => v is int)) {
        final at = (value[0] as int, value[1] as int);
        if (fits(at, id, land(0, {id: at}), s.places)) s.places[id] = at;
      }
    }
    if (j['built'] == null) {
      s._migrateVillage();
    } else {
      s.built.addAll(List<int>.from(j['built']).where((i) => i >= 0 && i < 28));
      for (final u in villageUpgrades) {
        final level = (j['upgrades'] as Map? ?? {})[u.id];
        if (level is int && level > 0) s.upgrades[u.id] = level.clamp(1, 3);
      }
      final rawSite = j['site'];
      if (rawSite is Map<String, dynamic>) {
        final id = rawSite['id'], total = rawSite['total'], left = rawSite['left'];
        if (id is String && (RegExp(r'^b([0-9]|1[0-9]|2[0-7])$').hasMatch(id) || villageUpgrades.any((u) => u.id == id)) &&
            total is int && total > 0 && left is num && left.isFinite) {
          // Version 12 changed the costs: keep the fraction already built.
          final cost = (j['version'] as int? ?? 0) >= 12 ? total
              : id.startsWith('b') ? buildingTime(int.parse(id.substring(1))) : upgradeTime(villageAge(s.built));
          s.site = BuildSite(id, cost, left.clamp(0, total) / total * cost);
        }
      }
      s.stars = (j['stars'] as int? ?? 3).clamp(0, 1 << 30);
      s.spareHands = (j['spareHands'] as num? ?? 0).clamp(0, spareLimit).toDouble();
      s.heldWork = (j['heldWork'] as num? ?? 0).clamp(0, 1 << 30).toDouble();
      s.workedAt = j['workedAt'] ?? clock().millisecondsSinceEpoch;
      s.lastLook = j['lastLook'] ?? s.workedAt;
      s.characterAge = j['characterAge'] ?? s.world.age;
      s.character = townCharacters.contains(j['character']) ? j['character'] : null;
      s.troubleDay = j['troubleDay'];
      s.troubleTasks.addAll(List<String>.from(j['troubleTasks'] ?? []));
      s.deedLedger.addAll({for (final e in (j['deedLedger'] as Map? ?? {}).entries) e.key as String: (e.value as num).toDouble()});
      s.offers.addAll(List<String>.from(j['offers'] ?? []));
      s.lastFullRound = j['lastFullRound'] ?? 0;
      s.familyResidents = j['familyResidents'] ?? 0;
      s.lastFinished = j['lastFinished'];
      s.finishedAt = j['finishedAt'] ?? 0;
      for (final e in (j['upgradePlaces'] as Map? ?? {}).entries) {
        final id = int.tryParse(e.key.toString()), p = e.value;
        if (id != null && id >= 0 && id < villageUpgrades.length && p is List && p.length == 2 && p.every((x) => x is int)) {
          s.upgradePlaces[id] = (p[0] as int, p[1] as int);
        }
      }
    }
    s.settle();
    return s;
  }

  void _migrateVillage() {
    final old = World(units);
    built.addAll(old.built);
    if (!old.complete) {
      final id = old.age * 4 + old.building, total = buildingTime(id);
      site = BuildSite('b$id', total, total * (1 - old.progress));
    }
    stars = (3 + sessions.length ~/ 5).clamp(3, 10);
    characterAge = old.age;
    seenAge = old.age;
    deedLedger.addAll(_deedEntries()); // History already paid for the old world.
    workedAt = clock().millisecondsSinceEpoch;
    lastLook = workedAt;
  }

  void _upgradeFromV2() {
    upgraded = true;
    nudges.removeWhere((_, n) => n.at.isAfter(clock()));
    final ids = {for (final h in habits) h.id};
    habits.insertAll(0, _workHabits().where((h) => !ids.contains(h.id)));
    final had = {for (final t in todos) t.text};
    for (final t in todos) {
      if (seedWork.any((w) => w.$1 == t.text)) t.work = true;
    }
    todos.addAll([for (final (t, n) in seedWork) if (!had.contains(t)) Todo(t, work: true, blocks: n)]);
  }

  List<Topic> get openTopics => [for (final t in topics) if (t.doneAt == null) t];
  List<Todo> get openTodos => [for (final t in todos) if (t.doneAt == null && !t.work) t];
  List<Todo> get openWork => [for (final t in todos) if (t.doneAt == null && t.work) t];

  List<DoneDay> get doneDays {
    final days = <int, DoneDay>{};
    DoneDay at(DateTime t) => days.putIfAbsent(dayOf(t), () => DoneDay(dayOf(t)));
    for (final t in todos) {
      if (t.doneAt != null) at(t.doneAt!).items.add((t.doneAt!, t));
    }
    for (final t in topics) {
      if (t.doneAt != null) at(t.doneAt!).items.add((t.doneAt!, t));
    }
    for (final x in sessions) {
      at(x.start).minutes += x.away + x.open;
    }
    final out = days.values.toList()..sort((a, b) => b.day.compareTo(a.day));
    for (final d in out) {
      d.items.sort((a, b) => b.$1.compareTo(a.$1));
    }
    return out;
  }

  /// Recurring local times, so Android can redraw correctly without reopening the app.
  Map<String, Object> get nudgeData {
    var last = lastSessionEnd > lastStepAt ? lastSessionEnd : lastStepAt;
    void active(DateTime t) {
      if (t.millisecondsSinceEpoch > last) last = t.millisecondsSinceEpoch;
    }
    for (final x in sessions) { active(x.end); }
    for (final l in logs) { if (l.kind != 'skip') active(l.at); }
    for (final t in todos) { if (t.doneAt != null) active(t.doneAt!); }
    for (final t in topics) { if (t.doneAt != null) active(t.doneAt!); }
    // Minutes before 4 am are the tail of the preceding app day.
    int minute(int m) => m < dayStartHour * 60 ? m + 1440 : m;
    final first = blocks.map((b) => minute(b.start)).reduce((a, b) => a < b ? a : b);
    final lastEnd = blocks.map((b) => minute(b.start) + b.minutes).reduce((a, b) => a > b ? a : b);
    return {'lastActive': last, 'startMinute': first, 'endMinute': lastEnd,
      'task': current == null ? '' : hideTaskNames ? 'Your robots are ready when you are.' : sessionLabel(current!),
      'hideTaskNames': hideTaskNames,
      'pickDay': pick == null ? -1 : pickDay,
      'minutes': focusMinutes,
      'workDays': workDays.toList()..sort(), 'focusUntil': focus?.end.millisecondsSinceEpoch ?? 0,
      'focusActive': focus != null,
      'troubleDay': troubleDay ?? -1,
      'restUntil': rest?.until.millisecondsSinceEpoch ?? (focus?.guarded == true
          ? focus!.end.add(Duration(minutes: focus!.breakMinutes)).millisecondsSinceEpoch : 0)};
  }

  /// 1 to 12 during the plan, 0 in the week before it.
  int weekOf(int day) => ((day - startDay) / 7).floor() + 1;

  bool testsDone(int week) => tests.every((t) => (testResults['$week|${t.$1}'] ?? '').isNotEmpty);

  /// Training for a day, or null outside the plan.
  String? sessionKey(int day) {
    final week = weekOf(day);
    if (week < 0 || week > lastWeek) return null;
    if (week == 0) return testsDone(0) ? null : 'tests';
    return moved[day] ?? weekPlan[(day - startDay) % 7];
  }

  bool isHard(int day) => hardSessions.contains(sessionKey(day));

  /// Low recovery: ride easy today and do the hard session tomorrow. If tomorrow is hard too, that one shifts
  /// as well, until an easy or rest day absorbs it.
  void shiftHard(int day) {
    var carry = sessionKey(day)!;
    moved[day] = 'easy';
    for (var d = day + 1; weekOf(d) <= lastWeek; d++) {
      final next = sessionKey(d)!;
      moved[d] = carry;
      if (!hardSessions.contains(next)) return;
      carry = next;
    }
  }

  int sessionsDone(int week) =>
      {for (final l in logs) if (l.habit == 'training' && l.kind != 'skip' && weekOf(dayOf(l.at)) == week) dayOf(l.at)}.length;

  int startOf(Block b, int day) => starts['$day|${b.id}'] ?? b.start;
  DateTime startTime(Block b, int day) => slotTime(day, startOf(b, day));
  DateTime endTime(Block b, int day) => startTime(b, day).add(Duration(minutes: b.minutes));

  /// Everything a block asks for on a day, done or not.
  List<Habit> itemsIn(Block b, int day) => [for (final h in habits) if (h.block == b.id && task(h, day) != null) h];

  /// The day's blocks in time order. Meals have no items; work shows only on work days.
  List<Block> dayBlocks(int day) {
    final out = [
      for (final b in blocks)
        if (b.cat == Cat.work ? workDays.contains(weekdayOf(day)) : (b.id == 'lunch' || b.id == 'dinner' || itemsIn(b, day).isNotEmpty)) b
    ];
    return out..sort((a, b) => startOf(a, day).compareTo(startOf(b, day)));
  }

  /// Moves every block that is not over and not finished by [minutes].
  void pushBack(int day, [int minutes = 30]) {
    final now = clock();
    for (final b in dayBlocks(day)) {
      final items = itemsIn(b, day);
      if (!endTime(b, day).isAfter(now) || (items.isNotEmpty && openIn(b, day).isEmpty)) continue;
      starts['$day|${b.id}'] = startOf(b, day) + minutes;
    }
    starts.removeWhere((k, _) => int.parse(k.split('|').first) < day);
  }

  /// The task planned for a work block. Tasks fill the blocks still ahead, so a missed morning does not swallow
  /// the top one. A block that is over has no plan: only the user knows what happened in it.
  Todo? workFor(String habit, int day) {
    final now = clock();
    final ahead = [for (final b in dayBlocks(day)) if (b.cat == Cat.work && !handled(b.id, day) && endTime(b, day).isAfter(now)) b.id];
    final i = ahead.indexOf(habit);
    final queue = [for (final t in openWork) for (var n = 0; n < t.left; n++) t];
    return i < 0 || i >= queue.length ? null : queue[i];
  }

  Cat catOf(Habit h) => h.id == 'todo' ? Cat.life : blocks.firstWhere((b) => b.id == h.block).cat;

  Log? logFor(String habit, int day) {
    for (final l in logs.reversed) {
      if ((isWork(habit) ? (l.target != null ? l.block == habit : l.habit == habit) : l.habit == habit) && dayOf(l.at) == day) return l;
    }
    return null;
  }

  Set<Cat> lit(int day) => _litByDay()[day] ?? {};

  Map<int, Set<Cat>> _litByDay() {
    final cats = {for (final h in habits) h.id: catOf(h)}, out = <int, Set<Cat>>{};
    for (final l in logs) {
      final c = cats[l.habit];
      if (c != null && l.kind != 'skip') (out[dayOf(l.at)] ??= {}).add(c);
    }
    return out;
  }

  /// Worked out from what was done, so undo always takes back exactly what it gave.
  int get deeds {
    var n = 0;
    for (final l in logs) {
      n += switch (l.kind) { 'full' => fullDeed, 'tiny' => tinyDeed, _ => 0 };
    }
    n += topics.where((t) => t.doneAt != null).length * topicDeed;
    n += todos.where((t) => t.doneAt != null).length * todoDeed;
    n += _litByDay().values.where((c) => c.containsAll({Cat.work, Cat.learn, Cat.train})).length * threePhaseDeed;
    return n;
  }

  /// Everything that built the civilisation: finished things, and focused time on top.
  int get units => deeds * 2 + sessions.fold<int>(0, (n, x) => n + x.units) + bricks;
  int get landUnits {
    final standing = built.fold<int>(0, (n, i) => n + ages[i ~/ 4].buildings[i % 4].$2);
    return units > standing ? units : standing;
  }
  World get world => World.village(built, site);
  int level(String id) => upgrades[id] ?? 0;

  void rewardStep(String key, bool done, {Pick? task}) {
    settle();
    if (done) {
      lastStepAt = clock().millisecondsSinceEpoch;
      if (task != null) workedOn(task);
    }
    var credit = stepCredits[key];
    if (credit?.active == done || !done && credit == null) return;
    if (done) {
      final day = dayOf(clock());
      final rewarded = stepRewardDays.putIfAbsent('$day', () => []);
      if (!rewarded.contains(key)) {
        if (rewarded.length >= 10) return;
        rewarded.add(key);
      }
      var amount = credit?.amount ?? deedWork(2, 'step', 0, 0);
      final capacity = stepDebt + (troubleDay != null ? (site == null ? spareLimit - heldWork : amount)
          : (site?.left ?? 0) + spareLimit - spareHands);
      amount = amount.clamp(0, capacity < 0 ? 0 : capacity).toDouble();
      credit = (day: day, amount: amount, active: false);
    }
    if (credit == null || credit.active == done) return;
    if (done) {
      _work(credit.amount);
    } else {
      final available = heldWork + (site == null ? spareHands : site!.total - site!.left);
      final refund = credit.amount.clamp(0, available).toDouble();
      _work(-refund);
      stepDebt += credit.amount - refund;
    }
    stepCredits[key] = (day: credit.day, amount: credit.amount, active: done);
  }

  void setExerciseTick(int day, String session, String exercise, bool done) {
    final key = '$day|$session', list = ticks.putIfAbsent(key, () => []);
    if (list.contains(exercise) == done) return;
    rewardStep('exercise|$key|$exercise', done, task: Pick('habit', session.startsWith('mobility') ? 'mobility' : 'training'));
    if (done) { list.add(exercise); } else { list.remove(exercise); }
  }

  void setTestResult(int week, String name, String value) {
    final key = '$week|$name', cleaned = value.trim();
    if ((testResults[key] ?? '').isNotEmpty != cleaned.isNotEmpty) {
      rewardStep('test|$key', cleaned.isNotEmpty, task: const Pick('habit', 'training'));
    }
    if (cleaned.isEmpty) { testResults.remove(key); } else { testResults[key] = cleaned; }
  }

  StepSource stepsFor(String habit, int day, {String? label, Todo? todo, Topic? topic, int? testWeek}) {
    final chosen = pick;
    if (label == null && todo == null && topic == null && chosen != null &&
        (chosen.habit == habit || chosen.kind == 'work' && isWork(habit))) {
      label = chosen.text;
    }
    if (isWork(habit) || habit == 'todo') {
      final list = isWork(habit) ? openWork : openTodos;
      todo ??= label == null ? (isWork(habit) ? workFor(habit, day) : list.firstOrNull)
          : todos.where((t) => t.text == label).firstOrNull;
    }
    if (habit == 'learn') {
      topic ??= topics.where((t) => t.name == label || t.step == label || t.steps.any((s) => s.title == label)).firstOrNull
          ?? openTopics.firstOrNull;
    }
    return StepSource(this, habit, day, todo: todo, topic: topic, testWeek: testWeek);
  }
  bool get characterPending => world.age > characterAge;
  int? get trouble => troubleDay == null ? null : troubleKind(troubleDay!);
  bool get choicesWaiting => site == null && !characterPending && choices.isNotEmpty;
  bool get atHome => focus == null && rest == null && reward == null;

  List<BuildChoice> get choices {
    if (site != null) return [];
    if (offers.isEmpty) offers.addAll(buildChoices(built, upgrades));
    return [for (final id in offers)
      if (id.startsWith('b')) BuildChoice(id, buildingTime(int.parse(id.substring(1))), buildingPrice(world.age, first: built.isEmpty))
      else BuildChoice(id, upgradeTime(world.age), 2 * (level(id) + 1))];
  }

  bool choose(String id) {
    settle();
    if (!atHome || characterPending || site != null) return false;
    final choice = choices.where((c) => c.id == id).firstOrNull;
    if (choice == null || stars < choice.price) return false;
    stars -= choice.price;
    site = BuildSite(id, choice.minutes, choice.minutes.toDouble());
    offers.clear();
    final saved = spareHands;
    spareHands = 0;
    _work(saved);
    settle();
    return true;
  }

  bool chooseCharacter(String name) {
    if (!atHome || !characterPending || !townCharacters.contains(name)) return false;
    character = name;
    characterAge = world.age;
    return true;
  }

  bool canUseTool(int index) => index >= 0 && index < buildingTools.length && site != null && troubleDay == null &&
      world.age >= buildingTools[index].age && site!.left >= buildingTools[index].minutes / 2 && stars >= buildingTools[index].price;
  bool useTool(int index) {
    settle();
    if (!atHome || !canUseTool(index)) return false;
    stars -= buildingTools[index].price;
    _work(buildingTools[index].minutes.toDouble());
    return true;
  }

  /// Building work as minutes of focus with the phone away, the only unit people see.
  int focusFor(num work) => (work / focusWork(1, 0, level('tools'))).ceil();

  void _work(double minutes) {
    if (minutes > 0 && stepDebt > 0) {
      final repaid = minutes.clamp(0, stepDebt).toDouble();
      stepDebt -= repaid;
      minutes -= repaid;
    }
    if (troubleDay != null) {
      if (minutes >= 0) {
        heldWork += minutes;
        if (site == null) heldWork = heldWork.clamp(0, spareLimit).toDouble();
        return;
      }
      final returned = (-minutes).clamp(0, heldWork).toDouble();
      heldWork -= returned;
      minutes += returned;
      if (minutes == 0) return;
    }
    final current = site;
    if (current == null) {
      spareHands = (spareHands + minutes).clamp(0, spareLimit).toDouble();
      return;
    }
    final remaining = current.left;
    current.left = (remaining - minutes).clamp(0, current.total).toDouble();
    if (current.left > 0) return;
    spareHands = (spareHands + minutes - remaining).clamp(0, spareLimit).toDouble();
    final id = current.building;
    if (id == null) {
      upgrades[current.id] = level(current.id) + 1;
    } else {
      built.add(id);
    }
    stars++;
    lastFinished = current.id;
    finishedAt = clock().millisecondsSinceEpoch;
    site = null;
    offers.clear();
  }

  Map<String, double> _deedEntries() {
    final out = <String, double>{};
    double credit(String key, int units, String kind) => deedLedger[key] ?? deedWork(units, kind, level('school'), level('ground'));
    for (final l in logs) {
      if (l.kind == 'skip') continue;
      if (l.creditId == 0) l.creditId = nextDeedId++;
      final key = 'log|${l.at.millisecondsSinceEpoch}|${l.habit}|${l.kind}|${l.creditId}';
      out[key] = credit(key, (l.kind == 'full' ? fullDeed : tinyDeed) * 2, l.habit);
    }
    for (final t in todos) {
      if (t.doneAt == null) continue;
      if (t.creditId == 0) t.creditId = nextDeedId++;
      final key = 'todo|${t.doneAt!.millisecondsSinceEpoch}|${t.creditId}';
      out[key] = credit(key, todoDeed * 2, 'todo');
    }
    for (final t in topics) {
      if (t.doneAt == null) continue;
      if (t.creditId == 0) t.creditId = nextDeedId++;
      final key = 'topic|${t.doneAt!.millisecondsSinceEpoch}|${t.creditId}';
      out[key] = credit(key, topicDeed * 2, 'learn');
    }
    for (final e in _litByDay().entries) {
      if (!e.value.containsAll({Cat.work, Cat.learn, Cat.train})) continue;
      final key = 'phase|${e.key}';
      out[key] = credit(key, threePhaseDeed * 2, 'phase');
    }
    return out;
  }

  void _syncDeeds() {
    final entries = _deedEntries();
    troubleTasks.removeWhere((key) => !entries.containsKey(key));
    final removed = deedLedger.entries.where((e) => !entries.containsKey(e.key)).fold<double>(0, (n, e) => n + e.value);
    if (removed > 0) {
      final available = heldWork + (site == null ? spareHands : site!.total - site!.left);
      final refund = removed.clamp(0, available).toDouble();
      _work(-refund);
      stepDebt += removed - refund;
    }
    final added = entries.entries.where((e) => !deedLedger.containsKey(e.key)).toList();
    for (final e in added) {
      final capacity = stepDebt + (troubleDay != null ? (site == null ? spareLimit - heldWork : e.value)
          : (site?.left ?? 0) + spareLimit - spareHands);
      final amount = e.value.clamp(0, capacity < 0 ? 0 : capacity).toDouble();
      entries[e.key] = amount;
      _work(amount);
      final parts = e.key.split('|');
      final duplicateTask = parts.first == 'log' && added.any((a) =>
          a.key.startsWith('todo|${parts[1]}|') && (parts[2] == 'todo' || isWork(parts[2])));
      if (troubleDay != null && !e.key.startsWith('phase|') && !duplicateTask &&
          (parts.first != 'log' || parts[3] == 'full')) {
        troubleTasks.add(e.key);
        if (troubleDeeds >= 2) clearTrouble();
      }
    }
    deedLedger..clear()..addAll(entries);
  }

  void clearTrouble() {
    if (troubleDay == null) return;
    troubleDay = null;
    troubleTasks.clear();
    final now = clock().millisecondsSinceEpoch;
    if (now > workedAt) workedAt = now;
    final saved = heldWork;
    heldWork = 0;
    _work(saved);
    greeting = 'All clear. Everyone saw what you did.';
  }

  /// Time alone never builds. It only brings trouble after long idle hours, and the welcome back.
  void _advance() {
    final now = clock(), ms = now.millisecondsSinceEpoch;
    if (ms <= workedAt) return;
    if (ms - lastLook >= const Duration(days: 2).inMilliseconds) greeting = 'You are back! We kept the fire going.';
    final data = nudgeData, start = data['startMinute'] as int, end = data['endMinute'] as int;
    if (troubleDay == null && focus == null && rest == null) {
      // Search at most a week to find the first idle working day, even after a long absence.
      final from = DateTime.fromMillisecondsSinceEpoch(workedAt), active = data['lastActive'] as int;
      for (var offset = -1; offset <= 7; offset++) {
        final d = DateTime(from.year, from.month, from.day + offset, 12);
        final w = plannedWindow(d, start, end);
        var at = DateTime.fromMillisecondsSinceEpoch(idleFrom(w.start.millisecondsSinceEpoch, active, w.start.millisecondsSinceEpoch) + idleMinutes * 60000);
        if (at.isBefore(w.start)) at = w.start;
        if (at.millisecondsSinceEpoch < workedAt) at = from;
        if (at.isAfter(now)) continue;
        if (troubleDue(at.millisecondsSinceEpoch, active, w.start.millisecondsSinceEpoch, w.end.millisecondsSinceEpoch,
            workDays.contains(weekdayOf(dayOf(w.start))), 0, 0)) {
          troubleDay = dayOf(w.start);
          troubleTasks.clear();
          break;
        }
      }
    }
    workedAt = ms;
    lastLook = ms;
  }

  World previewFocus(int away, int open) {
    final current = site?.copy();
    if (current == null) return world;
    current.left = (current.left - focusWork(away, open, level('tools'))).clamp(0, current.total).toDouble();
    return World.village(built, current);
  }

  void settle() {
    _syncPick();
    expireRest();
    _advance();
    _syncDeeds();
    final w = world;
    for (final i in [...(built.toList()..sort()), if (w.siteBuilding != null) w.siteBuilding!]) {
      if (places.containsKey(i)) continue;
      final at = freeSpot(i, land(landUnits, places), places);
      if (at == null) throw StateError('No land for building $i');
      places[i] = at;
    }
    final ground = land(landUnits, places), free = treasureLand(land(landUnits, places), places);
    final paths = roads(places, ground), taken = <Cell>{};
    final move = <FoundTreasure>[];
    for (final t in found) {
      if (!free.contains(t.place) || !taken.add(t.place)) move.add(t);
    }
    free.removeAll(taken);
    for (final t in move) {
      final at = treasureSpot(free, paths, near: t.place);
      if (at == null) throw StateError('No land for treasure ${t.id}');
      t.place = at;
      free.remove(at);
    }
    free.removeAll(found.map((t) => t.place));
    final relocate = <int>[];
    for (var i = 0; i < villageUpgrades.length; i++) {
      if (level(villageUpgrades[i].id) == 0 && site?.id != villageUpgrades[i].id) continue;
      final at = upgradePlaces[i];
      if (at != null && free.remove(at)) continue;
      relocate.add(i);
    }
    for (final i in relocate) {
      final near = villageUpgrades[i].id == 'maps' ? landOrder.last : places[w.siteBuilding];
      final at = treasureSpot(free, paths, near: near);
      if (at == null) throw StateError('No land for upgrade $i');
      upgradePlaces[i] = at;
      free.remove(at);
    }
  }

  bool move(int building, Cell to) {
    if (building >= 52) return moveUpgrade(building - 52, to);
    if (building >= 28) return moveTreasure(building - 28, to);
    if (!places.containsKey(building) || !built.contains(building) || !fits(to, building, land(landUnits, places), places)) return false;
    places[building] = to;
    settle();
    return true;
  }

  Map<int, Cell> get treasurePlaces => {for (final t in found) treasures.indexWhere((x) => x.id == t.id): t.place};

  bool moveTreasure(int index, Cell to) {
    if (index < 0 || index >= treasures.length) return false;
    final t = found.where((t) => t.id == treasures[index].id).firstOrNull;
    if (t == null || !treasureLand(land(landUnits, places), places).contains(to) || found.any((x) => x != t && x.place == to) || upgradePlaces.containsValue(to)) return false;
    t.place = to;
    return true;
  }

  bool moveUpgrade(int index, Cell to) {
    if (!upgradePlaces.containsKey(index) || level(villageUpgrades[index].id) == 0 || !treasureLand(land(landUnits, places), places).contains(to) ||
        found.any((t) => t.place == to) || upgradePlaces.entries.any((e) => e.key != index && e.value == to)) {
      return false;
    }
    upgradePlaces[index] = to;
    return true;
  }

  void expireRest() {
    final r = rest;
    if (r != null && clock().isAfter(r.until.add(const Duration(minutes: 60)))) rest = null;
  }

  /// Only the Focus screen starts guarded rounds. Home and widgets start ordinary sessions.
  void startRound(String habit, String label, {int? minutes, bool fire = false, bool guarded = false}) {
    if (focus != null) return;
    expireRest();
    if (!guarded && (rest != null || reward?.run.guarded == true)) return;
    settle();
    final p = pick;
    final h = habits.where((h) => h.id == habit).firstOrNull;
    final exact = p ?? (h == null ? null : choice(h, label: label));
    final f = FocusRun(clock(), minutes ?? focusMinutes, p?.habit ?? habit, p == null ? label : sessionLabel(p), task: exact?.text,
        fire: fire, round: guarded ? rest?.nextRound ?? 1 : 1, guarded: guarded);
    focus = f;
    rest = null;
    reward = null;
    shieldUntil = guarded ? f.shieldEnd.millisecondsSinceEpoch : 0;
  }

  /// Every session and every building brings someone new.
  int get residents => 1 + sessions.length + familyResidents + world.finished;

  /// Closes the running session and keeps whatever it earned, however short it was.
  FocusLog? endFocus(List<String> events) {
    final f = focus;
    if (f == null) return null;
    final before = world.finished;
    settle(); // Keep the run present so catch-up never starts trouble inside a round.
    final now = clock(), t = splitSession(f.start, now, events);
    final h = habits.where((h) => h.id == f.habit).firstOrNull;
    if (h != null) workedOn(choice(h, label: f.task ?? f.label));
    if (now.millisecondsSinceEpoch > lastSessionEnd) lastSessionEnd = now.millisecondsSinceEpoch;
    final x = FocusLog(f.start, t.away.inMinutes, t.open.inMinutes, f.label, end: now);
    if (x.units > 0) { sessions.add(x); familyResidents += level('families'); }
    final full = f.guarded && !now.isBefore(f.end);
    final earnedStars = full ? (f.round == 4 ? 3 : 1) : !f.guarded && x.away + x.open >= 25 ? 1 : 0;
    stars += earnedStars;
    if (full) lastFullRound = now.millisecondsSinceEpoch;
    final hadTrouble = troubleDay != null;
    if (full && f.minutes >= 10 || !f.guarded && x.away + x.open >= 10) clearTrouble();
    var work = focusWork(x.away, x.open, level('tools'));
    _work(work);
    String? prize;
    if (earnsChest(f, now, events)) {
      final t = drawTreasure({for (final t in found) t.id}, golden: f.round == 4, maps: level('maps'));
      prize = t?.id ?? 'bricks';
      if (t == null) {
        bricks += 20;
        _work(100);
        work += 100;
      } else {
        settle();
        final ground = land(landUnits, places);
        final free = treasureLand(ground, places)..removeAll([...found.map((t) => t.place), ...upgradePlaces.values]);
        final at = treasureSpot(free, roads(places, ground));
        if (at == null) throw StateError('No land for treasure ${t.id}');
        found.add(FoundTreasure(t.id, now, at));
      }
    }
    focus = null;
    rest = full ? FocusRest(f.end.add(Duration(minutes: f.breakMinutes)), f.round % 4 + 1, f.breakMinutes) : null;
    if (!full) shieldUntil = 0;
    reward = FocusResult(f, x.units == 0 ? null : x, before, full, prize,
        earnedStars: earnedStars, work: work, cleared: hadTrouble && troubleDay == null,
        finishedSite: finishedAt > f.start.millisecondsSinceEpoch && finishedAt <= now.millisecondsSinceEpoch ? lastFinished : null);
    settle();
    return x.units == 0 ? null : x;
  }

  /// Marks a work task finished without touching the day's blocks.
  void finishWork(String text) {
    settle();
    final t = openWork.where((t) => t.text == text).firstOrNull;
    if (t == null) return;
    t
      ..doneAt = clock()
      ..worked += 1;
    _syncDeeds();
  }

  /// Marks a card. [learned] and [next] are for topics, [finished] and [worked] for work, [pick] chooses the to-do shown.
  Log complete(Habit h, String kind, {String learned = '', String next = '', bool finished = false, int pick = 0, Todo? worked, Pick? target}) {
    settle();
    final now = clock(), full = kind == 'full';
    final chosen = this.pick;
    final selected = target ?? (isWork(h.id) && worked != null ? Pick('work', worked.text)
        : chosen != null && (chosen.habit == h.id || chosen.kind == 'work' && isWork(h.id)) ? chosen
        : h.id == 'todo' && openTodos.isNotEmpty ? Pick('own', openTodos[pick % openTodos.length].text) : choice(h));
    final existing = checkInFor(selected);
    if (existing != null) return existing;
    var note = learned, before = '';
    if (h.id == 'learn' && full) {
      final t = topics.firstWhere((t) => t.name == selected.text);
      before = t.step;
      note = '${t.name}: $learned';
      if (next.isNotEmpty) t.step = next;
    } else if (h.id == 'todo' && full && openTodos.isNotEmpty) {
      final t = openTodos.firstWhere((t) => t.text == selected.text);
      note = t.text;
      t.doneAt = now;
    } else if (isWork(h.id) && kind != 'skip') {
      final t = worked ?? openWork.where((t) => t.text == selected.text).firstOrNull;
      note = t?.text ?? '';
      if (t != null && full) {
        t.worked++;
        if (finished) t.doneAt = now;
      }
    }
    String? block;
    if (isWork(h.id)) {
      final free = dayBlocks(dayOf(now)).where((b) => b.cat == Cat.work && !handled(b.id, dayOf(now))).toList();
      block = free.where((b) => !startTime(b, dayOf(now)).isAfter(now) && endTime(b, dayOf(now)).isAfter(now)).firstOrNull?.id
          ?? free.where((b) => startTime(b, dayOf(now)).isAfter(now)).firstOrNull?.id
          ?? free.firstOrNull?.id;
    }
    final log = Log(h.id, now, kind, note, before)..target = selected ..block = block;
    logs.add(log);
    if (kind != 'skip') workedOn(selected);
    if (_pick?.same(selected) ?? false) _pick = null;
    _syncDeeds();
    return log;
  }

  void undo(Log l) {
    settle();
    if (!logs.remove(l)) return;
    if (l.kind != 'full') { _syncDeeds(); return; }
    if (l.habit == 'learn' && l.before.isNotEmpty) {
      final name = l.target?.text ?? l.note.split(': ').first;
      final t = topics.where((t) => t.name == name).firstOrNull ?? openTopics.firstOrNull;
      t?.step = l.before;
    } else if (l.habit == 'todo' || isWork(l.habit)) {
      final t = todos.where((t) => t.text == l.note && t.work == isWork(l.habit)).firstOrNull;
      if (t != null) {
        if (t.doneAt == l.at) t.doneAt = null;
        if (t.work && t.worked > 0) t.worked--;
      }
    }
    _syncDeeds();
  }

  void setTodoDone(Todo t, bool done) {
    settle();
    t.doneAt = done ? clock() : null;
    _syncDeeds();
  }

  void setTopicDone(Topic t, bool done) {
    settle();
    t.doneAt = done ? clock() : null;
    _syncDeeds();
  }

  /// What a card asks for on a day, or null when it has nothing to ask.
  String? task(Habit h, int day, [int swaps = 0]) {
    if (isWork(h.id)) {
      final over = !endTime(blocks.firstWhere((b) => b.id == h.block), day).isAfter(clock());
      return workFor(h.id, day)?.text ?? (over ? 'What did you work on?' : 'Pick the next piece of work');
    }
    switch (h.id) {
      case 'training':
        final key = sessionKey(day);
        return key == null || key == 'rest' ? null : sessionFor(key, weekOf(day)).name;
      case 'mobility':
        return (day - startDay) % 7 == 6 ? 'Long mobility, 25 min' : 'Mobility, 10 min';
      case 'learn':
        return openTopics.isEmpty ? null : openTopics.first.step;
      case 'todo':
        final open = openTodos;
        return open.isEmpty ? 'Add one thing that is on your mind' : open[swaps % open.length].text;
      default:
        return h.option(day, swaps);
    }
  }

  bool handled(String habit, int day) => logFor(habit, day) != null;

  List<Habit> openIn(Block b, int day) => [for (final h in itemsIn(b, day)) if (!handled(h.id, day)) h];

  /// Open cards: the current block, then what is still ahead, then what was missed.
  List<Habit> queue(DateTime now) {
    final day = dayOf(now), all = dayBlocks(day);
    final ahead = all.where((b) => endTime(b, day).isAfter(now)), missed = all.where((b) => !endTime(b, day).isAfter(now));
    return [for (final b in [...ahead, ...missed]) ...openIn(b, day)];
  }

  /// Whether the habit was done on each of the last 14 days, oldest first. Nothing ever resets.
  List<bool> history(String habit, int today) {
    final done = {for (final l in logs) if (l.habit == habit && l.kind != 'skip') dayOf(l.at)};
    return [for (var d = today - historyDays + 1; d <= today; d++) done.contains(d)];
  }

  /// style -> (acted on, sent). A nudge counts once its 90-minute window has closed.
  Map<String, (int, int)> results(DateTime now) {
    final out = {for (final s in styles) s: (0, 0)};
    for (final n in nudges.values) {
      final end = n.at.add(responseWindow);
      if (end.isAfter(now)) continue;
      final hit = logs.any((l) => l.kind != 'skip' && n.habits.contains(l.habit) && !l.at.isBefore(n.at) && l.at.isBefore(end));
      final (a, b) = out[n.style]!;
      out[n.style] = (a + (hit ? 1 : 0), b + 1);
    }
    return out;
  }
}
