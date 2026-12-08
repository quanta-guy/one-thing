import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/logic.dart';
import 'package:habit_tracker/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var now = DateTime(2026, 12, 14, 8);
  var acceptGuard = true;
  final native = <MethodCall>[];
  final notifications = <MethodCall>[];
  setUpAll(AndroidFlutterLocalNotificationsPlugin.registerWith);
  setUp(() {
    now = DateTime(2026, 12, 14, 8);
    clock = () => now;
    acceptGuard = true;
    native.clear();
    notifications.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('inbox'), (call) async {
      native.add(call);
      return switch (call.method) { 'guard' || 'focusOn' => acceptGuard, 'all' => <String>[], _ => null };
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dexterous.com/flutter/local_notifications'), (call) async {
      notifications.add(call);
      if (call.method == 'zonedSchedule') {
        final id = (call.arguments as Map)['id'];
        final prefs = await SharedPreferences.getInstance();
        final saved = jsonDecode(prefs.getString('state')!) as Map;
        expect((saved['nudges'] as Map).containsKey('$id'), true);
      }
      return null;
    });
  });
  tearDown(() => clock = DateTime.now);

  test('invalid JSON, field types and block lengths recover to the last good village', () async {
    final good = AppState.fresh()..todos.insert(0, Todo('Kept task'));
    final broken = [
      '{broken',
      '[]',
      jsonEncode(good.toJson()..['blocks'] = List.filled(12, good.blocks.first.toJson())),
      jsonEncode(good.toJson()..['blocks'] = []),
      jsonEncode(good.toJson()..['workDays'] = ['Monday']),
      jsonEncode(good.toJson()..['todos'] = 'not a list'),
      jsonEncode(good.toJson()..['todos'] = [{'text': 12}]),
      jsonEncode(good.toJson()..['hideTaskNames'] = 'yes'),
    ];
    for (final bad in broken) {
      SharedPreferences.setMockInitialValues({'state': bad, 'state_good': jsonEncode(good.toJson())});
      final local = Store();
      await local.load();
      expect(local.restored, true);
      expect(local.state.todos.first.text, 'Kept task');
      final prefs = await SharedPreferences.getInstance();
      final savedBad = prefs.getKeys().where((k) => k.startsWith('state_broken_'));
      expect(savedBad, isNotEmpty);
      expect(savedBad.length, lessThanOrEqualTo(3));
      expect(savedBad.map(prefs.getString), contains(bad));
      final reopened = Store();
      await reopened.load();
      expect(reopened.restored, false);
      expect(reopened.state.todos.first.text, 'Kept task');
    }
  });

  test('keeps at most three broken texts and falls back to fresh if the good snapshot is broken', () async {
    SharedPreferences.setMockInitialValues({
      'state': 'broken', 'state_good': 'also broken',
      for (var i = 0; i < 4; i++) 'state_broken_$i': 'old $i',
    });
    final local = Store();
    await local.load();
    expect(local.restored, true);
    expect(local.state.habits, isNotEmpty);
    final prefs = await SharedPreferences.getInstance();
    final broken = prefs.getKeys().where((k) => k.startsWith('state_broken_')).toList();
    expect(broken, hasLength(3));
    expect(broken, isNot(contains('state_broken_0')));
    expect(() => jsonDecode(prefs.getString('state')!), returnsNormally);
  });

  test('saves one good snapshot per app day and monotonically increasing revisions', () async {
    final local = Store();
    await local.changed(0);
    final prefs = await SharedPreferences.getInstance();
    final first = prefs.getString('state_good'), revision = local.state.revision;
    local.state.todos.insert(0, Todo('Later today'));
    await local.changed(0);
    expect(local.state.revision, greaterThan(revision));
    expect(prefs.getString('state_good'), first);
    now = now.add(const Duration(days: 1));
    await local.changed(0);
    expect(prefs.getString('state_good'), contains('Later today'));
    expect(prefs.getInt('state_good_day'), dayOf(now));
  });

  test('a daily backup failure does not prevent acknowledging an already saved spoken task', () async {
    SharedPreferences.setMockInitialValues({'state_good_day': 'damaged metadata'});
    var dropped = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('inbox'), (call) async {
      if (call.method == 'all') return ['One spoken task'];
      if (call.method == 'drop') dropped = call.arguments as int;
      return null;
    });
    final local = Store();
    await local.takeInbox();
    expect(dropped, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('state'), contains('One spoken task'));
  });

  test('resume reloads a higher revision before saving and stale saves cannot overwrite it', () async {
    final local = Store();
    await local.load();
    final newer = AppState.fresh()..revision = 50;
    newer.todos.insert(0, Todo('Newer task'));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('state', jsonEncode(newer.toJson()));
    await local.refresh();
    expect(local.state.todos.first.text, 'Newer task');
    expect(local.state.revision, greaterThan(50));

    final stale = Store()..state.todos.insert(0, Todo('Stale task'));
    await stale.changed(0);
    final saved = AppState.fromJson(jsonDecode(prefs.getString('state')!) as Map<String, dynamic>);
    expect(saved.todos.first.text, 'Newer task');
    expect(stale.state.todos.first.text, 'Newer task');
  });

  test('refused native guard is cleared on load and resume cannot arm it again', () async {
    final state = AppState.fresh()..startRound('w1', 'Work', minutes: 10, guarded: true);
    SharedPreferences.setMockInitialValues({'state': jsonEncode(state.toJson())});
    acceptGuard = false;
    final local = Store();
    await local.load();
    expect(local.state.shieldUntil, 0);
    await local.refresh();
    expect(local.state.shieldUntil, 0);
    expect(native.where((c) => c.method == 'focusOn'), isEmpty);
    expect(native.where((c) => c.method == 'guard').last.arguments, 0);
    final prefs = await SharedPreferences.getInstance();
    expect((jsonDecode(prefs.getString('state')!) as Map)['shieldUntil'], 0);
  });

  test('due cards come from the saved schedule and never replace an explicit choice', () {
    final local = Store(), s = AppState.fresh();
    local.state = s;
    s.nudges[1] = Nudge(now.subtract(const Duration(minutes: 1)), 'plain', ['learn']);
    local.selectDueNudge();
    expect(s.pick!.habit, 'learn');
    s.pick = Pick('work', s.openWork.last.text);
    local.selectDueNudge();
    expect(s.pick!.text, s.openWork.last.text);
    s.pick = null;
    s.nudges
      ..clear()
      ..[2] = Nudge(now.add(const Duration(minutes: 1)), 'plain', ['learn']);
    local.selectDueNudge();
    expect(s.pick, isNull);
  });

  test('hidden reminders are private, generic, saved before delivery and clear old notifications', () async {
    final local = Store()..allowed = true;
    local.state.pick = Pick('work', local.state.openWork.first.text);
    local.state.nudges[999] = Nudge(now.subtract(const Duration(hours: 1)), 'plain', ['w1']);
    await local.setHideTaskNames(true);
    expect(notifications.where((c) => c.method == 'cancel').map((c) => (c.arguments as Map)['id']), contains(999));
    final schedules = notifications.where((c) => c.method == 'zonedSchedule');
    expect(schedules, isNotEmpty);
    for (final call in schedules) {
      final args = call.arguments as Map, details = (call.arguments as Map)['platformSpecifics'] as Map;
      expect(args['title'], 'One Thing');
      expect(args['body'], 'Your robots are ready when you are.');
      expect(details['visibility'], NotificationVisibility.private.index);
      expect(args['payload'], isEmpty);
    }
    final prefs = await SharedPreferences.getInstance();
    final saved = AppState.fromJson(jsonDecode(prefs.getString('state')!) as Map<String, dynamic>);
    expect(saved.hideTaskNames, true);
    expect(saved.nudges, isNotEmpty);
    expect(saved.nudgeData['task'], 'Your robots are ready when you are.');
    expect(saved.nudgeData['hideTaskNames'], true);
    expect(AppState.fresh().hideTaskNames, false);
  });

  test('validates collection lengths and element types before applying a saved state', () {
    for (final bad in [
      AppState.fresh().toJson()..['built'] = List.filled(29, 0),
      AppState.fresh().toJson()..['habits'] = List.filled(1001, {}),
      AppState.fresh().toJson()..['logs'] = [false],
      AppState.fresh().toJson()..['ticks'] = {'key': [1]},
      AppState.fresh().toJson()..['revision'] = -1,
    ]) {
      expect(() => AppState.fromJson(bad), throwsA(anything));
    }
  });

  testWidgets('recovery message appears once and Setup saves the reminder privacy switch', (t) async {
    store.state = AppState.fresh();
    store.restored = true;
    store.focusScreen = false;
    store.allowed = false;
    await t.pumpWidget(const App());
    await t.pump();
    expect(find.text('We had to restore an earlier village.'), findsOneWidget);
    expect(store.restored, false);
    await t.pump(const Duration(seconds: 5));
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const App());
    await t.pump();
    expect(find.text('We had to restore an earlier village.'), findsNothing);
    await t.pumpWidget(const MaterialApp(home: SetupPage()));
    await t.pump();
    await t.ensureVisible(find.text('Hide task names in reminders'));
    await t.tap(find.text('Hide task names in reminders'));
    await t.pumpAndSettle();
    expect(store.state.hideTaskNames, true);
    final prefs = await SharedPreferences.getInstance();
    expect((jsonDecode(prefs.getString('state')!) as Map)['hideTaskNames'], true);
    await t.pumpWidget(const SizedBox());
  });
}
