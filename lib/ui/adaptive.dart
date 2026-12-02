import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/widgets/app_section.dart';

/// Coarse window-size classes, mirroring Material 3's compact / medium /
/// expanded guidance. They are intentionally based on width so the same code
/// works for desktop windows, Android phones and TV screens.
enum AppWindowClass { compact, medium, expanded }

/// Resolved layout information for the current window.
///
/// [isDirectional] becomes true when the platform reports D-pad navigation
/// (Android TV / leanback). Widgets can use it to enlarge targets and avoid
/// hover-only affordances.
@immutable
class AppLayout {
  const AppLayout({
    required this.windowClass,
    required this.isDirectional,
    required this.size,
  });

  final AppWindowClass windowClass;
  final bool isDirectional;
  final Size size;

  bool get isCompact => windowClass == AppWindowClass.compact;
  bool get isMedium => windowClass == AppWindowClass.medium;
  bool get isExpanded => windowClass == AppWindowClass.expanded;
  bool get isTv => isDirectional;

  /// Whether a side navigation rail fits better than a bottom bar.
  bool get useRail => !isCompact;

  double get contentMaxWidth => switch (windowClass) {
        AppWindowClass.compact => double.infinity,
        AppWindowClass.medium => 980,
        AppWindowClass.expanded => 1240,
      };

  EdgeInsets get pagePadding => switch (windowClass) {
        AppWindowClass.compact => const EdgeInsets.fromLTRB(
            AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.xxl),
        AppWindowClass.medium => const EdgeInsets.fromLTRB(
            AppSpacing.xl, AppSpacing.xl, AppSpacing.xl, AppSpacing.xxl),
        AppWindowClass.expanded => const EdgeInsets.fromLTRB(
            AppSpacing.xxl, AppSpacing.xl, AppSpacing.xxl, AppSpacing.xxxl),
      };

  static AppLayout of(BuildContext context) {
    final media = MediaQuery.of(context);
    final width = media.size.width;
    final windowClass = width >= 1100
        ? AppWindowClass.expanded
        : width >= 700
            ? AppWindowClass.medium
            : AppWindowClass.compact;
    return AppLayout(
      windowClass: windowClass,
      isDirectional: media.navigationMode == NavigationMode.directional,
      size: media.size,
    );
  }
}

/// Centers page content at a readable max width and applies the shared
/// responsive padding. Use inside a scrollable child.
class AppContent extends StatelessWidget {
  const AppContent({
    super.key,
    required this.child,
    this.padding,
    this.maxWidth,
  });

  final Widget child;
  final EdgeInsets? padding;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final layout = AppLayout.of(context);
    final width = maxWidth ?? layout.contentMaxWidth;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width.isFinite ? width : double.infinity,
        ),
        child: Padding(
          padding: padding ?? layout.pagePadding,
          child: child,
        ),
      ),
    );
  }
}

/// A vertically scrolling page with the app's shared max width and padding.
///
/// When [header] is provided, pulling/scrolling upward past the top expands
/// the header downward, enlarges the title and glides the heading to the
/// center instead of showing a spinner indicator. If [onRefresh] is also
/// provided, releasing past the pull threshold triggers it silently.
class AppScrollView extends StatefulWidget {
  const AppScrollView({
    super.key,
    required this.children,
    this.header,
    this.onRefresh,
    this.padding,
    this.controller,
    this.physics,
  });

  final AppPageHeader? header;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final EdgeInsets? padding;
  final ScrollController? controller;
  final ScrollPhysics? physics;

  @override
  State<AppScrollView> createState() => _AppScrollViewState();
}

class _AppScrollViewState extends State<AppScrollView>
    with SingleTickerProviderStateMixin {
  static const double _maxPull = 110.0;
  static const double _refreshThreshold = 64.0;

  ScrollController? _ownController;
  late final AnimationController _springController;
  Animation<double>? _springAnimation;
  Timer? _wheelReleaseTimer;
  double _pullOffset = 0.0;
  bool _crossedThreshold = false;

  ScrollController get _controller =>
      widget.controller ?? (_ownController ??= ScrollController());

  @override
  void initState() {
    super.initState();
    _springController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    )..addListener(() {
        final anim = _springAnimation;
        if (anim != null && mounted) {
          setState(() => _pullOffset = anim.value);
        }
      });
  }

  @override
  void dispose() {
    _wheelReleaseTimer?.cancel();
    _springController.dispose();
    _ownController?.dispose();
    super.dispose();
  }

  void _setPull(double next) {
    final clamped = next.clamp(0.0, _maxPull);
    if (clamped == _pullOffset) return;
    _springController.stop();
    setState(() {
      _pullOffset = clamped;
      if (clamped >= _refreshThreshold) {
        _crossedThreshold = true;
      }
    });
  }

  void _releasePull() {
    _wheelReleaseTimer?.cancel();
    _wheelReleaseTimer = null;

    final shouldRefresh = _crossedThreshold && widget.onRefresh != null;
    _crossedThreshold = false;
    if (shouldRefresh) {
      unawaited(widget.onRefresh!());
    }

    if (_pullOffset <= 0.0) return;
    _springAnimation = Tween<double>(begin: _pullOffset, end: 0.0).animate(
      CurvedAnimation(parent: _springController, curve: Curves.easeOutCubic),
    );
    _springController.forward(from: 0.0);
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (widget.header == null) return false;
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }

    if (notification is OverscrollNotification) {
      if (notification.overscroll < 0 && notification.dragDetails != null) {
        _setPull(_pullOffset + (-notification.overscroll) * 0.55);
      }
    } else if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0.0;
      if (_pullOffset > 0.0 && delta > 0.0) {
        _setPull(_pullOffset - delta);
      }
    } else if (notification is ScrollEndNotification) {
      _releasePull();
    }
    return false;
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (widget.header == null || event is! PointerScrollEvent) return;
    if (!_controller.hasClients) return;
    final dy = event.scrollDelta.dy;
    if (dy < 0 && _controller.position.pixels <= 0.5) {
      _setPull(_pullOffset + (-dy) * 0.45);
      _wheelReleaseTimer?.cancel();
      _wheelReleaseTimer =
          Timer(const Duration(milliseconds: 220), _releasePull);
    } else if (dy > 0 && _pullOffset > 0.0) {
      _setPull(_pullOffset - dy * 0.45);
      if (_pullOffset <= 0.0) {
        _wheelReleaseTimer?.cancel();
        _wheelReleaseTimer = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final layout = AppLayout.of(context);
    final progress = (_pullOffset / _maxPull).clamp(0.0, 1.0);
    final items = <Widget>[
      if (widget.header != null) widget.header!.copyWith(expandProgress: progress),
      ...widget.children,
    ];

    Widget list = ListView(
      controller: _controller,
      physics: widget.physics ??
          const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      padding: widget.padding ?? layout.pagePadding,
      children: items,
    );

    if (widget.header != null) {
      list = Listener(
        onPointerSignal: _handlePointerSignal,
        child: NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: list,
        ),
      );
    }

    final width = layout.contentMaxWidth;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width.isFinite ? width : double.infinity,
        ),
        child: list,
      ),
    );
  }
}

/// Lets descendants switch the shell's selected tab (for example the
/// dashboard's settings shortcut).
class MainShellScope extends InheritedWidget {
  const MainShellScope({
    super.key,
    required this.goToTab,
    required super.child,
  });

  final ValueChanged<int> goToTab;

  static MainShellScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<MainShellScope>();
  }

  static MainShellScope of(BuildContext context) {
    final scope = maybeOf(context);
    assert(scope != null, 'MainShellScope.of() called outside MainShell');
    return scope!;
  }

  @override
  bool updateShouldNotify(MainShellScope oldWidget) => false;
}
