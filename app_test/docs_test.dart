import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habit_tracker/civ.dart';
import 'package:habit_tracker/focus.dart';
import 'package:habit_tracker/logic.dart';
import 'package:habit_tracker/main.dart';
import 'package:habit_tracker/staircase.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Draws the README pictures from example data: DOCS=1 flutter test --update-goldens test/docs_test.dart
void main() {
  final on = Platform.environment['DOCS'] == '1';

  testWidgets('README pictures', (t) async {
    final fonts = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    await t.runAsync(() async {
      // FlutterTest is the placeholder font that unstyled text falls back to in tests
      for (final (family, file) in [
        ('Roboto', 'Roboto-Regular.ttf'),
        ('FlutterTest', 'Roboto-Regular.ttf'),
        ('sans-serif-condensed', 'RobotoCondensed-Bold.ttf'),
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
      ]) {
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File('$fonts/$file').readAsBytesSync())))).load();
      }
    });
    WidgetsApp.debugAllowBannerOverride = false;
    addTearDown(() => WidgetsApp.debugAllowBannerOverride = true);
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(822, 1782);
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    var now = DateTime(2026, 12, 14, 11, 30);
    clock = () => now;
    addTearDown(() => clock = DateTime.now);
    SharedPreferences.setMockInitialValues({});
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('inbox'), (c) async => c.method == 'shield' ? true : null);

    AppState town(int units) {
      final w = World(units), s = AppState.fresh();
      s.sessions.add(FocusLog(DateTime(2026, 12, 13), units ~/ 2, 0, 'x'));
      s.built.addAll(w.built);
      s.site = BuildSite('b${w.siteBuilding}', buildingTime(w.siteBuilding!), buildingTime(w.siteBuilding!) * (1 - w.progress));
      s.seenAge = s.characterAge = w.age;
      s.settle();
      return s;
    }

    Future<void> shoot(String name) async {
      // Sprites decode outside the test's fake clock, so give them real time
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() async {
          for (final e in find.byType(Image).evaluate()) {
            await precacheImage((e.widget as Image).image, e, onError: (_, _) {});
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        });
        await t.pump(const Duration(milliseconds: 20));
      }
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('docs/$name.png'));
    }

    Future<void> app(AppState s) async {
      await t.pumpWidget(const SizedBox());
      SharedPreferences.setMockInitialValues({});
      store.focusScreen = false;
      store.state = s;
      await t.pumpWidget(const App());
      await t.pumpAndSettle();
    }

    await app(town(120));
    await shoot('home');
    await t.tap(find.text('Something else'));
    await t.pumpAndSettle();
    await shoot('picker');

    final s = town(120);
    for (final step in s.openWork.first.steps.take(2)) {
      step.done = true;
    }
    await app(s);
    await t.tap(find.text(s.openWork.first.text));
    await t.pumpAndSettle();
    expect(find.byType(StaircasePage), findsOneWidget);
    await shoot('steps');

    now = DateTime(2026, 12, 14, 16, 30);
    await app(town(2300));
    await shoot('city');
    now = DateTime(2026, 12, 14, 11, 30);

    final choosing = town(700)..site = null;
    choosing.stars = 7;
    await app(choosing);
    await shoot('choices');

    await app(town(700));
    await t.tap(find.byTooltip('Focus screen'));
    await t.pumpAndSettle();
    expect(find.byType(FocusPage), findsOneWidget);
    await shoot('focus');
    await t.ensureVisible(find.text('Start round 1'));
    await t.tap(find.text('Start round 1'));
    await t.pumpAndSettle();
    now = now.add(const Duration(minutes: 26));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    await shoot('reward');
    await t.pumpWidget(const SizedBox());
  }, skip: !on);
}
