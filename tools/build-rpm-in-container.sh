#!/usr/bin/env bash
# Build the Fedora/Copr spec inside a throw-away Fedora container.
#
#   tools/build-rpm-in-container.sh [spec-path]
#
# The container gets the source tarball and the spec, runs rpmbuild -ba and
# leaves the resulting RPM in /tmp/opencode/rpmbuild/RPMS/.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SPEC="${1:-$REPO_ROOT/packaging/screenguard.spec}"
VERSION="$(sed -n 's/^Version:[[:space:]]*//p' "$SPEC" | head -1)"
TARBALL="$REPO_ROOT/dist/screenguard-${VERSION}-source.tar.gz"
TOPDIR="${TOPDIR:-/tmp/opencode/rpmbuild}"

[ -f "$TARBALL" ] || { echo "ERROR: missing $TARBALL — run tools/build-source-tarball.sh $VERSION" >&2; exit 1; }

mkdir -p "$TOPDIR"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
cp -f "$TARBALL" "$TOPDIR/SOURCES/"
cp -f "$SPEC" "$TOPDIR/SPECS/"

echo "=== building $SPEC ($VERSION) in a Fedora container ==="
podman run --rm \
    -v "$TOPDIR:/build:Z" \
    registry.fedoraproject.org/fedora:45 \
    bash -c '
set -e
dnf install -y --setopt=install_weak_deps=False \
    gcc gcc-c++ make glib2-devel pkgconf-pkg-config sqlite-devel \
    systemd-rpm-macros desktop-file-utils rpm-build \
    binutils file >/dev/null
mkdir -p /build/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
rpmbuild -ba --define "_topdir /build" /build/SPECS/$(basename '"$SPEC"') 2>&1 | tail -60
'

echo
echo "=== built RPMs ==="
find "$TOPDIR/RPMS" -name '*.rpm' -newer "$TARBALL" -printf '%p (%s bytes)\n' 2>/dev/null || true
find "$TOPDIR/RPMS" -name '*.rpm' -printf '%p (%s bytes)\n'
