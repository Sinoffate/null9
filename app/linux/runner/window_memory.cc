#include "window_memory.h"

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <vector>

#include "../../native/window_place.h"

namespace {

using window_place::Rect;

constexpr char kGroup[] = "Window";
constexpr char kName[] = "window-memory";

struct WindowMemory {
  GtkWindow* window;
  // 0 while the window rests.
  guint timer;
  // Of a maximized window, where it goes when it is not maximized any more.
  Rect place;
  // False if only the size is known.
  gboolean has_position;
  gboolean is_maximized;
  // Its monitor is gone, so it opens somewhere else than it was.
  gboolean is_elsewhere;
  gboolean is_paused;
};

gboolean can_place(GtkWindow* window) {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_DISPLAY(gtk_widget_get_display(GTK_WIDGET(window)));
#else
  return FALSE;
#endif
}

gchar* file_path() {
  return g_build_filename(g_get_user_data_dir(), APPLICATION_ID, "window.ini",
                          nullptr);
}

Rect to_rect(const GdkRectangle& rect) {
  return {rect.x, rect.y, rect.width, rect.height};
}

// Whether there was a place to load.
gboolean load(WindowMemory* self) {
  g_autofree gchar* path = file_path();
  g_autoptr(GKeyFile) file = g_key_file_new();
  if (!g_key_file_load_from_file(file, path, G_KEY_FILE_NONE, nullptr)) {
    return FALSE;
  }
  // What is missing counts as 0.
  const Rect place = {
      g_key_file_get_integer(file, kGroup, "left", nullptr),
      g_key_file_get_integer(file, kGroup, "top", nullptr),
      g_key_file_get_integer(file, kGroup, "width", nullptr),
      g_key_file_get_integer(file, kGroup, "height", nullptr),
  };
  if (!window_place::IsSane(place)) return FALSE;
  self->place = place;
  self->has_position = g_key_file_has_key(file, kGroup, "left", nullptr) &&
                       g_key_file_has_key(file, kGroup, "top", nullptr);
  self->is_maximized =
      g_key_file_get_boolean(file, kGroup, "maximized", nullptr);
  return TRUE;
}

void save(WindowMemory* self) {
  g_autoptr(GKeyFile) file = g_key_file_new();
  if (self->has_position) {
    g_key_file_set_integer(file, kGroup, "left", self->place.left);
    g_key_file_set_integer(file, kGroup, "top", self->place.top);
  }
  g_key_file_set_integer(file, kGroup, "width", self->place.width);
  g_key_file_set_integer(file, kGroup, "height", self->place.height);
  g_key_file_set_boolean(file, kGroup, "maximized", self->is_maximized);

  g_autofree gchar* path = file_path();
  g_autofree gchar* folder = g_path_get_dirname(path);
  g_mkdir_with_parents(folder, 0700);
  g_autoptr(GError) error = nullptr;
  if (!g_key_file_save_to_file(file, path, &error)) {
    g_warning("The place of the window was not saved: %s", error->message);
  }
}

// Looks where the window is now, and saves that if it is somewhere else.
void look(WindowMemory* self) {
  GdkWindow* surface = gtk_widget_get_window(GTK_WIDGET(self->window));
  if (surface == nullptr) return;
  const GdkWindowState state = gdk_window_get_state(surface);
  // A minimized window comes back where it was before that.
  if ((state & (GDK_WINDOW_STATE_ICONIFIED | GDK_WINDOW_STATE_WITHDRAWN |
                GDK_WINDOW_STATE_FULLSCREEN)) != 0) {
    return;
  }

  Rect place = self->place;
  gboolean has_position = self->has_position;
  const gboolean is_maximized = (state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  if (!is_maximized) {
    gtk_window_get_size(self->window, &place.width, &place.height);
    if (can_place(self->window)) {
      gtk_window_get_position(self->window, &place.left, &place.top);
      has_position = TRUE;
    }
  } else if (can_place(self->window) && has_position) {
    // It may have been maximized on another monitor than it was on before.
    GdkDisplay* display = gdk_window_get_display(surface);
    GdkMonitor* before = gdk_display_get_monitor_at_point(
        display, place.left + place.width / 2, place.top + place.height / 2);
    GdkMonitor* now = gdk_display_get_monitor_at_window(display, surface);
    GdkRectangle from, to;
    gdk_monitor_get_geometry(before, &from);
    gdk_monitor_get_geometry(now, &to);
    place = window_place::MoveBetween(place, to_rect(from), to_rect(to));
  }
  if (place == self->place && has_position == self->has_position &&
      is_maximized == self->is_maximized) {
    self->is_elsewhere = FALSE;
    return;
  }
  self->place = place;
  self->has_position = has_position;
  self->is_maximized = is_maximized;
  // Someone who starts the app once without their second monitor gets the window
  // back there the next time, unless they move it meanwhile. The desktop may put
  // it a little beside where it was told to.
  if (!self->is_elsewhere) save(self);
  self->is_elsewhere = FALSE;
}

gboolean timer_cb(gpointer data) {
  auto* self = static_cast<WindowMemory*>(data);
  self->timer = 0;
  look(self);
  return G_SOURCE_REMOVE;
}

// Waits until the window rests. The position, the size and whether it is
// maximized change one after the other.
gboolean changed_cb(GtkWidget* window, GdkEvent* event, gpointer data) {
  auto* self = static_cast<WindowMemory*>(data);
  if (self->is_paused) return FALSE;
  if (self->timer != 0) g_source_remove(self->timer);
  self->timer = g_timeout_add(500, timer_cb, self);
  return FALSE;
}

// The person closes the window. It is gone when the app ends.
gboolean delete_cb(GtkWidget* window, GdkEvent* event, gpointer data) {
  window_memory_stop(GTK_WINDOW(window));
  return FALSE;
}

void free_memory(gpointer data) {
  auto* self = static_cast<WindowMemory*>(data);
  if (self->timer != 0) g_source_remove(self->timer);
  delete self;
}

}  // namespace

void window_memory_start(GtkWindow* window) {
  auto* self = new WindowMemory{window, 0, {0, 0, 1280, 720}, FALSE, FALSE, FALSE,
                                FALSE};
  if (load(self)) {
    Rect place = self->place;
    if (can_place(window) && self->has_position) {
      GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
      std::vector<Rect> screens;
      for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
        GdkRectangle area;
        gdk_monitor_get_workarea(gdk_display_get_monitor(display, i), &area);
        screens.push_back(to_rect(area));
      }
      place = window_place::Fit(place, screens);
      gtk_window_move(window, place.left, place.top);
    }
    gtk_window_set_default_size(window, place.width, place.height);
    if (self->is_maximized) gtk_window_maximize(window);
    self->is_elsewhere = !(place == self->place);
    self->place = place;
  }
  g_object_set_data_full(G_OBJECT(window), kName, self, free_memory);
  g_signal_connect(window, "configure-event", G_CALLBACK(changed_cb), self);
  g_signal_connect(window, "window-state-event", G_CALLBACK(changed_cb), self);
  // Before Flutter's own, which keeps others from hearing of it.
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_cb), self);
}

void window_memory_stop(GtkWindow* window) {
  auto* self =
      static_cast<WindowMemory*>(g_object_get_data(G_OBJECT(window), kName));
  if (self->timer == 0) return;
  g_source_remove(self->timer);
  self->timer = 0;
  look(self);
}

void window_memory_return(GtkWindow* window) {
  auto* self =
      static_cast<WindowMemory*>(g_object_get_data(G_OBJECT(window), kName));
  if (self->is_paused) return;
  // Otherwise the desktop looks for a new place. A maximized window would also
  // forget how large it was before.
  if (can_place(window) && self->has_position) {
    gtk_window_move(window, self->place.left, self->place.top);
  }
  gtk_window_resize(window, self->place.width, self->place.height);
  if (!self->is_maximized) return;
  gtk_window_maximize(window);
  // GTK does not place a maximized window that was shown before.
  if (can_place(window) && self->has_position) {
    gdk_window_move_resize(gtk_widget_get_window(GTK_WIDGET(window)),
                           self->place.left, self->place.top,
                           self->place.width, self->place.height);
  }
}

void window_memory_pause(GtkWindow* window) {
  window_memory_stop(window);
  auto* self =
      static_cast<WindowMemory*>(g_object_get_data(G_OBJECT(window), kName));
  self->is_paused = TRUE;
}

void window_memory_resume(GtkWindow* window) {
  auto* self =
      static_cast<WindowMemory*>(g_object_get_data(G_OBJECT(window), kName));
  self->is_paused = FALSE;
  window_memory_return(window);
}
