/// Digiwelld daemon/IPC protocol compatibility version (`D-version`).
///
/// Bump whenever `digiwelld`, worker, or client IPC/schema contracts break
/// compatibility. Documented in `README.md` so alternate or third-party
/// clients can target the same D-version without rebuilding the daemon.
class DVersion {
  static const int value = 1;

  static const int current = int.fromEnvironment(
    'SCREENGUARD_D_VERSION',
    defaultValue: value,
  );

  static String get label => 'D$current';
}
