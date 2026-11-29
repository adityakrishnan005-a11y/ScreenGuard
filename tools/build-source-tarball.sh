#!/usr/bin/env bash
# Build the ScreenGuard SOURCE tarball used by the distro packages.
#
# Usage: ./tools/build-source-tarball.sh <version> [--no-build] [--with-telemetry]
#   e.g. ./tools/build-source-tarball.sh 1.2.0~beta1
#
# Unlike tools/build-tarball.sh (which produces the end-user release bundle
# that people download), this tarball is the *source* package a distro
# builds from:
#
#   * the complete application source tree (lib/, src/, bin/, test/, …), so
#     a packager can audit every line that ends up in the binary, and
#   * a `prebuilt/` directory with the two artifacts that need an SDK the
#     distros do not ship:
#       - the Flutter GUI bundle (needs the Flutter SDK), and
#       - the Dart tracker daemon compiled with `dart compile exe`
#         (needs the Dart SDK).
#
# Everything that only needs a C compiler — the digiwelld supervisor, the
# session/usage/policy/store workers, the killer, the notifier and the
# Cinnamon helper — is compiled by the distro package's %build section from
# the sources in `src/`. That way the native code in the RPM is built by
# the distro's toolchain, not shipped as an opaque blob.
#
# openSUSE and Fedora both package neither the Flutter nor the Dart SDK,
# so this hybrid is the only shape that can be built by a distro today.
#
# TELEMETRY: the prebuilt binaries are built WITHOUT a Sentry key by
# default, so the package a distro builds from this tarball cannot transmit
# anything.  Pass --with-telemetry to embed a key from tools/sentry.env —
# never do that for a distro package.
#
# IMPORTANT: the version may contain a tilde (`1.2.0~beta1`) — this is the
# RPM/DEB package version and is used verbatim as the tarball name and as
# the top-level directory, which is what OBS expects.
set -euo pipefail

VERSION="${1:?Usage: $0 <version> [--no-build] [--with-telemetry]  (e.g. $0 1.2.0~beta1)}"
shift || true
SKIP_BUILD=0
TELEMETRY=0
for arg in "$@"; do
  case "$arg" in
    --no-build) SKIP_BUILD=1 ;;
    --with-telemetry) TELEMETRY=1 ;;
    *) echo "ERROR: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

# The distro package must not carry a Sentry key: without one the binaries
# have nowhere to send diagnostics to.
if [ "$TELEMETRY" -eq 0 ]; then
  export SG_TELEMETRY_DISABLED=1
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE="$REPO_ROOT/build/linux/x64/release/bundle"
STAGE="$(mktemp -d)"
TOP="$STAGE/screenguard-$VERSION"
OUT="$REPO_ROOT/dist/screenguard-${VERSION}-source.tar.gz"

need() { command -v "$1" >/dev/null 2>&1 || { echo "ERROR: missing required tool: $1" >&2; exit 1; }; }
need tar

CC_BIN="cc"; command -v cc >/dev/null 2>&1 || CC_BIN="gcc"

cleanup() { rm -rf "$STAGE"; }
trap cleanup EXIT

mkdir -p "$TOP"

# ── 1. The prebuilt artifacts ────────────────────────────────────────────────
if [ "$SKIP_BUILD" -eq 0 ]; then
  need flutter; need dart

  # The Sentry key and endpoint are build-time defines, never source. A build
  # without them transmits nothing.
  # shellcheck disable=SC1091
  . "$REPO_ROOT/tools/telemetry-build.sh"
  sg_load_telemetry_config "$REPO_ROOT"

  echo "[source] building Flutter release bundle..."
  (cd "$REPO_ROOT" && flutter build linux --release "${SG_DART_DEFINES[@]}")

  echo "[source] compiling the Dart tracker daemon..."
  mkdir -p "$TOP/prebuilt"
  dart compile exe "$REPO_ROOT/bin/daemon.dart" -o "$TOP/prebuilt/screenguard-daemon"
else
  echo "[source] reusing the existing Flutter bundle (--no-build)"
  [ -d "$BUNDLE" ] || { echo "ERROR: $BUNDLE missing — build first or drop --no-build" >&2; exit 1; }
  mkdir -p "$TOP/prebuilt"
fi

if [ "$SKIP_BUILD" -eq 0 ]; then
  # The Flutter bundle is copied as-is except for the native helpers, which
  # the distro package compiles from src/ in its own %build.
  for entry in "$BUNDLE"/*; do
    name="$(basename "$entry")"
    case "$name" in
      screenguard-daemon) continue ;;   # already staged above
      digiwelld|digiwelld-session|digiwelld-usage|digiwelld-policy|digiwelld-store) continue ;;
      screenguard-killer|screenguard-notify|cinnamon_focus) continue ;;
      install.sh|migrate.sh) continue ;;  # the tarball ships its own tools/
    esac
    cp -a "$entry" "$TOP/prebuilt/"
  done
else
  cp -a "$BUNDLE/." "$TOP/prebuilt/"
  rm -f "$TOP/prebuilt"/digiwelld* "$TOP/prebuilt/screenguard-killer" \
        "$TOP/prebuilt/screenguard-notify" "$TOP/prebuilt/cinnamon_focus" \
        "$TOP/prebuilt/install.sh" "$TOP/prebuilt/migrate.sh"
  cp -a "$BUNDLE/screenguard-daemon" "$TOP/prebuilt/screenguard-daemon" 2>/dev/null || true
fi

[ -x "$TOP/prebuilt/screenguard" ] || { echo "ERROR: Flutter GUI missing from the bundle" >&2; exit 1; }
[ -x "$TOP/prebuilt/screenguard-daemon" ] || { echo "ERROR: screenguard-daemon missing" >&2; exit 1; }

# ── 2. The source tree ───────────────────────────────────────────────────────
echo "[source] staging the source tree..."
mkdir -p "$TOP/src" "$TOP/bin" "$TOP/tools" "$TOP/linux" "$TOP/extension" \
         "$TOP/packaging" "$TOP/lib" "$TOP/test" "$TOP/assets"

cp -a "$REPO_ROOT/src/." "$TOP/src/"
cp -a "$REPO_ROOT/bin/." "$TOP/bin/"
cp -a "$REPO_ROOT/lib/." "$TOP/lib/"
cp -a "$REPO_ROOT/test/." "$TOP/test/"
cp -a "$REPO_ROOT/assets/." "$TOP/assets/"
cp -a "$REPO_ROOT/extension/." "$TOP/extension/"
cp -a "$REPO_ROOT/linux/." "$TOP/linux/"
cp -a "$REPO_ROOT/tools/migrate.sh" "$TOP/tools/migrate.sh"
chmod +x "$TOP/tools/migrate.sh"
cp -a "$REPO_ROOT/packaging/org.screenguard.ScreenGuard.appdata.xml" "$TOP/packaging/"
cp -a "$REPO_ROOT/LICENSE" "$REPO_ROOT/README.md" \
      "$REPO_ROOT/pubspec.yaml" "$REPO_ROOT/pubspec.lock" \
      "$REPO_ROOT/analysis_options.yaml" "$TOP/"

# The Flutter build leftovers and the private build-time credentials must
# never travel in a source package.
rm -rf "$TOP/bin/__pycache__"
find "$TOP" -name '*.pyc' -delete 2>/dev/null || true
rm -f "$TOP/tools/sentry.env"

# ── 3. Pack ──────────────────────────────────────────────────────────────────
echo "[source] packing $OUT ..."
mkdir -p "$REPO_ROOT/dist"
tar --exclude='__pycache__' --exclude='*.pyc' \
    -czf "$OUT" -C "$STAGE" "screenguard-$VERSION"

echo "[source] contents (top level):"
tar -tzf "$OUT" | awk -F/ 'NF<=2' | head -n 30
echo "[source] size: $(du -h "$OUT" | cut -f1)"
echo "[source] done: $OUT"
echo "[source] upload this file to OBS (or your package repository) WITHOUT"
echo "[source] renaming it; the spec expects the exact filename above."
