#ifndef RUNNER_WINDOW_MEMORY_H_
#define RUNNER_WINDOW_MEMORY_H_

#include <gtk/gtk.h>

// Puts |window|, which is still hidden, where it was the last time, and
// remembers from then on where it is, how large, and whether it is maximized.
// That is kept in a file beside the settings, so an update does not touch it.
//
// Under Wayland, the desktop places windows and does not say where. There, only
// the size and whether it is maximized come back.
void window_memory_start(GtkWindow* window);

// Saves what changed in the last moment. Call it before the app ends.
void window_memory_stop(GtkWindow* window);

// Puts |window|, which was hidden, where it was before. Call it before showing it.
void window_memory_return(GtkWindow* window);

// Keeps the place that |window| has now, while it stands somewhere else for a time.
void window_memory_pause(GtkWindow* window);

// Puts |window| back there, and remembers its places again.
void window_memory_resume(GtkWindow* window);

#endif  // RUNNER_WINDOW_MEMORY_H_
