/*
 * Canonical digiwelld daemon/IPC protocol compatibility version (`D-version`).
 *
 * Must stay in sync with `DVersion.value` in `lib/services/d_version.dart`
 * and the `D-version` section of `README.md`. Bump whenever digiwelld,
 * worker, or client IPC/schema contracts break compatibility.
 */
#ifndef SCREENGUARD_D_VERSION
#define SCREENGUARD_D_VERSION 1
#endif
