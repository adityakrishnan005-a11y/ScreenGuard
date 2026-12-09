/*
 * app_categories.h - Linux .desktop + fallback category classifier for
 * digiwelld-usage.
 *
 * Scans standard FreeDesktop application directories (system, user, Flatpak
 * exports) to map app IDs / StartupWMClass values to Digital Wellbeing-style
 * categories using the XDG `Categories=` field, with static fallbacks for
 * Proton/Steam games, Chrome PWAs, terminals, browsers, and common Linux tools.
 */
#ifndef SCREENGUARD_APP_CATEGORIES_H
#define SCREENGUARD_APP_CATEGORIES_H

#include <ctype.h>
#include <dirent.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define APP_CAT_COUNT 8

static const char *const APP_CAT_NAMES[APP_CAT_COUNT] = {
    "Productivity & Work",
    "Browsers & Web",
    "Communication & Social",
    "Media & Entertainment",
    "Games",
    "Reading & Reference",
    "Utilities & System",
    "Other",
};

enum {
    CAT_PRODUCTIVITY = 0,
    CAT_BROWSERS     = 1,
    CAT_COMM         = 2,
    CAT_MEDIA        = 3,
    CAT_GAMES        = 4,
    CAT_READING      = 5,
    CAT_UTILITIES    = 6,
    CAT_OTHER        = 7
};

#define MAX_CAT_MAP 2048

typedef struct {
    char key[160];
    int  cat;
} app_cat_entry;

static app_cat_entry g_cat_map[MAX_CAT_MAP];
static int           g_cat_map_count = 0;
static time_t        g_cat_loaded_at = 0;

static void cat_str_lower(const char *src, char *dst, size_t cap) {
    if (!src || !cap) return;
    size_t i = 0;
    for (; src[i] && i + 1 < cap; i++) {
        dst[i] = (char)tolower((unsigned char)src[i]);
    }
    dst[i] = '\0';
}

static int cat_token_eq(const char *tok, const char *lit) {
    return strcmp(tok, lit) == 0;
}

static int cat_contains(const char *hay, const char *needle) {
    return strstr(hay, needle) != NULL;
}

/* Map an XDG Categories= line (e.g. "Network;WebBrowser;") to an index.
 * Returns -1 when no known category token matches. */
static int cat_from_xdg_line(const char *raw_cats) {
    char buf[512];
    cat_str_lower(raw_cats, buf, sizeof buf);

    /* Priority buckets prevent generic tags like "Network" or "Utility"
     * from shadowing specific ones like "WebBrowser" or "Office". */
    int has_game = 0, has_browser = 0, has_comm = 0, has_media = 0;
    int has_reading = 0, has_prod = 0, has_util = 0;

    char *p = buf;
    while (*p) {
        char *sep = strchr(p, ';');
        if (sep) *sep = '\0';
        while (*p == ' ' || *p == '\t') p++;

        if (*p) {
            if (cat_token_eq(p, "game") || cat_token_eq(p, "arcade") ||
                cat_token_eq(p, "strategygame") || cat_token_eq(p, "roleplaying") ||
                cat_token_eq(p, "shooter") || cat_token_eq(p, "sportsgame") ||
                cat_token_eq(p, "simulation") || cat_token_eq(p, "adventuregame")) {
                has_game = 1;
            } else if (cat_token_eq(p, "webbrowser")) {
                has_browser = 1;
            } else if (cat_token_eq(p, "instantmessaging") ||
                       cat_token_eq(p, "chat") || cat_token_eq(p, "email") ||
                       cat_token_eq(p, "telephony") ||
                       cat_token_eq(p, "videoconference") ||
                       cat_token_eq(p, "ircclient")) {
                has_comm = 1;
            } else if (cat_token_eq(p, "audiovideo") ||
                       cat_token_eq(p, "audio") || cat_token_eq(p, "video") ||
                       cat_token_eq(p, "music") || cat_token_eq(p, "player") ||
                       cat_token_eq(p, "tv") || cat_token_eq(p, "recorder")) {
                has_media = 1;
            } else if (cat_token_eq(p, "viewer") || cat_token_eq(p, "book") ||
                       cat_token_eq(p, "news") || cat_token_eq(p, "dictionary") ||
                       cat_token_eq(p, "literature") || cat_token_eq(p, "feed")) {
                has_reading = 1;
            } else if (cat_token_eq(p, "development") ||
                       cat_token_eq(p, "ide") || cat_token_eq(p, "office") ||
                       cat_token_eq(p, "terminalemulator") ||
                       cat_token_eq(p, "projectmanagement") ||
                       cat_token_eq(p, "calendar") ||
                       cat_token_eq(p, "education") ||
                       cat_token_eq(p, "science") ||
                       cat_token_eq(p, "publishing") ||
                       cat_token_eq(p, "spreadsheet") ||
                       cat_token_eq(p, "wordprocessor") ||
                       cat_token_eq(p, "presentation") ||
                       cat_token_eq(p, "texteditor") ||
                       cat_token_eq(p, "graphics") ||
                       cat_token_eq(p, "2dgraphics") ||
                       cat_token_eq(p, "3dgraphics") ||
                       cat_token_eq(p, "vectorgraphics") ||
                       cat_token_eq(p, "rastergraphics") ||
                       cat_token_eq(p, "photography") ||
                       cat_token_eq(p, "engineering")) {
                has_prod = 1;
            } else if (cat_token_eq(p, "system") ||
                       cat_token_eq(p, "utility") ||
                       cat_token_eq(p, "settings") ||
                       cat_token_eq(p, "filemanager") ||
                       cat_token_eq(p, "monitor") ||
                       cat_token_eq(p, "packagemanager") ||
                       cat_token_eq(p, "emulator") ||
                       cat_token_eq(p, "security") ||
                       cat_token_eq(p, "accessibility") ||
                       cat_token_eq(p, "network")) {
                has_util = 1;
            }
        }

        if (!sep) break;
        p = sep + 1;
    }

    if (has_game) return CAT_GAMES;
    if (has_browser) return CAT_BROWSERS;
    if (has_comm) return CAT_COMM;
    if (has_media) return CAT_MEDIA;
    if (has_reading) return CAT_READING;
    if (has_prod) return CAT_PRODUCTIVITY;
    if (has_util) return CAT_UTILITIES;
    return -1;
}

static void cat_map_put(const char *key, int cat) {
    if (!key || !*key || cat < 0 || cat >= APP_CAT_COUNT) return;
    for (int i = 0; i < g_cat_map_count; i++) {
        if (strcmp(g_cat_map[i].key, key) == 0) return;
    }
    if (g_cat_map_count >= MAX_CAT_MAP) return;
    snprintf(g_cat_map[g_cat_map_count].key,
             sizeof g_cat_map[g_cat_map_count].key, "%s", key);
    g_cat_map[g_cat_map_count].cat = cat;
    g_cat_map_count++;
}

static void cat_scan_desktop_file(const char *path, const char *base_lower) {
    FILE *fp = fopen(path, "r");
    if (!fp) return;

    char line[1024];
    char wm_class[160] = "";
    char cats[512] = "";
    int in_main = 0;
    int skip = 0;

    while (fgets(line, sizeof line, fp)) {
        size_t len = strlen(line);
        while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
            line[--len] = '\0';
        }
        char *s = line;
        while (*s == ' ' || *s == '\t') s++;
        if (!*s || *s == '#') continue;

        if (*s == '[') {
            in_main = (strcmp(s, "[Desktop Entry]") == 0);
            continue;
        }
        if (!in_main) continue;

        if (strncmp(s, "Categories=", 11) == 0) {
            snprintf(cats, sizeof cats, "%s", s + 11);
        } else if (strncmp(s, "StartupWMClass=", 15) == 0) {
            cat_str_lower(s + 15, wm_class, sizeof wm_class);
        } else if (strcmp(s, "NoDisplay=true") == 0 ||
                   strcmp(s, "Hidden=true") == 0) {
            skip = 1;
            break;
        }
    }
    fclose(fp);

    if (skip || !cats[0]) return;
    int cat = cat_from_xdg_line(cats);
    if (cat < 0) return;

    if (wm_class[0]) cat_map_put(wm_class, cat);
    if (base_lower[0]) cat_map_put(base_lower, cat);
}

static void cat_scan_dir(const char *dir_path) {
    DIR *d = opendir(dir_path);
    if (!d) return;

    struct dirent *ent;
    char full[PATH_MAX];
    char base[160];

    while ((ent = readdir(d)) != NULL) {
        const char *name = ent->d_name;
        size_t nlen = strlen(name);
        if (nlen <= 8 || strcmp(name + nlen - 8, ".desktop") != 0) continue;
        if (snprintf(full, sizeof full, "%s/%s", dir_path, name) >=
            (int)sizeof full) {
            continue;
        }
        size_t blen = nlen - 8;
        if (blen >= sizeof base) blen = sizeof base - 1;
        char raw_base[160];
        memcpy(raw_base, name, blen);
        raw_base[blen] = '\0';
        cat_str_lower(raw_base, base, sizeof base);
        cat_scan_desktop_file(full, base);
    }
    closedir(d);
}

static void cat_ensure_loaded(void) {
    time_t now = time(NULL);
    if (g_cat_loaded_at != 0 && (now - g_cat_loaded_at) < 300) return;

    g_cat_map_count = 0;
    g_cat_loaded_at = now;

    const char *home = getenv("HOME");
    char dir[PATH_MAX];
    if (home && *home) {
        if (snprintf(dir, sizeof dir, "%s/.local/share/applications", home) <
            (int)sizeof dir) {
            cat_scan_dir(dir);
        }
        if (snprintf(dir, sizeof dir,
                     "%s/.local/share/flatpak/exports/share/applications",
                     home) < (int)sizeof dir) {
            cat_scan_dir(dir);
        }
    }
    cat_scan_dir("/usr/share/applications");
    cat_scan_dir("/var/lib/flatpak/exports/share/applications");
}

static int cat_fallback_classify(const char *key) {
    if (strncmp(key, "steam_app_", 10) == 0 ||
        strcmp(key, "steam") == 0 ||
        strcmp(key, "com.valvesoftware.steam") == 0 ||
        strcmp(key, "lutris") == 0 ||
        strcmp(key, "heroic") == 0 ||
        strcmp(key, "retroarch") == 0 ||
        cat_contains(key, "minecraft")) {
        return CAT_GAMES;
    }
    if (strncmp(key, "chrome-", 7) == 0 ||
        strcmp(key, "librewolf") == 0 ||
        strcmp(key, "firefox") == 0 ||
        strcmp(key, "org.mozilla.firefox") == 0 ||
        cat_contains(key, "chromium") ||
        cat_contains(key, "google-chrome") ||
        cat_contains(key, "brave") ||
        cat_contains(key, "vivaldi") ||
        strcmp(key, "zen") == 0 ||
        strcmp(key, "epiphany") == 0) {
        return CAT_BROWSERS;
    }
    if (cat_contains(key, "discord") ||
        cat_contains(key, "slack") ||
        cat_contains(key, "telegram") ||
        cat_contains(key, "signal") ||
        cat_contains(key, "delta") ||
        strcmp(key, "pidgin") == 0 ||
        strcmp(key, "thunderbird") == 0 ||
        cat_contains(key, "zoom") ||
        cat_contains(key, "teams")) {
        return CAT_COMM;
    }
    if (cat_contains(key, "spotify") ||
        strcmp(key, "vlc") == 0 ||
        strcmp(key, "mpv") == 0 ||
        strcmp(key, "obs") == 0 ||
        strcmp(key, "kodi") == 0 ||
        strcmp(key, "rhythmbox") == 0 ||
        cat_contains(key, "youtube")) {
        return CAT_MEDIA;
    }
    if (cat_contains(key, "okular") ||
        strcmp(key, "evince") == 0 ||
        strcmp(key, "calibre") == 0 ||
        strcmp(key, "foliate") == 0 ||
        strcmp(key, "zotero") == 0) {
        return CAT_READING;
    }
    if (strcmp(key, "code") == 0 ||
        strncmp(key, "code-", 5) == 0 ||
        cat_contains(key, "visualstudio") ||
        strcmp(key, "cursor") == 0 ||
        strcmp(key, "zed") == 0 ||
        cat_contains(key, "opencode") ||
        strcmp(key, "chatgpt") == 0 ||
        strcmp(key, "claude") == 0 ||
        cat_contains(key, "ptyxis") ||
        strcmp(key, "kitty") == 0 ||
        strcmp(key, "alacritty") == 0 ||
        strcmp(key, "wezterm") == 0 ||
        strcmp(key, "konsole") == 0 ||
        strcmp(key, "gnome-terminal") == 0 ||
        cat_contains(key, "jetbrains") ||
        cat_contains(key, "libreoffice") ||
        strcmp(key, "obsidian") == 0 ||
        strcmp(key, "notion") == 0) {
        return CAT_PRODUCTIVITY;
    }
    if (cat_contains(key, "nautilus") ||
        strcmp(key, "dolphin") == 0 ||
        strcmp(key, "thunar") == 0 ||
        strcmp(key, "virt-manager") == 0 ||
        cat_contains(key, "calculator") ||
        strcmp(key, "org.gnome.software") == 0 ||
        strcmp(key, "org.gnome.extensions") == 0 ||
        strncmp(key, "xdg-desktop-portal", 18) == 0 ||
        cat_contains(key, "gnome-control-center")) {
        return CAT_UTILITIES;
    }
    return CAT_OTHER;
}

static int app_category_index(const char *raw_app) {
    if (!raw_app || !*raw_app) return CAT_OTHER;
    cat_ensure_loaded();

    char key[160];
    cat_str_lower(raw_app, key, sizeof key);

    /* Explicit high-confidence fallbacks first (e.g. Steam games & PWAs),
     * then scanned .desktop Categories=, then general heuristics. */
    if (strncmp(key, "steam_app_", 10) == 0 ||
        strncmp(key, "chrome-", 7) == 0) {
        return cat_fallback_classify(key);
    }
    for (int i = 0; i < g_cat_map_count; i++) {
        if (strcmp(g_cat_map[i].key, key) == 0) {
            return g_cat_map[i].cat;
        }
    }
    return cat_fallback_classify(key);
}

#endif /* SCREENGUARD_APP_CATEGORIES_H */
