/*
 * screenguard-notify — standalone, high-reliability desktop notification utility.
 *
 * Connects directly to the Freedesktop Notifications D-Bus interface
 * (org.freedesktop.Notifications) via GDBus.
 *
 * Features:
 *   - Automatic D-Bus session bus detection (handles systemd services,
 *     headless launches, and missing DBUS_SESSION_BUS_ADDRESS env vars).
 *   - Native D-Bus call to org.freedesktop.Notifications.Notify.
 *   - Does NOT emit broken vendor hints (e.g. desktop-entry which causes
 *     GNOME Shell to destroy notifications immediately upon sender exit).
 *   - Supports urgency, icons, sound playback, custom timeout, and categories.
 *   - Fallback to notify-send / console logging if D-Bus is temporarily unreachable.
 *
 * Build:
 *   cc -O2 -Wall -Wextra $(pkg-config --cflags --libs gio-2.0) -o screenguard-notify src/notify.c
 */

#define _POSIX_C_SOURCE 200809L
#include <gio/gio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <errno.h>

#define DEFAULT_APP_NAME "ScreenGuard"
#define DEFAULT_TIMEOUT_MS 5000

static void print_usage(const char *prog) {
    fprintf(stderr,
        "Usage: %s [OPTIONS] <TITLE> [BODY]\n"
        "\n"
        "Options:\n"
        "  -t, --title <TEXT>        Notification title / summary\n"
        "  -b, --body <TEXT>         Notification body text\n"
        "  -i, --icon <ICON>         Icon name or path (default: 'screenguard' or 'dialog-information')\n"
        "  -u, --urgency <LEVEL>     Urgency: low (0), normal (1), critical (2) [default: normal]\n"
        "  -e, --expire <MS>         Timeout in milliseconds (default: 5000; 0 = sticky)\n"
        "  -k, --category <CAT>      Notification category (e.g. 'im.received', 'presence')\n"
        "  -s, --sound <PATH>        Sound file path to play asynchronously\n"
        "  -r, --replace-id <ID>     Replace existing notification by ID\n"
        "  -l, --action-label <TEXT> Click action label (default: 'Open')\n"
        "  -c, --action-cmd <CMD>    Shell command to run when notification is clicked\n"
        "  -v, --verbose             Print debug info to stderr\n"
        "  -h, --help                Show this help message\n",
        prog);
}

static void ensure_session_bus_env(void) {
    if (!getenv("DBUS_SESSION_BUS_ADDRESS")) {
        char bus_path[256];
        const char *runtime_dir = getenv("XDG_RUNTIME_DIR");
        if (runtime_dir && runtime_dir[0] != '\0') {
            snprintf(bus_path, sizeof(bus_path), "unix:path=%s/bus", runtime_dir);
        } else {
            snprintf(bus_path, sizeof(bus_path), "unix:path=/run/user/%d/bus", (int)getuid());
        }
        setenv("DBUS_SESSION_BUS_ADDRESS", bus_path, 0);
    }
}

static void play_sound_async(const char *sound_path) {
    if (!sound_path || sound_path[0] == '\0' || access(sound_path, R_OK) != 0) {
        return;
    }

    pid_t pid = fork();
    if (pid == 0) {
        // Child process: attempt to play using system audio players in order
        // Detach standard streams to prevent blocking
        int null_fd = open("/dev/null", O_RDWR);
        if (null_fd >= 0) {
            dup2(null_fd, STDIN_FILENO);
            dup2(null_fd, STDOUT_FILENO);
            dup2(null_fd, STDERR_FILENO);
            close(null_fd);
        }

        // 1. PipeWire pw-cat (standard on Fedora / modern Linux)
        execlp("pw-cat", "pw-cat", "-p", sound_path, (char *)NULL);
        // 2. PulseAudio paplay
        execlp("paplay", "paplay", sound_path, (char *)NULL);
        // 3. libcanberra canberra-gtk-play
        execlp("canberra-gtk-play", "canberra-gtk-play", "-f", sound_path, (char *)NULL);
        // 4. ALSA aplay
        execlp("aplay", "aplay", "-q", sound_path, (char *)NULL);
        // 5. mpv
        execlp("mpv", "mpv", "--no-video", "--really-quiet", sound_path, (char *)NULL);

        _exit(1);
    }
}

static const char *resolve_default_icon(void) {
    // Check if the installed SVG icon exists
    if (access("/usr/share/icons/hicolor/scalable/apps/screenguard.svg", R_OK) == 0) {
        return "screenguard";
    }
    char user_icon[512];
    const char *home = getenv("HOME");
    if (home) {
        snprintf(user_icon, sizeof(user_icon), "%s/.local/share/icons/hicolor/scalable/apps/screenguard.svg", home);
        if (access(user_icon, R_OK) == 0) {
            return "screenguard";
        }
    }
    return "dialog-information";
}

typedef struct {
    guint32 nid;
    const char *action_cmd;
    GMainLoop *loop;
} notify_watch_ctx;

static void on_action_invoked(GDBusConnection *conn,
                              const gchar *sender_name,
                              const gchar *object_path,
                              const gchar *interface_name,
                              const gchar *signal_name,
                              GVariant *parameters,
                              gpointer user_data) {
    (void)conn; (void)sender_name; (void)object_path;
    (void)interface_name; (void)signal_name;
    notify_watch_ctx *ctx = (notify_watch_ctx *)user_data;
    guint32 id = 0;
    const gchar *key = NULL;
    g_variant_get(parameters, "(u&s)", &id, &key);
    if (id == ctx->nid && ctx->action_cmd && ctx->action_cmd[0]) {
        pid_t pid = fork();
        if (pid == 0) {
            setsid();
            execl("/bin/sh", "sh", "-c", ctx->action_cmd, (char *)NULL);
            _exit(127);
        }
        g_main_loop_quit(ctx->loop);
    }
}

static void on_notification_closed(GDBusConnection *conn,
                                   const gchar *sender_name,
                                   const gchar *object_path,
                                   const gchar *interface_name,
                                   const gchar *signal_name,
                                   GVariant *parameters,
                                   gpointer user_data) {
    (void)conn; (void)sender_name; (void)object_path;
    (void)interface_name; (void)signal_name;
    notify_watch_ctx *ctx = (notify_watch_ctx *)user_data;
    guint32 id = 0;
    guint32 reason = 0;
    g_variant_get(parameters, "(uu)", &id, &reason);
    if (id == ctx->nid) {
        g_main_loop_quit(ctx->loop);
    }
}

static gboolean on_watch_timeout(gpointer user_data) {
    notify_watch_ctx *ctx = (notify_watch_ctx *)user_data;
    g_main_loop_quit(ctx->loop);
    return G_SOURCE_REMOVE;
}

int main(int argc, char **argv) {
    const char *title = NULL;
    const char *body = "";
    const char *icon = NULL;
    const char *sound = NULL;
    const char *category = NULL;
    const char *action_label = "Open";
    const char *action_cmd = NULL;
    int urgency = 1; // 0=low, 1=normal, 2=critical
    int expire_ms = DEFAULT_TIMEOUT_MS;
    guint32 replace_id = 0;
    int verbose = 0;

    // Argument parsing
    int pos_idx = 0;
    for (int i = 1; i < argc; i++) {
        const char *arg = argv[i];
        if (strcmp(arg, "-h") == 0 || strcmp(arg, "--help") == 0) {
            print_usage(argv[0]);
            return 0;
        } else if (strcmp(arg, "-v") == 0 || strcmp(arg, "--verbose") == 0) {
            verbose = 1;
        } else if ((strcmp(arg, "-t") == 0 || strcmp(arg, "--title") == 0) && i + 1 < argc) {
            title = argv[++i];
        } else if ((strcmp(arg, "-b") == 0 || strcmp(arg, "--body") == 0) && i + 1 < argc) {
            body = argv[++i];
        } else if ((strcmp(arg, "-i") == 0 || strcmp(arg, "--icon") == 0) && i + 1 < argc) {
            icon = argv[++i];
        } else if ((strcmp(arg, "-s") == 0 || strcmp(arg, "--sound") == 0) && i + 1 < argc) {
            sound = argv[++i];
        } else if ((strcmp(arg, "-k") == 0 || strcmp(arg, "--category") == 0) && i + 1 < argc) {
            category = argv[++i];
        } else if ((strcmp(arg, "-l") == 0 || strcmp(arg, "--action-label") == 0) && i + 1 < argc) {
            action_label = argv[++i];
        } else if ((strcmp(arg, "-c") == 0 || strcmp(arg, "--action-cmd") == 0) && i + 1 < argc) {
            action_cmd = argv[++i];
        } else if ((strcmp(arg, "-e") == 0 || strcmp(arg, "--expire") == 0) && i + 1 < argc) {
            expire_ms = atoi(argv[++i]);
        } else if ((strcmp(arg, "-r") == 0 || strcmp(arg, "--replace-id") == 0) && i + 1 < argc) {
            replace_id = (guint32)strtoul(argv[++i], NULL, 10);
        } else if ((strcmp(arg, "-u") == 0 || strcmp(arg, "--urgency") == 0) && i + 1 < argc) {
            const char *u = argv[++i];
            if (strcmp(u, "low") == 0 || strcmp(u, "0") == 0) urgency = 0;
            else if (strcmp(u, "critical") == 0 || strcmp(u, "2") == 0) urgency = 2;
            else urgency = 1;
        } else if (arg[0] != '-') {
            if (pos_idx == 0 && !title) {
                title = arg;
                pos_idx++;
            } else if (pos_idx == 1 && (!body || body[0] == '\0')) {
                body = arg;
                pos_idx++;
            }
        }
    }

    if (!title || title[0] == '\0') {
        fprintf(stderr, "Error: Notification title is required.\n");
        print_usage(argv[0]);
        return 1;
    }

    if (!icon || icon[0] == '\0') {
        icon = (urgency == 2) ? "dialog-warning" : resolve_default_icon();
    }

    if (sound && sound[0] != '\0') {
        play_sound_async(sound);
    }

    ensure_session_bus_env();

    int watch_pipe[2] = {-1, -1};
    int has_action = (action_cmd && action_cmd[0] != '\0');
    if (has_action) {
        if (pipe(watch_pipe) == 0) {
            pid_t wpid = fork();
            if (wpid > 0) {
                /* Parent waits briefly until child confirms Notify succeeded, then exits. */
                close(watch_pipe[1]);
                char status = '0';
                ssize_t n = read(watch_pipe[0], &status, 1);
                close(watch_pipe[0]);
                return (n == 1 && status == '1') ? 0 : 1;
            }
            if (wpid == 0) {
                close(watch_pipe[0]);
                setsid();
            } else {
                close(watch_pipe[0]);
                close(watch_pipe[1]);
                watch_pipe[0] = watch_pipe[1] = -1;
                has_action = 0;
            }
        } else {
            has_action = 0;
        }
    }

    GError *error = NULL;
    GDBusConnection *conn = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &error);
    if (!conn) {
        if (verbose) {
            fprintf(stderr, "[screenguard-notify] Warning: cannot connect to D-Bus session bus: %s\n",
                    error ? error->message : "unknown");
        }
        g_clear_error(&error);
        if (watch_pipe[1] >= 0) {
            char fail = '0';
            (void)write(watch_pipe[1], &fail, 1);
            close(watch_pipe[1]);
        }

        // Fallback to notify-send if D-Bus GIO connection failed
        pid_t fb = fork();
        if (fb == 0) {
            char u_str[16];
            snprintf(u_str, sizeof(u_str), "%s", urgency == 2 ? "critical" : (urgency == 0 ? "low" : "normal"));
            execlp("notify-send", "notify-send", title, body, "-u", u_str, "-i", icon, "-a", DEFAULT_APP_NAME, (char *)NULL);
            _exit(1);
        }
        waitpid(fb, NULL, 0);
        return 0;
    }

    // Prepare hints dictionary
    GVariantBuilder hints_builder;
    g_variant_builder_init(&hints_builder, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&hints_builder, "{sv}", "urgency", g_variant_new_byte((guchar)urgency));
    if (category && category[0] != '\0') {
        g_variant_builder_add(&hints_builder, "{sv}", "category", g_variant_new_string(category));
    }

    // NOTE: We intentionally DO NOT set 'desktop-entry' hint!
    // In GNOME Shell's notification daemon (notificationDaemon.js), associating
    // an app with a transient CLI sender causes GNOME to destroy the notification
    // immediately when the CLI process disconnects from D-Bus (_onNameVanished).

    GVariantBuilder actions_builder;
    g_variant_builder_init(&actions_builder, G_VARIANT_TYPE("as"));
    if (has_action) {
        g_variant_builder_add(&actions_builder, "s", "default");
        g_variant_builder_add(&actions_builder, "s",
                              (action_label && action_label[0]) ? action_label : "Open");
    }

    notify_watch_ctx wctx = { .nid = 0, .action_cmd = action_cmd, .loop = NULL };
    guint sub_action = 0;
    guint sub_closed = 0;
    if (has_action) {
        wctx.loop = g_main_loop_new(NULL, FALSE);
        sub_action = g_dbus_connection_signal_subscribe(
            conn,
            "org.freedesktop.Notifications",
            "org.freedesktop.Notifications",
            "ActionInvoked",
            "/org/freedesktop/Notifications",
            NULL,
            G_DBUS_SIGNAL_FLAGS_NONE,
            on_action_invoked,
            &wctx,
            NULL);
        sub_closed = g_dbus_connection_signal_subscribe(
            conn,
            "org.freedesktop.Notifications",
            "org.freedesktop.Notifications",
            "NotificationClosed",
            "/org/freedesktop/Notifications",
            NULL,
            G_DBUS_SIGNAL_FLAGS_NONE,
            on_notification_closed,
            &wctx,
            NULL);
    }

    GVariant *params = g_variant_new(
        "(susssasa{sv}i)",
        DEFAULT_APP_NAME,          // app_name
        replace_id,                // replaces_id
        icon,                      // app_icon
        title,                     // summary
        body,                      // body
        &actions_builder,          // actions
        &hints_builder,            // hints
        (gint32)expire_ms          // expire_timeout
    );

    GVariant *res = g_dbus_connection_call_sync(
        conn,
        "org.freedesktop.Notifications",
        "/org/freedesktop/Notifications",
        "org.freedesktop.Notifications",
        "Notify",
        params,
        G_VARIANT_TYPE("(u)"),
        G_DBUS_CALL_FLAGS_NONE,
        5000,
        NULL,
        &error
    );

    if (!res) {
        if (verbose) {
            fprintf(stderr, "[screenguard-notify] D-Bus Notify call failed: %s\n",
                    error ? error->message : "unknown");
        }
        g_clear_error(&error);
        if (watch_pipe[1] >= 0) {
            char fail = '0';
            (void)write(watch_pipe[1], &fail, 1);
            close(watch_pipe[1]);
        }
        if (sub_action) g_dbus_connection_signal_unsubscribe(conn, sub_action);
        if (sub_closed) g_dbus_connection_signal_unsubscribe(conn, sub_closed);
        if (wctx.loop) g_main_loop_unref(wctx.loop);
        g_object_unref(conn);
        return 1;
    }

    guint32 nid = 0;
    g_variant_get(res, "(u)", &nid);
    if (verbose) {
        printf("ID: %u\n", nid);
    }
    g_variant_unref(res);

    if (has_action) {
        wctx.nid = nid;
        if (watch_pipe[1] >= 0) {
            char ok = '1';
            (void)write(watch_pipe[1], &ok, 1);
            close(watch_pipe[1]);
        }
        int null_fd = open("/dev/null", O_RDWR);
        if (null_fd >= 0) {
            dup2(null_fd, STDIN_FILENO);
            dup2(null_fd, STDOUT_FILENO);
            dup2(null_fd, STDERR_FILENO);
            close(null_fd);
        }
        g_timeout_add_seconds(3600, on_watch_timeout, &wctx);
        g_main_loop_run(wctx.loop);
        if (sub_action) g_dbus_connection_signal_unsubscribe(conn, sub_action);
        if (sub_closed) g_dbus_connection_signal_unsubscribe(conn, sub_closed);
        g_main_loop_unref(wctx.loop);
    }

    g_object_unref(conn);
    return 0;
}
