// What Blood's window library does not offer on macOS. Blood decides everything; this file only passes
// events in as JSON lines and carries requests out. Call these on the main thread unless noted.
#pragma once
#include <stddef.h>
#include <stdint.h>

// Copies the oldest waiting event into buf and returns its length, 0 when there is none. When cap is too
// small the event stays and the needed length is returned.
int64_t bungur_mac_next(uint8_t *buf, size_t cap);
// Adds the app-level hooks. The window library must have started the app.
void bungur_mac_start(void);
// Ends a wait for events. Any thread.
void bungur_mac_wake(void);
// Replaces the menu bar and dock menu with the given JSON.
void bungur_mac_menu(const uint8_t *json, size_t len);
// What scripts may read, as JSON.
void bungur_mac_snapshot(const uint8_t *json, size_t len);
// Answers script request id.
void bungur_mac_reply(uint64_t id, const uint8_t *json, size_t len);
// Wants secure keyboard entry on or off; it is only held while the app is active. Returns whether it is held.
int32_t bungur_mac_secure(int32_t on);
// The applications that can open path, as JSON. Returns the length; writes only when it fits.
int64_t bungur_mac_apps(const uint8_t *path, size_t len, uint8_t *out, size_t cap);
// Draws the PNG or JPEG in data as px by px RGBA with plain alpha. Returns 1 when done.
int32_t bungur_mac_decode(const uint8_t *data, size_t len, uint8_t *rgba, size_t cap, int32_t px);
// Does op to the key window or the app: see the names in mac.m. Returns 1 when done.
int32_t bungur_mac_do(const uint8_t *op, size_t len);
// Bits: 1 app active, 2 key window floats, 4 key window is full screen, 8 secure entry held.
int32_t bungur_mac_state(void);
// How every terminal window looks: appearance (0 system, 1 light, 2 dark), P3 colours, hidden window
// buttons and the size steps in points (0 for none).
void bungur_mac_style(int32_t appearance, int32_t p3, int32_t bare, double step_w, double step_h);
// Seconds the local time is ahead of UTC at the given Unix time.
// Gives the newest unnamed window of the app the number id, and lets it take files.
void bungur_mac_tag(uint64_t id);

// Reads or, when set is 1, writes window id's place: x and y of its top left corner, width and height, in
// points from the top left of the main screen. A width of 0 keeps the size. Gives 1 when the window exists.
int32_t bungur_mac_frame(uint64_t id, double *box, size_t n, int32_t set);

// Moves window id in from edge (0 top, 1 bottom, 2 left, 3 right, 4 none) while it fades in.
// The usable part of a screen as x, y (down from the top of the first screen), width and height:
// 0 the screen with the keys, 1 the one with the pointer, 2 the one with the menu bar.
int32_t bungur_mac_area(int32_t which, double *box, size_t n);
// Remembers the application in front, for the quick terminal to go back to.
void bungur_mac_note_front(void);
void bungur_mac_slide(uint64_t id, int32_t edge, double seconds, int32_t show);

// Puts styled text on the clipboard, with plain text beside it unless that is empty. Gives 1 on success.
int32_t bungur_mac_copy(const uint8_t *plain, size_t plain_len, const uint8_t *html, size_t html_len);

// Brings window id in front of the others and gives it the keys.
void bungur_mac_front(uint64_t id);

// Plays the sound file at path, at a volume from 0 to 1.
void bungur_mac_sound(const uint8_t *path, size_t len, double volume);

// Blurs what shows through the app's windows, or stops doing so.
void bungur_mac_blur(int32_t on);

// Keeps window id on the space it opens on, where by default it is on every space.
void bungur_mac_remain(uint64_t id);

// Hides the pointer until it moves.
void bungur_mac_hide_pointer(void);

// The names of the fixed-width font families, one a line. Gives the length needed.
int64_t bungur_mac_fonts(uint8_t *out, size_t cap);

int64_t bungur_mac_zone(int64_t seconds);
// The device name of the terminal behind fd. Returns its length.
int64_t bungur_mac_tty(int32_t fd, uint8_t *out, size_t cap);
// What the last key event was: key code, the character without modifiers, the one with Shift, the one it
// typed, and flags (1 Shift, 2 Option). Returns 0 when the last event was no key.
int32_t bungur_mac_key(int32_t *out, size_t n);
// Whether the right Option key is held.
int32_t bungur_mac_right_option(void);
// The characters of an installed font as pairs of first and last, in order. Returns how many numbers it wrote.
int64_t bungur_mac_font_chars(const uint8_t *name, size_t name_len, int32_t *out, size_t cap);
// The folder that process pid is in. Returns its length, 0 when unknown.
int64_t bungur_mac_folder(int32_t pid, uint8_t *out, size_t cap);
// Whether the program in the terminal behind fd reads without echo, as password prompts do.
int32_t bungur_mac_hides_input(int32_t fd);
// For the Shortcuts library: runs a JSON request and calls done with the JSON answer.
void bungur_mac_request(const char *json, void (^done)(const char *json));
const char *bungur_mac_read(void);
