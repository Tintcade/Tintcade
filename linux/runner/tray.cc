// Tintcade's icon in the system tray: a program of its own, so that Tintcade
// itself does not have to stay in memory. It only waits for D-Bus and knows
// nothing but where Tintcade is.
//
//   tintcade-tray <path to tintcade>
//
// The icon is a StatusNotifierItem and its menu a dbusmenu, which KDE, most
// panels and GNOME's AppIndicator extension understand.

#include <gio/gio.h>
#include <glib-unix.h>

#include <csignal>
#include <cstring>
#include <initializer_list>

#include "app_bus.h"
#include "tray_icon.h"

namespace {

constexpr char kWatcher[] = "org.kde.StatusNotifierWatcher";
constexpr char kItemPath[] = "/StatusNotifierItem";
constexpr char kMenuPath[] = "/MenuBar";
constexpr int kOpen = 1;
constexpr int kSeparator = 2;
constexpr int kQuit = 3;

constexpr char kInterfaces[] = R"xml(<node>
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
<method name="Activate"><arg type="i"/><arg type="i"/></method>
<method name="SecondaryActivate"><arg type="i"/><arg type="i"/></method>
<method name="ContextMenu"><arg type="i"/><arg type="i"/></method>
<method name="Scroll"><arg type="i"/><arg type="s"/></method>
</interface>
<interface name="com.canonical.dbusmenu">
<property name="Version" type="u" access="read"/>
<property name="TextDirection" type="s" access="read"/>
<property name="Status" type="s" access="read"/>
<property name="IconThemePath" type="as" access="read"/>
<method name="GetLayout"><arg type="i"/><arg type="i"/><arg type="as"/>
<arg type="u" direction="out"/><arg type="(ia{sv}av)" direction="out"/></method>
<method name="GetGroupProperties"><arg type="ai"/><arg type="as"/>
<arg type="a(ia{sv})" direction="out"/></method>
<method name="GetProperty"><arg type="i"/><arg type="s"/>
<arg type="v" direction="out"/></method>
<method name="Event"><arg type="i"/><arg type="s"/><arg type="v"/><arg type="u"/>
</method>
<method name="EventGroup"><arg type="a(isvu)"/>
<arg type="ai" direction="out"/></method>
<method name="AboutToShow"><arg type="i"/><arg type="b" direction="out"/></method>
<method name="AboutToShowGroup"><arg type="ai"/><arg type="ai" direction="out"/>
<arg type="ai" direction="out"/></method>
<signal name="LayoutUpdated"><arg type="u"/><arg type="i"/></signal>
</interface>
<interface name="dev.noxygalaxy.tintcade.Tray"><method name="Quit"/></interface>
</node>)xml";

// What the menu says, in the language Tintcade has.
const char* open_label = "Open Tintcade";
const char* quit_label = "Quit";

struct Tray {
  GMainLoop* loop;
  GDBusConnection* bus;
  char* app;
  guint leaving;
};

void start_app(Tray* tray) {
  char* arguments[] = {tray->app, nullptr};
  g_autoptr(GError) error = nullptr;
  if (!g_spawn_async("/", arguments, nullptr, G_SPAWN_DEFAULT, nullptr, nullptr,
                     nullptr, &error)) {
    g_warning("Could not open Tintcade: %s", error->message);
  }
}

void open_app(Tray* tray) {
  g_dbus_connection_call(
      tray->bus, kAppName, kAppPath, kAppName, "Show", nullptr, nullptr,
      G_DBUS_CALL_FLAGS_NO_AUTO_START, 3000, nullptr,
      [](GObject* source, GAsyncResult* result, gpointer data) {
        g_autoptr(GError) error = nullptr;
        g_autoptr(GVariant) answer = g_dbus_connection_call_finish(
            G_DBUS_CONNECTION(source), result, &error);
        // It is only started when it is not running, never next to one that
        // is slow to answer.
        if (answer == nullptr &&
            (g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_SERVICE_UNKNOWN) ||
             g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_NAME_HAS_NO_OWNER))) {
          start_app(static_cast<Tray*>(data));
        }
      },
      tray);
}

void quit(Tray* tray) {
  g_dbus_connection_call(
      tray->bus, kAppName, kAppPath, kAppName, "Quit", nullptr, nullptr,
      G_DBUS_CALL_FLAGS_NO_AUTO_START, 3000, nullptr,
      [](GObject*, GAsyncResult*, gpointer data) {
        g_main_loop_quit(static_cast<Tray*>(data)->loop);
      },
      tray);
}

void chosen(Tray* tray, int id, const char* event) {
  if (std::strcmp(event, "clicked") != 0) return;
  if (id == kOpen) open_app(tray);
  if (id == kQuit) quit(tray);
}

GVariant* item_properties(int id) {
  GVariantBuilder properties;
  g_variant_builder_init(&properties, G_VARIANT_TYPE_VARDICT);
  if (id == 0) {
    g_variant_builder_add(&properties, "{sv}", "children-display",
                          g_variant_new_string("submenu"));
  } else if (id == kSeparator) {
    g_variant_builder_add(&properties, "{sv}", "type",
                          g_variant_new_string("separator"));
  } else {
    g_variant_builder_add(
        &properties, "{sv}", "label",
        g_variant_new_string(id == kOpen ? open_label : quit_label));
  }
  return g_variant_builder_end(&properties);
}

GVariant* item_layout(int id, bool children) {
  GVariantBuilder list;
  g_variant_builder_init(&list, G_VARIANT_TYPE("av"));
  if (id == 0 && children) {
    for (const int child : {kOpen, kSeparator, kQuit}) {
      g_variant_builder_add(&list, "v", item_layout(child, false));
    }
  }
  return g_variant_new("(i@a{sv}av)", id, item_properties(id), &list);
}

void method_called(GDBusConnection*, const gchar*, const gchar*, const gchar*,
                   const gchar* method, GVariant* parameters,
                   GDBusMethodInvocation* invocation, gpointer data) {
  Tray* tray = static_cast<Tray*>(data);
  GVariant* answer = nullptr;
  if (g_str_equal(method, "Activate") || g_str_equal(method, "SecondaryActivate")) {
    open_app(tray);
  } else if (g_str_equal(method, "Quit")) {
    g_main_loop_quit(tray->loop);
  } else if (g_str_equal(method, "GetLayout")) {
    gint32 parent = 0, depth = 0;
    g_variant_get_child(parameters, 0, "i", &parent);
    g_variant_get_child(parameters, 1, "i", &depth);
    answer = g_variant_new("(u@(ia{sv}av))", 1, item_layout(parent, depth != 0));
  } else if (g_str_equal(method, "GetGroupProperties")) {
    g_autoptr(GVariant) ids = g_variant_get_child_value(parameters, 0);
    GVariantBuilder list;
    g_variant_builder_init(&list, G_VARIANT_TYPE("a(ia{sv})"));
    const auto add = [&list](int id) {
      g_variant_builder_add(&list, "(i@a{sv})", id, item_properties(id));
    };
    if (g_variant_n_children(ids) == 0) {
      for (int id = 0; id <= kQuit; ++id) add(id);
    }
    for (gsize i = 0; i < g_variant_n_children(ids); ++i) {
      gint32 id = 0;
      g_variant_get_child(ids, i, "i", &id);
      if (id >= 0 && id <= kQuit) add(id);
    }
    answer = g_variant_new("(a(ia{sv}))", &list);
  } else if (g_str_equal(method, "GetProperty")) {
    gint32 id = 0;
    const gchar* name = nullptr;
    g_variant_get(parameters, "(i&s)", &id, &name);
    g_autoptr(GVariant) properties = g_variant_ref_sink(item_properties(id));
    g_autoptr(GVariant) value =
        g_variant_lookup_value(properties, name, nullptr);
    answer = g_variant_new(
        "(v)", value != nullptr ? value : g_variant_new_string(""));
  } else if (g_str_equal(method, "Event")) {
    gint32 id = 0;
    const gchar* event = nullptr;
    g_variant_get_child(parameters, 0, "i", &id);
    g_variant_get_child(parameters, 1, "&s", &event);
    chosen(tray, id, event);
  } else if (g_str_equal(method, "EventGroup")) {
    g_autoptr(GVariant) events = g_variant_get_child_value(parameters, 0);
    for (gsize i = 0; i < g_variant_n_children(events); ++i) {
      g_autoptr(GVariant) event = g_variant_get_child_value(events, i);
      gint32 id = 0;
      const gchar* name = nullptr;
      g_variant_get_child(event, 0, "i", &id);
      g_variant_get_child(event, 1, "&s", &name);
      chosen(tray, id, name);
    }
    answer = g_variant_new("(ai)", nullptr);
  } else if (g_str_equal(method, "AboutToShow")) {
    answer = g_variant_new("(b)", FALSE);
  } else if (g_str_equal(method, "AboutToShowGroup")) {
    answer = g_variant_new("(aiai)", nullptr, nullptr);
  }
  g_dbus_method_invocation_return_value(invocation, answer);
}

GVariant* icon() {
  g_autoptr(GByteArray) pixels = g_byte_array_new();
  for (gsize i = 0; i < sizeof(kTrayIcon); i += 5) {
    for (int count = 0; count < kTrayIcon[i]; ++count) {
      g_byte_array_append(pixels, kTrayIcon + i + 1, 4);
    }
  }
  GVariantBuilder icons;
  g_variant_builder_init(&icons, G_VARIANT_TYPE("a(iiay)"));
  g_variant_builder_add(
      &icons, "(ii@ay)", kTrayIconSize, kTrayIconSize,
      g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, pixels->data, pixels->len, 1));
  return g_variant_builder_end(&icons);
}

GVariant* get_property(GDBusConnection*, const gchar*, const gchar*,
                       const gchar* interface, const gchar* name, GError**,
                       gpointer) {
  const bool menu = g_str_equal(interface, "com.canonical.dbusmenu");
  if (g_str_equal(name, "Version")) return g_variant_new_uint32(3);
  if (g_str_equal(name, "IconThemePath")) return g_variant_new_strv(nullptr, 0);
  if (g_str_equal(name, "IconPixmap")) return icon();
  if (g_str_equal(name, "ToolTip")) {
    return g_variant_new("(sa(iiay)ss)", "", nullptr, "Tintcade", "");
  }
  if (g_str_equal(name, "ItemIsMenu")) return g_variant_new_boolean(FALSE);
  if (g_str_equal(name, "Menu")) return g_variant_new_object_path(kMenuPath);
  const char* text = "";
  if (g_str_equal(name, "Category")) text = "ApplicationStatus";
  if (g_str_equal(name, "Id")) text = "tintcade";
  if (g_str_equal(name, "Title")) text = "Tintcade";
  if (g_str_equal(name, "Status")) text = menu ? "normal" : "Active";
  if (g_str_equal(name, "TextDirection")) text = "ltr";
  return g_variant_new_string(text);
}

constexpr GDBusInterfaceVTable kTable = {method_called, get_property, nullptr, {}};

void watcher_appeared(GDBusConnection* bus, const gchar*, const gchar*,
                      gpointer data) {
  Tray* tray = static_cast<Tray*>(data);
  if (tray->leaving != 0) g_source_remove(tray->leaving);
  tray->leaving = 0;
  g_dbus_connection_call(bus, kWatcher, "/StatusNotifierWatcher", kWatcher,
                         "RegisterStatusNotifierItem",
                         g_variant_new("(s)", kTrayName), nullptr,
                         G_DBUS_CALL_FLAGS_NONE, -1, nullptr, nullptr, nullptr);
}

void watcher_vanished(GDBusConnection*, const gchar*, gpointer data) {
  Tray* tray = static_cast<Tray*>(data);
  if (tray->leaving != 0) return;
  // A panel that restarts is soon back. Without one nobody sees the icon.
  tray->leaving = g_timeout_add_seconds(
      20,
      [](gpointer data) -> gboolean {
        g_main_loop_quit(static_cast<Tray*>(data)->loop);
        return G_SOURCE_CONTINUE;
      },
      tray);
}

void name_acquired(GDBusConnection* bus, const gchar*, gpointer data) {
  g_bus_watch_name_on_connection(bus, kWatcher, G_BUS_NAME_WATCHER_FLAGS_NONE,
                                 watcher_appeared, watcher_vanished, data,
                                 nullptr);
}

void bus_acquired(GDBusConnection* bus, const gchar*, gpointer data) {
  Tray* tray = static_cast<Tray*>(data);
  tray->bus = bus;
  g_autoptr(GDBusNodeInfo) node = g_dbus_node_info_new_for_xml(kInterfaces, nullptr);
  g_dbus_connection_register_object(bus, kItemPath, node->interfaces[0], &kTable,
                                    tray, nullptr, nullptr);
  g_dbus_connection_register_object(bus, kMenuPath, node->interfaces[1], &kTable,
                                    tray, nullptr, nullptr);
  g_dbus_connection_register_object(bus, kTrayPath, node->interfaces[2], &kTable,
                                    tray, nullptr, nullptr);
}

// Another one is running, or there is no session bus.
void name_lost(GDBusConnection*, const gchar*, gpointer data) {
  g_main_loop_quit(static_cast<Tray*>(data)->loop);
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 2 && argc != 4) return 1;
  if (argc == 4) {
    open_label = argv[2];
    quit_label = argv[3];
  }
  Tray tray = {g_main_loop_new(nullptr, FALSE), nullptr, argv[1], 0};
  g_unix_signal_add(SIGTERM,
                    [](gpointer data) -> gboolean {
                      g_main_loop_quit(static_cast<Tray*>(data)->loop);
                      return G_SOURCE_CONTINUE;
                    },
                    &tray);
  g_bus_own_name(G_BUS_TYPE_SESSION, kTrayName, G_BUS_NAME_OWNER_FLAGS_DO_NOT_QUEUE,
                 bus_acquired, name_acquired, name_lost, &tray, nullptr);
  g_main_loop_run(tray.loop);
  return 0;
}
