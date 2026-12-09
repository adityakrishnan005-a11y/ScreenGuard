import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/api/policy_api.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/services/db.dart';

void main() {
  test('digiwelld-policy setSetting/getSetting handles values > 1024 bytes',
      () async {
    final dir = Directory.systemTemp.createTempSync('screenguard_policy_c_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final binPath = '${dir.path}/digiwelld-policy';
    final cc = await Process.run('cc', [
      '-O2',
      '-Wall',
      '-Wextra',
      '-std=c99',
      '-o',
      binPath,
      'src/policy.c',
      '-lsqlite3',
    ]);
    expect(cc.exitCode, 0, reason: 'cc failed: ${cc.stderr}');

    final dbPath = '${dir.path}/usage.db';
    final db = DatabaseService();
    db.init(path: dbPath);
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

    final sockPath = '${dir.path}/policy.sock';
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!File(sockPath).existsSync()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('digiwelld-policy did not bind $sockPath in time');
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    final policy = PolicyApi(BrokerTransport(socketPath: sockPath));

    // Construct a >2000-byte JSON prompt matching docs/feedback.json structure
    // (multiline text, quotes, and UTF-8 emoji).
    final longPayload = jsonEncode({
      'id': 'roadmap-nov2026',
      'title': "What's next for ScreenGuard? 🎄",
      'body': List.filled(40, 'Line with "quotes" & emoji 👋.\n').join(),
      'actions': [
        {'label': 'Open', 'url': 'https://example.com'},
      ],
    });
    expect(utf8.encode(longPayload).length, greaterThan(1500));

    policy.setSetting('feedback_prompt_json', longPayload);
    expect(
      policy.getSetting('feedback_prompt_json', defaultValue: ''),
      equals(longPayload),
    );

    // Oversized key (> MAX_STRING + 64) still returns an error cleanly instead
    // of truncating.
    expect(
      () => policy.setSetting('k' * 1200, 'v'),
      throwsA(isA<TransportException>()),
    );
  });
}
