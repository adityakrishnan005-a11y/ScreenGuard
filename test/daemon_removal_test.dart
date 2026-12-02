import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/services/daemon_service.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/widgets/daemon_status_banner.dart';

class _FakeDaemonService extends DaemonService {
  _FakeDaemonService({
    required bool binaries,
    required bool serviceInstalled,
    required bool running,
    bool incompatible = false,
  })  : _binaries = binaries,
        _serviceInstalled = serviceInstalled,
        _running = running,
        _incompatible = incompatible;

  final bool _binaries;
  final bool _serviceInstalled;
  final bool _running;
  final bool _incompatible;

  int installCalls = 0;
  int stopIncompatibleCalls = 0;

  @override
  void init() {}

  @override
  bool get hasCompatibleBinaries => _binaries;

  @override
  bool get isServiceInstalled => _serviceInstalled;

  @override
  bool get isInstalled => _binaries && _serviceInstalled;

  @override
  bool get isRunning => _running;

  @override
  bool get hasIncompatibleRunningDaemon => _incompatible;

  @override
  Future<bool> checkInstalled() async => isInstalled;

  @override
  Future<bool> checkStatus() async => _running;

  @override
  Future<bool> installDaemon({bool enableAutostart = true}) async {
    installCalls++;
    return true;
  }

  @override
  Future<void> stopIncompatibleDaemon() async {
    stopIncompatibleCalls++;
  }
}

void main() {
  test('unitContentMatchesBinary checks ExecStart / Exec lines', () {
    expect(
      DaemonService.unitContentMatchesBinary(
        '[Service]\nExecStart=/home/u/.local/opt/screenguard/digiwelld --daemon /home/u/.local/opt/screenguard/screenguard-daemon\n',
        '/home/u/.local/opt/screenguard/digiwelld',
      ),
      isTrue,
    );
    expect(
      DaemonService.unitContentMatchesBinary(
        '[Service]\nExecStart=/usr/bin/screenguard-daemon\n',
        '/home/u/.local/opt/screenguard/screenguard-daemon',
      ),
      isFalse,
    );
  });

  testWidgets(
      'DaemonStatusBanner offers one-click Install daemon when compatible binaries exist but service is removed',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('screenguard_banner_1_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final db = DatabaseService();
    db.init(path: '${dir.path}/usage.db');
    addTearDown(db.db.dispose);

    final api = ScreenGuardApi.forGui(
      db: db,
      brokerSocket: '${dir.path}/missing.sock',
    );
    final fakeDaemon = _FakeDaemonService(
      binaries: true,
      serviceInstalled: false,
      running: false,
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ScreenGuardApi>.value(value: api),
          ChangeNotifierProvider<DaemonService>.value(value: fakeDaemon),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: DaemonStatusBanner()),
        ),
      ),
    );

    expect(find.textContaining('Daemon not running'), findsOneWidget);
    expect(find.text('Install daemon'), findsOneWidget);
    expect(find.text('Start now'), findsNothing);

    await tester.tap(find.text('Install daemon'));
    await tester.pump();
    expect(fakeDaemon.installCalls, 1);
  });

  testWidgets(
      'DaemonStatusBanner shows Stop old daemon when an incompatible daemon is running',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('screenguard_banner_2_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final db = DatabaseService();
    db.init(path: '${dir.path}/usage.db');
    addTearDown(db.db.dispose);

    final api = ScreenGuardApi.forGui(
      db: db,
      brokerSocket: '${dir.path}/missing.sock',
    );
    final fakeDaemon = _FakeDaemonService(
      binaries: false,
      serviceInstalled: false,
      running: false,
      incompatible: true,
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ScreenGuardApi>.value(value: api),
          ChangeNotifierProvider<DaemonService>.value(value: fakeDaemon),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: DaemonStatusBanner()),
        ),
      ),
    );

    expect(find.textContaining('Incompatible background daemon'), findsOneWidget);
    expect(find.text('Stop old daemon'), findsOneWidget);
    expect(find.text('How to install'), findsOneWidget);

    await tester.tap(find.text('Stop old daemon'));
    await tester.pump();
    expect(fakeDaemon.stopIncompatibleCalls, 1);

    await tester.tap(find.text('How to install'));
    await tester.pumpAndSettle();
    expect(find.text('Install Background Daemon'), findsOneWidget);
  });
}
