import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/crash_reporter.dart';
import 'package:screenguard/services/telemetry_preferences.dart';

/// The diagnostics switch has three jobs:
///
///   * it stays ON by default (the long-standing behaviour),
///   * it can be turned off, and
///   * a build without a diagnostics endpoint transmits nothing at all.
///
/// The third one is what lets a distro package ship the app without
/// inheriting the maintainer's Sentry credentials.
void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('sg_telemetry_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('telemetry preferences', () {
    test('diagnostics are enabled by default', () {
      expect(TelemetryPreferences.isEnabled(dataDir: tempDir.path), isTrue);
    });

    test('the preference is shared with the crash reporter', () {
      TelemetryPreferences.setEnabled(false, dataDir: tempDir.path);
      expect(TelemetryPreferences.isEnabled(dataDir: tempDir.path), isFalse);
      expect(
        CrashReporter(dataDir: tempDir.path).isReportingEnabled(),
        isFalse,
      );

      TelemetryPreferences.setEnabled(true, dataDir: tempDir.path);
      expect(
        CrashReporter(dataDir: tempDir.path).isReportingEnabled(),
        isTrue,
      );
    });

    test('the stored flag lives in telemetry.json', () {
      TelemetryPreferences.setEnabled(false, dataDir: tempDir.path);
      final file = File('${tempDir.path}/telemetry.json');
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), contains('"enabled":false'));
    });
  });

  group('a build without an endpoint', () {
    test('the reporter is not configured', () {
      final reporter = CrashReporter(dataDir: tempDir.path);
      expect(reporter.isConfigured, isFalse);
    });

    test('nothing is sent even with diagnostics switched on', () async {
      final reporter = CrashReporter(dataDir: tempDir.path);
      expect(reporter.isReportingEnabled(), isTrue);

      final sent = await reporter.sendToSentry(
        level: 'info',
        message: 'must not leave the machine',
      );
      expect(sent, isFalse);
    });

    test('the daily ping is neither sent nor queued', () async {
      final reporter = CrashReporter(dataDir: tempDir.path);
      await reporter.maybeSendDailyActivePing();

      // Nothing was queued: a build with nowhere to send must not keep a
      // retry backlog that can never drain.
      final file = File('${tempDir.path}/telemetry.json');
      if (file.existsSync()) {
        expect(file.readAsStringSync(), isNot(contains('ping_outbox')));
      }
    });
  });

  group('the compile-time endpoint', () {
    test('is absent in a plain test build', () {
      // The test suite does not pass --dart-define, so a build made from it
      // has no endpoint. This is the state a distro package would be in.
      expect(TelemetryPreferences.isConfigured, isFalse);
      expect(TelemetryPreferences.sentryKey, isEmpty);
      expect(TelemetryPreferences.sentryEndpoint, isEmpty);
    });
  });
}
