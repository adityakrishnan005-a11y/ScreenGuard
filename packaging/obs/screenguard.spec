# openSUSE RPM spec for ScreenGuard (openSUSE Build Service).
#
# BUILD MODEL
# -----------
# The package is built from the upstream source tarball produced by
# tools/build-source-tarball.sh.  It contains:
#
#   * the complete application source tree (lib/, src/, bin/, test/, …), so
#     every line that ends up in the binary can be audited, and
#   * a prebuilt/ directory with the two artifacts that need an SDK no
#     distribution ships: the Flutter GUI bundle and the Dart tracker daemon
#     (dart compile exe).
#
# Everything that only needs a C compiler is compiled *here*, with the
# distro's toolchain: the digiwelld supervisor, the session, usage, policy
# and store workers, the process killer, the desktop notifier and the
# Cinnamon helper.  openSUSE packages neither the Flutter nor the Dart SDK,
# so the two prebuilt artifacts are the only exception — and they are
# shipped from the upstream release, not built from an opaque blob.
#
# PRIVACY
# -------
# The daemon is *not* enabled by this package.
#
#   * Both systemd user units are installed, but %%systemd_user_post runs
#     `systemctl --global preset` on them, and the preset file
#     (50-screenguard.preset) says "disable" — so the units stay off.
#   * No XDG autostart entry is shipped: the daemon must never start
#     without the user saying so.
#   * The first-run screen in the GUI asks the user whether background
#     tracking may be installed; only that answer enables digiwelld.service.
#
# The Sentry DSN is not part of the package either.  The prebuilt binaries
# were compiled without --dart-define=SCREENGUARD_SENTRY_KEY, so this build
# has nowhere to send diagnostics and the toggle in the UI says so.

Name:           screenguard
Version:        1.2.0~beta1
Release:        1
Summary:        Digital Wellbeing for Linux: screen time, daily limits and focus mode
License:        GPL-3.0-or-later
URL:            https://github.com/adityakrishnan005-a11y/ScreenGuard
Source0:        screenguard-%{version}-source.tar.gz
BuildArch:      x86_64

# The native helpers are compiled from src/ in %%build.
BuildRequires:  gcc
BuildRequires:  glib2-devel
BuildRequires:  pkg-config
BuildRequires:  sqlite3-devel
# %%systemd_user_post / %%systemd_user_preun and the user-unit directories.
BuildRequires:  systemd-rpm-macros
# desktop-file-validate, run in %%check.
BuildRequires:  desktop-file-utils
# strip and file, used to remove the symbol tables from the binaries.
BuildRequires:  binutils
BuildRequires:  file

# The GTK runtime and the SQLite library come in through the automatically
# generated soname dependencies (libgtk-3.so.0, libsqlite3.so.0), which is
# what openSUSE wants: rpm finds the libraries by itself, so no explicit
# Requires: on the library packages.
#
# The X11 helpers used to read and close windows on X11 desktops.
Requires:       xdotool
Requires:       xprop
# The accessibility bus the Wayland helper talks to.  openSUSE ships no
# python AT-SPI bindings, so the helper stays optional (it degrades to the
# GNOME Shell extension); the bus itself is only needed for that fallback.
Recommends:     at-spi2-core
# python3 is only needed for the optional AT-SPI helper.
Recommends:     python3
# The migration script runs under bash.
Requires:       bash

# The prebuilt Flutter runtime carries its own shared libraries and has no
# separate debug information, so there is no debuginfo package to split off.
%global debug_package %{nil}

%description
ScreenGuard is an open-source, privacy-first Digital Wellbeing application
for Linux.  It provides per-app daily screen time limits with lockout
screens, an interactive weekly dashboard with 30-day history, and a Focus
Mode / Pomodoro timer with automatic distraction app blocking.

All usage data stays on the machine in a local SQLite database.  Tracking in
the background is opt-in: the daemon is installed but disabled, and only
starts when the user allows it on the first-run screen.

Supports GNOME and KDE on Wayland (D-Bus Shell extension) and all X11
desktops (EWMH).

%prep
%setup -q -n %{name}-%{version}

%build
# ── The native helpers, built with the distro's compiler ─────────────────────
# -fPIE -pie: position independent executables, the hardening the distro
# expects (rpmlint: position-independent-executable-suggested).
mkdir -p build-native
cd build-native

%{__cc} -fPIE -pie -O2 -Wall -Wextra -o digiwelld                  ../src/digiwelld.c
%{__cc} -fPIE -pie -O2 -Wall -Wextra -std=c99 -o digiwelld-session  ../src/session.c
%{__cc} -fPIE -pie -O2 -Wall -Wextra -std=c99 -o digiwelld-usage    ../src/usage.c  -lsqlite3
%{__cc} -fPIE -pie -O2 -Wall -Wextra -std=c99 -o digiwelld-policy   ../src/policy.c -lsqlite3
%{__cc} -fPIE -pie -O2 -Wall -Wextra -std=c99 -o digiwelld-store    ../src/store.c  -lsqlite3
%{__cc} -fPIE -pie -O2 -Wall -Wextra -std=c99 -o screenguard-killer ../src/killer.c
%{__cc} -fPIE -pie -O2 -Wall -Wextra $(pkg-config --cflags --libs gio-2.0) \
    -o screenguard-notify ../src/notify.c
%{__cc} -fPIE -pie -O2 -Wall -Wextra $(pkg-config --cflags --libs gio-2.0) \
    -o cinnamon_focus ../bin/cinnamon_focus.c

cd ..
test -x build-native/digiwelld
test -x build-native/digiwelld-session
test -x build-native/digiwelld-usage
test -x build-native/digiwelld-policy
test -x build-native/digiwelld-store
test -x build-native/screenguard-killer
test -x build-native/screenguard-notify
test -x build-native/cinnamon_focus

%install
# ── The application ──────────────────────────────────────────────────────────
# The Flutter GUI and the Dart tracker daemon come from the source tarball's
# prebuilt/ directory; everything else was compiled in %%build.
install -d %{buildroot}%{_libexecdir}/screenguard
cp -a prebuilt/. %{buildroot}%{_libexecdir}/screenguard/
install -m 0755 build-native/digiwelld            %{buildroot}%{_libexecdir}/screenguard/digiwelld
install -m 0755 build-native/digiwelld-session    %{buildroot}%{_libexecdir}/screenguard/digiwelld-session
install -m 0755 build-native/digiwelld-usage      %{buildroot}%{_libexecdir}/screenguard/digiwelld-usage
install -m 0755 build-native/digiwelld-policy     %{buildroot}%{_libexecdir}/screenguard/digiwelld-policy
install -m 0755 build-native/digiwelld-store      %{buildroot}%{_libexecdir}/screenguard/digiwelld-store
install -m 0755 build-native/screenguard-killer   %{buildroot}%{_libexecdir}/screenguard/screenguard-killer
install -m 0755 build-native/screenguard-notify   %{buildroot}%{_libexecdir}/screenguard/screenguard-notify
install -m 0755 build-native/cinnamon_focus       %{buildroot}%{_libexecdir}/screenguard/cinnamon_focus

# ── The file modes and the symbol tables ─────────────────────────────────────
# Shared libraries have to be executable (rpmlint: shared-library-not-
# executable); the Flutter bundle ships them 0644.
chmod 0755 %{buildroot}%{_libexecdir}/screenguard/lib/*.so

# Strip the binaries that still carry a symbol table.  The shared libraries
# are left alone: the Flutter engine must keep its own layout, and rpm's
# brp-strip skips shared objects for the same reason.
for f in screenguard screenguard-daemon digiwelld digiwelld-session \
         digiwelld-usage digiwelld-policy digiwelld-store \
         screenguard-killer screenguard-notify cinnamon_focus; do
    bin=%{buildroot}%{_libexecdir}/screenguard/$f
    if file -b "$bin" | grep -q 'ELF.*not stripped'; then
        strip --strip-unneeded "$bin"
    fi
done

# ── The command line entry points ────────────────────────────────────────────
# Relative symlinks, so the package stays relocatable and rpm does not warn
# about absolute links in /usr/bin.
install -d %{buildroot}%{_bindir}
_prefix='%{_prefix}'
_libexec='%{_libexecdir}'
_rel_libexec="${_libexec#"$_prefix"/}"
for bin in screenguard screenguard-daemon digiwelld digiwelld-session \
           digiwelld-usage digiwelld-policy digiwelld-store \
           screenguard-killer screenguard-notify cinnamon_focus; do
    ln -s "../$_rel_libexec/screenguard/$bin" %{buildroot}%{_bindir}/$bin
done

# ── The systemd user units and their preset ──────────────────────────────────
# Both units are installed, but the preset keeps them disabled: background
# tracking only starts when the user opts in on the first-run screen.
install -Dpm 0644 linux/digiwelld.service  %{buildroot}%{_userunitdir}/digiwelld.service
install -Dpm 0644 linux/screenguard.service %{buildroot}%{_userunitdir}/screenguard.service
install -Dpm 0644 linux/50-screenguard.preset %{buildroot}%{_userpresetdir}/50-screenguard.preset

# ── The desktop integration ──────────────────────────────────────────────────
install -Dpm 0644 linux/screenguard.desktop %{buildroot}%{_datadir}/applications/screenguard.desktop
install -Dpm 0644 packaging/org.screenguard.ScreenGuard.appdata.xml \
    %{buildroot}%{_datadir}/metainfo/org.screenguard.ScreenGuard.appdata.xml
install -Dpm 0644 assets/icons/256x256/screenguard.png \
    %{buildroot}%{_datadir}/icons/hicolor/256x256/apps/screenguard.png
install -Dpm 0644 assets/icons/scalable/screenguard.svg \
    %{buildroot}%{_datadir}/icons/hicolor/scalable/apps/screenguard.svg

# ── The GNOME Shell extension ────────────────────────────────────────────────
install -d %{buildroot}%{_datadir}/gnome-shell/extensions/screenguard@screenguard.app
install -pm 0644 extension/metadata.json \
    %{buildroot}%{_datadir}/gnome-shell/extensions/screenguard@screenguard.app/metadata.json
install -pm 0644 extension/extension.js \
    %{buildroot}%{_datadir}/gnome-shell/extensions/screenguard@screenguard.app/extension.js

# ── The helper scripts ───────────────────────────────────────────────────────
# The AT-SPI helper is started as `python3 <file>`, never as an executable,
# so it is installed non-executable: rpm then does not turn the python
# interpreter into a hard dependency (python3 is only a Recommends here).
install -Dpm 0644 bin/active_window_helper.py %{buildroot}%{_datadir}/screenguard/active_window_helper.py
install -Dpm 0755 tools/migrate.sh              %{buildroot}%{_datadir}/screenguard/migrate.sh

# The helper is not executable, so it must not carry an interpreter line
# either — that is what rpm would read to add a hard python dependency, and
# what rpmlint expects to find in an executable script.
sed -i '1s|^#!.*|# Run with: python3 active_window_helper.py|' \
    %{buildroot}%{_datadir}/screenguard/active_window_helper.py

# The migration script is started by absolute path, so it must not go
# through /usr/bin/env (rpmlint: env-script-interpreter).
sed -i '1s|^#!/usr/bin/env bash$|#!/bin/bash|' %{buildroot}%{_datadir}/screenguard/migrate.sh

# ── The license and the documentation ────────────────────────────────────────
install -Dpm 0644 LICENSE %{buildroot}%{_defaultdocdir}/%{name}/LICENSE
install -Dpm 0644 README.md %{buildroot}%{_defaultdocdir}/%{name}/README.md

%check
# The desktop entry must be valid — a broken one means the application does
# not show up in the menu.
desktop-file-validate %{buildroot}%{_datadir}/applications/screenguard.desktop

# Every helper the GUI and the systemd units invoke has to exist and be
# executable.
for f in screenguard screenguard-daemon digiwelld digiwelld-session \
         digiwelld-usage digiwelld-policy digiwelld-store \
         screenguard-killer screenguard-notify cinnamon_focus; do
    test -x %{buildroot}%{_libexecdir}/screenguard/$f
done

%files
%license %{_defaultdocdir}/%{name}/LICENSE
%doc %{_defaultdocdir}/%{name}/README.md
%{_libexecdir}/screenguard/
%{_bindir}/screenguard
%{_bindir}/screenguard-daemon
%{_bindir}/digiwelld
%{_bindir}/digiwelld-session
%{_bindir}/digiwelld-usage
%{_bindir}/digiwelld-policy
%{_bindir}/digiwelld-store
%{_bindir}/screenguard-killer
%{_bindir}/screenguard-notify
%{_bindir}/cinnamon_focus
%{_userunitdir}/digiwelld.service
%{_userunitdir}/screenguard.service
%{_userpresetdir}/50-screenguard.preset
%{_datadir}/applications/screenguard.desktop
%{_datadir}/metainfo/org.screenguard.ScreenGuard.appdata.xml
%{_datadir}/icons/hicolor/256x256/apps/screenguard.png
%{_datadir}/icons/hicolor/scalable/apps/screenguard.svg
%{_datadir}/gnome-shell/extensions/screenguard@screenguard.app/metadata.json
%{_datadir}/gnome-shell/extensions/screenguard@screenguard.app/extension.js
%{_datadir}/screenguard/active_window_helper.py
%{_datadir}/screenguard/migrate.sh

%post
# Reload the user manager and apply the preset, which keeps both units
# disabled.  Nothing is started here: background tracking is opt-in.
%systemd_user_post digiwelld.service screenguard.service
# Reconcile any shadowing user-level install, so the packaged copy is the
# only one that runs.
if [ -x %{_datadir}/screenguard/migrate.sh ]; then
    %{_datadir}/screenguard/migrate.sh adopt-package >/dev/null 2>&1 || :
fi

%preun
%systemd_user_preun digiwelld.service screenguard.service

%changelog
* Sun Nov 29 2026 Aditya Krishnan <aditya.krishnan005@gmail.com> - 1.2.0~beta1-1
- Build from the upstream source tarball instead of a prebuilt bundle.
- Compile the digiwelld supervisor, the session/usage/policy/store workers,
  the killer, the notifier and the Cinnamon helper in %%build.
- Install into /usr/libexec/screenguard with symlinks in /usr/bin.
- Do not enable the daemon on install: both user units ship disabled and
  the preset says so; the first-run screen asks the user.
- Drop the deleted screenguard-broker.service and screenguard-watchdog.
- Drop the XDG autostart entry and the enable_fedora_a11y.sh post-install
  hook; %%post now only reloads systemd and reconciles shadowed installs.
- Real dependencies (xdotool, xprop, bash) instead of the Fedora-only
  names; the GTK and SQLite runtimes come in through the generated soname
  dependencies.  at-spi2-core and python3 are Recommends, because openSUSE
  ships no python AT-SPI bindings and the helper degrades gracefully.
- Build the native helpers as position independent executables and strip
  them, so the package carries no symbol tables.
- Install the bundled shared libraries with the executable bit, as the
  distro expects.
- The AT-SPI helper is installed without an interpreter line: it is always
  started as `python3 <file>`, so python3 stays a soft dependency.
- Release: 1, no %%global __os_install_post hack, no TODO markers.
- extension.js is installed 0644, like every other data file.
- The package carries no Sentry key, so it transmits nothing.
* Fri Nov 06 2026 Aditya Krishnan <aditya.krishnan005@gmail.com> - 1.1.2-1
- Initial OBS packaging (mirrors the Fedora Copr spec v1.1.2, + AppStream metainfo)
