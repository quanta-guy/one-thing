import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/civ.dart';
import 'package:habit_tracker/focus.dart';
import 'package:habit_tracker/home.dart';
import 'package:habit_tracker/island.dart';
import 'package:habit_tracker/logic.dart';
import 'package:habit_tracker/main.dart';
import 'package:habit_tracker/pages.dart';
import 'package:habit_tracker/staircase.dart';
import 'package:habit_tracker/today.dart';
import 'package:habit_tracker/town.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MissingArt extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) => key.endsWith('.png') ? Future.error(FlutterError('Missing art: $key')) : rootBundle.load(key);
}

// Every screen must lay out on a small phone with large text.
// With SHOTS=1 and --update-goldens it also writes screenshots to test/shots/.
void main() {
  final shots = Platform.environment['SHOTS'] == '1';
  var events = <String>[], inbox = <String>[];
  Object go = false;
  var nudgeCalls = <Map<Object?, Object?>>[];
  var alarms = <int, Map<Object?, Object?>>{};
  var nativeCalls = <MethodCall>[];

  setUpAll(() async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    for (final (family, file) in [
      ('Roboto', 'Roboto-Regular.ttf'),
      ('sans-serif-condensed', 'RobotoCondensed-Bold.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      final f = File('$dir/$file');
      if (!f.existsSync()) continue;
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
    }
  });

  void phone(WidgetTester t, {Size size = const Size(411, 891), double scale = 1, bool dark = false, DateTime? now}) {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    t.platformDispatcher
      ..textScaleFactorTestValue = scale
      ..platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light
      ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    clock = () => now ?? DateTime(2026, 12, 14, 11, 30);
    events = [];
    inbox = [];
    go = false;
    nudgeCalls = [];
    alarms = {};
    nativeCalls = [];
    store.shield = false;
    store.quiet = false;
    store.focusScreen = false;
    store.forgetSaves();
    SharedPreferences.setMockInitialValues({});
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('inbox'), (c) async {
      nativeCalls.add(c);
      switch (c.method) {
        case 'all':
          return inbox;
        case 'drop':
          expect((await SharedPreferences.getInstance()).getString('state'), contains(inbox.first));
          inbox = inbox.sublist(c.arguments as int);
        case 'focusEvents':
          return events;
        case 'nudge':
          nudgeCalls.add(Map<Object?, Object?>.from(c.arguments as Map));
          return null;
        case 'go':
          final was = go;
          go = false;
          return was;
      }
      return null;
    });
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (c) async {
      final args = c.arguments;
      if (args is Map && c.method == 'zonedSchedule') alarms[args['id'] as int] = Map<Object?, Object?>.from(args);
      if (args is Map && c.method == 'cancel') alarms.remove(args['id']);
      return null;
    });
    addTearDown(() {
      t.view.reset();
      t.platformDispatcher.clearAllTestValues();
      clock = DateTime.now;
    });
  }

  Future<void> shoot(WidgetTester t, String name) async {
    expect(t.takeException(), isNull, reason: name);
    expect(find.textContaining('Quick Add'), findsNothing);
    if (!shots) return;
    await t.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await t.pump();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  Future<void> holdStop(WidgetTester t) async {
    await t.ensureVisible(find.text('Hold to stop'));
    final gesture = await t.startGesture(t.getCenter(find.text('Hold to stop')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 3100)); // the ring starts a frame after the touch
    await gesture.up();
    await t.pumpAndSettle();
  }

  Future<void> startGuarded(WidgetTester t) async {
    await t.tap(find.byTooltip('Focus screen'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Start round 1'));
    await t.tap(find.text('Start round 1'));
    await t.pumpAndSettle();
  }

  AppState grown(int units) {
    final old = World(units), s = AppState.fresh();
    s.sessions.add(FocusLog(DateTime(2026, 12, 13), units ~/ 2, units % 2, 'x'));
    s.built.addAll(old.built);
    s.site = old.complete ? null : BuildSite('b${old.siteBuilding}', buildingTime(old.siteBuilding!),
        buildingTime(old.siteBuilding!) * (1 - old.progress));
    s.seenAge = s.characterAge = old.age;
    s.settle();
    return s;
  }

  Future<void> pickerTab(WidgetTester t, String name) async {
    final chip = find.widgetWithText(ChoiceChip, name);
    await t.ensureVisible(chip);
    await t.pumpAndSettle();
    await t.tap(chip);
    await t.pumpAndSettle();
  }

  testWidgets('the picker starts with a short mixed list', (t) async {
    phone(t);
    store.state = AppState.fresh();
    await t.pumpWidget(const App());
    await t.pumpAndSettle();
    await t.tap(find.text('Something else'));
    await t.pumpAndSettle();
    final rows = find.byWidgetPredicate((w) => w is IconButton && (w.tooltip ?? '').startsWith('Check in '));
    expect(rows.evaluate().length, inInclusiveRange(4, 8));
    await pickerTab(t, 'Work');
    expect(rows, findsWidgets);
    await pickerTab(t, 'Done');
    expect(find.text('Nothing yet today. Any start counts.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('picker stays open for several check-ins, undoes them, and picks a newly added task', (t) async {
    phone(t);
    final s = store.state = AppState.fresh()..todos.clear();
    s.todos.addAll([Todo('Own A'), Todo('Own B'), Todo('Work A', work: true)]);
    await t.pumpWidget(const App());
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Something else'));
    await t.tap(find.text('Something else'));
    await t.pumpAndSettle();
    for (final name in ['Own A', 'Own B', 'Work A']) {
      await pickerTab(t, name.split(' ').first);
      final check = find.byTooltip('Check in $name').last;
      await t.tap(check);
      await t.pumpAndSettle();
      if (name == 'Work A') {
        await t.tap(find.text('More to do'));
        await t.pumpAndSettle();
      }
      expect(find.text('What are you on now?'), findsOneWidget);
    }
    expect(s.logs.length, 3);
    expect(s.todos.last.worked, 1);
    await pickerTab(t, 'Done');
    await t.ensureVisible(find.byTooltip('Undo check-in').first);
    await t.tap(find.byTooltip('Undo check-in').first);
    await t.pumpAndSettle();
    expect((s.todos.last.worked, s.logs.length), (0, 2));
    await t.tap(find.text('Something new'));
    await t.pumpAndSettle();
    await t.tap(find.text('Work task'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'The new thing');
    await t.tap(find.text('Add'));
    await t.pumpAndSettle();
    expect(s.pick!.text, 'The new thing');
    expect(find.text('What are you on now?'), findsNothing);
    expect(find.text('Suggested for now'), findsNothing);
    expect(find.text('The new thing'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('nudges use the exact pick and are cancelled after a step or while a session runs', (t) async {
    phone(t, now: DateTime(2026, 12, 14, 8, 40));
    final s = store.state = AppState.fresh();
    s.pick = Pick('work', s.openWork.last.text);
    store.allowed = true;
    await store.changed(1);
    final id = nudgeId(dayOf(clock()), 1);
    expect(alarms[id]!['body'], contains(s.pick!.text));
    final steps = s.stepsForPick(s.pick!);
    steps.steps.add(TaskStep('Open the file'));
    steps.setDone(steps.steps.last, true);
    await store.changed(0);
    expect(alarms.containsKey(id), false);
    expect(s.nudges.containsKey(id), false);
    s.startRound('w1', 'A different plan');
    await store.changed(1);
    expect(alarms.containsKey(id), false);
    expect(alarms.containsKey(nudgeId(dayOf(clock()), 5)), true);
    expect(s.focus!.label, s.pick!.text);
    store.allowed = false;
  });

  testWidgets('empty task, repeated add, editing, stuck split and finish confirmation', (t) async {
    phone(t);
    final s = store.state = AppState.fresh(), task = Todo('A tiny task', work: true);
    s.todos.insert(0, task);
    final source = s.stepsFor('w1', dayOf(clock()), todo: task);
    await t.pumpWidget(MaterialApp(home: StaircasePage(source)));
    await t.pumpAndSettle();
    expect(find.text('What is the first tiny thing? Two minutes at most.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Open the folder');
    await t.tap(find.text('Add a step'));
    await t.pumpAndSettle();
    expect(task.steps.single.title, 'Open the folder');
    for (final hint in ['Do only two minutes of it.', 'Say out loud what is in the way.']) {
      await t.ensureVisible(find.text("I'm stuck"));
      await t.tap(find.text("I'm stuck"));
      await t.pumpAndSettle();
      expect(find.text(hint), findsOneWidget);
      await t.tap(find.text('Okay'));
      await t.pumpAndSettle();
    }
    await t.tap(find.text("I'm stuck"));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'Find the folder icon');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(task.steps.first.title, 'Find the folder icon');
    await t.ensureVisible(find.text('All steps'));
    await t.tap(find.text('All steps'));
    await t.pumpAndSettle();
    await t.tap(find.text('Edit').first);
    await t.pumpAndSettle();
    final editFields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await t.enterText(editFields.first, 'Look at the desktop');
    await t.enterText(editFields.last, 'Two minutes is enough');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect((task.steps.first.title, task.steps.first.where), ('Look at the desktop', 'Two minutes is enough'));
    final add = find.widgetWithText(TextField, 'Add a step');
    await t.ensureVisible(add);
    await t.enterText(add, 'Read the first file');
    final addButton = find.widgetWithText(TextButton, 'Add a step');
    await t.ensureVisible(addButton);
    await t.tap(addButton);
    await t.pumpAndSettle();
    expect(task.steps.last.title, 'Read the first file');
    expect(t.widget<TextField>(add).controller!.text, isEmpty);
    await t.pageBack();
    await t.pumpAndSettle();
    for (var i = 0; i < task.steps.length; i++) {
      await t.ensureVisible(find.text('Done, next step'));
      await t.tap(find.text('Done, next step'));
      await t.pumpAndSettle();
    }
    expect(find.text('All steps done. Is the task finished?'), findsOneWidget);
    expect(task.doneAt, isNull);
    await t.tap(find.text('More to do'));
    await t.pumpAndSettle();
    expect(task.finishAsked, isTrue);
    expect(task.doneAt, isNull);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Tasks row opens steps, Focus title opens picker, and Now keeps the running task', (t) async {
    phone(t);
    final s = store.state = AppState.fresh();
    s.choose('b0');
    final task = s.openWork.first;
    await t.pumpWidget(MaterialApp(home: SubPage('Tasks', () => TodoPage())));
    await t.pumpAndSettle();
    await t.tap(find.text(task.text));
    await t.pumpAndSettle();
    expect(find.byType(StaircasePage), findsOneWidget);
    await t.tap(find.byTooltip('Close steps'));
    await t.pumpAndSettle();
    s.startRound('w1', task.text);
    store.startFocus();
    await t.pumpWidget(const App());
    await t.pumpAndSettle();
    expect(find.text('Now: ${task.steps.first.title}'), findsOneWidget);
    await t.tap(find.text(task.text));
    await t.pumpAndSettle();
    expect(find.text('What are you on now?'), findsOneWidget);
    await t.tap(find.widgetWithText(ListTile, task.text).first);
    await t.pumpAndSettle();
    await t.tap(find.text('Steps'));
    await t.pumpAndSettle();
    expect(find.byType(StaircasePage), findsOneWidget);
    await t.tap(find.byTooltip('Close steps'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Done, next step'));
    await t.tap(find.text('Done, next step'));
    await t.pumpAndSettle();
    expect(find.text('Now: ${task.steps[1].title}'), findsOneWidget);
    expect(s.focus!.label, task.text);
    expect(task.doneAt, isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('SessionPage and Progress fields display changes made through the shared steps', (t) async {
    phone(t);
    final s = store.state = AppState.fresh(), day = dayOf(clock());
    final training = s.stepsFor('training', day), exercise = training.steps.first;
    await t.pumpWidget(MaterialApp(home: SessionPage(day: day, sessionKey: training.session!)));
    await t.pumpAndSettle();
    final row = find.widgetWithText(CheckboxListTile, exercise.title);
    await t.tap(row);
    await t.pumpAndSettle();
    expect(training.steps.first.done, isTrue);
    training.setDone(training.steps.first, false);
    store.changed(0);
    await t.pumpAndSettle();
    expect(t.widget<CheckboxListTile>(row).value, isFalse);
    await t.pumpWidget(const SizedBox());

    await t.pumpWidget(const MaterialApp(home: TestsPage()));
    await t.pumpAndSettle();
    final field = find.descendant(of: find.byKey(const ValueKey('test-0|Push-ups')),
      matching: find.byType(TextFormField));
    await t.ensureVisible(field);
    await t.enterText(field, '20');
    await t.pumpAndSettle();
    final tests = s.stepsFor('training', s.startDay - 7, testWeek: 0);
    expect(tests.steps.firstWhere((step) => step.title == 'Push-ups').done, isTrue);
    s.setTestResult(0, 'Push-ups', '22');
    store.changed(0);
    await t.pumpAndSettle();
    expect(t.widget<TextFormField>(field).controller!.text, '22');
    s.setTestResult(0, 'Push-ups', '');
    store.changed(0);
    await t.pumpAndSettle();
    expect(t.widget<TextFormField>(field).controller!.text, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('long staircase finishes opening within 1.2 seconds and settles after the next hop', (t) async {
    phone(t);
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: false);
    final pieces = [for (var i = 0; i < 20; i++) TaskStep('Piece $i', 'Start here', i < 12)];
    Widget scene(int current) => MaterialApp(home: Scaffold(body: StairScene(steps: pieces, current: current)));
    await t.pumpWidget(scene(12));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1200));
    await t.pump();
    expect(t.binding.transientCallbackCount, 0);
    pieces[12].done = true;
    await t.pumpWidget(scene(13));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await t.pump();
    expect(t.binding.transientCallbackCount, 0);
    await t.drag(find.byType(StairScene), const Offset(-200, 0));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  for (final (name, size, scale, dark) in [
    ('normal', const Size(411, 891), 1.0, false),
    ('small', const Size(320, 568), 1.5, false),
    ('dark', const Size(411, 891), 1.0, true),
    ('small_dark', const Size(320, 568), 1.5, true),
  ]) {
    testWidgets('picker, chosen home and plan fit: $name', (t) async {
      phone(t, size: size, scale: scale, dark: dark);
      final s = store.state = AppState.fresh();
      await t.pumpWidget(const App());
      await t.pumpAndSettle();
      expect(find.text('Suggested for now'), findsOneWidget);
      await t.ensureVisible(find.text('Something else'));
      await t.tap(find.text('Something else'));
      await t.pumpAndSettle();
      await shoot(t, '${name}_picker');
      final picked = s.openWork.first;
      await t.tap(find.widgetWithText(ListTile, picked.text).first);
      await t.pumpAndSettle();
      expect(s.pick!.text, picked.text);
      expect(find.text('Suggested for now'), findsNothing);
      await shoot(t, '${name}_home_picked');
      clock = () => DateTime(2026, 12, 14, 21, 40);
      s.complete(s.habits.firstWhere((h) => h.id == 'w1'), 'full', worked: picked, target: s.pick);
      await store.changed(0);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Menu'));
      await t.pumpAndSettle();
      await t.tap(find.text('Plan'));
      await t.pumpAndSettle();
      expect(find.text('A suggestion. Check things in whenever you do them.'), findsOneWidget);
      await shoot(t, '${name}_plan');
      await t.drag(find.byType(Scrollable).first, const Offset(0, -500));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('staircase fits, checklist works and test steps share results: $name', (t) async {
      phone(t, size: size, scale: scale, dark: dark);
      final s = store.state = AppState.fresh();
      s.choose('b0');
      await t.pumpWidget(const App());
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('task-steps')));
      await t.tap(find.byKey(const ValueKey('task-steps')));
      await t.pumpAndSettle();
      expect(find.byType(StaircasePage), findsOneWidget);
      expect(find.text(s.openWork.first.steps.first.title), findsOneWidget);
      await shoot(t, '${name}_steps');
      await t.ensureVisible(find.text('Done, next step'));
      await t.ensureVisible(find.text('Done, next step'));
      await t.pumpAndSettle();
      await t.tap(find.text('Done, next step'));
      await t.pumpAndSettle();
      expect(s.openWork.first.steps.first.done, isTrue);
      await t.ensureVisible(find.text('All steps'));
      await t.tap(find.text('All steps'));
      await t.pumpAndSettle();
      expect(find.byType(AllStepsPage), findsOneWidget);
      await shoot(t, '${name}_all_steps');
      final first = s.openWork.first.steps.first;
      await t.ensureVisible(find.byTooltip('Remove step').first);
      await t.tap(find.byTooltip('Remove step').first);
      await t.pumpAndSettle();
      expect(s.openWork.first.steps, isNot(contains(first)));
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
      expect(s.openWork.first.steps.first, first);
      expect(first.done, isTrue);
      await t.pumpWidget(const SizedBox());

      // All four test weeks open the same result map as the Progress page.
      for (final week in [0, 4, 8, 12]) {
        final source = s.stepsFor('training', s.startDay + (week - 1) * 7, testWeek: week);
        await t.pumpWidget(MaterialApp(key: ValueKey('test-steps-$week'),
          theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
          home: Scaffold(body: Builder(builder: (c) => TextButton(
            onPressed: () => showStaircase(c, source), child: const Text('Steps'))))));
        await t.tap(find.text('Steps'));
        await t.pumpAndSettle();
        if (week == 0) await shoot(t, '${name}_tests_steps');
        await t.ensureVisible(find.text('Write this week’s result'));
        await t.tap(find.text('Write this week’s result'));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).last, '72');
        await t.tap(find.text('Save'));
        await t.pumpAndSettle();
        expect(s.testResults['$week|Weight (kg)'], '72');
        expect(source.doneCount, 1);
        expect(find.text('Waist (cm)'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('screens fit: $name', (t) async {
      phone(t, size: size, scale: scale, dark: dark, now: DateTime(2026, 12, 14, dark ? 20 : 11, 30));
      store.state = grown(dark ? 5000 : 100);
      await t.pumpWidget(const App());
      await t.pump(const Duration(seconds: 2));
      final menu = t.getRect(find.byTooltip('Menu'));
      final edit = t.getRect(find.byTooltip('Edit village'));
      final age = t.getRect(find.byKey(const ValueKey('age-panel')));
      expect(menu.size, const Size(48, 48));
      expect(edit.size, const Size(48, 48));
      expect(menu.center.dy, closeTo(age.center.dy, 0.01));
      expect(edit.center.dy, closeTo(age.center.dy, 0.01));
      expect(menu.right, lessThan(age.left));
      expect(age.right, lessThan(edit.left));
      expect(edit.right, lessThanOrEqualTo(size.width));
      for (final tooltip in ['Menu', 'Edit village']) {
        final button = t.widget<IconButton>(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(IconButton)));
        expect(button.style!.shape!.resolve({}), isA<CircleBorder>());
      }
      await shoot(t, '${name}_home');
      await t.tap(find.byTooltip('Edit village'));
      await t.pumpAndSettle();
      expect(t.getRect(find.byTooltip('Done editing')), edit);
      expect(t.widget<IconButton>(find.ancestor(of: find.byTooltip('Done editing'), matching: find.byType(IconButton))).icon,
          isA<Icon>().having((i) => i.icon, 'icon', Icons.check));
      expect(find.byKey(const ValueKey('building-strip')), findsOneWidget);
      expect(find.textContaining('Go, '), findsNothing);
      await shoot(t, '${name}_edit_geometry');
      await t.tap(find.byTooltip('Done editing'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('building-strip')), findsNothing);
      await t.tap(find.byTooltip('Menu'));
      await t.pumpAndSettle();
      await shoot(t, '${name}_menu');
      for (final (id, page) in [
        ('plan', SubPage('Today', () => TodayPage())),
        ('tasks', SubPage('Tasks', () => TodoPage())),
        ('done', SubPage('Tasks', () => const TodoPage(tab: 2))),
        ('learn', SubPage('Learn', () => LearnPage())),
        ('train', SubPage('Train', () => TrainPage())),
        ('setup', const SetupPage()),
        ('tests', const TestsPage()),
        ('session', SessionPage(day: dayOf(clock()), sessionKey: 'b')),
      ]) {
        await t.pumpWidget(MaterialApp(key: ValueKey(id), home: page));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: id);
        await t.drag(find.byType(Scrollable).first, const Offset(0, -6000));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$id, scrolled');
        expect(find.textContaining('Quick Add'), findsNothing);
      }
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a session from start to finish: $name', (t) async {
      var now = DateTime(2026, 12, 14, 11, 30);
      phone(t, size: size, scale: scale, dark: dark);
      clock = () => now;
      final s = store.state = AppState.fresh();
      s.choose('b0');
      await t.pumpWidget(const App());
      await t.pump();
      final task = s.openWork.first;
      expect(find.text(task.text), findsOneWidget);
      await t.ensureVisible(find.byTooltip('Focus screen'));
      await t.tap(find.byTooltip('Focus screen'));
      await t.pumpAndSettle();
      expect(s.focus, isNull);
      await shoot(t, '${name}_ready');
      await t.ensureVisible(find.text('Start round 1'));
      await t.tap(find.text('Start round 1'));
      await t.pump();
      await t.pump();
      expect((s.focus?.label, find.text('25 min left').evaluate().length), (task.text, 1));
      events = ['${now.add(const Duration(minutes: 1)).millisecondsSinceEpoch}|off'];
      now = now.add(const Duration(minutes: 10));
      await t.pump(const Duration(seconds: 1));
      await shoot(t, '${name}_focus');
      await shoot(t, '${name}_working');
      events = [...events, '${now.add(const Duration(minutes: 16)).millisecondsSinceEpoch}|in'];
      now = now.add(const Duration(minutes: 16));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect((s.focus, s.sessions.single.away, s.sessions.single.open), (null, 25, 1));
      expect(find.text('Campfire finished'), findsOneWidget);
      expect(find.text('+1 star'), findsOneWidget);
      await shoot(t, '${name}_result');
      expect(find.text('Goat'), findsOneWidget);
      await shoot(t, '${name}_reward');
      await t.ensureVisible(find.text('Yes, finished'));
      await t.tap(find.text('Yes, finished'));
      await t.pumpAndSettle();
      expect(task.doneAt, now);
      await t.ensureVisible(find.text('Take a break, 5 min'));
      await t.tap(find.text('Take a break, 5 min'));
      await t.pumpAndSettle();
      expect(s.rest!.nextRound, 2);
      await shoot(t, '${name}_break');
      await t.ensureVisible(find.text('Start round 2'));
      await t.tap(find.text('Start round 2'));
      await t.pumpAndSettle();
      expect((s.focus!.round, s.focus!.label, s.rest), (2, s.openWork.first.text, null));
      await holdStop(t);
      await t.ensureVisible(find.text('Not yet'));
      await t.tap(find.text('Not yet'));
      await t.pumpAndSettle();
      expect(find.text('Go, 25 min'), findsOneWidget);
      await t.tap(find.byTooltip('Edit village'));
      await t.pumpAndSettle();
      await t.tap(find.text('Treasures (1 of 24)'));
      await t.pumpAndSettle();
      await shoot(t, '${name}_treasures');
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('stopping early keeps the work; leaving for another app is met kindly', (t) async {
    var now = DateTime(2026, 12, 14, 11, 30);
    phone(t);
    clock = () => now;
    final s = store.state = AppState.fresh();
    await t.pumpWidget(const App());
    await t.pump();
    await t.tap(find.text('Go, 25 min'));
    await t.pump();
    final ms = now.millisecondsSinceEpoch;
    events = ['${ms + 4 * 60000}|out', '${ms + 9 * 60000}|in'];
    now = now.add(const Duration(minutes: 10));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.textContaining('You came back'), findsOneWidget);
    await t.tap(find.text('Stop here and keep what I built'));
    await t.pumpAndSettle();
    expect((s.sessions.single.away, s.sessions.single.open), (0, 5));
    expect(find.textContaining('chest'), findsNothing);
    expect(s.found, isEmpty);
    await t.tap(find.text('Not yet'));
    await t.pumpAndSettle();
    expect((s.openWork.first.doneAt, find.text('Go, 25 min').evaluate().length), (null, 1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the widget button starts a session; a new age is celebrated once', (t) async {
    phone(t);
    final s = store.state = AppState.fresh();
    s.pick = Pick('work', s.openWork.last.text);
    go = true;
    await t.pumpWidget(const App());
    await t.pump();
    await t.pump();
    expect(s.focus, isNotNull);
    expect(s.focus!.label, s.pick!.text);
    s.focus = null;
    s.sessions.add(FocusLog(clock(), 70, 0, 'x'));
    s.built.addAll([0, 1, 2, 3]);
    store.changed();
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byType(Dialog), matching: find.text('Farming age')), findsOneWidget);
    await t.tap(find.text('Move in'));
    await t.pumpAndSettle();
    store.changed();
    await t.pumpAndSettle();
    expect(find.text('Move in'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a fire widget GO uses 10 minutes, keeps the usual length and sends start/stop data', (t) async {
    phone(t);
    var now = DateTime(2026, 12, 14, 11, 30);
    clock = () => now;
    final s = store.state = AppState.fresh()..focusMinutes = 50;
    s.pick = Pick('work', s.openWork.last.text);
    go = {'minutes': 10, 'fire': true};
    await t.pumpWidget(const App());
    await t.pump();
    await t.pump();
    await store.sendNudge();
    expect((s.focus!.minutes, s.focus!.fire, s.focusMinutes), (10, true, 50));
    expect(s.focus!.label, s.pick!.text);
    expect(nudgeCalls.last['task'], s.pick!.text);
    expect(nudgeCalls.last['focusUntil'], now.add(const Duration(minutes: 10)).millisecondsSinceEpoch);
    now = now.add(const Duration(minutes: 5));
    await t.tap(find.text('Stop here and keep what I built'));
    await t.pumpAndSettle();
    await store.sendNudge();
    expect(find.text('The builders are ready for your next choice'), findsOneWidget);
    expect((s.focus, s.focusMinutes), (null, 50));
    expect(nudgeCalls.last['focusUntil'], 0);
    expect(nudgeCalls.last['lastActive'], now.millisecondsSinceEpoch);
    final sent = nudgeCalls.length;
    store.changed(0);
    await t.pumpAndSettle();
    await store.sendNudge();
    expect(nudgeCalls.length, sent);
    await t.pumpWidget(const SizedBox());
  });

  for (final widgetGo in [false, true]) {
    testWidgets('ordinary sessions never block, silence or give treasures; widget: $widgetGo', (t) async {
      phone(t);
      var now = DateTime(2026, 12, 14, 11, 30);
      clock = () => now;
      final s = store.state = AppState.fresh()..focusMinutes = 10;
      go = widgetGo;
      await t.pumpWidget(const App());
      await t.pump();
      if (!widgetGo) await t.tap(find.text('Go, 10 min'));
      await t.pumpAndSettle();
      expect(s.focus!.guarded, false);
      final args = nativeCalls.singleWhere((c) => c.method == 'focusOn').arguments as Map;
      expect((args['shieldUntil'], args['quietUntil'], s.shieldUntil), (0, 0, 0));
      expect(alarms.keys, [1]);
      expect(alarms[1]!['body'], isNot(contains('chest')));
      expect(find.byType(TreasureImage), findsNothing);
      expect(find.bySemanticsLabel('Round 1 of 4'), findsNothing);
      now = now.add(const Duration(minutes: 10));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect((s.found.length, s.rest, s.reward!.prize, s.reward!.full), (0, null, null, false));
      expect(find.textContaining('chest'), findsNothing);
      expect(find.textContaining('Take a break'), findsNothing);
      expect(nativeCalls.where((c) => c.method == 'focusOn').every((c) {
        final a = c.arguments as Map;
        return a['shieldUntil'] == 0 && a['quietUntil'] == 0;
      }), true);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('guarded round blocks and silences; short tap explains, 3 second hold lifts both', (t) async {
    phone(t);
    final s = store.state = AppState.fresh();
    store.shield = store.quiet = true;
    await t.pumpWidget(const App());
    await t.pump();
    await startGuarded(t);
    final run = s.focus!;
    expect(run.guarded, true);
    final args = nativeCalls.singleWhere((c) => c.method == 'focusOn').arguments as Map;
    expect((args['until'], args['shieldUntil'], args['quietUntil']),
        (run.end.millisecondsSinceEpoch, run.shieldEnd.millisecondsSinceEpoch, run.shieldEnd.millisecondsSinceEpoch));
    expect(find.textContaining('Instagram and Snapchat are shut'), findsOneWidget);
    await t.ensureVisible(find.text('Hold to stop'));
    await t.tap(find.text('Hold to stop'));
    await t.pump();
    expect(s.focus, same(run));
    expect(find.textContaining('Hold for 3 seconds to stop'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Hold to stop'));
    final gesture = await t.startGesture(t.getCenter(find.text('Hold to stop')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 2900));
    expect(s.focus, same(run));
    expect(find.byWidgetPredicate((w) => w is CircularProgressIndicator && w.value != null && w.value! > 0.9 && w.value! < 1), findsOneWidget);
    await t.pump(const Duration(milliseconds: 150));
    await gesture.up();
    await t.pumpAndSettle();
    expect((s.focus, s.shieldUntil, s.rest), (null, 0, null));
    expect(nativeCalls.where((c) => c.method == 'guard').last.arguments, 0);
    expect((nativeCalls.lastWhere((c) => c.method == 'focusOn').arguments as Map)['quietUntil'], 0);
    expect(alarms, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('TalkBack can confirm stopping Focus mode', (t) async {
    phone(t);
    final s = store.state = AppState.fresh();
    await t.pumpWidget(const App());
    await t.pump();
    await startGuarded(t);
    await t.ensureVisible(find.text('Hold to stop'));
    final control = t.widget<Semantics>(find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Hold to stop'));
    expect(control.properties.onLongPress, isNotNull);
    control.properties.onLongPress!();
    await t.pumpAndSettle();
    expect(s.focus, isNotNull);
    await t.tap(find.text('Keep going'));
    await t.pumpAndSettle();
    expect(s.focus, isNotNull);
    control.properties.onLongPress!();
    await t.pumpAndSettle();
    await t.tap(find.text('Stop now'));
    await t.pumpAndSettle();
    expect((s.focus, s.shieldUntil), (null, 0));
    expect(nativeCalls.where((c) => c.method == 'guard').last.arguments, 0);
    await t.pumpWidget(const SizedBox());
  });

  for (final (blocker, quiet) in [(false, false), (true, false), (false, true), (true, true)]) {
    testWidgets('Ready explains missing access: blocker $blocker, quiet $quiet', (t) async {
      phone(t, size: const Size(320, 568), scale: 1.5);
      final s = store.state = AppState.fresh();
      store.shield = blocker;
      store.quiet = quiet;
      store.openFocus();
      await t.pumpWidget(const App());
      await t.pumpAndSettle();
      expect(find.text('Instagram, Snapchat and notifications stay out until you are done.'), findsOneWidget);
      expect(find.text('Set up'), findsNWidgets((blocker ? 0 : 1) + (quiet ? 0 : 1)));
      for (final (granted, label, method) in [
        (blocker, 'Keep Instagram and Snapchat out', 'shieldSettings'),
        (quiet, 'Quiet notifications; calls and alarms still ring', 'quietSettings'),
      ]) {
        if (granted) { expect(find.text(label), findsNothing); continue; }
        final row = find.ancestor(of: find.text(label), matching: find.byType(Row));
        final setup = find.descendant(of: row, matching: find.text('Set up'));
        await t.ensureVisible(setup);
        await t.tap(setup);
        await t.pump();
        expect(nativeCalls.any((c) => c.method == method), true);
      }
      await t.ensureVisible(find.text('Start round 1'));
      await t.tap(find.text('Start round 1'));
      await t.pumpAndSettle();
      expect(s.focus!.guarded, true);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('fire only celebrates an earned session', (t) async {
    phone(t);
    store.state = AppState.fresh();
    await t.pumpWidget(MaterialApp(home: ResultPage(FocusRun(clock(), 10, 'w1', 'x', fire: true), null, 0)));
    await t.pumpAndSettle();
    expect(find.text('That was a short one'), findsOneWidget);
    expect(find.text('Fire is out. Nobody lost an eye.'), findsNothing);
  });

  testWidgets('home: shared picker, focus rhythm, more actions and a night pick', (t) async {
    phone(t);
    final s = store.state = AppState.fresh();
    await t.pumpWidget(const App());
    await t.pump();
    final first = s.openWork.first.text;
    await t.tap(find.text('Something else'));
    await t.pumpAndSettle();
    expect(find.text('What are you on now?'), findsOneWidget);
    await t.tap(find.widgetWithText(ListTile, first).first);
    await t.pumpAndSettle();
    expect(s.pick!.text, first);
    await t.tap(find.byTooltip('Focus screen'));
    await t.pumpAndSettle();
    await t.tap(find.text('50 / 10'));
    await t.pumpAndSettle();
    expect(s.focusMinutes, 50);
    await t.tap(find.byTooltip('Close focus'));
    await t.pumpAndSettle();
    s.pick = const Pick('habit', 'training');
    await store.changed(0);
    await t.pumpAndSettle();
    await t.tap(find.text('More'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Did the tiny version'));
    await t.pumpAndSettle();
    expect((s.logs.single.habit, s.logs.single.kind), ('training', 'tiny'));
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(s.logs, isEmpty);
    clock = () => DateTime(2026, 12, 14, 23);
    store.changed();
    await t.pumpAndSettle();
    expect(find.text('The town is asleep.'), findsOneWidget);
    await t.tap(find.text('Work anyway'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ListTile, first).first);
    await t.pumpAndSettle();
    expect(find.text('The town is asleep.'), findsNothing);
    expect(s.pick!.text, first);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Ready picks open work, own tasks or the learning step and remembers one-tap rhythms', (t) async {
    phone(t);
    final s = store.state = AppState.fresh();
    await t.pumpWidget(const App());
    await t.pump();
    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
    await t.tap(find.text('Focus'));
    await t.pumpAndSettle();
    var label = s.openWork.first.text;
    for (final next in [s.openWork[1].text, s.openTodos.first.text, s.openTopics.first.name]) {
      await t.ensureVisible(find.text('Choose task'));
      await t.tap(find.text('Choose task'));
      await t.pumpAndSettle();
      await pickerTab(t, s.openWork.any((x) => x.text == next) ? 'Work' : s.openTodos.any((x) => x.text == next) ? 'Own' : 'Learn');
      final tile = find.widgetWithText(ListTile, next).last;
      await t.ensureVisible(tile);
      await t.tap(tile);
      await t.pumpAndSettle();
      expect(s.pick!.text, next);
      label = s.sessionLabel(s.pick!);
    }
    for (final minutes in [10, 50, 25]) {
      await t.ensureVisible(find.text('$minutes / ${shortBreak(minutes)}'));
      await t.tap(find.text('$minutes / ${shortBreak(minutes)}'));
      await t.pumpAndSettle();
      expect(s.focusMinutes, minutes);
    }
    await t.ensureVisible(find.text('Start round 1'));
    await t.tap(find.text('Start round 1'));
    await t.pumpAndSettle();
    expect((s.focus!.habit, s.focus!.label), ('learn', label));
    expect(alarms.keys, containsAll([1, 2]));
    expect(alarms[2]!['title'], 'Break is over');
    expect(alarms[2]!['body'], 'The chest for round 2 is waiting.');
    await holdStop(t);
    expect(alarms, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  for (final widgetGo in [false, true]) {
    testWidgets('Go during a break opens Focus without starting work, widget: $widgetGo', (t) async {
      phone(t);
      var now = DateTime(2026, 12, 14, 11, 30);
      clock = () => now;
      final s = store.state = AppState.fresh()..focusMinutes = 10;
      await t.pumpWidget(const App());
      await t.pump();
      final homeGo = t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Go, 10 min')).onPressed!;
      await startGuarded(t);
      now = now.add(const Duration(minutes: 10));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect((s.found.length, s.reward!.prize), (1, 't1_0'));
      final saved = (await SharedPreferences.getInstance()).getString('state')!;
      expect(saved, contains('t1_0'));
      await t.ensureVisible(find.text('Take a break, 3 min'));
      await t.tap(find.text('Take a break, 3 min'));
      await t.pumpAndSettle();
      expect(alarms.keys, [2]);
      expect(s.focus, isNull);
      expect(find.byTooltip('Close focus'), findsNothing);
      store.closeFocus();
      await t.pumpAndSettle();
      expect(s.rest!.nextRound, 2);
      if (widgetGo) {
        go = true;
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      } else {
        homeGo();
      }
      await t.pumpAndSettle();
      expect((s.focus, s.rest!.nextRound, s.reward, s.found.length), (null, 2, null, 1));
      expect(find.text('Start round 2'), findsOneWidget);
      expect(alarms[2]!['body'], 'The chest for round 2 is waiting.');
      await t.pumpWidget(const SizedBox());
    });
  }

  for (final atReward in [true, false]) {
    testWidgets('Done for now clears the break alarm, at reward: $atReward', (t) async {
      phone(t);
      var now = DateTime(2026, 12, 14, 11, 30);
      clock = () => now;
      final s = store.state = AppState.fresh()..focusMinutes = 10;
      await t.pumpWidget(const App());
      await t.pump();
      await startGuarded(t);
      now = now.add(const Duration(minutes: 10));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      if (!atReward) {
        await t.ensureVisible(find.text('Take a break, 3 min'));
        await t.tap(find.text('Take a break, 3 min'));
        await t.pumpAndSettle();
      }
      await t.ensureVisible(find.text('Done for now'));
      await t.tap(find.text('Done for now'));
      await t.pumpAndSettle();
      expect((s.focus, s.rest, s.reward, s.found.length), (null, null, null, 1));
      expect(alarms, isEmpty);
      expect(s.shieldUntil, 0);
      expect(nativeCalls.where((c) => c.method == 'guard').last.arguments, 0);
      expect(find.text('Go, 10 min'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('round 4 has a golden chest, a free long break and a new set at round 1', (t) async {
    phone(t);
    var now = DateTime(2026, 12, 14, 11, 30);
    clock = () => now;
    final s = store.state = AppState.fresh()..focusMinutes = 10;
    store.shield = true;
    await t.pumpWidget(const App());
    await t.pump();
    await startGuarded(t);
    for (var round = 1; round <= 4; round++) {
      final f = s.focus!;
      if (round == 4) {
        expect(find.byWidgetPredicate((w) => w is TreasureImage && w.id == 'gold'), findsOneWidget);
        expect(s.shieldUntil, f.end.millisecondsSinceEpoch);
      }
      now = f.end;
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      final minutes = round == 4 ? 20 : 3;
      await t.ensureVisible(find.text('Take a break, $minutes min'));
      await t.tap(find.text('Take a break, $minutes min'));
      await t.pumpAndSettle();
      if (round == 4) {
        expect(find.textContaining('Instagram and Snapchat are shut'), findsNothing);
        expect(alarms[2]!['body'], 'The chest for round 1 is waiting.');
      }
      final next = round % 4 + 1;
      await t.ensureVisible(find.text('Start round $next'));
      await t.tap(find.text('Start round $next'));
      await t.pumpAndSettle();
    }
    expect((s.focus!.round, s.found.length), (1, 4));
    store.shield = false;
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the chest opens once in 1.2 seconds and animations can settle', (t) async {
    phone(t);
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: false);
    var now = DateTime(2026, 12, 14, 11, 30);
    clock = () => now;
    final s = store.state = AppState.fresh()..startRound('w1', 'Work', minutes: 10, guarded: true);
    now = s.focus!.end;
    s.endFocus([]);
    await t.pumpWidget(const App());
    await t.pump();
    expect(find.byWidgetPredicate((w) => w is TreasureImage && w.id == 'chest'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is TreasureImage && w.id == 't1_0'), findsNothing);
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byWidgetPredicate((w) => w is TreasureImage && w.id == 'chest_open'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is TreasureImage && w.id == 't1_0'), findsOneWidget);
    await t.pumpAndSettle();
    expect(s.found.length, 1);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a reward survives reopening and missing treasure art never blocks the loop', (t) async {
    phone(t);
    var now = DateTime(2026, 12, 14, 11, 30);
    clock = () => now;
    final s = AppState.fresh()..startRound('w1', 'Work', minutes: 10, guarded: true);
    now = s.focus!.end;
    s.endFocus([]);
    store.state = AppState.fromJson(s.toJson());
    await t.pumpWidget(DefaultAssetBundle(bundle: MissingArt(), child: const App()));
    await t.pumpAndSettle();
    expect(find.text('Goat'), findsOneWidget);
    expect(store.state.found.length, 1);
    await t.ensureVisible(find.text('Take a break, 3 min'));
    await t.tap(find.text('Take a break, 3 min'));
    await t.pumpAndSettle();
    expect(find.text('Start round 2'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('plan: breakers, late blocks and picking a card for home', (t) async {
    phone(t, size: const Size(411, 2400));
    final s = store.state = AppState.fresh();
    await t.pumpWidget(const App());
    await t.pump();
    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
    await t.tap(find.text('Plan'));
    await t.pumpAndSettle();
    final other = s.openWork[2];
    await t.tap(find.byWidgetPredicate((w) => w is Breaker && w.label == 'What did you work on?'));
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text(other.text)));
    await t.pumpAndSettle();
    await t.tap(find.text('More to do'));
    await t.pumpAndSettle();
    expect((other.worked, s.logs.single.habit), (1, 'w1'));
    await t.tap(find.byWidgetPredicate((w) => w is Breaker && w.on));
    await t.pumpAndSettle();
    expect((other.worked, s.logs.length), (0, 0));
    await t.tap(find.text(s.topics.first.step));
    await t.pumpAndSettle();
    expect(find.text(s.topics.first.step), findsOneWidget);
    expect(find.text('Go, 25 min'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('spoken to-dos are saved before they leave the inbox', (t) async {
    phone(t);
    store.state = AppState.fresh();
    inbox = ['Buy milk', 'Call the bank'];
    await store.takeInbox();
    await store.takeInbox();
    expect(inbox, isEmpty);
    expect(store.state.todos.take(2).map((x) => x.text), ['Call the bank', 'Buy milk']);
  });

  testWidgets('select from the strip, glide and move by tapping land; snapshot excludes the grid', (t) async {
    phone(t, size: const Size(320, 568), scale: 1.5);
    final s = store.state = grown(100000);
    await t.pumpWidget(const App());
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Edit village'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('building-0')));
    await t.pumpAndSettle();
    final view = t.widget<WorldView>(find.byType(WorldView));
    expect(view.selected, 0);
    final ground = land(s.units, s.places);
    final target = freeSpot(0, ground, {for (final e in s.places.entries) e.key: e.value, 99: s.places[0]!})!;
    final cameraFinder = find.byKey(const ValueKey('island-camera'));
    final camera = t.widget<InteractiveViewer>(cameraFinder);
    Offset screenPoint() => t.getTopLeft(cameraFinder) + MatrixUtils.transformPoint(camera.transformationController!.value, cellCenter(target));
    final shift = const Offset(160, 240) - screenPoint(), transform = camera.transformationController!.value.clone();
    transform.setTranslationRaw(transform.entry(0, 3) + shift.dx, transform.entry(1, 3) + shift.dy, 0);
    camera.transformationController!.value = transform;
    await t.pumpAndSettle();
    final point = screenPoint();
    expect(t.getRect(cameraFinder).contains(point), true);
    await t.tapAt(point);
    await t.pumpAndSettle();
    expect(s.places[0], target);
    expect(find.descendant(of: find.byKey(view.snapshotKey!), matching: find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter.runtimeType.toString() == '_BuildPainter')), findsNothing);
    await t.tap(find.byTooltip('Done editing'));
    await t.pumpAndSettle();
    expect(t.widget<WorldView>(find.byType(WorldView)).buildMode, false);
    expect(find.text('Go, 25 min'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('tap the goat to hear it, then select and move it from the treasure strip', (t) async {
    phone(t);
    final s = store.state = AppState.fresh();
    s.found.add(FoundTreasure('t1_0', clock(), (-1, -1)));
    s.settle();
    await t.pumpWidget(const App());
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Close choices'));
    await t.pumpAndSettle();
    final cameraFinder = find.byKey(const ValueKey('island-camera'));
    Future<Offset> pointAt(Offset point) async {
      final camera = t.widget<InteractiveViewer>(cameraFinder), transform = t.widget<InteractiveViewer>(cameraFinder).transformationController!;
      final screen = t.getTopLeft(cameraFinder) + MatrixUtils.transformPoint(camera.transformationController!.value, point);
      final shift = const Offset(200, 250) - screen, moved = transform.value.clone();
      moved.setTranslationRaw(moved.entry(0, 3) + shift.dx, moved.entry(1, 3) + shift.dy, 0);
      transform.value = moved;
      await t.pumpAndSettle();
      return t.getTopLeft(cameraFinder) + MatrixUtils.transformPoint(transform.value, point);
    }
    await t.tapAt(await pointAt(cellCenter(s.found.single.place) - const Offset(0, 40)));
    await t.pumpAndSettle();
    expect(find.text('Goat. I got more done than you today. Kidding.'), findsOneWidget);
    await t.tap(find.byTooltip('Edit village'));
    await t.pumpAndSettle();
    await t.tap(find.text('Treasures (1 of 24)'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('treasure-0')));
    await t.pumpAndSettle();
    expect(t.widget<WorldView>(find.byType(WorldView)).selected, 28);
    final free = treasureLand(land(s.units, s.places), s.places)..remove(s.found.single.place);
    final target = treasureSpot(free, {})!;
    await t.tapAt(await pointAt(cellCenter(target)));
    await t.pumpAndSettle();
    expect(s.found.single.place, target);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('missing art does not block work, build or results', (t) async {
    phone(t);
    store.state = grown(100);
    await t.pumpWidget(DefaultAssetBundle(bundle: MissingArt(), child: const App()));
    await t.pumpAndSettle();
    expect(find.text('Go, 25 min'), findsOneWidget);
    await t.tap(find.byTooltip('Edit village'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('building-strip')), findsOneWidget);
    await t.tap(find.byTooltip('Done editing'));
    await t.pumpAndSettle();
    await t.pumpWidget(DefaultAssetBundle(bundle: MissingArt(), child: MaterialApp(home: ResultPage(
        FocusRun(clock(), 25, 'w1', 'x'), FocusLog(clock(), 10, 0, 'x'), 0))));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.textContaining('Quick Add'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  for (final (prefix, size, scale, dark) in [
    ('normal', const Size(411, 891), 1.0, false),
    ('small', const Size(320, 568), 1.5, false),
    ('small_dark', const Size(320, 568), 1.5, true),
  ]) {
    testWidgets('construction choices, character, tools and trouble fit: $prefix', (t) async {
      var now = DateTime(2026, 12, 14, 11, 30);
      phone(t, size: size, scale: scale, dark: dark);
      clock = () => now;
      Future<void> home(AppState s) async {
        await t.pumpWidget(const SizedBox());
        SharedPreferences.setMockInitialValues({});
        store.focusScreen = false;
        store.state = s;
        await t.pumpWidget(const App());
        await t.pumpAndSettle();
      }
      var s = AppState.fresh();
      await home(s);
      expect(find.text('Hurray! What shall we build?'), findsOneWidget);
      expect(find.text('Go, 25 min'), findsOneWidget);
      final original = s.choices.map((c) => c.id).toList();
      final choiceViewport = t.getRect(find.byKey(const ValueKey('construction-choices')));
      expect(choiceViewport.bottom, lessThan(t.getRect(find.text('Go, 25 min')).top));
      await shoot(t, '${prefix}_choices');
      await t.tap(find.byTooltip('Close choices'));
      await t.pumpAndSettle();
      expect(find.text('Hurray! What shall we build?'), findsNothing);
      await t.tap(find.text('Choose'));
      await t.pumpAndSettle();
      expect(s.choices.map((c) => c.id), original);
      final first = s.choices.firstWhere((c) => c.building != null);
      await t.ensureVisible(find.byKey(ValueKey('choice-${first.id}')));
      await t.tap(find.byKey(ValueKey('choice-${first.id}')));
      await t.pumpAndSettle();
      expect(s.site?.id, first.id);
      expect(find.text('Hurray! What shall we build?'), findsNothing);

      s = AppState.fresh()..built.add(0)..stars = 0;
      await home(s);
      expect(find.text('One more round and we can start.'), findsOneWidget);
      expect(s.choices.every((c) => c.price > s.stars), true);
      await shoot(t, '${prefix}_no_stars');

      s = AppState.fresh()..built.addAll([0, 1, 2, 3])..seenAge = 1;
      await home(s);
      expect(find.text('What kind of town is this?'), findsOneWidget);
      await shoot(t, '${prefix}_character');
      await t.ensureVisible(find.byKey(const ValueKey('character-Garden')));
      await t.tap(find.byKey(const ValueKey('character-Garden')));
      await t.pumpAndSettle();
      expect(s.character, 'Garden');
      expect(find.text('Hurray! What shall we build?'), findsOneWidget);

      s = grown(1500)..stars = 20;
      s.site = BuildSite('b13', 1200, 1200);
      await home(s);
      await t.tap(find.byKey(const ValueKey('age-panel')));
      await t.pumpAndSettle();
      expect(find.text('Golden hammer, saves 12 min, 2 stars'), findsOneWidget);
      expect(find.text('Crane, saves 36 min, 4 stars'), findsOneWidget);
      await shoot(t, '${prefix}_tools');
      await t.ensureVisible(find.byKey(const ValueKey('tool-0')));
      await t.tap(find.byKey(const ValueKey('tool-0')));
      await t.pumpAndSettle();
      expect(s.site!.left, 1080);
      s.site!.left = 59;
      store.changed(0);
      await t.pumpAndSettle();
      expect(find.text('Nearly done anyway'), findsWidgets);
      expect(t.widget<ListTile>(find.byKey(const ValueKey('tool-0'))).enabled, false);
      await t.pumpWidget(const SizedBox());

      for (var kind = 0; kind < 4; kind++) {
        s = AppState.fresh()..site = BuildSite('b0', 10000, 10000)..troubleDay = 20800 + kind..focusMinutes = 10;
        await home(s);
        expect(t.widget<WorldView>(find.byType(WorldView)).trouble, kind);
        expect(find.text(troubleLines[kind]), findsOneWidget);
        await shoot(t, kind == 0 ? '${prefix}_trouble' : '${prefix}_trouble_${troubleNames[kind]}');
        await t.ensureVisible(find.text('Go, 10 min'));
        await t.tap(find.text('Go, 10 min'));
        await t.pumpAndSettle();
        expect(find.byType(StarCount), findsNothing, reason: 'Stars stay off the work screen');
        now = s.focus!.end;
        await t.pump(const Duration(seconds: 1));
        await t.pumpAndSettle();
        expect(s.trouble, isNull);
        expect(find.text('All clear. Everyone saw what you did.'), findsOneWidget);
        await shoot(t, '${prefix}_clear_${troubleNames[kind]}');
        await t.ensureVisible(find.text('Not yet'));
        await t.tap(find.text('Not yet'));
        await t.pumpAndSettle();
        expect(t.widget<WorldView>(find.byType(WorldView)).trouble, isNull);
      }
      await home(grown(5000));
      await t.tap(find.byTooltip('Edit village'));
      await t.pumpAndSettle();
      for (final tooltip in ['Menu', 'Done editing']) {
        final rect = t.getRect(find.byTooltip(tooltip));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));
        expect(rect.top, greaterThanOrEqualTo(0));
        final button = t.widget<IconButton>(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(IconButton)));
        expect(button.style!.shape!.resolve({}), isA<CircleBorder>());
      }
      await shoot(t, '${prefix}_edit');
      await t.pumpWidget(const SizedBox());
    });
  }
}
