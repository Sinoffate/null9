#ifndef RUNNER_WINDOW_FRAME_H_
#define RUNNER_WINDOW_FRAME_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Lets the app draw the title bar and the border of |window| itself. The other half is
// lib/ui/window_frame.dart.

// Listens to the app. Nothing changes until the app asks for it.
void window_frame_start(GtkWindow* window, FlView* view);

// Whether the app draws them now, so that the desktop must not.
gboolean window_frame_is_on(GtkWindow* window);

#endif  // RUNNER_WINDOW_FRAME_H_
