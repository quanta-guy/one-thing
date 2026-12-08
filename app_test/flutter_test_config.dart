import 'dart:async';

import 'package:habit_tracker/logic.dart';

/// The tests tell one story that starts on Monday 14 December 2026, whatever the seed files say.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  planStart = DateTime(2026, 12, 14);
  await testMain();
}
