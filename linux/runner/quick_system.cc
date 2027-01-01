#include "quick_system.h"

#include <json-glib/json-glib.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <fstream>

namespace {

constexpr char kNetwork[] = "org.freedesktop.NetworkManager";
constexpr char kNetworkPath[] = "/org/freedesktop/NetworkManager";
constexpr char kBluez[] = "org.bluez";
constexpr char kManager[] = "com.steampowered.SteamOSManager1";
constexpr char kManagerPath[] = "/com/steampowered/SteamOSManager1";
constexpr char kPowerLimit[] = "com.steampowered.SteamOSManager1.TdpLimit1";
constexpr char kGpu[] = "com.steampowered.SteamOSManager1.GpuPerformanceLevel1";
constexpr char kProfile[] =
    "com.steampowered.SteamOSManager1.PerformanceProfile1";
constexpr char kCpuBoost[] = "com.steampowered.SteamOSManager1.CpuBoost1";
constexpr char kFan[] = "com.steampowered.SteamOSManager1.FanControl1";
constexpr char kCharge[] =
    "com.steampowered.SteamOSManager1.BatteryChargeLimit1";

std::string first_line(const std::string& path) {
  std::string line;
  std::getline(std::ifstream(path), line);
  return line;
}

std::string text_of(JsonObject* object, const char* key) {
  JsonNode* node = json_object_get_member(object, key);
  if (node == nullptr || !JSON_NODE_HOLDS_VALUE(node) ||
      json_node_get_value_type(node) != G_TYPE_STRING) {
    return "";
  }
  return json_node_get_string(node);
}

std::vector<std::string> entries(const char* folder) {
  std::vector<std::string> names;
  GDir* dir = g_dir_open(folder, 0, nullptr);
  if (dir == nullptr) return names;
  while (const gchar* name = g_dir_read_name(dir)) names.push_back(name);
  g_dir_close(dir);
  std::sort(names.begin(), names.end());
  return names;
}

}  // namespace

QuickSystem::QuickSystem(std::function<void()> changed)
    : changed_(std::move(changed)), cancel_(g_cancellable_new()) {
  system_ = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr);
  session_ = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
}

QuickSystem::~QuickSystem() {
  if (soon_ != 0) g_source_remove(soon_);
  g_cancellable_cancel(cancel_);
  g_object_unref(cancel_);
  g_clear_object(&system_);
  g_clear_object(&session_);
}

void QuickSystem::call(GDBusConnection* bus, const char* name,
                       const std::string& path, const char* interface,
                       const char* method, GVariant* arguments, Answer answer) {
  if (bus == nullptr) {
    if (arguments != nullptr) g_variant_unref(g_variant_ref_sink(arguments));
    return;
  }
  g_dbus_connection_call(
      bus, name, path.c_str(), interface, method, arguments, nullptr,
      G_DBUS_CALL_FLAGS_NONE, 5000, cancel_,
      [](GObject* source, GAsyncResult* result, gpointer data) {
        auto* answer = static_cast<Answer*>(data);
        GError* error = nullptr;
        GVariant* value = g_dbus_connection_call_finish(
            G_DBUS_CONNECTION(source), result, &error);
        if (!g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED) &&
            *answer) {
          (*answer)(value);
        }
        if (value != nullptr) g_variant_unref(value);
        g_clear_error(&error);
        delete answer;
      },
      new Answer(std::move(answer)));
}

void QuickSystem::get(GDBusConnection* bus, const char* name,
                      const std::string& path, const char* interface,
                      const char* property, Answer answer) {
  call(bus, name, path, "org.freedesktop.DBus.Properties", "Get",
       g_variant_new("(ss)", interface, property),
       [answer = std::move(answer)](GVariant* result) {
         if (result == nullptr) {
           answer(nullptr);
           return;
         }
         GVariant* value = nullptr;
         g_variant_get(result, "(v)", &value);
         answer(value);
         g_variant_unref(value);
       });
}

void QuickSystem::set(GDBusConnection* bus, const char* name,
                      const std::string& path, const char* interface,
                      const char* property, GVariant* value) {
  call(bus, name, path, "org.freedesktop.DBus.Properties", "Set",
       g_variant_new("(ssv)", interface, property, value),
       [this](GVariant*) { update_soon(); });
}

void QuickSystem::update_soon() {
  if (soon_ != 0) g_source_remove(soon_);
  soon_ = g_timeout_add(
      700,
      [](gpointer data) -> gboolean {
        auto* self = static_cast<QuickSystem*>(data);
        self->soon_ = 0;
        self->update();
        return G_SOURCE_REMOVE;
      },
      this);
}

void QuickSystem::run(const std::vector<std::string>& command,
                      std::function<void(const std::string&)> answer) {
  std::vector<const gchar*> argv;
  for (const std::string& part : command) argv.push_back(part.c_str());
  argv.push_back(nullptr);
  GSubprocessLauncher* launcher = g_subprocess_launcher_new(
      static_cast<GSubprocessFlags>(G_SUBPROCESS_FLAGS_STDOUT_PIPE |
                                    G_SUBPROCESS_FLAGS_STDERR_SILENCE));
  g_subprocess_launcher_setenv(launcher, "LC_ALL", "C.UTF-8", TRUE);
  GSubprocess* process =
      g_subprocess_launcher_spawnv(launcher, argv.data(), nullptr);
  g_object_unref(launcher);
  if (process == nullptr) {
    answer("");
    return;
  }
  using Text = std::function<void(const std::string&)>;
  g_subprocess_communicate_utf8_async(
      process, nullptr, cancel_,
      [](GObject* source, GAsyncResult* result, gpointer data) {
        auto* answer = static_cast<Text*>(data);
        gchar* text = nullptr;
        GError* error = nullptr;
        g_subprocess_communicate_utf8_finish(G_SUBPROCESS(source), result,
                                             &text, nullptr, &error);
        if (!g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) {
          (*answer)(text != nullptr ? text : "");
        }
        g_clear_error(&error);
        g_free(text);
        delete answer;
      },
      new Text(std::move(answer)));
  g_object_unref(process);
}

void QuickSystem::update() {
  read_files();
  update_sound();
  update_wifi();
  update_bluetooth();
  read_power_limit();
  update_manager();
  changed_();
}

void QuickSystem::read_files() {
  backlight_.clear();
  brightness = -1;
  for (const std::string& name : entries("/sys/class/backlight")) {
    const std::string folder = "/sys/class/backlight/" + name + "/";
    brightest_ = std::atoi(first_line(folder + "max_brightness").c_str());
    if (brightest_ <= 0) continue;
    backlight_ = name;
    brightness = static_cast<int>(std::lround(
        100.0 * std::atoi(first_line(folder + "brightness").c_str()) /
        brightest_));
    break;
  }
  battery = -1;
  watts = 0;
  minutes_left = -1;
  for (const std::string& name : entries("/sys/class/power_supply")) {
    const std::string folder = "/sys/class/power_supply/" + name + "/";
    if (first_line(folder + "type") != "Battery" ||
        first_line(folder + "scope") == "Device") {
      continue;
    }
    const std::string capacity = first_line(folder + "capacity");
    if (capacity.empty()) continue;
    battery = std::atoi(capacity.c_str());
    charging = first_line(folder + "status") == "Charging";
    const auto number = [&](const char* name) {
      return g_ascii_strtod(first_line(folder + name).c_str(), nullptr) / 1e6;
    };
    const double volts = number("voltage_now");
    watts = std::abs(number("power_now"));
    if (watts == 0) watts = std::abs(number("current_now")) * volts;
    const double energy = number("energy_now"), charge = number("charge_now");
    const double stored = energy > 0 ? energy : charge * volts;
    const double full =
        energy > 0 ? number("energy_full") : number("charge_full") * volts;
    if (watts > .1 && stored > 0) {
      minutes_left = static_cast<int>(
          std::lround(60 * (charging ? std::max(0.0, full - stored) : stored) /
                      watts));
    }
    break;
  }
}

void QuickSystem::read_sound(Sound& sound) {
  const std::string kind = sound.kind;
  run({"pactl", "get-" + kind + "-volume", sound.target},
      [this, &sound](const std::string& text) {
        if (sound.sending) return;
        const size_t end = text.find('%');
        const size_t start =
            end == std::string::npos ? end : text.rfind(' ', end);
        sound.volume =
            start == std::string::npos ? -1 : std::atoi(text.c_str() + start);
        changed_();
      });
  run({"pactl", "get-" + kind + "-mute", sound.target},
      [this, &sound](const std::string& text) {
        sound.muted = text.find("yes") != std::string::npos;
        changed_();
      });
}

void QuickSystem::update_sound() {
  read_sound(speakers);
  run({"pactl", "get-default-source"}, [this](const std::string& text) {
    const std::string name = text.substr(0, text.find('\n'));
    if (name.empty() || g_str_has_suffix(name.c_str(), ".monitor")) {
      microphone.volume = -1;
      return;
    }
    read_sound(microphone);
  });
  run({"pactl", "--format=json", "list", "sinks"},
      [this](const std::string& text) {
        std::vector<Output> found;
        JsonParser* parser = json_parser_new();
        if (json_parser_load_from_data(parser, text.c_str(), -1, nullptr) &&
            json_parser_get_root(parser) != nullptr &&
            JSON_NODE_HOLDS_ARRAY(json_parser_get_root(parser))) {
          JsonArray* all = json_node_get_array(json_parser_get_root(parser));
          for (guint i = 0; i < json_array_get_length(all); ++i) {
            JsonNode* node = json_array_get_element(all, i);
            if (!JSON_NODE_HOLDS_OBJECT(node)) continue;
            JsonObject* sink = json_node_get_object(node);
            const std::string name = text_of(sink, "name");
            if (name.empty()) continue;
            const std::string title = text_of(sink, "description");
            found.push_back({name, title.empty() ? name : title});
          }
        }
        g_object_unref(parser);
        run({"pactl", "get-default-sink"},
            [this, found](const std::string& text) {
              const std::string name = text.substr(0, text.find('\n'));
              outputs = found;
              output = -1;
              for (size_t i = 0; i < outputs.size(); ++i) {
                if (outputs[i].name == name) output = static_cast<int>(i);
              }
              changed_();
            });
      });
}

void QuickSystem::set_volume(Sound& sound, int percent) {
  sound.volume = sound.wanted = std::clamp(percent, 0, 100);
  if (sound.sending) return;
  sound.sending = true;
  const int sent = sound.wanted;
  run({"pactl", std::string("set-") + sound.kind + "-volume", sound.target,
       std::to_string(sent) + "%"},
      [this, sent, &sound](const std::string&) {
        sound.sending = false;
        if (sound.wanted != sent) set_volume(sound, sound.wanted);
      });
}

void QuickSystem::toggle_muted(Sound& sound) {
  sound.muted = !sound.muted;
  run({"pactl", std::string("set-") + sound.kind + "-mute", sound.target,
       sound.muted ? "1" : "0"},
      [](const std::string&) {});
}

void QuickSystem::set_output(int index) {
  if (index < 0 || index >= static_cast<int>(outputs.size())) return;
  output = index;
  run({"pactl", "set-default-sink", outputs[index].name},
      [this](const std::string&) { update_soon(); });
}

void QuickSystem::set_brightness(int percent) {
  if (backlight_.empty()) return;
  brightness = std::clamp(percent, 1, 100);
  const guint32 value = static_cast<guint32>(
      std::max(1L, std::lround(brightness / 100.0 * brightest_)));
  call(system_, "org.freedesktop.login1",
       "/org/freedesktop/login1/session/auto",
       "org.freedesktop.login1.Session", "SetBrightness",
       g_variant_new("(ssu)", "backlight", backlight_.c_str(), value), nullptr);
}

void QuickSystem::update_wifi() {
  get(system_, kNetwork, kNetworkPath, kNetwork, "WirelessEnabled",
      [this](GVariant* value) {
        wifi = value != nullptr && g_variant_get_boolean(value);
        changed_();
      });
  call(system_, kNetwork, kNetworkPath, kNetwork, "GetDevices", nullptr,
       [this](GVariant* result) {
         if (result == nullptr) return;
         GVariantIter* paths = nullptr;
         g_variant_get(result, "(ao)", &paths);
         const gchar* path = nullptr;
         while (g_variant_iter_next(paths, "&o", &path)) {
           const std::string device = path;
           constexpr char kWireless[] =
               "org.freedesktop.NetworkManager.Device.Wireless";
           get(system_, kNetwork, device, kWireless, "ActiveAccessPoint",
               [this](GVariant* point) {
                 if (point == nullptr) return;
                 has_wifi = true;
                 changed_();
                 const std::string at = g_variant_get_string(point, nullptr);
                 if (at == "/") {
                   network.clear();
                   return;
                 }
                 get(system_, kNetwork, at,
                     "org.freedesktop.NetworkManager.AccessPoint", "Ssid",
                     [this](GVariant* name) {
                       if (name == nullptr) return;
                       gsize size = 0;
                       const auto* bytes = static_cast<const char*>(
                           g_variant_get_fixed_array(name, &size, 1));
                       gchar* text = g_utf8_make_valid(bytes, size);
                       network = text;
                       g_free(text);
                       changed_();
                     });
               });
         }
         g_variant_iter_free(paths);
       });
}

void QuickSystem::toggle_wifi() {
  wifi = !wifi;
  if (!wifi) network.clear();
  set(system_, kNetwork, kNetworkPath, kNetwork, "WirelessEnabled",
      g_variant_new_boolean(wifi));
}

void QuickSystem::update_bluetooth() {
  call(system_, kBluez, "/", "org.freedesktop.DBus.ObjectManager",
       "GetManagedObjects", nullptr, [this](GVariant* result) {
         has_bluetooth = false;
         std::vector<Device> found;
         if (result != nullptr) {
           GVariant* objects = g_variant_get_child_value(result, 0);
           for (gsize i = 0; i < g_variant_n_children(objects); ++i) {
             GVariant* entry = g_variant_get_child_value(objects, i);
             GVariant* path = g_variant_get_child_value(entry, 0);
             GVariant* kinds = g_variant_get_child_value(entry, 1);
             if (GVariant* about = g_variant_lookup_value(
                     kinds, "org.bluez.Adapter1", G_VARIANT_TYPE_VARDICT)) {
               gboolean on = FALSE;
               g_variant_lookup(about, "Powered", "b", &on);
               if (!has_bluetooth) {
                 has_bluetooth = true;
                 bluetooth = on;
                 adapter_ = g_variant_get_string(path, nullptr);
               }
               g_variant_unref(about);
             }
             if (GVariant* about = g_variant_lookup_value(
                     kinds, "org.bluez.Device1", G_VARIANT_TYPE_VARDICT)) {
               gboolean paired = FALSE, connected = FALSE;
               const gchar* name = "";
               g_variant_lookup(about, "Paired", "b", &paired);
               g_variant_lookup(about, "Connected", "b", &connected);
               g_variant_lookup(about, "Alias", "&s", &name);
               if (paired) {
                 found.push_back({g_variant_get_string(path, nullptr), name,
                                  connected != FALSE});
               }
               g_variant_unref(about);
             }
             g_variant_unref(kinds);
             g_variant_unref(path);
             g_variant_unref(entry);
           }
           g_variant_unref(objects);
         }
         std::stable_sort(found.begin(), found.end(),
                          [](const Device& a, const Device& b) {
                            return a.connected && !b.connected;
                          });
         if (found.size() > 4) found.resize(4);
         devices = std::move(found);
         changed_();
       });
}

void QuickSystem::toggle_bluetooth() {
  if (adapter_.empty()) return;
  bluetooth = !bluetooth;
  set(system_, kBluez, adapter_, "org.bluez.Adapter1", "Powered",
      g_variant_new_boolean(bluetooth));
}

void QuickSystem::toggle_airplane() {
  const bool on = wifi || bluetooth;
  if (has_wifi && wifi == on) toggle_wifi();
  if (has_bluetooth && bluetooth == on) toggle_bluetooth();
}

void QuickSystem::toggle_device(const std::string& path) {
  for (Device& device : devices) {
    if (device.path != path) continue;
    const char* method = device.connected ? "Disconnect" : "Connect";
    call(system_, kBluez, path, "org.bluez.Device1", method, nullptr,
         [this](GVariant*) { update_soon(); });
  }
}

void QuickSystem::read_power_limit(std::function<void()> ready) {
  const auto read = [this](const char* name, int* into,
                           std::function<void()> then) {
    get(session_, kManager, kManagerPath, kPowerLimit, name,
        [this, into, then = std::move(then)](GVariant* value) {
          if (value != nullptr &&
              g_variant_is_of_type(value, G_VARIANT_TYPE_UINT32)) {
            *into = static_cast<int>(g_variant_get_uint32(value));
            changed_();
          }
          if (then) then();
        });
  };
  read("TdpLimitMin", &power_min, nullptr);
  read("TdpLimitMax", &power_max, nullptr);
  read("TdpLimit", &power_limit, std::move(ready));
}

void QuickSystem::set_power_limit(int watts) {
  if (power_max <= power_min) return;
  power_limit = std::clamp(watts, power_min, power_max);
  call(session_, kManager, kManagerPath, "org.freedesktop.DBus.Properties",
       "Set",
       g_variant_new("(ssv)", kPowerLimit, "TdpLimit",
                     g_variant_new_uint32(power_limit)),
       nullptr);
}

void QuickSystem::read_manager(const char* interface, const char* property,
                               std::function<void(GVariant*)> answer) {
  get(session_, kManager, kManagerPath, interface, property,
      [this, answer = std::move(answer)](GVariant* value) {
        if (value == nullptr) return;
        answer(value);
        changed_();
      });
}

void QuickSystem::set_manager(const char* interface, const char* property,
                              GVariant* value, std::function<void()> then) {
  call(session_, kManager, kManagerPath, "org.freedesktop.DBus.Properties",
       "Set", g_variant_new("(ssv)", interface, property, value),
       [this, then = std::move(then)](GVariant*) {
         if (then) return then();
         update_soon();
       });
}

void QuickSystem::update_manager() {
  const auto number = [this](const char* interface, const char* property,
                             int* into) {
    read_manager(interface, property, [into](GVariant* value) {
      if (g_variant_is_of_type(value, G_VARIANT_TYPE_UINT32)) {
        *into = static_cast<int>(g_variant_get_uint32(value));
      } else if (g_variant_is_of_type(value, G_VARIANT_TYPE_INT32)) {
        *into = g_variant_get_int32(value);
      }
    });
  };
  number(kGpu, "ManualGpuClockMin", &gpu_min);
  number(kGpu, "ManualGpuClockMax", &gpu_max);
  number(kGpu, "ManualGpuClock", &gpu_clock);
  number(kCpuBoost, "CpuBoostState", &cpu_boost);
  number(kFan, "FanControlState", &fan_control);
  number(kCharge, "SuggestedMinimumLimit", &charge_min);
  read_manager(kCharge, "MaxChargeLevel", [this](GVariant* value) {
    if (!g_variant_is_of_type(value, G_VARIANT_TYPE_INT32)) return;
    const int limit = g_variant_get_int32(value);
    charge_limit = limit > 0 && limit < 100 ? limit : 100;
  });
  read_manager(kProfile, "AvailablePerformanceProfiles", [this](GVariant* all) {
    if (!g_variant_is_of_type(all, G_VARIANT_TYPE_STRING_ARRAY)) return;
    std::vector<std::string> found;
    const gchar** names = g_variant_get_strv(all, nullptr);
    for (const gchar** name = names; *name != nullptr; ++name) {
      found.push_back(*name);
    }
    g_free(names);
    profiles = found;
    read_manager(kProfile, "PerformanceProfile", [this](GVariant* value) {
      if (!g_variant_is_of_type(value, G_VARIANT_TYPE_STRING)) return;
      const auto at = std::find(profiles.begin(), profiles.end(),
                                g_variant_get_string(value, nullptr));
      profile = at == profiles.end() ? -1 : static_cast<int>(at - profiles.begin());
    });
  });
}

void QuickSystem::set_gpu_clock(int megahertz) {
  if (megahertz <= 0) {
    wanted_clock_ = 0;
    set_manager(kGpu, "GpuPerformanceLevel", g_variant_new_string("auto"));
    return;
  }
  gpu_clock = wanted_clock_ = megahertz;
  set_manager(kGpu, "GpuPerformanceLevel", g_variant_new_string("manual"),
              [this, megahertz] {
                if (wanted_clock_ != megahertz) return;
                set_manager(kGpu, "ManualGpuClock",
                            g_variant_new_uint32(megahertz));
              });
}

void QuickSystem::set_profile(int index) {
  if (index < 0 || index >= static_cast<int>(profiles.size())) return;
  profile = index;
  set_manager(kProfile, "PerformanceProfile",
              g_variant_new_string(profiles[index].c_str()));
}

void QuickSystem::toggle_cpu_boost() {
  cpu_boost = cpu_boost == 0 ? 1 : 0;
  set_manager(kCpuBoost, "CpuBoostState", g_variant_new_uint32(cpu_boost));
}

void QuickSystem::toggle_fan_control() {
  fan_control = fan_control == 0 ? 1 : 0;
  set_manager(kFan, "FanControlState", g_variant_new_uint32(fan_control));
}

void QuickSystem::set_charge_limit(int percent) {
  charge_limit = std::clamp(percent, std::max(50, charge_min), 100);
  set_manager(kCharge, "MaxChargeLevel",
              g_variant_new_int32(charge_limit == 100 ? -1 : charge_limit));
}
