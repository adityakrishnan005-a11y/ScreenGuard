import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/services/d_version.dart';

void main() {
  test('C binaries expose --d-version and digiwelld rejects mismatched child',
      () async {
    final dir = Directory.systemTemp.createTempSync('screenguard_compat_c_');
    addTearDown(() => dir.deleteSync(recursive: true));

    Future<String> compile(String src, String outName,
        {int? dVersionOverride, bool sqlite = false}) async {
      final outPath = '${dir.path}/$outName';
      final args = <String>[
        '-O2',
        '-Wall',
        '-Wextra',
        '-Werror',
        if (src != 'src/digiwelld.c') '-std=c99',
        if (dVersionOverride != null)
          '-DSCREENGUARD_D_VERSION=$dVersionOverride',
        '-o',
        outPath,
        src,
        if (sqlite) '-lsqlite3',
      ];
      final res = await Process.run('cc', args);
      expect(res.exitCode, 0, reason: 'cc $src failed: ${res.stderr}');
      return outPath;
    }

    final digiwelld = await compile('src/digiwelld.c', 'digiwelld');
    final session = await compile('src/session.c', 'digiwelld-session');
    final usage =
        await compile('src/usage.c', 'digiwelld-usage', sqlite: true);
    final policy =
        await compile('src/policy.c', 'digiwelld-policy', sqlite: true);
    final store =
        await compile('src/store.c', 'digiwelld-store', sqlite: true);
    final badPolicy = await compile(
      'src/policy.c',
      'bad-policy',
      dVersionOverride: 99,
      sqlite: true,
    );

    for (final bin in [digiwelld, session, usage, policy, store]) {
      final r = await Process.run(bin, const ['--d-version']);
      expect(r.exitCode, 0, reason: '$bin --d-version failed');
      expect(r.stdout.toString().trim(), '${DVersion.current}');
    }

    // Fake D1 daemon that just sleeps cleanly if spawned.
    final fakeDaemon = '${dir.path}/fake-daemon';
    File(fakeDaemon).writeAsStringSync(
      '#!/bin/sh\nif [ "\$1" = "--d-version" ]; then echo ${DVersion.current}; exit 0; fi\nsleep 5\n',
    );
    await Process.run('chmod', ['+x', fakeDaemon]);

    // Launch digiwelld with a mismatched D99 policy worker: digiwelld must
    // refuse to spawn children and report compatible=false on system compat.
    final runtimeDir = '${dir.path}/rt';
    Directory(runtimeDir).createSync();
    final proc = await Process.start(digiwelld, [
      '--runtime',
      runtimeDir,
      '--daemon',
      fakeDaemon,
      '--policy-worker',
      badPolicy,
    ]);
    addTearDown(() async {
      proc.kill(ProcessSignal.sigterm);
      await proc.exitCode;
    });

    final sockPath = '$runtimeDir/control.sock';
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!File(sockPath).existsSync()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('digiwelld did not bind $sockPath in time');
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    final raw = BrokerTransport(socketPath: sockPath)
        .call('system', 'compat', const {}) as Map;
    expect(raw['d_version'], DVersion.current);
    expect(raw['compatible'], isFalse);
    expect(raw['daemon'], 'incompatible');

    expect(
      () => BrokerTransport(
        socketPath: sockPath,
        expectedDVersion: DVersion.current,
      ).call('usage', 'todayTotalMs', const {}),
      throwsA(
        isA<TransportException>()
            .having((e) => e.reason, 'reason', 'd-version-mismatch'),
      ),
    );
  });
}
