import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'day.dart';
import 'home.dart';
import 'logic.dart';
import 'pages.dart';
import 'today.dart';

const daysAhead = 30;
const _focusAlarm = 1;
const _breakAlarm = 2;
const condensed = 'sans-serif-condensed'; // ships with Android

final store = Store();

class Store extends ChangeNotifier {
  AppState state = AppState.fresh();
  bool allowed = false;
  bool shield = false, quiet = false; // access granted for Focus mode
  bool focusScreen = false;
  final _plugin = FlutterLocalNotificationsPlugin();
  static const _inbox = MethodChannel('inbox');
  int _revision = 0, _alarmVersion = 0;
  final _planned = <int, String>{}; // what this run has already scheduled
  String? _lastNudge;
  bool _readingInbox = false;
  bool restored = false;
  Future<void> _saving = Future<void>.value();

  /// Tests only: each widget test has its own fake clock, and a save left waiting on an old one never ends.
  void forgetSaves() => _saving = Future<void>.value();

  AndroidFlutterLocalNotificationsPlugin get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()!;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      state = await _readState(prefs);
    } catch (e) {
      debugPrint('Loading village failed: $e');
      state = AppState.fresh();
      restored = true;
    }
    selectDueNudge();
    final oldGuard = state.shieldUntil;
    await syncGuard();
    if (restored || state.shieldUntil != oldGuard) {
      try { await _save(); } catch (e) { debugPrint('Saving recovered village failed: $e'); }
    }
    await sendNudge();
  }

  Future<AppState> _readState(SharedPreferences prefs) async {
    Object? raw;
    try {
      raw = prefs.get('state');
      return raw == null ? AppState.fresh() : AppState.fromJson(jsonDecode(raw as String) as Map<String, dynamic>);
    } catch (e) {
      restored = true;
      debugPrint('Restoring village: $e');
      try {
        final key = 'state_broken_${DateTime.now().microsecondsSinceEpoch}';
        await prefs.setString(key, raw?.toString() ?? 'Unreadable state');
        final broken = prefs.getKeys().where((k) => k.startsWith('state_broken_')).toList()..sort();
        for (final old in broken.take(broken.length > 3 ? broken.length - 3 : 0)) { await prefs.remove(old); }
      } catch (e) { debugPrint('Keeping broken state failed: $e'); }
      try {
        final good = prefs.getString('state_good');
        if (good != null) return AppState.fromJson(jsonDecode(good) as Map<String, dynamic>);
      } catch (e) { debugPrint('Good snapshot failed: $e'); }
      return AppState.fresh();
    }
  }

  Future<bool> _reloadIfNewer(SharedPreferences prefs) async {
    await prefs.reload();
    final saved = await _readState(prefs);
    if (saved.revision <= state.revision) return false;
    state = saved;
    ++_revision;
    _planned.clear();
    _lastNudge = null;
    notifyListeners();
    return true;
  }

  Future<void> startNotifications() async {
    await _plugin.initialize(
      const InitializationSettings(android: AndroidInitializationSettings('ic_nudge')),
    );
    await _android.requestNotificationsPermission();
    if (state.upgraded) await _plugin.cancelAll();
    await _android.deleteNotificationChannel('focus');
    await _focusAlarms();
    await refresh();
  }

  /// The due card comes from our saved schedule; notification intents carry no authority.
  void selectDueNudge() {
    if (state.pick != null) return;
    final now = clock();
    final due = state.nudges.values.where((n) => !n.at.isAfter(now) && now.difference(n.at) < responseWindow).toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    for (final n in due) {
      for (final id in n.habits) {
        final h = state.habits.where((h) => h.id == id && state.task(h, dayOf(now)) != null).firstOrNull;
        if (h == null) continue;
        final p = state.choice(h);
        if (state.available(p) && !state.checked(p)) { state.pick = p; return; }
      }
    }
  }

  /// Re-plans nudges and redraws. Called on open, on resume and after edits.
  Future<void> refresh() async {
    try {
      await _reloadIfNewer(await SharedPreferences.getInstance());
    } catch (e) { debugPrint('Reloading village failed: $e'); }
    selectDueNudge();
    try {
      allowed = await _android.areNotificationsEnabled() ?? false;
    } catch (e) {
      debugPrint('Notification check failed: $e');
    }
    shield = await _native('shield', false);
    quiet = await _native('quiet', false);
    await syncGuard();
    try {
      await takeInbox();
    } catch (e) {
      debugPrint('Reading spoken to-dos failed: $e');
    }
    await changed(daysAhead);
  }

  /// Moves spoken to-dos into the list. They leave the inbox only after the list is saved.
  Future<void> takeInbox() async {
    if (_readingInbox) return;
    _readingInbox = true;
    try {
      final said = await _inbox.invokeListMethod<String>('all') ?? [];
      if (said.isEmpty) return;
      for (final text in said) {
        state.todos.insert(0, Todo.spoken(text));
      }
      await _save();
      await _inbox.invokeMethod('drop', said.length);
      unawaited(sendNudge());
      notifyListeners();
    } finally {
      _readingInbox = false;
    }
  }

  Future<void> speak() => _inbox.invokeMethod('speak');

  /// Calls the Android side. Falls back quietly, because none of these may ever block the app.
  Future<T> _native<T>(String method, T otherwise, [Object? arguments]) async {
    try {
      return await _inbox.invokeMethod<T>(method, arguments) ?? otherwise;
    } catch (e) {
      debugPrint('$method failed: $e');
      return otherwise;
    }
  }

  Future<({int? minutes, bool fire})?> takeGo() async {
    final request = await _native<Object?>('go', false);
    if (request == true) return (minutes: null, fire: false);
    if (request is! Map) return null;
    final minutes = request['minutes'];
    return (minutes: minutes is int && const [10, 25, 50].contains(minutes) ? minutes : null, fire: request['fire'] == true);
  }

  /// Tells the nudge widget what it needs to pick a mood by itself. Skipped when nothing changed.
  Future<void> sendNudge() async {
    final data = state.nudgeData, key = jsonEncode(data);
    if (key == _lastNudge) return;
    _lastNudge = key;
    try {
      await _inbox.invokeMethod<void>('nudge', data);
    } catch (e) {
      _lastNudge = null; // try again next time
      debugPrint('Nudge widget failed: $e');
    }
  }

  Future<void> openShieldSettings() => _native<Object?>('shieldSettings', null);
  Future<void> openQuietSettings() => _native<Object?>('quietSettings', null);
  Future<void> setHideTaskNames(bool value) async {
    state.hideTaskNames = value;
    ++_revision;
    _planned.clear();
    notifyListeners();
    await _save();
    try {
      await Future.wait([for (final id in state.nudges.keys) _plugin.cancel(id)]);
    } catch (e) { debugPrint('Clearing task reminders failed: $e'); }
    await changed(daysAhead);
  }
  Future<void> syncGuard() async {
    final until = state.shieldUntil;
    final accepted = await _native('guard', true, until);
    if (!accepted && state.shieldUntil == until) state.shieldUntil = 0;
  }

  Future<void> releaseGuard() {
    state.shieldUntil = 0;
    return syncGuard();
  }
  Future<bool> hasWidget() => _native('hasWidget', false);
  Future<bool> pinWidget(String which) => _native('pin', false, which);
  Future<void> sendWidget(Uint8List image, String task, String button) =>
      _native<Object?>('widget', null, {'image': image,
        'task': state.hideTaskNames ? 'Your robots are ready when you are.' : task, 'button': button});
  Future<List<String>> focusEvents() async => (await _native<List<Object?>>('focusEvents', [])).cast<String>();

  void openFocus({String? habit, String? label}) {
    if (habit != null && label != null) {
      final h = state.habits.where((h) => h.id == habit).firstOrNull;
      if (h != null) {
        final p = state.choice(h, label: label);
        if (state.available(p) && !state.checked(p)) state.pick = p;
      }
    }
    focusScreen = true;
    unawaited(changed(0));
    notifyListeners();
  }

  void closeFocus() {
    if (state.focus?.guarded == true || state.rest != null || state.reward?.run.guarded == true) return;
    focusScreen = false;
    notifyListeners();
  }

  Future<void> _focusAlarms() async {
    final version = ++_alarmVersion;
    try {
      await Future.wait([_plugin.cancel(_focusAlarm), _plugin.cancel(_breakAlarm)]);
      if (version != _alarmVersion) return;
      final f = state.focus, r = state.rest;
      const details = NotificationDetails(android: AndroidNotificationDetails('focus_alarm', 'Focus alarms',
          channelDescription: 'Session and break endings', importance: Importance.high, priority: Priority.high,
          audioAttributesUsage: AudioAttributesUsage.alarm, category: AndroidNotificationCategory.alarm,
          visibility: NotificationVisibility.private));
      if (f != null && f.end.isAfter(clock())) {
        await _plugin.zonedSchedule(_focusAlarm, '${f.minutes} minutes. Come and see',
            f.guarded ? 'Your round is built. A chest is waiting.' : 'Come and see what you built.',
            tz.TZDateTime.from(f.end, tz.UTC), details, androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle);
      }
      if (version != _alarmVersion) return;
      final until = r?.until ?? (f == null || !f.guarded ? null : f.end.add(Duration(minutes: f.breakMinutes)));
      final nextRound = r?.nextRound ?? (f?.round ?? 0) % 4 + 1;
      if (until != null && until.isAfter(clock())) {
        await _plugin.zonedSchedule(_breakAlarm, 'Break is over', 'The chest for round $nextRound is waiting.',
            tz.TZDateTime.from(until, tz.UTC), details, androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle);
      }
    } catch (e) {
      debugPrint('Focus alarm failed: $e');
    }
  }

  /// Called right after the session is put in [state].
  void startFocus() {
    final f = state.focus!;
    focusScreen = f.guarded;
    unawaited(_startGuard(f.end.millisecondsSinceEpoch));
    unawaited(_focusAlarms());
    changed(daysAhead);
  }

  Future<void> _startGuard(int until) async {
    final guard = state.shieldUntil;
    final accepted = await _native('focusOn', true, {'until': until, 'shieldUntil': guard, 'quietUntil': guard});
    if (!accepted && state.shieldUntil == guard) {
      state.shieldUntil = 0;
      await changed(0);
    }
  }

  Future<void> stopFocus() async {
    if (state.focus != null) return;
    final guard = state.shieldUntil;
    final accepted = await _native('focusOn', true, {'until': 0, 'shieldUntil': guard, 'quietUntil': guard});
    if (!accepted && state.shieldUntil == guard) state.shieldUntil = 0;
    // The cleared session and its prize are one saved snapshot, before the animation.
    await _save();
    if (state.focus != null) return; // a widget Go may already have started the next round
    await _focusAlarms();
    await changed(daysAhead);
  }

  Future<void> takeBreak() async {
    state.reward = null;
    focusScreen = true;
    await _focusAlarms();
    await changed(daysAhead);
  }

  Future<void> doneFocus() async {
    final released = releaseGuard();
    state.reward = null;
    state.rest = null;
    focusScreen = false;
    notifyListeners();
    await released;
    await _focusAlarms();
    await changed(daysAhead);
  }

  /// Saves and redraws immediately; older planners stop when a newer edit arrives.
  Future<void> changed([int days = 1]) async {
    state.settle();
    final revision = ++_revision;
    unawaited(sendNudge());
    notifyListeners();
    try {
      await _save();
      if (revision != _revision) return;
      // Step ticks also call changed(0); suppress the next hour across a 4 am rollover.
      await _plan(days < 2 ? 2 : days, revision);
      await _save();
    } catch (e) {
      debugPrint('Planning failed: $e');
    }
  }

  Future<void> _save() {
    final next = _saving.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (await _reloadIfNewer(prefs)) throw StateError('Loaded a newer village instead of overwriting it');
      final revision = state.revision + 1;
      final data = jsonEncode(state.toJson()..['revision'] = revision);
      if (!await prefs.setString('state', data)) throw StateError('Could not save state');
      state.revision = revision;
      try {
        final day = dayOf(clock());
        if (prefs.getInt('state_good_day') != day) {
          if (!await prefs.setString('state_good', data) || !await prefs.setInt('state_good_day', day)) {
            throw StateError('Could not save daily snapshot');
          }
        }
      } catch (e) { debugPrint('Daily snapshot failed: $e'); }
    });
    _saving = next.catchError((Object _) {});
    return next;
  }

  Future<void> _drop(int id) async {
    final had = state.nudges.remove(id) != null || _planned.containsKey(id);
    _planned.remove(id);
    if (had) await _plugin.cancel(id);
  }

  Future<void> _plan(int days, int revision) async {
    final now = clock(), today = dayOf(now);
    for (var day = today; day < today + days; day++) {
      final shown = state.dayBlocks(day);
      for (final (i, b) in state.blocks.indexed) {
        if (revision != _revision) return;
        final id = nudgeId(day, i), at = state.startTime(b, day);
        final open = shown.contains(b) ? state.openIn(b, day) : <Habit>[], old = state.nudges[id];
        final f = state.focus;
        final until = state.rest?.until ?? (f == null || !f.guarded ? f?.end : f.end.add(Duration(minutes: f.breakMinutes)));
        final busy = until != null && at.isBefore(until) || state.dropNudge(at);
        if (old != null && !old.at.isAfter(now)) {
          if (open.isEmpty || busy) await _plugin.cancel(id); // already shown, now handled or busy
          continue;
        }
        if (open.isEmpty || !b.nudge || !allowed || busy || !at.isAfter(now)) {
          await _drop(id);
          continue;
        }
        final style = styleFor(day, i), p = day == today ? state.pick : null;
        final h = p == null ? open.first : state.habits.firstWhere((h) => h.id == p.habit);
        final task = p == null ? state.task(h, day)! : state.sessionLabel(p);
        state.nudges[id] = Nudge(at, style, p == null ? [for (final o in open) o.id] : [h.id]);
        final plan = '$at|$style|${h.name}|$task|${h.tiny}|${state.hideTaskNames}';
        if (_planned[id] == plan) continue;
        await _save(); // The card id must be on disk before Android can deliver this reminder.
        if (revision != _revision) return;
        await _plugin.zonedSchedule(
          id,
          state.hideTaskNames ? 'One Thing' : style == 'tiny' ? h.tiny : p == null ? b.name : h.name,
          state.hideTaskNames ? 'Your robots are ready when you are.' : style == 'tiny' ? 'That is enough. It starts: $task' : task,
          tz.TZDateTime.from(at, tz.UTC),
          NotificationDetails(
            android: AndroidNotificationDetails('nudges', 'Nudges',
                channelDescription: 'When a block starts',
                importance: Importance.high,
                priority: Priority.high,
                visibility: NotificationVisibility.private,
                color: Color(b.cat.color),
                ongoing: style == 'sticky',
                autoCancel: style != 'sticky',
                timeoutAfter: const Duration(hours: 6).inMilliseconds),
          ),
          // ponytail: inexact alarms can run some minutes late; switch to exact alarms if that skews results
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
        if (revision == _revision) _planned[id] = plan;
      }
    }
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await store.load();
  runApp(const App());
  await store.startNotifications();
}

class App extends StatelessWidget {
  const App({super.key});

  /// Enclosure grey, white modules, ink from the icon. Colour is kept for the four categories.
  ThemeData _theme(Brightness b) {
    final light = b == Brightness.light;
    final ink = light ? const Color(0xFF17130A) : const Color(0xFFF3F4F2), paper = light ? const Color(0xFFE3E6E4) : const Color(0xFF1C1F20);
    final module = light ? Colors.white : const Color(0xFF2B2F31), soft = light ? const Color(0xFF50554F) : const Color(0xFFB4BAB6);
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFFFFD60A), brightness: b).copyWith(
        primary: ink, onPrimary: paper, surface: paper, onSurface: ink, onSurfaceVariant: soft,
        surfaceContainer: module, surfaceContainerLow: module, surfaceContainerHigh: module, surfaceContainerHighest: light ? const Color(0xFFCBD0CD) : const Color(0xFF3B4042),
        primaryContainer: const Color(0xFFFFD60A), onPrimaryContainer: const Color(0xFF17130A),
        secondaryContainer: const Color(0xFFFFD60A), onSecondaryContainer: const Color(0xFF17130A),
        outline: soft, outlineVariant: light ? const Color(0xFFC3C8C5) : const Color(0xFF43494B));
    final base = ThemeData(colorScheme: scheme).textTheme;
    TextStyle? heavy(TextStyle? s) => s?.copyWith(fontFamily: condensed, fontWeight: FontWeight.w700, letterSpacing: 0, color: ink);
    const button = TextStyle(fontFamily: condensed, fontSize: 20, fontWeight: FontWeight.w700);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: paper,
      textTheme: base.copyWith(
          displaySmall: heavy(base.displaySmall), headlineMedium: heavy(base.headlineMedium), headlineSmall: heavy(base.headlineSmall), titleLarge: heavy(base.titleLarge)),
      appBarTheme: AppBarTheme(backgroundColor: paper, titleTextStyle: heavy(base.headlineSmall)),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: const Color(0xFFFF4B14), linearTrackColor: scheme.surfaceContainerHighest),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: module),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), shape: shape, textStyle: button)),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48), shape: shape)),
    );
  }

  @override
  Widget build(BuildContext context) =>
      MaterialApp(title: 'One Thing', theme: _theme(Brightness.light), darkTheme: _theme(Brightness.dark), home: const Home());
}

// ---------------------------------------------------------------- Setup

class SetupPage extends StatefulWidget {
  const SetupPage({super.key});
  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  void _changed() {
    store.changed(daysAhead);
    if (mounted) setState(() {});
  }

  /// Only the user can switch this on or off, in Android's own settings.
  Future<void> _shield() async {
    final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              scrollable: true,
              title: Text(store.shield ? 'Switch the block off?' : 'Switch the block on'),
              content: Text(store.shield
                  ? 'In the next screen, turn off Usage access or Display over other apps for One Thing.'
                  : 'Two switches, one at a time: Usage access, then Display over other apps. '
                      'Find One Thing in each list and allow it, then come back and tap here again if needed.\n\n'
                      'During Focus mode the app checks once a second which app is on screen. '
                      'If it is Instagram or Snapchat, a block screen covers it. It never reads anything inside an app. '
                      'No accessibility service is used, so banking and UPI apps keep working.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
                TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Open settings')),
              ],
            ));
    if (go == true) await store.openShieldSettings();
  }

  Future<void> _start(Block b) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: b.start ~/ 60, minute: b.start % 60));
    if (t == null) return;
    b.start = t.hour * 60 + t.minute;
    _changed();
  }

  Future<void> _minutes(Block b) async {
    final r = await ask(context, b.name, [('Length in minutes', '${b.minutes}')]);
    final n = int.tryParse(r?.first ?? '');
    if (n == null || n < 5 || n > 600) return;
    b.minutes = n;
    _changed();
  }

  Future<void> _edit(Habit? h, String block) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => EditPage(habit: h, block: block)));
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, s = store.state;
    final work = s.blocks.where((b) => b.cat == Cat.work).fold(0, (n, b) => n + b.minutes);
    return Scaffold(
      appBar: AppBar(title: const Text('Setup')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          if (!store.allowed)
            const ListTile(
                leading: Icon(Icons.notifications_off_outlined),
                title: Text('Nudges are off'),
                subtitle: Text('Allow notifications for One Thing in Android settings.')),
          ListenableBuilder(
            listenable: store,
            builder: (context, _) => SwitchListTile(
                secondary: const Icon(Icons.shield_outlined),
                title: const Text('Block Instagram and Snapchat'),
                subtitle: Text(store.shield
                    ? 'Focus mode only, including short breaks. Stop or Done for now lets them back in.'
                    : 'Focus mode only. Ordinary sessions never block apps.'),
                value: store.shield,
                onChanged: (_) => _shield()),
          ),
          ListenableBuilder(listenable: store, builder: (context, _) => ListTile(
              leading: const Icon(Icons.do_not_disturb_on_outlined),
              title: const Text('Silence notifications in Focus mode'),
              subtitle: Text(store.quiet ? 'Calls and alarms still come through. Ordinary sessions stay as they are.'
                  : 'Allow Do Not Disturb access. One Thing cannot read notifications.'),
              onTap: store.openQuietSettings)),
          SwitchListTile(
              secondary: const Icon(Icons.lock_outline),
              title: const Text('Hide task names in reminders'),
              subtitle: const Text('Use general text in reminders and the town widget.'),
              value: s.hideTaskNames,
              onChanged: (v) { unawaited(store.setHideTaskNames(v)); setState(() {}); }),
          ListTile(
              leading: const Icon(Icons.insights),
              title: const Text('What works'),
              subtitle: const Text('Which nudges you act on, and what you learned'),
              onTap: () => open(context, const ResultsPage())),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Work days', style: text.titleLarge),
              const SizedBox(height: 8),
              Wrap(spacing: 6, children: [
                for (final (i, d) in const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].indexed)
                  FilterChip(
                      label: Text(d),
                      selected: s.workDays.contains(i + 1),
                      onSelected: (on) {
                        on ? s.workDays.add(i + 1) : s.workDays.remove(i + 1);
                        _changed();
                      }),
              ]),
              const SizedBox(height: 20),
              Text('Your day: ${duration(work)} of work', style: text.titleLarge),
            ]),
          ),
          for (final b in s.blocks) ...[
            ListTile(
              leading: CircleAvatar(radius: 8, backgroundColor: Color(b.cat.color)),
              title: Text(b.name),
              subtitle: Wrap(children: [
                TextButton(onPressed: () => _start(b), child: Text(clockText(context, b.start))),
                TextButton(onPressed: () => _minutes(b), child: Text(duration(b.minutes))),
              ]),
              trailing: s.habits.any((h) => h.block == b.id)
                  ? IconButton(
                      tooltip: b.nudge ? 'Nudge is on' : 'Nudge is off',
                      icon: Icon(b.nudge ? Icons.notifications_active : Icons.notifications_off_outlined),
                      onPressed: () {
                        b.nudge = !b.nudge;
                        _changed();
                      })
                  : null,
            ),
            if (b.cat != Cat.work)
              for (final h in s.habits.where((h) => h.block == b.id))
                ListTile(
                    contentPadding: const EdgeInsets.only(left: 56, right: 16),
                    title: Text(h.name),
                    subtitle: Text('Tiny: ${h.tiny}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _edit(h, b.id)),
          ],
          ListTile(leading: const Icon(Icons.add), title: const Text('Add a habit'), onTap: () => _edit(null, 'body')),
        ]),
      ),
    );
  }
}

class EditPage extends StatefulWidget {
  const EditPage({super.key, this.habit, required this.block});
  final Habit? habit;
  final String block;
  @override
  State<EditPage> createState() => _EditPageState();
}

class _EditPageState extends State<EditPage> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.habit?.name);
  late final tiny = TextEditingController(text: widget.habit?.tiny);
  late final options = TextEditingController(text: widget.habit?.options.join('\n'));
  late String block = widget.block;
  late bool note = widget.habit?.note ?? false;
  late final fixed = builtIn.contains(widget.habit?.id); // its text comes from the plan or the lists

  @override
  void dispose() {
    name.dispose();
    tiny.dispose();
    options.dispose();
    super.dispose();
  }

  void _save() {
    if (!form.currentState!.validate()) return;
    final h = Habit(
        id: widget.habit?.id ?? '${DateTime.now().microsecondsSinceEpoch}',
        name: name.text.trim(),
        tiny: tiny.text.trim(),
        options: [for (final l in options.text.split('\n')) if (l.trim().isNotEmpty) l.trim()],
        block: block,
        note: note);
    final habits = store.state.habits, i = habits.indexWhere((x) => x.id == h.id);
    i < 0 ? habits.add(h) : habits[i] = h;
    store.changed(daysAhead);
    Navigator.pop(context);
  }

  void _remove() {
    final habits = store.state.habits, i = habits.indexWhere((x) => x.id == widget.habit!.id);
    final h = habits.removeAt(i);
    store.changed(daysAhead);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      persist: false,
      content: Text('${h.name} removed'),
      action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            habits.add(h);
            store.changed(daysAhead);
          }),
    ));
    Navigator.pop(context);
  }

  String? _required(String? v) => (v ?? '').trim().isEmpty ? 'Needed' : null;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.habit == null ? 'Add a habit' : 'Edit habit'), actions: [
          if (widget.habit != null && !fixed) IconButton(onPressed: _remove, tooltip: 'Remove', icon: const Icon(Icons.delete_outline)),
        ]),
        body: Form(
          key: form,
          child: ListView(padding: const EdgeInsets.all(24), children: [
            TextFormField(controller: name, validator: _required, decoration: const InputDecoration(labelText: 'Habit')),
            const SizedBox(height: 20),
            TextFormField(
                controller: tiny,
                validator: _required,
                decoration: const InputDecoration(labelText: 'Tiny version', helperText: 'Two minutes or less, doable on a bad day')),
            const SizedBox(height: 20),
            if (!fixed) TextFormField(
                controller: options,
                minLines: 3,
                maxLines: 8,
                decoration: const InputDecoration(
                    labelText: 'Versions, one per line', helperText: 'A different one shows each day', alignLabelWithHint: true)),
            const SizedBox(height: 28),
            if (!fixed) DropdownButtonFormField<String>(
                initialValue: block,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Part of the day'),
                items: [for (final b in store.state.blocks) if (b.cat != Cat.work) DropdownMenuItem(value: b.id, child: Text(b.name))],
                onChanged: (v) => setState(() => block = v!)),
            const SizedBox(height: 12),
            if (!fixed) SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ask what I learned'),
                value: note,
                onChanged: (v) => setState(() => note = v)),
            const SizedBox(height: 20),
            FilledButton(onPressed: _save, child: const Text('Save')),
          ]),
        ),
      );
}

// ---------------------------------------------------------------- What works

class ResultsPage extends StatelessWidget {
  const ResultsPage({super.key});

  static const _labels = {
    'plain': ('Plain reminder', 'Names the habit once'),
    'tiny': ('Tiny first step', 'Asks only for the two-minute version'),
    'sticky': ('Stays put', 'Sits in the notification shade until handled'),
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final results = store.state.results(DateTime.now());
    final fewest = results.values.map((r) => r.$2).reduce((a, b) => a < b ? a : b);
    final notes = store.state.logs.reversed.where((l) => l.note.isNotEmpty && l.habit != 'todo' && !isWork(l.habit)).toList();
    return Scaffold(appBar: AppBar(title: const Text('What works')), body: SafeArea(child: ListView(padding: const EdgeInsets.all(24), children: [
      Text('Which nudge gets you moving', style: text.headlineSmall),
      const SizedBox(height: 8),
      Text(fewest < minNudgesPerStyle
          ? 'Too early to call. Each style needs $minNudgesPerStyle nudges; the lowest has $fewest.'
          : 'Share of nudges you acted on within 90 minutes. Small gaps are probably luck.'),
      const SizedBox(height: 20),
      for (final s in styles)
        Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(_labels[s]!.$1, style: text.titleMedium)),
              Text('${results[s]!.$1} of ${results[s]!.$2}', style: text.titleMedium),
            ]),
            Text(_labels[s]!.$2, style: text.bodyMedium),
            const SizedBox(height: 8),
            LinearProgressIndicator(
                value: results[s]!.$2 == 0 ? 0 : results[s]!.$1 / results[s]!.$2, minHeight: 8, borderRadius: BorderRadius.circular(4)),
          ]),
        ),
      const SizedBox(height: 12),
      Text('Things you learned', style: text.headlineSmall),
      const SizedBox(height: 8),
      if (notes.isEmpty) const Text('Lines you save from the learning habit collect here.'),
      for (final l in notes)
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l.note),
            subtitle: Text(MaterialLocalizations.of(context).formatMediumDate(l.at))),
    ])));
  }
}
