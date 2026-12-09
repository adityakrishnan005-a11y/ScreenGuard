import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/screens/app_detail.dart';
import 'package:screenguard/screens/day_detail_screen.dart';
import 'package:screenguard/services/app_icon.dart';
import 'package:screenguard/services/wrap_report_service.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/utils/format.dart';
import 'package:screenguard/widgets/app_list.dart';
import 'package:screenguard/widgets/app_section.dart';
import 'package:screenguard/widgets/day_chart.dart';
import 'package:screenguard/widgets/delta_badge.dart';
import 'package:screenguard/widgets/report_cards.dart';

/// Focused 7-day digest anchored to install day (`7-Day Wrap`):
/// 1. Average daily screen time + 7-day bar graph
/// 2. Hero card for the #1 most used category + its top 3 apps
/// 3. Horizontally scrollable Peak Usage Times (Total -> #1 Cat -> #2 Cat)
/// 4. Top 3 most used apps overall
class WrapReportScreen extends StatefulWidget {
  const WrapReportScreen({super.key, this.initialCycle});

  final int? initialCycle;

  @override
  State<WrapReportScreen> createState() => _WrapReportScreenState();
}

class _WrapReportScreenState extends State<WrapReportScreen> {
  List<WrapCycle> _cycles = const [];
  int _selectedCycleNumber = 1;
  List<Map<String, dynamic>> _daily = const [];
  int _totalMs = 0;
  int _previousTotalMs = 0;
  Map<String, dynamic> _timeOfDay = const {};
  List<Map<String, dynamic>> _categories = const [];
  List<Map<String, dynamic>> _apps = const [];

  final PageController _peakController = PageController();
  int _peakPage = 0;

  @override
  void initState() {
    super.initState();
    _load(selectDefault: true);
  }

  @override
  void dispose() {
    _peakController.dispose();
    super.dispose();
  }

  void _load({bool selectDefault = false}) {
    final api = Provider.of<ScreenGuardApi>(context, listen: false);
    final installMs = api.usage.getInstallMs();
    final cycles = WrapReportService.buildCycles(installMs: installMs);
    if (cycles.isEmpty) {
      setState(() => _cycles = const []);
      return;
    }

    var targetNum = _selectedCycleNumber;
    if (selectDefault) {
      if (widget.initialCycle != null &&
          cycles.any((c) => c.number == widget.initialCycle)) {
        targetNum = widget.initialCycle!;
      } else {
        final completed = cycles.where((c) => c.isComplete).toList();
        targetNum = completed.isNotEmpty ? completed.last.number : cycles.last.number;
      }
    }

    final cycle = cycles.firstWhere(
      (c) => c.number == targetNum,
      orElse: () => cycles.last,
    );

    final daily = api.usage.dailyTotalsForRange(cycle.from, cycle.to);
    final detail = api.usage.detailedReport(cycle.from, cycle.to);

    final cats = ((detail['categories'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
    final apps = ((detail['apps'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
    final tod = detail['timeOfDay'] is Map
        ? (detail['timeOfDay'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};

    setState(() {
      _cycles = cycles;
      _selectedCycleNumber = cycle.number;
      _daily = daily;
      _totalMs = (detail['totalMs'] as num?)?.toInt() ?? 0;
      _previousTotalMs = (detail['previousTotalMs'] as num?)?.toInt() ?? 0;
      _timeOfDay = tod;
      _categories = cats;
      _apps = apps;
      _peakPage = 0;
    });
    if (_peakController.hasClients) {
      _peakController.jumpToPage(0);
    }
  }

  WrapCycle? get _selectedCycle {
    for (final c in _cycles) {
      if (c.number == _selectedCycleNumber) return c;
    }
    return null;
  }

  String _formatAppName(String appId, String? rawName) {
    if (rawName != null && rawName.trim().isNotEmpty && rawName != appId) {
      return rawName.trim();
    }
    return appId;
  }

  List<({String title, String subtitle, Color color, Map<String, dynamic> tod})>
      _buildPeakSlides(AppPalette palette, ColorScheme scheme) {
    final slides = <({
      String title,
      String subtitle,
      Color color,
      Map<String, dynamic> tod,
    })>[
      (
        title: 'All Screen Time',
        subtitle: 'Overall peak hours for this 7-day Wrap',
        color: scheme.primary,
        tod: _timeOfDay,
      ),
    ];

    for (var i = 0; i < _categories.length && i < 2; i++) {
      final cat = _categories[i];
      final catName = (cat['category'] as String?) ?? 'Category';
      final rawTod = cat['timeOfDay'] is Map
          ? (cat['timeOfDay'] as Map).cast<String, dynamic>()
          : const <String, dynamic>{};
      slides.add((
        title: catName,
        subtitle: i == 0
            ? 'Peak hours for your #1 category'
            : 'Peak hours for your #2 category',
        color: palette.colorAt(i),
        tod: rawTod,
      ));
    }
    return slides;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = AppPalette.of(context);
    final cycle = _selectedCycle;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final elapsedDays = cycle == null
        ? 7
        : (cycle.isComplete
            ? 7
            : (today.difference(cycle.from).inDays + 1).clamp(1, 7));
    final dailyAvgMs = _totalMs ~/ elapsedDays;
    final topCategory = _categories.isNotEmpty ? _categories.first : null;
    final topAppsOverall = _apps.take(3).toList();
    final maxAppMs = topAppsOverall.isEmpty
        ? 0
        : ((topAppsOverall.first['t'] as num?)?.toInt() ?? 0);
    final peakSlides = _buildPeakSlides(palette, scheme);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          cycle == null ? '7-Day Wrap' : '7-Day Wrap #${cycle.number}',
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async => _load(),
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            if (_cycles.length > 1 || (cycle != null && !cycle.isComplete)) ...[
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _cycles.length,
                  separatorBuilder: (_, __) =>
                      const SizedBox(width: AppSpacing.sm),
                  itemBuilder: (context, index) {
                    final item = _cycles[_cycles.length - 1 - index];
                    final selected = item.number == _selectedCycleNumber;
                    final label = item.isComplete
                        ? 'Wrap #${item.number} · ${item.shortRangeLabel}'
                        : 'Current #${item.number} · Day $elapsedDays/7';
                    return ChoiceChip(
                      label: Text(label),
                      selected: selected,
                      onSelected: (_) {
                        setState(() => _selectedCycleNumber = item.number);
                        _load();
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],

            // ── 1. Average daily screen time + 7-day bar graph ──────────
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
                              cycle == null
                                  ? 'AVERAGE DAILY SCREEN TIME'
                                  : '${cycle.shortRangeLabel.toUpperCase()} · DAILY AVG',
                              style: theme.textTheme.labelSmall?.copyWith(
                                letterSpacing: 0.9,
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              '${formatDuration(dailyAvgMs)} / day',
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xxs),
                            Text(
                              'Total ${formatDuration(_totalMs)} across $elapsedDays ${elapsedDays == 1 ? 'day' : 'days'}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      DeltaBadge(
                        current: _totalMs,
                        previous: _previousTotalMs,
                        comparison: 'vs prev wrap',
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  SizedBox(
                    height: 210,
                    child: DayChart(
                      data: _daily,
                      onDayDoubleTapped: (d) => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => DayDetailScreen(date: d),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),

            // ── 2. Hero card: Most used category + top 3 apps inside it ─
            if (topCategory != null) ...[
              _TopCategoryHeroCard(
                category: topCategory,
                totalMs: _totalMs,
                accentColor: palette.colorAt(0),
                formatAppName: _formatAppName,
              ),
              const SizedBox(height: AppSpacing.lg),
            ],

            // ── 3. Scrollable Peak usage times (Total -> #1 Cat -> #2 Cat)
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
                              'Peak usage times',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xxs),
                            Text(
                              peakSlides[_peakPage].subtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (peakSlides.length > 1) ...[
                        IconButton.outlined(
                          tooltip: 'Previous peak view',
                          visualDensity: VisualDensity.compact,
                          onPressed: _peakPage > 0
                              ? () => _peakController.previousPage(
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOut,
                                  )
                              : null,
                          icon: const Icon(Icons.chevron_left_rounded, size: 18),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        IconButton.outlined(
                          tooltip: 'Next peak view',
                          visualDensity: VisualDensity.compact,
                          onPressed: _peakPage < peakSlides.length - 1
                              ? () => _peakController.nextPage(
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOut,
                                  )
                              : null,
                          icon: const Icon(Icons.chevron_right_rounded, size: 18),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    height: 215,
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: {
                          PointerDeviceKind.touch,
                          PointerDeviceKind.mouse,
                          PointerDeviceKind.trackpad,
                        },
                      ),
                      child: PageView.builder(
                        controller: _peakController,
                        itemCount: peakSlides.length,
                        onPageChanged: (p) => setState(() => _peakPage = p),
                        itemBuilder: (context, idx) {
                          final slide = peakSlides[idx];
                          return _PeakTimeSlide(
                            title: slide.title,
                            accent: slide.color,
                            timeOfDay: slide.tod,
                          );
                        },
                      ),
                    ),
                  ),
                  if (peakSlides.length > 1) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < peakSlides.length; i++)
                          Container(
                            width: i == _peakPage ? 18 : 7,
                            height: 7,
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                              color: i == _peakPage
                                  ? scheme.primary
                                  : scheme.outlineVariant,
                              borderRadius:
                                  BorderRadius.circular(AppRadius.pill),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),

            // ── 4. Top 3 most used apps overall ─────────────────────────
            const AppSectionHeader(
              title: 'Most used apps',
              subtitle: 'Top 3 apps in this 7-day Wrap · Tap for 7-day trend',
              padding: EdgeInsets.fromLTRB(
                AppSpacing.xs,
                AppSpacing.xs,
                AppSpacing.xs,
                AppSpacing.sm,
              ),
            ),
            AppSectionCard(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: topAppsOverall.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Center(
                        child: Text(
                          'No app usage recorded in this Wrap yet.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        for (var i = 0; i < topAppsOverall.length; i++) ...[
                          AppListTile(
                            name: _formatAppName(
                              topAppsOverall[i]['app'] as String,
                              topAppsOverall[i]['app_name'] as String?,
                            ),
                            category:
                                topAppsOverall[i]['category'] as String?,
                            ms: (topAppsOverall[i]['t'] as num?)?.toInt() ?? 0,
                            maxMs: maxAppMs,
                            color: palette.colorAt(i),
                            iconPath: AppIconService.resolve(
                              topAppsOverall[i]['app'] as String,
                            ),
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => AppDetailScreen(
                                  app: topAppsOverall[i]['app'] as String,
                                  name: _formatAppName(
                                    topAppsOverall[i]['app'] as String,
                                    topAppsOverall[i]['app_name'] as String?,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (i != topAppsOverall.length - 1)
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

class _TopCategoryHeroCard extends StatelessWidget {
  const _TopCategoryHeroCard({
    required this.category,
    required this.totalMs,
    required this.accentColor,
    required this.formatAppName,
  });

  final Map<String, dynamic> category;
  final int totalMs;
  final Color accentColor;
  final String Function(String appId, String? rawName) formatAppName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final catName = (category['category'] as String?) ?? 'Other';
    final catMs = (category['t'] as num?)?.toInt() ?? 0;
    final pct = totalMs > 0 ? ((catMs / totalMs) * 100).round() : 0;
    final topRaw = ((category['topApps'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .take(3)
        .toList();
    final maxInCat =
        topRaw.isEmpty ? 0 : ((topRaw.first['t'] as num?)?.toInt() ?? 0);

    return AppSectionCard(
      color: Color.alphaBlend(
        accentColor.withValues(alpha: 0.08),
        scheme.surface,
      ),
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(
                  iconForAppCategory(catName),
                  color: accentColor,
                  size: 26,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TOP CATEGORY',
                      style: theme.textTheme.labelSmall?.copyWith(
                        letterSpacing: 0.9,
                        fontWeight: FontWeight.w700,
                        color: accentColor,
                      ),
                    ),
                    Text(
                      catName,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatDuration(catMs),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '$pct% of week',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (topRaw.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Divider(),
            ),
            Text(
              'Top apps in $catName',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            for (final app in topRaw)
              AppListTile(
                name: formatAppName(
                  (app['app'] as String?) ?? '',
                  app['app_name'] as String?,
                ),
                ms: (app['t'] as num?)?.toInt() ?? 0,
                maxMs: maxInCat,
                color: accentColor,
                iconPath:
                    AppIconService.resolve((app['app'] as String?) ?? ''),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => AppDetailScreen(
                      app: (app['app'] as String?) ?? '',
                      name: formatAppName(
                        (app['app'] as String?) ?? '',
                        app['app_name'] as String?,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _PeakTimeSlide extends StatelessWidget {
  const _PeakTimeSlide({
    required this.title,
    required this.accent,
    required this.timeOfDay,
  });

  final String title;
  final Color accent;
  final Map<String, dynamic> timeOfDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final morningMs = (timeOfDay['morningMs'] as num?)?.toInt() ?? 0;
    final afternoonMs = (timeOfDay['afternoonMs'] as num?)?.toInt() ?? 0;
    final eveningMs = (timeOfDay['eveningMs'] as num?)?.toInt() ?? 0;
    final nightMs = (timeOfDay['nightMs'] as num?)?.toInt() ?? 0;
    final total = morningMs + afternoonMs + eveningMs + nightMs;

    final buckets = [
      (label: 'Morning', window: '06–12', ms: morningMs),
      (label: 'Afternoon', window: '12–18', ms: afternoonMs),
      (label: 'Evening', window: '18–23', ms: eveningMs),
      (label: 'Night', window: '23–06', ms: nightMs),
    ];
    final peak = buckets.reduce((a, b) => b.ms > a.ms ? b : a);
    final peakPct = total > 0 ? ((peak.ms / total) * 100).round() : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: Text(
                title,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Spacer(),
            if (total > 0)
              Text(
                'Peak: ${peak.label} (${peak.window}, $peakPct%)',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        for (final bucket in buckets) ...[
          Row(
            children: [
              SizedBox(
                width: 82,
                child: Text(
                  bucket.label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: bucket.label == peak.label && total > 0
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  child: LinearProgressIndicator(
                    value:
                        total > 0 ? (bucket.ms / total).clamp(0.0, 1.0) : 0.0,
                    minHeight: 7,
                    color: bucket.label == peak.label
                        ? accent
                        : accent.withValues(alpha: 0.45),
                    backgroundColor: accent.withValues(alpha: 0.10),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              SizedBox(
                width: 58,
                child: Text(
                  formatDuration(bucket.ms),
                  textAlign: TextAlign.right,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ],
    );
  }
}
