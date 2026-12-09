import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:screenguard/services/backend/window_backend.dart';
import 'package:screenguard/services/backend/x11_backend.dart';

/// Cinnamon (muffin) backend — X11 and Wayland sessions.
///
/// Cinnamon exposes its window list through muffin's debug D-Bus interface
/// (`org.cinnamon.Muffin.Debug.ListWindows`). Asking muffin is the only
/// reliable way to learn which window is *focused* there: reading the X
/// server's `_NET_ACTIVE_WINDOW` can return a hidden override-redirect actor
/// or a stale window instead of the one the user is looking at. The debug
/// interface is muffin's own, so it answers in both the X11 and the Wayland
/// session — focus detection is identical either way.
///
/// What differs by session is everything else. On X11 the action verbs
/// (minimize / close / switch away) and idle time are ordinary X11
/// operations inherited from [X11Backend]. On Wayland they are not:
/// `xdotool` cannot touch native Wayland windows and `xprintidle` sees
/// nothing, so this backend degrades honestly — tracking (the focused
/// window, via muffin) still works, idle comes from the Mutter-lineage
/// IdleMonitor D-Bus when muffin offers it, and the enforcement verbs
/// report failure instead of pretending an X11 call did something.
class CinnamonBackend extends X11Backend {
  CinnamonBackend({this.helperPath, bool? waylandSession})
      : _waylandSessionOverride = waylandSession;

  /// Override for tests and unusual installs.
  final String? helperPath;

  final bool? _waylandSessionOverride;

  /// True when this backend is serving a Cinnamon Wayland session.
  bool get isWaylandSession =>
      _waylandSessionOverride ?? _detectWaylandSession();

  static bool _detectWaylandSession() {
    final sessionType = Platform.environment['XDG_SESSION_TYPE'];
    if (sessionType != null &&
        sessionType.trim().toLowerCase() == 'wayland') {
      return true;
    }
    final waylandDisplay = Platform.environment['WAYLAND_DISPLAY'];
    return waylandDisplay != null && waylandDisplay.isNotEmpty;
  }

  /// Whether an `XDG_CURRENT_DESKTOP` value names Cinnamon. Kept here so
  /// backend selection and tests share exactly one definition.
  static bool isCinnamonDesktop(String desktop) {
    final d = desktop.trim().toLowerCase();
    return d.contains('cinnamon') || d.contains('x-cinnamon');
  }

  /// Focus fallback when the helper cannot answer: X11 may still know the
  /// window; on Wayland an XWayland answer would be a stale X11 window, so
  /// report unknown instead of tracking the wrong app.
  Future<WindowInfo> _fallback() =>
      isWaylandSession ? Future.value(WindowInfo.unknown) : super.getActiveWindow();

  static const _timeout = Duration(seconds: 2);

  String? _resolveHelper() {
    if (helperPath != null && helperPath!.isNotEmpty) return helperPath;

    final candidates = <String>[];
    final env = Platform.environment['SCREENGUARD_CINNAMON_HELPER'];
    if (env != null && env.isNotEmpty) candidates.add(env);

    final home = Platform.environment['HOME'] ?? '';
    try {
      candidates.add('${File(Platform.resolvedExecutable).parent.path}/cinnamon_focus');
    } catch (_) {}
    candidates.addAll([
      // Release bundle / user-local install (install.sh default).
      '$home/.local/opt/screenguard/cinnamon_focus',
      '$home/.local/bin/cinnamon_focus',
      // Distro package.
      '/usr/lib/screenguard/cinnamon_focus',
      '/usr/libexec/screenguard/cinnamon_focus',
      '/opt/screenguard/cinnamon_focus',
      '/usr/local/bin/cinnamon_focus',
      '/usr/bin/cinnamon_focus',
    ]);

    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  @override
  Future<WindowInfo> getActiveWindow() async {
    final helper = _resolveHelper();
    // No helper (or muffin's debug interface disabled): on X11 the xprop
    // path is still a reasonable fallback, so tracking does not stop.
    if (helper == null) return _fallback();

    try {
      final r = await Process.run(helper, const []).timeout(_timeout);
      if (r.exitCode != 0) return await _fallback();

      final text = (r.stdout as String).trim();
      if (text.isEmpty) return WindowInfo.unknown;

      final decoded = jsonDecode(text);
      if (decoded is! Map<String, Object?>) {
        return await _fallback();
      }

      final app = (decoded['app'] as String?)?.trim().toLowerCase() ?? '';
      if (app.isEmpty) return WindowInfo.unknown;

      final title = (decoded['title'] as String?)?.trim();
      final pid = (decoded['pid'] as num?)?.toInt();

      return WindowInfo(
        app: app,
        rawClass: app,
        title: title == null || title.isEmpty ? null : title,
        pid: pid == 0 ? null : pid,
      );
    } on TimeoutException {
      return _fallback();
    } on ProcessException {
      return _fallback();
    } on FormatException {
      // A malformed helper line should not take tracking down with it.
      return _fallback();
    }
  }

  @override
  Future<int> getIdleMs() async {
    if (!isWaylandSession) return super.getIdleMs();
    // xprintidle cannot see a Wayland session. Muffin is a Mutter fork and
    // keeps the Mutter IdleMonitor interface; ask it the same way the GNOME
    // backend does. Absent interface -> 0 ("not idle"), never a crash.
    try {
      final r = await Process.run('gdbus', [
        'call',
        '--session',
        '--dest',
        'org.gnome.Mutter.IdleMonitor',
        '--object-path',
        '/org/gnome/Mutter/IdleMonitor/Core',
        '--method',
        'org.gnome.Mutter.IdleMonitor.GetIdletime',
      ]).timeout(const Duration(seconds: 3));
      if (r.exitCode != 0) return 0;
      final m = RegExp(r'uint64\s+(\d+)').firstMatch(r.stdout as String);
      return m == null ? 0 : int.tryParse(m.group(1)!) ?? 0;
    } on ProcessException {
      return 0;
    } on TimeoutException {
      return 0;
    }
  }

  // Enforcement verbs: xdotool/xprop only work on X11 windows. On a
  // Cinnamon Wayland session they must report failure so the tracker does
  // not believe a native Wayland window was minimized/closed when nothing
  // happened. Focus tracking (above) is unaffected.
  @override
  Future<bool> minimizeActiveWindow() =>
      isWaylandSession ? Future.value(false) : super.minimizeActiveWindow();

  @override
  Future<bool> closeActiveWindow() =>
      isWaylandSession ? Future.value(false) : super.closeActiveWindow();

  @override
  Future<bool> switchAwayFromActiveWindow() =>
      isWaylandSession ? Future.value(false) : super.switchAwayFromActiveWindow();
}
