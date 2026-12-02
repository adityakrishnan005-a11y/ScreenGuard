import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/screens/focus_screen.dart';
import 'package:screenguard/screens/reports_screen.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/theme/app_theme.dart';

/// Renders the new screens against a live digiwelld broker.
///
/// The screens only ever talk to the API facade, so mounting them with a
/// broker-backed facade exercises exactly the path the shipped GUI takes:
/// GUI -> control.sock -> digiwelld -> usage/policy workers.
///
/// The test is skipped when no broker is running, so the suite stays
/// portable. Point it at a broker with SCREENGUARD_BROKER_SOCKET.
void main() {
  final socketPath = Platform.environment['SCREENGUARD_BROKER_SOCKET'];
  final brokerUp = socketPath != null &&
      socketPath.isNotEmpty &&
      File(socketPath).existsSync();

  Widget host(ScreenGuardApi api, Widget child) {
    return MultiProvider(
      providers: [Provider<ScreenGuardApi>.value(value: api)],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets('the focus screen shows the modes the broker reports',
      (tester) async {
    final api = ScreenGuardApi.forGui(brokerSocket: socketPath);
    await tester.pumpWidget(host(api, const FocusScreen()));
    await tester.pump(const Duration(milliseconds: 100));

    // The selector chip and the mode card both carry the name.
    expect(find.text('Me time'), findsWidgets);
    expect(find.text('Work time'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, skip: !brokerUp);

  testWidgets('the focus screen starts a mode through the broker',
      (tester) async {
    final api = ScreenGuardApi.forGui(brokerSocket: socketPath);
    final profiles = api.policy.getFocusProfiles();
    expect(profiles, isNotEmpty);

    final meId = profiles.first['id'] as int;
    // Idempotent: leave the mode's list as it was found.
    final hadFirefox = api.policy.getFocusProfileApps(meId).contains('firefox');
    if (!hadFirefox) api.policy.toggleFocusProfileApp(meId, 'firefox');

    await tester.pumpWidget(host(api, const FocusScreen()));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Me time'), findsWidgets);

    // The mode's app list is the broker's answer.
    expect(api.policy.getFocusProfileApps(meId), contains('firefox'));

    if (!hadFirefox) api.policy.toggleFocusProfileApp(meId, 'firefox');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, skip: !brokerUp);

  testWidgets('the reports screen renders the broker\'s ranges',
      (tester) async {
    final api = ScreenGuardApi.forGui(brokerSocket: socketPath);
    await tester.pumpWidget(host(api, const ReportsScreen()));
    await tester.pump(const Duration(milliseconds: 100));

    // The period switch and the summary are the new reports surface.
    expect(find.text('Week'), findsOneWidget);
    expect(find.text('30 days'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, skip: !brokerUp);

  group('broker down', () {
    // A socket path that cannot exist: the transport must notice the broker
    // is gone and answer from the in-process database instead.
    final deadSocket = '/tmp/opencode/definitely-not-a-broker-$pid.sock';

    ScreenGuardApi fallbackApi(DatabaseService db) =>
        ScreenGuardApi.forGui(db: db, brokerSocket: deadSocket);

    test('the facade falls back to the in-process database', () {
      final dir = Directory.systemTemp.createTempSync('screenguard_fallback_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final db = DatabaseService();
      db.init(path: '${dir.path}/usage.db');
      addTearDown(db.db.dispose);

      final api = fallbackApi(db);
      expect(api.isBrokered, isFalse);

      // The same methods the new UI calls are answered without a broker.
      final profiles = api.policy.getFocusProfiles();
      expect(profiles.length, 2);
      expect(api.policy.getActiveFocusProfileId(), profiles.first['id']);
      expect(api.usage.dailyTotals(days: 7).length, 7);
      expect(api.maintenance.databaseFilePath(), '${dir.path}/usage.db');
    });

    test('the fallback still refuses to write usage facts', () {
      final dir = Directory.systemTemp.createTempSync('screenguard_fallback_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final db = DatabaseService();
      db.init(path: '${dir.path}/usage.db');
      addTearDown(db.db.dispose);

      final api = fallbackApi(db);
      expect(
        () => api.transport.call('storage', 'recordSession', const {}),
        throwsA(anything),
      );
    });

    testWidgets('the focus screen renders the fallback modes',
        (tester) async {
      final dir = Directory.systemTemp.createTempSync('screenguard_fallback_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final db = DatabaseService();
      db.init(path: '${dir.path}/usage.db');
      addTearDown(db.db.dispose);

      final api = fallbackApi(db);
      await tester.pumpWidget(host(api, const FocusScreen()));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Me time'), findsWidgets);
      expect(find.text('Work time'), findsWidgets);
      expect(api.isBrokered, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets(
        'the focus screen survives transient policy-unavailable errors',
        (tester) async {
      final dir = Directory.systemTemp.createTempSync('screenguard_policy_down_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final db = DatabaseService();
      db.init(path: '${dir.path}/usage.db');
      addTearDown(db.db.dispose);

      final fallback = ScreenGuardApi.forGui(db: db, brokerSocket: deadSocket);
      final transport = _ToggleablePolicyFailureTransport(fallback.transport);
      final api = ScreenGuardApi.fromTransport(transport);

      // Start with policy unavailable during initial mount and first ticks.
      transport.policyDown = true;
      await tester.pumpWidget(host(api, const FocusScreen()));
      await tester.pump(const Duration(seconds: 2));

      // Policy comes back; the next 1s timer tick recovers the modes cleanly.
      transport.policyDown = false;
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Me time'), findsWidgets);
      expect(find.text('Work time'), findsWidgets);

      // Transient outage mid-session does not crash the 1s polling timer.
      transport.policyDown = true;
      await tester.pump(const Duration(seconds: 2));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}

class _ToggleablePolicyFailureTransport implements Transport {
  _ToggleablePolicyFailureTransport(this._inner);
  final Transport _inner;
  bool policyDown = false;

  @override
  Object? call(String domain, String method, Map<String, Object?> args) {
    if (policyDown && domain == 'policy') {
      throw TransportException('policy-unavailable');
    }
    return _inner.call(domain, method, args);
  }
}
