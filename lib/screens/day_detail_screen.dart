import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/screens/app_detail.dart';
import 'package:screenguard/services/app_icon.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/utils/format.dart';
import 'package:screenguard/widgets/app_list.dart';
import 'package:screenguard/widgets/app_section.dart';
import 'package:screenguard/widgets/delta_badge.dart';
import 'package:screenguard/widgets/report_cards.dart';

/// Detailed single-day breakdown pushed from the Today pie chart or a
/// double-tapped bar in the Reports chart.
class DayDetailScreen extends StatefulWidget {
  const DayDetailScreen({super.key, required this.date});

  final DateTime date;

  @override
  State<DayDetailScreen> createState() => _DayDetailScreenState();
}

class _DayDetailScreenState extends State<DayDetailScreen> {
  int _totalMs = 0;
  int _previousTotalMs = 0;
  int _idleMs = 0;
  int _appSwitches = 0;
  int _unlockCount = 0;
  int _focusSessions = 0;
  int _focusMinutes = 0;
  int _goalMs = 0;
  List<Map<String, dynamic>> _categories = const [];
  List<Map<String, dynamic>> _apps = const [];
  String? _selectedCategory;
  StreamSubscription? _sub;

  DateTime get _day => DateTime(widget.date.year, widget.date.month, widget.date.day);

  bool get _isToday {
    final now = DateTime.now();
    return _day.year == now.year &&
        _day.month == now.month &&
        _day.day == now.day;
  }

  @override
  void initState() {
    super.initState();
    _load();
    if (_isToday) {
      _sub = Stream.periodic(const Duration(seconds: 30)).listen((_) {
        if (mounted) _load();
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _load() {
    final api = Provider.of<ScreenGuardApi>(context, listen: false);
    final goal = api.policy.getDailyGoalMs();

    Map<String, dynamic>? detail;
    try {
      detail = api.usage.detailedReport(_day, _day);
    } catch (_) {
      detail = null;
    }

    if (detail != null) {
      final apps = ((detail['apps'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      final cats = ((detail['categories'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      setState(() {
        _totalMs = (detail!['totalMs'] as num?)?.toInt() ?? 0;
        _previousTotalMs = (detail['previousTotalMs'] as num?)?.toInt() ?? 0;
        _idleMs = (detail['idleMs'] as num?)?.toInt() ?? 0;
        _appSwitches = (detail['appSwitches'] as num?)?.toInt() ?? 0;
        _unlockCount = (detail['unlockCount'] as num?)?.toInt() ?? 0;
        _focusSessions = (detail['focusSessions'] as num?)?.toInt() ?? 0;
        _focusMinutes = (detail['focusMinutes'] as num?)?.toInt() ?? 0;
        _apps = apps;
        _categories = cats;
        if (_selectedCategory != null &&
            !_categories.any((c) => c['category'] == _selectedCategory)) {
          _selectedCategory = null;
        }
        _goalMs = goal;
      });
      return;
    }

    final fallbackApps = api.usage.perAppForRange(_day, _day, limit: 20);
    setState(() {
      _totalMs = api.usage.totalForRange(_day, _day);
      _previousTotalMs = 0;
      _idleMs = 0;
      _appSwitches = 0;
      _unlockCount = 0;
      _focusSessions = api.usage.completedFocusSessionsInRange(_day, _day);
      _focusMinutes = 0;
      _apps = fallbackApps;
      _categories = const [];
      _selectedCategory = null;
      _goalMs = goal;
    });
  }

  String _formatDateTitle() {
    const weekdays = [
      '',
      'Mon',
      'Tue',
      'Wed',
      'Thu',
      'Fri',
      'Sat',
      'Sun',
    ];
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
    final formatted = '${weekdays[_day.weekday]}, ${months[_day.month]} ${_day.day}';
    if (_isToday) return 'Today · $formatted';
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    if (_day.year == yesterday.year &&
        _day.month == yesterday.month &&
        _day.day == yesterday.day) {
      return 'Yesterday · $formatted';
    }
    return formatted;
  }

  String _formatAppName(String appId, String? rawName) {
    if (rawName != null && rawName.trim().isNotEmpty && rawName != appId) {
      return rawName.trim();
    }
    return appId;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    final visibleApps = _selectedCategory == null
        ? _apps
        : _apps.where((a) => a['category'] == _selectedCategory).toList();
    final maxApp =
        visibleApps.isEmpty ? 0 : ((visibleApps.first['t'] as int?) ?? 0);

    return Scaffold(
      appBar: AppBar(
        title: Text(_formatDateTitle()),
      ),
      body: RefreshIndicator(
        onRefresh: () async => _load(),
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            // ── Top card: day total, multi-color category bar line & categories
            ReportCategoryCard(
              categories: _categories,
              totalMs: _totalMs,
              selectedCategory: _selectedCategory,
              onSelectCategory: (cat) =>
                  setState(() => _selectedCategory = cat),
              formatAppName: _formatAppName,
              barHeight: 14,
              topSummary: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              formatDuration(_totalMs),
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xxs),
                            Text(
                              _idleMs > 0
                                  ? '${formatDuration(_idleMs)} away / idle'
                                  : (_goalMs > 0
                                      ? (_totalMs <= _goalMs
                                          ? 'Within ${formatDuration(_goalMs)} daily goal'
                                          : '${formatDuration(_totalMs - _goalMs)} over daily goal')
                                      : '${_apps.length} apps used'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      DeltaBadge(
                        current: _totalMs,
                        previous: _previousTotalMs,
                        comparison: 'vs prev day',
                      ),
                    ],
                  ),
                  if (_appSwitches > 0 ||
                      _unlockCount > 0 ||
                      _focusSessions > 0) ...[
                    const SizedBox(height: AppSpacing.md),
                    Wrap(
                      spacing: AppSpacing.xl,
                      runSpacing: AppSpacing.sm,
                      children: [
                        if (_appSwitches > 0)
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
                        if (_focusSessions > 0)
                          AppStatTile(
                            icon: Icons.center_focus_strong_rounded,
                            label: 'Focus',
                            value: _focusMinutes > 0
                                ? '${formatDuration(_focusMinutes * 60000)} · $_focusSessions'
                                : '$_focusSessions sessions',
                            accent: palette.success,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),

            // ── Most used apps for this day ─────────────────────────────
            AppSectionHeader(
              title: _selectedCategory == null
                  ? 'Most used apps'
                  : '$_selectedCategory apps',
              subtitle: _selectedCategory == null
                  ? 'Tap any app for its 7-day history'
                  : '${visibleApps.length} shown',
              trailing: _selectedCategory == null
                  ? null
                  : TextButton(
                      onPressed: () =>
                          setState(() => _selectedCategory = null),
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
                          'No app usage recorded for this day.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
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
                              visibleApps[i]['app'] as String,
                            ),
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
                              indent: AppSpacing.lg,
                              endIndent: AppSpacing.lg,
                            ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
