#ifndef RUNNER_LINKS_H_
#define RUNNER_LINKS_H_

#include <flutter_linux/flutter_linux.h>

// Hands the links of invites, null9://…, to the copy of the app that runs
// already. The other half is lib/invites/invite_links.dart, which decides what
// a link may do. |window| comes to the front with each.
void links_start(GtkWindow* window, FlBinaryMessenger* messenger);

// Gives the link in |arguments| to the copy that runs. Returns whether there
// was a link, and a copy that took it.
gboolean links_open_other(gchar** arguments);

#endif  // RUNNER_LINKS_H_
