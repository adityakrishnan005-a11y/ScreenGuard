import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:screenguard/screens/app_detail.dart';
import 'package:screenguard/screens/day_detail_screen.dart';
import 'package:screenguard/screens/wrap_report_screen.dart';
import 'package:screenguard/services/app_icon.dart';
import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/ui/adaptive.dart';
import 'package:screenguard/utils/format.dart';
import 'package:screenguard/widgets/app_list.dart';
import 'package:screenguard/widgets/app_section.dart';
import 'package:screenguard/widgets/day_chart.dart';
import 'package:screenguard/widgets/delta_badge.dart';
import 'package:screenguard/widgets/report_cards.dart';

/// Samsung Digital Wellbeing-style trends screen: a rolling summary, a daily
/// bar chart and the most-used apps for the selected period.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  int _periodIndex = 0; // 0 = week, 1 = 30 days

  List<Map<String, dynamic>> _daily = [];
  List<Map<String, dynamic>> _perApp = [];
  List<Map<String, dynamic>> _categories = [];
  Map<String, dynamic> _timeOfDay = const {};
  int _total = 0;
  int _previousTotalMs = 0;
  int _idleMs = 0;
  int _focusSessions = 0;
  int _focusMinutes = 0;
  int _appSwitches = 0;
  int _unlockCount = 0;
  int _goal = 0;
  String? _selectedCategory;
  StreamSubscription? _sub;

  int get _days => _periodIndex == 0 ? 7 : 30;
  String get _periodLabel => _periodIndex == 0 ? 'Last 7 days' : 'Last 30 days';

  @override
  void initState() {
    super.initState();
    _load();
    _sub = Stream.periodic(const Duration(seconds: 30)).listen((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _load() {
    final api = Provider.of<ScreenGuardApi>(context, listen: false);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final from = today.subtract(Duration(days: _days - 1));

    final daily = api.usage.dailyTotals(days: _days);
    final goal = api.policy.getDailyGoalMs();

    Map<String, dynamic>? detail;
    try {
      detail = api.usage.detailedReport(from, today);
    } catch (_) {
      detail = null;
    }

    if (detail != null) {
      final rawApps = ((detail['apps'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      final rawCats = ((detail['categories'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      final rawTod = detail['timeOfDay'] is Map
          ? (detail['timeOfDay'] as Map).cast<String, dynamic>()
          : const <String, dynamic>{};

      setState(() {
        _daily = daily;
        _total = (detail!['totalMs'] as num?)?.toInt() ?? 0;
        _previousTotalMs = (detail['previousTotalMs'] as num?)?.toInt() ?? 0;
        _idleMs = (detail['idleMs'] as num?)?.toInt() ?? 0;
        _focusSessions = (detail['focusSessions'] as num?)?.toInt() ?? 0;
        _focusMinutes = (detail['focusMinutes'] as num?)?.toInt() ?? 0;
        _appSwitches = (detail['appSwitches'] as num?)?.toInt() ?? 0;
        _unlockCount = (detail['unlockCount'] as num?)?.toInt() ?? 0;
        _perApp = rawApps;
        _categories = rawCats;
        _timeOfDay = rawTod;
        if (_selectedCategory != null &&
            !_categories.any((c) => c['category'] == _selectedCategory)) {
          _selectedCategory = null;
        }
        _goal = goal;
      });
      return;
    }

    setState(() {
      _daily = daily;
      _total = api.usage.totalForRange(from, today);
      _previousTotalMs = 0;
      _idleMs = 0;
      _perApp = api.usage.perAppForRange(from, today, limit: 20);
      _categories = const [];
      _timeOfDay = const {};
      _focusSessions = api.usage.completedFocusSessionsInRange(from, today);
      _focusMinutes = 0;
      _appSwitches = 0;
      _unlockCount = 0;
      _selectedCategory = null;
      _goal = goal;
    });
  }

  String _formatAppName(String appId, String? rawName) {
    if (rawName != null && rawName.trim().isNotEmpty && rawName != appId) {
      return rawName.trim();
    }
    return appId;
  }

  ({int weekdayAvg, int weekendAvg, DateTime? lightestDay, int lightestMs})
      _dayBreakdownStats() {
    var weekdayTotal = 0;
    var weekdayCount = 0;
    var weekendTotal = 0;
    var weekendCount = 0;
    DateTime? lightestDay;
    var lightestMs = 1 << 50;

    for (final row in _daily) {
      final rawDate = row['date'];
      final dt = rawDate is DateTime
          ? rawDate
          : (rawDate is String ? DateTime.tryParse(rawDate) : null);
      final ms = (row['t'] as num?)?.toInt() ?? 0;
      if (dt == null) continue;
      if (dt.weekday >= DateTime.monday && dt.weekday <= DateTime.friday) {
        weekdayTotal += ms;
        weekdayCount++;
      } else {
        weekendTotal += ms;
        weekendCount++;
      }
      if (ms > 0 && ms < lightestMs) {
        lightestMs = ms;
        lightestDay = dt;
      }
    }

    return (
      weekdayAvg: weekdayCount > 0 ? weekdayTotal ~/ weekdayCount : 0,
      weekendAvg: weekendCount > 0 ? weekendTotal ~/ weekendCount : 0,
      lightestDay: lightestDay,
      lightestMs: lightestDay == null ? 0 : lightestMs,
    );
  }

  void _setPeriod(int index) {
    if (index == _periodIndex) return;
    setState(() {
      _periodIndex = index;
      _selectedCategory = null;
    });
    _load();
  }

  DateTime? get _bestDay {
    if (_daily.isEmpty) return null;
    Map<String, dynamic>? best;
    for (final day in _daily) {
      final value = (day['t'] as int?) ?? 0;
      if (value <= 0) continue;
      if (best == null || value > ((best['t'] as int?) ?? 0)) best = day;
    }
    return best?['date'] as DateTime?;
  }

  int get _bestDayMs {
    var best = 0;
    for (final day in _daily) {
      final value = (day['t'] as int?) ?? 0;
      if (value > best) best = value;
    }
    return best;
  }

  int get _activeDays => _daily.where((d) => ((d['t'] as int?) ?? 0) > 0).length;

  int get _daysWithinGoal {
    if (_goal <= 0) return 0;
    // Days with no computer use count as within the daily goal too.
    return _daily
        .where((d) => ((d['t'] as int?) ?? 0) <= _goal)
        .length;
  }

  String _shortDate(DateTime? date) {
    if (date == null) return '—';
    const months = ['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[date.month]} ${date.day}';
  }

  @override
  Widget build(BuildContext context) {
    final average = _total ~/ _days;
    final dayStats = _dayBreakdownStats();
    final visibleApps = _selectedCategory == null
        ? _perApp
        : _perApp
            .where((app) => app['category'] == _selectedCategory)
            .toList();
    final maxApp =
        visibleApps.isEmpty ? 0 : ((visibleApps.first['t'] as int?) ?? 0);
    final palette = AppPalette.of(context);
    final comparisonLabel = _periodIndex == 0 ? 'vs prev 7d' : 'vs prev 30d';
    final focusSubtitle = _focusMinutes > 0
        ? '${formatDuration(_focusMinutes * 60000)} · $_focusSessions sessions'
        : '$_focusSessions completed';

    return AppScrollView(
      onRefresh: () async => _load(),
      header: AppPageHeader(
        title: 'Reports',
        subtitle: 'Trends for the ${_periodLabel.toLowerCase()}',
        actions: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 0, label: Text('Week')),
                  ButtonSegment(value: 1, label: Text('30 days')),
                ],
                selected: {_periodIndex},
                onSelectionChanged: (selection) => _setPeriod(selection.first),
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                  ),
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const WrapReportScreen(),
                  ),
                ),
                icon: const Icon(Icons.auto_graph_rounded, size: 18),
                label: const Text('7-Day Wrap'),
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      children: [
        const SizedBox(height: AppSpacing.xl),

        // ── Summary ────────────────────────────────────────────────────────
        AppSectionCard(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _periodLabel.toUpperCase(),
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    letterSpacing: 0.9,
                                    fontWeight: FontWeight.w700,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          '${formatDuration(average)} / day',
                          style: Theme.of(context)
                              .textTheme
                              .headlineMedium
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.5,
                              ),
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          _idleMs > 0
                              ? 'Total ${formatDuration(_total)} active · ${formatDuration(_idleMs)} away'
                              : 'Total ${formatDuration(_total)} across $_activeDays active ${_activeDays == 1 ? 'day' : 'days'}',
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                        ),
                      ],
                    ),
                  ),
                  DeltaBadge(
                    current: _total,
                    previous: _previousTotalMs,
                    comparison: comparisonLabel,
                  ),
                ],
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                child: Divider(),
              ),
              Wrap(
                spacing: AppSpacing.xl,
                runSpacing: AppSpacing.md,
                children: [
                  AppStatTile(
                    icon: Icons.trending_up_rounded,
                    label: 'Busiest day',
                    value: _bestDayMs > 0
                        ? '${_shortDate(_bestDay)} · ${formatDuration(_bestDayMs)}'
                        : '—',
                    accent: palette.warning,
                  ),
                  if (dayStats.lightestDay != null &&
                      dayStats.lightestDay != _bestDay)
                    AppStatTile(
                      icon: Icons.trending_down_rounded,
                      label: 'Lightest day',
                      value:
                          '${_shortDate(dayStats.lightestDay!)} · ${formatDuration(dayStats.lightestMs)}',
                      accent: palette.success,
                    ),
                  AppStatTile(
                    icon: Icons.center_focus_strong_rounded,
                    label: 'Focus time',
                    value: focusSubtitle,
                    accent: palette.success,
                  ),
                  AppStatTile(
                    icon: Icons.swap_horiz_rounded,
                    label: 'App switches',
                    value: '$_appSwitches',
                    accent: palette.chartBar,
                  ),
                  if (_unlockCount > 0)
                    AppStatTile(
                      icon: Icons.lock_open_rounded,
                      label: 'Unlocks & wakes',
                      value: '$_unlockCount',
                      accent: palette.colorAt(1),
                    ),
                  if (dayStats.weekdayAvg > 0 || dayStats.weekendAvg > 0)
                    AppStatTile(
                      icon: Icons.date_range_rounded,
                      label: 'Weekday / Weekend',
                      value:
                          '${formatDuration(dayStats.weekdayAvg)} / ${formatDuration(dayStats.weekendAvg)}',
                      accent: palette.colorAt(0),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),

        // ── Category breakdown ─────────────────────────────────────────────
        ReportCategoryCard(
          categories: _categories,
          totalMs: _total,
          selectedCategory: _selectedCategory,
          onSelectCategory: (cat) => setState(() => _selectedCategory = cat),
          formatAppName: _formatAppName,
        ),
        const SizedBox(height: AppSpacing.lg),

        // ── Chart ──────────────────────────────────────────────────────────
        AppSectionCard(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Daily screen time',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          '$_activeDays active ${_activeDays == 1 ? 'day' : 'days'} out of $_days · Double-tap a bar for details',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    formatDuration(_total),
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              SizedBox(
                height: 220,
                child: DayChart(
                  data: _daily,
                  onDayDoubleTapped: (date) => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DayDetailScreen(date: date),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),

        // ── Time of day ───────────────────────────────────────────────────
        ReportTimeOfDayCard(timeOfDay: _timeOfDay),
        const SizedBox(height: AppSpacing.lg),

        // ── Goal adherence ────────────────────────────────────────────────
        if (_goal > 0) ...[
          _GoalAdherenceCard(
            goalMs: _goal,
            daysWithinGoal: _daysWithinGoal,
            totalDays: _daily.length,
          ),
          const SizedBox(height: AppSpacing.lg),
        ],

        // ── Top apps ──────────────────────────────────────────────────────
        AppSectionHeader(
          title: _selectedCategory == null
              ? 'Most used apps'
              : '$_selectedCategory apps',
          subtitle: _selectedCategory == null
              ? '$_periodLabel · Tap a category above to filter'
              : '$_periodLabel · ${visibleApps.length} shown',
          trailing: _selectedCategory == null
              ? null
              : TextButton(
                  onPressed: () => setState(() => _selectedCategory = null),
                  child: const Text('Show all'),
                ),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xs,
            AppSpacing.sm,
            AppSpacing.xs,
            AppSpacing.sm,
          ),
        ),
        AppSectionCard(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: visibleApps.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Center(
                    child: Text(
                      'No app usage recorded for this period.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0; i < visibleApps.length; i++) ...[
                      AppListTile(
                        name: _formatAppName(
                          visibleApps[i]['app'] as String,
                          visibleApps[i]['app_name'] as String?,
                        ),
                        category: visibleApps[i]['category'] as String?,
                        ms: (visibleApps[i]['t'] as int?) ?? 0,
                        maxMs: maxApp,
                        color: palette.colorAt(i),
                        iconPath: AppIconService.resolve(
                            visibleApps[i]['app'] as String),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => AppDetailScreen(
                              app: visibleApps[i]['app'] as String,
                              name: _formatAppName(
                                visibleApps[i]['app'] as String,
                                visibleApps[i]['app_name'] as String?,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (i != visibleApps.length - 1)
                        const Divider(
                            indent: AppSpacing.lg, endIndent: AppSpacing.lg),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: AppSpacing.lg),
        const AppInfoBanner(
          icon: Icons.lock_outline_rounded,
          message:
              'Reports are calculated from the sessions stored on this computer only. '
              'Idle time is excluded from the totals above.',
        ),
      ],
    );
  }
}

class _GoalAdherenceCard extends StatelessWidget {
  const _GoalAdherenceCard({
    required this.goalMs,
    required this.daysWithinGoal,
    required this.totalDays,
  });

  final int goalMs;
  final int daysWithinGoal;
  final int totalDays;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final ratio = totalDays == 0 ? 0.0 : daysWithinGoal / totalDays;

    return AppSectionCard(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: palette.success.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Icon(Icons.flag_rounded, color: palette.success),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Days within your daily goal',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: AppSpacing.sm),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  child: LinearProgressIndicator(
                    value: ratio.clamp(0.0, 1.0),
                    minHeight: 8,
                    color: palette.success,
                    backgroundColor: palette.success.withValues(alpha: 0.12),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  '$daysWithinGoal of $totalDays days under ${formatDuration(goalMs)}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  'Days with no computer use count as within goal.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
