#include "power.h"

#include <gio/gio.h>
#include <gio/gunixfdlist.h>
#include <unistd.h>

#include <cstdlib>
#include <fstream>
#include <string>

namespace {

int idle_ = -1;
int sleep_ = -1;
int low_power_ = -1;
int brightness_ = -1;
std::string backlight_;

void let_go(int* handle) {
  if (*handle >= 0) close(*handle);
  *handle = -1;
}

int ask(GBusType type, const char* name, const char* path,
        const char* interface, const char* method, GVariant* arguments) {
  GDBusConnection* bus = g_bus_get_sync(type, nullptr, nullptr);
  if (bus == nullptr) {
    g_variant_unref(g_variant_ref_sink(arguments));
    return -1;
  }
  GUnixFDList* handles = nullptr;
  GVariant* reply = g_dbus_connection_call_with_unix_fd_list_sync(
      bus, name, path, interface, method, arguments, G_VARIANT_TYPE("(h)"),
      G_DBUS_CALL_FLAGS_NONE, 2000, nullptr, &handles, nullptr, nullptr);
  int handle = -1;
  if (reply != nullptr) {
    gint32 index = 0;
    g_variant_get(reply, "(h)", &index);
    if (handles != nullptr) handle = g_unix_fd_list_get(handles, index, nullptr);
    g_variant_unref(reply);
  }
  g_clear_object(&handles);
  g_object_unref(bus);
  return handle;
}

int inhibit(const char* what) {
  return ask(G_BUS_TYPE_SYSTEM, "org.freedesktop.login1",
             "/org/freedesktop/login1", "org.freedesktop.login1.Manager",
             "Inhibit",
             g_variant_new("(ssss)", what, "Tintcade", "Downloading a game",
                           "block"));
}

int read_number(const std::string& path) {
  std::string line;
  std::getline(std::ifstream(path), line);
  return line.empty() ? -1 : std::atoi(line.c_str());
}

void set_brightness(int value) {
  GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr);
  if (bus == nullptr) return;
  g_dbus_connection_call(
      bus, "org.freedesktop.login1", "/org/freedesktop/login1/session/auto",
      "org.freedesktop.login1.Session", "SetBrightness",
      g_variant_new("(ssu)", "backlight", backlight_.c_str(),
                    static_cast<guint32>(value)),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 2000, nullptr, nullptr, nullptr);
  g_object_unref(bus);
}

void find_backlight() {
  backlight_.clear();
  GDir* folder = g_dir_open("/sys/class/backlight", 0, nullptr);
  if (folder == nullptr) return;
  if (const gchar* name = g_dir_read_name(folder)) backlight_ = name;
  g_dir_close(folder);
}

}  // namespace

void power_keep_awake(bool on) {
  if (!on) {
    let_go(&idle_);
  } else if (idle_ < 0) {
    idle_ = inhibit("idle");
  }
}

void power_rest_screen(bool on) {
  if (!on) {
    let_go(&sleep_);
    let_go(&low_power_);
    if (brightness_ >= 0) set_brightness(brightness_);
    brightness_ = -1;
    return;
  }
  if (sleep_ < 0) sleep_ = inhibit("sleep:idle");
  if (low_power_ < 0) {
    low_power_ = ask(G_BUS_TYPE_SESSION, "com.steampowered.SteamOSManager1",
                     "/com/steampowered/SteamOSManager1",
                     "com.steampowered.SteamOSManager1.LowPowerMode1",
                     "EnterDownloadMode", g_variant_new("(s)", "Tintcade"));
  }
  if (brightness_ >= 0) return;
  find_backlight();
  if (backlight_.empty()) return;
  brightness_ = read_number("/sys/class/backlight/" + backlight_ + "/brightness");
  if (brightness_ >= 0) set_brightness(0);
}
