#pragma once
// The part of libdbus-1 that linux.c uses. Its own headers sit in a folder named after the processor type,
// which a Blood package cannot point at. The library has kept these since version 1.0.
#include <stdint.h>

typedef uint32_t dbus_bool_t;
typedef uint32_t dbus_uint32_t;
typedef struct DBusConnection DBusConnection;
typedef struct DBusMessage DBusMessage;
typedef struct DBusError DBusError;
// Larger than the library's own, which is 72 bytes on 64-bit systems.
typedef struct { void *space[16]; } DBusMessageIter;

#ifndef TRUE
#define TRUE 1
#define FALSE 0
#endif
#define DBUS_BUS_SESSION 0
#define DBUS_TYPE_INVALID 0
#define DBUS_TYPE_BYTE 'y'
#define DBUS_TYPE_UINT32 'u'
#define DBUS_TYPE_STRING 's'
#define DBUS_TYPE_OBJECT_PATH 'o'
#define DBUS_TYPE_ARRAY 'a'
#define DBUS_TYPE_VARIANT 'v'
#define DBUS_TYPE_STRUCT 'r'
#define DBUS_TYPE_DICT_ENTRY 'e'

dbus_bool_t dbus_threads_init_default(void);
DBusConnection *dbus_bus_get_private(int type, DBusError *error);
void dbus_bus_add_match(DBusConnection *bus, const char *rule, DBusError *error);
void dbus_connection_set_exit_on_disconnect(DBusConnection *bus, dbus_bool_t on);
void dbus_connection_close(DBusConnection *bus);
void dbus_connection_unref(DBusConnection *bus);
DBusMessage *dbus_connection_send_with_reply_and_block(DBusConnection *bus, DBusMessage *m, int ms, DBusError *error);
DBusMessage *dbus_connection_pop_message(DBusConnection *bus);
dbus_bool_t dbus_connection_read_write(DBusConnection *bus, int ms);
DBusMessage *dbus_message_new_method_call(const char *bus_name, const char *path, const char *interface, const char *method);
void dbus_message_unref(DBusMessage *m);
dbus_bool_t dbus_message_is_signal(DBusMessage *m, const char *interface, const char *name);
dbus_bool_t dbus_message_has_path(DBusMessage *m, const char *path);
dbus_bool_t dbus_message_get_args(DBusMessage *m, DBusError *error, int first, ...);
void dbus_message_iter_init_append(DBusMessage *m, DBusMessageIter *it);
dbus_bool_t dbus_message_iter_append_basic(DBusMessageIter *it, int type, const void *value);
dbus_bool_t dbus_message_iter_append_fixed_array(DBusMessageIter *it, int type, const void *value, int n);
dbus_bool_t dbus_message_iter_open_container(DBusMessageIter *it, int type, const char *contains, DBusMessageIter *sub);
dbus_bool_t dbus_message_iter_close_container(DBusMessageIter *it, DBusMessageIter *sub);
dbus_bool_t dbus_message_iter_init(DBusMessage *m, DBusMessageIter *it);
int dbus_message_iter_get_arg_type(DBusMessageIter *it);
void dbus_message_iter_get_basic(DBusMessageIter *it, void *value);
dbus_bool_t dbus_message_iter_next(DBusMessageIter *it);
void dbus_message_iter_recurse(DBusMessageIter *it, DBusMessageIter *sub);
