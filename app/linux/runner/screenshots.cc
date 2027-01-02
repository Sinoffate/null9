#include "screenshots.h"

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <cstring>
#include <utility>
#include <vector>

namespace {

// How long a desktop may take until it draws our windows no more.
constexpr guint kUntilHidden = 200;

struct Asked {
  FlMethodCall* call;
  // Each with how visible it was.
  std::vector<std::pair<GtkWidget*, double>> hidden;
};

void answer_error(FlMethodCall* call, const char* code) {
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
      fl_method_error_response_new(code, nullptr, nullptr));
  fl_method_call_respond(call, response, nullptr);
}

// Red, green, blue and alpha, a byte each, row by row. Nothing shines through.
FlValue* pixels_of(GdkPixbuf* picture) {
  const int width = gdk_pixbuf_get_width(picture);
  const int height = gdk_pixbuf_get_height(picture);
  const int channels = gdk_pixbuf_get_n_channels(picture);
  const int stride = gdk_pixbuf_get_rowstride(picture);
  const guint8* from = gdk_pixbuf_read_pixels(picture);
  std::vector<uint8_t> pixels(static_cast<size_t>(width) * height * 4);
  uint8_t* to = pixels.data();
  for (int row = 0; row < height; row++) {
    const guint8* pixel = from + static_cast<size_t>(row) * stride;
    for (int i = 0; i < width; i++, pixel += channels, to += 4) {
      memcpy(to, pixel, 3);
      to[3] = 255;
    }
  }
  return fl_value_new_uint8_list(pixels.data(), pixels.size());
}

// Null if the system gives no picture.
FlValue* take(GdkDisplay* display) {
  GdkWindow* root =
      gdk_screen_get_root_window(gdk_display_get_default_screen(display));
  g_autoptr(FlValue) screens = fl_value_new_list();
  for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
    GdkMonitor* monitor = gdk_display_get_monitor(display, i);
    GdkRectangle area;
    gdk_monitor_get_geometry(monitor, &area);
    g_autoptr(GdkPixbuf) picture =
        gdk_pixbuf_get_from_window(root, area.x, area.y, area.width, area.height);
    if (picture == nullptr) continue;
    // GTK has one scale for all screens here, and counts places in it.
    const int scale = gdk_window_get_scale_factor(root);
    FlValue* screen = fl_value_new_map();
    fl_value_set_string_take(screen, "left", fl_value_new_int(area.x * scale));
    fl_value_set_string_take(screen, "top", fl_value_new_int(area.y * scale));
    fl_value_set_string_take(screen, "width",
                             fl_value_new_int(gdk_pixbuf_get_width(picture)));
    fl_value_set_string_take(screen, "height",
                             fl_value_new_int(gdk_pixbuf_get_height(picture)));
    fl_value_set_string_take(screen, "scale", fl_value_new_float(scale));
    fl_value_set_string_take(screen, "pixels", pixels_of(picture));
    fl_value_append_take(screens, screen);
  }
  if (fl_value_get_length(screens) == 0) return nullptr;
  return fl_value_ref(screens);
}

gboolean finish_cb(gpointer data) {
  auto* asked = static_cast<Asked*>(data);
  g_autoptr(FlValue) screens = take(gdk_display_get_default());
  for (const auto& hidden : asked->hidden) {
    GtkWidget* window = hidden.first;
    // One that was closed meanwhile is only still there because of us.
    if (!gtk_widget_in_destruction(window)) {
      gtk_widget_set_opacity(window, hidden.second);
    }
    g_object_unref(window);
  }
  if (screens == nullptr) {
    answer_error(asked->call, "noPicture");
  } else {
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(screens));
    fl_method_call_respond(asked->call, response, nullptr);
  }
  g_object_unref(asked->call);
  delete asked;
  return G_SOURCE_REMOVE;
}

bool is_x11(GdkDisplay* display) {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_DISPLAY(display);
#else
  return false;
#endif
}

void call_cb(FlMethodChannel* channel, FlMethodCall* call, gpointer data) {
  if (strcmp(fl_method_call_get_name(call), "take") != 0) {
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    fl_method_call_respond(call, response, nullptr);
    return;
  }
  GdkDisplay* display = gdk_display_get_default();
  if (!is_x11(display)) return answer_error(call, "noPicture");

  FlValue* about = fl_method_call_get_args(call);
  auto* asked = new Asked{FL_METHOD_CALL(g_object_ref(call)), {}};
  if (fl_value_get_bool(fl_value_lookup_string(about, "withoutOwnWindows"))) {
    g_autoptr(GList) windows = gtk_window_list_toplevels();
    for (GList* one = windows; one != nullptr; one = one->next) {
      GtkWidget* window = GTK_WIDGET(one->data);
      GdkWindow* surface = gtk_widget_get_window(window);
      if (surface == nullptr || !gtk_widget_get_visible(window)) continue;
      if ((gdk_window_get_state(surface) & GDK_WINDOW_STATE_ICONIFIED) != 0) {
        continue;
      }
      asked->hidden.emplace_back(GTK_WIDGET(g_object_ref(window)),
                                 gtk_widget_get_opacity(window));
    }
    // Only a desktop with window effects can draw what is behind them.
    if (!asked->hidden.empty() &&
        !gdk_screen_is_composited(gdk_display_get_default_screen(display))) {
      for (const auto& entry : asked->hidden) g_object_unref(entry.first);
      g_object_unref(asked->call);
      delete asked;
      return answer_error(call, "ownWindowsStay");
    }
    for (const auto& entry : asked->hidden) {
      gtk_widget_set_opacity(entry.first, 0);
    }
  }
  if (asked->hidden.empty()) {
    finish_cb(asked);
  } else {
    g_timeout_add(kUntilHidden, finish_cb, asked);
  }
}

}  // namespace

void screenshots_start(GtkWindow* main_window, FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "null9/screenshots", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, call_cb, nullptr, nullptr);
  g_object_set_data_full(G_OBJECT(main_window), "screenshots", channel,
                         g_object_unref);
}
