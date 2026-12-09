import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/utils/format.dart';
import 'package:screenguard/widgets/app_section.dart';

/// Maps a Digital Wellbeing app category label to a representative icon.
IconData iconForAppCategory(String category) {
  switch (category) {
    case 'Productivity & Work':
      return Icons.work_outline_rounded;
    case 'Browsers & Web':
      return Icons.public_rounded;
    case 'Communication & Social':
      return Icons.forum_outlined;
    case 'Media & Entertainment':
      return Icons.play_circle_outline_rounded;
    case 'Games':
      return Icons.sports_esports_outlined;
    case 'Reading & Reference':
      return Icons.menu_book_outlined;
    case 'Utilities & System':
      return Icons.tune_rounded;
    default:
      return Icons.apps_rounded;
  }
}

/// Proportional multi-category breakdown modeled on Android Digital Wellbeing.
///
/// Tapping any category filters the Most Used Apps section below.
class ReportCategoryCard extends StatelessWidget {
  const ReportCategoryCard({
    super.key,
    required this.categories,
    required this.totalMs,
    required this.selectedCategory,
    required this.onSelectCategory,
    required this.formatAppName,
    this.topSummary,
    this.barHeight = 10,
  });

  final List<Map<String, dynamic>> categories;
  final int totalMs;
  final String? selectedCategory;
  final ValueChanged<String?> onSelectCategory;
  final String Function(String appId, String? rawName) formatAppName;
  final Widget? topSummary;
  final double barHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    final catSum = categories.fold<int>(
      0,
      (sum, row) => sum + ((row['t'] as num?)?.toInt() ?? 0),
    );
    final denom = math.max(catSum, totalMs);

    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (topSummary != null) ...[
            topSummary!,
            const SizedBox(height: AppSpacing.md),
          ],
          AppSectionHeader(
            title: 'By category',
            subtitle: 'Grouped from Linux desktop categories',
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            trailing: selectedCategory == null
                ? null
                : TextButton.icon(
                    onPressed: () => onSelectCategory(null),
                    icon: const Icon(Icons.close_rounded, size: 16),
                    label: const Text('Clear filter'),
                  ),
          ),
          if (categories.isEmpty || denom <= 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
              child: Text(
                'Not enough usage data in this period yet.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: SizedBox(
                height: barHeight,
                child: Row(
                  children: [
                    for (var i = 0; i < categories.length; i++)
                      if (((categories[i]['t'] as num?)?.toInt() ?? 0) > 0) ...[
                        if (i > 0) const SizedBox(width: 2),
                        Expanded(
                          flex: math.max(
                            1,
                            ((categories[i]['t'] as num?)?.toInt() ?? 0) ~/ 1000,
                          ),
                          child: Container(color: palette.colorAt(i)),
                        ),
                      ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            for (var i = 0; i < categories.length; i++)
              _CategoryRow(
                data: categories[i],
                color: palette.colorAt(i),
                totalMs: denom,
                selected: selectedCategory == categories[i]['category'],
                onTap: () {
                  final cat = categories[i]['category'] as String? ?? 'Other';
                  onSelectCategory(selectedCategory == cat ? null : cat);
                },
                formatAppName: formatAppName,
              ),
          ],
        ],
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.data,
    required this.color,
    required this.totalMs,
    required this.selected,
    required this.onTap,
    required this.formatAppName,
  });

  final Map<String, dynamic> data;
  final Color color;
  final int totalMs;
  final bool selected;
  final VoidCallback onTap;
  final String Function(String appId, String? rawName) formatAppName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final category = (data['category'] as String?) ?? 'Other';
    final ms = (data['t'] as num?)?.toInt() ?? 0;
    final appCount = (data['appCount'] as num?)?.toInt() ?? 0;
    final topRaw = (data['topApps'] as List?) ?? const [];
    final pct = totalMs > 0 ? ((ms / totalMs) * 100).round() : 0;
    final ratio = totalMs > 0 ? (ms / totalMs).clamp(0.0, 1.0) : 0.0;

    final topPreview = topRaw
        .whereType<Map>()
        .map((m) => formatAppName(
              (m['app'] as String?) ?? '',
              m['app_name'] as String?,
            ))
        .where((s) => s.isNotEmpty)
        .take(3)
        .join(', ');

    final appCountLabel = appCount == 1 ? '1 app' : '$appCount apps';
    final subLine = topPreview.isEmpty
        ? appCountLabel
        : '$appCountLabel • $topPreview';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpacing.xs),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.10) : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: selected
              ? Border.all(color: color.withValues(alpha: 0.45))
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Icon(
                    iconForAppCategory(category),
                    size: 18,
                    color: color,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        category,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        subLine,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatDuration(ms),
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '$pct%',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 5,
                color: color,
                backgroundColor: color.withValues(alpha: 0.12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Time-of-day usage distribution (Morning, Afternoon, Evening, Night).
class ReportTimeOfDayCard extends StatelessWidget {
  const ReportTimeOfDayCard({
    super.key,
    required this.timeOfDay,
  });

  final Map<String, dynamic> timeOfDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    final morningMs = (timeOfDay['morningMs'] as num?)?.toInt() ?? 0;
    final afternoonMs = (timeOfDay['afternoonMs'] as num?)?.toInt() ?? 0;
    final eveningMs = (timeOfDay['eveningMs'] as num?)?.toInt() ?? 0;
    final nightMs = (timeOfDay['nightMs'] as num?)?.toInt() ?? 0;
    final total = morningMs + afternoonMs + eveningMs + nightMs;

    final buckets = [
      (
        label: 'Morning',
        window: '06:00–12:00',
        ms: morningMs,
        icon: Icons.wb_sunny_outlined,
        color: palette.warning,
      ),
      (
        label: 'Afternoon',
        window: '12:00–18:00',
        ms: afternoonMs,
        icon: Icons.light_mode_outlined,
        color: palette.chartBar,
      ),
      (
        label: 'Evening',
        window: '18:00–23:00',
        ms: eveningMs,
        icon: Icons.nights_stay_outlined,
        color: palette.colorAt(1),
      ),
      (
        label: 'Night',
        window: '23:00–06:00',
        ms: nightMs,
        icon: Icons.bedtime_outlined,
        color: palette.idle,
      ),
    ];

    final peak = buckets.reduce((a, b) => b.ms > a.ms ? b : a);
    final peakPct = total > 0 ? ((peak.ms / total) * 100).round() : 0;

    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            title: 'Time of day',
            subtitle: total > 0
                ? 'Peak usage in ${peak.label.toLowerCase()} ($peakPct%)'
                : 'When your screen time happens',
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
          ),
          for (final bucket in buckets) ...[
            Row(
              children: [
                Icon(bucket.icon, size: 18, color: bucket.color),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    '${bucket.label}  ',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  bucket.window,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                SizedBox(
                  width: 72,
                  child: Text(
                    total > 0
                        ? '${formatDuration(bucket.ms)} (${((bucket.ms / total) * 100).round()}%)'
                        : formatDuration(bucket.ms),
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: LinearProgressIndicator(
                value: total > 0 ? (bucket.ms / total).clamp(0.0, 1.0) : 0.0,
                minHeight: 6,
                color: bucket.color,
                backgroundColor: bucket.color.withValues(alpha: 0.12),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ),
    );
  }
}
