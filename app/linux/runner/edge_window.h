#ifndef RUNNER_EDGE_WINDOW_H_
#define RUNNER_EDGE_WINDOW_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Makes |window| a bar without a frame at the edge of its monitor, above other windows,
// and back. window_memory keeps where the window was meanwhile.

// Answers |call| if it is about that, or returns null. The answer to "setEdge" is false
// where the desktop does not let apps place their windows, such as under Wayland.
FlMethodResponse* edge_window_answer(GtkWindow* window, FlMethodCall* call);

// Whether it is such a bar now.
gboolean edge_window_is_on(GtkWindow* window);

#endif  // RUNNER_EDGE_WINDOW_H_
