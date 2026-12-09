import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/services/app_icon.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/ui/adaptive.dart';
import 'package:screenguard/widgets/usage_bar.dart';
import 'package:screenguard/widgets/app_section.dart';
import 'package:screenguard/widgets/day_chart.dart';
import 'package:screenguard/widgets/app_pie_chart.dart';
import 'package:screenguard/widgets/delta_badge.dart';
import 'package:screenguard/widgets/daily_goal_dialog.dart';
import 'package:screenguard/widgets/report_cards.dart';
import 'package:screenguard/widgets/screen_time_ring.dart';
import 'package:screenguard/utils/format.dart';
import 'package:screenguard/screens/app_detail.dart';
import 'package:screenguard/screens/day_detail_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _today = 0;
  int _yesterday = 0;
  int _last30DaysTotal = 0;
  int _idleToday = 0;
  int _focusToday = 0;
  List<Map<String, dynamic>> _perApp = [];
  List<Map<String, dynamic>> _categories = [];
  int _selectedDayTotalMs = 0;
  List<Map<String, dynamic>> _weekData = [];
  int _goal = 0;
  bool _showHint = true;
  int _untracked = 0;
  StreamSubscription? _sub;
  final ScrollController _appsScrollController = ScrollController();

  int _weekOffset = 0;
  DateTime _selectedDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    _load();
    _sub = Stream.periodic(const Duration(seconds: 10)).listen((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _appsScrollController.dispose();
    super.dispose();
  }

  void _scrollAppsBy(double delta) {
    if (!_appsScrollController.hasClients) return;
    final pos = _appsScrollController.position;
    final target = (pos.pixels + delta).clamp(0.0, pos.maxScrollExtent);
    _appsScrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  String _formatDateHeader(DateTime dt) {
    final now = DateTime.now();
    if (_isSameDay(dt, now)) return 'Today';
    final yesterday = now.subtract(const Duration(days: 1));
    if (_isSameDay(dt, yesterday)) return 'Yesterday';

    const days = ['', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const months = ['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${days[dt.weekday]}, ${months[dt.month]} ${dt.day}';
  }

  String _todaySubtitle() {
    final now = DateTime.now();
    final hour = now.hour;
    final greeting = hour < 12
        ? 'Good morning'
        : hour < 17
            ? 'Good afternoon'
            : 'Good evening';
    const days = ['', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const months = ['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '$greeting · ${days[now.weekday]}, ${months[now.month]} ${now.day}';
  }

  void _load() {
    final api = Provider.of<ScreenGuardApi>(context, listen: false);
    final perApp = api.usage.perAppForDate(_selectedDate, limit: 30);
    List<Map<String, dynamic>> cats = const [];
    int selectedDayTotal = perApp.fold<int>(
      0,
      (sum, row) => sum + ((row['t'] as num?)?.toInt() ?? 0),
    );
    try {
      final detail = api.usage.detailedReport(_selectedDate, _selectedDate);
      cats = ((detail['categories'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      final reportedTotal = (detail['totalMs'] as num?)?.toInt() ?? 0;
      if (reportedTotal > 0) selectedDayTotal = reportedTotal;
    } catch (_) {}

    setState(() {
      _today = api.usage.todayTotalMs();
      _yesterday = api.usage.yesterdayTotalMs();
      _last30DaysTotal = api.usage.last30DaysTotalMs();
      _weekData = api.usage.getWeekData(weekOffset: _weekOffset);
      _perApp = perApp;
      _categories = cats;
      _selectedDayTotalMs = selectedDayTotal;
      _idleToday = api.usage.getIdleTimeForDate(_selectedDate);
      _focusToday = api.usage.getCompletedFocusSessionsToday();
      _untracked = api.usage.recentUnknownSessions();
      _goal = api.policy.getDailyGoalMs();
    });
  }

  Future<void> _showSetGoalDialog() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (context) => DailyGoalDialog(currentGoalMs: _goal),
    );
    if (changed == true && mounted) {
      _load();
    }
  }

  Color _goalColor(BuildContext context) {
    final palette = AppPalette.of(context);
    if (_goal <= 0) return Theme.of(context).colorScheme.primary;
    final ratio = _today / _goal;
    if (ratio >= 1) return palette.danger;
    if (ratio >= 0.85) return palette.warning;
    return Theme.of(context).colorScheme.primary;
  }

  @override
  Widget build(BuildContext context) {
    final isTodaySelected = _isSameDay(_selectedDate, DateTime.now());
    final friendlyDate = _formatDateHeader(_selectedDate);
    final palette = AppPalette.of(context);

    return AppScrollView(
      onRefresh: () async => _load(),
      header: AppPageHeader(
        title: 'Today',
        subtitle: _todaySubtitle(),
      ),
      children: [
        const SizedBox(height: AppSpacing.xl),

        // ── Screen time hero ────────────────────────────────────────────────
        AppSectionCard(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 620;
              final ring = ScreenTimeRing(
                progress: _goal > 0 ? _today / _goal : 0,
                value: formatDuration(_today),
                caption: _goal > 0 ? 'of ${formatDuration(_goal)} goal' : 'today',
                color: _goalColor(context),
                size: wide ? 196 : 168,
                strokeWidth: wide ? 14 : 12,
              );

              final details = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Screen time',
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _showSetGoalDialog,
                        icon: const Icon(Icons.flag_outlined, size: 15),
                        label: Text(
                          _goal > 0 ? 'Edit goal' : 'Set daily goal',
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.xs,
                          ),
                          textStyle: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      DeltaBadge(current: _today, previous: _yesterday),
                      if (_goal > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest
                                .withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                          child: Text(
                            _today >= _goal
                                ? '${formatDuration(_today - _goal)} over goal'
                                : '${formatDuration(_goal - _today)} left today',
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ),
                    ],
                  ),
                  if (_goal > 0) ...[
                    const SizedBox(height: AppSpacing.lg),
                    UsageBar(usedMs: _today, goalMs: _goal),
                  ] else ...[
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      'Set a daily goal to see how close you are to your limit.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                            height: 1.4,
                          ),
                    ),
                  ],
                ],
              );

              if (!wide) {
                return Column(
                  children: [
                    ring,
                    const SizedBox(height: AppSpacing.xl),
                    Align(alignment: Alignment.centerLeft, child: details),
                  ],
                );
              }
              return Row(
                children: [
                  ring,
                  const SizedBox(width: AppSpacing.xxl),
                  Expanded(child: details),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: AppSpacing.lg),

        // ── Secondary metrics ───────────────────────────────────────────────
        AppSectionCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.lg,
          ),
          child: Wrap(
            spacing: AppSpacing.xxl,
            runSpacing: AppSpacing.lg,
            children: [
              AppStatTile(
                icon: Icons.calendar_month_rounded,
                label: 'Past 30 days',
                value: formatDuration(_last30DaysTotal),
              ),
              AppStatTile(
                icon: Icons.analytics_outlined,
                label: 'Daily average',
                value: formatDuration(_last30DaysTotal ~/ 30),
              ),
              AppStatTile(
                icon: Icons.center_focus_strong_rounded,
                label: 'Focus sessions today',
                value: '$_focusToday',
                accent: palette.success,
              ),
              AppStatTile(
                icon: Icons.timer_off_outlined,
                label: 'Idle today',
                value: formatDuration(_idleToday),
                accent: palette.idle,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),

        // ── Weekly chart + app share ────────────────────────────────────────
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth > 900;
            final chart = _buildWeeklyChartCard();
            final share = _buildAppShareCard();
            if (!isWide) {
              return Column(
                children: [
                  chart,
                  const SizedBox(height: AppSpacing.lg),
                  share,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 4, child: chart),
                const SizedBox(width: AppSpacing.lg),
                Expanded(flex: 3, child: share),
              ],
            );
          },
        ),

        if (_showHint && _untracked > 0) ...[
          const SizedBox(height: AppSpacing.lg),
          AppInfoBanner(
            title: "Some apps aren't being tracked",
            message:
                'They show up as "unknown". Quit & reopen those apps (or log out/in), '
                "then they'll be identified by name.",
            icon: Icons.help_outline_rounded,
            action: TextButton(
              onPressed: () => setState(() => _showHint = false),
              child: const Text('Got it'),
            ),
          ),
        ],

        const SizedBox(height: AppSpacing.xl),

        if (_categories.isNotEmpty && _selectedDayTotalMs > 0) ...[
          _buildCategoryStripCard(friendlyDate),
          const SizedBox(height: AppSpacing.lg),
        ],

        // ── Most used apps (horizontal icon+name grid, no layout toggle) ──
        AppSectionHeader(
          title: 'Most used apps',
          subtitle: friendlyDate,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xs,
            AppSpacing.sm,
            AppSpacing.xs,
            AppSpacing.sm,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isTodaySelected) ...[
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _selectedDate = DateTime.now();
                      _weekOffset = 0;
                    });
                    _load();
                  },
                  icon: const Icon(Icons.today, size: 18),
                  label: const Text('Back to Today'),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              if (_perApp.isNotEmpty) ...[
                IconButton.outlined(
                  tooltip: 'Previous apps',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _scrollAppsBy(-260),
                  icon: const Icon(Icons.chevron_left_rounded, size: 18),
                ),
                const SizedBox(width: AppSpacing.xs),
                IconButton.outlined(
                  tooltip: 'More apps',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _scrollAppsBy(260),
                  icon: const Icon(Icons.chevron_right_rounded, size: 18),
                ),
              ],
            ],
          ),
        ),
        AppSectionCard(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: _perApp.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Center(
                    child: Text(
                      'No app usage recorded for $friendlyDate.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                )
              : SizedBox(
                  height: 248,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(
                      dragDevices: {
                        PointerDeviceKind.touch,
                        PointerDeviceKind.mouse,
                        PointerDeviceKind.trackpad,
                      },
                    ),
                    child: GridView.builder(
                      controller: _appsScrollController,
                      scrollDirection: Axis.horizontal,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: AppSpacing.sm,
                        crossAxisSpacing: AppSpacing.sm,
                        mainAxisExtent: 228,
                      ),
                      itemCount: _perApp.length,
                      itemBuilder: (context, i) {
                        final a = _perApp[i];
                        final appId = a['app'] as String;
                        final appName =
                            a['app_name'] as String? ?? appId;
                        final ms = (a['t'] as int?) ?? 0;
                        return _TodayAppGridTile(
                          app: appId,
                          name: appName,
                          durationLabel: formatDuration(ms),
                          accent: palette.colorAt(i),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => AppDetailScreen(
                                app: appId,
                                name: appName,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }

  Widget _buildWeeklyChartCard() {
    final weekTitle = _weekOffset == 0
        ? 'This Week'
        : (_weekOffset == 1 ? 'Last Week' : '$_weekOffset Weeks Ago');

    return AppSectionCard(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                weekTitle,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 22),
                    tooltip: 'Previous Week',
                    onPressed: () {
                      setState(() {
                        _weekOffset += 1;
                      });
                      _load();
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, size: 22),
                    tooltip: 'Next Week',
                    onPressed: _weekOffset > 0
                        ? () {
                            setState(() {
                              _weekOffset -= 1;
                            });
                            _load();
                          }
                        : null,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            height: 190,
            child: DayChart(
              data: _weekData,
              selectedDate: _selectedDate,
              onDaySelected: (dt) {
                setState(() {
                  _selectedDate = dt;
                });
                _load();
              },
            ),
          ),
        ],
      ),
    );
  }

  void _openDayDetail() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DayDetailScreen(date: _selectedDate),
      ),
    );
  }

  Widget _buildAppShareCard() {
    return AppSectionCard(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'App Share',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      '${_formatDateHeader(_selectedDate)} · Tap chart for breakdown',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'View day & category breakdown',
                onPressed: _openDayDetail,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          AppPieChart(
            perApp: _perApp,
            idleMs: _idleToday,
            onTap: _openDayDetail,
          ),
          const SizedBox(height: AppSpacing.md),
          _buildActiveIdleBreakdownRow(),
        ],
      ),
    );
  }

  Widget _buildActiveIdleBreakdownRow() {
    final palette = AppPalette.of(context);
    final activeMs = _perApp.fold<int>(0, (sum, a) => sum + ((a['t'] as int?) ?? 0));
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context)
            .colorScheme
            .surfaceContainerHighest
            .withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Active: ${formatDuration(activeMs)}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: palette.idle,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Idle: ${formatDuration(_idleToday)}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryStripCard(String friendlyDate) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = AppPalette.of(context);
    final top = _categories.first;
    final topName = (top['category'] as String?) ?? 'Other';
    final topMs = (top['t'] as num?)?.toInt() ?? 0;
    final catSum = _categories.fold<int>(
      0,
      (sum, row) => sum + ((row['t'] as num?)?.toInt() ?? 0),
    );
    final denom = math.max(catSum, _selectedDayTotalMs);
    final topPct = denom > 0 ? ((topMs / denom) * 100).round() : 0;

    return AppSectionCard(
      onTap: _openDayDetail,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: palette.colorAt(0).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(
                  iconForAppCategory(topName),
                  size: 18,
                  color: palette.colorAt(0),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TOP CATEGORY · ${friendlyDate.toUpperCase()}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      topName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Text(
                '${formatDuration(topMs)} ($topPct%)',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: palette.colorAt(0),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: SizedBox(
              height: 10,
              child: Row(
                children: [
                  for (var i = 0; i < _categories.length; i++)
                    if (((_categories[i]['t'] as num?)?.toInt() ?? 0) > 0) ...[
                      if (i > 0) const SizedBox(width: 2),
                      Expanded(
                        flex: math.max(
                          1,
                          ((_categories[i]['t'] as num?)?.toInt() ?? 0) ~/ 1000,
                        ),
                        child: Container(color: palette.colorAt(i)),
                      ),
                    ],
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            children: [
              for (var i = 0; i < _categories.length && i < 4; i++)
                if (((_categories[i]['t'] as num?)?.toInt() ?? 0) > 0)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: palette.colorAt(i),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${_categories[i]['category']} '
                        '${denom > 0 ? ((((_categories[i]['t'] as num?)?.toInt() ?? 0) / denom) * 100).round() : 0}%',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TodayAppGridTile extends StatelessWidget {
  const _TodayAppGridTile({
    required this.app,
    required this.name,
    required this.durationLabel,
    required this.accent,
    required this.onTap,
  });

  final String app;
  final String name;
  final String durationLabel;
  final Color accent;
  final VoidCallback onTap;

  Widget _appImage(BuildContext context, String? path) {
    Widget letter() => Center(
          child: Text(
            name.isNotEmpty ? name[0].toUpperCase() : '?',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: accent,
            ),
          ),
        );
    if (path == null) return letter();
    if (AppIconService.isSvg(path)) {
      return SvgPicture.file(
        File(path),
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => letter(),
      );
    }
    return Image.file(
      File(path),
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => letter(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final path = AppIconService.resolve(app);

    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                padding: const EdgeInsets.all(AppSpacing.xs),
                child: _appImage(context, path),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      durationLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
