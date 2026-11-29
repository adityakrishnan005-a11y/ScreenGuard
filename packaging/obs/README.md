# openSUSE Build Service (OBS) — publishing guide

Once your OBS account exists (https://build.opensuse.org — free signup, no
domain verification), publish the package from `packaging/obs/`.

## 1. What the package is built from

The package is built from the **upstream source tarball**, not from a
prebuilt release bundle:

```sh
./tools/build-source-tarball.sh 1.2.0~beta1
```

It contains

* the complete application source tree (`lib/`, `src/`, `bin/`, `test/`, …),
  so every line that ends up in the binary can be audited, and
* a `prebuilt/` directory with the two artifacts that need an SDK no
  distribution ships: the Flutter GUI bundle and the Dart tracker daemon
  (`dart compile exe`).

Everything that only needs a C compiler — the `digiwelld` supervisor, the
session/usage/policy/store workers, the killer, the notifier and the
Cinnamon helper — is compiled by OBS itself, in `%build`.

> openSUSE Tumbleweed, Leap 15.6 and Leap 16.0 ship **neither** the Flutter
> SDK nor the Dart SDK, so a `%build` that runs `flutter build linux` and
> `dart compile exe` cannot work there without vendoring ~1.5 GB of SDK into
> the package.  The hybrid above is the only shape that a distro can build
> today.

## 2. Create the package

In the OBS web UI or CLI:

```sh
osc checkout home:YOUR_USERNAME/screenguard   # osc creates it as needed
```

Or purely on the web first: *Your Home → Create package → id `screenguard`*.

Copy every file from `packaging/obs/` on top:

```sh
cp packaging/obs/* ~/obs/home:YOUR_USERNAME/screenguard/
```

(The `.changes` file starts with a dot, so use `cp -a packaging/obs/. …`.)

## 3. Fetch the tarball via the `_service`

The `_service` file pins the source tarball.  Upload the tarball to the
GitHub release **without renaming it**, then:

```sh
cd ~/obs/home:YOUR_USERNAME/screenguard
osc service runall        # downloads screenguard-1.2.0~beta1-source.tar.gz
osc add / osc addremove   # stage newly downloaded files
osc commit -m "screenguard 1.2.0~beta1"
```

> When you tag a new release: bump `Version:` in the spec, bump the URL in
> `_service`, add a `.changes` entry, re-run `osc service runall`, commit.

## 4. Add build repositories

OBS web UI: project → *Repositories → Add*. Recommended set:

- `openSUSE:Tumbleweed` (standard)
- `openSUSE:Leap:16.0`
- `openSUSE:Leap:15.6`

The spec has no openSUSE-specific conditionals any more: the dependency
names were checked against Tumbleweed, Leap 15.6 and Leap 16.0, and the
package builds on all three.

## 5. Reproducing an OBS build locally

The exact same build can be reproduced without OBS:

```sh
./tools/build-rpm-in-opensuse-container.sh
```

It runs `rpmbuild -ba` inside a throw-away openSUSE container and leaves the
RPM in `/tmp/opencode/rpmbuild-obs/RPMS/`.

`rpmlint` comes back clean:

```sh
podman run --rm -v "$PWD/packaging/obs:/rpmlintrc:Z" \
    -v /tmp/opencode/rpmbuild-obs:/build:Z \
    registry.opensuse.org/opensuse/tumbleweed:latest \
    bash -c 'zypper -n install rpmlint && rpmlint -r /rpmlintrc/screenguard-rpmlintrc /build/RPMS/x86_64/*.rpm'
```

The four filters in `screenguard-rpmlintrc` only cover findings in the
*prebuilt* Flutter bundle (the hash tables of the engine and the AOT
library, the missing SONAME of the AOT library and the non-PIE Flutter
runner).  Everything the distribution compiles itself is free of findings.

> OBS finds the filter file on its own: rpmlint looks for `<spec>-rpmlintrc`
> in `/usr/src/packages/SOURCES/`, which is where the spec and the other
> package files live.  Nothing extra has to be configured.

## 6. After green builds

- package page becomes instantly one-click-installable at
  `software.opensuse.org/download.html?project=home:YOUR_USERNAME&package=screenguard`
- once stable, consider requesting inclusion into `devel:tools` (community
  devel project) — that is the upstream path to openSUSE:Factory

## 7. Privacy notes for the reviewers

* **The daemon does not start on install.**  Both systemd user units are
  installed, but `%systemd_user_post` runs `systemctl --global preset` on
  them and `50-screenguard.preset` says *disable*, so they stay off.  No
  XDG autostart entry is shipped either.  Background tracking starts only
  when the user allows it on the application's first-run screen.
* **The package transmits nothing.**  The Sentry DSN is a build-time define
  (`--dart-define=SCREENGUARD_SENTRY_KEY`), not a source constant, and the
  prebuilt binaries in the tarball were compiled without it.  The
  diagnostics toggle in the UI says so when the build has no endpoint.
* **The AT-SPI helper is optional.**  openSUSE ships no python AT-SPI
  bindings, so the helper — a fallback for the GNOME Shell extension — is
  installed without a hard python dependency and degrades gracefully.
