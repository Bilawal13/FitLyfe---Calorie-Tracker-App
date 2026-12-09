import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/meal.dart';

class StorageService {
  static const _mealsKey = 'saved_meals';
  static const _logsKey = 'logged_meals';
  static const _goalKey = 'calorie_goal';
  static const _logDateKey = 'log_date';
  static const _customGroupsKey = 'custom_meal_groups';
  static const _backupLogsKey =
      'backup_logged_meals'; // <--- Added key for backup
  static const _historyKey = 'daily_summaries_history';
  static const _dismissedRolloverDateKey = 'dismissed_rollover_date';
  static const _deletedHistoryDatesMapKey = 'deleted_history_date_timestamps';
  static const _historyClearedAtMsKey = 'history_cleared_at_ms';

  /// Formats a local [DateTime] into a canonical YYYY-MM-DD calendar date key.
  static String dateKey(DateTime d) {
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  /// Helper to determine the earliest calendar date among active logs (YYYY-MM-DD)
  static String getSessionDate(List<LoggedMeal> logs, [String? fallbackDate, DateTime? now]) {
    if (logs.isNotEmpty) {
      String earliest = dateKey(logs.first.loggedAt);
      for (final l in logs.skip(1)) {
        final k = dateKey(l.loggedAt);
        if (k.compareTo(earliest) < 0) earliest = k;
      }
      return earliest;
    }
    if (fallbackDate != null && fallbackDate.isNotEmpty) {
      return fallbackDate;
    }
    return todayStr(now: now);
  }

  static List<Meal> get defaultStarterMeals => [
        Meal(
          id: 'starter_1',
          name: '2 Scrambled Eggs & Whole Wheat Toast',
          group: 'Breakfast',
          calories: 320,
          protein: 16,
          carbs: 26,
          fat: 16,
          fiber: 4,
          sodium: 380,
        ),
        Meal(
          id: 'starter_2',
          name: 'Oatmeal with Milk & Banana',
          group: 'Breakfast',
          calories: 350,
          protein: 12,
          carbs: 62,
          fat: 6,
          fiber: 7,
          sodium: 120,
        ),
        Meal(
          id: 'starter_3',
          name: 'Grilled Chicken Breast & White Rice',
          group: 'Lunch',
          calories: 450,
          protein: 42,
          carbs: 45,
          fat: 9,
          fiber: 2,
          sodium: 390,
        ),
        Meal(
          id: 'starter_4',
          name: 'Chicken Rice Bowl with Veggies',
          group: 'Dinner',
          calories: 520,
          protein: 44,
          carbs: 58,
          fat: 12,
          fiber: 6,
          sodium: 480,
        ),
        Meal(
          id: 'starter_5',
          name: 'Greek Yogurt with Berries & Honey',
          group: 'Snacks',
          calories: 210,
          protein: 18,
          carbs: 28,
          fat: 3,
          fiber: 4,
          sodium: 70,
        ),
        Meal(
          id: 'starter_6',
          name: 'Whey Protein Shake (with Water)',
          group: 'Snacks',
          calories: 130,
          protein: 25,
          carbs: 3,
          fat: 2,
          fiber: 1,
          sodium: 140,
        ),
      ];

  static Future<List<Meal>> getSavedMeals() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_mealsKey);
    if (raw == null) {
      final starters = defaultStarterMeals;
      await saveMeals(starters);
      return starters;
    }
    try {
      return (jsonDecode(raw) as List).map((e) => Meal.fromJson(e)).toList();
    } catch (_) {
      return defaultStarterMeals;
    }
  }

  static Future<void> saveMeals(List<Meal> meals) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _mealsKey, jsonEncode(meals.map((m) => m.toJson()).toList()));
  }

  static Future<List<LoggedMeal>> getTodayLogs() async {
    final prefs = await SharedPreferences.getInstance();
    final today = _todayStr();
    final savedDate = prefs.getString(_logDateKey);

    if (savedDate == null) {
      await prefs.setString(_logDateKey, today);
    }

    // Do NOT automatically wipe logs on date change!
    // The user will be asked if they are done for the day instead.
    final raw = prefs.getString(_logsKey);
    if (raw == null) return [];
    List<LoggedMeal> logs;
    try {
      logs = (jsonDecode(raw) as List)
          .map((e) => LoggedMeal.fromJson(e))
          .toList();
    } catch (_) {
      return [];
    }
    if (logs.isNotEmpty) {
      final creationDate = getSessionDate(logs, savedDate);
      if (savedDate != creationDate) {
        await prefs.setString(_logDateKey, creationDate);
      }
    }
    return logs;
  }

  static Future<String?> getLoggedDate() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_logDateKey);
  }

  static Future<bool> isDayRolloverPending() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_logsKey);
    if (raw == null || raw.isEmpty || raw == '[]') {
      return false;
    }
    final today = _todayStr();
    final dismissed = prefs.getString(_dismissedRolloverDateKey);
    if (dismissed == today) {
      return false;
    }
    final savedDate = prefs.getString(_logDateKey);
    if (savedDate != null && savedDate != today) {
      return true;
    }
    return false;
  }

  static Future<void> continueLoggingCurrentDay() async {
    final prefs = await SharedPreferences.getInstance();
    // Do NOT overwrite _logDateKey with today! Overwriting it destroys the original creation date.
    // Instead, remember that rollover was dismissed for today so we don't prompt again today.
    await prefs.setString(_dismissedRolloverDateKey, _todayStr());
  }

  static const _waterIntakeKey = 'daily_water_intake';
  static const _waterGoalKey = 'daily_water_goal';
  static const _exercisesKey = 'daily_logged_exercises';

  static Future<int> getWaterIntake() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_waterIntakeKey) ?? 0;
  }

  static Future<void> saveWaterIntake(int ml) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_waterIntakeKey, ml);
  }

  static Future<int> getWaterGoal() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_waterGoalKey) ?? 2000;
  }

  static Future<void> saveWaterGoal(int ml) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_waterGoalKey, ml);
  }

  static Future<List<LoggedExercise>> getLoggedExercises() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_exercisesKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => LoggedExercise.fromJson(e))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveLoggedExercises(List<LoggedExercise> exercises) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _exercisesKey, jsonEncode(exercises.map((e) => e.toJson()).toList()));
  }

  static Future<void> finalizeDayAndReset({DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    final today = todayStr(now: now);
    final raw = prefs.getString(_logsKey);
    if (raw != null) {
      try {
        final oldLogs = (jsonDecode(raw) as List)
            .map((e) => LoggedMeal.fromJson(e))
            .toList();
        if (oldLogs.isNotEmpty) {
          await _syncLogsToDailyHistory(
            prefs: prefs,
            logs: oldLogs,
            previousLogDates: const {},
            now: now,
          );
        }
      } catch (_) {}
    }
    await prefs.setString(_logDateKey, today);
    await prefs.remove(_logsKey);
    await prefs.remove(_dismissedRolloverDateKey);
    await prefs.remove(_waterIntakeKey);
    await prefs.remove(_exercisesKey);
  }

  /// Persists active [logs] and updates DailySummary history strictly grouped
  /// by each meal's actual local `loggedAt` calendar date.
  ///
  /// - Never merges meals from different calendar dates into one summary.
  /// - Preserves historical calorie goals on past dates.
  /// - Removes stale DailySummary entries for dates whose meals were all deleted.
  static Future<void> saveLogs(
    List<LoggedMeal> logs, {
    DateTime? now,
    Set<String>? affectedDates,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final today = todayStr(now: now);

    // Collect dates from previously stored active logs before overwriting
    final Set<String> previousDates = {...?affectedDates};
    final prevRaw = prefs.getString(_logsKey);
    if (prevRaw != null && prevRaw.isNotEmpty) {
      try {
        final prevLogs = (jsonDecode(prevRaw) as List)
            .map((e) => LoggedMeal.fromJson(e))
            .toList();
        for (final l in prevLogs) {
          previousDates.add(dateKey(l.loggedAt));
        }
      } catch (_) {}
    }

    await prefs.setString(
        _logsKey, jsonEncode(logs.map((l) => l.toJson()).toList()));

    final sessionDate = logs.isNotEmpty
        ? getSessionDate(logs, prefs.getString(_logDateKey) ?? today, now)
        : today;
    await prefs.setString(_logDateKey, sessionDate);

    await _syncLogsToDailyHistory(
      prefs: prefs,
      logs: logs,
      previousLogDates: previousDates,
      now: now,
    );
  }

  static Map<String, int> _readDeletedHistoryTimestamps(SharedPreferences prefs) {
    final raw = prefs.getString(_deletedHistoryDatesMapKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, int>{};
      for (final entry in decoded.entries) {
        final v = entry.value;
        if (v is num) {
          result[entry.key.toString()] = v.toInt();
        }
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  /// Single shared filter excluding active logs that predate an explicit
  /// per-date deletion or global Clear All History watermark.
  ///
  /// Used by both [StorageService] and [StreakService] so daily history and
  /// streak calculations always agree.
  static List<LoggedMeal> filterEligibleLogsSync(
    List<LoggedMeal> logs,
    SharedPreferences prefs,
  ) {
    final deletedDateTimestamps = _readDeletedHistoryTimestamps(prefs);
    final int? historyClearedAtMs = prefs.getInt(_historyClearedAtMsKey);
    if (deletedDateTimestamps.isEmpty && historyClearedAtMs == null) {
      return logs;
    }
    final int globalClearedAt = historyClearedAtMs ?? -1;
    return logs.where((log) {
      final key = dateKey(log.loggedAt);
      final int dateDeletedAt = deletedDateTimestamps[key] ?? -1;
      final int cutoffMs =
          dateDeletedAt > globalClearedAt ? dateDeletedAt : globalClearedAt;
      if (cutoffMs >= 0 && log.loggedAt.millisecondsSinceEpoch <= cutoffMs) {
        return false;
      }
      return true;
    }).toList();
  }

  static Future<void> _syncLogsToDailyHistory({
    required SharedPreferences prefs,
    required List<LoggedMeal> logs,
    required Set<String> previousLogDates,
    DateTime? now,
  }) async {
    final today = todayStr(now: now);
    final currentGoal = prefs.getInt(_goalKey) ?? 2000;
    final water = await getWaterIntake();
    final exercises = await getLoggedExercises();
    double burned = 0;
    for (final ex in exercises) {
      burned += ex.caloriesBurned;
    }

    // Group eligible active logs strictly by their actual local loggedAt date,
    // excluding logs that predate an explicit deletion/clear watermark.
    final eligibleLogs = filterEligibleLogsSync(logs, prefs);
    final Map<String, List<LoggedMeal>> groupedByDate = {};
    for (final log in eligibleLogs) {
      final key = dateKey(log.loggedAt);
      groupedByDate.putIfAbsent(key, () => []).add(log);
    }

    final history = await getDailyHistory();
    final Map<String, DailySummary> byDate = {
      for (final s in history)
        if (s.date.isNotEmpty) s.date: s,
    };

    // Update or create a summary for each calendar date present in active logs
    for (final entry in groupedByDate.entries) {
      final dKey = entry.key;
      final dateLogs = entry.value;
      final existing = byDate[dKey];

      // Preserve historical goal for past dates; always apply currentGoal to today
      final int effectiveGoal = (dKey != today && existing != null && existing.goal > 0)
          ? existing.goal
          : currentGoal;

      // Apply live water & burned calories to today (or sole rollover date if no today logs)
      final bool applyLiveExtras = dKey == today ||
          (!groupedByDate.containsKey(today) && groupedByDate.length == 1);
      final int effectiveWater =
          applyLiveExtras ? water : (existing?.waterIntake ?? 0);
      final double effectiveBurned =
          applyLiveExtras ? burned : (existing?.burnedCalories ?? 0.0);

      byDate[dKey] = DailySummary.fromLogs(
        date: dKey,
        logs: dateLogs,
        goal: effectiveGoal,
        waterIntake: effectiveWater,
        burnedCalories: effectiveBurned,
      );
    }

    // Remove stale summaries for dates whose active meals were all deleted
    for (final prevDate in previousLogDates) {
      if (!groupedByDate.containsKey(prevDate)) {
        byDate.remove(prevDate);
      }
    }

    final updated = byDate.values.toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    await saveDailyHistory(updated);
  }

  /// Updates the user's current calorie goal and updates ONLY today's
  /// DailySummary (if present), preserving all historical days' goals.
  static Future<void> updateGoalForToday(int newGoal, {DateTime? now}) async {
    await saveGoal(newGoal);
    final today = todayStr(now: now);
    final history = await getDailyHistory();
    final idx = history.indexWhere((h) => h.date == today);
    if (idx >= 0) {
      final current = history[idx];
      history[idx] = DailySummary(
        date: current.date,
        calories: current.calories,
        protein: current.protein,
        carbs: current.carbs,
        fat: current.fat,
        fiber: current.fiber,
        sodium: current.sodium,
        mealCount: current.mealCount,
        goal: newGoal,
        waterIntake: current.waterIntake,
        burnedCalories: current.burnedCalories,
      );
      await saveDailyHistory(history);
    }
  }

  // --- DAILY HISTORY METHODS ---

  /// Deduplicates summaries strictly by calendar date (YYYY-MM-DD),
  /// preserving distinct days even if the user ate identical meals.
  static List<DailySummary> deduplicateDailySummaries(List<DailySummary> list) {
    if (list.length <= 1) return list;
    final Map<String, DailySummary> byDate = {};
    for (final item in list) {
      if (item.date.isEmpty) continue;
      final existing = byDate[item.date];
      if (existing == null || item.mealCount >= existing.mealCount) {
        byDate[item.date] = item;
      }
    }
    final result = byDate.values.toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    return result;
  }

  static Future<void> removeDuplicateSummary({
    required String keepDate,
    required String suspectDate,
    required DailySummary summary,
  }) async {
    if (keepDate == suspectDate) return;
    final history = await getDailyHistory();
    final initialLen = history.length;
    history.removeWhere((h) =>
        h.date == suspectDate &&
        h.mealCount == summary.mealCount &&
        (h.calories - summary.calories).abs() < 0.1 &&
        (h.protein - summary.protein).abs() < 0.1 &&
        (h.carbs - summary.carbs).abs() < 0.1 &&
        (h.fat - summary.fat).abs() < 0.1);
    if (history.length != initialLen) {
      await saveDailyHistory(history);
    }
  }

  static Future<List<DailySummary>> getDailyHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_historyKey);
    if (raw == null) return [];
    try {
      final list = (jsonDecode(raw) as List)
          .map((e) => DailySummary.fromJson(e))
          .toList();
      final deduped = deduplicateDailySummaries(list);
      if (deduped.length != list.length) {
        await saveDailyHistory(deduped);
      }
      return deduped;
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveDailyHistory(List<DailySummary> history) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _historyKey,
      jsonEncode(history.map((h) => h.toJson()).toList()),
    );
  }

  static Future<void> upsertDailySummary(DailySummary summary) async {
    if (summary.date.isEmpty) return;
    final history = await getDailyHistory();
    final index = history.indexWhere((h) => h.date == summary.date);
    if (index >= 0) {
      history[index] = summary;
    } else {
      history.add(summary);
    }
    final deduped = deduplicateDailySummaries(history);
    await saveDailyHistory(deduped);
  }

  static Future<void> deleteDailySummary(String date, {DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    final history = await getDailyHistory();
    history.removeWhere((h) => h.date == date);
    await saveDailyHistory(history);

    // Record persistent deletion timestamp so startup sync cannot resurrect
    // this date from existing active logs, while allowing newly logged meals
    // after this timestamp to create a fresh summary.
    final deletedMap = _readDeletedHistoryTimestamps(prefs);
    deletedMap[date] = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await prefs.setString(_deletedHistoryDatesMapKey, jsonEncode(deletedMap));
  }

  static Future<void> clearDailyHistory({DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey);
    await prefs.setInt(
      _historyClearedAtMsKey,
      (now ?? DateTime.now()).millisecondsSinceEpoch,
    );
  }

  // --- NEW METHODS FOR PERSISTENT UNDO BACKUPS ---

  static Future<void> saveBackupLogs(List<LoggedMeal> logs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _backupLogsKey, jsonEncode(logs.map((l) => l.toJson()).toList()));
  }

  static Future<List<LoggedMeal>> getBackupLogs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_backupLogsKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => LoggedMeal.fromJson(e))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> clearBackupLogs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_backupLogsKey);
  }

  // ----------------------------------------------

  static Future<List<String>> getCustomGroups() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_customGroupsKey) ?? [];
  }

  static Future<void> saveCustomGroup(String group) async {
    final trimmed = group.trim();
    if (trimmed.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_customGroupsKey) ?? [];
    if (!list.contains(trimmed)) {
      list.add(trimmed);
      await prefs.setStringList(_customGroupsKey, list);
    }
  }

  static Future<int> getGoal() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_goalKey) ?? 2000;
  }

  static Future<void> saveGoal(int goal) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_goalKey, goal);
  }

  static String todayStr({DateTime? now}) {
    final n = now ?? DateTime.now();
    return dateKey(n);
  }

  static String _todayStr({DateTime? now}) => todayStr(now: now);
}
