import 'dart:convert';
import 'dart:io';

import 'dispatch.dart';
import 'sync_unix_socket.dart';
import 'wire.dart';

/// Anything that can answer a `<domain> <method> <json>` request.
///
/// The daemon answers in-process. The GUI answers through digiwelld, which
/// owns the socket, the uid check and the routing table. Both paths use
/// the same [ScreenGuardDispatch], so a method cannot behave differently
/// depending on which side of the boundary it was called from.
abstract class Transport {
  Object? call(String domain, String method, Map<String, Object?> args);
}

/// A request the transport could not deliver or the daemon refused.
class TransportException implements Exception {
  TransportException(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// `/run/user/<uid>` when the session provides it, else a per-uid directory
/// under /tmp. digiwelld uses the exact same rule, so both sides agree.
String runtimeDirectory() {
  final env = Platform.environment['XDG_RUNTIME_DIR'];
  if (env != null && env.isNotEmpty) return '$env/screenguard';
  var uid = Platform.environment['UID'];
  if (uid == null || uid.isEmpty) {
    try {
      final r = Process.runSync('id', const ['-u']);
      uid = (r.stdout as String).trim();
    } catch (_) {
      uid = '0';
    }
  }
  return '/tmp/screenguard-$uid';
}

String brokerSocketPath() => '${runtimeDirectory()}/control.sock';
String daemonSocketPath() => '${runtimeDirectory()}/daemon.sock';

/// Answers requests by calling the dispatch table directly. Used by the
/// daemon, and by the GUI only as a fallback when no digiwelld is running.
class InProcessTransport implements Transport {
  InProcessTransport(this.dispatch);
  final ScreenGuardDispatch dispatch;

  @override
  Object? call(String domain, String method, Map<String, Object?> args) {
    try {
      return dispatch.call(domain, method, args);
    } on DispatchException catch (e) {
      throw TransportException(e.reason);
    }
  }
}

/// Answers requests by opening the dispatch table on first use. The GUI uses
/// this so it does not touch SQLite at all while digiwelld is serving it.
class LocalTransport implements Transport {
  LocalTransport(this._open);

  final ScreenGuardDispatch Function() _open;
  ScreenGuardDispatch? _dispatch;

  @override
  Object? call(String domain, String method, Map<String, Object?> args) {
    final dispatch = _dispatch ??= _open();
    try {
      return dispatch.call(domain, method, args);
    } on DispatchException catch (e) {
      throw TransportException(e.reason);
    }
  }
}

/// A blocking unix-socket client. Synchronous on purpose: the domain façade
/// is synchronous, and a local socket round trip costs microseconds.
class BrokerTransport implements Transport {
  BrokerTransport({String? socketPath, this.expectedDVersion})
      : socketPath = socketPath ?? brokerSocketPath();

  final String socketPath;

  /// When non-null, verifies `system compat` reports this exact `d_version`
  /// before forwarding any other request. Any pre-D-version broker
  /// (`err unknown-method`) or mismatched version throws
  /// `TransportException('d-version-mismatch')`.
  final int? expectedDVersion;
  bool _compatVerified = false;

  void resetCompatCache() {
    _compatVerified = false;
  }

  @override
  Object? call(String domain, String method, Map<String, Object?> args) {
    final isCompatProbe = domain == 'system' && method == 'compat';
    if (expectedDVersion != null && !_compatVerified && !isCompatProbe) {
      _verifyCompat();
    }
    try {
      return _rawCall(domain, method, args);
    } on TransportException catch (e) {
      if (e.reason == 'broker-unreachable' ||
          e.reason == 'broker-connect-failed' ||
          e.reason == 'broker-timeout' ||
          e.reason == 'empty-response' ||
          e.reason == 'transport-failed') {
        _compatVerified = false;
      }
      rethrow;
    }
  }

  void _verifyCompat() {
    final Object? reply;
    try {
      reply = _rawCall('system', 'compat', const {});
    } on TransportException catch (e) {
      if (e.reason == 'unknown-method' || e.reason == 'malformed-response') {
        throw TransportException('d-version-mismatch');
      }
      rethrow;
    }
    if (reply is! Map) {
      throw TransportException('d-version-mismatch');
    }
    final dver = (reply['d_version'] as num?)?.toInt();
    final compatible = reply['compatible'] != false;
    if (dver != expectedDVersion || !compatible) {
      throw TransportException('d-version-mismatch');
    }
    _compatVerified = true;
  }

  Object? _rawCall(String domain, String method, Map<String, Object?> args) {
    final request = '$domain $method ${encodeWire(args)}\n';

    SyncUnixSocket socket;
    try {
      socket = SyncUnixSocket.connect(socketPath);
    } on SyncSocketException catch (e) {
      // The control socket itself is not there. Distinct from "digiwelld is
      // up but the daemon is down": only this one may be bypassed.
      throw TransportException(
        isUnreachableErrno(e.errno) ? 'broker-unreachable' : 'broker-connect-failed',
      );
    }

    try {
      socket.writeAll(utf8.encode(request));

      final acc = <int>[];
      var complete = false;
      while (acc.length < 4 * 1024 * 1024 && !complete) {
        final chunk = socket.readSome(65536);
        if (chunk.isEmpty) break;
        for (final byte in chunk) {
          if (byte == 0x0a) {
            complete = true;
            break;
          }
          acc.add(byte);
        }
      }
      if (acc.isEmpty) throw TransportException('empty-response');
      if (acc.isNotEmpty && acc.last == 0x0d) acc.removeLast();
      final line = utf8.decode(acc, allowMalformed: true);

      if (line.startsWith('ok ')) {
        return decodeWire(line.substring(3));
      }
      if (line.startsWith('ok')) return null;
      if (line.startsWith('err ')) {
        throw TransportException(line.substring(4));
      }
      throw TransportException('malformed-response');
    } on TransportException {
      rethrow;
    } on SyncSocketException catch (e) {
      throw TransportException(isTimeoutErrno(e.errno) ? 'broker-timeout' : 'transport-failed');
    } catch (_) {
      throw TransportException('transport-failed');
    } finally {
      socket.close();
    }
  }
}

/// Tries the broker first. When the broker *socket* is missing—or when the
/// running broker fails the `D-version` compatibility handshake—it refuses to
/// interact with the incompatible broker and answers from the read-only
/// in-process dispatch instead.
///
/// A compatible broker that is up but whose daemon is down is never bypassed:
/// the honest answer is `err daemon-unavailable`.
class AutoTransport implements Transport {
  AutoTransport({required this.primary, required this.fallback});

  final Transport primary;
  final Transport fallback;

  /// Whether the most recent call was answered in-process. Starts true: until
  /// a call actually succeeds through the broker, nothing is brokered.
  bool usedFallback = true;

  /// True when the broker socket responded with a `D-version` mismatch.
  bool incompatibleBroker = false;

  @override
  Object? call(String domain, String method, Map<String, Object?> args) {
    try {
      final result = primary.call(domain, method, args);
      usedFallback = false;
      incompatibleBroker = false;
      return result;
    } on TransportException catch (e) {
      if (e.reason == 'd-version-mismatch') {
        incompatibleBroker = true;
        usedFallback = true;
        return fallback.call(domain, method, args);
      }
      if (e.reason != 'broker-unreachable') rethrow;
    }
    incompatibleBroker = false;
    usedFallback = true;
    return fallback.call(domain, method, args);
  }
}
