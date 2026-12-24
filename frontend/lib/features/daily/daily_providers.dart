/// State for the daily view.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/planning_api.dart';
import '../../core/planning_models.dart';

/// What time it is, for the daily view. A test sets another clock.
final dailyClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Loads the day view for a `YYYY-MM-DD` key.
// Not kept when the day view is closed: a visit reads the day again.
final dayViewProvider =
    FutureProvider.autoDispose.family<DayView, String>((ref, date) {
  return ref.watch(planningApiProvider).day(date);
});
