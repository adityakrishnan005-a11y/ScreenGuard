#!/bin/sh
# Post-install hook for the distro packages (nfpm / Arch).
#
# It deliberately does NOT enable or start the background daemon: background
# tracking is opt-in and starts only when the user allows it on the
# application's first-run screen.  What it does:
#
#   * reconciles shadowing user-level installs, so the packaged copy is the
#     single authority,
#   * applies the systemd preset, which keeps both user units disabled.
#
# The old hook (tools/enable_fedora_a11y.sh) enabled and started
# screenguard.service for every logged-in user and rewrote system-wide
# accessibility settings — that is exactly what the packaging review asked
# us to stop doing at install time.
set -u

if [ -x /usr/share/screenguard/migrate.sh ]; then
    /usr/share/screenguard/migrate.sh adopt-package >/dev/null 2>&1 || :
fi

# Apply the preset file: it says "disable", so both units stay off until the
# user opts in.
if command -v systemctl >/dev/null 2>&1; then
    systemctl --global preset digiwelld.service screenguard.service >/dev/null 2>&1 || :
fi

exit 0
