import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:screenguard/services/d_version.dart';
import 'package:screenguard/services/daemon_service.dart';
import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/screens/settings_screen.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/ui/adaptive.dart';

/// Shows instructions to install (or reinstall) compatible daemon binaries
/// when the daemon binaries themselves are missing or fail D-version checks.
Future<void> showDaemonInstallDialog(
  BuildContext context,
  DaemonService daemonService,
) {
  final isUserInstall = daemonService.canRemoveFiles;
  final command = isUserInstall
      ? './tools/build-and-install.sh --yes'
      : 'sudo dnf reinstall screenguard   # or apt / pacman';

  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      title: const Row(
        children: [
          Icon(Icons.download_for_offline_outlined),
          SizedBox(width: 10),
          Expanded(child: Text('Install Background Daemon')),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'ScreenGuard UI is running without compatible daemon binaries '
              '(${DVersion.label}). Install the matching daemon bundle to '
              'enable screen time tracking, daily limits, and Focus Mode:',
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: SelectableText(
                command,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              isUserInstall
                  ? 'Run this from your ScreenGuard source folder (or run install.sh from a matching release tarball).'
                  : 'Reinstall the screenguard package with your system package manager.',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: command));
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(
                  content: Text('Install command copied to clipboard.'),
                  duration: Duration(seconds: 2),
                ),
              );
            }
          },
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: const Text('Copy command'),
        ),
        FilledButton(
          onPressed: () {
            daemonService.checkInstalled();
            daemonService.checkStatus();
            Navigator.of(ctx).pop();
          },
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class DaemonStatusBanner extends StatelessWidget {
  const DaemonStatusBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final daemonService = Provider.of<DaemonService>(context);

    // Hidden only when a D-version-compatible daemon is actively running.
    if (daemonService.isRunning) {
      return const SizedBox.shrink();
    }

    final palette = AppPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final incompatible = daemonService.hasIncompatibleRunningDaemon;
    final missingBinaries = !daemonService.hasCompatibleBinaries;
    final notInstalled = !daemonService.isServiceInstalled;
    final isError = incompatible || missingBinaries || notInstalled;
    final accentColor = isError ? palette.danger : palette.warning;

    final String text;
    if (incompatible) {
      text =
          'Incompatible background daemon running — ScreenGuard requires daemon ${DVersion.label}. Stop the old daemon to continue.';
    } else if (missingBinaries) {
      text =
          'Daemon not running — Compatible background daemon (${DVersion.label}) is not installed. Install it to resume tracking and limits.';
    } else if (notInstalled) {
      text =
          'Daemon not running — Background daemon is not installed. Install it to resume tracking and limits.';
    } else {
      text =
          'Daemon not working in background — Screen time tracking and limits are inactive.';
    }

    final message = Row(
      children: [
        Icon(
          isError ? Icons.error_outline_rounded : Icons.warning_amber_rounded,
          color: accentColor,
          size: 20,
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
      ],
    );

    final actions = Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (daemonService.isLoading)
          const Padding(
            padding: EdgeInsets.all(AppSpacing.sm),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else ...[
          if (incompatible)
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: accentColor.withValues(alpha: 0.16),
                foregroundColor: accentColor,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              onPressed: () => daemonService.stopIncompatibleDaemon(),
              child: const Text('Stop old daemon'),
            ),
          if (missingBinaries)
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: accentColor.withValues(alpha: 0.16),
                foregroundColor: accentColor,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              onPressed: () => showDaemonInstallDialog(context, daemonService),
              child: const Text('How to install'),
            )
          else if (notInstalled)
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: accentColor.withValues(alpha: 0.16),
                foregroundColor: accentColor,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              onPressed: () => daemonService.installDaemon(),
              child: const Text('Install daemon'),
            )
          else if (!incompatible) ...[
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              onPressed: () => daemonService.startDaemon(enableAutostart: false),
              child: const Text('Start now'),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              onPressed: () => daemonService.startDaemon(enableAutostart: true),
              child: const Text('Autostart always'),
            ),
          ],
          IconButton(
            tooltip: 'Daemon settings',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.settings_outlined, size: 18),
            onPressed: () {
              final scope = MainShellScope.maybeOf(context);
              if (scope != null) {
                scope.goToTab(3);
                return;
              }
              final api = Provider.of<ScreenGuardApi>(context, listen: false);
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (ctx) => SettingsScreen(api: api, initialTabIndex: 2),
                ),
              );
            },
          ),
        ],
      ],
    );

    return Material(
      color: accentColor.withValues(alpha: 0.12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: accentColor.withValues(alpha: 0.25)),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 760) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  message,
                  const SizedBox(height: AppSpacing.sm),
                  actions,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: message),
                const SizedBox(width: AppSpacing.lg),
                actions,
              ],
            );
          },
        ),
      ),
    );
  }
}
