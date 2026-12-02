import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/api/dispatch.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/services/d_version.dart';
import 'package:screenguard/services/daemon_service.dart';
import 'package:screenguard/services/db.dart';

/// Spawns a tiny AF_UNIX server in a background isolate because
/// [BrokerTransport] uses blocking FFI socket I/O.
Future<(Isolate, ReceivePort, String)> _startMockBroker(
  String compatReply,
) async {
  final dir = Directory.systemTemp.createTempSync('screenguard_dver_sock_');
  final sockPath = '${dir.path}/control.sock';
  final ready = ReceivePort();
  final iso = await Isolate.spawn(_brokerMain, <Object?>[
    ready.sendPort,
    sockPath,
    compatReply,
  ]);
  await ready.first;
  return (iso, ready, sockPath);
}

void _brokerMain(List<Object?> args) async {
  final send = args[0]! as SendPort;
  final sockPath = args[1]! as String;
  final compatReply = args[2]! as String;

  final server = await ServerSocket.bind(
    InternetAddress(sockPath, type: InternetAddressType.unix),
    0,
  );
  send.send('ready');

  await for (final client in server) {
    final buf = <int>[];
    await for (final chunk in client) {
      buf.addAll(chunk);
      if (buf.contains(0x0a)) break;
    }
    final line = utf8.decode(buf).trim();
    if (line.startsWith('system compat')) {
      client.write('$compatReply\n');
    } else {
      client.write('err unexpected-domain-call\n');
    }
    await client.flush();
    await client.close();
  }
}

class _CountingFallback implements Transport {
  int calls = 0;

  @override
  Object? call(String domain, String method, Map<String, Object?> args) {
    calls++;
    return 42;
  }
}

void main() {
  test('ScreenGuardDispatch system.compat returns current D-version', () {
    final dir = Directory.systemTemp.createTempSync('screenguard_dispatch_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final db = DatabaseService();
    db.init(path: '${dir.path}/usage.db');
    addTearDown(db.db.dispose);

    final dispatch = ScreenGuardDispatch(db: db, allowStorage: false);
    final res = dispatch.call('system', 'compat', const {}) as Map;
    expect(res['d_version'], DVersion.current);
  });

  test('BrokerTransport rejects pre-D-version (unknown-method) broker',
      () async {
    final (iso, port, sockPath) = await _startMockBroker('err unknown-method');
    addTearDown(() {
      port.close();
      iso.kill(priority: Isolate.immediate);
      Directory(File(sockPath).parent.path).deleteSync(recursive: true);
    });

    final transport = BrokerTransport(
      socketPath: sockPath,
      expectedDVersion: DVersion.current,
    );
    expect(
      () => transport.call('usage', 'todayTotalMs', const {}),
      throwsA(
        isA<TransportException>()
            .having((e) => e.reason, 'reason', 'd-version-mismatch'),
      ),
    );
  });

  test('BrokerTransport rejects mismatched D-version and AutoTransport never forwards',
      () async {
    final (iso, port, sockPath) = await _startMockBroker(
      'ok {"d_version":999,"compatible":true}',
    );
    addTearDown(() {
      port.close();
      iso.kill(priority: Isolate.immediate);
      Directory(File(sockPath).parent.path).deleteSync(recursive: true);
    });

    final primary = BrokerTransport(
      socketPath: sockPath,
      expectedDVersion: DVersion.current,
    );
    final fallback = _CountingFallback();
    final auto = AutoTransport(primary: primary, fallback: fallback);

    final result = auto.call('usage', 'todayTotalMs', const {});
    expect(result, 42);
    expect(fallback.calls, 1);
    expect(auto.incompatibleBroker, isTrue);
    expect(auto.usedFallback, isTrue);
  });

  test('user-local findOwnedBinaryPath never falls back to system paths', () {
    final prefix = Directory.systemTemp.createTempSync('screenguard_owned_');
    addTearDown(() => prefix.deleteSync(recursive: true));

    final appDir = Directory('${prefix.path}/opt/screenguard')
      ..createSync(recursive: true);
    final uiExe = File('${appDir.path}/screenguard')..writeAsStringSync('ui');

    expect(
      DaemonService.findInstalledDaemonPath(executablePath: uiExe.path),
      isNull,
    );

    final daemon = File('${appDir.path}/screenguard-daemon')
      ..writeAsStringSync('d');
    expect(
      DaemonService.findInstalledDaemonPath(executablePath: uiExe.path),
      daemon.path,
    );
  });

  test('verifyBinaryDVersion rejects scripts without matching --d-version',
      () async {
    final dir = Directory.systemTemp.createTempSync('screenguard_bin_dver_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final good = File('${dir.path}/good')
      ..writeAsStringSync('#!/bin/sh\necho ${DVersion.current}\n');
    final old = File('${dir.path}/old')
      ..writeAsStringSync('#!/bin/sh\nexit 2\n');
    final wrong = File('${dir.path}/wrong')
      ..writeAsStringSync('#!/bin/sh\necho 999\n');
    await Process.run('chmod', ['+x', good.path, old.path, wrong.path]);

    expect(await DaemonService.verifyBinaryDVersion(good.path), isTrue);
    expect(await DaemonService.verifyBinaryDVersion(old.path), isFalse);
    expect(await DaemonService.verifyBinaryDVersion(wrong.path), isFalse);
  });
}
