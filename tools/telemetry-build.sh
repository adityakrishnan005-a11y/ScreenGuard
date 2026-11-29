#!/usr/bin/env bash
# Shared build-time configuration for the ScreenGuard release binaries.
#
# The Sentry key and endpoint are NOT in the source tree: a package manager
# that rebuilds ScreenGuard must never inherit the maintainer's credentials
# by accident. They are supplied here, at build time, from one of:
#
#   1. the environment (SCREENGUARD_SENTRY_KEY / SCREENGUARD_SENTRY_ENDPOINT)
#   2. tools/sentry.env in the repository (git-ignored, local only)
#
# A build with neither produces binaries that cannot transmit anything: the
# diagnostics toggle stays visible in the UI, but there is nowhere to send to.
#
# SG_TELEMETRY_DISABLED=1 forces such a build even when tools/sentry.env
# exists: the distro packaging build must never inherit the maintainer's
# credentials, and a package that carries a DSN would transmit data without
# the user knowing.
#
# Usage:  source tools/telemetry-build.sh
#         flutter build linux --release "${SG_DART_DEFINES[@]}"
#
# Sets:
#   SG_DART_DEFINES  — array of --dart-define flags (empty when unconfigured)

sg_load_telemetry_config() {
  local repo_root="${1:-$(pwd)}"
  SG_DART_DEFINES=()

  if [ "${SG_TELEMETRY_DISABLED:-0}" = "1" ]; then
    echo "[telemetry] disabled for this build — the binaries cannot transmit anything"
    return 0
  fi

  local env_file="$repo_root/tools/sentry.env"
  if [ -f "$env_file" ]; then
    # shellcheck disable=SC1090
    . "$env_file"
  fi

  local key="${SCREENGUARD_SENTRY_KEY:-}"
  local endpoint="${SCREENGUARD_SENTRY_ENDPOINT:-}"

  if [ -n "$key" ] && [ -n "$endpoint" ]; then
    SG_DART_DEFINES=(
      "--dart-define=SCREENGUARD_SENTRY_KEY=$key"
      "--dart-define=SCREENGUARD_SENTRY_ENDPOINT=$endpoint"
    )
    echo "[telemetry] diagnostics endpoint configured (build-time define)"
  else
    echo "[telemetry] no diagnostics endpoint configured — this build transmits nothing"
  fi
}
