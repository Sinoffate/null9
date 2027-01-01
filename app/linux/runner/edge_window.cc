#include "edge_window.h"

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <cstring>

#include "../../native/window_place.h"
#include "window_frame.h"
#include "window_memory.h"

namespace {

constexpr char kName[] = "edge-window";

struct EdgeWindow {
  GtkWindow* window;
  gboolean is_on;
  gboolean is_left;
  int width;
  // Of the bar alone, and how much beside it belongs to the window. 0 is all of it.
  int bar_width, panel_height;
  // The monitor it stands on, by a point in the middle of it.
  int x, y;
};

gboolean can_place(GtkWindow* window) {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_DISPLAY(gtk_widget_get_display(GTK_WIDGET(window)));
#else
  return FALSE;
#endif
}

// Cuts off what is below the panel, so that the game shows there and gets the mouse.
void shape(EdgeWindow* self, int height) {
  GtkWidget* window = GTK_WIDGET(self->window);
  const int panel_width = self->width - self->bar_width;
  if (self->panel_height <= 0 || self->panel_height >= height ||
      panel_width <= 0) {
    gtk_widget_shape_combine_region(window, nullptr);
    return;
  }
  const cairo_rectangle_int_t bar = {self->is_left ? 0 : panel_width, 0,
                                     self->bar_width, height};
  const cairo_rectangle_int_t panel = {self->is_left ? self->bar_width : 0, 0,
                                       panel_width, self->panel_height};
  cairo_region_t* region = cairo_region_create_rectangle(&bar);
  cairo_region_union_rectangle(region, &panel);
  gtk_widget_shape_combine_region(window, region);
  cairo_region_destroy(region);
}

void place(EdgeWindow* self) {
  if (!self->is_on) return;
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(self->window));
  // The nearest one, if that monitor is gone.
  GdkMonitor* monitor =
      gdk_display_get_monitor_at_point(display, self->x, self->y);
  if (monitor == nullptr) return;
  GdkRectangle area;
  gdk_monitor_get_workarea(monitor, &area);
  const window_place::Rect bar = window_place::AtEdge(
      {area.x, area.y, area.width, area.height}, self->width, self->is_left);
  gtk_window_resize(self->window, bar.width, bar.height);
  gtk_window_move(self->window, bar.left, bar.top);
  shape(self, bar.height);
}

void screen_cb(GdkScreen* screen, gpointer data) {
  place(static_cast<EdgeWindow*>(data));
}

// After it was hidden in the tray, the desktop looks for a new place.
void map_cb(GtkWidget* window, gpointer data) {
  place(static_cast<EdgeWindow*>(data));
}

EdgeWindow* edge_of(GtkWindow* window) {
  auto* self =
      static_cast<EdgeWindow*>(g_object_get_data(G_OBJECT(window), kName));
  if (self != nullptr) return self;
  self = g_new0(EdgeWindow, 1);
  self->window = window;
  g_object_set_data_full(G_OBJECT(window), kName, self, g_free);
  GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(window));
  // The window lives as long as the app.
  g_signal_connect(screen, "monitors-changed", G_CALLBACK(screen_cb), self);
  g_signal_connect(screen, "size-changed", G_CALLBACK(screen_cb), self);
  g_signal_connect_after(window, "map", G_CALLBACK(map_cb), self);
  return self;
}

void set(EdgeWindow* self, gboolean takes_keys) {
  GtkWindow* window = self->window;
  if (!self->is_on) {
    window_memory_pause(window);
    GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
    GdkMonitor* monitor = gdk_display_get_monitor_at_window(
        display, gtk_widget_get_window(GTK_WIDGET(window)));
    GdkRectangle area;
    gdk_monitor_get_geometry(monitor, &area);
    self->x = area.x + area.width / 2;
    self->y = area.y + area.height / 2;
    self->is_on = TRUE;
    gtk_window_unmaximize(window);
    gtk_window_set_decorated(window, FALSE);
    gtk_window_set_keep_above(window, TRUE);
  }
  // Without this, a press on "Mute" would take the keyboard from the game.
  gtk_window_set_accept_focus(window, takes_keys);
  place(self);
}

void end(EdgeWindow* self) {
  if (!self->is_on) return;
  self->is_on = FALSE;
  gtk_widget_shape_combine_region(GTK_WIDGET(self->window), nullptr);
  gtk_window_set_accept_focus(self->window, TRUE);
  gtk_window_set_keep_above(self->window, FALSE);
  gtk_window_set_decorated(self->window, !window_frame_is_on(self->window));
  window_memory_resume(self->window);
}

int number_in(FlValue* about, const char* name) {
  return static_cast<int>(fl_value_get_int(fl_value_lookup_string(about, name)));
}

}  // namespace

gboolean edge_window_is_on(GtkWindow* window) {
  const auto* self =
      static_cast<EdgeWindow*>(g_object_get_data(G_OBJECT(window), kName));
  return self != nullptr && self->is_on;
}

FlMethodResponse* edge_window_answer(GtkWindow* window, FlMethodCall* call) {
  const gchar* method = fl_method_call_get_name(call);
  if (strcmp(method, "setEdge") == 0) {
    gboolean is_placed = can_place(window);
    if (is_placed) {
      FlValue* about = fl_method_call_get_args(call);
      EdgeWindow* self = edge_of(window);
      self->is_left =
          fl_value_get_bool(fl_value_lookup_string(about, "isLeft"));
      self->width = number_in(about, "width");
      self->bar_width = number_in(about, "barWidth");
      self->panel_height = number_in(about, "panelHeight");
      set(self, fl_value_get_bool(fl_value_lookup_string(about, "takesKeys")));
    }
    g_autoptr(FlValue) answer = fl_value_new_bool(is_placed);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(answer));
  }
  if (strcmp(method, "endEdge") == 0) {
    end(edge_of(window));
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  return nullptr;
}
