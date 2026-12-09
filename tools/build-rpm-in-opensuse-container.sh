#!/usr/bin/env bash
# Build the openSUSE/OBS spec inside a throw-away openSUSE container.
#
#   tools/build-rpm-in-opensuse-container.sh [spec-path]
#
# The container gets the source tarball and the spec, runs rpmbuild -ba and
# leaves the resulting RPM in /tmp/opencode/rpmbuild-obs/RPMS/.
#
# This is the closest thing to what the OBS build service does, so it
# catches the mistakes an openSUSE reviewer would catch: wrong package
# names, missing macros, a %check that fails on openSUSE, and so on.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SPEC="${1:-$REPO_ROOT/packaging/obs/screenguard.spec}"
VERSION="$(sed -n 's/^Version:[[:space:]]*//p' "$SPEC" | head -1)"
TARBALL="$REPO_ROOT/dist/screenguard-${VERSION}-source.tar.gz"
TOPDIR="${OBS_TOPDIR:-/tmp/opencode/rpmbuild-obs}"
IMAGE="${OBS_IMAGE:-registry.opensuse.org/opensuse/tumbleweed:latest}"

[ -f "$TARBALL" ] || { echo "ERROR: missing $TARBALL — run tools/build-source-tarball.sh $VERSION" >&2; exit 1; }

mkdir -p "$TOPDIR"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
cp -f "$TARBALL" "$TOPDIR/SOURCES/"
cp -f "$SPEC" "$TOPDIR/SPECS/"

echo "=== building $SPEC ($VERSION) in an openSUSE container ==="
podman run --rm \
    -v "$TOPDIR:/build:Z" \
    "$IMAGE" \
    bash -c '
set -e
zypper --non-interactive refresh >/dev/null 2>&1
zypper --non-interactive install -y --no-recommends \
    gcc make glib2-devel pkg-config sqlite3-devel \
    systemd-rpm-macros desktop-file-utils rpm-build \
    binutils file >/dev/null
mkdir -p /build/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
rpmbuild -ba --define "_topdir /build" /build/SPECS/$(basename '"$SPEC"') 2>&1 | tail -60
'

echo
echo "=== built RPMs ==="
find "$TOPDIR/RPMS" -name '*.rpm' -printf '%p (%s bytes)\n'
