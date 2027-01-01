#include "links.h"

#include <cstring>

#include "tray.h"

namespace {

constexpr char kScheme[] = "null9:";
// No invite is near this long.
constexpr gsize kLongest = 1024;
constexpr char kLinksName[] = APPLICATION_ID ".Links";
constexpr char kPath[] = "/Links";

constexpr char kInterface[] = R"xml(
<node>
  <interface name="io.github.sinoffate.null9.Links">
    <method name="Open">
      <arg type="s" direction="in"/>
    </method>
  </interface>
</node>
)xml";

struct Links {
  GtkWindow* window;
  FlMethodChannel* channel;
  GDBusConnection* bus;
  guint object, name;
};

gboolean is_link(const gchar* text) {
  return g_ascii_strncasecmp(text, kScheme, strlen(kScheme)) == 0 &&
         strlen(text) <= kLongest;
}

void call_cb(GDBusConnection*, const gchar*, const gchar*, const gchar*,
             const gchar*, GVariant* about, GDBusMethodInvocation* call,
             gpointer data) {
  auto* self = static_cast<Links*>(data);
  const gchar* link;
  g_variant_get(about, "(&s)", &link);
  tray_open(self->window);
  if (is_link(link)) {
    g_autoptr(FlValue) argument = fl_value_new_string(link);
    fl_method_channel_invoke_method(self->channel, "open", argument, nullptr,
                                    nullptr, nullptr);
  }
  g_dbus_method_invocation_return_value(call, nullptr);
}

constexpr GDBusInterfaceVTable kTable = {call_cb, nullptr, nullptr, {}};

void free_links(gpointer data) {
  auto* self = static_cast<Links*>(data);
  if (self->name != 0) g_bus_unown_name(self->name);
  if (self->object != 0) {
    g_dbus_connection_unregister_object(self->bus, self->object);
  }
  g_clear_object(&self->channel);
  g_clear_object(&self->bus);
  delete self;
}

}  // namespace

void links_start(GtkWindow* window, FlBinaryMessenger* messenger) {
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (bus == nullptr) return;
  auto* self = new Links();
  self->window = window;
  self->bus = G_DBUS_CONNECTION(g_object_ref(bus));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel =
      fl_method_channel_new(messenger, "null9/links", FL_METHOD_CODEC(codec));
  g_object_set_data_full(G_OBJECT(window), "links", self, free_links);

  g_autoptr(GDBusNodeInfo) node =
      g_dbus_node_info_new_for_xml(kInterface, nullptr);
  self->object = g_dbus_connection_register_object(
      bus, kPath, node->interfaces[0], &kTable, self, nullptr, nullptr);
  if (self->object == 0) return;
  self->name =
      g_bus_own_name_on_connection(bus, kLinksName, G_BUS_NAME_OWNER_FLAGS_NONE,
                                   nullptr, nullptr, nullptr, nullptr);
}

gboolean links_open_other(gchar** arguments) {
  for (gchar** argument = arguments; *argument != nullptr; argument++) {
    if (!is_link(*argument) || !g_utf8_validate(*argument, -1, nullptr)) {
      continue;
    }
    g_autoptr(GDBusConnection) bus =
        g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    if (bus == nullptr) return FALSE;
    // A copy that hangs must not keep the person from starting a new one.
    g_autoptr(GVariant) answer = g_dbus_connection_call_sync(
        bus, kLinksName, kPath, "io.github.sinoffate.null9.Links", "Open",
        g_variant_new("(s)", *argument), nullptr,
        G_DBUS_CALL_FLAGS_NO_AUTO_START, 2000, nullptr, nullptr);
    return answer != nullptr;
  }
  return FALSE;
}
