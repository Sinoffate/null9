#include "youtube_window.h"

#include <dlfcn.h>

#include <cstring>

#include "../../native/youtube/youtube_linux.h"

namespace {

struct YoutubeWindow {
  GtkOverlay* over;
  FlMethodChannel* channel;
  YoutubeNew make = nullptr;
  YoutubeSay say = nullptr;
  YoutubeNews news = {};
  GtkWidget* view = nullptr;
  int64_t number = 0;
  // In pixels of the screen.
  GdkRectangle place = {};
};

void tell_cb(const char* method, const char* text, void* data) {
  auto* self = static_cast<YoutubeWindow*>(data);
  // What is not text can't go through the channel.
  if (!g_utf8_validate(text, -1, nullptr)) return;
  g_autoptr(FlValue) about = fl_value_new_map();
  fl_value_set_string_take(about, "number", fl_value_new_int(self->number));
  fl_value_set_string_take(about, "text", fl_value_new_string(text));
  fl_method_channel_invoke_method(self->channel, method, about, nullptr,
                                  nullptr, nullptr);
}

bool load(YoutubeWindow* self) {
  if (self->make != nullptr) return true;
  g_autofree char* program = g_file_read_link("/proc/self/exe", nullptr);
  if (program == nullptr) return false;
  g_autofree char* folder = g_path_get_dirname(program);
  g_autofree char* path =
      g_build_filename(folder, "lib", "libnull9_youtube.so", nullptr);
  // WebKit can't be taken out of a program again.
  void* library = dlopen(path, RTLD_NOW | RTLD_LOCAL | RTLD_NODELETE);
  if (library == nullptr) {
    g_message("No web view for YouTube: %s", dlerror());
    return false;
  }
  void* make = dlsym(library, "null9_youtube_new");
  void* say = dlsym(library, "null9_youtube_say");
  if (make == nullptr || say == nullptr) return false;
  self->make = reinterpret_cast<YoutubeNew>(make);
  self->say = reinterpret_cast<YoutubeSay>(say);
  return true;
}

gboolean place_cb(GtkOverlay* over, GtkWidget* child, GdkRectangle* to,
                  gpointer data) {
  auto* self = static_cast<YoutubeWindow*>(data);
  if (child != self->view) return FALSE;
  const int scale = gtk_widget_get_scale_factor(GTK_WIDGET(over));
  *to = {self->place.x / scale, self->place.y / scale,
         self->place.width / scale, self->place.height / scale};
  return TRUE;
}

// The keyboard goes back to the app.
void leave(YoutubeWindow* self) {
  GtkWidget* window = gtk_widget_get_toplevel(GTK_WIDGET(self->over));
  GtkWidget* focus = gtk_window_get_focus(GTK_WINDOW(window));
  if (focus != nullptr && (focus == self->view ||
                           gtk_widget_is_ancestor(focus, self->view))) {
    gtk_widget_grab_focus(gtk_bin_get_child(GTK_BIN(self->over)));
  }
}

void close_view(YoutubeWindow* self) {
  if (self->view == nullptr) return;
  leave(self);
  GtkWidget* view = self->view;
  self->view = nullptr;
  gtk_widget_destroy(view);
}

void call_cb(FlMethodChannel* channel, FlMethodCall* call, gpointer data) {
  auto* self = static_cast<YoutubeWindow*>(data);
  const char* method = fl_method_call_get_name(call);
  FlValue* about = fl_method_call_get_args(call);
  const auto number = [about](const char* name) {
    return static_cast<int>(
        fl_value_get_int(fl_value_lookup_string(about, name)));
  };
  g_autoptr(FlValue) answer = nullptr;
  if (strcmp(method, "open") == 0) {
    close_view(self);
    self->number = fl_value_get_int(fl_value_lookup_string(about, "number"));
    if (load(self)) {
      self->view = self->make(
          fl_value_get_string(fl_value_lookup_string(about, "page")),
          &self->news);
    }
    if (self->view != nullptr) {
      gtk_widget_set_no_show_all(self->view, TRUE);
      gtk_overlay_add_overlay(self->over, self->view);
    }
    answer = fl_value_new_bool(self->view != nullptr);
  } else if (strcmp(method, "close") == 0) {
    close_view(self);
  } else if (self->view == nullptr) {
    // It has gone in the meantime.
  } else if (strcmp(method, "show") == 0) {
    self->place = {number("x"), number("y"), number("width"),
                   number("height")};
    gtk_widget_show(self->view);
    gtk_widget_queue_resize(GTK_WIDGET(self->over));
  } else if (strcmp(method, "hide") == 0) {
    leave(self);
    gtk_widget_hide(self->view);
  } else if (strcmp(method, "say") == 0) {
    self->say(self->view, fl_value_get_string(about));
  }
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_success_response_new(answer));
  fl_method_call_respond(call, response, nullptr);
}

}  // namespace

void youtube_window_start(GtkWindow* window, GtkOverlay* over,
                          FlBinaryMessenger* messenger) {
  auto* self = new YoutubeWindow();
  self->over = over;
  self->news = {tell_cb, self};
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(messenger, "null9/youtube",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, call_cb, self,
                                            nullptr);
  g_signal_connect(over, "get-child-position", G_CALLBACK(place_cb), self);
  // Before its parts go, while the app can still be told.
  g_signal_connect_swapped(window, "destroy", G_CALLBACK(close_view), self);
  g_object_set_data_full(G_OBJECT(window), "youtube-window", self,
                         [](gpointer data) {
                           auto* self = static_cast<YoutubeWindow*>(data);
                           g_object_unref(self->channel);
                           delete self;
                         });
}
