import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:screenguard/api/dispatch.dart';
import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/api/usage_api.dart';
import 'package:screenguard/screens/dashboard.dart';
import 'package:screenguard/screens/focus_screen.dart';
import 'package:screenguard/screens/reports_screen.dart';
import 'package:screenguard/screens/wrap_report_screen.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/services/wrap_report_service.dart';
import 'package:screenguard/theme/app_theme.dart';

void _seedWrapData(DatabaseService db, DateTime installDay) {
  db.db.execute(
    "INSERT OR REPLACE INTO settings (key, value) VALUES ('installed_at_ms', ?);",
    [installDay.millisecondsSinceEpoch.toString()],
  );
  // Cycle 1: installDay + 0..6 (e.g. day + 1 morning browser, afternoon code,
  // evening game, night terminal, plus 4th app to verify Top 3 cap).
  final d1 = installDay.add(const Duration(days: 1));
  final d2 = installDay.add(const Duration(days: 2));

  final slots = <(String, String, DateTime, int)>[
    ('code', 'VS Code', DateTime(d1.year, d1.month, d1.day, 14, 0), 90),
    ('org.gnome.ptyxis', 'Terminal', DateTime(d1.year, d1.month, d1.day, 15, 30), 30),
    ('chromium-browser', 'Chromium', DateTime(d2.year, d2.month, d2.day, 9, 0), 60),
    ('steam_app_1091500', 'Cyberpunk 2077', DateTime(d2.year, d2.month, d2.day, 20, 0), 40),
    ('vlc', 'VLC', DateTime(d2.year, d2.month, d2.day, 23, 30), 20),
  ];

  for (final s in slots) {
    final start = s.$3.millisecondsSinceEpoch;
    final dur = s.$4 * 60 * 1000;
    db.db.execute(
      'INSERT INTO sessions (app, app_name, started_at, ended_at, duration_ms, idle) VALUES (?, ?, ?, ?, ?, 0);',
      [s.$1, s.$2, start, start + dur, dur],
    );
  }
}

void main() {
  test('C digiwelld-usage getInstallMs, range dailyTotals & category timeOfDay',
      () async {
    final dir = Directory.systemTemp.createTempSync('screenguard_wrap_c_');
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
    final installDay = today.subtract(const Duration(days: 10));
    _seedWrapData(db, installDay);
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
    expect(usage.getInstallMs(), installDay.millisecondsSinceEpoch);

    final cycles = WrapReportService.buildCycles(
      installMs: installDay.millisecondsSinceEpoch,
      referenceNow: today,
    );
    expect(cycles.length, 2);
    expect(cycles.first.isComplete, isTrue);
    expect(cycles.last.isComplete, isFalse);

    final c1 = cycles.first;
    final rangeDaily = usage.dailyTotalsForRange(c1.from, c1.to);
    expect(rangeDaily.length, 7);

    final detail = usage.detailedReport(c1.from, c1.to);
    final cats = (detail['categories'] as List).cast<Map>();
    expect(cats.first['category'], 'Productivity & Work');
    final cat1Tod = cats.first['timeOfDay'] as Map;
    expect(cat1Tod['afternoonMs'], 120 * 60 * 1000);

    final cat2Tod = cats[1]['timeOfDay'] as Map;
    expect(cat2Tod['morningMs'], 60 * 60 * 1000);
  });

  test('WrapReportService notifies once per newly completed 7-day cycle',
      () async {
    final dir = Directory.systemTemp.createTempSync('screenguard_wrap_notify_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final db = DatabaseService();
    db.init(path: '${dir.path}/usage.db');
    addTearDown(() => db.db.dispose());

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final installDay = today.subtract(const Duration(days: 8));
    _seedWrapData(db, installDay);

    final api = ScreenGuardApi.fromTransport(
      InProcessTransport(ScreenGuardDispatch(db: db, allowStorage: false)),
    );

    final notifiedCycles = <int>[];
    final first = await WrapReportService.checkAndNotifyIfCompleted(
      usage: api.usage,
      policy: api.policy,
      nowOverride: today,
      onNotifyOverride: ({required cycleNumber, required cycle}) async {
        notifiedCycles.add(cycleNumber);
      },
    );
    expect(first, 1);
    expect(notifiedCycles, [1]);

    // Second check in the same cycle does not re-notify.
    final second = await WrapReportService.checkAndNotifyIfCompleted(
      usage: api.usage,
      policy: api.policy,
      nowOverride: today,
      onNotifyOverride: ({required cycleNumber, required cycle}) async {
        notifiedCycles.add(cycleNumber);
      },
    );
    expect(second, isNull);
    expect(notifiedCycles, [1]);
  });

  testWidgets(
      'ReportsScreen opens 7-Day Wrap with hero category, scrollable peak times, and Top 3 apps',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('screenguard_wrap_ui_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final db = DatabaseService();
    db.init(path: '${dir.path}/usage.db');
    addTearDown(() => db.db.dispose());

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final installDay = today.subtract(const Duration(days: 10));
    _seedWrapData(db, installDay);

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

    expect(find.text('7-Day Wrap'), findsOneWidget);
    await tester.tap(find.text('7-Day Wrap'));
    await tester.pumpAndSettle();

    expect(find.byType(WrapReportScreen), findsOneWidget);
    expect(find.text('7-Day Wrap #1'), findsOneWidget);
    expect(find.text('TOP CATEGORY'), findsOneWidget);
    expect(find.text('Productivity & Work'), findsWidgets);

    // Scroll to Peak usage times and page across Total -> #1 Cat -> #2 Cat.
    await tester.dragUntilVisible(
      find.text('Peak usage times'),
      find.byType(Scrollable).first,
      const Offset(0, -250),
    );
    expect(find.text('All Screen Time'), findsOneWidget);

    await tester.tap(find.byTooltip('Next peak view'));
    await tester.pumpAndSettle();
    expect(find.text('Peak hours for your #1 category'), findsOneWidget);

    await tester.tap(find.byTooltip('Next peak view'));
    await tester.pumpAndSettle();
    expect(find.text('Peak hours for your #2 category'), findsOneWidget);

    // Scroll to Top 3 apps overall: 4th app (VLC, lowest duration) is omitted.
    await tester.dragUntilVisible(
      find.text('Most used apps'),
      find.byType(Scrollable).first,
      const Offset(0, -250),
    );
    expect(find.text('Top 3 apps in this 7-day Wrap · Tap for 7-day trend'),
        findsOneWidget);
    expect(find.text('VLC'), findsNothing);
  });

  testWidgets('FocusScreen uses horizontal Apps to block scroller with arrows',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('screenguard_focus_ui_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final db = DatabaseService();
    db.init(path: '${dir.path}/usage.db');
    addTearDown(() => db.db.dispose());

    final now = DateTime.now();
    for (var i = 0; i < 15; i++) {
      db.db.execute(
        'INSERT INTO sessions (app, app_name, started_at, ended_at, duration_ms, idle) VALUES (?, ?, ?, ?, ?, 0);',
        [
          'app_$i',
          'Sample App $i',
          now.subtract(Duration(hours: i + 1)).millisecondsSinceEpoch,
          now.subtract(Duration(hours: i)).millisecondsSinceEpoch,
          3600000,
        ],
      );
    }

    final api = ScreenGuardApi.fromTransport(
      InProcessTransport(ScreenGuardDispatch(db: db, allowStorage: false)),
    );

    await tester.pumpWidget(
      Provider<ScreenGuardApi>.value(
        value: api,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: FocusScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Apps to block'), findsOneWidget);
    expect(find.byTooltip('More apps'), findsOneWidget);
    expect(find.byTooltip('Previous apps'), findsOneWidget);

    final grid = tester.widget<GridView>(find.byType(GridView));
    expect(grid.scrollDirection, Axis.horizontal);
  });

  testWidgets(
      'DashboardScreen moves goal button into hero card, shows category bar, and horizontal icon+name grid without switch',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('screenguard_today_ui_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final db = DatabaseService();
    db.init(path: '${dir.path}/usage.db');
    addTearDown(() => db.db.dispose());

    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day, 0, 5);
    if (now.isAfter(start.add(const Duration(minutes: 45)))) {
      db.db.execute(
        'INSERT INTO sessions (app, app_name, started_at, ended_at, duration_ms, idle) VALUES (?, ?, ?, ?, ?, 0);',
        [
          'code',
          'VS Code',
          start.millisecondsSinceEpoch,
          start.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
          30 * 60 * 1000,
        ],
      );
      db.db.execute(
        'INSERT INTO sessions (app, app_name, started_at, ended_at, duration_ms, idle) VALUES (?, ?, ?, ?, ?, 0);',
        [
          'firefox',
          'Firefox',
          start.add(const Duration(minutes: 31)).millisecondsSinceEpoch,
          start.add(const Duration(minutes: 41)).millisecondsSinceEpoch,
          10 * 60 * 1000,
        ],
      );
    }

    final api = ScreenGuardApi.fromTransport(
      InProcessTransport(ScreenGuardDispatch(db: db, allowStorage: false)),
    );

    await tester.pumpWidget(
      Provider<ScreenGuardApi>.value(
        value: api,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: DashboardScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Set daily goal'), findsOneWidget);
    // No List/Grid layout switch on Today.
    expect(find.text('Grid'), findsNothing);
    expect(find.text('List'), findsNothing);

    await tester.dragUntilVisible(
      find.text('Most used apps'),
      find.byType(Scrollable).first,
      const Offset(0, -300),
    );
    expect(find.text('Productivity & Work'), findsWidgets);
    expect(find.byType(GridView), findsOneWidget);
    final grid = tester.widget<GridView>(find.byType(GridView));
    expect(grid.scrollDirection, Axis.horizontal);
    expect(find.text('VS Code'), findsWidgets);
  });
}
