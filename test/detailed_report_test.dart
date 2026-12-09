import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:screenguard/api/dispatch.dart';
import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/api/usage_api.dart';
import 'package:screenguard/screens/day_detail_screen.dart';
import 'package:screenguard/screens/reports_screen.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/widgets/app_pie_chart.dart';
import 'package:screenguard/widgets/day_chart.dart';

void _seedReportDatabase(DatabaseService db, DateTime today) {
  final sampleDay = today.subtract(const Duration(days: 1));
  final morning = DateTime(sampleDay.year, sampleDay.month, sampleDay.day, 9, 0);
  final afternoon =
      DateTime(sampleDay.year, sampleDay.month, sampleDay.day, 14, 0);
  final evening = DateTime(sampleDay.year, sampleDay.month, sampleDay.day, 20, 0);
  final prevWeek = today.subtract(const Duration(days: 8));
  final prevStart = DateTime(prevWeek.year, prevWeek.month, prevWeek.day, 10, 0);

  // Active sessions in current 7-day window.
  db.db.execute(
    'INSERT INTO sessions (app, app_name, started_at, ended_at, duration_ms, idle) VALUES (?, ?, ?, ?, ?, 0);',
    [
      'firefox',
      'Firefox',
      morning.millisecondsSinceEpoch,
      morning.add(const Duration(minutes: 40)).millisecondsSinceEpoch,
      40 * 60 * 1000,
    ],
  );
  db.db.execute(
    'INSERT INTO sessions (app, app_name, started_at, ended_at, duration_ms, idle) VALUES (?, ?, ?, ?, ?, 0);',
    [
      'code',
      'VS Code',
      afternoon.millisecondsSinceEpoch,
      afternoon.add(const Duration(minutes: 90)).millisecondsSinceEpoch,
      90 * 60 * 1000,
    ],
  );
  db.db.execute(
    'INSERT INTO sessions (app, app_name, started_at, ended_at, duration_ms, idle) VALUES (?, ?, ?, ?, ?, 0);',
    [
      'steam_app_1091500',
      'Cyberpunk 2077',
      evening.millisecondsSinceEpoch,
      evening.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
      30 * 60 * 1000,
    ],
  );
  // Idle session in window.
  db.db.execute(
    'INSERT INTO sessions (app, app_name, started_at, ended_at, duration_ms, idle) VALUES (?, ?, ?, ?, ?, 1);',
    [
      'idle',
      'Idle',
      evening.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      evening.add(const Duration(hours: 1, minutes: 15)).millisecondsSinceEpoch,
      15 * 60 * 1000,
    ],
  );
  // Previous 7-day window active session (for comparison delta).
  db.db.execute(
    'INSERT INTO sessions (app, app_name, started_at, ended_at, duration_ms, idle) VALUES (?, ?, ?, ?, ?, 0);',
    [
      'firefox',
      'Firefox',
      prevStart.millisecondsSinceEpoch,
      prevStart.add(const Duration(minutes: 60)).millisecondsSinceEpoch,
      60 * 60 * 1000,
    ],
  );

  // Completed focus session.
  db.db.execute(
    'INSERT INTO focus_sessions (started_at, duration_minutes, completed) VALUES (?, ?, 1);',
    [afternoon.millisecondsSinceEpoch, 25],
  );

  // App-switch & unlock / resume events.
  db.db.execute(
    'INSERT INTO events (at, kind, app) VALUES (?, ?, ?);',
    [morning.millisecondsSinceEpoch, 'session.open', 'firefox'],
  );
  db.db.execute(
    'INSERT INTO events (at, kind, app) VALUES (?, ?, ?);',
    [afternoon.millisecondsSinceEpoch, 'session.open', 'code'],
  );
  db.db.execute(
    'INSERT INTO events (at, kind, app) VALUES (?, ?, ?);',
    [evening.millisecondsSinceEpoch, 'session.open', 'steam_app_1091500'],
  );
  db.db.execute(
    'INSERT INTO events (at, kind) VALUES (?, ?);',
    [morning.millisecondsSinceEpoch, 'unlock'],
  );
  db.db.execute(
    'INSERT INTO events (at, kind) VALUES (?, ?);',
    [afternoon.millisecondsSinceEpoch, 'resume'],
  );
}

void main() {
  test('C digiwelld-usage detailedReport returns categories, deltas & rhythm',
      () async {
    final dir = Directory.systemTemp.createTempSync('screenguard_usage_c_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final binPath = '${dir.path}/digiwelld-usage';
    final cc = await Process.run('cc', [
      '-O2',
      '-Wall',
      '-Wextra',
      '-Werror',
      '-std=c99',
      '-o',
      binPath,
      'src/usage.c',
      '-lsqlite3',
    ]);
    expect(cc.exitCode, 0, reason: 'cc failed: ${cc.stderr}');

    final dbPath = '${dir.path}/usage.db';
    final db = DatabaseService();
    db.init(path: dbPath);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final from = today.subtract(const Duration(days: 6));
    _seedReportDatabase(db, today);
    db.db.dispose();

    final proc = await Process.start(binPath, [
      '--runtime',
      dir.path,
      '--db',
      dbPath,
    ]);
    addTearDown(() async {
      proc.kill(ProcessSignal.sigterm);
      await proc.exitCode;
    });

    final sockPath = '${dir.path}/usage.sock';
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!File(sockPath).existsSync()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('digiwelld-usage did not bind $sockPath in time');
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    final usage = UsageApi(BrokerTransport(socketPath: sockPath));
    final report = usage.detailedReport(from, today);

    expect(report['totalMs'], 160 * 60 * 1000);
    expect(report['previousTotalMs'], 60 * 60 * 1000);
    expect(report['idleMs'], 15 * 60 * 1000);
    expect(report['focusSessions'], 1);
    expect(report['focusMinutes'], 25);
    expect(report['appSwitches'], greaterThanOrEqualTo(3));
    expect(report['unlockCount'], 2);

    final tod = report['timeOfDay'] as Map;
    expect(tod['morningMs'], 40 * 60 * 1000);
    expect(tod['afternoonMs'], 90 * 60 * 1000);
    expect(tod['eveningMs'], 30 * 60 * 1000);
    expect(tod['nightMs'], 0);

    final categories = (report['categories'] as List).cast<Map>();
    expect(categories.first['category'], 'Productivity & Work');
    expect(categories.first['t'], 90 * 60 * 1000);
    expect(
      categories.map((c) => c['category']).toList(),
      containsAll(['Productivity & Work', 'Browsers & Web', 'Games']),
    );
  });

  testWidgets('ReportsScreen renders categories, time of day, and category filter',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('screenguard_reports_ui_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final db = DatabaseService();
    db.init(path: '${dir.path}/usage.db');
    addTearDown(() => db.db.dispose());

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _seedReportDatabase(db, today);

    final api = ScreenGuardApi.fromTransport(
      InProcessTransport(ScreenGuardDispatch(db: db, allowStorage: false)),
    );
    await tester.pumpWidget(
      Provider<ScreenGuardApi>.value(
        value: api,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: ReportsScreen()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('By category'), findsOneWidget);
    expect(find.text('Productivity & Work'), findsWidgets);
    expect(find.text('Browsers & Web'), findsWidgets);
    expect(find.text('Games'), findsWidgets);
    expect(find.text('+167% vs prev 7d'), findsOneWidget);

    // Scroll so the Games category row is well inside the 600px test viewport,
    // then tap it to filter Most used apps.
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Games').first);
    await tester.pumpAndSettle();

    await tester.dragUntilVisible(
      find.text('Time of day'),
      find.byType(Scrollable).last,
      const Offset(0, -250),
    );
    expect(find.text('Time of day'), findsOneWidget);
    expect(find.text('Peak usage in afternoon (56%)'), findsOneWidget);

    await tester.dragUntilVisible(
      find.text('Games apps'),
      find.byType(Scrollable).last,
      const Offset(0, -250),
    );
    expect(find.text('Games apps'), findsOneWidget);
    expect(find.text('Show all'), findsOneWidget);
    expect(find.text('Cyberpunk 2077'), findsWidgets);
    expect(find.text('VS Code'), findsNothing);

    // Tapping an app row opens its 7-day history detail screen.
    await tester.tap(find.text('Cyberpunk 2077').last);
    await tester.pumpAndSettle();
    expect(find.text('Last 7 days usage'), findsOneWidget);
  });

  testWidgets('DayDetailScreen and AppPieChart tap + DayChart double-tap work',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('screenguard_day_detail_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final db = DatabaseService();
    db.init(path: '${dir.path}/usage.db');
    addTearDown(() => db.db.dispose());

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final sampleDay = today.subtract(const Duration(days: 1));
    _seedReportDatabase(db, today);

    final api = ScreenGuardApi.fromTransport(
      InProcessTransport(ScreenGuardDispatch(db: db, allowStorage: false)),
    );

    // 1. Clicking AppPieChart opens DayDetailScreen showing bar, categories & apps.
    await tester.pumpWidget(
      Provider<ScreenGuardApi>.value(
        value: api,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => AppPieChart(
                perApp: api.usage.perAppForRange(sampleDay, sampleDay),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => DayDetailScreen(date: sampleDay),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(AppPieChart));
    await tester.pumpAndSettle();

    expect(find.byType(DayDetailScreen), findsOneWidget);
    expect(find.text('By category'), findsOneWidget);
    expect(find.text('Most used apps'), findsOneWidget);
    expect(find.text('Productivity & Work'), findsWidgets);
    expect(find.text('VS Code'), findsWidgets);

    // 2. Double-tapping a bar in DayChart invokes onDayDoubleTapped.
    DateTime? doubleTappedDate;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 220,
            child: DayChart(
              data: [
                {'date': sampleDay, 't': 160 * 60 * 1000},
              ],
              onDayDoubleTapped: (d) => doubleTappedDate = d,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(DayChart));
    final barPoint = Offset(rect.left + 28 + (rect.width - 28) / 2, rect.top + rect.height * 0.6);
    await tester.tapAt(barPoint);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(barPoint);
    await tester.pumpAndSettle();
    expect(doubleTappedDate, sampleDay);
  });
}
