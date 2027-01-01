#ifndef RUNNER_TRAY_H_
#define RUNNER_TRAY_H_

#include <flutter_linux/flutter_linux.h>

// Hides |window| in the desktop's tray when it is minimized or closed, if the
// person wants that. The other half is lib/ui/tray.dart.
//
// It speaks the StatusNotifierItem protocol of KDE, which most desktops know.
// GNOME needs an extension, which Ubuntu has. Without a tray, the window is
// never hidden, and it comes back if the tray goes away.
//
// Call it before Flutter hears that the window closes.
void tray_start(GtkWindow* window);

// Tells the app through |channel| what the person chose in the icon's menu.
void tray_use_channel(GtkWindow* window, FlMethodChannel* channel);

// Answers the calls "setTray", "setTrayCamera" and "traySupport" of the app.
// Null for others.
FlMethodResponse* tray_answer(GtkWindow* window, FlMethodCall* call);

// Brings the window to the front, also out of the tray.
void tray_open(GtkWindow* window);

// Brings back the window of a copy of the app that is hidden in the tray.
// Returns whether there was one.
gboolean tray_open_other();

#endif  // RUNNER_TRAY_H_
