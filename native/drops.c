// Files that other programs drop on Bungur's windows, on X11 and Wayland.
//
// The window library knows no drops, and the system tells only the connection that owns a window about them. So this
// file stands in front of three calls that the library makes to libxcb and libwayland-client, takes out what belongs
// to a drag, and passes on everything else unchanged. It all runs on the main thread, as the library does.
#define _GNU_SOURCE
#include "linux.h"
#include <dlfcn.h>
#include <fcntl.h>
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>
#include <xcb/xcb.h>

#define LIST "text/uri-list"
#define MOST (16u << 20)

// MARK: what waits for Blood

struct Event { struct Event *next; size_t len; char text[]; };
static struct Event *g_first;

static void put_json(FILE *f, const uint8_t *s, size_t n) {
    fputc('"', f);
    for (size_t i = 0; i < n; i++) {
        if (s[i] < 32 || s[i] == '"' || s[i] == '\\') fprintf(f, "\\u%04x", s[i]); else fputc(s[i], f);
    }
    fputc('"', f);
}

// Queues the files of a uri-list. `w` and `h` are the window's size in the units of `x` and `y`, or 0 for points.
static void push_drop(uint64_t win, double x, double y, double w, double h, const char *list, size_t len) {
    char *text = NULL;
    size_t size = 0;
    FILE *f = open_memstream(&text, &size);
    char *uri = malloc(len + 1);
    uint8_t *path = malloc(len + 1);
    int count = 0;
    if (f && uri && path) {
        // Whole numbers, because the decimal sign depends on the language.
        fprintf(f, "{\"e\":\"drop\",\"win\":%llu,\"x\":%ld,\"y\":%ld,\"w\":%ld,\"h\":%ld,\"paths\":[", (unsigned long long)win, (long)x, (long)y, (long)w, (long)h);
        for (size_t at = 0; at < len;) {
            size_t end = at;
            while (end < len && list[end] != '\n' && list[end] != '\r' && list[end] != 0) end++;
            memcpy(uri, list + at, end - at);
            uri[end - at] = 0;
            const int64_t n = bungur_linux_uri_path(uri, path, len + 1);
            if (n > 0) {
                if (count++) fputc(',', f);
                put_json(f, path, (size_t)n);
            }
            at = end + 1;
        }
        fputs("]}", f);
    }
    if (f && fclose(f) != 0) count = 0;
    struct Event *e = count ? malloc(sizeof *e + size) : NULL;
    if (e) {
        e->next = NULL;
        e->len = size;
        memcpy(e->text, text, size);
        struct Event **last = &g_first;
        while (*last) last = &(*last)->next;
        *last = e;
    }
    free(text);
    free(uri);
    free(path);
}

// MARK: windows

struct Window { uint64_t id; xcb_window_t x; struct wl_surface *surface; };
static struct Window *g_windows;
static size_t g_count;
// The window that the library made last, until Blood says which one it is.
static xcb_connection_t *g_x;
static xcb_window_t g_new_x;
static struct wl_surface *g_seen_surface, *g_new_surface;

static uint64_t id_of(xcb_window_t x, struct wl_surface *surface) {
    // From the newest, because numbers of closed windows are used again.
    for (size_t i = g_count; i-- > 0;) if ((x && g_windows[i].x == x) || (surface && g_windows[i].surface == surface)) return g_windows[i].id;
    return 0;
}

// MARK: X11

enum { AWARE, ENTER, POSITION, STATUS, LEAVE, DROP, FINISHED, SELECTION, TYPES, COPY, URIS, OURS, ATOMS };
static xcb_atom_t g_atoms[ATOMS];
static struct { xcb_window_t source; uint32_t version; bool files; int16_t x, y; } g_drag;

static void read_atoms(xcb_connection_t *c) {
    static const char *const names[ATOMS] = { "XdndAware", "XdndEnter", "XdndPosition", "XdndStatus", "XdndLeave", "XdndDrop", "XdndFinished",
                                              "XdndSelection", "XdndTypeList", "XdndActionCopy", LIST, "BUNGUR_DROP" };
    xcb_intern_atom_cookie_t asked[ATOMS];
    for (int i = 0; i < ATOMS; i++) asked[i] = xcb_intern_atom(c, 0, (uint16_t)strlen(names[i]), names[i]);
    for (int i = 0; i < ATOMS; i++) {
        xcb_intern_atom_reply_t *r = xcb_intern_atom_reply(c, asked[i], NULL);
        g_atoms[i] = r ? r->atom : XCB_ATOM_NONE;
        free(r);
    }
}

static void answer(xcb_connection_t *c, xcb_window_t from, int what, uint32_t b, uint32_t d, uint32_t e) {
    xcb_client_message_event_t m = { .response_type = XCB_CLIENT_MESSAGE, .format = 32, .window = g_drag.source, .type = g_atoms[what] };
    const uint32_t data[5] = { from, b, what == FINISHED ? d : 0, 0, e };
    memcpy(m.data.data32, data, sizeof data);
    xcb_send_event(c, 0, g_drag.source, XCB_EVENT_MASK_NO_EVENT, (const char *)&m);
    xcb_flush(c);
}

static void finish_x(xcb_connection_t *c, xcb_window_t w, bool taken) {
    answer(c, w, FINISHED, taken, taken ? g_atoms[COPY] : XCB_ATOM_NONE, 0);
    memset(&g_drag, 0, sizeof g_drag);
}

static bool offers_files(xcb_connection_t *c, const uint32_t *d) {
    if (!(d[1] & 1)) return d[2] == g_atoms[URIS] || d[3] == g_atoms[URIS] || d[4] == g_atoms[URIS];
    // More than three types are in a property of the source.
    xcb_get_property_reply_t *r = xcb_get_property_reply(c, xcb_get_property(c, 0, d[0], g_atoms[TYPES], XCB_ATOM_ATOM, 0, 4096), NULL);
    bool found = false;
    const xcb_atom_t *types = r && r->format == 32 ? xcb_get_property_value(r) : NULL;
    for (uint32_t i = 0; types && i < r->value_len; i++) if (types[i] == g_atoms[URIS]) found = true;
    free(r);
    return found;
}

static void take_files(xcb_connection_t *c, const xcb_selection_notify_event_t *n) {
    const uint64_t id = id_of(n->requestor, NULL);
    xcb_get_property_reply_t *r = n->property ? xcb_get_property_reply(c, xcb_get_property(c, 1, n->requestor, g_atoms[OURS], XCB_GET_PROPERTY_TYPE_ANY, 0, MOST / 4), NULL) : NULL;
    xcb_get_geometry_reply_t *size = xcb_get_geometry_reply(c, xcb_get_geometry(c, n->requestor), NULL);
    xcb_translate_coordinates_reply_t *at = size ? xcb_translate_coordinates_reply(c, xcb_translate_coordinates(c, size->root, n->requestor, g_drag.x, g_drag.y), NULL) : NULL;
    const bool taken = id && r && r->format == 8 && r->type == g_atoms[URIS] && at;
    if (taken) push_drop(id, at->dst_x, at->dst_y, size->width, size->height, xcb_get_property_value(r), (size_t)xcb_get_property_value_length(r));
    free(r);
    free(size);
    free(at);
    finish_x(c, n->requestor, taken);
}

// Handles what belongs to a drag; false for anything else.
static bool handle_x(xcb_connection_t *c, const xcb_generic_event_t *e) {
    const int kind = e->response_type & 127;
    if (kind == XCB_SELECTION_NOTIFY) {
        const xcb_selection_notify_event_t *n = (const void *)e;
        if (n->selection != g_atoms[SELECTION]) return false;
        if (g_drag.source) take_files(c, n);
        return true;
    }
    if (kind != XCB_CLIENT_MESSAGE) return false;
    const xcb_client_message_event_t *m = (const void *)e;
    const uint32_t *d = m->data.data32;
    if (m->format != 32 || m->type == XCB_ATOM_NONE) return false;
    if (m->type == g_atoms[ENTER]) {
        memset(&g_drag, 0, sizeof g_drag);
        g_drag.source = d[0];
        g_drag.version = d[1] >> 24;
        g_drag.files = offers_files(c, d);
    } else if (m->type == g_atoms[POSITION]) {
        if (d[0] != g_drag.source) return true;
        g_drag.x = (int16_t)(d[2] >> 16);
        g_drag.y = (int16_t)(d[2] & 0xffff);
        // Bit 1 takes the drop and bit 2 asks to hear of every move.
        answer(c, m->window, STATUS, g_drag.files ? 3 : 2, 0, g_drag.files ? g_atoms[COPY] : XCB_ATOM_NONE);
    } else if (m->type == g_atoms[LEAVE]) {
        if (d[0] == g_drag.source) memset(&g_drag, 0, sizeof g_drag);
    } else if (m->type == g_atoms[DROP]) {
        if (d[0] != g_drag.source) return true;
        if (!g_drag.files) { finish_x(c, m->window, false); return true; }
        xcb_convert_selection(c, m->window, g_atoms[SELECTION], g_atoms[URIS], g_atoms[OURS], g_drag.version >= 1 ? d[2] : XCB_CURRENT_TIME);
        xcb_flush(c);
    } else return false;
    return true;
}

xcb_generic_event_t *xcb_poll_for_event(xcb_connection_t *c) {
    static __typeof__(xcb_poll_for_event) *real;
    if (!real) real = (__typeof__(real))dlsym(RTLD_NEXT, "xcb_poll_for_event");
    xcb_generic_event_t *e;
    while ((e = real(c)) && c == g_x && g_atoms[AWARE] && handle_x(c, e)) free(e);
    return e;
}

xcb_void_cookie_t xcb_create_window_aux_checked(xcb_connection_t *c, uint8_t depth, xcb_window_t w, xcb_window_t parent, int16_t x, int16_t y, uint16_t width, uint16_t height,
                                                uint16_t border, uint16_t class, xcb_visualid_t visual, uint32_t mask, const xcb_create_window_value_list_t *values) {
    static __typeof__(xcb_create_window_aux_checked) *real;
    if (!real) real = (__typeof__(real))dlsym(RTLD_NEXT, "xcb_create_window_aux_checked");
    // Only what the input method or the clipboard needs is this small.
    if (width > 1 && height > 1) { g_x = c; g_new_x = w; }
    return real(c, depth, w, parent, x, y, width, height, border, class, visual, mask, values);
}

// MARK: Wayland

typedef int Listen(struct wl_proxy *, void (**)(void), void *);

static Listen *real_listen(void) {
    static Listen *real;
    if (!real) real = (Listen *)dlsym(RTLD_NEXT, "wl_proxy_add_listener");
    return real;
}

// The library's own listener, which goes on hearing of the clipboard.
static const struct wl_data_device_listener *g_device;
// An offer that may turn out to be the clipboard's or a drag's, and its types.
static struct { struct wl_data_offer *offer; char **types; size_t count; const struct wl_data_offer_listener *to; void *data; } g_offer;
static struct { struct wl_data_offer *offer; uint64_t win; wl_fixed_t x, y; } g_over;
// The files of a drop, while the other program writes them.
static struct { struct wl_data_offer *offer; uint64_t win; wl_fixed_t x, y; int fd; char *text; size_t len; time_t since; } g_in = { .fd = -1 };

static void forget_types(void) {
    for (size_t i = 0; i < g_offer.count; i++) free(g_offer.types[i]);
    free(g_offer.types);
    memset(&g_offer, 0, sizeof g_offer);
}

static void offer_type(void *data, struct wl_data_offer *offer, const char *type) {
    (void)data;
    if (offer != g_offer.offer) return;
    char **more = realloc(g_offer.types, (g_offer.count + 1) * sizeof *more);
    if (!more) return;
    g_offer.types = more;
    if ((more[g_offer.count] = strdup(type))) g_offer.count++;
}
static void offer_actions(void *data, struct wl_data_offer *offer, uint32_t actions) { (void)data; (void)offer; (void)actions; }
static const struct wl_data_offer_listener OFFER = { .offer = offer_type, .source_actions = offer_actions, .action = offer_actions };

static void device_offer(void *data, struct wl_data_device *device, struct wl_data_offer *offer) {
    (void)data; (void)device;
    forget_types();
    g_offer.offer = offer;
    real_listen()((struct wl_proxy *)offer, (void (**)(void))&OFFER, NULL);
}

static void device_selection(void *data, struct wl_data_device *device, struct wl_data_offer *offer) {
    if (offer && offer == g_offer.offer) {
        // The library hears of the offer now, and then of its types.
        g_device->data_offer(data, device, offer);
        for (size_t i = 0; g_offer.to && i < g_offer.count; i++) g_offer.to->offer(g_offer.data, offer, g_offer.types[i]);
        forget_types();
    }
    g_device->selection(data, device, offer);
}

static void drop_over(void) {
    if (g_over.offer) wl_data_offer_destroy(g_over.offer);
    memset(&g_over, 0, sizeof g_over);
}

static void device_enter(void *data, struct wl_data_device *device, uint32_t serial, struct wl_surface *surface, wl_fixed_t x, wl_fixed_t y, struct wl_data_offer *offer) {
    (void)data; (void)device;
    drop_over();
    if (!offer || offer != g_offer.offer) return;
    bool files = false;
    for (size_t i = 0; i < g_offer.count; i++) if (strcmp(g_offer.types[i], LIST) == 0) files = true;
    forget_types();
    g_over.offer = offer;
    g_over.win = files ? id_of(0, surface) : 0;
    g_over.x = x;
    g_over.y = y;
    wl_data_offer_accept(offer, serial, g_over.win ? LIST : NULL);
    if (g_over.win && wl_data_offer_get_version(offer) >= WL_DATA_OFFER_SET_ACTIONS_SINCE_VERSION)
        wl_data_offer_set_actions(offer, WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY, WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY);
}

static void device_leave(void *data, struct wl_data_device *device) { (void)data; (void)device; drop_over(); }

static void device_motion(void *data, struct wl_data_device *device, uint32_t time, wl_fixed_t x, wl_fixed_t y) {
    (void)data; (void)device; (void)time;
    g_over.x = x;
    g_over.y = y;
}

static void end_reading(bool whole) {
    if (g_in.fd < 0) return;
    if (whole) push_drop(g_in.win, wl_fixed_to_double(g_in.x), wl_fixed_to_double(g_in.y), 0, 0, g_in.text, g_in.len);
    close(g_in.fd);
    if (whole && wl_data_offer_get_version(g_in.offer) >= WL_DATA_OFFER_FINISH_SINCE_VERSION) wl_data_offer_finish(g_in.offer);
    wl_data_offer_destroy(g_in.offer);
    free(g_in.text);
    memset(&g_in, 0, sizeof g_in);
    g_in.fd = -1;
}

static time_t seconds(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec; }

static void device_drop(void *data, struct wl_data_device *device) {
    (void)data; (void)device;
    int ends[2];
    if (!g_over.win || pipe2(ends, O_CLOEXEC) != 0) { drop_over(); return; }
    end_reading(false);
    // Only this end must not wait; the other program may count on a pipe that does.
    fcntl(ends[0], F_SETFL, O_NONBLOCK);
    wl_data_offer_receive(g_over.offer, LIST, ends[1]);
    close(ends[1]);
    g_in.offer = g_over.offer;
    g_in.win = g_over.win;
    g_in.x = g_over.x;
    g_in.y = g_over.y;
    g_in.fd = ends[0];
    g_in.since = seconds();
    memset(&g_over, 0, sizeof g_over);
}

static void read_files(void) {
    while (g_in.fd >= 0) {
        char part[4096];
        const ssize_t n = read(g_in.fd, part, sizeof part);
        if (n > 0) {
            char *more = g_in.len + (size_t)n <= MOST ? realloc(g_in.text, g_in.len + (size_t)n) : NULL;
            if (!more) { end_reading(false); return; }
            memcpy(more + g_in.len, part, (size_t)n);
            g_in.text = more;
            g_in.len += (size_t)n;
        } else if (n == 0) end_reading(g_in.len > 0);
        else if (errno != EINTR) {
            if (errno != EAGAIN || seconds() - g_in.since > 5) end_reading(false);
            return;
        }
    }
}

int wl_proxy_add_listener(struct wl_proxy *proxy, void (**calls)(void), void *data) {
    static const struct wl_data_device_listener device = { .data_offer = device_offer, .enter = device_enter, .leave = device_leave, .motion = device_motion, .drop = device_drop, .selection = device_selection };
    if (g_offer.offer && proxy == (struct wl_proxy *)g_offer.offer) {
        g_offer.to = (const struct wl_data_offer_listener *)calls;
        g_offer.data = data;
        wl_proxy_set_user_data(proxy, data);
        return 0;
    }
    const char *kind = wl_proxy_get_class(proxy);
    if (strcmp(kind, "wl_surface") == 0) g_seen_surface = (struct wl_surface *)proxy;
    if (strcmp(kind, "xdg_toplevel") == 0) g_new_surface = g_seen_surface;
    if (strcmp(kind, "wl_data_device") == 0 && (!g_device || g_device == (const void *)calls)) {
        g_device = (const struct wl_data_device_listener *)calls;
        calls = (void (**)(void))&device;
    }
    return real_listen()(proxy, calls, data);
}

// MARK: for the rest of Bungur

void bungur_linux_window_made(uint64_t id) {
    if (!g_new_x && !g_new_surface) return;
    struct Window *more = realloc(g_windows, (g_count + 1) * sizeof *more);
    if (!more) return;
    g_windows = more;
    g_windows[g_count++] = (struct Window){ .id = id, .x = g_new_x, .surface = g_new_surface };
    if (g_new_x) {
        if (!g_atoms[AWARE]) read_atoms(g_x);
        const uint32_t version = 5;
        xcb_change_property(g_x, XCB_PROP_MODE_REPLACE, g_new_x, g_atoms[AWARE], XCB_ATOM_ATOM, 32, 1, &version);
        xcb_flush(g_x);
    }
    g_new_x = 0;
    g_new_surface = NULL;
}

int64_t bungur_linux_dropped(uint8_t *buf, size_t cap) {
    read_files();
    struct Event *e = g_first;
    if (!e) return 0;
    const size_t len = e->len;
    if (len <= cap) {
        memcpy(buf, e->text, len);
        g_first = e->next;
        free(e);
    }
    return (int64_t)len;
}
