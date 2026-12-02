import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'package:screenguard/theme/app_theme.dart';

/// A page title block used by every tab: large title, quiet subtitle and an
/// optional set of trailing actions that wraps on narrow windows.
///
/// When [expandProgress] rises from `0.0` to `1.0` (during a pull-down at the
/// top of [AppScrollView]), the heading lowers, the title grows larger and
/// both title and subtitle glide toward the horizontal center.
class AppPageHeader extends StatelessWidget {
  const AppPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.expandProgress = 0.0,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final double expandProgress;

  AppPageHeader copyWith({double? expandProgress}) {
    return AppPageHeader(
      key: key,
      title: title,
      subtitle: subtitle,
      actions: actions,
      expandProgress: expandProgress ?? this.expandProgress,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = Curves.easeOut.transform(expandProgress.clamp(0.0, 1.0));
    final baseTitleStyle = theme.textTheme.headlineMedium ??
        const TextStyle(fontSize: 28, fontWeight: FontWeight.w700);
    final baseSize = baseTitleStyle.fontSize ?? 28.0;
    final titleFontSize = lerpDouble(baseSize, baseSize * 1.32, p)!;
    final titleLetterSpacing = lerpDouble(-0.6, -0.9, p)!;
    final alignX = lerpDouble(-1.0, 0.0, p)!;
    final topDrop = p * 52.0;
    final bottomPad = p * 14.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 620 && actions.isNotEmpty;
        final heading = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment(alignX, 0.0),
              child: Text(
                title,
                textAlign: p > 0.5 ? TextAlign.center : TextAlign.start,
                style: baseTitleStyle.copyWith(
                  fontSize: titleFontSize,
                  fontWeight: FontWeight.w700,
                  letterSpacing: titleLetterSpacing,
                ),
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: AppSpacing.xxs),
              Align(
                alignment: Alignment(alignX, 0.0),
                child: Text(
                  subtitle!,
                  textAlign: p > 0.5 ? TextAlign.center : TextAlign.start,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
        );

        if (actions.isEmpty) {
          return Padding(
            padding: EdgeInsets.only(top: topDrop, bottom: bottomPad),
            child: heading,
          );
        }

        if (compact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.only(top: topDrop, bottom: bottomPad),
                child: heading,
              ),
              const SizedBox(height: AppSpacing.md),
              Align(
                alignment: Alignment(alignX, 0.0),
                child: Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  alignment: p > 0.5 ? WrapAlignment.center : WrapAlignment.start,
                  children: actions,
                ),
              ),
            ],
          );
        }

        final actionWrap = Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          alignment: WrapAlignment.end,
          children: actions,
        );

        if (p == 0.0) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: heading),
              const SizedBox(width: AppSpacing.lg),
              actionWrap,
            ],
          );
        }

        final clearProgress = (p / 0.65).clamp(0.0, 1.0);
        final rightReserve = (1.0 - clearProgress) *
            (constraints.maxWidth * 0.35).clamp(0.0, 220.0);

        return Stack(
          children: [
            Padding(
              padding: EdgeInsets.only(
                top: topDrop,
                bottom: bottomPad,
                right: rightReserve,
              ),
              child: heading,
            ),
            Positioned(
              top: 0,
              right: 0,
              child: actionWrap,
            ),
          ],
        );
      },
    );
  }
}

/// A soft, rounded surface that groups related content. This replaces the many
/// one-off `Card` + `RoundedRectangleBorder` combinations.
class AppSectionCard extends StatelessWidget {
  const AppSectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    this.onTap,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    return Card(
      color: color,
      child: onTap == null
          ? content
          : InkWell(
              onTap: onTap,
              child: content,
            ),
    );
  }
}

/// Section title used inside and between cards.
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.xs,
      AppSpacing.lg,
      AppSpacing.xs,
      AppSpacing.sm,
    ),
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text(
            subtitle!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );

    return Padding(
      padding: padding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (trailing == null) return heading;
          if (constraints.maxWidth < 480) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading,
                const SizedBox(height: AppSpacing.sm),
                Align(alignment: Alignment.centerRight, child: trailing!),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: heading),
              const SizedBox(width: AppSpacing.md),
              trailing!,
            ],
          );
        },
      ),
    );
  }
}

/// Compact metric block used for secondary statistics.
class AppStatTile extends StatelessWidget {
  const AppStatTile({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.accent,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = accent ?? theme.colorScheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Icon(icon, size: 20, color: color),
        ),
        const SizedBox(width: AppSpacing.md),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              value,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
            Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Inline informational strip (tips, warnings, privacy notes).
class AppInfoBanner extends StatelessWidget {
  const AppInfoBanner({
    super.key,
    required this.message,
    this.icon = Icons.info_outline_rounded,
    this.color,
    this.title,
    this.action,
  });

  final String message;
  final IconData icon;
  final Color? color;
  final String? title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = color ?? theme.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: accent),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Text(
                    title!,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                ],
                Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (action != null) ...[
            const SizedBox(width: AppSpacing.sm),
            action!,
          ],
        ],
      ),
    );
  }
}
