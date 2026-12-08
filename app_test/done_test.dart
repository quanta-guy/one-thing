import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/civ.dart';
import 'package:habit_tracker/home.dart';
import 'package:habit_tracker/logic.dart';
import 'package:habit_tracker/main.dart';
import 'package:habit_tracker/pages.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    clock = () => DateTime(2026, 12, 15, 4, 5);
    store.state = AppState.fresh()..todos.clear()..topics.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('inbox'), (_) async => null);
  });
  tearDown(() => clock = DateTime.now);
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Done groups tasks, topics and focus-only days at 4 am, newest first', () {
    final s = store.state;
    final work = Todo('Work', work: true, doneAt: DateTime(2026, 12, 15, 4));
    final own = Todo('Own', doneAt: DateTime(2026, 12, 15, 3, 59));
    final topic = Topic('Topic', 'step', '', DateTime(2026, 12, 14, 23));
    s.todos.addAll([own, work, Todo('Still open')]);
    s.topics.add(topic);
    s.sessions.addAll([
      FocusLog(DateTime(2026, 12, 15, 3), 25, 5, 'late'),
      FocusLog(DateTime(2026, 12, 14, 12), 40, 5, 'earlier'),
      FocusLog(DateTime(2026, 12, 13, 12), 10, 0, 'focus only'),
    ]);
    final days = s.doneDays, today = dayOf(clock());
    expect(days.map((d) => d.day), [today, today - 1, today - 2]);
    expect(days.map((d) => d.minutes), [0, 75, 10]);
    expect(days[0].items.map((e) => e.$2), [work]);
    expect(days[1].items.map((e) => e.$2), [own, topic]);
    expect(days[2].items, isEmpty);
  });

  Future<void> showDone(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(home: SubPage('Tasks', () => const TodoPage(tab: 2))));
    await t.pumpAndSettle();
  }

  testWidgets('Done has a friendly empty state and no add buttons', (t) async {
    await showDone(t);
    expect(find.text('0 finished in all'), findsOneWidget);
    expect(find.text('Nothing here yet. The first one is the best one.'), findsOneWidget);
    expect(find.text('Say it'), findsNothing);
    expect(find.text('Type it'), findsNothing);
  });

  testWidgets('Done reopens Work, Own and Learn, and shows focus-only days', (t) async {
    t.view.physicalSize = const Size(411, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = store.state;
    final work = Todo('Finished work', work: true, doneAt: clock());
    final own = Todo('Finished own', doneAt: clock().subtract(const Duration(seconds: 1)));
    final topic = Topic('Finished topic', 'step', '', clock().subtract(const Duration(seconds: 2)));
    s.todos.addAll([work, own]);
    s.topics.add(topic);
    s.sessions.add(FocusLog(DateTime(2026, 12, 14, 12), 25, 5, 'focus only'));
    await showDone(t);
    expect(find.text('3 finished in all'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('0 done, 30 min of focus'), findsOneWidget);
    for (final label in ['Finished work', 'Finished own', 'Finished topic']) {
      final row = find.ancestor(of: find.text(label), matching: find.byType(CheckboxListTile));
      await t.tap(row);
      await t.pumpAndSettle();
      expect(find.text(label), findsNothing);
    }
    expect((work.doneAt, own.doneAt, topic.doneAt), (null, null, null));
    expect(s.openWork, [work]);
    expect(s.openTodos, [own]);
    expect(s.openTopics, [topic]);
    expect(find.text('0 finished in all'), findsOneWidget);
    expect(find.text('0 done, 30 min of focus'), findsOneWidget);
  });

  testWidgets('Done fits small phones with large text and builds thousands lazily', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(() { t.view.reset(); t.platformDispatcher.clearAllTestValues(); });
    store.state.todos.addAll([for (var i = 0; i < 3000; i++)
      Todo('Finished task $i', work: i.isEven, doneAt: clock().subtract(Duration(minutes: i)))]);
    await showDone(t);
    expect(find.text('3000 finished in all'), findsOneWidget);
    expect(find.text('Finished task 0'), findsOneWidget);
    expect(find.text('Finished task 2999'), findsNothing);
    expect(find.byType(CheckboxListTile).evaluate().length, lessThan(30));
    await t.drag(find.byType(ListView), const Offset(0, -600));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('menu includes Focus first and Done opens Tasks on Done', (t) async {
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => Scaffold(
        body: TextButton(onPressed: () => showMenuSheet(c), child: const Text('Menu'))))));
    await t.tap(find.text('Menu'));
    await t.pumpAndSettle();
    for (final name in ['Focus', 'Plan', 'Tasks', 'Done', 'Learn', 'Train', 'Say a task', 'Widgets', 'Setup']) {
      expect(find.text(name), findsOneWidget);
    }
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(find.text('Tasks'), findsOneWidget);
    expect(find.text('0 finished in all'), findsOneWidget);
  });
}
