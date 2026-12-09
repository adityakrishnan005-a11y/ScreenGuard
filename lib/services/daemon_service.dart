import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/services/d_version.dart';

class DaemonService extends ChangeNotifier {
  static const _supervisorUnit = 'digiwelld.service';
  static const _fallbackUnit = 'screenguard.service';
  static const _legacyBrokerUnit = 'screenguard-broker.service';

  static const _processNames = <String>[
    'digiwelld',
    'screenguard-daemon',
    'digiwelld-session',
    'digiwelld-usage',
    'digiwelld-policy',
    'digiwelld-store',
  ];

  bool _isRunning = false;
  bool _isAutostartEnabled = false;
  bool _hasCompatibleBinaries = false;
  bool _isServiceInstalled = false;
  bool _hasIncompatibleRunningDaemon = false;
  bool _isLoading = false;
  Timer? _pollTimer;

  final Map<String, ({int mtimeMs, int size, bool ok})> _compatCache = {};

  bool get isRunning => _isRunning;
  bool get isAutostartEnabled => _isAutostartEnabled;
  bool get hasCompatibleBinaries => _hasCompatibleBinaries;
  bool get isServiceInstalled => _isServiceInstalled;
  bool get isInstalled => _hasCompatibleBinaries && _isServiceInstalled;
  bool get hasIncompatibleRunningDaemon => _hasIncompatibleRunningDaemon;
  bool get isLoading => _isLoading;

  DaemonService() {
    init();
  }

  void init() {
    _refreshAll();
    // Poll every 3 seconds to reflect background changes in real time
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _refreshAll();
    });
  }

  Future<void> _refreshAll() async {
    await checkInstalled();
    await checkStatus();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  static Directory _dirForExecutable(String? executablePath) {
    try {
      return File(executablePath ?? Platform.resolvedExecutable).parent;
    } catch (_) {
      return Directory.current;
    }
  }

  static Directory? _userPrefixForDir(Directory dir) {
    final parent = dir.parent;
    if (parent.path.isEmpty || parent.path == '/') return null;
    if (parent.path.split('/').last != 'opt') return null;
    return parent.parent;
  }

  /// Resolves a ScreenGuard binary strictly owned by this installation.
  ///
  /// User-level installs (`<prefix>/opt/screenguard`) only accept sibling
  /// binaries inside the same install directory and never fall back to
  /// `/usr/bin` or `PATH`, preventing stale system packages from shadowing or
  /// hijacking the user install.
  static String? findOwnedBinaryPath(
    String name, {
    String? executablePath,
  }) {
    final guiDir = _dirForExecutable(executablePath);
    try {
      final sibling = File('${guiDir.path}${Platform.pathSeparator}$name');
      if (sibling.existsSync()) return sibling.path;
    } catch (_) {}

    if (_userPrefixForDir(guiDir) != null) {
      return null;
    }

    for (final candidate in <String>[
      '/opt/screenguard/$name',
      '/usr/bin/$name',
      '/usr/local/bin/$name',
    ]) {
      try {
        if (File(candidate).existsSync()) return candidate;
      } catch (_) {}
    }
    return null;
  }

  /// Returns the path to `screenguard-daemon` owned by this install, or `null`.
  static String? findInstalledDaemonPath({String? executablePath}) =>
      findOwnedBinaryPath('screenguard-daemon', executablePath: executablePath);

  static String resolveDaemonPath() =>
      findInstalledDaemonPath() ?? 'screenguard-daemon';

  static String? resolveSupervisorPath() => findOwnedBinaryPath('digiwelld');

  static String? resolveSessionWorkerPath() =>
      findOwnedBinaryPath('digiwelld-session');

  static String? resolveUsageWorkerPath() =>
      findOwnedBinaryPath('digiwelld-usage');

  static String? resolvePolicyWorkerPath() =>
      findOwnedBinaryPath('digiwelld-policy');

  static String? resolveStoreWorkerPath() =>
      findOwnedBinaryPath('digiwelld-store');

  /// Verifies that [binaryPath] reports `--d-version` matching [expectedDVersion].
  static Future<bool> verifyBinaryDVersion(
    String binaryPath, {
    int expectedDVersion = DVersion.current,
  }) async {
    try {
      final res = await Process.run(binaryPath, const ['--d-version'])
          .timeout(const Duration(seconds: 2));
      if (res.exitCode != 0) return false;
      final parsed = int.tryParse(res.stdout.toString().trim());
      return parsed == expectedDVersion;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _verifyCachedDVersion(String binaryPath) async {
    try {
      final stat = File(binaryPath).statSync();
      final mtimeMs = stat.modified.millisecondsSinceEpoch;
      final size = stat.size;
      final cached = _compatCache[binaryPath];
      if (cached != null && cached.mtimeMs == mtimeMs && cached.size == size) {
        return cached.ok;
      }
      final ok = await verifyBinaryDVersion(binaryPath);
      _compatCache[binaryPath] = (mtimeMs: mtimeMs, size: size, ok: ok);
      return ok;
    } catch (_) {
      return false;
    }
  }

  static String _userUnitDir() {
    final home = Platform.environment['HOME'] ?? '';
    return '$home/.config/systemd/user';
  }

  static String _xdgAutostartFile() {
    final home = Platform.environment['HOME'] ?? '';
    return '$home/.config/autostart/screenguard-daemon.desktop';
  }

  static bool unitContentMatchesBinary(String content, String binaryPath) {
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('ExecStart=') || trimmed.startsWith('Exec=')) {
        return trimmed.contains(binaryPath);
      }
    }
    return false;
  }

  Future<bool> _checkServiceRegistered({
    required String daemonPath,
    String? supervisorPath,
  }) async {
    final expectedTarget = supervisorPath ?? daemonPath;
    final unitName = supervisorPath != null ? _supervisorUnit : _fallbackUnit;
    final userUnitFile = File('${_userUnitDir()}/$unitName');
    final userUnitLink = Link('${_userUnitDir()}/$unitName');

    try {
      if (userUnitLink.existsSync() &&
          userUnitLink.targetSync() == '/dev/null') {
        return false;
      }
    } catch (_) {}

    if (userUnitFile.existsSync()) {
      try {
        final content = userUnitFile.readAsStringSync();
        if (unitContentMatchesBinary(content, expectedTarget)) {
          return true;
        }
      } catch (_) {}
    }

    // For system/package installs, a global/system unit may provide digiwelld.
    if (!canRemoveFiles) {
      try {
        final cat = await Process.run('systemctl', ['--user', 'cat', unitName])
            .timeout(const Duration(seconds: 2));
        if (cat.exitCode == 0 &&
            unitContentMatchesBinary(cat.stdout.toString(), expectedTarget)) {
          return true;
        }
      } catch (_) {}
    }

    // Fallback XDG autostart when systemd user units are absent.
    final xdgFile = File(_xdgAutostartFile());
    if (xdgFile.existsSync()) {
      try {
        final content = xdgFile.readAsStringSync();
        if (unitContentMatchesBinary(content, expectedTarget)) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  Future<bool> checkInstalled() async {
    final daemonPath = findInstalledDaemonPath();
    final supervisorPath = resolveSupervisorPath();

    var compatOk = daemonPath != null && await _verifyCachedDVersion(daemonPath);
    if (compatOk && supervisorPath != null) {
      compatOk = await _verifyCachedDVersion(supervisorPath);
    }
    if (compatOk) {
      for (final workerPath in <String?>[
        resolveSessionWorkerPath(),
        resolveUsageWorkerPath(),
        resolvePolicyWorkerPath(),
        resolveStoreWorkerPath(),
      ]) {
        if (workerPath != null && !await _verifyCachedDVersion(workerPath)) {
          compatOk = false;
          break;
        }
      }
    }

    var serviceInstalled = false;
    if (compatOk && daemonPath != null) {
      serviceInstalled = await _checkServiceRegistered(
        daemonPath: daemonPath,
        supervisorPath: supervisorPath,
      );
    }

    if (_hasCompatibleBinaries != compatOk ||
        _isServiceInstalled != serviceInstalled) {
      _hasCompatibleBinaries = compatOk;
      _isServiceInstalled = serviceInstalled;
      notifyListeners();
    }
    return isInstalled;
  }

  /// Starting the supervisor (not the daemon directly) keeps auth, routing
  /// and the crash budget in place on installs without a systemd user session.
  static Future<void> _startDetached() async {
    final daemon = resolveDaemonPath();
    final supervisor = resolveSupervisorPath();
    if (supervisor == null) {
      await Process.start(daemon, [], mode: ProcessStartMode.detached);
      return;
    }
    final worker = resolveSessionWorkerPath();
    final usage = resolveUsageWorkerPath();
    final policy = resolvePolicyWorkerPath();
    final store = resolveStoreWorkerPath();
    await Process.start(
      supervisor,
      [
        '--daemon', daemon,
        if (worker != null) ...['--session-worker', worker],
        if (usage != null) ...['--usage-worker', usage],
        if (policy != null) ...['--policy-worker', policy],
        if (store != null) ...['--store-worker', store],
      ],
      mode: ProcessStartMode.detached,
    );
  }

  static String _autostartExec() {
    final daemon = resolveDaemonPath();
    final supervisor = resolveSupervisorPath();
    if (supervisor == null) return daemon;
    final worker = resolveSessionWorkerPath();
    final usage = resolveUsageWorkerPath();
    final policy = resolvePolicyWorkerPath();
    final store = resolveStoreWorkerPath();
    return [
      supervisor,
      '--daemon', daemon,
      if (worker != null) ...['--session-worker', worker],
      if (usage != null) ...['--usage-worker', usage],
      if (policy != null) ...['--policy-worker', policy],
      if (store != null) ...['--store-worker', store],
    ].join(' ');
  }

  static Future<bool> _anyBackgroundProcessOrUnitActive() async {
    for (final unit in const [_supervisorUnit, _fallbackUnit]) {
      try {
        final res = await Process.run('systemctl', ['--user', 'is-active', unit])
            .timeout(const Duration(seconds: 2));
        if (res.exitCode == 0 && res.stdout.toString().trim() == 'active') {
          return true;
        }
      } catch (_) {}
    }
    for (final proc in const ['screenguard-daemon', 'digiwelld']) {
      try {
        final res = await Process.run('pgrep', ['-x', proc])
            .timeout(const Duration(seconds: 2));
        if (res.exitCode == 0 && res.stdout.toString().trim().isNotEmpty) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  Future<bool> checkStatus() async {
    var running = false;
    var incompatible = false;

    try {
      final reply = BrokerTransport(
        socketPath: brokerSocketPath(),
        expectedDVersion: DVersion.current,
      ).call('system', 'compat', const {});
      if (reply is Map) {
        final dver = (reply['d_version'] as num?)?.toInt();
        final compatible = reply['compatible'] != false;
        if (dver == DVersion.current && compatible) {
          running = reply['daemon'] == 'running';
        } else {
          incompatible = true;
        }
      } else {
        incompatible = true;
      }
    } on TransportException catch (e) {
      if (e.reason == 'd-version-mismatch' || e.reason == 'unknown-method') {
        incompatible = true;
      } else if (e.reason == 'broker-unreachable') {
        // Check if a standalone D-version-compatible daemon is running on
        // daemon.sock when no supervisor is shipped; otherwise any active unit
        // or process is incompatible/orphaned (e.g. legacy /usr/bin daemon).
        if (resolveSupervisorPath() == null) {
          try {
            final reply = BrokerTransport(
              socketPath: daemonSocketPath(),
              expectedDVersion: DVersion.current,
            ).call('system', 'compat', const {});
            if (reply is Map &&
                (reply['d_version'] as num?)?.toInt() == DVersion.current) {
              running = true;
            } else {
              incompatible = true;
            }
          } on TransportException catch (de) {
            if (de.reason == 'd-version-mismatch' ||
                de.reason == 'unknown-method') {
              incompatible = true;
            } else if (await _anyBackgroundProcessOrUnitActive()) {
              incompatible = true;
            }
          }
        } else if (await _anyBackgroundProcessOrUnitActive()) {
          incompatible = true;
        }
      }
    } catch (_) {}

    if (_isRunning != running || _hasIncompatibleRunningDaemon != incompatible) {
      _isRunning = running;
      _hasIncompatibleRunningDaemon = incompatible;
      notifyListeners();
    }
    return _isRunning;
  }

  static Future<bool> _hasSystemdUser() async {
    try {
      final res = await Process.run('systemctl', ['--user', 'show-environment'])
          .timeout(const Duration(seconds: 2));
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<bool> checkAutostart() async {
    bool enabled = false;
    if (_hasCompatibleBinaries && _isServiceInstalled) {
      for (final unit in const [_supervisorUnit, _fallbackUnit]) {
        try {
          final res =
              await Process.run('systemctl', ['--user', 'is-enabled', unit])
                  .timeout(const Duration(seconds: 2));
          final out = res.stdout.toString().trim();
          if (out.contains('enabled')) {
            enabled = true;
            break;
          }
        } catch (_) {}
      }

      if (!enabled) {
        try {
          enabled = File(_xdgAutostartFile()).existsSync();
        } catch (_) {}
      }
    }

    if (_isAutostartEnabled != enabled) {
      _isAutostartEnabled = enabled;
      notifyListeners();
    }
    return _isAutostartEnabled;
  }

  String _buildDigiwelldUnitContent({
    required String supervisorPath,
    required String daemonPath,
    String? sessionWorker,
    String? usageWorker,
    String? policyWorker,
    String? storeWorker,
  }) {
    final args = <String>[
      supervisorPath,
      '--runtime',
      '%t/screenguard',
      '--daemon',
      daemonPath,
      if (sessionWorker != null) ...['--session-worker', sessionWorker],
      if (usageWorker != null) ...['--usage-worker', usageWorker],
      if (policyWorker != null) ...['--policy-worker', policyWorker],
      if (storeWorker != null) ...['--store-worker', storeWorker],
    ].join(' ');
    return '[Unit]\n'
        'Description=ScreenGuard Supervisor (native socket, auth, routing, daemon supervision)\n'
        'PartOf=graphical-session.target\n'
        'After=graphical-session.target\n'
        'Conflicts=screenguard.service\n\n'
        '[Service]\n'
        'Type=simple\n'
        'ExecStart=$args\n'
        'Restart=always\n'
        'RestartSec=2\n'
        'TimeoutStopSec=15\n'
        'KillMode=control-group\n\n'
        '[Install]\n'
        'WantedBy=graphical-session.target\n';
  }

  String _buildFallbackUnitContent(String daemonPath) {
    return '[Unit]\n'
        'Description=ScreenGuard Tracker Daemon\n'
        'PartOf=graphical-session.target\n'
        'After=graphical-session.target\n'
        'Conflicts=digiwelld.service\n\n'
        '[Service]\n'
        'Type=simple\n'
        'ExecStart=$daemonPath\n'
        'TimeoutStopSec=10\n'
        'Restart=on-failure\n'
        'RestartSec=3\n\n'
        '[Install]\n'
        'WantedBy=graphical-session.target\n';
  }

  /// Install and start the background daemon service directly from the GUI
  /// using the D-version-verified binaries shipped alongside this app.
  Future<bool> installDaemon({bool enableAutostart = true}) async {
    _isLoading = true;
    notifyListeners();

    await checkInstalled();
    if (!_hasCompatibleBinaries) {
      _isLoading = false;
      notifyListeners();
      return false;
    }

    if (_hasIncompatibleRunningDaemon) {
      await _stopAllProcessesAndUnits();
    }

    final daemonPath = findInstalledDaemonPath()!;
    final supervisorPath = resolveSupervisorPath();
    final ownerUnit = supervisorPath != null ? _supervisorUnit : _fallbackUnit;

    try {
      if (await _hasSystemdUser()) {
        final unitDir = Directory(_userUnitDir())..createSync(recursive: true);
        final legacyBroker = File('${unitDir.path}/$_legacyBrokerUnit');
        if (legacyBroker.existsSync()) legacyBroker.deleteSync();

        final unitFile = File('${unitDir.path}/$ownerUnit');
        final unitLink = Link('${unitDir.path}/$ownerUnit');
        if (unitLink.existsSync()) unitLink.deleteSync();

        final content = supervisorPath != null
            ? _buildDigiwelldUnitContent(
                supervisorPath: supervisorPath,
                daemonPath: daemonPath,
                sessionWorker: resolveSessionWorkerPath(),
                usageWorker: resolveUsageWorkerPath(),
                policyWorker: resolvePolicyWorkerPath(),
                storeWorker: resolveStoreWorkerPath(),
              )
            : _buildFallbackUnitContent(daemonPath);
        unitFile.writeAsStringSync(content);

        // Stop any conflicting unit first and point systemd at our unit.
        await Process.run('systemctl', ['--user', 'daemon-reload'])
            .timeout(const Duration(seconds: 4));
        await Process.run('systemctl', ['--user', 'unmask', ownerUnit])
            .timeout(const Duration(seconds: 2));
        await Process.run('systemctl', [
          '--user',
          'disable',
          '--now',
          _fallbackUnit,
          _legacyBrokerUnit,
        ]).timeout(const Duration(seconds: 4));

        if (enableAutostart) {
          await Process.run(
                  'systemctl', ['--user', 'enable', '--now', ownerUnit])
              .timeout(const Duration(seconds: 5));
        } else {
          await Process.run('systemctl', ['--user', 'start', ownerUnit])
              .timeout(const Duration(seconds: 5));
        }

        final xdg = File(_xdgAutostartFile());
        if (xdg.existsSync()) {
          try {
            xdg.deleteSync();
          } catch (_) {}
        }
      } else {
        if (enableAutostart) {
          final f = File(_xdgAutostartFile());
          f.parent.createSync(recursive: true);
          f.writeAsStringSync(
            '[Desktop Entry]\n'
            'Type=Application\n'
            'Name=ScreenGuard Daemon\n'
            'Comment=ScreenGuard background screen time tracker\n'
            'Exec=${_autostartExec()}\n'
            'Terminal=false\n'
            'Hidden=false\n'
            'NoDisplay=true\n'
            'X-GNOME-Autostart-enabled=true\n',
          );
        }
        await _startDetached();
      }
    } catch (_) {}

    await Future.delayed(const Duration(milliseconds: 700));
    await checkInstalled();
    await checkStatus();
    await checkAutostart();

    _isLoading = false;
    notifyListeners();
    return _isServiceInstalled;
  }

  Future<void> startDaemon({bool enableAutostart = false}) async {
    _isLoading = true;
    notifyListeners();

    await checkInstalled();
    if (!_hasCompatibleBinaries || !_isServiceInstalled) {
      await checkStatus();
      _isLoading = false;
      notifyListeners();
      return;
    }

    if (_hasIncompatibleRunningDaemon) {
      await _stopAllProcessesAndUnits();
    }

    final unit = resolveSupervisorPath() != null ? _supervisorUnit : _fallbackUnit;
    try {
      var started = false;
      if (enableAutostart) {
        await Process.run('systemctl', ['--user', 'unmask', unit])
            .timeout(const Duration(seconds: 2));
        final res = await Process.run(
                'systemctl', ['--user', 'enable', '--now', unit])
            .timeout(const Duration(seconds: 4));
        started = res.exitCode == 0;
      } else {
        final res = await Process.run('systemctl', ['--user', 'start', unit])
            .timeout(const Duration(seconds: 4));
        started = res.exitCode == 0;
      }
      if (!started) {
        await _startDetached();
      }
    } catch (_) {
      try {
        await _startDetached();
      } catch (_) {}
    }

    await Future.delayed(const Duration(milliseconds: 700));
    await checkInstalled();
    await checkStatus();
    await checkAutostart();

    _isLoading = false;
    notifyListeners();
  }

  Future<void> _stopAllProcessesAndUnits() async {
    for (final unit in const [
      _supervisorUnit,
      _fallbackUnit,
      _legacyBrokerUnit,
    ]) {
      try {
        await Process.run('systemctl', ['--user', 'stop', unit])
            .timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    for (final proc in _processNames) {
      try {
        await Process.run('pkill', ['-x', proc])
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  Future<void> stopIncompatibleDaemon() async {
    _isLoading = true;
    notifyListeners();

    await _stopAllProcessesAndUnits();
    await Future.delayed(const Duration(milliseconds: 600));
    await checkInstalled();
    await checkStatus();
    await checkAutostart();

    _isLoading = false;
    notifyListeners();
  }

  Future<void> stopDaemon() async {
    _isLoading = true;
    notifyListeners();

    await _stopAllProcessesAndUnits();

    await Future.delayed(const Duration(milliseconds: 600));
    await checkStatus();

    _isLoading = false;
    notifyListeners();
  }

  Future<void> restartDaemon() async {
    _isLoading = true;
    notifyListeners();

    await checkInstalled();
    if (!_hasCompatibleBinaries || !_isServiceInstalled) {
      await checkStatus();
      _isLoading = false;
      notifyListeners();
      return;
    }

    final unit = resolveSupervisorPath() != null ? _supervisorUnit : _fallbackUnit;
    var restarted = false;
    try {
      final res = await Process.run('systemctl', ['--user', 'restart', unit])
          .timeout(const Duration(seconds: 4));
      restarted = res.exitCode == 0;
    } catch (_) {}

    if (!restarted) {
      await _stopAllProcessesAndUnits();
      await startDaemon(enableAutostart: _isAutostartEnabled);
      return;
    }

    await Future.delayed(const Duration(milliseconds: 700));
    await checkStatus();

    _isLoading = false;
    notifyListeners();
  }

  Future<void> setAutostart(bool enable) async {
    _isLoading = true;
    notifyListeners();

    await checkInstalled();
    if (enable && (!_hasCompatibleBinaries || !_isServiceInstalled)) {
      _isLoading = false;
      notifyListeners();
      return;
    }

    final unit = resolveSupervisorPath() != null ? _supervisorUnit : _fallbackUnit;
    try {
      if (enable) {
        await Process.run('systemctl', ['--user', 'unmask', unit])
            .timeout(const Duration(seconds: 4));
        final enableRes = await Process.run(
                'systemctl', ['--user', 'enable', unit])
            .timeout(const Duration(seconds: 4));
        if (enableRes.exitCode != 0 && !await _hasSystemdUser()) {
          final f = File(_xdgAutostartFile());
          f.parent.createSync(recursive: true);
          f.writeAsStringSync(
            '[Desktop Entry]\n'
            'Type=Application\n'
            'Name=ScreenGuard Daemon\n'
            'Comment=ScreenGuard background screen time tracker\n'
            'Exec=${_autostartExec()}\n'
            'Terminal=false\n'
            'Hidden=false\n'
            'NoDisplay=true\n'
            'X-GNOME-Autostart-enabled=true\n',
          );
        }
      } else {
        for (final u in const [_supervisorUnit, _fallbackUnit]) {
          await Process.run('systemctl', ['--user', 'disable', u])
              .timeout(const Duration(seconds: 4));
          try {
            final cat = await Process.run('systemctl', ['--user', 'cat', u])
                .timeout(const Duration(seconds: 2));
            if (cat.exitCode == 0) {
              await Process.run('systemctl', ['--user', 'mask', u])
                  .timeout(const Duration(seconds: 4));
            }
          } catch (_) {}
        }
        try {
          final f = File(_xdgAutostartFile());
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}

    await Future.delayed(const Duration(milliseconds: 500));
    await checkAutostart();

    _isLoading = false;
    notifyListeners();
  }

  // ── Removal ───────────────────────────────────────────────────────────────

  /// Where this copy of ScreenGuard lives.
  static Directory get installDir => _dirForExecutable(null);

  /// The prefix the install lives under (`~/.local` for a tarball install).
  static Directory? get userPrefix => _userPrefixForDir(installDir);

  /// Whether this install lives under a user prefix (`~/.local/opt/screenguard`).
  bool get canRemoveFiles => userPrefix != null;

  /// Human-readable description of the install type, for the UI.
  String get installKind => canRemoveFiles
      ? 'user install (${installDir.path})'
      : 'system install (${installDir.path})';

  /// The size of the tracking database, for the confirmation dialog.
  Future<String> dataSizeLabel() async {
    try {
      final home = Platform.environment['HOME'];
      final xdg = Platform.environment['XDG_DATA_HOME'];
      final base = xdg != null
          ? '$xdg/screenguard'
          : '${home ?? '/tmp'}/.local/share/screenguard';
      var total = 0;
      for (final name in const ['usage.db', 'usage.db-wal', 'usage.db-shm']) {
        final file = File('$base/$name');
        if (file.existsSync()) total += file.lengthSync();
      }
      if (total < 1024 * 1024) return '${(total / 1024).toStringAsFixed(0)} KB';
      return '${(total / (1024 * 1024)).toStringAsFixed(1)} MB';
    } catch (_) {
      return 'unknown';
    }
  }

  /// Remove the background daemon service (auto-cpufreq style).
  ///
  /// Stops and disables the systemd user services (`digiwelld.service` and
  /// `screenguard.service`, including any orphaned units), kills running daemon
  /// processes, and deletes the user unit files and login autostart entry.
  ///
  /// Shipped binaries inside [installDir] stay intact so the user can
  /// re-install the daemon in one click directly from the GUI later.
  Future<String> removeDaemon({bool deleteData = false}) async {
    _isLoading = true;
    notifyListeners();

    final removed = <String>[];

    // 1. Disable & stop both digiwelld and any legacy/orphaned screenguard unit.
    for (final unit in const [
      _supervisorUnit,
      _fallbackUnit,
      _legacyBrokerUnit,
    ]) {
      try {
        await Process.run('systemctl', ['--user', 'disable', '--now', unit])
            .timeout(const Duration(seconds: 6));
      } catch (_) {}
    }
    await _stopAllProcessesAndUnits();

    // 2. Delete the user unit files and XDG autostart entry.
    final unitDir = Directory(_userUnitDir());
    for (final name in const [
      _supervisorUnit,
      _fallbackUnit,
      _legacyBrokerUnit,
    ]) {
      final file = File('${unitDir.path}/$name');
      final link = Link('${unitDir.path}/$name');
      try {
        if (link.existsSync()) {
          link.deleteSync();
          removed.add('unit $name');
        } else if (file.existsSync()) {
          file.deleteSync();
          removed.add('unit $name');
        }
      } catch (_) {}
    }
    try {
      await Process.run('systemctl', ['--user', 'daemon-reload'])
          .timeout(const Duration(seconds: 4));
    } catch (_) {}

    final autostart = File(_xdgAutostartFile());
    if (autostart.existsSync()) {
      try {
        autostart.deleteSync();
        removed.add('login entry');
      } catch (_) {}
    }

    if (removed.isEmpty) {
      removed.add('background service');
    }

    // 3. The tracking history, only when explicitly asked for.
    if (deleteData) {
      try {
        final home = Platform.environment['HOME'] ?? '';
        final xdg = Platform.environment['XDG_DATA_HOME'];
        final base = xdg != null
            ? '$xdg/screenguard'
            : '$home/.local/share/screenguard';
        final dataDir = Directory(base);
        if (dataDir.existsSync()) {
          dataDir.deleteSync(recursive: true);
          removed.add('tracking history');
        }
      } catch (_) {}
    }

    await Future.delayed(const Duration(milliseconds: 600));
    await checkInstalled();
    await checkStatus();
    await checkAutostart();

    _isLoading = false;
    notifyListeners();

    return removed.join(', ');
  }
}
