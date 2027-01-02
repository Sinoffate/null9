#ifndef RUNNER_YOUTUBE_WINDOW_H_
#define RUNNER_YOUTUBE_WINDOW_H_

#include <flutter_linux/flutter_linux.h>

// Shows the page with YouTube's player over a part of the app's picture. The other half is
// lib/watch_together/youtube_window.dart.
//
// |over| is what the app's picture lies in. The web view is in a library of its own
// (native/youtube), which is loaded only when someone watches: a system without WebKitGTK
// still runs the app.
void youtube_window_start(GtkWindow* window, GtkOverlay* over,
                          FlBinaryMessenger* messenger);

#endif  // RUNNER_YOUTUBE_WINDOW_H_
