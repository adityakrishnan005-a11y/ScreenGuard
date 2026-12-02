import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/services/app_resolver.dart';
import 'package:screenguard/services/crash_reporter.dart';
import 'package:screenguard/services/daemon_service.dart';
import 'package:screenguard/services/theme_service.dart';
import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/screens/first_run_screen.dart';
import 'package:screenguard/screens/main_shell.dart';
import 'package:screenguard/screens/times_up_screen.dart';
import 'package:screenguard/screens/focus_block_screen.dart';

void main(List<String> args) {
  final crashReporter = CrashReporter();

  // Catch Flutter framework errors (layout, rendering, etc.)
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    crashReporter.recordCrash(
      source: 'gui',
      error: details.exceptionAsString(),
      stackTrace: details.stack?.toString(),
    );
  };

  // Catch all other unhandled Dart async errors
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();

    // No database handle here: every read and write leaves through the native
    // broker. The API opens SQLite itself only if no broker is running.
    final api = ScreenGuardApi.forGui();
    final resolver = AppResolver();
    resolver.init();
    final daemonService = DaemonService();
    final themeService = ThemeService(api.policy);

    String? timesUpApp;
    String? focusBlockApp;
    int? focusBlockPid;
    int? openWrapCycle;
    for (final arg in args) {
      if (arg.startsWith('--times-up=')) {
        timesUpApp = arg.substring(11).trim();
      } else if (arg.startsWith('--focus-block=')) {
        focusBlockApp = arg.substring(14).trim();
      } else if (arg.startsWith('--pid=')) {
        focusBlockPid = int.tryParse(arg.substring(6).trim());
      } else if (arg.startsWith('--open-wrap=')) {
        openWrapCycle = int.tryParse(arg.substring(12).trim());
      }
    }

    runApp(
      MultiProvider(
        providers: [
          Provider<ScreenGuardApi>.value(value: api),
          Provider<CrashReporter>.value(value: crashReporter),
          ChangeNotifierProvider<DaemonService>.value(value: daemonService),
          ChangeNotifierProvider<ThemeService>.value(value: themeService),
        ],
        child: MyApp(
          timesUpApp: timesUpApp,
          focusBlockApp: focusBlockApp,
          focusBlockPid: focusBlockPid,
          openWrapCycle: openWrapCycle,
          resolver: resolver,
        ),
      ),
    );
  }, (error, stackTrace) {
    crashReporter.recordCrash(
      source: 'gui',
      error: error.toString(),
      stackTrace: stackTrace.toString(),
    );
  });
}

class MyApp extends StatefulWidget {
  final String? timesUpApp;
  final String? focusBlockApp;
  final int? focusBlockPid;
  final int? openWrapCycle;
  final AppResolver resolver;

  const MyApp({
    super.key,
    this.timesUpApp,
    this.focusBlockApp,
    this.focusBlockPid,
    this.openWrapCycle,
    required this.resolver,
  });

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  /// Null until the first-run decision has been made. The screen is shown
  /// only once, on the very first launch of a fresh install.
  bool? _firstRunDone;

  @override
  void initState() {
    super.initState();
    _firstRunDone = _readFirstRunState();
  }

  bool _readFirstRunState() {
    try {
      final api = Provider.of<ScreenGuardApi>(context, listen: false);
      return api.policy.getSetting('first_run_complete') == '1';
    } catch (_) {
      // The broker is unreachable and the fallback cannot answer yet: show
      // the first-run screen rather than skipping the consent decisions.
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeService = Provider.of<ThemeService>(context);
    Widget homeWidget;

    if (_firstRunDone == false) {
      homeWidget = FirstRunScreen(
        onFinished: () => setState(() => _firstRunDone = true),
      );
    } else {
      homeWidget = MainShell(
        initialTab: widget.openWrapCycle != null ? 2 : 0,
        initialWrapCycle: widget.openWrapCycle,
      );
      if (widget.timesUpApp != null && widget.timesUpApp!.isNotEmpty) {
        final meta = widget.resolver.resolve(widget.timesUpApp!);
        homeWidget = TimesUpScreen(
          app: widget.timesUpApp!,
          appName: meta.name,
          pid: widget.focusBlockPid,
        );
      } else if (widget.focusBlockApp != null &&
          widget.focusBlockApp!.isNotEmpty) {
        final meta = widget.resolver.resolve(widget.focusBlockApp!);
        homeWidget = FocusBlockScreen(
          app: widget.focusBlockApp!,
          appName: meta.name,
          pid: widget.focusBlockPid,
        );
      }
    }

    return MaterialApp(
      title: 'ScreenGuard',
      debugShowCheckedModeBanner: false,
      themeMode: themeService.themeMode,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: homeWidget,
    );
  }
}
