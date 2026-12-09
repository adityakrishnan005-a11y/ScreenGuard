import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/services/crash_reporter.dart';
import 'package:screenguard/services/daemon_service.dart';
import 'package:screenguard/services/telemetry_preferences.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/ui/adaptive.dart';

/// The first-run screen.
///
/// Two decisions happen here, and only here:
///
///  * **Background tracking** — whether the background daemon is installed at
///    all. Leaving it off means the daemon is not enabled, does not start at
///    login, and is stopped right now. Nothing tracks you until the user says
///    so, which is also what a distro package has to do.
///  * **Privacy** — whether anonymous diagnostics leave the machine. The
///    switch starts ON (the long-standing behaviour), and this is the place
///    where the user is told what it sends and given the chance to turn it
///    off before anything is sent.
class FirstRunScreen extends StatefulWidget {
  const FirstRunScreen({super.key, required this.onFinished});

  /// Called once the user has made both choices.
  final VoidCallback onFinished;

  @override
  State<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends State<FirstRunScreen> {
  late final ScreenGuardApi _api;
  late final DaemonService _daemonService;

  bool _installDaemon = false;
  bool _startAtLogin = true;
  bool _diagnostics = true;
  bool _busy = false;
  bool _initialised = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialised) return;
    _initialised = true;
    _api = Provider.of<ScreenGuardApi>(context, listen: false);
    _daemonService = Provider.of<DaemonService>(context, listen: false);

    _diagnostics = TelemetryPreferences.isEnabled();
    // A daemon that is already running (a package enabled it, or the user
    // installed it from a tarball) stays on: the screen then offers to turn
    // it off, rather than pretending it is not there.
    _installDaemon = _daemonService.isRunning ||
        _daemonService.isAutostartEnabled;
  }

  Future<void> _finish() async {
    setState(() => _busy = true);

    // Privacy: only write when the user actually changed it, so the stored
    // default stays authoritative for a build that ships no endpoint.
    if (_diagnostics != TelemetryPreferences.isEnabled()) {
      CrashReporter().setReportingEnabled(_diagnostics);
    }

    if (_installDaemon) {
      if (_daemonService.isServiceInstalled) {
        await _daemonService.startDaemon(enableAutostart: _startAtLogin);
      } else {
        await _daemonService.installDaemon(enableAutostart: _startAtLogin);
      }
      _api.policy.setSetting(
        'daemon_initial_choice',
        _startAtLogin ? 'autostart' : 'session_only',
      );
    } else {
      // "Not installed" means not installed: stop it, take it out of the
      // login sequence and mask the unit so nothing revives it.
      await _daemonService.stopDaemon();
      await _daemonService.setAutostart(false);
      _api.policy.setSetting('daemon_initial_choice', 'manual');
    }

    _api.policy.setSetting('first_run_complete', '1');

    if (!mounted) return;
    setState(() => _busy = false);
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = AppPalette.of(context);
    final layout = AppLayout.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: layout.isCompact ? 20 : 32,
                vertical: 32,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ── Header ────────────────────────────────────────────────
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Icon(Icons.shield_rounded,
                            color: scheme.primary, size: 30),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Welcome to ScreenGuard',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Two choices before you start.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),

                  // ── Background tracking ───────────────────────────────────
                  _Card(
                    icon: Icons.shield_outlined,
                    iconColor: scheme.primary,
                    title: 'Background tracking',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _installDaemon,
                          onChanged: _busy
                              ? null
                              : (val) => setState(() => _installDaemon = val),
                          title: const Text(
                            'Install the background daemon',
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 14.5),
                          ),
                          subtitle: const Text(
                            'The daemon is what records your screen time and '
                            'enforces daily limits and focus mode. Without it '
                            'ScreenGuard only shows your history — it cannot '
                            'watch or block anything.',
                            style: TextStyle(fontSize: 12, height: 1.35),
                          ),
                        ),
                        if (_installDaemon) ...[
                          const SizedBox(height: 4),
                          RadioGroup<bool>(
                            groupValue: _startAtLogin,
                            onChanged: (value) {
                              if (value != null) {
                                setState(() => _startAtLogin = value);
                              }
                            },
                            child: Column(
                              children: [
                                _RadioRow(
                                  value: true,
                                  title: 'Start it now, and at every login',
                                  subtitle:
                                      'Keeps tracking running in the background. '
                                      'You can turn this off later in Settings.',
                                  onTap: () =>
                                      setState(() => _startAtLogin = true),
                                ),
                                _RadioRow(
                                  value: false,
                                  title: 'Start it for this session only',
                                  subtitle:
                                      'Runs until you log out. It will not start '
                                      'automatically next time.',
                                  onTap: () =>
                                      setState(() => _startAtLogin = false),
                                ),
                              ],
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: palette.warning.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              border: Border.all(
                                color: palette.warning.withValues(alpha: 0.4),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.info_outline_rounded,
                                    size: 18, color: palette.warning),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'No background daemon will be installed. '
                                    'Nothing will be recorded and no app will '
                                    'be blocked. You can install it later from '
                                    'Settings → Diagnostics.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.35,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // ── Privacy ───────────────────────────────────────────────
                  _Card(
                    icon: Icons.privacy_tip_outlined,
                    iconColor: palette.breakTime,
                    title: 'Privacy',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _diagnostics,
                          onChanged: _busy
                              ? null
                              : (val) => setState(() => _diagnostics = val),
                          title: const Text(
                            'Send anonymous diagnostics',
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 14.5),
                          ),
                          subtitle: const Text(
                            'On by default. Sends crash traces and one '
                            'install ping a day, and checks once a day '
                            'whether the maintainer has a feedback request '
                            'for you. No screen-time data, app names, window '
                            'titles, URLs or account details are ever sent. '
                            'Turn this off at any time in Settings → '
                            'Diagnostics.',
                            style: TextStyle(fontSize: 12, height: 1.35),
                          ),
                        ),
                        if (!TelemetryPreferences.isConfigured) ...[
                          const SizedBox(height: 4),
                          Text(
                            'This build was compiled without a diagnostics '
                            'endpoint, so nothing is transmitted regardless '
                            'of this switch.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: scheme.onSurfaceVariant,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),

                  // ── Continue ──────────────────────────────────────────────
                  FilledButton(
                    onPressed: _busy ? null : _finish,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.4),
                          )
                        : const Text(
                            'Get started',
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'You can change both of these at any time in Settings.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.child,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 12),
              Text(
                title,
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _RadioRow extends StatelessWidget {
  const _RadioRow({
    required this.value,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool value;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 32,
              height: 32,
              child: Radio<bool>(value: value),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                        fontSize: 11.5,
                        height: 1.3,
                        color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
