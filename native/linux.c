// What Bungur asks of a Linux desktop besides its windows: the file dialog and the system-wide keys of
// xdg-desktop-portal, and the window manager on X11. On macOS these answer "nothing to do".
#define _GNU_SOURCE
#include "linux.h"
#include <string.h>

#ifndef __linux__

int64_t bungur_linux_pick(int32_t kind, const uint8_t *text, size_t len, uint8_t *out, size_t cap) {
    (void)kind; (void)text; (void)len; (void)out; (void)cap;
    return -1;
}
void bungur_linux_keys(const uint8_t *text, size_t len) { (void)text; (void)len; }
int32_t bungur_linux_pressed(void) { return 0; }

#else

#include "dbus.h"
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <xcb/xcb.h>

#define PORTAL "org.freedesktop.portal.Desktop"
#define PORTAL_PATH "/org/freedesktop/portal/desktop"
#define REQUEST "org.freedesktop.portal.Request"
#define KEYS "org.freedesktop.portal.GlobalShortcuts"
#define APP_ID "com.adetxt.bungur"

// MARK: D-Bus helpers

// A connection of its own, so that waiting on it disturbs nobody. NULL without a session bus.
static DBusConnection *connect_portal(void) {
    dbus_threads_init_default();
    DBusConnection *bus = dbus_bus_get_private(DBUS_BUS_SESSION, NULL);
    if (!bus) return NULL;
    dbus_connection_set_exit_on_disconnect(bus, FALSE);
    // Newer portals want to know which application a program outside a sandbox is; older ones refuse this.
    DBusMessage *m = dbus_message_new_method_call(PORTAL, PORTAL_PATH, "org.freedesktop.host.portal.Registry", "Register");
    if (m) {
        const char *id = APP_ID;
        DBusMessageIter it, options;
        dbus_message_iter_init_append(m, &it);
        dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &id);
        dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY, "{sv}", &options);
        dbus_message_iter_close_container(&it, &options);
        DBusMessage *r = dbus_connection_send_with_reply_and_block(bus, m, 5000, NULL);
        if (r) dbus_message_unref(r);
        dbus_message_unref(m);
    }
    return bus;
}

static void disconnect(DBusConnection *bus) {
    dbus_connection_close(bus);
    dbus_connection_unref(bus);
}

static void put_value(DBusMessageIter *dict, const char *key, const char *type, const void *value) {
    DBusMessageIter entry, variant;
    dbus_message_iter_open_container(dict, DBUS_TYPE_DICT_ENTRY, NULL, &entry);
    dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &key);
    dbus_message_iter_open_container(&entry, DBUS_TYPE_VARIANT, type, &variant);
    dbus_message_iter_append_basic(&variant, type[0], value);
    dbus_message_iter_close_container(&entry, &variant);
    dbus_message_iter_close_container(dict, &entry);
}

static void put_text(DBusMessageIter *dict, const char *key, const char *value) { put_value(dict, key, "s", &value); }

// A path goes as bytes with the zero at its end.
static void put_path(DBusMessageIter *dict, const char *key, const char *path) {
    DBusMessageIter entry, variant, bytes;
    dbus_message_iter_open_container(dict, DBUS_TYPE_DICT_ENTRY, NULL, &entry);
    dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &key);
    dbus_message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "ay", &variant);
    dbus_message_iter_open_container(&variant, DBUS_TYPE_ARRAY, "y", &bytes);
    dbus_message_iter_append_fixed_array(&bytes, DBUS_TYPE_BYTE, &path, (int)strlen(path) + 1);
    dbus_message_iter_close_container(&variant, &bytes);
    dbus_message_iter_close_container(&entry, &variant);
    dbus_message_iter_close_container(dict, &entry);
}

static void put_token(DBusMessageIter *options, const char *key) {
    static atomic_uint next;
    char token[64];
    snprintf(token, sizeof token, "bungur_%d_%u", (int)getpid(), atomic_fetch_add(&next, 1));
    put_text(options, key, token);
}

typedef bool (*Going)(uint32_t mine);

// Sends `m`, waits for the portal's Response to it and returns that message, or NULL.
// `*heard` says whether there was a portal to take the request at all.
static DBusMessage *ask(DBusConnection *bus, DBusMessage *m, Going going, uint32_t mine, bool *heard) {
    *heard = false;
    // The rule comes before the request, so that a quick answer is not missed.
    dbus_bus_add_match(bus, "type='signal',interface='" REQUEST "',member='Response'", NULL);
    DBusMessage *reply = dbus_connection_send_with_reply_and_block(bus, m, 10000, NULL);
    dbus_message_unref(m);
    if (!reply) return NULL;
    const char *path = NULL;
    char handle[256] = "";
    if (dbus_message_get_args(reply, NULL, DBUS_TYPE_OBJECT_PATH, &path, DBUS_TYPE_INVALID)) snprintf(handle, sizeof handle, "%s", path);
    dbus_message_unref(reply);
    if (!handle[0]) return NULL;
    *heard = true;
    while (!going || going(mine)) {
        DBusMessage *got = dbus_connection_pop_message(bus);
        if (!got) {
            if (!dbus_connection_read_write(bus, 250)) return NULL;
            continue;
        }
        if (dbus_message_is_signal(got, REQUEST, "Response") && dbus_message_has_path(got, handle)) return got;
        dbus_message_unref(got);
    }
    return NULL;
}

// Moves `value` to the entry `key` of a Response that says the user agreed.
static bool find_result(DBusMessage *m, const char *key, DBusMessageIter *value) {
    DBusMessageIter it, dict;
    dbus_uint32_t code = 1;
    if (!dbus_message_iter_init(m, &it) || dbus_message_iter_get_arg_type(&it) != DBUS_TYPE_UINT32) return false;
    dbus_message_iter_get_basic(&it, &code);
    if (code != 0 || !dbus_message_iter_next(&it) || dbus_message_iter_get_arg_type(&it) != DBUS_TYPE_ARRAY) return false;
    for (dbus_message_iter_recurse(&it, &dict); dbus_message_iter_get_arg_type(&dict) == DBUS_TYPE_DICT_ENTRY; dbus_message_iter_next(&dict)) {
        DBusMessageIter entry;
        const char *name = NULL;
        dbus_message_iter_recurse(&dict, &entry);
        dbus_message_iter_get_basic(&entry, &name);
        if (strcmp(name, key) != 0) continue;
        dbus_message_iter_next(&entry);
        dbus_message_iter_recurse(&entry, value);
        return true;
    }
    return false;
}

// Cuts the next line off `*text` and gives its start.
static char *next_line(char **text) {
    char *line = *text, *end = strchr(line, '\n');
    if (end) { *end = 0; *text = end + 1; } else *text = line + strlen(line);
    return line;
}

// MARK: file dialog

static int hex_digit(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

// The path of a file: address, or 0 for another address or one that doesn't fit.
static int64_t path_of_uri(const char *uri, uint8_t *out, size_t cap) {
    if (strncmp(uri, "file://", 7) != 0) return 0;
    const char *p = strchr(uri + 7, '/');
    size_t n = 0;
    for (; p && *p; p++) {
        int hi = p[0] == '%' ? hex_digit(p[1]) : -1;
        int lo = hi >= 0 ? hex_digit(p[2]) : -1;
        if (n == cap) return 0;
        if (lo >= 0) { out[n++] = (uint8_t)(hi * 16 + lo); p += 2; } else out[n++] = (uint8_t)*p;
    }
    return (int64_t)n;
}

int64_t bungur_linux_pick(int32_t kind, const uint8_t *text, size_t len, uint8_t *out, size_t cap) {
    char *copy = strndup((const char *)text, len);
    if (!copy) return -1;
    char *rest = copy;
    const char *title = next_line(&rest), *button = next_line(&rest), *folder = next_line(&rest), *name = next_line(&rest);
    int64_t done = -1;
    DBusConnection *bus = connect_portal();
    DBusMessage *m = bus ? dbus_message_new_method_call(PORTAL, PORTAL_PATH, "org.freedesktop.portal.FileChooser", kind == 2 ? "SaveFile" : "OpenFile") : NULL;
    if (m) {
        const char *parent = "";
        DBusMessageIter it, options;
        dbus_message_iter_init_append(m, &it);
        dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &parent);
        dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &title);
        dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY, "{sv}", &options);
        put_token(&options, "handle_token");
        put_text(&options, "accept_label", button);
        put_path(&options, "current_folder", folder);
        if (kind == 1) { dbus_bool_t yes = TRUE; put_value(&options, "directory", "b", &yes); }
        if (kind == 2) put_text(&options, "current_name", name);
        dbus_message_iter_close_container(&it, &options);
        bool heard;
        DBusMessage *r = ask(bus, m, NULL, 0, &heard);
        if (heard) done = 0;
        DBusMessageIter value, list;
        if (r && find_result(r, "uris", &value) && dbus_message_iter_get_arg_type(&value) == DBUS_TYPE_ARRAY) {
            dbus_message_iter_recurse(&value, &list);
            if (dbus_message_iter_get_arg_type(&list) == DBUS_TYPE_STRING) {
                const char *uri;
                dbus_message_iter_get_basic(&list, &uri);
                done = path_of_uri(uri, out, cap);
            }
        }
        if (r) dbus_message_unref(r);
    }
    if (bus) disconnect(bus);
    free(copy);
    return done;
}

// MARK: system-wide keys

// Which set of keys is wanted now. A thread that serves an older one ends itself.
static atomic_uint g_wanted;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static int32_t g_pressed[32];
static int g_count;

struct Keys { uint32_t mine; char *text; };

static bool still_wanted(uint32_t mine) { return atomic_load(&g_wanted) == mine; }

static void *serve_keys(void *arg) {
    struct Keys *keys = arg;
    DBusConnection *bus = connect_portal();
    DBusMessage *m = bus ? dbus_message_new_method_call(PORTAL, PORTAL_PATH, KEYS, "CreateSession") : NULL;
    DBusMessage *r = NULL;
    char session[256] = "";
    bool heard = false;
    if (m) {
        DBusMessageIter it, options;
        dbus_message_iter_init_append(m, &it);
        dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY, "{sv}", &options);
        put_token(&options, "handle_token");
        put_token(&options, "session_handle_token");
        dbus_message_iter_close_container(&it, &options);
        r = ask(bus, m, still_wanted, keys->mine, &heard);
        DBusMessageIter value;
        if (r && find_result(r, "session_handle", &value)) {
            int type = dbus_message_iter_get_arg_type(&value);
            if (type == DBUS_TYPE_STRING || type == DBUS_TYPE_OBJECT_PATH) {
                const char *path;
                dbus_message_iter_get_basic(&value, &path);
                snprintf(session, sizeof session, "%s", path);
            }
        }
        if (r) dbus_message_unref(r);
    }
    if (!session[0]) {
        if (still_wanted(keys->mine)) fprintf(stderr, "bungur: this desktop has no system-wide keys for applications\n");
        goto end;
    }
    dbus_bus_add_match(bus, "type='signal',interface='" KEYS "',member='Activated'", NULL);
    m = dbus_message_new_method_call(PORTAL, PORTAL_PATH, KEYS, "BindShortcuts");
    if (!m) goto end;
    {
        const char *path = session, *parent = "";
        DBusMessageIter it, list, options;
        dbus_message_iter_init_append(m, &it);
        dbus_message_iter_append_basic(&it, DBUS_TYPE_OBJECT_PATH, &path);
        dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY, "(sa{sv})", &list);
        for (char *rest = keys->text; *rest;) {
            const char *id = next_line(&rest), *trigger = next_line(&rest), *action = next_line(&rest);
            DBusMessageIter entry, about;
            dbus_message_iter_open_container(&list, DBUS_TYPE_STRUCT, NULL, &entry);
            dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &id);
            dbus_message_iter_open_container(&entry, DBUS_TYPE_ARRAY, "{sv}", &about);
            put_text(&about, "description", action);
            put_text(&about, "preferred_trigger", trigger);
            dbus_message_iter_close_container(&entry, &about);
            dbus_message_iter_close_container(&list, &entry);
        }
        dbus_message_iter_close_container(&it, &list);
        dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &parent);
        dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY, "{sv}", &options);
        put_token(&options, "handle_token");
        dbus_message_iter_close_container(&it, &options);
    }
    r = ask(bus, m, still_wanted, keys->mine, &heard);
    if (r) dbus_message_unref(r);
    while (still_wanted(keys->mine)) {
        DBusMessage *got = dbus_connection_pop_message(bus);
        if (!got) {
            if (!dbus_connection_read_write(bus, 250)) break;
            continue;
        }
        const char *path = NULL, *id = NULL;
        if (dbus_message_is_signal(got, KEYS, "Activated")
            && dbus_message_get_args(got, NULL, DBUS_TYPE_OBJECT_PATH, &path, DBUS_TYPE_STRING, &id, DBUS_TYPE_INVALID)
            && strcmp(path, session) == 0 && strncmp(id, "global-", 7) == 0) {
            pthread_mutex_lock(&g_lock);
            if (g_count < 32) g_pressed[g_count++] = atoi(id + 7);
            pthread_mutex_unlock(&g_lock);
        }
        dbus_message_unref(got);
    }
end:
    if (bus) disconnect(bus);
    free(keys->text);
    free(keys);
    return NULL;
}

void bungur_linux_keys(const uint8_t *text, size_t len) {
    const uint32_t mine = atomic_fetch_add(&g_wanted, 1) + 1;
    if (len == 0) return;
    struct Keys *keys = malloc(sizeof *keys);
    if (!keys) return;
    keys->mine = mine;
    keys->text = strndup((const char *)text, len);
    pthread_t thread;
    if (!keys->text || pthread_create(&thread, NULL, serve_keys, keys) != 0) { free(keys->text); free(keys); return; }
    pthread_detach(thread);
}

int32_t bungur_linux_pressed(void) {
    pthread_mutex_lock(&g_lock);
    int32_t first = g_count > 0 ? g_pressed[0] : 0;
    if (g_count > 0) memmove(g_pressed, g_pressed + 1, sizeof g_pressed[0] * (size_t)--g_count);
    pthread_mutex_unlock(&g_lock);
    return first;
}

// MARK: windows on X11

static xcb_atom_t atom(xcb_connection_t *x, const char *name) {
    xcb_intern_atom_reply_t *r = xcb_intern_atom_reply(x, xcb_intern_atom(x, 0, (uint16_t)strlen(name), name), NULL);
    xcb_atom_t a = r ? r->atom : XCB_ATOM_NONE;
    free(r);
    return a;
}

// Reads up to `cap` 32-bit values of a window property.
static uint32_t property(xcb_connection_t *x, xcb_window_t w, const char *name, uint32_t *out, uint32_t cap) {
    xcb_get_property_reply_t *r = xcb_get_property_reply(x, xcb_get_property(x, 0, w, atom(x, name), XCB_GET_PROPERTY_TYPE_ANY, 0, cap), NULL);
    uint32_t n = r && r->format == 32 ? r->value_len : 0;
    if (n > cap) n = cap;
    if (n) memcpy(out, xcb_get_property_value(r), n * 4);
    free(r);
    return n;
}

static void tell(xcb_connection_t *x, xcb_window_t root, xcb_window_t w, const char *what, const uint32_t data[5]) {
    xcb_client_message_event_t e = { .response_type = XCB_CLIENT_MESSAGE, .format = 32, .window = w, .type = atom(x, what) };
    memcpy(e.data.data32, data, 20);
    xcb_send_event(x, 0, root, XCB_EVENT_MASK_SUBSTRUCTURE_REDIRECT | XCB_EVENT_MASK_SUBSTRUCTURE_NOTIFY, (const char *)&e);
}

int32_t bungur_linux_window(const char *what) {
    int number = 0;
    xcb_connection_t *x = xcb_connect(NULL, &number);
    int32_t done = 0;
    if (!xcb_connection_has_error(x)) {
        xcb_screen_iterator_t screens = xcb_setup_roots_iterator(xcb_get_setup(x));
        while (number-- > 0) xcb_screen_next(&screens);
        const xcb_window_t root = screens.data->root;
        // The window manager lists its windows from the lowest to the topmost.
        uint32_t all[1024], ours[1024], n = 0, active = 0, pid = 0;
        uint32_t count = property(x, root, "_NET_CLIENT_LIST_STACKING", all, 1024);
        // Some window managers, such as xfwm4, keep only the list in creation order.
        if (count == 0) count = property(x, root, "_NET_CLIENT_LIST", all, 1024);
        for (uint32_t i = 0; i < count; i++) if (property(x, all[i], "_NET_WM_PID", &pid, 1) == 1 && pid == (uint32_t)getpid()) ours[n++] = all[i];
        if (n > 0) {
            xcb_window_t front = ours[n - 1];
            property(x, root, "_NET_ACTIVE_WINDOW", &active, 1);
            for (uint32_t i = 0; i < n; i++) if (ours[i] == active) front = active;
            if (strcmp(what, "zoom") == 0) {
                const uint32_t toggle[5] = { 2, atom(x, "_NET_WM_STATE_MAXIMIZED_VERT"), atom(x, "_NET_WM_STATE_MAXIMIZED_HORZ"), 1, 0 };
                tell(x, root, front, "_NET_WM_STATE", toggle);
                done = 1;
            } else if (strcmp(what, "cross") == 0) {
                // Glyph 34 of the standard cursor font, with its mask after it, in black on white.
                const xcb_font_t font = xcb_generate_id(x);
                const xcb_cursor_t cross = xcb_generate_id(x);
                xcb_open_font(x, font, 6, "cursor");
                xcb_create_glyph_cursor(x, cross, font, font, 34, 35, 0, 0, 0, 65535, 65535, 65535);
                xcb_change_window_attributes(x, front, XCB_CW_CURSOR, &cross);
                done = 1;
            } else {
                if (n > 1 && strcmp(what, "next-window") == 0) front = ours[n - 2];
                if (n > 1 && strcmp(what, "previous-window") == 0) front = ours[0];
                // Speaking as a pager (2) gets past the protection against windows that push themselves forward.
                const uint32_t raise[5] = { 2, 0, 0, 0, 0 };
                tell(x, root, front, "_NET_ACTIVE_WINDOW", raise);
                done = 1;
            }
            xcb_flush(x);
            // The round trip makes sure that the server has the message before the connection closes.
            free(xcb_get_input_focus_reply(x, xcb_get_input_focus(x), NULL));
        }
    }
    xcb_disconnect(x);
    return done;
}

#endif
