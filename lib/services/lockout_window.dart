import 'dart:io';

/// Lifecycle of the two kiosk windows (`--times-up=` and `--focus-block=`).
///
/// The runner (`linux/runner/my_application.cc`) turns those launches into an
/// X11 override-redirect overlay: no title bar, no window-manager frame, kept
/// above the offending app every second. The overlay only makes sense while
/// the lockout condition holds, because there is no way to give an
/// override-redirect window back to the window manager once it is mapped.
///
/// So leaving the lockout ends the process instead of navigating inside it.
/// There is deliberately no "open the dashboard from here" action: while the
/// limit still applies the daemon would only cover it again on the next poll,
/// and routing would paint the normal UI inside the kiosk window. The lockout
/// is the popup, or nothing.
class LockoutWindow {
  LockoutWindow._();

  /// End this lockout window. The daemon decides whether to show another.
  static void close() => exit(0);
}
