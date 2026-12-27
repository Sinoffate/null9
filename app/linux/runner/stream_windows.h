#ifndef RUNNER_STREAM_WINDOWS_H_
#define RUNNER_STREAM_WINDOWS_H_

#include <flutter_linux/flutter_linux.h>

// Opens windows beside the app's own, each with a further view of the same
// Flutter engine. The other half is lib/stream_windows/window_system.dart.
//
// Lives as long as |main_window|, and closes its windows with it.
void stream_windows_start(GtkWindow* main_window, FlView* main_view);

#endif  // RUNNER_STREAM_WINDOWS_H_
