import 'dart:ffi';
import 'dart:io';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

bool _sqliteInitialized = false;

void _ensureSqliteLoaded() {
  if (_sqliteInitialized) return;
  _sqliteInitialized = true;
  if (Platform.isLinux) {
    open.overrideFor(OperatingSystem.linux, () {
      final candidates = [
        'libsqlite3.so.0',
        'libsqlite3.so',
        '/usr/lib64/libsqlite3.so.0',
        '/usr/lib/x86_64-linux-gnu/libsqlite3.so.0',
        '/usr/lib/libsqlite3.so.0',
      ];
      for (final name in candidates) {
        try {
          return DynamicLibrary.open(name);
        } catch (_) {}
      }
      return DynamicLibrary.process();
    });
  }
}

/// Out-of-process writer for the session/event stream.
///
/// `digiwelld-store` owns the SQLite write lock once it is configured. The
/// daemon keeps a read-write handle for reads and recovery, but every
/// mutation goes through this sink so two processes can never interleave a
/// close with an open. Without a sink (older install, GUI fallback, tests)
/// DatabaseService writes locally exactly as before.
abstract class StorageWriteSink {
  void recordEvent(String kind, {int? at, String? app, String? detail});

  int openSession({
    required String app,
    String? appName,
    String? title,
    int? pid,
    required int startedAt,
    required bool idle,
  });

  void closeSession(int id, int endedAt);

  int closeOrphanedSessions({int maxDurationMs = 10000, int? preserveId});
}

class DatabaseService {
  late final Database db;
  late final String path;

  /// When set, the mutating methods below delegate here instead of touching
  /// SQLite directly. The daemon installs it from SCREENGUARD_STORE_SOCKET.
  StorageWriteSink? writeSink;

  String _resolvePath() {
    final home = Platform.environment['HOME'];
    final xdg = Platform.environment['XDG_DATA_HOME'];
    final base = xdg != null
        ? '$xdg/screenguard'
        : '${home ?? '/tmp'}/.local/share/screenguard';
    Directory(base).createSync(recursive: true);
    return '$base/usage.db';
  }

  bool _initialized = false;

  void init({String? path}) {
    if (_initialized) return; // Guard against double-init
    _initialized = true;
    _ensureSqliteLoaded();
    this.path = path ?? _resolvePath();
    db = sqlite3.open(this.path);
    // busy_timeout MUST come first: switching journal_mode needs the write
    // lock, and without a timeout already set it fails instantly with
    // SQLITE_BUSY (261) whenever the store worker holds the lock at daemon
    // startup — the daemon then exits and the supervisor restarts it.
    // (The C workers set busy_timeout before journal_mode for this reason.)
    db.execute('PRAGMA busy_timeout=5000;');
    db.execute('PRAGMA journal_mode=WAL;');
    db.execute('PRAGMA synchronous=NORMAL;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        app TEXT NOT NULL,
        app_name TEXT,
        title TEXT,
        pid INTEGER,
        started_at INTEGER NOT NULL,
        ended_at INTEGER,
        duration_ms INTEGER,
        idle INTEGER DEFAULT 0
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS app_limits (
        app TEXT PRIMARY KEY,
        limit_ms INTEGER NOT NULL,
        temp_extension_ms INTEGER DEFAULT 0,
        enabled INTEGER DEFAULT 1
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS distracting_apps (
        app TEXT PRIMARY KEY
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS focus_profiles (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        icon TEXT NOT NULL DEFAULT 'center_focus_strong',
        duration_minutes INTEGER NOT NULL DEFAULT 25,
        custom_duration_minutes INTEGER NOT NULL DEFAULT 25,
        total_cycles INTEGER NOT NULL DEFAULT 1,
        break_minutes INTEGER NOT NULL DEFAULT 5,
        sort_order INTEGER NOT NULL DEFAULT 0,
        is_default INTEGER NOT NULL DEFAULT 0
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS focus_profile_apps (
        profile_id INTEGER NOT NULL,
        app TEXT NOT NULL,
        PRIMARY KEY (profile_id, app)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS focus_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        started_at INTEGER NOT NULL,
        ended_at INTEGER,
        duration_minutes INTEGER NOT NULL,
        completed INTEGER DEFAULT 0
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS active_focus_state (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        end_time_ms INTEGER NOT NULL,
        duration_minutes INTEGER NOT NULL,
        is_paused INTEGER DEFAULT 0,
        remaining_seconds INTEGER DEFAULT 0
      );
    ''');
    try {
      db.execute(
          'ALTER TABLE active_focus_state ADD COLUMN is_paused INTEGER DEFAULT 0;');
    } catch (_) {}
    try {
      db.execute(
          'ALTER TABLE active_focus_state ADD COLUMN remaining_seconds INTEGER DEFAULT 0;');
    } catch (_) {}
    try {
      db.execute(
          'ALTER TABLE active_focus_state ADD COLUMN current_cycle INTEGER DEFAULT 1;');
    } catch (_) {}
    try {
      db.execute(
          'ALTER TABLE active_focus_state ADD COLUMN total_cycles INTEGER DEFAULT 1;');
    } catch (_) {}
    try {
      db.execute(
          'ALTER TABLE active_focus_state ADD COLUMN is_break INTEGER DEFAULT 0;');
    } catch (_) {}
    try {
      db.execute(
          'ALTER TABLE active_focus_state ADD COLUMN break_duration_minutes INTEGER DEFAULT 5;');
    } catch (_) {}
    try {
      db.execute(
          'ALTER TABLE active_focus_state ADD COLUMN profile_id INTEGER;');
    } catch (_) {}
    db.execute('''
      CREATE TABLE IF NOT EXISTS events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        at INTEGER NOT NULL,
        kind TEXT NOT NULL,
        app TEXT,
        detail TEXT
      );
    ''');
    db.execute(
        'CREATE INDEX IF NOT EXISTS idx_sessions_started ON sessions(started_at);');
    db.execute('CREATE INDEX IF NOT EXISTS idx_events_at ON events(at);');
    db.execute(
        'CREATE INDEX IF NOT EXISTS idx_events_kind_at ON events(kind, at);');
    db.execute('CREATE INDEX IF NOT EXISTS idx_sessions_app ON sessions(app);');
    _migrateFocusProfiles();
    _migrateCorruptedAppNames();
    _purgeDesktopShellSessions();
    _pruneEvents(keepDays: eventRetentionDays);
    _ensureInstallAnchor();
  }

  void _ensureInstallAnchor() {
    try {
      final existing = db.select(
        "SELECT value FROM settings WHERE key = 'installed_at_ms';",
      );
      if (existing.isNotEmpty && existing.first['value'] != null) return;
      var anchor = DateTime.now().millisecondsSinceEpoch;
      final minRows = db.select(
        'SELECT MIN(started_at) AS m FROM sessions WHERE started_at > 0;',
      );
      final earliest = minRows.first['m'] as int?;
      if (earliest != null && earliest > 0 && earliest < anchor) {
        anchor = earliest;
      }
      db.execute(
        "INSERT OR IGNORE INTO settings (key, value) VALUES ('installed_at_ms', ?);",
        [anchor.toString()],
      );
    } catch (_) {}
  }

  /// Install anchor timestamp (`installed_at_ms`) matching C `getInstallMs`.
  int getInstallMs() {
    final existing = db.select(
      "SELECT value FROM settings WHERE key = 'installed_at_ms';",
    );
    if (existing.isNotEmpty && existing.first['value'] != null) {
      final parsed = int.tryParse(existing.first['value'].toString());
      if (parsed != null && parsed > 0) return parsed;
    }
    final minRows = db.select(
      'SELECT MIN(started_at) AS m FROM sessions WHERE started_at > 0;',
    );
    final earliest = minRows.first['m'] as int?;
    if (earliest != null && earliest > 0) return earliest;
    return DateTime.now().millisecondsSinceEpoch;
  }

  /// Event kinds. Events are the *transition* stream (what changed and when),
  /// not the aggregate usage facts in `sessions`. Keeping them separate means
  /// "how long did I use Firefox today" stays a cheap SUM, while "when did the
  /// screen lock / the day roll over / the daemon restart" becomes answerable.
  static const String evSessionOpen = 'session.open';
  static const String evSessionClose = 'session.close';
  static const String evIdleEnter = 'idle.enter';
  static const String evIdleLeave = 'idle.leave';
  static const String evDayRollover = 'day.rollover';
  static const String evDaemonStart = 'daemon.start';
  static const String evDaemonStop = 'daemon.stop';
  static const String evLock = 'lock';
  static const String evUnlock = 'unlock';
  static const String evSuspend = 'suspend';
  static const String evResume = 'resume';

  /// Events older than this are dropped on startup. The stream is diagnostic
  /// and backfill material, not the source of truth for totals.
  static const int eventRetentionDays = 90;

  /// Upper bound for a daily-totals window. Keeps the response bounded on
  /// both the broker and the fallback path.
  static const int maxDailyTotalsDays = 366;

  /// Append one transition. Best-effort by design: losing an event must never
  /// break tracking or a policy write.
  void recordEvent(String kind, {int? at, String? app, String? detail}) {
    final sink = writeSink;
    if (sink != null) {
      sink.recordEvent(kind, at: at, app: app, detail: detail);
      return;
    }
    try {
      db.execute(
        'INSERT INTO events (at, kind, app, detail) VALUES (?,?,?,?)',
        [at ?? DateTime.now().millisecondsSinceEpoch, kind, app, detail],
      );
    } catch (_) {}
  }

  /// Most recent events, newest first. Read-only.
  List<Map<String, dynamic>> recentEvents({int limit = 200}) {
    final bounded = limit <= 0 ? 1 : (limit > 2000 ? 2000 : limit);
    return db.select('SELECT * FROM events ORDER BY at DESC, id DESC LIMIT ?;',
        [bounded]).cast<Map<String, dynamic>>();
  }

  int eventCount() {
    final rows = db.select('SELECT COUNT(*) AS n FROM events;');
    return rows.first['n'] as int;
  }

  /// Every event inside one local calendar day, oldest first.
  List<Map<String, dynamic>> eventsForDay(DateTime day) {
    final start = dayStartMs(day);
    final end = nextDayStartMs(day);
    return db.select(
        'SELECT * FROM events WHERE at >= ? AND at < ? ORDER BY at, id;',
        [start, end]).cast<Map<String, dynamic>>();
  }

  int _pruneEvents({int keepDays = eventRetentionDays}) {
    try {
      final cutoff = DateTime.now()
          .subtract(Duration(days: keepDays))
          .millisecondsSinceEpoch;
      db.execute('DELETE FROM events WHERE at < ?;', [cutoff]);
      return db.updatedRows;
    } catch (_) {
      return 0;
    }
  }

  /// One-time cleanup for history recorded before desktop-shell windows
  /// were excluded: those rows are wallpaper/panel focus time, not app use.
  void _purgeDesktopShellSessions() {
    try {
      final placeholders = desktopShellApps.map((_) => '?').join(',');
      db.execute(
        'DELETE FROM sessions WHERE app IN ($placeholders);',
        desktopShellApps,
      );
    } catch (_) {}
  }

  void _migrateCorruptedAppNames() {
    try {
      db.execute(
          "UPDATE sessions SET app_name = 'Firefox' WHERE (app = 'org.mozilla.firefox' OR app = 'firefox') AND (app_name LIKE 'Open the Profile Manager%' OR app_name LIKE 'Open a New %' OR app_name IS NULL);");
      db.execute(
          "UPDATE sessions SET app_name = 'Chromium' WHERE (app = 'chromium-browser' OR app = 'chromium') AND (app_name LIKE 'Open a New %' OR app_name IS NULL);");
      db.execute(
          "UPDATE sessions SET app_name = 'Files' WHERE app LIKE '%nautilus%' AND (app_name = 'New Window' OR app_name IS NULL);");
      db.execute(
          "UPDATE sessions SET app_name = 'Terminal' WHERE app LIKE '%ptyxis%' AND (app_name = 'Preferences' OR app_name LIKE 'New %' OR app_name IS NULL);");
      db.execute(
          "UPDATE sessions SET app_name = 'Text Editor' WHERE app LIKE '%texteditor%' AND (app_name = 'New Window' OR app_name IS NULL);");
    } catch (_) {}
  }

  int openSession({
    required String app,
    String? appName,
    String? title,
    int? pid,
    required int startedAt,
    required bool idle,
  }) {
    final sink = writeSink;
    if (sink != null) {
      return sink.openSession(
        app: app,
        appName: appName,
        title: title,
        pid: pid,
        startedAt: startedAt,
        idle: idle,
      );
    }
    db.execute(
      'INSERT INTO sessions (app, app_name, title, pid, started_at, idle) VALUES (?,?,?,?,?,?)',
      [app, appName, title, pid, startedAt, idle ? 1 : 0],
    );
    final id = db.lastInsertRowId;
    recordEvent(evSessionOpen,
        at: startedAt, app: app, detail: 'id=$id idle=${idle ? 1 : 0}');
    return id;
  }

  /// One session row, or null when [id] no longer exists. The session-memory
  /// recovery path uses this to verify that the row it remembers is still open
  /// before adopting it.
  Map<String, dynamic>? getSession(int id) {
    final rows = db.select('SELECT * FROM sessions WHERE id = ?;', [id]);
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first);
  }

  /// Close an open session exactly once.
  ///
  /// Two recovery paths can legitimately race here: the tracker's own
  /// slow-restart handler and the C session worker's startup decision. Both
  /// may report the same id, so the `ended_at IS NULL` guard makes a repeated
  /// close a no-op instead of moving the end time forward.
  void closeSession(int id, int endedAt) {
    final sink = writeSink;
    if (sink != null) {
      sink.closeSession(id, endedAt);
      return;
    }
    final rows = db.select(
        'SELECT started_at, app FROM sessions '
        'WHERE id = ? AND ended_at IS NULL;',
        [id]);
    if (rows.isEmpty) return;
    final started = rows.first['started_at'] as int;
    final app = rows.first['app'] as String?;
    final duration = endedAt > started ? endedAt - started : 0;
    db.execute(
      'UPDATE sessions SET ended_at = ?, duration_ms = ? '
      'WHERE id = ? AND ended_at IS NULL;',
      [endedAt, duration, id],
    );
    if (db.updatedRows == 0) return;
    recordEvent(evSessionClose,
        at: endedAt, app: app, detail: 'id=$id durationMs=$duration');
  }

  /// Desktop shell components whose windows represent the wallpaper/panel,
  /// not real app usage. Tracked like `unknown`: excluded from every total
  /// and never given an open session. Lowercase app ids (backends lowercase).
  /// NOTE: file managers (caja, nemo, nautilus, pcmanfm) are deliberately NOT
  /// here — only their desktop-only counterparts — so Files tracking keeps
  /// working on MATE/Cinnamon/LXQt.
  static const desktopShellApps = [
    'xfdesktop', // XFCE desktop
    'nemo-desktop', // Cinnamon desktop (file manager is `nemo`)
    'plasmashell', // KDE Plasma shell
    'gnome-shell', // GNOME shell
    'mutter', // GNOME compositor
    // Portal backend dialogs (screencast picker "Capture Input", file
    // chooser "Open With"): real focused windows, but system UI, not app
    // usage. Without this they accumulated ~1h of fake screen time.
    'xdg-desktop-portal',
    'xdg-desktop-portal-gnome',
    'xdg-desktop-portal-gtk',
    'xdg-desktop-portal-kde',
  ];

  static String get _excludedAppsFilter {
    final shells = desktopShellApps.map((a) => "'$a'").join(',');
    return "app NOT IN ('unknown', 'com.example.screenguard', 'screenguard', $shells) AND app NOT LIKE 'window:%'";
  }

  int todayTotalMs() {
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    final start = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final rows = db.select(
      "SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ?;",
      [nowMs, start],
    );
    return rows.first['t'] as int;
  }

  int yesterdayTotalMs() {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final yesterdayStart =
        todayStart.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
    final yesterdayEnd = todayStart.millisecondsSinceEpoch - 1;

    final rows = db.select(
      "SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ? AND started_at <= ?;",
      [yesterdayEnd, yesterdayStart, yesterdayEnd],
    );
    return rows.first['t'] as int;
  }

  List<Map<String, dynamic>> appHistory(String app, {int days = 7}) {
    return db.select(
      "SELECT date(started_at/1000,'unixepoch','localtime') AS d, SUM(duration_ms) AS t FROM sessions WHERE idle=0 AND app = ? AND started_at >= strftime('%s','now',?,'start of day')*1000 GROUP BY d ORDER BY d;",
      [app, '-${days - 1} day'],
    ).cast<Map<String, dynamic>>();
  }

  int recentUnknownSessions({int minutes = 10}) {
    final rows = db.select(
      "SELECT COUNT(*) AS t FROM sessions WHERE app = 'unknown' AND started_at >= (strftime('%s','now') - ?)*1000;",
      [minutes * 60],
    );
    return rows.first['t'] as int;
  }

  int getAppTodayMs(String app, {List<String>? aliases}) {
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    final start = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final appList = (aliases != null && aliases.isNotEmpty)
        ? (aliases.contains(app) ? aliases : [app, ...aliases])
        : [app];
    final placeholders = List.filled(appList.length, '?').join(',');
    final rows = db.select(
      "SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=0 AND app IN ($placeholders) AND started_at >= ?;",
      [nowMs, ...appList, start],
    );
    return rows.first['t'] as int;
  }

  /// When the app was last in the foreground, in ms, or null if it has never
  /// been seen. `idle` sessions do not count: standby is about not being used,
  /// and an idle session is the absence of use.
  int? lastAppActivityMs(String app, {List<String>? aliases}) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final appList = (aliases != null && aliases.isNotEmpty)
        ? (aliases.contains(app) ? aliases : [app, ...aliases])
        : [app];
    final placeholders = List.filled(appList.length, '?').join(',');
    final rows = db.select(
      "SELECT MAX(CASE WHEN ended_at IS NULL THEN ? ELSE ended_at END) AS last "
      "FROM sessions WHERE idle=0 AND app IN ($placeholders);",
      [nowMs, ...appList],
    );
    return rows.first['last'] as int?;
  }

  /// Android's `isAppInactive`: true when the app has not been in the
  /// foreground for [inactiveAfterMs]. This is derived from session gaps, not
  /// from whether a process is alive — a background download keeps a process
  /// running but is still inactive from the user's point of view.
  bool isAppInactive(
    String app, {
    List<String>? aliases,
    int inactiveAfterMs = 12 * 60 * 60 * 1000,
  }) {
    final last = lastAppActivityMs(app, aliases: aliases);
    if (last == null) return true;
    return DateTime.now().millisecondsSinceEpoch - last >= inactiveAfterMs;
  }

  /// Every tracked app whose last foreground use is older than
  /// [inactiveAfterMs], computed in one query.
  List<String> inactiveApps({int inactiveAfterMs = 12 * 60 * 60 * 1000}) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final cutoff = nowMs - inactiveAfterMs;
    return db
        .select(
          "SELECT app, MAX(CASE WHEN ended_at IS NULL THEN ? ELSE ended_at END) AS last "
          "FROM sessions WHERE $_excludedAppsFilter GROUP BY app "
          "HAVING last < ? ORDER BY last;",
          [nowMs, cutoff],
        )
        .map((row) => row['app'] as String)
        .toList();
  }

  Map<String, dynamic>? getAppLimit(String app, {List<String>? aliases}) {
    var rows = db.select('SELECT * FROM app_limits WHERE app = ?', [app]);
    if (rows.isNotEmpty) return rows.first.cast<String, dynamic>();

    if (aliases != null) {
      for (final alias in aliases) {
        if (alias == app) continue;
        rows = db.select('SELECT * FROM app_limits WHERE app = ?', [alias]);
        if (rows.isNotEmpty) return rows.first.cast<String, dynamic>();
      }
    }
    return null;
  }

  void setAppLimit(String app, int limitMs, {bool enabled = true}) {
    db.execute(
      'INSERT INTO app_limits (app, limit_ms, temp_extension_ms, enabled) VALUES (?, ?, 0, ?) ON CONFLICT(app) DO UPDATE SET limit_ms = ?, enabled = ?;',
      [app, limitMs, enabled ? 1 : 0, limitMs, enabled ? 1 : 0],
    );
  }

  void addTempExtension(String app, int extensionMs) {
    db.execute(
      'UPDATE app_limits SET temp_extension_ms = temp_extension_ms + ? WHERE app = ?',
      [extensionMs, app],
    );
  }

  void deleteAppLimit(String app) {
    db.execute('DELETE FROM app_limits WHERE app = ?', [app]);
  }

  Set<String> getDistractingApps() {
    // Always read from the DB: this is a tiny table and the daemon relies on
    // it every tick. Caching it meant that removing an app from the Focus
    // list had no effect until the daemon was restarted — real users saw the
    // app keep being blocked after they had unchecked it.
    final rows = db.select('SELECT app FROM distracting_apps');
    return rows.map((r) => r['app'] as String).toSet();
  }

  void toggleDistractingApp(String app) {
    final exists =
        db.select('SELECT app FROM distracting_apps WHERE app = ?', [app]);
    if (exists.isNotEmpty) {
      db.execute('DELETE FROM distracting_apps WHERE app = ?', [app]);
    } else {
      db.execute('INSERT INTO distracting_apps (app) VALUES (?)', [app]);
    }
  }

  bool isDistractingApp(String app, {List<String>? aliases}) {
    final set = getDistractingApps();
    if (set.contains(app)) return true;
    if (aliases != null) {
      for (final a in aliases) {
        if (set.contains(a)) return true;
      }
    }
    return false;
  }

  // ── Focus profiles ─────────────────────────────────────────────────────────

  /// Creates the two default focus profiles on first run and moves the legacy
  /// global blocklist into the first profile so nothing is lost.
  void _migrateFocusProfiles() {
    final count =
        db.select('SELECT COUNT(*) AS n FROM focus_profiles').first['n'] as int;
    if (count > 0) {
      if (getActiveFocusProfileId() == null) {
        final first =
            db.select('SELECT id FROM focus_profiles ORDER BY sort_order, id LIMIT 1');
        if (first.isNotEmpty) {
          setActiveFocusProfile(first.first['id'] as int);
        }
      }
      return;
    }

    final cycles = getPomodoroCyclesCount().clamp(1, 20);
    final breakMins = getPomodoroBreakMinutes().clamp(1, 60);

    db.execute(
      'INSERT INTO focus_profiles (name, icon, duration_minutes, custom_duration_minutes, total_cycles, break_minutes, sort_order, is_default) '
      'VALUES (?, ?, 25, 25, ?, ?, 0, 1);',
      ['Me time', 'spa', cycles, breakMins],
    );
    final meId = db.lastInsertRowId;
    db.execute(
      'INSERT INTO focus_profiles (name, icon, duration_minutes, custom_duration_minutes, total_cycles, break_minutes, sort_order, is_default) '
      'VALUES (?, ?, 25, 25, ?, ?, 1, 1);',
      ['Work time', 'work', cycles, breakMins],
    );

    // Preserve the old single blocklist as the first profile's list.
    db.execute(
      'INSERT OR IGNORE INTO focus_profile_apps (profile_id, app) SELECT ?, app FROM distracting_apps;',
      [meId],
    );
    setActiveFocusProfile(meId);
  }

  List<Map<String, dynamic>> getFocusProfiles() {
    return db
        .select('SELECT * FROM focus_profiles ORDER BY sort_order ASC, id ASC')
        .cast<Map<String, dynamic>>();
  }

  Map<String, dynamic>? getFocusProfile(int id) {
    final rows = db.select('SELECT * FROM focus_profiles WHERE id = ?', [id]);
    return rows.isEmpty ? null : rows.first.cast<String, dynamic>();
  }

  int addFocusProfile(String name, {String icon = 'center_focus_strong'}) {
    final next = db
        .select('SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM focus_profiles')
        .first['n'] as int;
    db.execute(
      'INSERT INTO focus_profiles (name, icon, duration_minutes, custom_duration_minutes, total_cycles, break_minutes, sort_order, is_default) '
      'VALUES (?, ?, 25, 25, ?, ?, ?, 0);',
      [
        name.trim().isEmpty ? 'Focus mode' : name.trim(),
        icon,
        getPomodoroCyclesCount(),
        getPomodoroBreakMinutes(),
        next,
      ],
    );
    return db.lastInsertRowId;
  }

  void updateFocusProfile(
    int id, {
    String? name,
    String? icon,
    int? durationMinutes,
    int? customDurationMinutes,
    int? totalCycles,
    int? breakMinutes,
  }) {
    final current = getFocusProfile(id);
    if (current == null) return;
    final trimmed = name?.trim();
    db.execute(
      'UPDATE focus_profiles SET name = ?, icon = ?, duration_minutes = ?, custom_duration_minutes = ?, total_cycles = ?, break_minutes = ? WHERE id = ?;',
      [
        (trimmed != null && trimmed.isNotEmpty) ? trimmed : current['name'],
        icon ?? current['icon'],
        durationMinutes ?? current['duration_minutes'],
        customDurationMinutes ?? current['custom_duration_minutes'],
        (totalCycles ?? current['total_cycles'] as int).clamp(1, 20),
        (breakMinutes ?? current['break_minutes'] as int).clamp(1, 60),
        id,
      ],
    );
  }

  void deleteFocusProfile(int id) {
    final profile = getFocusProfile(id);
    if (profile == null || (profile['is_default'] as int? ?? 0) == 1) return;
    db.execute('DELETE FROM focus_profile_apps WHERE profile_id = ?;', [id]);
    db.execute('DELETE FROM focus_profiles WHERE id = ?;', [id]);
    if (getActiveFocusProfileId() == id) {
      final first =
          db.select('SELECT id FROM focus_profiles ORDER BY sort_order, id LIMIT 1');
      if (first.isNotEmpty) {
        setActiveFocusProfile(first.first['id'] as int);
      }
    }
  }

  Set<String> getFocusProfileApps(int profileId) {
    final rows = db.select(
      'SELECT app FROM focus_profile_apps WHERE profile_id = ?;',
      [profileId],
    );
    return rows.map((r) => r['app'] as String).toSet();
  }

  void toggleFocusProfileApp(int profileId, String app) {
    final exists = db.select(
      'SELECT app FROM focus_profile_apps WHERE profile_id = ? AND app = ?;',
      [profileId, app],
    );
    if (exists.isNotEmpty) {
      db.execute(
        'DELETE FROM focus_profile_apps WHERE profile_id = ? AND app = ?;',
        [profileId, app],
      );
    } else {
      db.execute(
        'INSERT INTO focus_profile_apps (profile_id, app) VALUES (?, ?);',
        [profileId, app],
      );
    }
  }

  /// Copies a profile's blocklist into the runtime table the tracker reads.
  void syncDistractingAppsForProfile(int profileId) {
    final apps = getFocusProfileApps(profileId);
    db.execute('DELETE FROM distracting_apps;');
    for (final app in apps) {
      db.execute('INSERT OR IGNORE INTO distracting_apps (app) VALUES (?);', [app]);
    }
  }

  int? getActiveFocusProfileId() {
    final raw = getSetting('active_focus_profile_id', defaultValue: '');
    final id = int.tryParse(raw);
    if (id == null || getFocusProfile(id) == null) return null;
    return id;
  }

  void setActiveFocusProfile(int id) {
    setSetting('active_focus_profile_id', id.toString());
  }

  void startFocusSession(
    int durationMinutes, {
    int? totalCycles,
    int? breakMinutes,
    int? profileId,
  }) {
    final profile = profileId != null ? getFocusProfile(profileId) : null;
    if (profileId != null && profile == null) {
      // Syncing an unknown profile would empty the runtime blocklist and
      // leave the session blocking nothing.
      throw ArgumentError.value(
          profileId, 'profileId', 'no such focus profile');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final endTime = now + (durationMinutes * 60 * 1000);
    final remainingSec = durationMinutes * 60;
    final cycles = totalCycles ??
        (isPomodoroLoopEnabled()
            ? (profile?['total_cycles'] as int? ?? getPomodoroCyclesCount())
            : 1);
    final brkMins = breakMinutes ??
        (profile?['break_minutes'] as int? ?? getPomodoroBreakMinutes());

    if (profileId != null) {
      syncDistractingAppsForProfile(profileId);
      setActiveFocusProfile(profileId);
    }

    db.execute(
      'INSERT INTO active_focus_state (id, end_time_ms, duration_minutes, is_paused, remaining_seconds, current_cycle, total_cycles, is_break, break_duration_minutes, profile_id) VALUES (1, ?, ?, 0, ?, 1, ?, 0, ?, ?) ON CONFLICT(id) DO UPDATE SET end_time_ms = ?, duration_minutes = ?, is_paused = 0, remaining_seconds = ?, current_cycle = 1, total_cycles = ?, is_break = 0, break_duration_minutes = ?, profile_id = ?;',
      [
        endTime, durationMinutes, remainingSec, cycles, brkMins, profileId,
        endTime, durationMinutes, remainingSec, cycles, brkMins, profileId
      ],
    );
    db.execute(
      'INSERT INTO focus_sessions (started_at, duration_minutes, completed) VALUES (?, ?, 0)',
      [now, durationMinutes],
    );
  }

  void pauseFocusSession() {
    final state = getActiveFocusState();
    if (state == null || (state['is_paused'] as int? ?? 0) == 1) return;
    final endTime = state['end_time_ms'] as int?;
    if (endTime == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final remainingSec = ((endTime - now) / 1000).ceil().clamp(0, 999999);
    db.execute(
      'UPDATE active_focus_state SET is_paused = 1, remaining_seconds = ? WHERE id = 1;',
      [remainingSec],
    );
  }

  void resumeFocusSession() {
    final rows = db.select('SELECT * FROM active_focus_state WHERE id = 1');
    if (rows.isEmpty) return;
    final state = rows.first.cast<String, dynamic>();
    if ((state['is_paused'] as int? ?? 0) == 0) return;
    final isBreak = (state['is_break'] as int? ?? 0) == 1;
    final fallbackMins = isBreak
        ? (state['break_duration_minutes'] as int? ?? 5)
        : (state['duration_minutes'] as int? ?? 25);
    final remainingSec =
        (state['remaining_seconds'] as int?) ?? (fallbackMins * 60);
    final now = DateTime.now().millisecondsSinceEpoch;
    final newEndTime = now + (remainingSec * 1000);
    db.execute(
      'UPDATE active_focus_state SET is_paused = 0, end_time_ms = ? WHERE id = 1;',
      [newEndTime],
    );
  }

  Map<String, dynamic>? getActiveFocusState() {
    final rows = db.select('SELECT * FROM active_focus_state WHERE id = 1');
    if (rows.isEmpty) return null;
    final state = rows.first.cast<String, dynamic>();
    final isPaused = (state['is_paused'] as int? ?? 0) == 1;
    if (isPaused) {
      return state;
    }
    final endTime = state['end_time_ms'] as int?;
    // NULL on a legacy row: hand the state back untouched and let callers
    // fall back to remaining_seconds instead of crashing on the cast.
    if (endTime == null) return state;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now >= endTime) {
      final isBreak = (state['is_break'] as int? ?? 0) == 1;
      final currentCycle = (state['current_cycle'] as int? ?? 1);
      final totalCycles = (state['total_cycles'] as int? ?? 1);
      final workDurationMins = state['duration_minutes'] as int;
      final breakMins = state['break_duration_minutes'] as int? ?? 5;

      if (!isBreak) {
        // Focus phase completed
        db.execute(
          "UPDATE focus_sessions SET ended_at = ?, completed = 1 WHERE ended_at IS NULL AND duration_minutes = ?",
          [endTime, workDurationMins],
        );

        if (currentCycle < totalCycles) {
          if (breakMins > 0) {
            // Transition to Break phase
            final breakEndMs = now + (breakMins * 60 * 1000);
            final breakSec = breakMins * 60;
            db.execute(
              'UPDATE active_focus_state SET is_break = 1, end_time_ms = ?, remaining_seconds = ? WHERE id = 1;',
              [breakEndMs, breakSec],
            );
            final updated =
                db.select('SELECT * FROM active_focus_state WHERE id = 1');
            return updated.first.cast<String, dynamic>();
          } else {
            // No break duration configured: transition directly to next Focus cycle
            final nextCycle = currentCycle + 1;
            final nextWorkEndMs = now + (workDurationMins * 60 * 1000);
            final nextWorkSec = workDurationMins * 60;
            db.execute(
              'UPDATE active_focus_state SET is_break = 0, current_cycle = ?, end_time_ms = ?, remaining_seconds = ? WHERE id = 1;',
              [nextCycle, nextWorkEndMs, nextWorkSec],
            );
            db.execute(
              'INSERT INTO focus_sessions (started_at, duration_minutes, completed) VALUES (?, ?, 0)',
              [now, workDurationMins],
            );
            final updated =
                db.select('SELECT * FROM active_focus_state WHERE id = 1');
            return updated.first.cast<String, dynamic>();
          }
        } else {
          // All cycles completed
          db.execute('DELETE FROM active_focus_state WHERE id = 1');
          return null;
        }
      } else {
        // Break phase completed -> transition to next Focus cycle
        final nextCycle = currentCycle + 1;
        if (nextCycle <= totalCycles) {
          final nextWorkEndMs = now + (workDurationMins * 60 * 1000);
          final nextWorkSec = workDurationMins * 60;
          db.execute(
            'UPDATE active_focus_state SET is_break = 0, current_cycle = ?, end_time_ms = ?, remaining_seconds = ? WHERE id = 1;',
            [nextCycle, nextWorkEndMs, nextWorkSec],
          );
          db.execute(
            'INSERT INTO focus_sessions (started_at, duration_minutes, completed) VALUES (?, ?, 0)',
            [now, workDurationMins],
          );
          final updated =
              db.select('SELECT * FROM active_focus_state WHERE id = 1');
          return updated.first.cast<String, dynamic>();
        } else {
          db.execute('DELETE FROM active_focus_state WHERE id = 1');
          return null;
        }
      }
    }
    return state;
  }

  void cancelFocusSession() {
    final now = DateTime.now().millisecondsSinceEpoch;
    db.execute('DELETE FROM active_focus_state WHERE id = 1');
    db.execute(
        'UPDATE focus_sessions SET ended_at = ?, completed = 0 WHERE ended_at IS NULL',
        [now]);
  }

  Map<String, dynamic>? getLastFocusSession() {
    final rows =
        db.select('SELECT * FROM focus_sessions ORDER BY id DESC LIMIT 1');
    if (rows.isEmpty) return null;
    return rows.first.cast<String, dynamic>();
  }

  int getCompletedFocusSessionsToday() {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final rows = db.select(
      "SELECT COUNT(*) AS t FROM focus_sessions WHERE completed = 1 AND started_at >= ?;",
      [start],
    );
    return rows.first['t'] as int;
  }

  List<Map<String, dynamic>> allTrackedApps() {
    return db
        .select(
          "SELECT app, COALESCE(app_name, app) AS app_name, SUM(duration_ms) AS t FROM sessions WHERE $_excludedAppsFilter GROUP BY app ORDER BY app_name ASC;",
        )
        .cast<Map<String, dynamic>>();
  }

  List<Map<String, dynamic>> perAppForDate(DateTime date, {int limit = 10}) {
    final start =
        DateTime(date.year, date.month, date.day).millisecondsSinceEpoch;
    final end = DateTime(date.year, date.month, date.day, 23, 59, 59, 999)
        .millisecondsSinceEpoch;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final effectiveEnd = end < nowMs ? end : nowMs;

    return db.select(
      "SELECT app, app_name, SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ? AND started_at <= ? GROUP BY app ORDER BY t DESC LIMIT ?;",
      [effectiveEnd, start, end, limit],
    ).cast<Map<String, dynamic>>();
  }

  int getIdleTimeForDate(DateTime date) {
    final start =
        DateTime(date.year, date.month, date.day).millisecondsSinceEpoch;
    final end = DateTime(date.year, date.month, date.day, 23, 59, 59, 999)
        .millisecondsSinceEpoch;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final effectiveEnd = end < nowMs ? end : nowMs;

    final rows = db.select(
      "SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=1 AND started_at >= ? AND started_at <= ?;",
      [effectiveEnd, start, end],
    );
    return rows.first['t'] as int;
  }

  List<Map<String, dynamic>> getWeekData({int weekOffset = 0}) {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final endOfWindow = todayStart.subtract(Duration(days: weekOffset * 7));
    final startOfWindow = endOfWindow.subtract(const Duration(days: 6));

    final result = <Map<String, dynamic>>[];
    for (int i = 0; i < 7; i++) {
      final day = startOfWindow.add(Duration(days: i));
      final dayStart = day.millisecondsSinceEpoch;
      final dayEnd = DateTime(day.year, day.month, day.day, 23, 59, 59, 999)
          .millisecondsSinceEpoch;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final effectiveEnd = dayEnd < nowMs ? dayEnd : nowMs;

      final rows = db.select(
        "SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ? AND started_at <= ?;",
        [effectiveEnd, dayStart, dayEnd],
      );
      final totalMs = rows.first['t'] as int;
      final dateStr =
          '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
      result.add({'d': dateStr, 't': totalMs, 'date': day});
    }
    return result;
  }

  int last30DaysTotalMs() {
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    final start = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 29))
        .millisecondsSinceEpoch;
    final rows = db.select(
      "SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ?;",
      [nowMs, start],
    );
    return rows.first['t'] as int;
  }

  /// Total active screen time between two local dates, inclusive.
  int totalForRange(DateTime from, DateTime to) {
    final start = DateTime(from.year, from.month, from.day).millisecondsSinceEpoch;
    final end = DateTime(to.year, to.month, to.day, 23, 59, 59, 999).millisecondsSinceEpoch;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final effectiveEnd = end < nowMs ? end : nowMs;
    final rows = db.select(
      "SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ? AND started_at <= ?;",
      [effectiveEnd, start, effectiveEnd],
    );
    return rows.first['t'] as int;
  }

  /// Daily active totals for the last [days] days, oldest first.
  ///
  /// The window is clamped to [1, maxDailyTotalsDays] so the broker and the
  /// in-process fallback answer the same range for any input.
  List<Map<String, dynamic>> dailyTotals({
    int days = 7,
    DateTime? from,
    DateTime? to,
  }) {
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    DateTime startDay;
    if (from != null && to != null) {
      startDay = DateTime(from.year, from.month, from.day);
      final endDay = DateTime(to.year, to.month, to.day);
      final span = endDay.difference(startDay).inDays + 1;
      days = span.clamp(1, maxDailyTotalsDays);
    } else {
      days = days.clamp(1, maxDailyTotalsDays);
      final today = DateTime(now.year, now.month, now.day);
      startDay = today.subtract(Duration(days: days - 1));
    }
    final result = <Map<String, dynamic>>[];

    for (var i = 0; i < days; i++) {
      final day = startDay.add(Duration(days: i));
      final dayStart = day.millisecondsSinceEpoch;
      final dayEnd = DateTime(day.year, day.month, day.day, 23, 59, 59, 999)
          .millisecondsSinceEpoch;
      final effectiveEnd = dayEnd < nowMs ? dayEnd : nowMs;

      final rows = db.select(
        "SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ? AND started_at <= ?;",
        [effectiveEnd, dayStart, dayEnd],
      );
      final dateStr =
          '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
      result.add({'d': dateStr, 't': rows.first['t'] as int, 'date': day});
    }
    return result;
  }

  /// Per-app totals between two local dates, inclusive.
  List<Map<String, dynamic>> perAppForRange(
    DateTime from,
    DateTime to, {
    int limit = 10,
  }) {
    final start = DateTime(from.year, from.month, from.day).millisecondsSinceEpoch;
    final end = DateTime(to.year, to.month, to.day, 23, 59, 59, 999).millisecondsSinceEpoch;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final effectiveEnd = end < nowMs ? end : nowMs;

    return db
        .select(
          "SELECT app, app_name, SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ? AND started_at <= ? GROUP BY app ORDER BY t DESC LIMIT ?;",
          [effectiveEnd, start, effectiveEnd, limit],
        )
        .cast<Map<String, dynamic>>();
  }

  /// Number of fully completed focus sessions between two local dates.
  int completedFocusSessionsInRange(DateTime from, DateTime to) {
    final start = DateTime(from.year, from.month, from.day).millisecondsSinceEpoch;
    final end = DateTime(to.year, to.month, to.day, 23, 59, 59, 999).millisecondsSinceEpoch;
    final rows = db.select(
      'SELECT COUNT(*) AS t FROM focus_sessions WHERE completed = 1 AND started_at >= ? AND started_at <= ?;',
      [start, end],
    );
    return rows.first['t'] as int;
  }

  /// Detailed range summary mirroring C `usage detailedReport` for in-process
  /// / test fallback when no `digiwelld` broker socket is attached.
  Map<String, dynamic> detailedReport(DateTime from, DateTime to) {
    final fromDay = DateTime(from.year, from.month, from.day);
    final toDay = DateTime(to.year, to.month, to.day);
    final start = fromDay.millisecondsSinceEpoch;
    final endRaw = DateTime(to.year, to.month, to.day, 23, 59, 59, 999)
        .millisecondsSinceEpoch;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final effectiveEnd = endRaw < nowMs ? endRaw : nowMs;

    final spanDays = (toDay.difference(fromDay).inDays + 1).clamp(1, 3660);
    final prevStart = fromDay.subtract(Duration(days: spanDays)).millisecondsSinceEpoch;
    final prevEnd = start - 1;

    int sumActive(int a, int b) {
      if (b < a) return 0;
      final r = db.select(
        "SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ? AND started_at <= ?;",
        [b, a, b],
      );
      return (r.first['t'] as int?) ?? 0;
    }

    final totalMs = sumActive(start, effectiveEnd);
    final previousTotalMs = sumActive(prevStart, prevEnd);

    final idleRows = effectiveEnd < start
        ? const <Map<String, Object?>>[]
        : db.select(
            'SELECT COALESCE(SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END), 0) AS t FROM sessions WHERE idle=1 AND started_at >= ? AND started_at <= ?;',
            [effectiveEnd, start, effectiveEnd],
          );
    final idleMs = idleRows.isEmpty ? 0 : ((idleRows.first['t'] as int?) ?? 0);

    final focusRows = db.select(
      'SELECT COUNT(*) AS cnt, COALESCE(SUM(duration_minutes), 0) AS mins FROM focus_sessions WHERE completed = 1 AND started_at >= ? AND started_at <= ?;',
      [start, endRaw],
    );
    final focusSessions = (focusRows.first['cnt'] as int?) ?? 0;
    final focusMinutes = (focusRows.first['mins'] as int?) ?? 0;

    final switchRows = effectiveEnd < start
        ? const <Map<String, Object?>>[]
        : db.select(
            "SELECT COUNT(*) AS cnt FROM events WHERE kind = 'session.open' AND at >= ? AND at <= ?;",
            [start, effectiveEnd],
          );
    final appSwitches =
        switchRows.isEmpty ? 0 : ((switchRows.first['cnt'] as int?) ?? 0);

    final unlockRows = effectiveEnd < start
        ? const <Map<String, Object?>>[]
        : db.select(
            "SELECT COUNT(*) AS cnt FROM events WHERE kind IN ('unlock', 'resume') AND at >= ? AND at <= ?;",
            [start, effectiveEnd],
          );
    final unlockCount =
        unlockRows.isEmpty ? 0 : ((unlockRows.first['cnt'] as int?) ?? 0);

    final desktopMap = _loadDesktopCategoryMap();
    final apps = <Map<String, dynamic>>[];
    final catMap = <String, _CatAccum>{};

    int morningMs = 0;
    int afternoonMs = 0;
    int eveningMs = 0;
    int nightMs = 0;
    if (effectiveEnd >= start) {
      final sessRows = db.select(
        "SELECT app, started_at, ended_at, duration_ms FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ? AND started_at <= ?;",
        [start, effectiveEnd],
      );
      for (final row in sessRows) {
        final appId = (row['app'] as String?) ?? '';
        final sAt = (row['started_at'] as int?) ?? 0;
        final eAt = row['ended_at'] as int?;
        final dur = eAt == null
            ? (effectiveEnd - sAt).clamp(0, 1 << 50)
            : ((row['duration_ms'] as int?) ?? 0);
        if (dur <= 0) continue;
        final mid = DateTime.fromMillisecondsSinceEpoch(sAt + dur ~/ 2);
        final h = mid.hour;
        final cat = _classifyAppCategory(appId, desktopMap);
        final acc = catMap.putIfAbsent(cat, () => _CatAccum(cat));
        if (h >= 6 && h < 12) {
          morningMs += dur;
          acc.morningMs += dur;
        } else if (h >= 12 && h < 18) {
          afternoonMs += dur;
          acc.afternoonMs += dur;
        } else if (h >= 18 && h < 23) {
          eveningMs += dur;
          acc.eveningMs += dur;
        } else {
          nightMs += dur;
          acc.nightMs += dur;
        }
      }
    }

    final appRows = effectiveEnd < start
        ? const <Map<String, Object?>>[]
        : db.select(
            "SELECT app, COALESCE(MAX(NULLIF(app_name, '')), app) AS app_name, SUM(CASE WHEN ended_at IS NULL THEN MAX(0, ? - started_at) ELSE duration_ms END) AS t FROM sessions WHERE idle=0 AND $_excludedAppsFilter AND started_at >= ? AND started_at <= ? GROUP BY app ORDER BY t DESC;",
            [effectiveEnd, start, effectiveEnd],
          );

    for (final row in appRows) {
      final appId = (row['app'] as String?) ?? '';
      final appName = (row['app_name'] as String?) ?? appId;
      final t = (row['t'] as int?) ?? 0;
      if (t <= 0) continue;
      final cat = _classifyAppCategory(appId, desktopMap);

      if (apps.length < 20) {
        apps.add({
          'app': appId,
          'app_name': appName,
          't': t,
          'category': cat,
        });
      }

      final acc = catMap.putIfAbsent(cat, () => _CatAccum(cat));
      acc.totalMs += t;
      acc.appCount++;
      if (acc.topApps.length < 3) {
        acc.topApps.add({'app': appId, 'app_name': appName, 't': t});
      }
    }

    final categories = catMap.values.toList()
      ..sort((a, b) => b.totalMs.compareTo(a.totalMs));

    return {
      'totalMs': totalMs,
      'previousTotalMs': previousTotalMs,
      'idleMs': idleMs,
      'focusSessions': focusSessions,
      'focusMinutes': focusMinutes,
      'appSwitches': appSwitches,
      'unlockCount': unlockCount,
      'timeOfDay': {
        'morningMs': morningMs,
        'afternoonMs': afternoonMs,
        'eveningMs': eveningMs,
        'nightMs': nightMs,
      },
      'apps': apps,
      'categories': categories
          .map((c) => {
                'category': c.category,
                't': c.totalMs,
                'appCount': c.appCount,
                'timeOfDay': {
                  'morningMs': c.morningMs,
                  'afternoonMs': c.afternoonMs,
                  'eveningMs': c.eveningMs,
                  'nightMs': c.nightMs,
                },
                'topApps': c.topApps,
              })
          .toList(),
    };
  }

  static Map<String, String>? _desktopCatCache;
  static DateTime? _desktopCatLoadedAt;

  static Map<String, String> _loadDesktopCategoryMap() {
    final now = DateTime.now();
    if (_desktopCatCache != null &&
        _desktopCatLoadedAt != null &&
        now.difference(_desktopCatLoadedAt!).inMinutes < 5) {
      return _desktopCatCache!;
    }
    final map = <String, String>{};
    final home = Platform.environment['HOME'];
    final dirs = <String>[
      if (home != null && home.isNotEmpty) '$home/.local/share/applications',
      if (home != null && home.isNotEmpty)
        '$home/.local/share/flatpak/exports/share/applications',
      '/usr/share/applications',
      '/var/lib/flatpak/exports/share/applications',
    ];
    for (final dirPath in dirs) {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) continue;
      List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: true);
      } catch (_) {
        continue;
      }
      for (final ent in entries) {
        if (!ent.path.endsWith('.desktop')) continue;
        try {
          final lines = File(ent.path).readAsLinesSync();
          var inMain = false;
          var cats = '';
          var wmClass = '';
          var skip = false;
          for (final raw in lines) {
            final s = raw.trim();
            if (s.isEmpty || s.startsWith('#')) continue;
            if (s.startsWith('[')) {
              inMain = s == '[Desktop Entry]';
              continue;
            }
            if (!inMain) continue;
            if (s.startsWith('Categories=')) {
              cats = s.substring(11);
            } else if (s.startsWith('StartupWMClass=')) {
              wmClass = s.substring(15).toLowerCase();
            } else if (s == 'NoDisplay=true' || s == 'Hidden=true') {
              skip = true;
            }
          }
          if (skip || cats.isEmpty) continue;
          final resolved = _categoryFromXdg(cats);
          if (resolved == null) continue;
          final fileName = ent.uri.pathSegments.last.toLowerCase();
          final base = fileName.endsWith('.desktop')
              ? fileName.substring(0, fileName.length - 8)
              : fileName;
          map.putIfAbsent(base, () => resolved);
          if (wmClass.isNotEmpty) {
            map.putIfAbsent(wmClass, () => resolved);
          }
        } catch (_) {}
      }
    }
    _desktopCatCache = map;
    _desktopCatLoadedAt = now;
    return map;
  }

  static String? _categoryFromXdg(String raw) {
    final tokens = raw.toLowerCase().split(';').map((t) => t.trim());
    var hasGame = false,
        hasBrowser = false,
        hasComm = false,
        hasMedia = false,
        hasReading = false,
        hasProd = false,
        hasUtil = false;
    for (final t in tokens) {
      if (t.isEmpty) continue;
      if (const {
        'game',
        'arcade',
        'strategygame',
        'roleplaying',
        'shooter',
        'sportsgame',
        'simulation',
        'adventuregame',
      }.contains(t)) {
        hasGame = true;
      } else if (t == 'webbrowser') {
        hasBrowser = true;
      } else if (const {
        'instantmessaging',
        'chat',
        'email',
        'telephony',
        'videoconference',
        'ircclient',
      }.contains(t)) {
        hasComm = true;
      } else if (const {
        'audiovideo',
        'audio',
        'video',
        'music',
        'player',
        'tv',
        'recorder',
      }.contains(t)) {
        hasMedia = true;
      } else if (const {
        'viewer',
        'book',
        'news',
        'dictionary',
        'literature',
        'feed',
      }.contains(t)) {
        hasReading = true;
      } else if (const {
        'development',
        'ide',
        'office',
        'terminalemulator',
        'projectmanagement',
        'calendar',
        'education',
        'science',
        'publishing',
        'spreadsheet',
        'wordprocessor',
        'presentation',
        'texteditor',
        'graphics',
        '2dgraphics',
        '3dgraphics',
        'vectorgraphics',
        'rastergraphics',
        'photography',
        'engineering',
      }.contains(t)) {
        hasProd = true;
      } else if (const {
        'system',
        'utility',
        'settings',
        'filemanager',
        'monitor',
        'packagemanager',
        'emulator',
        'security',
        'accessibility',
        'network',
      }.contains(t)) {
        hasUtil = true;
      }
    }
    if (hasGame) return 'Games';
    if (hasBrowser) return 'Browsers & Web';
    if (hasComm) return 'Communication & Social';
    if (hasMedia) return 'Media & Entertainment';
    if (hasReading) return 'Reading & Reference';
    if (hasProd) return 'Productivity & Work';
    if (hasUtil) return 'Utilities & System';
    return null;
  }

  static String _classifyAppCategory(
    String rawApp,
    Map<String, String> desktopMap,
  ) {
    final key = rawApp.trim().toLowerCase();
    if (key.isEmpty) return 'Other';
    if (key.startsWith('steam_app_')) return 'Games';
    if (key.startsWith('chrome-')) return 'Browsers & Web';
    final fromDesktop = desktopMap[key];
    if (fromDesktop != null) return fromDesktop;

    if (key == 'steam' ||
        key == 'com.valvesoftware.steam' ||
        key == 'lutris' ||
        key == 'heroic' ||
        key == 'retroarch' ||
        key.contains('minecraft')) {
      return 'Games';
    }
    if (key == 'librewolf' ||
        key == 'firefox' ||
        key == 'org.mozilla.firefox' ||
        key.contains('chromium') ||
        key.contains('google-chrome') ||
        key.contains('brave') ||
        key.contains('vivaldi') ||
        key == 'zen' ||
        key == 'epiphany') {
      return 'Browsers & Web';
    }
    if (key.contains('discord') ||
        key.contains('slack') ||
        key.contains('telegram') ||
        key.contains('signal') ||
        key.contains('delta') ||
        key == 'pidgin' ||
        key == 'thunderbird' ||
        key.contains('zoom') ||
        key.contains('teams')) {
      return 'Communication & Social';
    }
    if (key.contains('spotify') ||
        key == 'vlc' ||
        key == 'mpv' ||
        key == 'obs' ||
        key == 'kodi' ||
        key == 'rhythmbox' ||
        key.contains('youtube')) {
      return 'Media & Entertainment';
    }
    if (key.contains('okular') ||
        key == 'evince' ||
        key == 'calibre' ||
        key == 'foliate' ||
        key == 'zotero') {
      return 'Reading & Reference';
    }
    if (key == 'code' ||
        key.startsWith('code-') ||
        key.contains('visualstudio') ||
        key == 'cursor' ||
        key == 'zed' ||
        key.contains('opencode') ||
        key == 'chatgpt' ||
        key == 'claude' ||
        key.contains('ptyxis') ||
        key == 'kitty' ||
        key == 'alacritty' ||
        key == 'wezterm' ||
        key == 'konsole' ||
        key == 'gnome-terminal' ||
        key.contains('jetbrains') ||
        key.contains('libreoffice') ||
        key == 'obsidian' ||
        key == 'notion') {
      return 'Productivity & Work';
    }
    if (key.contains('nautilus') ||
        key == 'dolphin' ||
        key == 'thunar' ||
        key == 'virt-manager' ||
        key.contains('calculator') ||
        key == 'org.gnome.software' ||
        key == 'org.gnome.extensions' ||
        key.startsWith('xdg-desktop-portal') ||
        key.contains('gnome-control-center')) {
      return 'Utilities & System';
    }
    return 'Other';
  }

  int getDailyGoalMs() {
    final rows = db
        .select('SELECT value FROM settings WHERE key = ?;', ['daily_goal_ms']);
    if (rows.isEmpty || rows.first['value'] == null) {
      return 0;
    }
    return int.tryParse(rows.first['value'].toString()) ?? 0;
  }

  void setDailyGoalMs(int goalMs) {
    if (goalMs <= 0) {
      db.execute('DELETE FROM settings WHERE key = ?;', ['daily_goal_ms']);
    } else {
      db.execute(
        'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
        ['daily_goal_ms', goalMs.toString()],
      );
    }
  }

  final Map<String, String> _settingsCache = {};
  int _lastSettingsFetchMs = 0;
  static const int _settingsCacheTtlMs =
      10000; // 10-second TTL to pick up GUI changes

  void _refreshSettingsCache() {
    _settingsCache.clear();
    try {
      final rows = db.select('SELECT key, value FROM settings');
      for (final r in rows) {
        final k = r['key'] as String?;
        final v = r['value'];
        if (k != null && v != null) {
          _settingsCache[k] = v.toString();
        }
      }
    } catch (_) {}
    _lastSettingsFetchMs = DateTime.now().millisecondsSinceEpoch;
  }

  String getSetting(String key, {String defaultValue = ''}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastSettingsFetchMs > _settingsCacheTtlMs) {
      _refreshSettingsCache();
    }
    return _settingsCache[key] ?? defaultValue;
  }

  void setSetting(String key, String value) {
    _settingsCache[key] = value;
    db.execute(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [key, value],
    );
  }

  bool isNotificationsGloballyEnabled() {
    return getSetting('notifications_enabled', defaultValue: '1') == '1';
  }

  void setNotificationsGloballyEnabled(bool enabled) {
    setSetting('notifications_enabled', enabled ? '1' : '0');
  }

  bool isSoundGloballyEnabled() {
    return getSetting('sound_enabled', defaultValue: '1') == '1';
  }

  void setSoundGloballyEnabled(bool enabled) {
    setSetting('sound_enabled', enabled ? '1' : '0');
  }

  String getSoundTheme() {
    return getSetting('sound_theme', defaultValue: 'chime');
  }

  void setSoundTheme(String theme) {
    setSetting('sound_theme', theme);
  }

  String getCustomSoundPath() {
    return getSetting('custom_sound_path', defaultValue: '');
  }

  void setCustomSoundPath(String path) {
    setSetting('custom_sound_path', path);
  }

  bool isEventNotificationEnabled(String eventKey) {
    return getSetting('notify_$eventKey', defaultValue: '1') == '1';
  }

  void setEventNotificationEnabled(String eventKey, bool enabled) {
    setSetting('notify_$eventKey', enabled ? '1' : '0');
  }

  bool isEventSoundEnabled(String eventKey) {
    return getSetting('sound_$eventKey', defaultValue: '1') == '1';
  }

  void setEventSoundEnabled(String eventKey, bool enabled) {
    setSetting('sound_$eventKey', enabled ? '1' : '0');
  }

  bool isPomodoroLoopEnabled() {
    return getSetting('pomodoro_loop_enabled', defaultValue: '0') == '1';
  }

  void setPomodoroLoopEnabled(bool enabled) {
    setSetting('pomodoro_loop_enabled', enabled ? '1' : '0');
  }

  /// Strict focus blocking: when ON, distracting apps are closed + killed
  /// immediately (legacy behavior). When OFF (default), the window is only
  /// minimized and a warning screen offers a 1-minute save grace or manual
  /// close — so unsaved work is never destroyed without consent.
  bool isFocusStrictAutoclose() {
    return getSetting('focus_strict_autoclose', defaultValue: '0') == '1';
  }

  void setFocusStrictAutoclose(bool enabled) {
    setSetting('focus_strict_autoclose', enabled ? '1' : '0');
  }

  /// Focus screen app-picker layout: 'grid' (GNOME app-grid style, icon over
  /// name) or 'list' (checkbox rows with usage time, the default).
  bool isFocusAppGridLayout() {
    return getSetting('focus_app_list_layout', defaultValue: 'list') == 'grid';
  }

  void setFocusAppGridLayout(bool grid) {
    setSetting('focus_app_list_layout', grid ? 'grid' : 'list');
  }

  /// 1-minute save grace: timestamp (ms) until which [app] is exempt from
  /// focus blocking, set from the focus warning screen.
  int getFocusGraceUntilMs(String app) {
    return int.tryParse(getSetting('focus_grace_$app', defaultValue: '0')) ?? 0;
  }

  void setFocusGraceMinutes(String app, int minutes) {
    setSetting('focus_grace_$app',
        '${DateTime.now().millisecondsSinceEpoch + minutes * 60000}');
  }

  bool isFocusGraceActive(String app) {
    return DateTime.now().millisecondsSinceEpoch < getFocusGraceUntilMs(app);
  }

  int getPomodoroCyclesCount() {
    final val = getSetting('pomodoro_cycles_count', defaultValue: '4');
    return int.tryParse(val) ?? 4;
  }

  void setPomodoroCyclesCount(int count) {
    setSetting('pomodoro_cycles_count', count.clamp(1, 20).toString());
  }

  int getPomodoroBreakMinutes() {
    final val = getSetting('pomodoro_break_minutes', defaultValue: '5');
    return int.tryParse(val) ?? 5;
  }

  void setPomodoroBreakMinutes(int minutes) {
    setSetting('pomodoro_break_minutes', minutes.clamp(1, 60).toString());
  }

  bool hasNotifiedDailyMilestone(String milestoneKey, String dateKey) {
    return getSetting('last_notified_$milestoneKey') == dateKey;
  }

  void markDailyMilestoneNotified(String milestoneKey, String dateKey) {
    setSetting('last_notified_$milestoneKey', dateKey);
  }

  int getOvertimeMilestoneIndex(String dateKey) {
    final savedDate = getSetting('overtime_milestone_date');
    if (savedDate != dateKey) return 0;
    return int.tryParse(
            getSetting('overtime_milestone_index', defaultValue: '0')) ??
        0;
  }

  void setOvertimeMilestoneIndex(String dateKey, int index) {
    setSetting('overtime_milestone_date', dateKey);
    setSetting('overtime_milestone_index', index.toString());
  }

  // ── Data management (Settings > Data tab) ──────────────────────────────
  // Usage-data deletes only. App limits, distracting-app list and all other
  // settings are intentionally preserved.

  int databaseFileSize() {
    try {
      return File(path).statSync().size;
    } catch (_) {
      return 0;
    }
  }

  int sessionCount() {
    try {
      final rows = db.select('SELECT COUNT(*) AS c FROM sessions;');
      return (rows.first['c'] as int?) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Returns [oldestStartedAtMs, newestStartedAtMs], or null when empty.
  List<int>? sessionDateRange() {
    try {
      final rows = db.select(
        'SELECT MIN(started_at) AS lo, MAX(started_at) AS hi FROM sessions;',
      );
      if (rows.isEmpty) return null;
      final lo = rows.first['lo'] as int?;
      final hi = rows.first['hi'] as int?;
      if (lo == null || hi == null) return null;
      return [lo, hi];
    } catch (_) {
      return null;
    }
  }

  static int dayStartMs(DateTime day) =>
      DateTime(day.year, day.month, day.day).millisecondsSinceEpoch;

  static int nextDayStartMs(DateTime day) =>
      DateTime(day.year, day.month, day.day + 1).millisecondsSinceEpoch;

  int _deleteSessionsBetween(int startMs, int endMs) {
    db.execute(
      'DELETE FROM sessions WHERE started_at >= ? AND started_at < ?;',
      [startMs, endMs],
    );
    final sessions = db.getUpdatedRows();
    db.execute(
      'DELETE FROM focus_sessions WHERE started_at >= ? AND started_at < ?;',
      [startMs, endMs],
    );
    final focus = db.getUpdatedRows();
    db.execute(
        'DELETE FROM events WHERE at >= ? AND at < ?;', [startMs, endMs]);
    final events = db.updatedRows;
    return sessions + focus + events;
  }

  /// Delete usage history from [from] (inclusive) to [to] (inclusive day).
  int deleteSessionsInRange(DateTime from, DateTime to) {
    final start = dayStartMs(from);
    final end = nextDayStartMs(to);
    if (end <= start) return 0;
    final n = _deleteSessionsBetween(start, end);
    _vacuum();
    return n;
  }

  /// Delete usage history on exactly the given calendar days (local time).
  int deleteSessionsOnDates(Iterable<DateTime> days) {
    var total = 0;
    for (final d in days) {
      total += _deleteSessionsBetween(dayStartMs(d), nextDayStartMs(d));
    }
    _vacuum();
    return total;
  }

  /// Delete ALL usage history (sessions + focus history + active focus state).
  /// Limits, block-list and settings are kept.
  int clearAllUsageData() {
    db.execute('DELETE FROM sessions;');
    var n = db.getUpdatedRows();
    db.execute('DELETE FROM focus_sessions;');
    n += db.getUpdatedRows();
    db.execute('DELETE FROM events;');
    n += db.updatedRows;
    try {
      db.execute('DELETE FROM active_focus_state;');
    } catch (_) {}
    // Stale goal/overtime markers would otherwise suppress future notifications.
    for (final k in [
      'last_notified_goal_50',
      'last_notified_goal_100',
      'overtime_milestone_date',
      'overtime_milestone_index',
    ]) {
      try {
        db.execute('DELETE FROM settings WHERE key = ?;', [k]);
      } catch (_) {}
    }
    _vacuum();
    return n;
  }

  void _vacuum() {
    try {
      db.execute('VACUUM;');
    } catch (_) {}
  }

  /// Crash recovery: close sessions left open by a SIGKILL/crash/power loss.
  /// A new daemon instance never adopts them (its [_currentId] starts null),
  /// so without this they would inflate every total forever via the live
  /// `now - started_at` formula. The orphan's real end is unknowable, so its
  /// duration is capped at [maxDurationMs] (one honest polling interval).
  /// Returns the number of rows repaired.
  ///
  /// [preserveId] is the session the session-memory journal just resumed. It
  /// is still genuinely open, so it must not be treated as an orphan.
  int closeOrphanedSessions({int maxDurationMs = 10000, int? preserveId}) {
    final sink = writeSink;
    if (sink != null) {
      return sink.closeOrphanedSessions(
          maxDurationMs: maxDurationMs, preserveId: preserveId);
    }
    try {
      final rows = db.select(
        'SELECT id, started_at FROM sessions WHERE ended_at IS NULL;',
      );
      var repaired = 0;
      for (final r in rows) {
        final id = r['id'] as int;
        if (preserveId != null && id == preserveId) continue;
        final started = r['started_at'] as int;
        final ended = started + maxDurationMs;
        db.execute(
          'UPDATE sessions SET ended_at = ?, duration_ms = ? WHERE id = ?;',
          [ended, maxDurationMs, id],
        );
        repaired++;
      }
      return repaired;
    } catch (_) {
      return 0;
    }
  }
}

class _CatAccum {
  _CatAccum(this.category);
  final String category;
  int totalMs = 0;
  int appCount = 0;
  int morningMs = 0;
  int afternoonMs = 0;
  int eveningMs = 0;
  int nightMs = 0;
  final List<Map<String, dynamic>> topApps = [];
}
