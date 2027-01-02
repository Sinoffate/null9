#ifndef RUNNER_SCREENSHOTS_H_
#define RUNNER_SCREENSHOTS_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Takes pictures of the screens under X11. The other half is
// lib/screenshots/screen_camera.dart. Under Wayland the desktop takes them.
void screenshots_start(GtkWindow* main_window, FlView* view);

#endif  // RUNNER_SCREENSHOTS_H_
