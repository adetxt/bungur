#pragma once
#include <stddef.h>
#include <stdint.h>

// Shows the desktop's file dialog and waits for it: kind 0 picks a file, 1 a folder, 2 a place to save.
// `text` holds the title, the button, the folder to start in and the suggested name, one a line.
// Returns the length of the path, 0 when the user picked nothing, and -1 when there is no such dialog.
int64_t bungur_linux_pick(int32_t kind, const uint8_t *text, size_t len, uint8_t *out, size_t cap);
// Asks the desktop for system-wide keys, in place of the ones asked for before. Each takes three lines: its
// name `global-N`, the keys such as `CTRL+SHIFT+grave`, and what they do.
void bungur_linux_keys(const uint8_t *text, size_t len);
// The number of a system-wide key that was pressed, or 0.
int32_t bungur_linux_pressed(void);
#ifdef __linux__
// On X11: "zoom" the front window, make its pointer a "cross", bring forward the "next-window" or "previous-window", or else the front one.
int32_t bungur_linux_window(const char *what);
#endif
