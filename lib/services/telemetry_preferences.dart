// Shared telemetry preferences.
//
// The single "enabled" flag lives in a small JSON file next to the tracking
// database. Both the crash reporter and the feedback service read it, so the
// one switch in Settings and the one switch on the first-run screen really do
// cover everything that leaves the machine.
//
// The Sentry key and endpoint are NOT compiled into the source: they arrive
// as build-time defines. A build without them simply has nowhere to send
// anything, which is what a distro package wants.
import 'dart:convert';
import 'dart:io';

class TelemetryPreferences {
  static const String sentryKey =
      String.fromEnvironment('SCREENGUARD_SENTRY_KEY');
  static const String sentryEndpoint =
      String.fromEnvironment('SCREENGUARD_SENTRY_ENDPOINT');

  /// True when this build has somewhere to send diagnostics. A build without
  /// the defines still shows the toggle, but the switch has no effect.
  static bool get isConfigured =>
      sentryKey.isNotEmpty && sentryEndpoint.isNotEmpty;

  /// The default location: next to the tracking database.
  static String defaultDataDir() {
    final home = Platform.environment['HOME'];
    final xdg = Platform.environment['XDG_DATA_HOME'];
    final base = xdg != null
        ? '$xdg/screenguard'
        : '${home ?? '/tmp'}/.local/share/screenguard';
    return base;
  }

  static File configFile({String? dataDir}) =>
      File('${dataDir ?? defaultDataDir()}/telemetry.json');

  static Map<String, dynamic> read({String? dataDir}) {
    try {
      final file = configFile(dataDir: dataDir);
      if (file.existsSync()) {
        final content = file.readAsStringSync();
        final decoded = jsonDecode(content);
        if (decoded is Map<String, dynamic>) return decoded;
      }
    } catch (_) {}
    return {};
  }

  static void write(Map<String, dynamic> config, {String? dataDir}) {
    try {
      final file = configFile(dataDir: dataDir);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(config));
    } catch (_) {}
  }

  /// Whether anonymous diagnostics and feedback lookups are enabled.
  /// Default: true (opt-out) — the user can turn it off at any time, and is
  /// offered the choice on the first-run screen.
  static bool isEnabled({String? dataDir}) =>
      (read(dataDir: dataDir)['enabled'] as bool?) ?? true;

  static void setEnabled(bool enabled, {String? dataDir}) {
    final config = read(dataDir: dataDir);
    config['enabled'] = enabled;
    write(config, dataDir: dataDir);
  }
}
