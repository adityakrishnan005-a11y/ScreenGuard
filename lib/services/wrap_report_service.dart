import 'package:screenguard/api/policy_api.dart';
import 'package:screenguard/api/usage_api.dart';
import 'package:screenguard/services/notification_service.dart';

/// Descriptor for one install-anchored 7-day periodic report (`7-Day Wrap`).
class WrapCycle {
  const WrapCycle({
    required this.number,
    required this.from,
    required this.to,
    required this.isComplete,
  });

  final int number;
  final DateTime from;
  final DateTime to;
  final bool isComplete;

  String get shortRangeLabel {
    const months = [
      '',
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[from.month]} ${from.day} – ${months[to.month]} ${to.day}';
  }
}

/// Computes install-anchored 7-day cycles and triggers desktop notifications
/// when each 7-day cycle completes.
class WrapReportService {
  static const int cycleLengthDays = 7;
  static const String settingLastNotified = 'last_notified_wrap_cycle';

  /// All 7-day cycles starting from the local calendar day of [installMs] up
  /// through [referenceNow] (including the currently accumulating cycle if at
  /// least 1 cycle boundary is reached, plus all completed cycles).
  static List<WrapCycle> buildCycles({
    required int installMs,
    DateTime? referenceNow,
  }) {
    final now = referenceNow ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rawInstall = DateTime.fromMillisecondsSinceEpoch(installMs);
    final installDay =
        DateTime(rawInstall.year, rawInstall.month, rawInstall.day);

    final totalDaysElapsed = today.difference(installDay).inDays;
    if (totalDaysElapsed < 0) return const [];

    final completedCount = totalDaysElapsed ~/ cycleLengthDays;
    final totalCycles = completedCount + 1;
    final cycles = <WrapCycle>[];
    for (var n = 1; n <= totalCycles; n++) {
      final from = installDay.add(Duration(days: (n - 1) * cycleLengthDays));
      final to = from.add(const Duration(days: cycleLengthDays - 1));
      final isComplete = today.difference(to).inDays >= 1;
      cycles.add(
        WrapCycle(
          number: n,
          from: from,
          to: to,
          isComplete: isComplete,
        ),
      );
    }
    return cycles;
  }

  /// Checks whether a new 7-day cycle has finished since the last notification
  /// and sends a clickable desktop notification opening `7-Day Wrap #<n>`.
  static Future<int?> checkAndNotifyIfCompleted({
    required UsageApi usage,
    required PolicyApi policy,
    DateTime? nowOverride,
    Future<void> Function({
      required int cycleNumber,
      required WrapCycle cycle,
    })? onNotifyOverride,
  }) async {
    try {
      final installMs = usage.getInstallMs();
      final cycles = buildCycles(installMs: installMs, referenceNow: nowOverride);
      final completed = cycles.where((c) => c.isComplete).toList();
      if (completed.isEmpty) return null;

      final latest = completed.last;
      final lastNotified =
          int.tryParse(policy.getSetting(settingLastNotified, defaultValue: '0')) ??
              0;
      if (latest.number <= lastNotified) return null;

      if (onNotifyOverride != null) {
        await onNotifyOverride(cycleNumber: latest.number, cycle: latest);
      } else {
        final gui = NotificationService.findGuiBinary();
        final escaped = gui.replaceAll("'", "'\\''");
        await NotificationService.show(
          policy: policy,
          eventKey: 'weekly_wrap',
          title: 'Your 7-Day Wrap #${latest.number} is ready',
          body:
              'Screen highlights for ${latest.shortRangeLabel}. Click to open your Wrap report.',
          timeoutMs: 12000,
          actionLabel: 'Open Wrap',
          actionCommand: "'$escaped' --open-wrap=${latest.number}",
        );
      }

      policy.setSetting(settingLastNotified, '${latest.number}');
      return latest.number;
    } catch (_) {
      return null;
    }
  }
}
