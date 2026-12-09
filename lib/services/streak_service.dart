import 'package:shared_preferences/shared_preferences.dart';
import '../models/meal.dart';
import 'language_provider.dart';
import 'storage_service.dart';

/// Authoritative, immutable representation of the user's streak, rank,
/// and recovery state at a point in time.
class StreakState {
  final int currentStreak;
  final String? lastSuccessfulDate; // YYYY-MM-DD
  final bool todayMet;
  final double todayCalories;
  final int brokenStreak;
  final String? missedDate; // YYYY-MM-DD
  final bool canRecover;
  final int? recoveryExpiresAtMs;
  final int hoursLeft;
  final int minutesLeft;
  final bool repairUsed;
  final List<String> repairedDates;
  final int level;
  final String emoji;

  const StreakState({
    required this.currentStreak,
    required this.lastSuccessfulDate,
    required this.todayMet,
    required this.todayCalories,
    required this.brokenStreak,
    required this.missedDate,
    required this.canRecover,
    required this.recoveryExpiresAtMs,
    required this.hoursLeft,
    required this.minutesLeft,
    required this.repairUsed,
    required this.repairedDates,
    required this.level,
    required this.emoji,
  });

  /// Map format expected by existing recovery UI widgets.
  Map<String, dynamic> toRecoveryInfoMap() => {
        'canRecover': canRecover,
        'brokenStreak': brokenStreak,
        'missedDate': missedDate,
        'recoveryExpiresAtMs': recoveryExpiresAtMs,
        'hoursLeft': hoursLeft,
        'minutesLeft': minutesLeft,
        'repairedDates': repairedDates,
        'repairUsed': repairUsed,
      };

  /// Map format expected by RankRoadmapScreen and HomeScreen rank widgets.
  Map<String, dynamic> toRankMap({String langCode = 'en'}) => {
        'streak': currentStreak,
        'level': level,
        'title': AppTranslations.getRankTitle(level, langCode),
        'emoji': emoji,
        'todayMet': todayMet,
        'todayCalories': todayCalories,
        'lastSuccessfulDate': lastSuccessfulDate,
      };
}

class StreakService {
  // Existing persisted keys (preserved for backward compatibility)
  static const _lastActiveStreakKey = 'streak_last_active';
  static const _brokenStreakCountKey = 'streak_broken_count';
  static const _streakBrokenAtKey = 'streak_broken_at_timestamp';
  static const _streakRepairUsedKey = 'streak_repair_used';
  static const _repairedDatesKey = 'streak_repaired_dates';

  // Additive v2 keys for deterministic missed-date & recovery tracking
  static const _schemaVersionKey = 'streak_state_schema_version';
  static const _lastSuccessDateKey = 'streak_last_success_date';
  static const _missedDateKey = 'streak_missed_date';
  static const _recoveryExpiresAtKey = 'streak_recovery_expires_at';
  static const _restoredBaseKey = 'streak_restored_base';
  static const _restoredAnchorDateKey = 'streak_restored_anchor_date';
  static const _expiredMissedDatesKey = 'streak_expired_missed_dates';

  static const int _currentSchemaVersion = 2;
  static const int _goalToleranceKcal = 100;

  // Guard against concurrent duplicate recovery invocations
  static bool _isRecovering = false;

  // ── Pure Local Calendar-Date Helpers (DST-Safe) ──────────────────────────

  static String toDateKey(DateTime d) {
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  static DateTime? parseDateKey(String? key) {
    if (key == null || key.isEmpty) return null;
    final parts = key.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    return DateTime(y, m, d);
  }

  /// Adds/subtracts whole calendar days safely without DST drift.
  static DateTime addCalendarDays(DateTime date, int days) {
    return DateTime(date.year, date.month, date.day + days);
  }

  /// Exact number of calendar days between [from] and [to] (positive if [to] is later).
  /// Uses UTC midnights so DST transitions never skew the day count.
  static int calendarDaysBetween(DateTime from, DateTime to) {
    final a = DateTime.utc(from.year, from.month, from.day);
    final b = DateTime.utc(to.year, to.month, to.day);
    return b.difference(a).inDays;
  }

  /// Start of the day immediately following [missedDate] (00:00:00 local time),
  /// which is the exact moment the streak broke.
  static DateTime streakBreakTimestampForMissedDate(DateTime missedDate) {
    return addCalendarDays(missedDate, 1);
  }

  /// Recovery expires exactly 24 elapsed hours after the streak broke
  /// (86,400,000 ms after [streakBreakTimestampForMissedDate]), guaranteeing a
  /// full 24-hour window even across 23-hour spring-forward or 25-hour
  /// fall-back DST transitions.
  static DateTime recoveryExpiryForMissedDate(DateTime missedDate) {
    final breakTime = streakBreakTimestampForMissedDate(missedDate);
    return DateTime.fromMillisecondsSinceEpoch(
      breakTime.millisecondsSinceEpoch + const Duration(hours: 24).inMilliseconds,
    );
  }

  /// Daily calorie goal eligibility: within ±100 kcal of that day's goal.
  static bool isCaloriesWithinGoal(double calories, int goal) {
    if (goal <= 0) return false;
    return calories >= (goal - _goalToleranceKcal) &&
        calories <= (goal + _goalToleranceKcal);
  }

  /// Maps a streak count to its rank level and emoji.
  static ({int level, String emoji}) rankMetaForStreak(int streak) {
    if (streak >= 365) return (level: 9, emoji: '👑');
    if (streak >= 180) return (level: 8, emoji: '💫');
    if (streak >= 90) return (level: 7, emoji: '🌟');
    if (streak >= 60) return (level: 6, emoji: '⚔️');
    if (streak >= 30) return (level: 5, emoji: '🛡️');
    if (streak >= 14) return (level: 4, emoji: '🔥');
    if (streak >= 7) return (level: 3, emoji: '⚡');
    if (streak >= 4) return (level: 2, emoji: '🥉');
    if (streak >= 1) return (level: 1, emoji: '🌱');
    return (level: 0, emoji: '💤');
  }

  // ── Idempotent SharedPreferences Migration ───────────────────────────────

  static Future<void> _migrateIfNeeded(SharedPreferences prefs) async {
    final version = prefs.getInt(_schemaVersionKey) ?? 1;
    if (version >= _currentSchemaVersion) return;

    // Preserve all legacy keys; backfill new fields if a legacy broken streak
    // or a previously completed legacy recovery exists.
    final legacyBroken = prefs.getInt(_brokenStreakCountKey) ?? 0;
    final legacyBrokenAtMs = prefs.getInt(_streakBrokenAtKey);
    final legacyLastActive = prefs.getInt(_lastActiveStreakKey) ?? 0;
    final legacyRepairUsed = prefs.getBool(_streakRepairUsedKey) ?? false;
    final legacyRepairedDates =
        prefs.getStringList(_repairedDatesKey) ?? const <String>[];

    if (legacyBroken > 0 && legacyBrokenAtMs != null) {
      final brokenDt = DateTime.fromMillisecondsSinceEpoch(legacyBrokenAtMs);
      final inferredMissed = addCalendarDays(
        DateTime(brokenDt.year, brokenDt.month, brokenDt.day),
        -1,
      );
      if ((prefs.getString(_missedDateKey) ?? '').isEmpty) {
        await prefs.setString(_missedDateKey, toDateKey(inferredMissed));
      }
      if (prefs.getInt(_recoveryExpiresAtKey) == null) {
        final expiry = recoveryExpiryForMissedDate(inferredMissed);
        await prefs.setInt(_recoveryExpiresAtKey, expiry.millisecondsSinceEpoch);
      }
    }

    // If a v1 user already recovered a streak before upgrading, preserve their
    // restored streak base anchored to their most recent repaired date.
    if (legacyRepairUsed &&
        legacyRepairedDates.isNotEmpty &&
        legacyLastActive > 0 &&
        (prefs.getInt(_restoredBaseKey) ?? 0) == 0) {
      final sortedRepaired = List<String>.from(legacyRepairedDates)..sort();
      final latestRepaired = sortedRepaired.last;
      await prefs.setInt(_restoredBaseKey, legacyLastActive);
      await prefs.setString(_restoredAnchorDateKey, latestRepaired);
      if ((prefs.getString(_lastSuccessDateKey) ?? '').isEmpty) {
        await prefs.setString(_lastSuccessDateKey, latestRepaired);
      }
    }

    await prefs.setInt(_schemaVersionKey, _currentSchemaVersion);
  }

  // ── Unified Day-Data Builder ─────────────────────────────────────────────

  static ({
    Map<String, double> caloriesByDate,
    Map<String, int> goalByDate,
    double todayCalories,
  }) _buildDailyMaps({
    required List<LoggedMeal> todayLogs,
    required int targetCalories,
    required List<DailySummary>? history,
    required DateTime now,
  }) {
    final Map<String, double> caloriesByDate = {};
    final Map<String, int> goalByDate = {};

    // 1. Populate from persisted DailySummary history (preserving each day's historical goal)
    if (history != null) {
      for (final s in history) {
        if (s.date.isNotEmpty) {
          caloriesByDate[s.date] = s.calories;
          goalByDate[s.date] = s.goal > 0 ? s.goal : targetCalories;
        }
      }
    }

    // 2. Group active logs by their actual loggedAt calendar date
    final todayKey = toDateKey(now);
    final Map<String, double> activeLogCalsByDate = {};
    for (final log in todayLogs) {
      final dKey = toDateKey(log.loggedAt);
      activeLogCalsByDate[dKey] =
          (activeLogCalsByDate[dKey] ?? 0.0) + log.meal.calories;
    }

    // Merge active logs into their exact calendar dates without overwriting historical goals
    for (final entry in activeLogCalsByDate.entries) {
      caloriesByDate[entry.key] = entry.value;
      if (entry.key == todayKey) {
        goalByDate[entry.key] = targetCalories;
      } else {
        goalByDate.putIfAbsent(entry.key, () => targetCalories);
      }
    }

    // Ensure today's goal always reflects current targetCalories
    goalByDate[todayKey] = targetCalories;
    final double todayCalories =
        activeLogCalsByDate[todayKey] ?? caloriesByDate[todayKey] ?? 0.0;

    return (
      caloriesByDate: caloriesByDate,
      goalByDate: goalByDate,
      todayCalories: todayCalories,
    );
  }

  // ── Core Authoritative Streak Computation (Pure) ─────────────────────────

  static ({
    int currentStreak,
    bool todayMet,
    bool yesterdayMetOrRepaired,
    double todayCalories,
    String? lastSuccessfulDate,
    String? lastSuccessfulDateBeforeYesterday,
  }) _computeStreakCore({
    required List<LoggedMeal> todayLogs,
    required int targetCalories,
    required List<DailySummary>? history,
    required List<String> repairedDates,
    required DateTime now,
    int restoredBase = 0,
    String? restoredAnchorDate,
  }) {
    final maps = _buildDailyMaps(
      todayLogs: todayLogs,
      targetCalories: targetCalories,
      history: history,
      now: now,
    );
    final caloriesByDate = maps.caloriesByDate;
    final goalByDate = maps.goalByDate;
    final repairedSet = repairedDates.toSet();

    final todayDate = DateTime(now.year, now.month, now.day);
    final todayKey = toDateKey(todayDate);
    final yesterdayDate = addCalendarDays(todayDate, -1);
    final yesterdayKey = toDateKey(yesterdayDate);

    bool isActuallyMet(String dateKey) {
      if (!caloriesByDate.containsKey(dateKey)) return false;
      final cals = caloriesByDate[dateKey]!;
      final g = goalByDate[dateKey] ?? targetCalories;
      return isCaloriesWithinGoal(cals, g);
    }

    bool isRepaired(String dateKey) => repairedSet.contains(dateKey);

    final bool todayActuallyMet = isActuallyMet(todayKey);
    final bool todayMet = todayActuallyMet || isRepaired(todayKey);
    final bool yesterdayMetOrRepaired =
        isActuallyMet(yesterdayKey) || isRepaired(yesterdayKey);

    // Walk backwards from [startDate] counting actually met days, bridging
    // repaired dates (which preserve continuity without inflating streak count),
    // and honoring [restoredBase] at [restoredAnchorDate] so incomplete history
    // never truncates a recovered streak.
    ({int streak, String? lastSuccess}) walkBackwards(DateTime startDate) {
      int actualDaysBeforeAnchor = 0;
      int totalActualDays = 0;
      bool hitAnchor = false;
      String? latestSuccess;
      DateTime cursor = startDate;

      // Safety cap to prevent any runaway loop
      for (int i = 0; i < 4000; i++) {
        final key = toDateKey(cursor);
        final met = isActuallyMet(key);
        final repaired = isRepaired(key);

        if (!met && !repaired) break;

        if (met) {
          latestSuccess ??= key;
          totalActualDays++;
          if (!hitAnchor) {
            actualDaysBeforeAnchor++;
          }
        } else {
          // Repaired bridge day
          latestSuccess ??= key;
        }

        if (restoredBase > 0 &&
            restoredAnchorDate != null &&
            key == restoredAnchorDate) {
          hitAnchor = true;
        }

        cursor = addCalendarDays(cursor, -1);
      }

      int finalStreak = totalActualDays;
      if (hitAnchor) {
        final floorStreak = actualDaysBeforeAnchor + restoredBase;
        if (floorStreak > finalStreak) {
          finalStreak = floorStreak;
        }
      }

      return (streak: finalStreak, lastSuccess: latestSuccess);
    }

    int currentStreak = 0;
    String? lastSuccessfulDate;
    final String? lastBeforeYesterday = _findLatestMetDateBefore(
      caloriesByDate: caloriesByDate,
      goalByDate: goalByDate,
      repairedSet: repairedSet,
      targetCalories: targetCalories,
      beforeDate: yesterdayDate,
    );

    if (todayMet) {
      final res = walkBackwards(todayDate);
      currentStreak = res.streak;
      lastSuccessfulDate = res.lastSuccess;
    } else if (yesterdayMetOrRepaired) {
      final res = walkBackwards(yesterdayDate);
      currentStreak = res.streak;
      lastSuccessfulDate = res.lastSuccess;
    } else {
      currentStreak = 0;
      lastSuccessfulDate = lastBeforeYesterday;
    }

    return (
      currentStreak: currentStreak,
      todayMet: todayMet,
      yesterdayMetOrRepaired: yesterdayMetOrRepaired,
      todayCalories: maps.todayCalories,
      lastSuccessfulDate: lastSuccessfulDate,
      lastSuccessfulDateBeforeYesterday: lastBeforeYesterday,
    );
  }

  static String? _findLatestMetDateBefore({
    required Map<String, double> caloriesByDate,
    required Map<String, int> goalByDate,
    required Set<String> repairedSet,
    required int targetCalories,
    required DateTime beforeDate,
  }) {
    final candidates = <String>{...caloriesByDate.keys, ...repairedSet}.toList()
      ..sort((a, b) => b.compareTo(a)); // newest first

    final beforeKey = toDateKey(beforeDate);
    for (final key in candidates) {
      if (key.compareTo(beforeKey) >= 0) continue;
      if (repairedSet.contains(key)) return key;
      final cals = caloriesByDate[key] ?? 0.0;
      final g = goalByDate[key] ?? targetCalories;
      if (isCaloriesWithinGoal(cals, g)) return key;
    }
    return null;
  }

  /// Counts the consecutive streak ending on [endDate] from history + repaired dates.
  static int _calculateStreakEndingOn({
    required DateTime endDate,
    required List<DailySummary>? history,
    required int targetCalories,
    required List<String> repairedDates,
    int restoredBase = 0,
    String? restoredAnchorDate,
  }) {
    final maps = _buildDailyMaps(
      todayLogs: const [],
      targetCalories: targetCalories,
      history: history,
      now: addCalendarDays(endDate, 1),
    );
    final repairedSet = repairedDates.toSet();

    int actualBeforeAnchor = 0;
    int totalActual = 0;
    bool hitAnchor = false;
    DateTime cursor = endDate;

    for (int i = 0; i < 4000; i++) {
      final key = toDateKey(cursor);
      final met = maps.caloriesByDate.containsKey(key) &&
          isCaloriesWithinGoal(
            maps.caloriesByDate[key]!,
            maps.goalByDate[key] ?? targetCalories,
          );
      final repaired = repairedSet.contains(key);

      if (!met && !repaired) break;

      if (met) {
        totalActual++;
        if (!hitAnchor) actualBeforeAnchor++;
      }
      if (restoredBase > 0 &&
          restoredAnchorDate != null &&
          key == restoredAnchorDate) {
        hitAnchor = true;
      }

      cursor = addCalendarDays(cursor, -1);
    }

    int streak = totalActual;
    if (hitAnchor) {
      final floorStreak = actualBeforeAnchor + restoredBase;
      if (floorStreak > streak) streak = floorStreak;
    }
    return streak;
  }

  // ── Primary Authoritative State Evaluation ───────────────────────────────

  /// Evaluates and persists the complete, authoritative [StreakState].
  /// Pass [now] in tests for deterministic time control.
  static Future<StreakState> evaluateFullState({
    required List<LoggedMeal> todayLogs,
    required int targetCalories,
    required List<DailySummary>? history,
    DateTime? now,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await _migrateIfNeeded(prefs);

    final currentNow = now ?? DateTime.now();
    final todayDate = DateTime(currentNow.year, currentNow.month, currentNow.day);
    final yesterdayDate = addCalendarDays(todayDate, -1);

    int lastActiveStreak = prefs.getInt(_lastActiveStreakKey) ?? 0;
    String? lastSuccessDateStr = prefs.getString(_lastSuccessDateKey);
    int brokenStreak = prefs.getInt(_brokenStreakCountKey) ?? 0;
    String? missedDateStr = prefs.getString(_missedDateKey);
    int? recoveryExpiresAtMs = prefs.getInt(_recoveryExpiresAtKey);
    bool repairUsed = prefs.getBool(_streakRepairUsedKey) ?? false;
    final List<String> repairedDates =
        List<String>.from(prefs.getStringList(_repairedDatesKey) ?? []);
    int restoredBase = prefs.getInt(_restoredBaseKey) ?? 0;
    String? restoredAnchorDate = prefs.getString(_restoredAnchorDateKey);
    final List<String> expiredMissedDates =
        List<String>.from(prefs.getStringList(_expiredMissedDatesKey) ?? []);

    // Step 1: Finalize any already-expired recovery state BEFORE evaluating new breaks
    // so an expired recovery can NEVER block future streak cycles or recoveries.
    if (brokenStreak > 0 && recoveryExpiresAtMs != null) {
      if (currentNow.millisecondsSinceEpoch >= recoveryExpiresAtMs) {
        if (missedDateStr != null &&
            missedDateStr.isNotEmpty &&
            !expiredMissedDates.contains(missedDateStr)) {
          expiredMissedDates.add(missedDateStr);
          await prefs.setStringList(_expiredMissedDatesKey, expiredMissedDates);
        }
        brokenStreak = 0;
        missedDateStr = null;
        recoveryExpiresAtMs = null;
        repairUsed = false;
        restoredBase = 0;
        restoredAnchorDate = null;
        await _clearTemporaryRecoveryState(prefs, clearRestoredAnchor: true);
        await prefs.setBool(_streakRepairUsedKey, false);
      }
    }

    // Step 2: Compute live streak from single authoritative engine using the
    // same persistent deletion watermark filter as StorageService so deleted
    // history records never leak back into streak calculations via active logs.
    final eligibleLogs = StorageService.filterEligibleLogsSync(todayLogs, prefs);
    final core = _computeStreakCore(
      todayLogs: eligibleLogs,
      targetCalories: targetCalories,
      history: history,
      repairedDates: repairedDates,
      now: currentNow,
      restoredBase: restoredBase,
      restoredAnchorDate: restoredAnchorDate,
    );

    // Step 2b: Detect missed-day break INDEPENDENTLY of whether today's goal
    // was already achieved before this evaluation (e.g., app stayed open
    // overnight and user met today's goal first). Runs BEFORE updating
    // streak_last_active so the original prior streak length is preserved.
    if (!core.yesterdayMetOrRepaired && brokenStreak == 0 && !repairUsed) {
      final DateTime? persistedLastSuccess = parseDateKey(lastSuccessDateStr);
      final DateTime? historyLastSuccess =
          parseDateKey(core.lastSuccessfulDateBeforeYesterday);

      // Consider only persisted lastSuccess dates strictly before yesterday
      final DateTime? persistedPrior = (persistedLastSuccess != null &&
              calendarDaysBetween(persistedLastSuccess, yesterdayDate) >= 1)
          ? persistedLastSuccess
          : null;

      DateTime? effectiveLastSuccess;
      if (persistedPrior != null && historyLastSuccess != null) {
        effectiveLastSuccess =
            calendarDaysBetween(persistedPrior, historyLastSuccess) >= 0
                ? historyLastSuccess
                : persistedPrior;
      } else {
        effectiveLastSuccess = persistedPrior ?? historyLastSuccess;
      }

      if (effectiveLastSuccess != null &&
          calendarDaysBetween(effectiveLastSuccess, yesterdayDate) >= 1) {
        final missedDate = addCalendarDays(effectiveLastSuccess, 1);
        final missedKey = toDateKey(missedDate);

        if (!expiredMissedDates.contains(missedKey) &&
            !repairedDates.contains(missedKey)) {
          final historyPriorStreak = _calculateStreakEndingOn(
            endDate: effectiveLastSuccess,
            history: history,
            targetCalories: targetCalories,
            repairedDates: repairedDates,
            restoredBase: restoredBase,
            restoredAnchorDate: restoredAnchorDate,
          );

          // Preserve original streak length even if older history was incomplete.
          // Only use persisted lastActiveStreak when persistedLastSuccess matches
          // this prior streak (not a brand-new today-only streak).
          final int candidatePersisted =
              (persistedPrior != null) ? lastActiveStreak : 0;
          final int preservedLength = candidatePersisted > historyPriorStreak
              ? candidatePersisted
              : historyPriorStreak;

          if (preservedLength > 0) {
            final breakTime = streakBreakTimestampForMissedDate(missedDate);
            final expiryTime = recoveryExpiryForMissedDate(missedDate);

            if (currentNow.millisecondsSinceEpoch <
                expiryTime.millisecondsSinceEpoch) {
              brokenStreak = preservedLength;
              missedDateStr = missedKey;
              recoveryExpiresAtMs = expiryTime.millisecondsSinceEpoch;

              await prefs.setInt(_brokenStreakCountKey, brokenStreak);
              await prefs.setInt(
                  _streakBrokenAtKey, breakTime.millisecondsSinceEpoch);
              await prefs.setString(_missedDateKey, missedKey);
              await prefs.setInt(_recoveryExpiresAtKey, recoveryExpiresAtMs);
              await prefs.setInt(_lastActiveStreakKey, 0);
            } else {
              // Missed day's 24h recovery window already expired before app opened
              expiredMissedDates.add(missedKey);
              await prefs.setStringList(
                  _expiredMissedDatesKey, expiredMissedDates);
              await prefs.setInt(_lastActiveStreakKey, 0);
              await prefs.remove(_lastSuccessDateKey);
              await _clearTemporaryRecoveryState(prefs,
                  clearRestoredAnchor: true);
              await prefs.setBool(_streakRepairUsedKey, false);
            }
          }
        }
      } else if (persistedLastSuccess == null &&
          historyLastSuccess == null &&
          lastActiveStreak > 0 &&
          core.currentStreak == 0) {
        // Legacy v1 fallback: lastActiveStreak was persisted without lastSuccessDateStr
        final missedDate = yesterdayDate;
        final missedKey = toDateKey(missedDate);
        if (!expiredMissedDates.contains(missedKey) &&
            !repairedDates.contains(missedKey)) {
          final breakTime = streakBreakTimestampForMissedDate(missedDate);
          final expiryTime = recoveryExpiryForMissedDate(missedDate);
          if (currentNow.millisecondsSinceEpoch <
              expiryTime.millisecondsSinceEpoch) {
            brokenStreak = lastActiveStreak;
            missedDateStr = missedKey;
            recoveryExpiresAtMs = expiryTime.millisecondsSinceEpoch;

            await prefs.setInt(_brokenStreakCountKey, brokenStreak);
            await prefs.setInt(
                _streakBrokenAtKey, breakTime.millisecondsSinceEpoch);
            await prefs.setString(_missedDateKey, missedKey);
            await prefs.setInt(_recoveryExpiresAtKey, recoveryExpiresAtMs);
            await prefs.setInt(_lastActiveStreakKey, 0);
          } else {
            expiredMissedDates.add(missedKey);
            await prefs.setStringList(
                _expiredMissedDatesKey, expiredMissedDates);
            await prefs.setInt(_lastActiveStreakKey, 0);
            await _clearTemporaryRecoveryState(prefs,
                clearRestoredAnchor: true);
          }
        }
      } else if (core.currentStreak == 0 &&
          persistedLastSuccess != null &&
          calendarDaysBetween(persistedLastSuccess, yesterdayDate) < 1 &&
          lastActiveStreak > 0) {
        // Today's (or yesterday's) only logged meals were deleted, dropping streak to 0.
        await prefs.setInt(_lastActiveStreakKey, 0);
        await prefs.remove(_lastSuccessDateKey);
      }
    }

    // Step 2c: Update persisted active streak / repair unlock state
    if (core.currentStreak > 0) {
      await prefs.setInt(_lastActiveStreakKey, core.currentStreak);
      lastActiveStreak = core.currentStreak;

      if (core.lastSuccessfulDate != null) {
        await prefs.setString(_lastSuccessDateKey, core.lastSuccessfulDate!);
        lastSuccessDateStr = core.lastSuccessfulDate;
      }

      // If user earned a new day beyond a previous repair, unlock future recoveries
      if (repairUsed) {
        final anchorDt = parseDateKey(restoredAnchorDate);
        final lastSuccessDt = parseDateKey(core.lastSuccessfulDate);
        final advancedPastRepair = (anchorDt != null &&
                lastSuccessDt != null &&
                calendarDaysBetween(anchorDt, lastSuccessDt) > 0) ||
            (restoredBase > 0 && core.currentStreak > restoredBase);
        if (advancedPastRepair) {
          repairUsed = false;
          await prefs.setBool(_streakRepairUsedKey, false);
        }
      }

      // Only clear a pending brokenStreak if its missed date is now actually
      // repaired. If the user simply met TODAY while yesterday's 24h recovery
      // window is still open, keep the recovery window available until used or
      // expired!
      if (brokenStreak > 0 &&
          missedDateStr != null &&
          repairedDates.contains(missedDateStr)) {
        brokenStreak = 0;
        missedDateStr = null;
        recoveryExpiresAtMs = null;
        await _clearTemporaryRecoveryState(prefs, clearRestoredAnchor: false);
      }
    } else if (repairUsed && brokenStreak == 0) {
      // User had used a repair on a previous cycle and then broke again without
      // advancing. Clear the stale repair lock & active streak so once they
      // start a brand-new streak, they can earn recovery again.
      final anchorDt = parseDateKey(restoredAnchorDate);
      if (anchorDt != null && calendarDaysBetween(anchorDt, todayDate) >= 2) {
        repairUsed = false;
        await prefs.setBool(_streakRepairUsedKey, false);
        await prefs.setInt(_lastActiveStreakKey, 0);
        await prefs.remove(_lastSuccessDateKey);
        await _clearTemporaryRecoveryState(prefs, clearRestoredAnchor: true);
      }
    }

    // Step 3: Compute remaining countdown strictly from persisted recoveryExpiresAtMs
    bool canRecover = false;
    int hoursLeft = 0;
    int minutesLeft = 0;

    if (brokenStreak > 0 &&
        !repairUsed &&
        recoveryExpiresAtMs != null &&
        missedDateStr != null &&
        missedDateStr.isNotEmpty) {
      final remainingMs =
          recoveryExpiresAtMs - currentNow.millisecondsSinceEpoch;
      if (remainingMs > 0) {
        canRecover = true;
        final remaining = Duration(milliseconds: remainingMs);
        hoursLeft = remaining.inHours;
        minutesLeft = remaining.inMinutes % 60;
      } else {
        // Expired right now: finalize cleanly
        if (!expiredMissedDates.contains(missedDateStr)) {
          expiredMissedDates.add(missedDateStr);
          await prefs.setStringList(_expiredMissedDatesKey, expiredMissedDates);
        }
        brokenStreak = 0;
        missedDateStr = null;
        recoveryExpiresAtMs = null;
        canRecover = false;
        await _clearTemporaryRecoveryState(prefs, clearRestoredAnchor: true);
        await prefs.setBool(_streakRepairUsedKey, false);
      }
    }

    final rankMeta = rankMetaForStreak(core.currentStreak);

    return StreakState(
      currentStreak: core.currentStreak,
      lastSuccessfulDate: core.lastSuccessfulDate,
      todayMet: core.todayMet,
      todayCalories: core.todayCalories,
      brokenStreak: brokenStreak,
      missedDate: missedDateStr,
      canRecover: canRecover,
      recoveryExpiresAtMs: recoveryExpiresAtMs,
      hoursLeft: hoursLeft,
      minutesLeft: minutesLeft,
      repairUsed: repairUsed,
      repairedDates: repairedDates,
      level: rankMeta.level,
      emoji: rankMeta.emoji,
    );
  }

  static Future<void> _clearTemporaryRecoveryState(
    SharedPreferences prefs, {
    required bool clearRestoredAnchor,
  }) async {
    await prefs.setInt(_brokenStreakCountKey, 0);
    await prefs.remove(_streakBrokenAtKey);
    await prefs.remove(_missedDateKey);
    await prefs.remove(_recoveryExpiresAtKey);
    if (clearRestoredAnchor) {
      await prefs.remove(_restoredBaseKey);
      await prefs.remove(_restoredAnchorDateKey);
    }
  }

  /// Recovers the broken streak after a valid rewarded-ad callback.
  ///
  /// Authoritatively validates recovery eligibility, expiration timestamp,
  /// exact missed date, and duplicate-call safety directly against persisted
  /// SharedPreferences state — never trusts the UI alone.
  static Future<bool> recoverStreak({DateTime? now}) async {
    if (_isRecovering) return false;
    _isRecovering = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      await _migrateIfNeeded(prefs);

      final currentNow = now ?? DateTime.now();

      final int brokenStreak = prefs.getInt(_brokenStreakCountKey) ?? 0;
      final bool repairUsed = prefs.getBool(_streakRepairUsedKey) ?? false;
      final String? missedDateStr = prefs.getString(_missedDateKey);
      final int? recoveryExpiresAtMs = prefs.getInt(_recoveryExpiresAtKey);

      // 1. Validate recovery is actually pending and not already used
      if (brokenStreak <= 0 ||
          repairUsed ||
          missedDateStr == null ||
          missedDateStr.isEmpty ||
          recoveryExpiresAtMs == null) {
        return false;
      }

      // 2. Validate expiration timestamp immediately before mutating anything
      if (currentNow.millisecondsSinceEpoch >= recoveryExpiresAtMs) {
        final expired =
            List<String>.from(prefs.getStringList(_expiredMissedDatesKey) ?? []);
        if (!expired.contains(missedDateStr)) {
          expired.add(missedDateStr);
          await prefs.setStringList(_expiredMissedDatesKey, expired);
        }
        await _clearTemporaryRecoveryState(prefs, clearRestoredAnchor: true);
        await prefs.setBool(_streakRepairUsedKey, false);
        return false;
      }

      // 3. Reject duplicate repair of the same missed date
      final List<String> repairedDates =
          List<String>.from(prefs.getStringList(_repairedDatesKey) ?? []);
      if (repairedDates.contains(missedDateStr)) {
        await _clearTemporaryRecoveryState(prefs, clearRestoredAnchor: false);
        return false;
      }

      // 4. Repair the exact persisted missed date and anchor the preserved streak length
      repairedDates.add(missedDateStr);
      await prefs.setStringList(_repairedDatesKey, repairedDates);
      await prefs.setBool(_streakRepairUsedKey, true);
      await prefs.setInt(_lastActiveStreakKey, brokenStreak);
      await prefs.setString(_lastSuccessDateKey, missedDateStr);
      await prefs.setInt(_restoredBaseKey, brokenStreak);
      await prefs.setString(_restoredAnchorDateKey, missedDateStr);

      // 5. Clear temporary broken/expiry fields so recovery cannot be re-triggered
      await _clearTemporaryRecoveryState(prefs, clearRestoredAnchor: false);

      return true;
    } finally {
      _isRecovering = false;
    }
  }

  /// Get list of repaired date keys.
  static Future<List<String>> getRepairedDates() async {
    final prefs = await SharedPreferences.getInstance();
    return List<String>.from(prefs.getStringList(_repairedDatesKey) ?? []);
  }

  // ── Backward-Compatible Convenience Wrappers (Single Source of Truth) ────

  /// Synchronous streak calculation delegating to the single authoritative core.
  static int calculateStreak({
    required List<LoggedMeal> todayLogs,
    required int targetCalories,
    List<DailySummary>? history,
    List<String> repairedDates = const [],
    DateTime? now,
    int restoredBase = 0,
    String? restoredAnchorDate,
  }) {
    return _computeStreakCore(
      todayLogs: todayLogs,
      targetCalories: targetCalories,
      history: history,
      repairedDates: repairedDates,
      now: now ?? DateTime.now(),
      restoredBase: restoredBase,
      restoredAnchorDate: restoredAnchorDate,
    ).currentStreak;
  }

  /// Synchronous user rank calculation delegating to the exact same core.
  static Map<String, dynamic> calculateUserRank({
    required List<LoggedMeal> todayLogs,
    required int targetCalories,
    List<DailySummary>? history,
    List<String> repairedDates = const [],
    String langCode = 'en',
    DateTime? now,
    int restoredBase = 0,
    String? restoredAnchorDate,
  }) {
    final core = _computeStreakCore(
      todayLogs: todayLogs,
      targetCalories: targetCalories,
      history: history,
      repairedDates: repairedDates,
      now: now ?? DateTime.now(),
      restoredBase: restoredBase,
      restoredAnchorDate: restoredAnchorDate,
    );
    final meta = rankMetaForStreak(core.currentStreak);
    return {
      'streak': core.currentStreak,
      'level': meta.level,
      'title': AppTranslations.getRankTitle(meta.level, langCode),
      'emoji': meta.emoji,
      'todayMet': core.todayMet,
      'todayCalories': core.todayCalories,
      'lastSuccessfulDate': core.lastSuccessfulDate,
    };
  }
}
