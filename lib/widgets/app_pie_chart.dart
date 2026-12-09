import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:screenguard/theme/app_theme.dart';

class AppPieChart extends StatefulWidget {
  final List<Map<String, dynamic>> perApp;
  final int idleMs;
  final VoidCallback? onTap;
  const AppPieChart({
    super.key,
    required this.perApp,
    this.idleMs = 0,
    this.onTap,
  });

  @override
  State<AppPieChart> createState() => _AppPieChartState();
}

class _AppPieChartState extends State<AppPieChart> {
  int _touchedIndex = -1;
  DateTime? _lastTapAt;

  void _triggerTap() {
    final cb = widget.onTap;
    if (cb == null) return;
    final now = DateTime.now();
    if (_lastTapAt != null && now.difference(_lastTapAt!).inMilliseconds < 250) {
      return;
    }
    _lastTapAt = now;
    cb();
  }

  Widget _wrapInteractive(Widget child) {
    if (widget.onTap == null) return child;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _triggerTap,
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final activeMs = widget.perApp.fold<int>(0, (sum, a) => sum + (a['t'] as int));
    final idleMs = widget.idleMs;
    final totalMs = activeMs + idleMs;

    if (totalMs == 0) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return _wrapInteractive(SizedBox(
        height: 186,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: 110,
              width: 110,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    height: 84,
                    width: 84,
                    child: CircularProgressIndicator(
                      value: 1.0,
                      strokeWidth: 12,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.06),
                      ),
                    ),
                  ),
                  Icon(
                    Icons.pie_chart_outline_rounded,
                    size: 28,
                    color: Theme.of(context).disabledColor.withValues(alpha: 0.5),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'No active usage recorded',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Theme.of(context).disabledColor,
              ),
            ),
          ],
        ),
      ));
    }

    final sections = <PieChartSectionData>[];
    final displayApps = widget.perApp.take(4).toList();
    final otherMs = widget.perApp.skip(4).fold<int>(0, (sum, a) => sum + (a['t'] as int));

    for (var i = 0; i < displayApps.length; i++) {
      final item = displayApps[i];
      final ms = item['t'] as int;
      final pct = (ms / totalMs * 100);
      final isTouched = i == _touchedIndex;
      final radius = isTouched ? 44.0 : 36.0;
      final color = palette.colorAt(i);

      sections.add(PieChartSectionData(
        color: color,
        value: ms.toDouble(),
        title: pct >= 8 ? '${pct.toStringAsFixed(0)}%' : '',
        radius: radius,
        titleStyle: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      ));
    }

    if (otherMs > 0) {
      final pct = (otherMs / totalMs * 100);
      final isTouched = displayApps.length == _touchedIndex;
      final color = palette.colorAt(displayApps.length);
      sections.add(PieChartSectionData(
        color: color,
        value: otherMs.toDouble(),
        title: pct >= 8 ? '${pct.toStringAsFixed(0)}%' : '',
        radius: isTouched ? 44.0 : 36.0,
        titleStyle: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      ));
    }

    final idleColor = palette.idle;
    if (idleMs > 0) {
      final pct = (idleMs / totalMs * 100);
      final idleIndex = displayApps.length + (otherMs > 0 ? 1 : 0);
      final isTouched = idleIndex == _touchedIndex;
      sections.add(PieChartSectionData(
        color: idleColor,
        value: idleMs.toDouble(),
        title: pct >= 8 ? '${pct.toStringAsFixed(0)}%' : '',
        radius: isTouched ? 44.0 : 36.0,
        titleStyle: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      ));
    }

    return _wrapInteractive(Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          height: 130,
          child: PieChart(
            PieChartData(
              pieTouchData: PieTouchData(
                touchCallback: (FlTouchEvent event, pieTouchResponse) {
                  if (event is FlTapUpEvent && widget.onTap != null) {
                    _triggerTap();
                  }
                  setState(() {
                    if (!event.isInterestedForInteractions ||
                        pieTouchResponse == null ||
                        pieTouchResponse.touchedSection == null) {
                      _touchedIndex = -1;
                      return;
                    }
                    _touchedIndex =
                        pieTouchResponse.touchedSection!.touchedSectionIndex;
                  });
                },
              ),
              borderData: FlBorderData(show: false),
              sectionsSpace: 2,
              centerSpaceRadius: 28,
              sections: sections,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            for (var i = 0; i < displayApps.length; i++)
              _LegendItem(
                color: palette.colorAt(i),
                label: displayApps[i]['app_name'] as String? ??
                    displayApps[i]['app'] as String,
              ),
            if (otherMs > 0)
              _LegendItem(
                color: palette.colorAt(displayApps.length),
                label: 'Other',
              ),
            if (idleMs > 0)
              _LegendItem(
                color: idleColor,
                label: 'Idle / Away',
              ),
          ],
        ),
      ],
    ));
  }
}

class _LegendItem extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendItem({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 90),
          child: Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
