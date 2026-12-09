import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:calorie_tracker/models/meal.dart';
import 'package:calorie_tracker/services/storage_service.dart';
import 'package:calorie_tracker/services/streak_service.dart';

Meal _meal(double calories, {String name = 'Meal'}) => Meal(
      id: 'm_${calories.toInt()}_$name',
      name: name,
      group: 'Lunch',
      calories: calories,
      protein: 30,
      carbs: 40,
      fat: 15,
      fiber: 5,
      sodium: 300,
    );

DailySummary _summary(
  String date,
  double calories, {
  int goal = 2000,
  int mealCount = 3,
}) =>
    DailySummary(
      date: date,
      calories: calories,
      protein: 120,
      carbs: 200,
      fat: 65,
      fiber: 25,
      sodium: 1800,
      mealCount: mealCount,
      goal: goal,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('FitLyfe Streak & Streak Recovery Regression Suite', () {
    test('1. Maintaining a 4-day streak across consecutive calendar days',
        () async {
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 1950),
        _summary('2026-05-03', 2050),
      ];
      final todayLogs = [
        LoggedMeal(
          meal: _meal(1980),
          loggedAt: DateTime(2026, 5, 4, 18, 30),
        ),
      ];

      final state = await StreakService.evaluateFullState(
        todayLogs: todayLogs,
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 19, 0),
      );

      expect(state.currentStreak, 4);
      expect(state.todayMet, isTrue);
      expect(state.lastSuccessfulDate, '2026-05-04');
      expect(state.canRecover, isFalse);
      expect(state.level, 2); // Habit Builder (4+ days)
      expect(state.toRankMap()['streak'], 4);
    });

    test('2 & 3. Missing one day breaks streak at midnight & starts 24h window then',
        () async {
      // Build 4-day streak: May 1..May 4
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
        _summary('2026-05-04', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 22, 0),
      );

      // User misses May 5. Streak breaks at May 6 00:00:00, expires May 7 00:00:00.
      final stateAtBreak = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 0, 1),
      );

      expect(stateAtBreak.currentStreak, 0);
      expect(stateAtBreak.canRecover, isTrue);
      expect(stateAtBreak.brokenStreak, 4);
      expect(stateAtBreak.missedDate, '2026-05-05');
      expect(
        stateAtBreak.recoveryExpiresAtMs,
        DateTime(2026, 5, 7, 0, 0).millisecondsSinceEpoch,
      );
      expect(stateAtBreak.hoursLeft, 23);
      expect(stateAtBreak.minutesLeft, 59);
    });

    test('4. Opening app several hours after streak breaks shows true remaining time',
        () async {
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
        _summary('2026-05-04', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 21, 0),
      );

      // User doesn't open app until May 6 at 10:30 AM (10h 30m after break)
      final state = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 10, 30),
      );

      expect(state.canRecover, isTrue);
      expect(state.brokenStreak, 4);
      expect(state.missedDate, '2026-05-05');
      // 13h 30m remaining until May 7 00:00 (NOT 24h!)
      expect(state.hoursLeft, 13);
      expect(state.minutesLeft, 30);
    });

    test('5. Opening app several days after streak breaks expires recovery',
        () async {
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
        _summary('2026-05-04', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 21, 0),
      );

      // User returns 4 days later on May 8
      final state = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 8, 9, 0),
      );

      expect(state.currentStreak, 0);
      expect(state.canRecover, isFalse);
      expect(state.brokenStreak, 0);
      expect(state.missedDate, isNull);
    });

    test('6. Recovering a 4-day streak restores 4 days (both full & incomplete history)',
        () async {
      // Case A: Full history present
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
        _summary('2026-05-04', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 22, 0),
      );

      // Miss May 5 -> open on May 6 at 14:00
      final brokenState = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 14, 0),
      );
      expect(brokenState.canRecover, isTrue);
      expect(brokenState.brokenStreak, 4);

      // Watch rewarded ad and recover at May 6 14:05
      final recovered =
          await StreakService.recoverStreak(now: DateTime(2026, 5, 6, 14, 5));
      expect(recovered, isTrue);

      // Immediately after recovery (before May 6 goal is met): streak is 4!
      final restoredState = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 14, 6),
      );
      expect(restoredState.currentStreak, 4);
      expect(restoredState.repairedDates, contains('2026-05-05'));
      expect(restoredState.canRecover, isFalse);

      // Even if older history is incomplete/missing, restored 4-day streak is preserved!
      final restoredIncompleteHistory = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: const [],
        now: DateTime(2026, 5, 6, 14, 10),
      );
      expect(restoredIncompleteHistory.currentStreak, 4);

      // Completing May 6's calorie goal advances streak to 5!
      final may6Logs = [
        LoggedMeal(meal: _meal(2000), loggedAt: DateTime(2026, 5, 6, 19, 0)),
      ];
      final advancedState = await StreakService.evaluateFullState(
        todayLogs: may6Logs,
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 19, 5),
      );
      expect(advancedState.currentStreak, 5);
    });

    test('7. Rejecting recovery after expiration (delayed ad callback protection)',
        () async {
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
        _summary('2026-05-04', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 21, 0),
      );

      // Open on May 6 at 23:59 (1 minute left)
      final stateBeforeExpiry = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 23, 59),
      );
      expect(stateBeforeExpiry.canRecover, isTrue);

      // Ad finishes AFTER midnight (May 7 00:01) — must be REJECTED inside recoverStreak()
      final recovered =
          await StreakService.recoverStreak(now: DateTime(2026, 5, 7, 0, 1));
      expect(recovered, isFalse);

      final postState = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 7, 0, 2),
      );
      expect(postState.currentStreak, 0);
      expect(postState.canRecover, isFalse);
      expect(postState.repairedDates, isNot(contains('2026-05-05')));
    });

    test('8. Rejecting duplicate recovery attempts', () async {
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 3, 21, 0),
      );
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 5, 10, 0),
      );

      final first =
          await StreakService.recoverStreak(now: DateTime(2026, 5, 5, 10, 1));
      final second =
          await StreakService.recoverStreak(now: DateTime(2026, 5, 5, 10, 2));

      expect(first, isTrue);
      expect(second, isFalse);
      final repaired = await StreakService.getRepairedDates();
      expect(repaired.where((d) => d == '2026-05-04').length, 1);
    });

    test('9. Starting a new streak after an expired recovery allows future recovery',
        () async {
      // Streak 1: May 1..May 3
      final history1 = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history1,
        now: DateTime(2026, 5, 3, 21, 0),
      );

      // Miss May 4, let recovery expire on May 6
      final expired = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history1,
        now: DateTime(2026, 5, 6, 10, 0),
      );
      expect(expired.canRecover, isFalse);

      // Start a brand-new 2-day streak: May 7 & May 8
      final history2 = [
        ...history1,
        _summary('2026-05-07', 2000),
        _summary('2026-05-08', 2000),
      ];
      final newStreak = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history2,
        now: DateTime(2026, 5, 8, 20, 0),
      );
      expect(newStreak.currentStreak, 2);

      // Miss May 9 -> open on May 10 at 12:00 -> MUST get a fresh recovery opportunity!
      final secondBreak = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history2,
        now: DateTime(2026, 5, 10, 12, 0),
      );
      expect(secondBreak.canRecover, isTrue);
      expect(secondBreak.brokenStreak, 2);
      expect(secondBreak.missedDate, '2026-05-09');
      expect(secondBreak.hoursLeft, 12);
    });

    test('10. Multiple consecutive missed days cannot be recovered', () async {
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 3, 22, 0),
      );

      // Missed May 4 AND May 5; user opens on May 6
      final state = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 8, 0),
      );
      expect(state.currentStreak, 0);
      expect(state.canRecover, isFalse);
      expect(
        await StreakService.recoverStreak(now: DateTime(2026, 5, 6, 8, 5)),
        isFalse,
      );
    });

    test('11. Deleting all meals from a day removes stale DailySummary without affecting other days',
        () async {
      await StorageService.saveGoal(2000);
      await StorageService.upsertDailySummary(_summary('2026-05-03', 2000));

      final day4Now = DateTime(2026, 5, 4, 15, 0);
      final day4Log = LoggedMeal(meal: _meal(2000), loggedAt: day4Now);
      await StorageService.saveLogs([day4Log], now: day4Now);

      var history = await StorageService.getDailyHistory();
      expect(history.any((s) => s.date == '2026-05-04'), isTrue);
      expect(history.any((s) => s.date == '2026-05-03'), isTrue);

      // Delete all meals for May 4
      await StorageService.saveLogs(
        const [],
        now: day4Now,
        affectedDates: {'2026-05-04'},
      );

      history = await StorageService.getDailyHistory();
      expect(history.any((s) => s.date == '2026-05-04'), isFalse);
      expect(history.any((s) => s.date == '2026-05-03'), isTrue);

      // Streak drops cleanly from 2 to 1 (May 3 still counts, May 4 no longer does)
      final state = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: day4Now,
      );
      expect(state.currentStreak, 1);
      expect(state.todayMet, isFalse);
    });

    test('12. Changing calorie goal updates today only and preserves historical eligibility',
        () async {
      await StorageService.saveGoal(2000);
      await StorageService.saveDailyHistory([
        _summary('2026-05-02', 2000, goal: 2000),
        _summary('2026-05-03', 1950, goal: 2000),
      ]);

      final may4Now = DateTime(2026, 5, 4, 14, 0);
      final may4Logs = [
        LoggedMeal(meal: _meal(2500), loggedAt: may4Now),
      ];
      await StorageService.saveLogs(may4Logs, now: may4Now);

      // Change goal to 2500 kcal on May 4
      await StorageService.updateGoalForToday(2500, now: may4Now);

      final history = await StorageService.getDailyHistory();
      final may2 = history.firstWhere((s) => s.date == '2026-05-02');
      final may3 = history.firstWhere((s) => s.date == '2026-05-03');
      final may4 = history.firstWhere((s) => s.date == '2026-05-04');

      expect(may2.goal, 2000);
      expect(may3.goal, 2000);
      expect(may4.goal, 2500);

      // All 3 days remain eligible: May 2 & 3 against 2000, May 4 against 2500!
      final state = await StreakService.evaluateFullState(
        todayLogs: may4Logs,
        targetCalories: 2500,
        history: history,
        now: may4Now,
      );
      expect(state.currentStreak, 3);
      expect(state.todayMet, isTrue);
    });

    test('13. Logging meals across midnight separates them into distinct daily summaries',
        () async {
      await StorageService.saveGoal(2000);
      final lateNight = DateTime(2026, 5, 4, 23, 50);
      final afterMidnight = DateTime(2026, 5, 5, 0, 10);

      final logs = [
        LoggedMeal(meal: _meal(1950, name: 'Dinner'), loggedAt: lateNight),
        LoggedMeal(meal: _meal(400, name: 'Midnight Snack'), loggedAt: afterMidnight),
      ];

      await StorageService.saveLogs(logs, now: afterMidnight);

      final history = await StorageService.getDailyHistory();
      final may4 = history.firstWhere((s) => s.date == '2026-05-04');
      final may5 = history.firstWhere((s) => s.date == '2026-05-05');

      expect(may4.calories, 1950);
      expect(may4.mealCount, 1);
      expect(may5.calories, 400);
      expect(may5.mealCount, 1);

      // May 4 met goal (1950 in 1900..2100), May 5 has 400 (not yet met) -> streak is 1
      final state = await StreakService.evaluateFullState(
        todayLogs: logs,
        targetCalories: 2000,
        history: history,
        now: afterMidnight,
      );
      expect(state.currentStreak, 1);
      expect(state.todayCalories, 400);
      expect(state.todayMet, isFalse);
    });

    test('14. Restarting the app while recovery is active preserves exact countdown',
        () async {
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
        _summary('2026-05-04', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 20, 0),
      );

      // Session 1: User opens on May 6 at 09:00 -> 15h 0m left
      final s1 = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 9, 0),
      );
      expect(s1.canRecover, isTrue);
      expect(s1.hoursLeft, 15);
      expect(s1.minutesLeft, 0);

      // Session 2 (app restarted 4h 15m later at 13:15) -> 10h 45m left, same expiry
      final s2 = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 13, 15),
      );
      expect(s2.canRecover, isTrue);
      expect(s2.brokenStreak, 4);
      expect(s2.missedDate, '2026-05-05');
      expect(s2.recoveryExpiresAtMs, s1.recoveryExpiresAtMs);
      expect(s2.hoursLeft, 10);
      expect(s2.minutesLeft, 45);
    });

    test('15. Calendar-date boundaries (year rollover, leap day, DST-safe math, identical meals on different days)',
        () async {
      // Calendar math across year rollover & leap year
      expect(
        StreakService.toDateKey(
            StreakService.addCalendarDays(DateTime(2025, 12, 31), 1)),
        '2026-01-01',
      );
      expect(
        StreakService.toDateKey(
            StreakService.addCalendarDays(DateTime(2024, 2, 28), 1)),
        '2024-02-29',
      );
      expect(
        StreakService.calendarDaysBetween(
            DateTime(2025, 12, 30), DateTime(2026, 1, 2)),
        3,
      );

      // Identical meals eaten on consecutive days across year boundary must NOT be deduplicated away!
      await StorageService.saveDailyHistory([
        _summary('2025-12-30', 2000, mealCount: 3),
        _summary('2025-12-31', 2000, mealCount: 3),
        _summary('2026-01-01', 2000, mealCount: 3),
      ]);
      final loaded = await StorageService.getDailyHistory();
      expect(loaded.length, 3);

      final state = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: loaded,
        now: DateTime(2026, 1, 1, 20, 0),
      );
      expect(state.currentStreak, 3);
      expect(state.lastSuccessfulDate, '2026-01-01');
    });

    test('16. Legacy v1 SharedPreferences data migrates safely & idempotently',
        () async {
      final legacyBrokenAt = DateTime(2026, 5, 6, 8, 0).millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        'streak_last_active': 0,
        'streak_broken_count': 4,
        'streak_broken_at_timestamp': legacyBrokenAt,
        'streak_repair_used': false,
        'streak_repaired_dates': <String>[],
      });

      final state = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: const [],
        now: DateTime(2026, 5, 6, 12, 0),
      );

      expect(state.canRecover, isTrue);
      expect(state.brokenStreak, 4);
      expect(state.missedDate, '2026-05-05');
      expect(state.hoursLeft, 12);

      // Running evaluation/migration a second & third time is idempotent
      final state2 = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: const [],
        now: DateTime(2026, 5, 6, 12, 0),
      );
      expect(state2.canRecover, isTrue);
      expect(state2.brokenStreak, 4);
      expect(state2.missedDate, '2026-05-05');
      expect(state2.recoveryExpiresAtMs, state.recoveryExpiresAtMs);
    });

    test('17. Legacy v1 user who already recovered before upgrade keeps full streak',
        () async {
      SharedPreferences.setMockInitialValues({
        'streak_last_active': 4,
        'streak_broken_count': 0,
        'streak_repair_used': true,
        'streak_repaired_dates': <String>['2026-05-05'],
      });

      // Even with incomplete history, v1->v2 migration preserves the 4-day restored streak
      final state = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: const [],
        now: DateTime(2026, 5, 6, 11, 0),
      );
      expect(state.currentStreak, 4);
      expect(state.canRecover, isFalse);
      expect(state.toRankMap()['streak'], 4);
    });

    test('18. Meeting today\'s goal while yesterday\'s 24h recovery is active preserves recovery until used or expired',
        () async {
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
        _summary('2026-05-04', 2000),
      ];
      await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 21, 0),
      );

      // Miss May 5; open on May 6 morning -> 4-day recovery available
      final morning = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 9, 0),
      );
      expect(morning.canRecover, isTrue);
      expect(morning.brokenStreak, 4);

      // User logs meals and hits May 6 goal at 18:00 BEFORE watching ad
      final may6Logs = [
        LoggedMeal(meal: _meal(2000), loggedAt: DateTime(2026, 5, 6, 18, 0)),
      ];
      final evening = await StreakService.evaluateFullState(
        todayLogs: may6Logs,
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 18, 5),
      );
      expect(evening.currentStreak, 1);
      expect(evening.canRecover, isTrue);
      expect(evening.brokenStreak, 4);

      // Now user watches ad at 18:10 -> bridges May 5 -> streak becomes 5!
      final recovered =
          await StreakService.recoverStreak(now: DateTime(2026, 5, 6, 18, 10));
      expect(recovered, isTrue);

      final afterRecovery = await StreakService.evaluateFullState(
        todayLogs: may6Logs,
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 18, 11),
      );
      expect(afterRecovery.currentStreak, 5);
      expect(afterRecovery.canRecover, isFalse);
      expect(afterRecovery.toRankMap()['streak'], 5);
    });

    test('19. Malformed SharedPreferences JSON degrades safely without crashing',
        () async {
      SharedPreferences.setMockInitialValues({
        'logged_meals': '{corrupted_json',
        'daily_summaries_history': 'not-a-list',
        'backup_logged_meals': '<<<bad',
      });

      expect(await StorageService.getTodayLogs(), isEmpty);
      expect(await StorageService.getDailyHistory(), isEmpty);
      expect(await StorageService.getBackupLogs(), isEmpty);
    });

    test(
        '20. Issue 1: 4-day streak + missed day + app stays open overnight + today\'s goal reached BEFORE first evaluation preserves recovery and restores to 5 days',
        () async {
      // Build 4-day streak: May 1..May 4
      final history = [
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
        _summary('2026-05-04', 2000),
      ];
      final day4 = await StreakService.evaluateFullState(
        todayLogs: const [],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 21, 0),
      );
      expect(day4.currentStreak, 4);

      // User misses May 5. App stays open overnight without evaluating on May 5
      // or May 6 morning. On May 6 at 18:00, user hits May 6's goal BEFORE
      // evaluateFullState runs for the first time since May 4!
      final may6Logs = [
        LoggedMeal(meal: _meal(2000), loggedAt: DateTime(2026, 5, 6, 18, 0)),
      ];
      final firstEvalAfterBreak = await StreakService.evaluateFullState(
        todayLogs: may6Logs,
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 18, 5),
      );

      // Today's streak is 1, AND the original 4-day recovery opportunity is preserved!
      expect(firstEvalAfterBreak.currentStreak, 1);
      expect(firstEvalAfterBreak.todayMet, isTrue);
      expect(firstEvalAfterBreak.canRecover, isTrue);
      expect(firstEvalAfterBreak.brokenStreak, 4);
      expect(firstEvalAfterBreak.missedDate, '2026-05-05');
      expect(firstEvalAfterBreak.hoursLeft, 5);
      expect(firstEvalAfterBreak.minutesLeft, 55);

      // User watches rewarded ad and recovers -> becomes 5 days (4 + today)!
      final recovered =
          await StreakService.recoverStreak(now: DateTime(2026, 5, 6, 18, 10));
      expect(recovered, isTrue);

      final afterRecovery = await StreakService.evaluateFullState(
        todayLogs: may6Logs,
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 18, 11),
      );
      expect(afterRecovery.currentStreak, 5);
      expect(afterRecovery.canRecover, isFalse);
      expect(afterRecovery.brokenStreak, 0);

      // Confirm NO duplicate recovery opportunity is created
      expect(
        await StreakService.recoverStreak(now: DateTime(2026, 5, 6, 18, 12)),
        isFalse,
      );
      final reEval = await StreakService.evaluateFullState(
        todayLogs: may6Logs,
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 6, 19, 0),
      );
      expect(reEval.currentStreak, 5);
      expect(reEval.canRecover, isFalse);
    });

    test(
        '21. Issue 1 (no false positives): consecutive met day or fresh Day 1 never creates recovery',
        () async {
      // Brand new user hits goal on Day 1
      final day1Logs = [
        LoggedMeal(meal: _meal(2000), loggedAt: DateTime(2026, 5, 1, 18, 0)),
      ];
      final day1State = await StreakService.evaluateFullState(
        todayLogs: day1Logs,
        targetCalories: 2000,
        history: const [],
        now: DateTime(2026, 5, 1, 18, 5),
      );
      expect(day1State.currentStreak, 1);
      expect(day1State.canRecover, isFalse);

      // User continues on Day 2 (no missed day)
      final day2Logs = [
        LoggedMeal(meal: _meal(2000), loggedAt: DateTime(2026, 5, 2, 18, 0)),
      ];
      final day2State = await StreakService.evaluateFullState(
        todayLogs: day2Logs,
        targetCalories: 2000,
        history: [_summary('2026-05-01', 2000)],
        now: DateTime(2026, 5, 2, 18, 5),
      );
      expect(day2State.currentStreak, 2);
      expect(day2State.canRecover, isFalse);
    });

    test(
        '22. Issue 2: deleting one history record persists across app restart, preserves unrelated dates, and allows new meals later',
        () async {
      await StorageService.saveGoal(2000);
      await StorageService.saveDailyHistory([
        _summary('2026-05-02', 1950),
        _summary('2026-05-03', 2050),
      ]);

      // Active meal log exists for May 4 at 10:00
      final may4OldMeal = LoggedMeal(
        meal: _meal(1800, name: 'Old Breakfast'),
        loggedAt: DateTime(2026, 5, 4, 10, 0),
      );
      await StorageService.saveLogs([may4OldMeal], now: DateTime(2026, 5, 4, 10, 0));
      expect(
        (await StorageService.getDailyHistory()).any((s) => s.date == '2026-05-04'),
        isTrue,
      );

      // Delete May 4 in History at 11:00 while active meal log still exists
      await StorageService.deleteDailySummary(
        '2026-05-04',
        now: DateTime(2026, 5, 4, 11, 0),
      );

      // Simulate app restart (_loadAll loads active logs & calls saveLogs)
      final restartedLogs = await StorageService.getTodayLogs();
      await StorageService.saveLogs(restartedLogs, now: DateTime(2026, 5, 4, 12, 0));

      final historyAfterRestart = await StorageService.getDailyHistory();
      expect(historyAfterRestart.any((s) => s.date == '2026-05-04'), isFalse);
      // Unrelated historical records remain intact!
      expect(historyAfterRestart.any((s) => s.date == '2026-05-02'), isTrue);
      expect(historyAfterRestart.any((s) => s.date == '2026-05-03'), isTrue);

      // Now log a NEW meal for May 4 at 15:00 (after deletion timestamp 11:00)
      final may4NewMeal = LoggedMeal(
        meal: _meal(650, name: 'New Lunch'),
        loggedAt: DateTime(2026, 5, 4, 15, 0),
      );
      await StorageService.saveLogs(
        [...restartedLogs, may4NewMeal],
        now: DateTime(2026, 5, 4, 15, 0),
      );

      final historyAfterNewMeal = await StorageService.getDailyHistory();
      final may4Summary =
          historyAfterNewMeal.firstWhere((s) => s.date == '2026-05-04');
      // Only the new meal is counted (deleted 1800 kcal meal is NOT resurrected)
      expect(may4Summary.calories, 650);
      expect(may4Summary.mealCount, 1);
      expect(historyAfterNewMeal.any((s) => s.date == '2026-05-02'), isTrue);
      expect(historyAfterNewMeal.any((s) => s.date == '2026-05-03'), isTrue);
    });

    test(
        '23. Issue 2: Clear All History persists across app restart even when active logs exist',
        () async {
      await StorageService.saveGoal(2000);
      await StorageService.saveDailyHistory([
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
      ]);
      final activeLog = LoggedMeal(
        meal: _meal(1200, name: 'Lunch'),
        loggedAt: DateTime(2026, 5, 4, 12, 0),
      );
      await StorageService.saveLogs([activeLog], now: DateTime(2026, 5, 4, 12, 0));

      // Clear all history at 13:00
      await StorageService.clearDailyHistory(now: DateTime(2026, 5, 4, 13, 0));

      // Simulate app restart at 14:00
      final loadedLogs = await StorageService.getTodayLogs();
      await StorageService.saveLogs(loadedLogs, now: DateTime(2026, 5, 4, 14, 0));

      expect(await StorageService.getDailyHistory(), isEmpty);

      // Logging a brand-new meal at 16:00 creates a clean new record
      final freshMeal = LoggedMeal(
        meal: _meal(500, name: 'Dinner'),
        loggedAt: DateTime(2026, 5, 4, 16, 0),
      );
      await StorageService.saveLogs(
        [...loadedLogs, freshMeal],
        now: DateTime(2026, 5, 4, 16, 0),
      );
      final afterNew = await StorageService.getDailyHistory();
      expect(afterNew.length, 1);
      expect(afterNew.first.date, '2026-05-04');
      expect(afterNew.first.calories, 500);
    });

    test(
        '24. Issue 3: recoveryExpiryForMissedDate is strictly 24 elapsed hours across DST transition dates',
        () {
      // Test normal date, US spring-forward (2026-03-08), EU spring-forward (2026-03-29),
      // EU fall-back (2026-10-25), and US fall-back (2026-11-01).
      final testMissedDates = [
        DateTime(2026, 5, 5),
        DateTime(2026, 3, 7),
        DateTime(2026, 3, 28),
        DateTime(2026, 10, 24),
        DateTime(2026, 10, 31),
        DateTime(2025, 12, 31),
        DateTime(2024, 2, 28),
      ];

      for (final missed in testMissedDates) {
        final breakTime = StreakService.streakBreakTimestampForMissedDate(missed);
        final expiryTime = StreakService.recoveryExpiryForMissedDate(missed);
        expect(
          expiryTime.millisecondsSinceEpoch - breakTime.millisecondsSinceEpoch,
          const Duration(hours: 24).inMilliseconds,
          reason: 'Missed date ${StreakService.toDateKey(missed)} must grant exactly 24 elapsed hours',
        );
      }
    });

    test(
        '25. Deleted historical day no longer counts in streak even while its active meal logs remain, and survives restart',
        () async {
      await StorageService.saveGoal(2000);
      await StorageService.saveDailyHistory([
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
      ]);

      // Active meal log meets May 4 goal at 12:00 -> 3-day streak
      final may4Meal = LoggedMeal(
        meal: _meal(2000, name: 'May 4 Meal'),
        loggedAt: DateTime(2026, 5, 4, 12, 0),
      );
      await StorageService.saveLogs([may4Meal], now: DateTime(2026, 5, 4, 12, 0));

      var history = await StorageService.getDailyHistory();
      final beforeDelete = await StreakService.evaluateFullState(
        todayLogs: [may4Meal],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 12, 5),
      );
      expect(beforeDelete.currentStreak, 3);
      expect(beforeDelete.todayMet, isTrue);

      // Delete May 4 from History at 13:00 (active meal log still exists in SharedPreferences)
      await StorageService.deleteDailySummary(
        '2026-05-04',
        now: DateTime(2026, 5, 4, 13, 0),
      );

      // Evaluate streak immediately: May 4 must NOT count, while May 2 & May 3 STILL count (streak = 2)
      history = await StorageService.getDailyHistory();
      final afterDelete = await StreakService.evaluateFullState(
        todayLogs: [may4Meal],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 13, 5),
      );
      expect(afterDelete.currentStreak, 2);
      expect(afterDelete.todayMet, isFalse);
      expect(afterDelete.todayCalories, 0);

      // Simulate app restart: getTodayLogs + saveLogs + evaluateFullState
      final restartedLogs = await StorageService.getTodayLogs();
      await StorageService.saveLogs(restartedLogs, now: DateTime(2026, 5, 4, 14, 0));
      final restartedHistory = await StorageService.getDailyHistory();
      final afterRestart = await StreakService.evaluateFullState(
        todayLogs: restartedLogs,
        targetCalories: 2000,
        history: restartedHistory,
        now: DateTime(2026, 5, 4, 14, 5),
      );
      expect(afterRestart.currentStreak, 2);
      expect(afterRestart.todayMet, isFalse);

      // Logging a brand-new meal AFTER the deletion timestamp (15:00 > 13:00) counts normally!
      final newMay4Meal = LoggedMeal(
        meal: _meal(1980, name: 'Fresh May 4 Meal'),
        loggedAt: DateTime(2026, 5, 4, 15, 0),
      );
      await StorageService.saveLogs(
        [...restartedLogs, newMay4Meal],
        now: DateTime(2026, 5, 4, 15, 0),
      );
      final afterNewHistory = await StorageService.getDailyHistory();
      final afterNewMeal = await StreakService.evaluateFullState(
        todayLogs: [...restartedLogs, newMay4Meal],
        targetCalories: 2000,
        history: afterNewHistory,
        now: DateTime(2026, 5, 4, 15, 5),
      );
      expect(afterNewMeal.currentStreak, 3);
      expect(afterNewMeal.todayMet, isTrue);
      expect(afterNewMeal.todayCalories, 1980);
    });

    test(
        '26. Clear All History prevents old active logs from contributing to streak and persists across restart',
        () async {
      await StorageService.saveGoal(2000);
      await StorageService.saveDailyHistory([
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
      ]);
      final oldLog = LoggedMeal(
        meal: _meal(2000, name: 'Lunch'),
        loggedAt: DateTime(2026, 5, 4, 12, 0),
      );
      await StorageService.saveLogs([oldLog], now: DateTime(2026, 5, 4, 12, 0));

      // Clear All History at 13:00 while oldLog remains in active logs
      await StorageService.clearDailyHistory(now: DateTime(2026, 5, 4, 13, 0));

      // Simulate restart
      final loadedLogs = await StorageService.getTodayLogs();
      await StorageService.saveLogs(loadedLogs, now: DateTime(2026, 5, 4, 14, 0));
      final history = await StorageService.getDailyHistory();

      final state = await StreakService.evaluateFullState(
        todayLogs: loadedLogs,
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 14, 5),
      );
      expect(history, isEmpty);
      expect(state.currentStreak, 0);
      expect(state.todayMet, isFalse);
      expect(state.todayCalories, 0);

      // Logging a new meal after Clear All History (16:00 > 13:00) starts a fresh 1-day streak
      final freshLog = LoggedMeal(
        meal: _meal(2000, name: 'Fresh Dinner'),
        loggedAt: DateTime(2026, 5, 4, 16, 0),
      );
      await StorageService.saveLogs(
        [...loadedLogs, freshLog],
        now: DateTime(2026, 5, 4, 16, 0),
      );
      final updatedHistory = await StorageService.getDailyHistory();
      final freshState = await StreakService.evaluateFullState(
        todayLogs: [...loadedLogs, freshLog],
        targetCalories: 2000,
        history: updatedHistory,
        now: DateTime(2026, 5, 4, 16, 5),
      );
      expect(freshState.currentStreak, 1);
      expect(freshState.todayMet, isTrue);
    });

    test(
        '27. Deleting yesterday\'s successful record updates streak and recovery calculations accurately',
        () async {
      await StorageService.saveGoal(2000);
      await StorageService.saveDailyHistory([
        _summary('2026-05-01', 2000),
        _summary('2026-05-02', 2000),
        _summary('2026-05-03', 2000),
      ]);
      // Active log for May 4 (yesterday relative to May 5)
      final may4Log = LoggedMeal(
        meal: _meal(2000, name: 'May 4 Meal'),
        loggedAt: DateTime(2026, 5, 4, 19, 0),
      );
      await StorageService.saveLogs([may4Log], now: DateTime(2026, 5, 4, 19, 0));

      // On May 4 evening: 4-day streak
      var history = await StorageService.getDailyHistory();
      final day4State = await StreakService.evaluateFullState(
        todayLogs: [may4Log],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 4, 20, 0),
      );
      expect(day4State.currentStreak, 4);

      // On May 5 morning, user deletes May 4 from History (leaving May 1..3 intact)
      await StorageService.deleteDailySummary(
        '2026-05-04',
        now: DateTime(2026, 5, 5, 9, 0),
      );
      history = await StorageService.getDailyHistory();

      // Streak is now 0 (yesterday May 4 was deleted) and recovery opens for May 4
      // preserving the 3-day prior streak (May 1..3) with 15h remaining until May 6 00:00
      final day5State = await StreakService.evaluateFullState(
        todayLogs: [may4Log],
        targetCalories: 2000,
        history: history,
        now: DateTime(2026, 5, 5, 9, 5),
      );
      expect(day5State.currentStreak, 0);
      expect(day5State.canRecover, isTrue);
      expect(day5State.missedDate, '2026-05-04');
      expect(day5State.hoursLeft, 14);
      expect(day5State.minutesLeft, 55);
    });
  });
}
