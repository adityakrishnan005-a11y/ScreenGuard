import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/backend/cinnamon_backend.dart';

/// Cinnamon (muffin) backend coverage for both sessions.
///
/// Focus detection goes through the `cinnamon_focus` helper (muffin's
/// debug D-Bus interface) in X11 and Wayland alike. These tests drive the
/// backend with a fake helper printing the helper's JSON contract, and pin
/// the Wayland degradation: X11 enforcement verbs must report failure
/// rather than pretend `xdotool` touched a native Wayland window, and a
/// missing helper must yield "unknown" instead of an XWayland guess.
void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('sg_cinnamon_test_');
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<String> fakeHelper(String stdoutLine) async {
    final script = File('${tmp.path}/fake_cinnamon_focus.sh');
    await script.writeAsString("#!/bin/sh\nprintf '%s\\n' '$stdoutLine'\n");
    await Process.run('chmod', ['+x', script.path]);
    return script.path;
  }

  group('isCinnamonDesktop', () {
    test('matches Cinnamon desktop names', () {
      expect(CinnamonBackend.isCinnamonDesktop('X-Cinnamon'), isTrue);
      expect(CinnamonBackend.isCinnamonDesktop('cinnamon'), isTrue);
      expect(CinnamonBackend.isCinnamonDesktop('x-cinnamon'), isTrue);
    });

    test('rejects other desktops', () {
      expect(CinnamonBackend.isCinnamonDesktop('GNOME'), isFalse);
      expect(CinnamonBackend.isCinnamonDesktop('KDE'), isFalse);
      expect(CinnamonBackend.isCinnamonDesktop(''), isFalse);
    });
  });

  group('focus detection via helper', () {
    test('parses the helper JSON line (Wayland session)', () async {
      final helper = await fakeHelper(
          '{"app":"Firefox","title":"Example — Mozilla Firefox","pid":4242}');
      final backend =
          CinnamonBackend(helperPath: helper, waylandSession: true);

      final info = await backend.getActiveWindow();

      expect(info.app, 'firefox');
      expect(info.title, 'Example — Mozilla Firefox');
      expect(info.pid, 4242);
    });

    test('parses the helper JSON line (X11 session)', () async {
      final helper =
          await fakeHelper('{"app":"nemo","title":"Home","pid":0}');
      final backend =
          CinnamonBackend(helperPath: helper, waylandSession: false);

      final info = await backend.getActiveWindow();

      expect(info.app, 'nemo');
      expect(info.pid, isNull); // helper pid 0 means "unknown"
    });

    test('Wayland: missing helper yields unknown, not an X11 guess', () async {
      final backend = CinnamonBackend(
        helperPath: '${tmp.path}/does-not-exist',
        waylandSession: true,
      );

      final info = await backend.getActiveWindow();

      expect(info.app, 'unknown');
    });

    test('Wayland: malformed helper output yields unknown', () async {
      final helper = await fakeHelper('not json at all');
      final backend =
          CinnamonBackend(helperPath: helper, waylandSession: true);

      final info = await backend.getActiveWindow();

      expect(info.app, 'unknown');
    });
  });

  group('Wayland enforcement degradation', () {
    late CinnamonBackend backend;

    setUp(() {
      backend = CinnamonBackend(waylandSession: true);
    });

    test('minimize reports failure on Wayland', () async {
      expect(await backend.minimizeActiveWindow(), isFalse);
    });

    test('close reports failure on Wayland', () async {
      expect(await backend.closeActiveWindow(), isFalse);
    });

    test('switch-away reports failure on Wayland', () async {
      expect(await backend.switchAwayFromActiveWindow(), isFalse);
    });

    test('session flag honours the constructor override', () {
      expect(backend.isWaylandSession, isTrue);
      expect(CinnamonBackend(waylandSession: false).isWaylandSession, isFalse);
    });
  });
}
