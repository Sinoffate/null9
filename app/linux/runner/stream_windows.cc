#include "stream_windows.h"

#include <epoxy/egl.h>

#include <cstring>
#include <map>
#include <utility>

namespace {

struct StreamWindows {
  FlEngine* engine;
  int64_t main_view;
  FlMethodChannel* channel;
  FlBasicMessageChannel* lifecycle;
  std::map<int64_t, GtkWidget*> open;
};

// Under X11, GTK and Flutter use graphics contexts of different kinds, and
// neither gets its own while the other's is in use on this thread. Flutter
// needs one here to prepare to draw a view, and to clean up after it.
template <typename Action>
void with_free_context(Action action) {
  gdk_gl_context_clear_current();
  action();
  if (EGLDisplay display = eglGetCurrentDisplay()) {
    eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  }
}

GtkWidget* only_child(GtkWidget* widget) {
  if (!GTK_IS_CONTAINER(widget)) return nullptr;
  g_autoptr(GList) children =
      gtk_container_get_children(GTK_CONTAINER(widget));
  return g_list_length(children) == 1 ? GTK_WIDGET(children->data) : nullptr;
}

struct Closed {
  GtkWidget* view;
  GtkWidget* picture;
};

// Frees what a closed window drew with, once nothing else holds its view.
gboolean free_closed_cb(gpointer data) {
  auto* closed = static_cast<Closed*>(data);
  const auto* count =
      reinterpret_cast<const gint*>(&G_OBJECT(closed->view)->ref_count);
  if (g_atomic_int_get(count) > 1) return G_SOURCE_CONTINUE;
  with_free_context([closed] {
    g_object_unref(closed->view);
    g_object_unref(closed->picture);
  });
  delete closed;
  return G_SOURCE_REMOVE;
}

// Flutter draws on a thread of its own, which holds the view meanwhile. With
// the window, GTK also destroys the widget that shows the picture, and Flutter
// 3.50 then frees a lock that the other thread can still have. That ends the
// whole app. So this takes that widget out first, and keeps it until the other
// thread is done. Flutter's main branch frees the lock later, in
// fl_view_renderer_opengl.cc, so a version with that doesn't need this.
void destroy_window(GtkWidget* window) {
  GtkWidget* view = only_child(window);
  GtkWidget* box = only_child(view);
  GtkWidget* picture = only_child(box);
  if (picture == nullptr) {
    with_free_context([window] { gtk_widget_destroy(window); });
    return;
  }
  auto* closed = new Closed{GTK_WIDGET(g_object_ref(view)),
                            GTK_WIDGET(g_object_ref(picture))};
  with_free_context([window, box, picture] {
    gtk_container_remove(GTK_CONTAINER(box), picture);
    gtk_widget_destroy(window);
  });
  g_timeout_add(100, free_closed_cb, closed);
}

void tell(StreamWindows* self, const char* method, GtkWidget* window,
          FlValue* has_focus) {
  for (const auto& entry : self->open) {
    if (entry.second != window) continue;
    g_autoptr(FlValue) about = fl_value_new_map();
    fl_value_set_string_take(about, "view", fl_value_new_int(entry.first));
    if (has_focus != nullptr) {
      fl_value_set_string(about, "hasFocus", has_focus);
    }
    fl_method_channel_invoke_method(self->channel, method, about, nullptr,
                                    nullptr, nullptr);
    return;
  }
}

// The app stops drawing in the view first, and then asks to close the window.
gboolean delete_cb(GtkWidget* window, GdkEvent* event, gpointer data) {
  tell(static_cast<StreamWindows*>(data), "closing", window, nullptr);
  return TRUE;
}

gboolean focus_cb(GtkWidget* window, GdkEventFocus* event, gpointer data) {
  g_autoptr(FlValue) has_focus = fl_value_new_bool(event->in);
  tell(static_cast<StreamWindows*>(data), "focus", window, has_focus);
  return FALSE;
}

// The keyboard is back in the app's own window.
gboolean main_focus_cb(GtkWidget* window, GdkEventFocus* event, gpointer data) {
  auto* self = static_cast<StreamWindows*>(data);
  g_autoptr(FlValue) about = fl_value_new_map();
  fl_value_set_string_take(about, "view", fl_value_new_int(self->main_view));
  fl_value_set_string_take(about, "hasFocus", fl_value_new_bool(TRUE));
  fl_method_channel_invoke_method(self->channel, "focus", about, nullptr,
                                  nullptr, nullptr);
  return FALSE;
}

bool is_hidden(GdkWindowState state) {
  return (state & (GDK_WINDOW_STATE_ICONIFIED | GDK_WINDOW_STATE_WITHDRAWN)) !=
         0;
}

void tell_lifecycle(StreamWindows* self, const char* name) {
  g_autoptr(FlValue) state = fl_value_new_string(name);
  fl_basic_message_channel_send(self->lifecycle, state, nullptr, nullptr,
                                nullptr);
}

// Flutter looks only at the main window. While that is hidden, it would draw
// nothing in the others either.
gboolean main_window_state_cb(GtkWidget* window, GdkEventWindowState* event,
                              gpointer data) {
  auto* self = static_cast<StreamWindows*>(data);
  if (is_hidden(event->new_window_state) && !self->open.empty()) {
    tell_lifecycle(self, "AppLifecycleState.inactive");
  }
  return FALSE;
}

// How long to go on asking for the mouse and the keyboard, in microseconds. A
// key that is still held for another program can be in the way.
constexpr gint64 kGrabTime = 2 * G_USEC_PER_SEC;

struct Grab {
  StreamWindows* self;
  gint64 until;
};

// Runs with each picture, and no more once the window is gone.
gboolean grab_cb(GtkWidget* window, GdkFrameClock* clock, gpointer data) {
  auto* grab = static_cast<Grab*>(data);
  GdkSeat* seat =
      gdk_display_get_default_seat(gtk_widget_get_display(window));
  if (gdk_seat_grab(seat, gtk_widget_get_window(window),
                    GDK_SEAT_CAPABILITY_ALL, TRUE, nullptr, nullptr, nullptr,
                    nullptr) == GDK_GRAB_SUCCESS) {
    g_autoptr(FlValue) has_focus = fl_value_new_bool(TRUE);
    tell(grab->self, "focus", window, has_focus);
    return G_SOURCE_REMOVE;
  }
  if (g_get_monotonic_time() < grab->until) return G_SOURCE_CONTINUE;
  // Nobody could close it: every press goes to the other program.
  tell(grab->self, "noInput", window, nullptr);
  return G_SOURCE_REMOVE;
}

// Lays |window| over all screens. Window managers differ in whether they let a
// window do that, so this one goes past them. Then it gets no keys either,
// unless it asks for them itself. It is only there under X11.
void cover_all(GtkWidget* window) {
  GdkDisplay* display = gtk_widget_get_display(window);
  GdkRectangle all = {};
  for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
    GdkRectangle area;
    gdk_monitor_get_geometry(gdk_display_get_monitor(display, i), &area);
    if (i == 0) {
      all = area;
    } else {
      gdk_rectangle_union(&all, &area, &all);
    }
  }
  gtk_window_move(GTK_WINDOW(window), all.x, all.y);
  gtk_window_set_default_size(GTK_WINDOW(window), all.width, all.height);
}

int64_t open_window(StreamWindows* self, GtkWindow* main_window,
                    const char* title, bool is_full_screen,
                    bool is_over_all) {
  GtkWidget* window =
      gtk_window_new(is_over_all ? GTK_WINDOW_POPUP : GTK_WINDOW_TOPLEVEL);
  gtk_window_set_title(GTK_WINDOW(window), title);
  gtk_window_set_default_size(GTK_WINDOW(window), 960, 540);
  if (is_over_all) {
    cover_all(window);
  } else if (is_full_screen) {
    // On the same screen as the app.
    GdkWindow* main_surface = gtk_widget_get_window(GTK_WIDGET(main_window));
    GdkDisplay* display = gdk_window_get_display(main_surface);
    GdkMonitor* wanted =
        gdk_display_get_monitor_at_window(display, main_surface);
    int monitor = 0;
    for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
      if (gdk_display_get_monitor(display, i) == wanted) monitor = i;
    }
    gtk_window_fullscreen_on_monitor(
        GTK_WINDOW(window), gdk_window_get_screen(main_surface), monitor);
  }

  FlView* view = fl_view_new_for_engine(self->engine);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  const int64_t id = fl_view_get_id(view);
  self->open[id] = window;
  // While the app counts as hidden it draws no more than the first picture, and
  // closing waits for another one. This one could then not be closed.
  GdkWindow* main_surface = gtk_widget_get_window(GTK_WIDGET(main_window));
  if (main_surface != nullptr &&
      is_hidden(gdk_window_get_state(main_surface))) {
    tell_lifecycle(self, "AppLifecycleState.inactive");
  }
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_cb), self);
  g_signal_connect(window, "focus-in-event", G_CALLBACK(focus_cb), self);
  g_signal_connect(window, "focus-out-event", G_CALLBACK(focus_cb), self);
  gtk_widget_realize(window);
  with_free_context([view] { gtk_widget_realize(GTK_WIDGET(view)); });
  gtk_widget_show(window);
  gtk_widget_grab_focus(GTK_WIDGET(view));
  if (is_over_all) {
    gtk_widget_add_tick_callback(
        window, grab_cb,
        new Grab{self, g_get_monotonic_time() + kGrabTime},
        [](gpointer data) { delete static_cast<Grab*>(data); });
  }
  return id;
}

void call_cb(FlMethodChannel* channel, FlMethodCall* call, gpointer data) {
  auto* main_window = GTK_WINDOW(data);
  auto* self = static_cast<StreamWindows*>(
      g_object_get_data(G_OBJECT(main_window), "stream-windows"));
  const char* method = fl_method_call_get_name(call);
  FlValue* about = fl_method_call_get_args(call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (strcmp(method, "open") == 0) {
    const int64_t view = open_window(
        self, main_window,
        fl_value_get_string(fl_value_lookup_string(about, "title")),
        fl_value_get_bool(fl_value_lookup_string(about, "isFullScreen")),
        fl_value_get_bool(fl_value_lookup_string(about, "isOverAll")));
    g_autoptr(FlValue) result = fl_value_new_int(view);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    fl_method_call_respond(call, response, nullptr);
    return;
  }

  auto found =
      self->open.find(fl_value_get_int(fl_value_lookup_string(about, "view")));
  if (found != self->open.end()) {
    GtkWidget* window = found->second;
    if (strcmp(method, "close") == 0) {
      self->open.erase(found);
      const bool was_over_all =
          gtk_window_get_window_type(GTK_WINDOW(window)) == GTK_WINDOW_POPUP;
      if (was_over_all) {
        gdk_seat_ungrab(
            gdk_display_get_default_seat(gtk_widget_get_display(window)));
      }
      destroy_window(window);
      // It never lost the keyboard, as far as the system knows.
      if (was_over_all && gtk_window_is_active(main_window)) {
        main_focus_cb(GTK_WIDGET(main_window), nullptr, self);
      }
      // Now nothing of the app can be seen any more.
      GdkWindow* main_surface = gtk_widget_get_window(GTK_WIDGET(main_window));
      if (self->open.empty() && main_surface != nullptr &&
          is_hidden(gdk_window_get_state(main_surface))) {
        tell_lifecycle(self, "AppLifecycleState.hidden");
      }
    } else if (strcmp(method, "setFullScreen") == 0) {
      if (fl_value_get_bool(fl_value_lookup_string(about, "isFullScreen"))) {
        gtk_window_fullscreen(GTK_WINDOW(window));
      } else {
        gtk_window_unfullscreen(GTK_WINDOW(window));
      }
    }
  }
  response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  fl_method_call_respond(call, response, nullptr);
}

void main_destroyed_cb(GtkWidget* main_window, gpointer data) {
  auto* self = static_cast<StreamWindows*>(data);
  auto open = std::move(self->open);
  self->open.clear();
  for (const auto& entry : open) gtk_widget_destroy(entry.second);
}

void free_cb(gpointer data) {
  auto* self = static_cast<StreamWindows*>(data);
  g_object_unref(self->channel);
  g_object_unref(self->lifecycle);
  g_object_unref(self->engine);
  delete self;
}

}  // namespace

void stream_windows_start(GtkWindow* main_window, FlView* main_view) {
  auto* self = new StreamWindows();
  self->engine = FL_ENGINE(g_object_ref(fl_view_get_engine(main_view)));
  self->main_view = fl_view_get_id(main_view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(self->engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(messenger, "null9/stream_windows",
                                        FL_METHOD_CODEC(codec));
  g_autoptr(FlStringCodec) text = fl_string_codec_new();
  self->lifecycle = fl_basic_message_channel_new(messenger, "flutter/lifecycle",
                                                 FL_MESSAGE_CODEC(text));
  g_object_set_data_full(G_OBJECT(main_window), "stream-windows", self,
                         free_cb);
  fl_method_channel_set_method_call_handler(self->channel, call_cb, main_window,
                                            nullptr);
  g_signal_connect(main_window, "destroy", G_CALLBACK(main_destroyed_cb), self);
  g_signal_connect(main_window, "focus-in-event", G_CALLBACK(main_focus_cb),
                   self);
  // After Flutter's own look at the same event.
  g_signal_connect_after(main_window, "window-state-event",
                         G_CALLBACK(main_window_state_cb), self);
}
