// Where there is no macOS, its app-level features answer "nothing to do".
#define _GNU_SOURCE
#include "linux.h"
#include <stddef.h>
#include <stdint.h>
#include <signal.h>
#include <string.h>
#include <stdlib.h>
#include <termios.h>
#include <time.h>

// SIGUSR2 asks for the settings to be read again; the signal only leaves a note.
static volatile sig_atomic_t g_reload;
static void on_signal(int n) { (void)n; g_reload = 1; }
// GNOME's Wayland session draws no title bar or window buttons for apps, and the window library has none of its
// own. GNOME does draw them for X11 windows, so there Bungur opens those.
static void prefer_framed_windows(void) {
    const char *desktop = getenv("XDG_CURRENT_DESKTOP");
    const char *x = getenv("DISPLAY");
    if (desktop && strstr(desktop, "GNOME") && x && *x) unsetenv("WAYLAND_DISPLAY");
}
void bungur_mac_start(void) {
    prefer_framed_windows();
    struct sigaction act = { .sa_handler = on_signal, .sa_flags = SA_RESTART };
    sigemptyset(&act.sa_mask);
    sigaction(SIGUSR2, &act, NULL);
}
int64_t bungur_mac_next(uint8_t *buf, size_t cap) {
    static const char event[] = "{\"e\":\"reload\"}";
    if (!g_reload || cap < sizeof event) return bungur_linux_dropped(buf, cap);
    g_reload = 0;
    memcpy(buf, event, sizeof event - 1);
    return (int64_t)(sizeof event - 1);
}
void bungur_mac_wake(void) {}
void bungur_mac_menu(const uint8_t *json, size_t len) { (void)json; (void)len; }
void bungur_mac_snapshot(const uint8_t *json, size_t len) { (void)json; (void)len; }
void bungur_mac_reply(uint64_t id, const uint8_t *json, size_t len) { (void)id; (void)json; (void)len; }
int32_t bungur_mac_secure(int32_t on) { (void)on; return 0; }
int64_t bungur_mac_apps(const uint8_t *path, size_t len, uint8_t *out, size_t cap) { (void)path; (void)len; (void)out; (void)cap; return 0; }
int32_t bungur_mac_decode(const uint8_t *data, size_t len, uint8_t *rgba, size_t cap, int32_t px) { (void)data; (void)len; (void)rgba; (void)cap; (void)px; return 0; }
int32_t bungur_mac_do(const uint8_t *op, size_t len) {
    char *name = strndup((const char *)op, len);
    int32_t done = 0;
    if (name) for (const char *const *w = (const char *const[]){ "zoom", "next-window", "previous-window", "show-hide", "activate", "cross", NULL }; *w; w++) if (strcmp(name, *w) == 0) done = bungur_linux_window(name);
    free(name);
    return done;
}
int32_t bungur_mac_state(void) { return 1; }
void bungur_mac_style(int32_t a, int32_t p3, int32_t bare, double w, double h) { (void)a; (void)p3; (void)bare; (void)w; (void)h; }

int64_t bungur_mac_tty(int32_t fd, uint8_t *out, size_t cap) {
    const char *name = fd < 0 ? NULL : ptsname(fd);
    size_t n = name ? strlen(name) : 0;
    if (n == 0 || n > cap) return 0;
    memcpy(out, name, n);
    return (int64_t)n;
}

int32_t bungur_mac_key(int32_t *out, size_t n) { (void)out; (void)n; return 0; }
int32_t bungur_mac_right_option(void) { return 0; }
int64_t bungur_mac_font_chars(const uint8_t *name, size_t name_len, int32_t *out, size_t cap) { (void)name; (void)name_len; (void)out; (void)cap; return 0; }
int64_t bungur_mac_folder(int32_t pid, uint8_t *out, size_t cap) { (void)pid; (void)out; (void)cap; return 0; }

int32_t bungur_mac_hides_input(int32_t fd) {
    struct termios t;
    if (fd < 0 || tcgetattr(fd, &t) != 0) return 0;
    return (t.c_lflag & ICANON) && !(t.c_lflag & ECHO);
}

void bungur_mac_popup(uint64_t id, double x, double y, const uint8_t *json, size_t len) { (void)id; (void)x; (void)y; (void)json; (void)len; }
void bungur_mac_tag(uint64_t id) { bungur_linux_window_made(id); }
int32_t bungur_mac_frame(uint64_t id, double *box, size_t n, int32_t set) { (void)id; (void)box; (void)n; (void)set; return 0; }
void bungur_mac_front(uint64_t id) { (void)id; }
void bungur_mac_hide_pointer(void) {}
void bungur_mac_sound(const uint8_t *path, size_t len, double volume) { (void)path; (void)len; (void)volume; }
void bungur_mac_blur(int32_t on) { (void)on; }
void bungur_mac_remain(uint64_t id) { (void)id; }
int32_t bungur_mac_area(int32_t which, double *box, size_t n) { (void)which; (void)box; (void)n; return 0; }
void bungur_mac_note_front(void) {}
void bungur_mac_slide(uint64_t id, int32_t edge, double seconds, int32_t show) { (void)id; (void)edge; (void)seconds; (void)show; }
int32_t bungur_mac_copy(const uint8_t *plain, size_t plain_len, const uint8_t *html, size_t html_len) { (void)plain; (void)plain_len; (void)html; (void)html_len; return 0; }
int64_t bungur_mac_fonts(uint8_t *out, size_t cap) { (void)out; (void)cap; return 0; }
int64_t bungur_mac_zone(int64_t seconds) {
    time_t t = (time_t)seconds;
    struct tm local;
    return localtime_r(&t, &local) ? local.tm_gmtoff : 0;
}
