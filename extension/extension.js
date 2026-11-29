import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Shell from 'gi://Shell';

const DBusInterface = `
<node>
  <interface name="org.gnome.Shell.Extensions.ScreenGuard">
    <method name="GetActiveWindow">
      <arg type="s" direction="out" name="app"/>
      <arg type="s" direction="out" name="title"/>
      <arg type="i" direction="out" name="pid"/>
    </method>
    <method name="MinimizeActiveWindow">
      <arg type="b" direction="out" name="success"/>
    </method>
    <method name="CloseActiveWindow">
      <arg type="b" direction="out" name="success"/>
    </method>
    <method name="SwitchAwayFromActiveWindow">
      <arg type="b" direction="out" name="success"/>
    </method>
    <method name="CloseWindowByPid">
      <arg type="i" direction="in" name="pid"/>
      <arg type="b" direction="out" name="success"/>
    </method>
    <method name="ListAllWindows">
      <arg type="a(ssi)" direction="out" name="windows"/>
    </method>
  </interface>
</node>`;

// ── Caller authentication ───────────────────────────────────────────────────
//
// The extension exports a session-bus interface that can close windows.  The
// GUI and the tracker daemon reach it through `gdbus`, so the bus peer is
// that gdbus process — a program every application can start.  What cannot
// be faked is the *parent* of the gdbus process: ScreenGuard itself spawns
// it.  The check therefore resolves the sender's PID, reads its parent from
// /proc and accepts the call only when the parent is one of our own
// executables.
//
// If the caller cannot be determined at all (no /proc, an unexpected GJS
// version), the call is allowed and logged: a broken check must never turn
// the app-limit enforcement off.
const SCREENGUARD_EXECUTABLES = [
    'screenguard',            // the GUI
    'screenguard-daemon',     // the tracker daemon
    'digiwelld',              // the supervisor
    'digiwelld-session',      // the workers
    'digiwelld-usage',
    'digiwelld-policy',
    'digiwelld-store',
];

function _decode(bytes) {
    try {
        return new TextDecoder('utf-8').decode(bytes);
    } catch (e) {
        return String.fromCharCode(...bytes);
    }
}

function _senderPid(invocation) {
    const sender = invocation.get_sender();
    if (!sender)
        return 0;
    // The bus call has to be asynchronous: a synchronous call on the session
    // bus from inside a method handler would block the very main loop that
    // has to deliver the reply.
    return new Promise((resolve) => {
        Gio.DBus.session.call(
            'org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
            'GetConnectionUnixProcessID',
            new GLib.Variant('(s)', [sender]),
            new GLib.VariantType('(u)'),
            Gio.DBusCallFlags.NONE, 1000, null,
            (source, result) => {
                try {
                    resolve(source.call_finish(result).deepUnpack()[0]);
                } catch (e) {
                    console.error(`[ScreenGuard] Could not resolve the D-Bus caller: ${e}`);
                    resolve(0);
                }
            });
    });
}

function _parentPid(pid) {
    const [ok, bytes] = GLib.file_get_contents(`/proc/${pid}/stat`);
    if (!ok)
        return 0;
    // The comm field may contain spaces and parentheses, so start after the
    // last ')': the fields that follow are state, ppid, ...
    const text = _decode(bytes);
    const close = text.lastIndexOf(')');
    if (close < 0)
        return 0;
    const fields = text.slice(close + 2).split(' ');
    const ppid = parseInt(fields[1], 10);
    return Number.isFinite(ppid) ? ppid : 0;
}

function _executableName(pid) {
    try {
        const target = GLib.file_read_link(`/proc/${pid}/exe`);
        const name = target.split('/').pop();
        // A running binary that was replaced on disk shows up as
        // "name (deleted)".
        return name.replace(' (deleted)', '');
    } catch (e) {
        return '';
    }
}

// Returns true when the caller is one of ours, false when it is not, and
// null when the caller cannot be identified.
async function _callerIsScreenGuard(invocation) {
    try {
        const pid = await _senderPid(invocation);
        if (!pid || pid <= 0)
            return null;
        const ppid = _parentPid(pid);
        if (!ppid || ppid <= 0)
            return null;
        const name = _executableName(ppid);
        if (!name)
            return null;
        return SCREENGUARD_EXECUTABLES.includes(name);
    } catch (e) {
        console.error(`[ScreenGuard] Caller check failed: ${e}`);
        return null;
    }
}

// ScreenGuard's own windows (the lockout screen, the focus block screen)
// must never be closed through this interface — that is what the app-limit
// enforcement is built on.
function _isScreenGuardWindow(win) {
    try {
        const tracker = Shell.WindowTracker.get_default();
        if (tracker) {
            const appObj = tracker.get_window_app(win);
            const id = appObj ? (appObj.get_id() || '') : '';
            if (id.toLowerCase().includes('screenguard'))
                return true;
        }
        const wmClass = (win.get_wm_class() || '').toLowerCase();
        if (wmClass.includes('screenguard'))
            return true;
    } catch (e) {
        // If the window cannot be identified, treat it as foreign: closing
        // an unknown window is the more dangerous mistake.
        return true;
    }
    return false;
}

export default class ScreenGuardExtension extends Extension {
    enable() {
        this._dbusImpl = Gio.DBusExportedObject.wrapJSObject(DBusInterface, this);
        try {
            this._dbusImpl.export(Gio.DBus.session, '/org/gnome/Shell/Extensions/ScreenGuard');
        } catch (e) {
            console.error(`[ScreenGuard] Failed to export DBus interface: ${e}`);
        }
    }

    disable() {
        if (this._dbusImpl) {
            this._dbusImpl.unexport();
            this._dbusImpl = null;
        }
    }

    // ── The guarded, window-changing operations ──────────────────────────────
    //
    // These use GJS' asynchronous D-Bus form ("<Method>Async"), because only
    // that form receives the D-Bus invocation — and with it the identity of
    // the caller.  The method has to send the reply itself.

    _replyBool(invocation, value) {
        try {
            invocation.return_value(new GLib.Variant('(b)', [value]));
        } catch (e) {
            console.error(`[ScreenGuard] Error sending the D-Bus reply: ${e}`);
        }
    }

    _guarded(invocation, operation) {
        _callerIsScreenGuard(invocation).then((allowed) => {
            if (allowed === false) {
                console.warn(`[ScreenGuard] Refused a window operation: the caller is not ScreenGuard`);
                this._replyBool(invocation, false);
                return;
            }
            if (allowed === null) {
                console.warn(`[ScreenGuard] The D-Bus caller could not be identified — allowing the call`);
            }

            let result = false;
            try {
                result = operation();
            } catch (e) {
                console.error(`[ScreenGuard] Error in a window operation: ${e}`);
            }
            this._replyBool(invocation, result);
        }).catch((e) => {
            console.error(`[ScreenGuard] Caller check failed: ${e}`);
            this._replyBool(invocation, false);
        });
    }

    MinimizeActiveWindowAsync(args, invocation, fdList) {
        this._guarded(invocation, () => this._minimizeActiveWindow());
    }

    CloseActiveWindowAsync(args, invocation, fdList) {
        this._guarded(invocation, () => this._closeActiveWindow());
    }

    SwitchAwayFromActiveWindowAsync(args, invocation, fdList) {
        this._guarded(invocation, () => this._switchAwayFromActiveWindow());
    }

    CloseWindowByPidAsync(args, invocation, fdList) {
        const targetPid = Array.isArray(args) && args.length ? args[0] : 0;
        this._guarded(invocation, () => this._closeWindowByPid(targetPid));
    }

    _minimizeActiveWindow() {
        try {
            const win = global.display.focus_window;
            if (win) {
                // Fullscreen windows (typical for games) ignore minimize()
                // unless they leave fullscreen first.
                try {
                    if (typeof win.is_fullscreen === 'function' && win.is_fullscreen()) {
                        win.unmake_fullscreen();
                    }
                } catch (e) {
                    console.error(`[ScreenGuard] Error leaving fullscreen: ${e}`);
                }
                win.minimize();
                // Report the real outcome so callers know if it worked.
                try {
                    if (typeof win.minimized !== 'undefined') {
                        return win.minimized === true;
                    }
                } catch (e) {
                    console.error(`[ScreenGuard] Error reading minimized state: ${e}`);
                }
                return true;
            }
        } catch (e) {
            console.error(`[ScreenGuard] Error in MinimizeActiveWindow: ${e}`);
        }
        return false;
    }

    _closeActiveWindow() {
        try {
            const win = global.display.focus_window;
            if (win) {
                // Never close ScreenGuard's own window — the lockout screen
                // is what enforces the limit in the first place.
                if (_isScreenGuardWindow(win)) {
                    console.warn(`[ScreenGuard] Refused to close ScreenGuard's own window`);
                    return false;
                }
                win.delete(global.get_current_time());
                return true;
            }
        } catch (e) {
            console.error(`[ScreenGuard] Error in CloseActiveWindow: ${e}`);
        }
        return false;
    }

    _switchAwayFromActiveWindow() {
        try {
            const focused = global.display.focus_window;
            const actors = global.get_window_actors ? global.get_window_actors() : [];
            const candidates = [];
            for (const actor of actors) {
                const win = actor.meta_window;
                if (!win) continue;
                if (focused && win === focused) continue;
                if (win.minimized) continue;
                if (win.is_skip_taskbar && win.is_skip_taskbar()) continue;
                candidates.push(win);
            }
            if (candidates.length === 0) return false;
            // Most recently used candidate first: a single Alt+Tab-like hop.
            const target = candidates[candidates.length - 1];
            target.activate(global.get_current_time());
            return true;
        } catch (e) {
            console.error(`[ScreenGuard] Error in SwitchAwayFromActiveWindow: ${e}`);
        }
        return false;
    }

    _closeWindowByPid(targetPid) {
        try {
            const actors = global.get_window_actors ? global.get_window_actors() : [];
            let closed = false;
            for (const actor of actors) {
                const win = actor.meta_window;
                if (!win) continue;
                if (win.get_pid() === targetPid) {
                    if (_isScreenGuardWindow(win)) {
                        console.warn(`[ScreenGuard] Refused to close ScreenGuard's own window`);
                        continue;
                    }
                    win.delete(global.get_current_time());
                    closed = true;
                }
            }
            return closed;
        } catch (e) {
            console.error(`[ScreenGuard] Error in CloseWindowByPid: ${e}`);
        }
        return false;
    }

    // ── The read-only operations ───────────────────────────────────────────

    GetActiveWindow() {
        try {
            const win = global.display.focus_window;
            if (!win) {
                return ['unknown', '', 0];
            }

            // Prefer Shell.WindowTracker — it resolves the *owning app* even for
            // transient/modal windows like Firefox's "Profile Manager" popup that
            // have an empty WM_CLASS. get_id() returns the .desktop app ID (e.g.
            // "firefox.desktop") which is a stable identifier.
            // IMPORTANT: never use appObj.get_name() — that returns the window
            // title string, which is exactly the bug we are fixing.
            let app = '';
            const tracker = Shell.WindowTracker.get_default();
            if (tracker) {
                const appObj = tracker.get_window_app(win);
                if (appObj) {
                    app = appObj.get_id() || '';
                    // get_id() returns e.g. "firefox.desktop" — strip the suffix.
                    if (app.endsWith('.desktop')) {
                        app = app.slice(0, -8);
                    }
                }
            }

            // Fallback: use WM_CLASS if the tracker gave us nothing usable.
            // NOTE: windows matching no .desktop file (e.g. Proton/Steam
            // games) get a synthetic `window:<N>` tracker id — useless for
            // tracking, so those fall through to WM_CLASS as well.
            if (!app || app.startsWith('window:')) {
                app = win.get_wm_class() || win.get_gtk_application_id() || '';
            }
            const title = win.get_title() || '';
            const pid = win.get_pid() || 0;

            return [app.toLowerCase(), title, pid];
        } catch (e) {
            console.error(`[ScreenGuard] Error in GetActiveWindow: ${e}`);
            return ['unknown', '', 0];
        }
    }

    ListAllWindows() {
        try {
            const tracker = Shell.WindowTracker.get_default();
            const actors = global.get_window_actors ? global.get_window_actors() : [];
            const result = [];
            for (const actor of actors) {
                const win = actor.meta_window;
                if (!win) continue;

                // Same logic as GetActiveWindow: prefer tracker app ID,
                // but ignore synthetic `window:<N>` ids (unmatched windows).
                let app = '';
                if (tracker) {
                    const appObj = tracker.get_window_app(win);
                    if (appObj) {
                        app = appObj.get_id() || '';
                        if (app.endsWith('.desktop')) {
                            app = app.slice(0, -8);
                        }
                    }
                }
                if (!app || app.startsWith('window:')) {
                    app = win.get_wm_class() || win.get_gtk_application_id() || '';
                }

                const title = win.get_title() || '';
                const pid = win.get_pid() || 0;
                result.push([app.toLowerCase(), title, pid]);
            }
            return result;
        } catch (e) {
            console.error(`[ScreenGuard] Error in ListAllWindows: ${e}`);
            return [];
        }
    }
}
