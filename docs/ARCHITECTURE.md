# ScreenGuard Architecture

> The full system architecture, with the `digiwelld` daemon and its C workers
> documented in detail. The README keeps a shorter overview and links here.
>
> Protocol generation: **`D-version` `D1`** (`SCREENGUARD_D_VERSION = 1`).

---

## 1. System overview

ScreenGuard is a Flutter GUI plus a native background stack. The GUI never
opens SQLite directly for writes; every read and write crosses an explicit
domain over a local socket.

```mermaid
graph TD
    subgraph GUI["Flutter GUI — screenguard"]
        A[ScreenGuardApi] --> D[dispatch · 5 domains]
        D --> T[BrokerTransport · AF_UNIX]
        T -.unreachable / D-version mismatch.-> F[read-only fallback<br/>allowStorage: false]
    end

    T -->|"control.sock"| DD["digiwelld · C supervisor & front door"]
    DD --> S["digiwelld-store · C<br/>single SQLite writer"]
    DD --> P["digiwelld-policy · C<br/>limits, focus, settings"]
    DD --> U["digiwelld-usage · C<br/>read-only analytics"]
    DD --> SE["digiwelld-session · C<br/>crash-safe journal"]
    DD --> DA["screenguard-daemon · Dart<br/>observe, enforce, schedule"]

    S --> DB[("usage.db · SQLite WAL")]
    DA --> N["screenguard-notify · C"]
    DA --> K["screenguard-killer · C"]
    DA --> X11["xprop / xdotool (X11)"]
    DA <-.private sockets.-> S
    DA <-.private sockets.-> P
    DA <-.private sockets.-> U
    DA <-.private sockets.-> SE
    DA <-->|"D-Bus"| EXT["GNOME Shell extension · GJS"]
```

**Display-server backends**

| Backend | How the active window is read | How windows are minimized |
|---|---|---|
| GNOME Wayland | native Shell extension over D-Bus (`org.gnome.Shell.Extensions.ScreenGuard`) | extension (`minimize` on the foreign toplevel) |
| Any X11 desktop | EWMH `_NET_ACTIVE_WINDOW` via `xprop` | `xdotool` |
| Cinnamon (X11 & Wayland) | `cinnamon_focus` helper — muffin's debug D-Bus interface (`org.cinnamon.Muffin.Debug.ListWindows`), authoritative in both sessions; X11 falls back to `xprop` when the helper is absent | `xdotool` on X11; **unavailable on Wayland** (verbs report failure, tracking continues) |

---

## 2. Process and socket map

Everything runs as the logged-in user. There is no root helper, no setuid
binary, and no system daemon.

| Binary | Language | Socket (`$XDG_RUNTIME_DIR/screenguard/`) | Responsibility |
|---|---|---|---|
| `digiwelld` | C99 | `control.sock` (`0600`) | singleton, peer auth, domain routing, storage write-lock, child supervision, `system.*` |
| `digiwelld-store` | C99 | `store.sock` | the **only** SQLite writer; schema init; `installed_at_ms` anchor |
| `digiwelld-policy` | C99 | `policy.sock` | app limits, focus profiles, settings; **sole owner of the Pomodoro state machine** |
| `digiwelld-usage` | C99 | `usage.sock` | read-only analytics (`PRAGMA query_only=ON`); `.desktop` category scanner |
| `digiwelld-session` | C99 | `session.sock` | crash-safe session journal + recovery gap policy |
| `screenguard-daemon` | Dart | `daemon.sock` | active-window observer, limit/focus enforcement, notification scheduling, check-ins |
| `screenguard-notify` | C99 | — | D-Bus notifications with click actions (`ActionInvoked`) |
| `screenguard-killer` | C99 | — | window minimize / kill helper |
| `cinnamon_focus` | C99 | — | Cinnamon-specific focus handling |
| `screenguard` (GUI) | Dart/Flutter | client of `control.sock` | the app |

Lock files live next to the sockets: `digiwelld.lock` (singleton) and
`storage.lock` (SQLite write-lock).

State lives in `$XDG_DATA_HOME/screenguard/` (default
`~/.local/share/screenguard/`):

```
usage.db                 SQLite, WAL journal
telemetry.json           one opt-out flag + the random install ID
session-state.json       last known session (digiwelld-session)
session-journal.jsonl    append-only session journal
crashes/crash_<epoch>.json
daemon_heartbeat         liveness marker
```

---

## 3. `digiwelld` — the front door

`src/digiwelld.c` does **boundary work only**; no domain logic lives here.

1. **Singleton** — `flock(LOCK_EX)` on `digiwelld.lock`, held for the process
   life. A second instance exits immediately.
2. **Authority** — every accepted connection is checked with `SO_PEERCRED`;
   only the same UID may talk to the socket. `control.sock` is mode `0600`
   inside a `0700` runtime directory (the directory mode is enforced at
   startup).
3. **Routing** — `domain.method` requests are forwarded to the owning
   worker's socket. The supervisor parses the envelope, never the payload.
4. **Write lock** — `storage.*` requests take an exclusive `flock` on
   `storage.lock` for the duration of the request, so two processes can never
   write `usage.db` at once.
5. **Supervision** — `fork`/`exec` of the four workers plus
   `screenguard-daemon`, with independent crash budgets.
6. **Always on** — `system.ping`, `system.status`, `system.compat` and
   `system restart` are answered even when every child is down.

### Supervision policy

| Event | Behaviour |
|---|---|
| child exits `0` | treated as a deliberate stop — **not** restarted |
| non-zero exit or fatal signal | crash; JSON report written to `crashes/crash_<epoch>.json` |
| restart backoff | `2s → 4s → 8s → 16s → 30s` |
| `MAX_CRASHES` (default 5) crashes inside `WINDOW_SEC` (default 300s) | that child is stopped permanently and one desktop notification is raised |
| crash after a full quiet window | the budget starts over |
| `system restart` | clears every budget and respawns everything (the GUI's escape hatch) |

Budgets are **per child**: a broken session worker cannot consume the
daemon's budget, and vice versa. Defaults are overridable from the
environment for tests and slow machines.

Worker sockets are handed to children through the environment
(`SCREENGUARD_SESSION_SOCKET`, `SCREENGUARD_POLICY_SOCKET`,
`SCREENGUARD_STORE_SOCKET`), so `screenguard-daemon` can talk to workers
directly over their private sockets without a round-trip through
`control.sock`.

---

## 4. Wire protocol

One request per connection, newline-terminated. The payload is opaque to the
supervisor.

```
request    <domain> <method> <payload>\n
response   ok <payload>\n
           err <reason>\n
```

Limits: `MAX_REQUEST = MAX_RESPONSE = 65536` (64 KiB).

Domains:

| Domain | Routed to | Notes |
|---|---|---|
| `system` | handled by `digiwelld` | `ping`, `status`, `compat`, `restart` |
| `usage` | `usage.sock` | fail-closed: a dead worker answers `err usage-unavailable`, never silently falls back |
| `policy` | `policy.sock` | fail-closed: `err policy-unavailable` (a fallback would double-insert focus sessions) |
| `storage` | `store.sock` under `storage.lock` | fail-closed: `err storage-unavailable`, `err storage-busy` |
| `tracking` | `daemon.sock` | the observer/enforcer backend |

Error reasons seen on the wire: `unknown-domain`, `usage-unavailable`,
`policy-unavailable`, `storage-unavailable`, `storage-busy`,
`daemon-unavailable`, `backend-write-failed`, `backend-timeout`.

### Try it from a terminal

```bash
printf 'system compat\n' \
  | socat -t2 - UNIX-CONNECT:"${XDG_RUNTIME_DIR:-/run/user/$UID}/screenguard/control.sock"
# ok {"d_version":1}
```

### Representative methods

**`usage`** (read model): `detailedReport`, `dailyTotals`, `totalForRange`,
`perAppForRange`, `getWeekData`, `last30DaysTotalMs`, `eventsForDay`,
`appHistory`, `getAppTodayMs`, `getCompletedFocusSessionsToday`,
`allTrackedApps`, `sessionDateRange`, `getInstallMs`, …

**`policy`**: `getAppLimit` / `setAppLimit` / `addTempExtension` /
`deleteAppLimit`, `getDistractingApps` / `toggleDistractingApp`,
`startFocusSession` / `pauseFocusSession` / `resumeFocusSession` /
`cancelFocusSession` / `getActiveFocusState`, `getDailyGoalMs` /
`setDailyGoalMs`, `getSetting` / `setSetting`,
`isNotificationsGloballyEnabled` / `setNotificationsGloballyEnabled`, …

**`storage`**: `init`, `openSession`, `closeSession`, `recordEvent`,
`closeOrphanedSessions`, `deleteSessionsInRange`, `deleteSessionsOnDates`,
`clearAllUsageData`, `databaseFileSize`, `sessionCount`, `dayStartMs`,
`nextDayStartMs`, `databaseFilePath`, `ping`.

**`system`**: `ping`, `status`, `compat`, `restart`.

---

## 5. The workers

### `digiwelld-store` — single writer

The one process allowed to write `usage.db`. It owns schema initialization
and persists the one-time `installed_at_ms` install anchor (backfilled from
the earliest session for existing users). Removing the two-writer race is
what eliminated the `database is locked` errors.

### `digiwelld-policy` — limits, focus, settings

Owns app limits, focus profiles, and the settings blob, with dynamic buffer
sizing up to `MAX_RESPONSE` (64 KiB) so large JSON settings never truncate
into `bad-json`. It is the **only** process allowed to advance the
Pomodoro/focus state machine — a GUI or daemon fallback would double-insert
focus sessions.

### `digiwelld-usage` — read model

Opens SQLite with `PRAGMA query_only=ON`, so a read path can never write by
accident. Includes a native C scanner for `.desktop` `Categories=` and
`StartupWMClass=` (with fallbacks for Steam/Proton `steam_app_*`, Chrome
PWAs, terminals, and browsers) so app rows get real categories. Provides
`detailedReport` (overall and per-category `timeOfDay`, deltas, switches,
unlocks), arbitrary-range `dailyTotals`, and `getInstallMs`.

### `digiwelld-session` — crash-safe journal

Keeps `session-state.json` plus an append-only `session-journal.jsonl`. On
recovery it applies an honest gap policy: a gap of **≤ 15 s** resumes the
session; a gap of **> 15 s** closes it rather than inventing screen time.

### `screenguard-daemon` — observe and enforce

The active-window observer and enforcer (still Dart; a behaviour-preserving
C port is the `v1.5` goal). It polls the active window through the
display-server backend, applies limits and focus profiles, schedules
notifications via `screenguard-notify`, and runs periodic check-ins (the
7-Day Wrap scheduler). Writes are delegated to `digiwelld-store`.

---

## 6. `D-version` (`D1`)

An explicit protocol/ABI generation, decoupled from app patch numbers and
build hashes.

```c
/* src/d_version.h */
#define SCREENGUARD_D_VERSION 1
```

```dart
// lib/services/d_version.dart
class DVersion {
  static const int value = 1;          // D1
  static String get label => 'D$current';
}
```

Contract:

* every binary supports `--d-version` on the CLI;
* every socket answers `system compat` with `ok {"d_version":1}`;
* `install.sh` refuses to install a bundle whose binaries disagree;
* `digiwelld` refuses to spawn a child with a mismatched D-version;
* `BrokerTransport` rejects `d-version-mismatch` and legacy
  `err unknown-method` brokers instead of guessing.

**Why this matters for third parties:** because the gate is a version number
and not a closed per-build hash, any client that speaks `D1` works with any
`D1` `digiwelld` — a GNOME Shell widget, a Waybar module, a TUI, or a CLI
can be written against the socket without rebuilding or forking the daemon.

---

## 7. GUI transport and fallback

```
ScreenGuardApi  →  dispatch (system | usage | policy | tracking | storage)
                →  Transport
                     ├─ BrokerTransport   AF_UNIX → control.sock
                     └─ InProcessTransport (tests, no socket)
                →  AutoTransport          primary, fallback read-only
```

`AutoTransport` tries the primary transport and, when `control.sock` is
unreachable or the daemon is incompatible, falls back to a **read-only**
path (`ScreenGuardDispatch(..., allowStorage: false)`). The GUI can still
show history; it simply cannot write. `FocusScreen` tolerates transient
`policy-unavailable` windows without crashing.

The domain façade is synchronous by design, matching the synchronous AF_UNIX
call.

---

## 8. GNOME Shell extension

`screenguard@screenguard.app` (GJS) exports
`org.gnome.Shell.Extensions.ScreenGuard` and is the Wayland active-window
source.

* Window-changing methods use GJS' async `<Method>Async` form so they receive
  the `Gio.DBusMethodInvocation` and can answer it properly.
* **Caller gate:** the sender's PID is resolved asynchronously via
  `org.freedesktop.DBus.GetConnectionUnixProcessID` (a synchronous call here
  would deadlock the shell's main loop). The caller is accepted only if the
  sender's **parent executable** is `screenguard`, `screenguard-daemon`,
  `digiwelld`, `digiwelld-session`, `digiwelld-usage`, `digiwelld-policy`, or
  `digiwelld-store`. An unknown caller is allowed **with a warning**
  (fail-open) so a third-party client is never bricked by a typo in the
  allow-list.
* The extension **never closes ScreenGuard's own windows**, so a lockout
  screen cannot be dismissed from the outside.

GNOME Shell caches extension modules by URI: `gnome-extensions disable/enable`
does **not** reload a changed `extension.js`. It activates on the next shell
restart.

---

## 9. Storage model

* `usage.db`, SQLite, WAL journal mode.
* Single writer (`digiwelld-store`), enforced by `storage.lock`.
* The GUI and the read worker never write.
* `installed_at_ms` is written once and backfilled for existing installs;
  the 7-Day Wrap is anchored to it.
* Deletion APIs (`deleteSessionsInRange`, `deleteSessionsOnDates`,
  `clearAllUsageData`) live on the store worker so the GUI can offer a
  Data tab without a write path of its own.

---

## 10. Privacy and telemetry

* Background tracking is **opt-in**. Distro packages ship systemd user units
  with preset `disable` (`linux/50-screenguard.preset`), so nothing runs
  until the user says so on the first-run screen.
* Screen-time data never leaves the machine.
* Anonymous diagnostics are a single opt-out flag in `telemetry.json`.
* The Sentry key and endpoint are **build-time** `--dart-define`s, never in
  source. `SG_TELEMETRY_DISABLED=1` (used by RPM/DEB/Arch/Nix builds) yields a
  build that cannot transmit anything; the toggle stays visible but inert.
* The daily active-install ping skips dev and CI builds.

---

## 11. systemd lifecycle

| Unit | Role |
|---|---|
| `digiwelld.service` | current user unit; supervised by the user session |
| `screenguard.service` | legacy unit, migrated away from |
| `screenguard-broker.service` | legacy broker, migrated away from |

`linux/50-screenguard.preset` disables both units, and
`systemd-update-helper install-user-units` (via `%systemd_user_post`) applies
the preset on package install. The GUI's first-run screen, **Settings →
Diagnostics**, and `tools/migrate.sh` are the supported ways to install,
start, stop, or remove the daemon; `install.sh` also cleans up orphaned
` (deleted)` binaries so an old process cannot linger or fight over
`daemon.lock`.

---

## 12. Build and test

* `tools/build-and-install.sh` — one command to build the Flutter bundle, the
  Dart daemon, `digiwelld`, the four C workers, and the helpers, then install
  locally.
* `tools/build-source-tarball.sh` — packaging tarball (telemetry off by
  default; `--with-telemetry` to opt in).
* `tools/build-rpm-in-container.sh` / `tools/build-rpm-in-opensuse-container.sh`
  — reproduce Copr (Fedora) and OBS (openSUSE) builds.
* `tool/parity_probe.dart` — checks the C workers against the Dart reference
  behaviour.
* Test suites: `compat_worker_test.dart`, `d_version_test.dart`,
  `policy_worker_test.dart`, `detailed_report_test.dart`,
  `wrap_and_focus_test.dart`, `ui_broker_smoke_test.dart`, plus the C worker
  tests.

---

## 13. Writing a third-party client

1. Talk to `$XDG_RUNTIME_DIR/screenguard/control.sock` (mode `0600`, same UID
   only — `SO_PEERCRED`).
2. Send `<domain> <method> <json>\n`, read one `ok …` / `err …` line.
3. Check `system compat` first and only speak `D1`.
4. Prefer read-only domains (`usage`) until you need writes; `storage` is
   fail-closed and takes the write lock.

Nothing about the wire format is private: it is one line of text and one line
of JSON. See [`README.md`](../README.md#architecture) for the short version.
