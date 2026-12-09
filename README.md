<div align="center">

<img src="assets/icons/256x256/screenguard.png" alt="ScreenGuard logo" width="96"/>

# ScreenGuard — Digital Wellbeing for Linux 🛡️

**Screen time, daily app limits and Focus Mode that live on *your* machine —
no Electron, no account, no cloud, no root.**

[![Version](https://img.shields.io/github/v/release/adityakrishnan005-a11y/ScreenGuard?display_name=tag&sort=semver&color=teal&label=latest%20release)](https://github.com/adityakrishnan005-a11y/ScreenGuard/releases/latest)
[![License](https://img.shields.io/github/license/adityakrishnan005-a11y/ScreenGuard?color=teal)](LICENSE)
[![Stars](https://img.shields.io/github/stars/adityakrishnan005-a11y/ScreenGuard?color=teal)](https://github.com/adityakrishnan005-a11y/ScreenGuard/stargazers)
![Platform](https://img.shields.io/badge/platform-Linux%20%C2%B7%20Wayland%20%C2%B7%20X11-teal)
![Local](https://img.shields.io/badge/data-100%25%20local%20%C2%B7%20opt--in%20daemon-teal)

<br/>

<a href="https://launchnest.io/p/screenguard-2" target="_blank">
  <img src="https://launchnest.io/badge/screenguard-2.svg?variant=featured" alt="ScreenGuard on LaunchNest" width="220" height="56" />
</a>

<br/>

**[Install](#installation)** · **[Screenshots](#screenshots)** · **[Architecture](#architecture)** · **[Build from source](#building-from-source-developers)**

</div>

---

## Why another wellbeing app?

You chose Linux because your computer should obey *you*. Your attention should
get the same deal.

macOS has Screen Time. Android has Digital Wellbeing. On the Linux desktop
you had… a terminal and some willpower. ScreenGuard is built *for* Linux
rather than ported to it: it speaks D-Bus and AF_UNIX, ships as native RPM /
DEB / pacman / Nix packages, and never asks for `sudo` just to remember what
you did today.

Three promises, kept in code rather than in a privacy policy:

* **Your data is a file you own.** One SQLite database in
  `~/.local/share/screenguard/`. No sync, no account, no export-to-our-server.
* **Nothing runs until you say so.** Distro packages ship the background
  service *disabled*. The first-run screen asks for tracking before a single
  byte of screen time is recorded — and the switch is yours to flip off later.
* **Distro builds carry no telemetry key.** The crash-reporting key is a
  build-time define, never in source. RPM/DEB/Arch/Nix builds are compiled
  with `SG_TELEMETRY_DISABLED=1` and physically cannot transmit anything.

---

## Features

### 📊 Today — the number you actually needed to see

A screen-time ring with your daily goal and colour thresholds, 30-day and
yesterday deltas, an interactive week/day breakdown, and per-app drill-down.
Pull down and the header lowers, the title enlarges, and the data refreshes
silently — no spinner, ever.

| Light | Dark |
|---|---|
| ![ScreenGuard Today — light theme](docs/assets/dashboard.png) | ![ScreenGuard Today — dark theme](docs/assets/dashboard_dark.png) |

*Today — screen-time ring, delta badges, this-week bars and app share, in both
themes. The dark capture shows the pull-down header expanded.*

---

### 🎯 Focus Modes & Profiles

*Me time*, *Work time*, and whatever you invent — each with its own icon,
duration, Pomodoro cycles and distraction blocklist. List or grid layout, a
horizontally scrollable app picker with `<` / `>` arrows, and a strict
auto-close option that closes (not just minimizes) a blocked app when it
pokes its head up.

| Light | Dark |
|---|---|
| ![Focus Mode — light theme](docs/assets/focus_mode.png) | ![Focus Mode — dark theme](docs/assets/focus_mode_dark.png) |

*Focus Mode — profile picker, Pomodoro ring, timer presets, and the searchable
app blocklist with list/grid toggle.*

---

### 📈 Reports — because "browser: 4h" tells you nothing

Category-wise breakdown from real `.desktop` `Categories=` metadata, period
over period deltas, focus duration, app switches, unlocks and wakes,
weekday/weekend averages, and a **time-of-day** rhythm chart. Tap a bar to
open **Day Detail** for that specific day; tap a row to open that app's
7-day history.

| Light | Dark |
|---|---|
| ![Reports — light theme](docs/assets/reports.png) | ![Reports — dark theme](docs/assets/reports_dark.png) |

*Reports — 7-day and 30-day trends, weighted category bars, daily screen time,
time-of-day rhythm and most used apps, in both themes. (Day Detail is below.)*

**Day Detail** — tap any day to open its full breakdown: total time, idle and
app switches, weighted category bars with per-category app lists, and the most
used apps with their 7-day history.

| Light | Dark |
|---|---|
| ![Day Detail — light theme](docs/assets/day_detail.png) | ![Day Detail — dark theme](docs/assets/day_detail_dark.png) |

*Day Detail — the full breakdown for a single day, in both themes.*

![Per-app detail](docs/assets/app_detail.png)

*Per-app page for LibreWolf.*

---

### 🎁 7-Day Wrap

Every seven days since you installed ScreenGuard, a digest: average daily
screen time (with the delta vs the previous Wrap), a bar graph, your
**Top Category** with its three apps, peak usage times across all screen
time and per category, and your three most used apps. When a cycle closes
the daemon raises a notification whose **Open Wrap** action launches the
app directly on that Wrap — weekly rhythm, no menu digging.

| Light | Dark |
|---|---|
| ![7-Day Wrap — light theme](docs/assets/7day_wrap.png) | ![7-Day Wrap — dark theme](docs/assets/7day_wrap_dark.png) |

*7-Day Wrap — average daily screen time, the weekly bar graph, Top Category
with its three apps, and peak usage times.*

| Light | Dark |
|---|---|
| ![7-Day Wrap detail — light theme](docs/assets/7day_wrap_detail.png) | ![7-Day Wrap detail — dark theme](docs/assets/7day_wrap_detail_dark.png) |

*Scrolled further: peak usage hours across all screen time and per category,
then the three most used apps with their 7-day trends.*

---

### ⏰ Daily limits & the lockout screen

Preset quotas (30m / 1h / 2h / 4h) or custom minutes, a 90 % warning
notification, and a 100 % lockout screen with **+1 Min**, **+15 Min**,
**Edit Limit** and **Close App**. It minimizes the offending window and puts
the choice back in your hands — the extension will not let an external
process dismiss it, and there is no dashboard escape while the limit applies:
either you grant yourself more time, or you close the app.

![Daily App Limit Dialog](docs/assets/app_limit_dialog.png)

*Daily limit dialog — presets or custom minutes.*

---

### 🖥️ Adaptive, native UI

Material 3, responsive: a side `NavigationRail` on wide screens and a bottom
navigation bar on compact ones, with shared max-width content framing. Dark
mode, keyboard-friendly, and it plays nicely with Blur My Shell instead of
fighting it.

The layout is driven by width classes (compact / medium / expanded), not by a
desktop check — so the same UI is already shaped for phones, tablets and TV
screens, and is ready to be ported to mobile.

![Adaptive navigation — compact bottom bar vs expanded side rail](docs/assets/adaptive_nav.png)

*One Today screen, two window widths. Below 700 px the four destinations move
to a bottom bar; from 1100 px up they become a labelled side rail with the app
brand. In between, the rail collapses to icons. Same Flutter code, width-driven
layout — ready to be ported to mobile.*

---

### 🔧 Daemon controls, without a terminal

Modeled on **auto-cpufreq**: **Install daemon**, **Start / Stop / Restart**,
**Stop old daemon**, and a service-only **Remove daemon** — all from
**Settings → Diagnostics**. When the service is missing you get an error
banner with a one-click **Install daemon** button; when an orphaned old
daemon is still in memory the GUI detects it (`INCOMPATIBLE`) and offers
**Stop old daemon**. Removing the daemon keeps the UI, the binaries and your
history.

![Settings — Diagnostics](docs/assets/settings_diagnostics.png)

*Settings — Diagnostics: daemon state, autostart and anonymous diagnostics.*

---

### 🔒 Privacy, stated plainly

* **Background tracking is opt-in.** The package preset is `disable`; the
  first-run screen asks before anything is recorded.
* **Local-only storage.** `usage.db` in WAL mode, on your disk — written by
  exactly one process (`digiwelld-store`), readable over same-user-only
  sockets (`0600` in a `0700` runtime dir, `SO_PEERCRED` checked per
  connection).
* **The UI cannot rewrite history.** The GUI has no write path of its own;
  deletions happen only as explicit actions you trigger in
  **Settings → Data**, routed to the store worker.
* **Anonymous diagnostics are opt-out.** A random install ID, version,
  distro/desktop and display server — no screen-time data, app names, window
  titles, URLs, usernames or IP address. Off in **Settings → Diagnostics**.
* **No key in your package.** Distro builds are compiled without a Sentry
  endpoint; the toggle is visible but inert.

---

## Screenshots

Every screen below is shown inline where it's described in
[Features](#features) — Today, Focus Modes, Reports, Day Detail, the
7-Day Wrap, limits and Diagnostics, in light and dark themes.

---

## Architecture

ScreenGuard is a Flutter GUI plus a native background stack. The GUI never
opens SQLite directly for writes; every read and write crosses one of five
explicit domains over a local socket.

```mermaid
graph TD
    subgraph GUI["Flutter GUI — screenguard"]
        A[ScreenGuardApi] --> D[dispatch · system / usage / policy / tracking / storage]
        D --> T[BrokerTransport · AF_UNIX]
        T -.unreachable or D-version mismatch.-> F[read-only fallback]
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
    DA <-->|"D-Bus"| EXT["GNOME Shell extension · GJS"]
```

| Piece | Job |
|---|---|
| `digiwelld` (C) | front door: `SO_PEERCRED` auth, domain routing, storage write-lock, child supervision, `system.*` |
| `digiwelld-store` (C) | the single SQLite writer — no more `database is locked` |
| `digiwelld-policy` (C) | app limits, focus profiles, settings; sole owner of the Pomodoro state machine |
| `digiwelld-usage` (C) | read-only analytics + `.desktop` category scanner |
| `digiwelld-session` (C) | crash-safe session journal, honest recovery gaps |
| `screenguard-daemon` (Dart) | active-window observer and enforcer |
| `screenguard-notify` / `screenguard-killer` (C) | notifications with click actions, window helpers |
| GNOME Shell extension (GJS) | Wayland active-window source over D-Bus, with a caller gate |
| GUI (Flutter) | `ScreenGuardApi` → domains → AF_UNIX, with a read-only fallback |

**The wire protocol is one line of text and one line of JSON:**

```
request    <domain> <method> <payload>\n
response   ok <payload>\n
           err <reason>\n
```

```bash
printf 'system compat\n' \
  | socat -t2 - UNIX-CONNECT:"${XDG_RUNTIME_DIR:-/run/user/$UID}/screenguard/control.sock"
# ok {"d_version":1}
```

### D-version (D1): one daemon, any UI

> **The highlight of the 1.2 architecture:** the daemon and the UI are
> versioned *separately*. `D1` is a protocol generation — not an app
> release number, not a build hash.

**Why it exists — no stale-daemon surprises.** Every binary answers
`--d-version` and `system.compat`. `install.sh` refuses a bundle whose
binaries disagree, `digiwelld` refuses to spawn a child with a mismatched
D-version, and the GUI transport rejects a mismatched (or legacy) broker
instead of guessing. A half-upgraded install therefore fails loudly and
gets cleanly reinstalled/restarted, instead of the UI silently talking the
wrong protocol to an old daemon and corrupting state.

**What it unlocks — front-ends are interchangeable.** Because the gate is a
version number, **any client that speaks `D1` works with any `D1` daemon**:
today that's the Flutter GUI; tomorrow it can be a Waybar module, a GNOME
Shell widget, a TUI or a CLI — written against `control.sock` without
forking or rebuilding the daemon. The UI can be redesigned or replaced
freely, and daemon internals can change freely, as long as `D` stays put.
The full client contract is in
[`docs/ARCHITECTURE.md` §6 and §13](docs/ARCHITECTURE.md).

### C migration status

Short version: **the data path is C; the observer is the last Dart piece.**

| In C99 today | Still Dart / Flutter |
|---|---|
| `digiwelld` supervisor, `digiwelld-store`, `digiwelld-policy`, `digiwelld-usage`, `digiwelld-session`, `screenguard-notify`, `screenguard-killer`, `cinnamon_focus` | `screenguard-daemon` (active-window observer/enforcer) — a behaviour-preserving C port is the v1.5 goal; the GUI (Flutter, by design) |

What it means: recording, storing and deciding (limits/Focus state) run in
small, auditable C processes with per-process crash containment — no GC or
JIT pauses in the data path — while the observer and UI can iterate fast
without ever touching storage guarantees.

**Desktop support:** GNOME Wayland (via the native Shell extension),
Cinnamon on X11 **and** Wayland (focus read from muffin itself over D-Bus;
window enforcement verbs are X11-only, so on Cinnamon Wayland tracking
works while minimize/close report honestly unavailable), and every other
X11 desktop (GNOME, KDE, XFCE, MATE, LXQt, i3, Openbox, …) through EWMH
`xprop`/`xdotool`. KDE Plasma Wayland and Hyprland/Sway are on the
roadmap.

> 📖 The full deep dive — supervision policy, socket map, every domain and
> method, the extension's caller gate, the storage model and how to write a
> third-party client — lives in **[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)**.

---

## Installation

Pick your distribution. Copy, paste, done.

### Ubuntu / Debian / Zorin OS / Linux Mint / Pop!_OS

**Option A — APT repository (recommended, receives updates):**
```bash
sudo wget -O /usr/share/keyrings/screenguard.asc https://adityakrishnan005-a11y.github.io/ScreenGuard/apt/key.asc
echo "deb [signed-by=/usr/share/keyrings/screenguard.asc] https://adityakrishnan005-a11y.github.io/ScreenGuard/apt apt main" | sudo tee /etc/apt/sources.list.d/screenguard.list
sudo apt update && sudo apt install screenguard
```

**Option B — standalone `.deb`:**
```bash
wget https://github.com/adityakrishnan005-a11y/ScreenGuard/releases/download/v1.1.2/screenguard_1.1.2_amd64.deb && sudo apt install ./screenguard_1.1.2_amd64.deb -y
```

### Fedora / RHEL / Rocky Linux (Copr)
```bash
sudo dnf copr enable the-amibivert/screenguard
sudo dnf install screenguard
```

### openSUSE (Tumbleweed / Leap 15.6 / Leap 16.0)

One-click install (pick your release on the page):
[software.opensuse.org → screenguard](https://software.opensuse.org/download.html?project=home%3AAditya_K295&package=screenguard)

Or via the terminal (Tumbleweed shown — swap `openSUSE_Tumbleweed` for
`openSUSE_Leap_16.0` or `openSUSE_Leap_15.6` on Leap):
```bash
sudo zypper addrepo https://download.opensuse.org/repositories/home:/Aditya_K295/openSUSE_Tumbleweed/home:Aditya_K295.repo
sudo zypper refresh && sudo zypper install screenguard
```
> Built on the [Open Build Service](https://build.opensuse.org/package/show/home:Aditya_K295/screenguard); a move into the official openSUSE distribution is planned.

### NixOS / Nix (nixpkgs)

ScreenGuard is officially submitted to upstream nixpkgs
([PR #584824](https://github.com/NixOS/nixpkgs/pull/584824)). Until it
merges, test the package directly from the PR branch:
```bash
nix-shell -E 'let pkgs = import (fetchTarball "https://github.com/adityakrishnan005-a11y/nixpkgs/archive/screenguard.tar.gz") {}; in pkgs.screenguard'
```
After merge: `nix profile install nixpkgs#screenguard` or
`environment.systemPackages = [ pkgs.screenguard ];`.

### Arch Linux / Manjaro (custom repository)

> The AUR package is coming soon (AUR account registration is temporarily
> suspended). Until then, use our signed custom repository:

```bash
# 1. Import & locally trust the signing key
curl -fsSL https://adityakrishnan005-a11y.github.io/ScreenGuard/arch/key.asc -o /tmp/screenguard.asc
sudo pacman-key --add /tmp/screenguard.asc
sudo pacman-key --lsign-key 5E851C89E39A8FD573BF40EAEC671823CA28A37E

# 2. Append the repository to /etc/pacman.conf:
#    [screenguard]
#    Server = https://adityakrishnan005-a11y.github.io/ScreenGuard/arch/$arch
#    SigLevel = Required DatabaseRequired TrustedOnly

# 3. Install
sudo pacman -Sy && sudo pacman -S screenguard
```

### Or grab a tarball

```bash
wget https://github.com/adityakrishnan005-a11y/ScreenGuard/releases/download/v1.1.2/screenguard-1.1.2-x86_64.tar.gz
tar -xzf screenguard-1.1.2-x86_64.tar.gz && cd screenguard-1.1.2-x86_64
./install.sh
```

> Beta builds (currently `v1.2.0-beta.2`, from the `beta` branch) live on the
> [releases page](https://github.com/adityakrishnan005-a11y/ScreenGuard/releases).

---

## Getting Started

1. **Launch ScreenGuard** from your applications menu (or run `screenguard`).
2. **The first-run screen asks two questions, both yours:**
   * **Background tracking** — install the daemon, start it now and at every
     login, start it for this session only, or skip it entirely. Declining
     means *no* background daemon is installed.
   * **Privacy** — send anonymous diagnostics (on by default, one flag, off
     whenever you like).
3. **GNOME Wayland — the Shell extension.** ScreenGuard reads the active
   window through its GNOME Shell extension. The app installs and enables it
   for you the first time it needs one; to do it by hand:
   ```bash
   gnome-extensions enable screenguard@screenguard.app
   ```
   Packages ship the extension under `/usr/share/gnome-shell/extensions/`
   and leave it **disabled** until you (or the app) turn it on — nothing is
   activated behind your back.

   **Sandboxed Flatpak apps** need AT-SPI access before they can be seen at
   all; native apps need neither:
   ```bash
   flatpak override --user --talk-name=org.a11y.Bus \
     --talk-name=org.a11y.atspi.Registry --talk-name=org.a11y.atspi
   gsettings set org.gnome.desktop.interface toolkit-accessibility true
   ```
4. Set **daily app limits**, pick a **Focus Mode**, and let the ring tell you
   how the day is going.

You can redo the first-run screen any time from **Settings → Diagnostics →
Show the first-run setup again**, and install or remove the daemon from the
same tab.

> **X11 sessions (KDE X11, XFCE, etc.)**: tracking works out of the box via
> `xprop`/`xdotool` (install `xdotool`, `xorg-xprop`, and optionally
> `xprintidle` for idle detection). Native Wayland on non-GNOME compositors
> is not yet supported — use an X11 session there.

### Data & Privacy

* All session data is stored **locally** in `~/.local/share/screenguard/usage.db`
  (WAL mode). Screen-time data, app names, window titles and URLs never leave
  your machine.
* **Anonymous diagnostics are opt-out.** ScreenGuard can send crash traces and
  one active-install ping per day to Sentry. The ping contains a random
  install ID, the ScreenGuard version, distribution/desktop environment,
  display server and build channel. Crash traces add the error message and
  stack trace. No screen-time data, app names, window titles, URLs, file
  names, usernames, machine identifiers or IP address. Sentry retains events
  for 30 days.
* Distro packages are built with `SG_TELEMETRY_DISABLED=1`: no endpoint is
  compiled in, so the toggle is visible but nothing can be transmitted.
* To disable diagnostics, turn off **Settings → Diagnostics → Send Anonymous
  Diagnostics**. That stops both crash reports and the daily ping.

---

## Building from Source (Developers)

```bash
# 1. Clone
git clone https://github.com/adityakrishnan005-a11y/ScreenGuard.git
cd ScreenGuard

# 2. One command: Flutter bundle + Dart daemon + digiwelld + C workers
FLUTTER_BIN="$HOME/flutter/bin/flutter" ./tools/build-and-install.sh

# 3. Or do it by hand
flutter pub get && flutter build linux --release
cc -O2 -Wall -Wextra -o build/linux/x64/release/bundle/digiwelld src/digiwelld.c
# … digiwelld-store, digiwelld-policy, digiwelld-usage, digiwelld-session,
#    screenguard-notify, screenguard-killer (see tools/build-and-install.sh)

# 4. A build that cannot transmit anything (what the distro packages use)
SG_TELEMETRY_DISABLED=1 ./tools/build-and-install.sh

# 5. Packaging
./tools/build-source-tarball.sh                       # telemetry off by default
nfpm package -f packaging/nfpm.deb.yaml -t dist/screenguard_1.2.0~beta2_amd64.deb
nfpm package -f packaging/nfpm.rpm.yaml -t dist/screenguard-1.2.0~beta2-1.x86_64.rpm
```

Tests: `flutter test` (includes the C-worker compatibility suites
`compat_worker_test.dart`, `d_version_test.dart`, `policy_worker_test.dart`,
`detailed_report_test.dart`, `wrap_and_focus_test.dart`,
`ui_broker_smoke_test.dart`), and `tool/parity_probe.dart` for worker parity.

Useful scripts:

| Script | What it does |
|---|---|
| `tools/build-and-install.sh` | build everything and install locally |
| `tools/migrate.sh` | reconcile an old install (`stop`, `untangle-user`, `adopt-package`) so orphaned processes cannot linger |
| `tools/build-source-tarball.sh` | packaging tarball |
| `tools/build-rpm-in-container.sh` | reproduce the Fedora/Copr build |
| `tools/build-rpm-in-opensuse-container.sh` | reproduce the openSUSE/OBS build |
| `tools/package-postinstall.sh` | distro post-install (migrate + preset only, never enables the daemon) |

---

## The ScreenGuard Suite — where this is going

Every Linux user has felt it: the desktop is *yours* in a way no other
platform is — free, hackable, honest — and yet the day-to-day care stops
there. On macOS and on phones, digital wellbeing is treated as a given; on
Linux it barely exists.

ScreenGuard is the start of the answer: a wellbeing app built *for* Linux
rather than ported to it — spoken to over D-Bus, backed by a native
supervisor, and at home on GNOME and KDE on Wayland and every major desktop
on X11. But one app on one device is only step one:

* **🐧 ScreenGuard for Linux** — the core, evolving here.
* **🤖 ScreenGuard for Android** — the pocket companion: same dashboard
  language, limits and Focus Mode on your phone.
* **📺 ScreenGuard for TV** — the living room: the same ideas for Android TV,
  built for a remote and a five-foot distance.

One **openness line** nothing in the suite will ever cross: your data is
yours — any syncing will be peer-over-network between your own devices, never
with a cloud or an account.

The full story — the why, the pace, and how to help — lives in the
**[ScreenGuard Suite wiki page](https://github.com/adityakrishnan005-a11y/ScreenGuard/wiki/The-ScreenGuard-Suite)**.

---

## Roadmap

- **✅ v1.2 — Major UI/UX refresh** (`v1.2.0-beta.2`, `D-version D1`): the
  Material 3 adaptive UI, Focus Modes, category-wise Reports, Day Detail,
  7-Day Wrap, first-run consent, and the `digiwelld` C-worker architecture.
- **v1.5 — C daemon port**: move the remaining observer/enforcer
  (`screenguard-daemon`) to C against the Dart behavioural reference —
  lower runtime overhead, same tracking, limits and Focus Mode behaviour.

Planned but not yet assigned to a release:

- **Browser extension (web tracking)** — track active browser tabs instead of
  grouping all browsing under one browser app.
- **Categorised app group limits** — e.g. all "Social Media" apps share 1h/day.
- **KDE Plasma & Hyprland / Sway** — native Wayland protocols
  (`wlr-foreign-toplevel-management`).
- **Data export** — CSV/JSON for your own analysis.
- **Weekly digest reports** — automated PDF/Markdown summaries.
- **Strict mode** — hard lockouts that refuse extra time once a limit is hit.

---

## FAQ

**Tracking shows "unknown" on GNOME / Wayland?**
Ensure the ScreenGuard Shell extension is enabled
(`gnome-extensions enable screenguard@screenguard.app`) and toolkit
accessibility is on. For sandboxed **Flatpak** apps, AT-SPI access must be
granted — use the two commands in
[Getting Started](#getting-started), or run
`tools/enable_fedora_a11y.sh` from a source checkout (it is no longer run
by any package; it also enables the daemon, so opt in to background
tracking first).

**Nothing is tracked on KDE Plasma Wayland / Sway / Hyprland?**
Native Wayland tracking is currently only available on **GNOME Wayland**.
For KDE and other compositors, log into an **X11 session** (e.g. Plasma X11),
where ScreenGuard tracks via `xprop`/`xdotool`.

**The daemon isn't running.**
Check `systemctl --user status digiwelld`. If inactive, run
`systemctl --user enable --now digiwelld.service` — or simply open
**Settings → Diagnostics** and press **Install daemon** / **Start**. It
requires an active graphical session (`graphical-session.target`), so it only
starts once you are logged in.

**How do I reset or move my data?**
Stop the daemon (`systemctl --user stop digiwelld`), then delete
`~/.local/share/screenguard/usage.db*` and relaunch to start fresh. The
**Settings → Data** tab can also delete a date range or a single day without
touching the file by hand.

**How do I update ScreenGuard?**
Use your package manager — APT, DNF (Copr), zypper (OBS) and the Arch repo
all deliver updates. Or grab the latest asset from the
[releases page](https://github.com/adityakrishnan005-a11y/ScreenGuard/releases).

**Where do I report bugs?**
Open a [GitHub Issue](https://github.com/adityakrishnan005-a11y/ScreenGuard/issues).
For **X11** problems, please attach a screenshot/video and your desktop
environment + version so we can reproduce it.

---

## Feedback 💬

Users — on betas and stable releases — are the reason this project works, and
I want to hear from you directly.

* **In the app** — *Settings → General → Send feedback* opens the feedback
  thread, where you can tell me what works and what does not.
* **On GitHub** — [Discussions](https://github.com/adityakrishnan005-a11y/ScreenGuard/discussions)
  for questions, ideas and general feedback (start with the
  [feedback thread](https://github.com/adityakrishnan005-a11y/ScreenGuard/discussions/5));
  [Issues](https://github.com/adityakrishnan005-a11y/ScreenGuard/issues) for bugs.
* **Feedback requests** — when I need input on a specific decision,
  ScreenGuard downloads a small public file once a day and shows the request
  in the app. It is a read-only fetch of a static JSON file: no identifiers,
  no usage data, nothing leaves your machine except the app version in the
  request header. The notification can be turned off in *Settings → General*.

> **Reporting a bug?** Please attach a screenshot or video and name your
> desktop environment and version — especially on X11, so the issue can be
> reproduced.

---

## Contributing

Contributions are warmly welcomed! ScreenGuard is built by and for the Linux
community.

Whether you want to:

* **Report a bug** or suggest a feature via GitHub Issues *(for X11 issue
  reports, please attach screenshot or video proof along with your DE name
  and version)*.
* **Help package ScreenGuard** for more distributions — openSUSE (OBS),
  NixOS (nixpkgs), or Gentoo (GURU).
* **Translate ScreenGuard** into new languages.
* **Write a client** on top of `control.sock` — see
  [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#13-writing-a-third-party-client).
* **Submit code / PRs** — check the open issues and open a Pull Request.

### How to Contribute
1. Fork the repository.
2. Create a new feature branch (`git checkout -b feature/amazing-feature`).
3. Commit your changes (`git commit -m 'Add amazing feature'`).
4. Push to the branch (`git push origin feature/amazing-feature`).
5. Open a Pull Request!

---

## AI Transparency & Development Disclosure

In the spirit of open-source transparency and clear attribution, here is the
exact breakdown of how AI tooling was utilized during the development of
ScreenGuard:

* **Tooling & Models Used**: Assisted using Google's **Antigravity (AGY)**
  developer tools (free tier only), primarily utilizing lightweight
  Flash-tier models (Gemini Flash 3.5 early in development, moving to Gemini
  Flash 3.6 & 3.7).
* **Architecture & System Design**: **Manual** — The application
  architecture, multi-process daemon model, SQLite schema, D-Bus interfaces,
  and Flutter Material 3 UI/UX were designed and structured manually.
* **Core Codebase & Implementation**: **Manual** — All application logic
  (Flutter UI, background tracking daemon, GNOME Shell extension in GJS, X11
  EWMH integration, and Pomodoro state machine) was written and developed by
  the author.
* **Debugging & System Troubleshooting**: **AI-Assisted** — Used as a
  pair-programming assistant for diagnosing distro-specific Linux edge cases
  (e.g., SQLite dynamic loader fallback, Dart AOT stripping in `makepkg`,
  PulseAudio stream routing, and `systemd` user preset overrides).
* **Packaging & CI/CD Automation**: **AI-Generated / Tool-Assisted** — Used
  to generate and automate distribution pipelines, specifically the signed
  custom Arch Linux repository setup (created as an interim solution due to
  AUR new user registration freeze), along with NFPM configs and Copr RPM
  spec files.
* **Documentation**: **AI-Assisted** — Assisted in drafting, organizing, and
  formatting documentation, README structure, and release notes.

---

## License & Author

**ScreenGuard** is created and maintained by **Aditya Krishnan**
([aditya.krishnan005@gmail.com](mailto:aditya.krishnan005@gmail.com)).

Distributed under the [GNU General Public License v3.0 (GPLv3)](LICENSE).
