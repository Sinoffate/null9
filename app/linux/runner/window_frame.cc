#include "window_frame.h"

#include <cstring>

#include "edge_window.h"

namespace {

constexpr char kName[] = "window-frame";

struct WindowFrame {
  GtkWindow* window;
  FlMethodChannel* channel;
  gboolean is_on;
  // The last press of a mouse button in the window, and the part of it that got the press.
  // The desktop wants to know about it before it moves the window.
  GdkEvent* press;
  GtkWidget* pressed;
  // Whether that button is still down. A menu may open after it, but nothing can be dragged.
  gboolean is_down;
};

WindowFrame* frame_of(GtkWindow* window) {
  return static_cast<WindowFrame*>(g_object_get_data(G_OBJECT(window), kName));
}

void tell_state(WindowFrame* self) {
  g_autoptr(FlValue) state = fl_value_new_map();
  fl_value_set_string_take(
      state, "isMaximized",
      fl_value_new_bool(gtk_window_is_maximized(self->window)));
  fl_value_set_string_take(
      state, "isActive", fl_value_new_bool(gtk_window_is_active(self->window)));
  fl_method_channel_invoke_method(self->channel, "state", state, nullptr,
                                  nullptr, nullptr);
}

void state_cb(GtkWindow*, GParamSpec*, gpointer data) {
  tell_state(static_cast<WindowFrame*>(data));
}

// Sees every press before Flutter does, and leaves it alone.
gboolean press_cb(GSignalInvocationHint*, guint count, const GValue* values,
                  gpointer data) {
  auto* self = static_cast<WindowFrame*>(data);
  auto* widget = GTK_WIDGET(g_value_get_object(&values[0]));
  if (count < 2 || gtk_widget_get_toplevel(widget) != GTK_WIDGET(self->window)) {
    return TRUE;
  }
  auto* event = static_cast<GdkEvent*>(g_value_get_boxed(&values[1]));
  // It goes from the innermost part to the ones around it.
  if (self->press != nullptr && self->press->button.time == event->button.time) {
    return TRUE;
  }
  g_clear_pointer(&self->press, gdk_event_free);
  self->press = gdk_event_copy(event);
  self->pressed = widget;
  self->is_down = TRUE;
  return TRUE;
}

gboolean release_cb(GSignalInvocationHint*, guint, const GValue* values,
                    gpointer data) {
  auto* self = static_cast<WindowFrame*>(data);
  auto* widget = GTK_WIDGET(g_value_get_object(&values[0]));
  if (gtk_widget_get_toplevel(widget) == GTK_WIDGET(self->window)) {
    self->is_down = FALSE;
  }
  return TRUE;
}

// The desktop takes the mouse until the button is up, so Flutter would wait for that.
void release(WindowFrame* self) {
  GdkEvent* event = gdk_event_copy(self->press);
  event->type = GDK_BUTTON_RELEASE;
  gtk_widget_event(self->pressed, event);
  gdk_event_free(event);
  g_clear_pointer(&self->press, gdk_event_free);
}

void show_as_chosen(WindowFrame* self) {
  if (edge_window_is_on(self->window)) return;
  gtk_window_set_decorated(self->window, !self->is_on);
}

FlMethodResponse* answer(WindowFrame* self, FlMethodCall* call) {
  const gchar* method = fl_method_call_get_name(call);
  FlValue* about = fl_method_call_get_args(call);
  if (strcmp(method, "set") == 0) {
    self->is_on = fl_value_get_bool(fl_value_lookup_string(about, "isOn"));
    show_as_chosen(self);
    tell_state(self);
  } else if (strcmp(method, "minimize") == 0) {
    gtk_window_iconify(self->window);
  } else if (strcmp(method, "maximize") == 0) {
    if (gtk_window_is_maximized(self->window)) {
      gtk_window_unmaximize(self->window);
    } else {
      gtk_window_maximize(self->window);
    }
  } else if (strcmp(method, "close") == 0) {
    // As the desktop's own button, so it can go to the tray.
    gtk_window_close(self->window);
  } else if (strcmp(method, "move") == 0) {
    if (self->press != nullptr && self->is_down) {
      const GdkEventButton& press = self->press->button;
      gtk_window_begin_move_drag(self->window, static_cast<gint>(press.button),
                                 static_cast<gint>(press.x_root),
                                 static_cast<gint>(press.y_root), press.time);
      release(self);
    }
  } else if (strcmp(method, "resize") == 0) {
    const int64_t edge = fl_value_get_int(about);
    if (self->press != nullptr && self->is_down &&
        edge >= GDK_WINDOW_EDGE_NORTH_WEST &&
        edge <= GDK_WINDOW_EDGE_SOUTH_EAST) {
      const GdkEventButton& press = self->press->button;
      gtk_window_begin_resize_drag(
          self->window, static_cast<GdkWindowEdge>(edge),
          static_cast<gint>(press.button), static_cast<gint>(press.x_root),
          static_cast<gint>(press.y_root), press.time);
      release(self);
    }
  } else if (strcmp(method, "menu") == 0) {
    if (self->press != nullptr) {
      gdk_window_show_window_menu(
          gtk_widget_get_window(GTK_WIDGET(self->window)), self->press);
    }
  } else {
    return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

void call_cb(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  g_autoptr(FlMethodResponse) response =
      answer(static_cast<WindowFrame*>(data), call);
  fl_method_call_respond(call, response, nullptr);
}

void free_frame(gpointer data) {
  auto* self = static_cast<WindowFrame*>(data);
  g_clear_pointer(&self->press, gdk_event_free);
  g_clear_object(&self->channel);
  g_free(self);
}

}  // namespace

void window_frame_start(GtkWindow* window, FlView* view) {
  WindowFrame* self = g_new0(WindowFrame, 1);
  self->window = window;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "null9/frame",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, call_cb, self,
                                            nullptr);
  g_object_set_data_full(G_OBJECT(window), kName, self, free_frame);
  g_signal_connect(window, "notify::is-maximized", G_CALLBACK(state_cb), self);
  g_signal_connect(window, "notify::is-active", G_CALLBACK(state_cb), self);
  // The window lives as long as the app.
  g_signal_add_emission_hook(
      g_signal_lookup("button-press-event", GTK_TYPE_WIDGET), 0, press_cb, self,
      nullptr);
  g_signal_add_emission_hook(
      g_signal_lookup("button-release-event", GTK_TYPE_WIDGET), 0, release_cb,
      self, nullptr);
}

gboolean window_frame_is_on(GtkWindow* window) {
  const WindowFrame* self = frame_of(window);
  return self != nullptr && self->is_on;
}
