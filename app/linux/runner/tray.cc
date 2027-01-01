#include "tray.h"

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <unistd.h>

#include <cstring>
#include <initializer_list>
#include <vector>

#include "window_memory.h"

namespace {

constexpr char kName[] = "tray";
constexpr char kItemPath[] = "/StatusNotifierItem";
constexpr char kItemInterface[] = "org.kde.StatusNotifierItem";
constexpr char kMenuPath[] = "/MenuBar";
constexpr char kMenuInterface[] = "com.canonical.dbusmenu";
constexpr char kWatcher[] = "org.kde.StatusNotifierWatcher";
constexpr char kWatcherPath[] = "/StatusNotifierWatcher";
// Only a copy that is hidden has this name, so that starting the app again
// finds it.
constexpr char kHiddenName[] = APPLICATION_ID ".Tray";

constexpr int kOpenEntry = 1;
constexpr int kQuitEntry = 2;
// Only while others see the person.
constexpr int kSeenEntry = 3;
constexpr int kStopCameraEntry = 4;

constexpr char kInterfaces[] = R"xml(
<node>
  <interface name="org.kde.StatusNotifierItem">
    <property name="Category" type="s" access="read"/>
    <property name="Id" type="s" access="read"/>
    <property name="Title" type="s" access="read"/>
    <property name="Status" type="s" access="read"/>
    <property name="IconName" type="s" access="read"/>
    <property name="IconPixmap" type="a(iiay)" access="read"/>
    <property name="ToolTip" type="(sa(iiay)ss)" access="read"/>
    <property name="ItemIsMenu" type="b" access="read"/>
    <property name="Menu" type="o" access="read"/>
    <method name="Activate">
      <arg type="i" direction="in"/>
      <arg type="i" direction="in"/>
    </method>
    <method name="SecondaryActivate">
      <arg type="i" direction="in"/>
      <arg type="i" direction="in"/>
    </method>
  </interface>
  <interface name="com.canonical.dbusmenu">
    <property name="Version" type="u" access="read"/>
    <property name="Status" type="s" access="read"/>
    <property name="TextDirection" type="s" access="read"/>
    <property name="IconThemePath" type="as" access="read"/>
    <method name="GetLayout">
      <arg type="i" direction="in"/>
      <arg type="i" direction="in"/>
      <arg type="as" direction="in"/>
      <arg type="u" direction="out"/>
      <arg type="(ia{sv}av)" direction="out"/>
    </method>
    <method name="GetGroupProperties">
      <arg type="ai" direction="in"/>
      <arg type="as" direction="in"/>
      <arg type="a(ia{sv})" direction="out"/>
    </method>
    <method name="GetProperty">
      <arg type="i" direction="in"/>
      <arg type="s" direction="in"/>
      <arg type="v" direction="out"/>
    </method>
    <method name="Event">
      <arg type="i" direction="in"/>
      <arg type="s" direction="in"/>
      <arg type="v" direction="in"/>
      <arg type="u" direction="in"/>
    </method>
    <method name="EventGroup">
      <arg type="a(isvu)" direction="in"/>
      <arg type="ai" direction="out"/>
    </method>
    <method name="AboutToShow">
      <arg type="i" direction="in"/>
      <arg type="b" direction="out"/>
    </method>
    <method name="AboutToShowGroup">
      <arg type="ai" direction="in"/>
      <arg type="ai" direction="out"/>
      <arg type="ai" direction="out"/>
    </method>
    <signal name="LayoutUpdated">
      <arg type="u"/>
      <arg type="i"/>
    </signal>
  </interface>
</node>
)xml";

struct Tray {
  GtkWindow* window;
  FlMethodChannel* channel;
  // Null if there is no session bus, and so no tray.
  GDBusConnection* bus;
  GDBusNodeInfo* interfaces;
  GCancellable* cancellable;
  // What the person chose.
  gboolean minimizes;
  gboolean closes;
  gboolean is_camera_on;
  // Counts the changes of the menu.
  guint32 menu_revision;
  // Whether something shows the icons.
  gboolean has_host;
  gboolean is_hidden;
  gboolean is_quitting;
  guint watch, host_signal;
  // 0 without an icon.
  guint item, menu, item_name;
  guint hidden_name;
  // 0 when nothing waits.
  guint minimize_idle, lost_timer;
};

Tray* tray_of(GtkWindow* window) {
  return static_cast<Tray*>(g_object_get_data(G_OBJECT(window), kName));
}

gboolean is_x11(GtkWindow* window) {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_DISPLAY(gtk_widget_get_display(GTK_WIDGET(window)));
#else
  return FALSE;
#endif
}

void clear_source(guint* source) {
  if (*source != 0) g_source_remove(*source);
  *source = 0;
}

void open_window(Tray* self) {
  if (self->is_hidden) {
    self->is_hidden = FALSE;
    g_clear_handle_id(&self->hidden_name, g_bus_unown_name);
    gtk_window_deiconify(self->window);
    window_memory_return(self->window);
    gtk_widget_show(GTK_WIDGET(self->window));
  }
  gtk_window_present(self->window);
}

void hide_window(Tray* self) {
  if (self->is_hidden) return;
  window_memory_stop(self->window);
  self->is_hidden = TRUE;
  gtk_widget_hide(GTK_WIDGET(self->window));
  self->hidden_name = g_bus_own_name_on_connection(
      self->bus, kHiddenName, G_BUS_NAME_OWNER_FLAGS_NONE, nullptr, nullptr,
      nullptr, nullptr);
}

void choose_entry(Tray* self, int entry) {
  if (entry == kOpenEntry) {
    open_window(self);
  } else if (entry == kStopCameraEntry) {
    // The app ignores it if the camera is off by now.
    fl_method_channel_invoke_method(self->channel, "stopCamera", nullptr,
                                    nullptr, nullptr, nullptr);
  } else if (entry == kQuitEntry) {
    // The same way as without a tray.
    self->is_quitting = TRUE;
    gtk_window_close(self->window);
  }
}

// The picture in the size of common trays, and larger for sharp screens.
GVariant* icon() {
  GVariantBuilder pictures;
  g_variant_builder_init(&pictures, G_VARIANT_TYPE("a(iiay)"));
  g_autofree gchar* program = g_file_read_link("/proc/self/exe", nullptr);
  g_autofree gchar* folder = g_path_get_dirname(program ? program : ".");
  g_autofree gchar* path =
      g_build_filename(folder, "data", "tray.png", nullptr);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GdkPixbuf) whole = gdk_pixbuf_new_from_file(path, &error);
  if (whole == nullptr) {
    g_warning("The tray icon was not read: %s", error->message);
    return g_variant_builder_end(&pictures);
  }
  for (const int size : {22, 24, 32, 48, 96}) {
    g_autoptr(GdkPixbuf) scaled =
        gdk_pixbuf_scale_simple(whole, size, size, GDK_INTERP_HYPER);
    g_autoptr(GdkPixbuf) picture =
        gdk_pixbuf_add_alpha(scaled, FALSE, 0, 0, 0);
    const guint8* pixels = gdk_pixbuf_read_pixels(picture);
    const int stride = gdk_pixbuf_get_rowstride(picture);
    g_autofree guint8* argb = g_new(guint8, size * size * 4);
    for (int y = 0; y < size; y++) {
      for (int x = 0; x < size; x++) {
        const guint8* from = pixels + y * stride + x * 4;
        guint8* to = argb + (y * size + x) * 4;
        to[0] = from[3];
        memcpy(to + 1, from, 3);
      }
    }
    g_variant_builder_add(&pictures, "(ii@ay)", size, size,
                          g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, argb,
                                                    size * size * 4, 1));
  }
  return g_variant_builder_end(&pictures);
}

GVariant* item_property_cb(GDBusConnection*, const gchar*, const gchar*,
                           const gchar*, const gchar* name, GError** error,
                           gpointer) {
  if (strcmp(name, "Category") == 0) {
    return g_variant_new_string("Communications");
  }
  if (strcmp(name, "Id") == 0) return g_variant_new_string(APPLICATION_ID);
  if (strcmp(name, "Title") == 0) return g_variant_new_string("Null9");
  if (strcmp(name, "Status") == 0) return g_variant_new_string("Active");
  if (strcmp(name, "IconPixmap") == 0) return icon();
  if (strcmp(name, "ToolTip") == 0) {
    return g_variant_new("(s@a(iiay)ss)", "",
                         g_variant_new_array(G_VARIANT_TYPE("(iiay)"), nullptr, 0),
                         "Null9", "");
  }
  if (strcmp(name, "ItemIsMenu") == 0) return g_variant_new_boolean(FALSE);
  if (strcmp(name, "Menu") == 0) return g_variant_new_object_path(kMenuPath);
  // The icon has no name, because the app may run without being installed.
  return g_variant_new_string("");
}

void item_call_cb(GDBusConnection*, const gchar*, const gchar*, const gchar*,
                  const gchar* method, GVariant*, GDBusMethodInvocation* call,
                  gpointer data) {
  open_window(static_cast<Tray*>(data));
  g_dbus_method_invocation_return_value(call, nullptr);
}

const char* label_of(int entry) {
  switch (entry) {
    case kOpenEntry:
      return "Open Null9";
    case kQuitEntry:
      return "Quit Null9";
    case kSeenEntry:
      return "Others see you";
    case kStopCameraEntry:
      return "Stop camera";
    default:
      return nullptr;
  }
}

GVariant* properties_of(int entry) {
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE_VARDICT);
  if (const char* label = label_of(entry)) {
    g_variant_builder_add(&builder, "{sv}", "label",
                          g_variant_new_string(label));
    if (entry == kSeenEntry) {
      g_variant_builder_add(&builder, "{sv}", "enabled",
                            g_variant_new_boolean(FALSE));
    }
  } else {
    g_variant_builder_add(&builder, "{sv}", "children-display",
                          g_variant_new_string("submenu"));
  }
  return g_variant_builder_end(&builder);
}

// The entries from top to bottom.
std::vector<int> entries_of(Tray* self) {
  if (!self->is_camera_on) return {kOpenEntry, kQuitEntry};
  return {kSeenEntry, kStopCameraEntry, kOpenEntry, kQuitEntry};
}

GVariant* layout_of(Tray* self, int entry, gboolean with_children) {
  GVariantBuilder children;
  g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
  if (entry == 0 && with_children) {
    for (const int child : entries_of(self)) {
      g_variant_builder_add(&children, "v", layout_of(self, child, FALSE));
    }
  }
  return g_variant_new("(i@a{sv}av)", entry, properties_of(entry), &children);
}

GVariant* menu_property_cb(GDBusConnection*, const gchar*, const gchar*,
                           const gchar*, const gchar* name, GError** error,
                           gpointer) {
  if (strcmp(name, "Version") == 0) return g_variant_new_uint32(3);
  if (strcmp(name, "Status") == 0) return g_variant_new_string("normal");
  if (strcmp(name, "TextDirection") == 0) return g_variant_new_string("ltr");
  return g_variant_new_strv(nullptr, 0);
}

void menu_call_cb(GDBusConnection*, const gchar*, const gchar*, const gchar*,
                  const gchar* method, GVariant* about,
                  GDBusMethodInvocation* call, gpointer data) {
  auto* self = static_cast<Tray*>(data);
  GVariant* answer = nullptr;
  int chosen = 0;
  if (strcmp(method, "GetLayout") == 0) {
    gint32 parent, depth;
    g_variant_get_child(about, 0, "i", &parent);
    g_variant_get_child(about, 1, "i", &depth);
    answer = g_variant_new("(u@(ia{sv}av))", self->menu_revision,
                           layout_of(self, parent, depth != 0));
  } else if (strcmp(method, "GetGroupProperties") == 0) {
    GVariantBuilder all;
    g_variant_builder_init(&all, G_VARIANT_TYPE("a(ia{sv})"));
    g_autoptr(GVariant) entries = g_variant_get_child_value(about, 0);
    // None means all of them.
    if (g_variant_n_children(entries) == 0) {
      g_variant_builder_add(&all, "(i@a{sv})", 0, properties_of(0));
      for (const int entry : entries_of(self)) {
        g_variant_builder_add(&all, "(i@a{sv})", entry, properties_of(entry));
      }
    }
    GVariantIter iter;
    g_variant_iter_init(&iter, entries);
    gint32 entry;
    while (g_variant_iter_next(&iter, "i", &entry)) {
      if (entry != 0 && label_of(entry) == nullptr) continue;
      g_variant_builder_add(&all, "(i@a{sv})", entry, properties_of(entry));
    }
    answer = g_variant_new("(a(ia{sv}))", &all);
  } else if (strcmp(method, "GetProperty") == 0) {
    gint32 entry;
    const gchar* name;
    g_variant_get(about, "(i&s)", &entry, &name);
    g_autoptr(GVariant) all = g_variant_ref_sink(properties_of(entry));
    g_autoptr(GVariant) value = g_variant_lookup_value(all, name, nullptr);
    if (value == nullptr) {
      g_dbus_method_invocation_return_error_literal(
          call, G_DBUS_ERROR, G_DBUS_ERROR_INVALID_ARGS, "No such property");
      return;
    }
    answer = g_variant_new("(v)", value);
  } else if (strcmp(method, "Event") == 0) {
    gint32 entry;
    const gchar* event;
    g_variant_get(about, "(i&svu)", &entry, &event, nullptr, nullptr);
    if (strcmp(event, "clicked") == 0) chosen = entry;
  } else if (strcmp(method, "EventGroup") == 0) {
    g_autoptr(GVariant) events = g_variant_get_child_value(about, 0);
    GVariantIter iter;
    g_variant_iter_init(&iter, events);
    gint32 entry;
    const gchar* event;
    while (g_variant_iter_next(&iter, "(i&svu)", &entry, &event, nullptr,
                               nullptr)) {
      if (strcmp(event, "clicked") == 0) chosen = entry;
    }
    answer = g_variant_new("(ai)", nullptr);
  } else if (strcmp(method, "AboutToShow") == 0) {
    answer = g_variant_new("(b)", FALSE);
  } else {
    answer = g_variant_new("(aiai)", nullptr, nullptr);
  }
  g_dbus_method_invocation_return_value(call, answer);
  // Last, because the app may end here.
  choose_entry(self, chosen);
}

constexpr GDBusInterfaceVTable kItemTable = {item_call_cb, item_property_cb,
                                             nullptr, {}};
constexpr GDBusInterfaceVTable kMenuTable = {menu_call_cb, menu_property_cb,
                                             nullptr, {}};

void item_named_cb(GDBusConnection* bus, const gchar* name, gpointer) {
  g_dbus_connection_call(bus, kWatcher, kWatcherPath, kWatcher,
                         "RegisterStatusNotifierItem",
                         g_variant_new("(s)", name), nullptr,
                         G_DBUS_CALL_FLAGS_NO_AUTO_START, -1, nullptr, nullptr,
                         nullptr);
}

void remove_icon(Tray* self) {
  // Trays drop the icon when its name is gone.
  g_clear_handle_id(&self->item_name, g_bus_unown_name);
  if (self->item != 0) {
    g_dbus_connection_unregister_object(self->bus, self->item);
  }
  if (self->menu != 0) {
    g_dbus_connection_unregister_object(self->bus, self->menu);
  }
  self->item = self->menu = 0;
}

gboolean has_icon(Tray* self) { return self->item_name != 0; }

// Shows the icon if it is wanted and there is a tray, and removes it otherwise.
void update_icon(Tray* self) {
  const gboolean is_wanted =
      self->has_host && (self->minimizes || self->closes || self->is_hidden);
  if (is_wanted == has_icon(self)) return;
  if (!is_wanted) {
    remove_icon(self);
    return;
  }
  self->item = g_dbus_connection_register_object(
      self->bus, kItemPath, self->interfaces->interfaces[0], &kItemTable, self,
      nullptr, nullptr);
  self->menu = g_dbus_connection_register_object(
      self->bus, kMenuPath, self->interfaces->interfaces[1], &kMenuTable, self,
      nullptr, nullptr);
  if (self->item == 0 || self->menu == 0) {
    remove_icon(self);
    return;
  }
  g_autofree gchar* name =
      g_strdup_printf("org.kde.StatusNotifierItem-%d-1", getpid());
  self->item_name = g_bus_own_name_on_connection(
      self->bus, name, G_BUS_NAME_OWNER_FLAGS_NONE, item_named_cb, nullptr,
      nullptr, nullptr);
}

void set_camera(Tray* self, gboolean is_on) {
  if (self->is_camera_on == is_on) return;
  self->is_camera_on = is_on;
  self->menu_revision++;
  if (self->menu == 0) return;
  g_dbus_connection_emit_signal(
      self->bus, nullptr, kMenuPath, kMenuInterface, "LayoutUpdated",
      g_variant_new("(ui)", self->menu_revision, 0), nullptr);
}

gboolean lost_cb(gpointer data) {
  auto* self = static_cast<Tray*>(data);
  self->lost_timer = 0;
  if (self->is_hidden) open_window(self);
  return G_SOURCE_REMOVE;
}

void set_has_host(Tray* self, gboolean has_host) {
  self->has_host = has_host;
  update_icon(self);
  clear_source(&self->lost_timer);
  // Desktops start their panel again after a crash or an update. If it stays
  // away, nothing else could bring the window back.
  if (!has_host && self->is_hidden) {
    self->lost_timer = g_timeout_add_seconds(10, lost_cb, self);
  }
}

void host_known_cb(GObject* bus, GAsyncResult* result, gpointer data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) answer = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(bus), result, &error);
  // Then |data| may be gone.
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return;
  if (answer == nullptr) return;
  g_autoptr(GVariant) value = nullptr;
  g_variant_get(answer, "(v)", &value);
  set_has_host(static_cast<Tray*>(data),
               g_variant_is_of_type(value, G_VARIANT_TYPE_BOOLEAN) &&
                   g_variant_get_boolean(value));
}

void ask_for_host(Tray* self) {
  g_dbus_connection_call(
      self->bus, kWatcher, kWatcherPath, "org.freedesktop.DBus.Properties",
      "Get", g_variant_new("(ss)", kWatcher, "IsStatusNotifierHostRegistered"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NO_AUTO_START, -1,
      self->cancellable, host_known_cb, self);
}

void watcher_appeared_cb(GDBusConnection*, const gchar*, const gchar*,
                         gpointer data) {
  ask_for_host(static_cast<Tray*>(data));
}

void watcher_vanished_cb(GDBusConnection*, const gchar*, gpointer data) {
  set_has_host(static_cast<Tray*>(data), FALSE);
}

void host_changed_cb(GDBusConnection*, const gchar*, const gchar*,
                     const gchar*, const gchar* signal, GVariant*,
                     gpointer data) {
  if (g_str_has_prefix(signal, "StatusNotifierHost")) {
    ask_for_host(static_cast<Tray*>(data));
  }
}

gboolean delete_cb(GtkWidget*, GdkEvent*, gpointer data) {
  auto* self = static_cast<Tray*>(data);
  if (self->is_quitting || !self->closes || !has_icon(self)) return FALSE;
  hide_window(self);
  return TRUE;
}

gboolean minimize_cb(gpointer data) {
  auto* self = static_cast<Tray*>(data);
  self->minimize_idle = 0;
  hide_window(self);
  return G_SOURCE_REMOVE;
}

gboolean state_cb(GtkWidget*, GdkEventWindowState* event, gpointer data) {
  auto* self = static_cast<Tray*>(data);
  if ((event->changed_mask & GDK_WINDOW_STATE_ICONIFIED) == 0) return FALSE;
  clear_source(&self->minimize_idle);
  if ((event->new_window_state & GDK_WINDOW_STATE_ICONIFIED) != 0 &&
      self->minimizes && has_icon(self) && !self->is_hidden) {
    // Once everyone else has heard of this event.
    self->minimize_idle = g_idle_add(minimize_cb, self);
  }
  return FALSE;
}

void free_tray(gpointer data) {
  auto* self = static_cast<Tray*>(data);
  clear_source(&self->minimize_idle);
  clear_source(&self->lost_timer);
  g_cancellable_cancel(self->cancellable);
  if (self->bus != nullptr) {
    remove_icon(self);
    g_clear_handle_id(&self->hidden_name, g_bus_unown_name);
    g_bus_unwatch_name(self->watch);
    g_dbus_connection_signal_unsubscribe(self->bus, self->host_signal);
  }
  g_clear_pointer(&self->interfaces, g_dbus_node_info_unref);
  g_clear_object(&self->cancellable);
  g_clear_object(&self->channel);
  g_clear_object(&self->bus);
  delete self;
}

}  // namespace

void tray_start(GtkWindow* window) {
  auto* self = new Tray();
  self->window = window;
  self->menu_revision = 1;
  self->cancellable = g_cancellable_new();
  g_object_set_data_full(G_OBJECT(window), kName, self, free_tray);
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_cb), self);
  g_signal_connect(window, "window-state-event", G_CALLBACK(state_cb), self);

  self->bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (self->bus == nullptr) return;
  self->interfaces = g_dbus_node_info_new_for_xml(kInterfaces, nullptr);
  self->host_signal = g_dbus_connection_signal_subscribe(
      self->bus, kWatcher, kWatcher, nullptr, kWatcherPath, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, host_changed_cb, self, nullptr);
  self->watch = g_bus_watch_name_on_connection(
      self->bus, kWatcher, G_BUS_NAME_WATCHER_FLAGS_NONE, watcher_appeared_cb,
      watcher_vanished_cb, self, nullptr);
}

void tray_use_channel(GtkWindow* window, FlMethodChannel* channel) {
  g_set_object(&tray_of(window)->channel, channel);
}

FlMethodResponse* tray_answer(GtkWindow* window, FlMethodCall* call) {
  Tray* self = tray_of(window);
  const gchar* method = fl_method_call_get_name(call);
  if (strcmp(method, "setTray") == 0) {
    FlValue* about = fl_method_call_get_args(call);
    self->minimizes =
        fl_value_get_bool(fl_value_lookup_string(about, "minimizes"));
    self->closes = fl_value_get_bool(fl_value_lookup_string(about, "closes"));
    update_icon(self);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  if (strcmp(method, "setTrayCamera") == 0) {
    set_camera(self, fl_value_get_bool(fl_method_call_get_args(call)));
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  if (strcmp(method, "traySupport") == 0) {
    g_autoptr(FlValue) support = fl_value_new_map();
    fl_value_set_string_take(support, "canClose",
                             fl_value_new_bool(self->has_host));
    // GTK never hears from Wayland that a window was minimized.
    fl_value_set_string_take(
        support, "canMinimize",
        fl_value_new_bool(self->has_host && is_x11(window)));
    return FL_METHOD_RESPONSE(fl_method_success_response_new(support));
  }
  return nullptr;
}

void tray_open(GtkWindow* window) { open_window(tray_of(window)); }

gboolean tray_open_other() {
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (bus == nullptr) return FALSE;
  // A copy that hangs must not keep the person from starting a new one.
  g_autoptr(GVariant) answer = g_dbus_connection_call_sync(
      bus, kHiddenName, kItemPath, kItemInterface, "Activate",
      g_variant_new("(ii)", 0, 0), nullptr, G_DBUS_CALL_FLAGS_NO_AUTO_START,
      2000, nullptr, nullptr);
  return answer != nullptr;
}
