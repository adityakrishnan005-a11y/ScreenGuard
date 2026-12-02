import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/utils/format.dart';

class DayChart extends StatefulWidget {
  final List<Map<String, dynamic>> data;
  final DateTime? selectedDate;
  final ValueChanged<DateTime>? onDaySelected;
  final ValueChanged<DateTime>? onDayDoubleTapped;

  const DayChart({
    super.key,
    required this.data,
    this.selectedDate,
    this.onDaySelected,
    this.onDayDoubleTapped,
  });

  @override
  State<DayChart> createState() => _DayChartState();
}

class _DayChartState extends State<DayChart> {
  int? _lastTapIndex;
  DateTime? _lastTapAt;

  bool _isSameDay(DateTime? a, DateTime? b) {
    if (a == null || b == null) return false;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final selectedDate = widget.selectedDate;
    if (data.isEmpty) {
      return Center(
        child: Text(
          'No weekly data yet',
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
    }

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final palette = AppPalette.of(context);
    final barColor = palette.chartBar;
    final selectedColor = isDark
        ? Color.lerp(barColor, Colors.white, 0.3)!
        : Color.lerp(barColor, Colors.black, 0.2)!;
    final manyBars = data.length > 10;

    final groups = <BarChartGroupData>[];
    double maxRawY = 1.0;

    for (var i = 0; i < data.length; i++) {
      final hours = (data[i]['t'] as int) / 3600000;
      if (hours > maxRawY) maxRawY = hours;
    }

    final maxY = (maxRawY * 1.25).ceilToDouble();

    for (var i = 0; i < data.length; i++) {
      final hours = (data[i]['t'] as int) / 3600000;
      final dt = data[i]['date'] as DateTime? ?? DateTime.tryParse(data[i]['d'] as String? ?? '');
      final isSelected = _isSameDay(selectedDate, dt);

      groups.add(BarChartGroupData(
        x: i,
        barRods: [
          BarChartRodData(
            toY: hours,
            width: isSelected ? (manyBars ? 11 : 24) : (manyBars ? 8 : 18),
            color: isSelected ? selectedColor : barColor,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          )
        ],
      ));
    }

    final interval = maxY > 4 ? 2.0 : 1.0;

    return BarChart(
      BarChartData(
        alignment: BarChartAlignment.spaceAround,
        barGroups: groups,
        maxY: maxY,
        barTouchData: BarTouchData(
          touchExtraThreshold:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          touchTooltipData: BarTouchTooltipData(
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              final item = data[groupIndex];
              final totalMs = item['t'] as int;
              final dt = item['date'] as DateTime? ?? DateTime.tryParse(item['d'] as String? ?? '');
              const dayNames = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
              final dayName = dt != null ? dayNames[dt.weekday] : '';

              return BarTooltipItem(
                '$dayName\n${formatDuration(totalMs)}',
                const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              );
            },
          ),
          touchCallback: (FlTouchEvent event, barTouchResponse) {
            if (event is FlTapUpEvent && barTouchResponse != null && barTouchResponse.spot != null) {
              final idx = barTouchResponse.spot!.touchedBarGroupIndex;
              if (idx >= 0 && idx < data.length) {
                final dt = data[idx]['date'] as DateTime? ?? DateTime.tryParse(data[idx]['d'] as String? ?? '');
                if (dt != null) {
                  widget.onDaySelected?.call(dt);
                  final now = DateTime.now();
                  if (_lastTapIndex == idx &&
                      _lastTapAt != null &&
                      now.difference(_lastTapAt!).inMilliseconds <= 450) {
                    _lastTapIndex = null;
                    _lastTapAt = null;
                    widget.onDayDoubleTapped?.call(dt);
                  } else {
                    _lastTapIndex = idx;
                    _lastTapAt = now;
                  }
                }
              }
            }
          },
        ),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              interval: interval,
              getTitlesWidget: (value, _) {
                if (value % interval != 0) return const SizedBox.shrink();
                return Text(
                  '${value.toInt()}h',
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.grey[400] : Colors.grey[600],
                  ),
                );
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, _) {
                final idx = value.toInt();
                if (idx < 0 || idx >= data.length) return const SizedBox.shrink();
                final step = data.length > 20 ? 5 : (data.length > 10 ? 2 : 1);
                if (step > 1 && idx % step != 0 && idx != data.length - 1) {
                  return const SizedBox.shrink();
                }
                final item = data[idx];
                final dt = item['date'] as DateTime? ?? DateTime.tryParse(item['d'] as String? ?? '');
                final isSelected = _isSameDay(selectedDate, dt);
                const names = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
                final wdName = dt != null ? names[dt.weekday] : '';

                return Padding(
                  padding: const EdgeInsets.only(top: 6.0),
                  child: Text(
                    wdName,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                      color: isSelected
                          ? selectedColor
                          : (isDark ? Colors.grey[300] : Colors.grey[700]),
                    ),
                  ),
                );
              },
            ),
          ),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        ),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: interval,
          getDrawingHorizontalLine: (value) => FlLine(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
            strokeWidth: 1,
            dashArray: [4, 4],
          ),
        ),
        borderData: FlBorderData(show: false),
      ),
    );
  }
}
