#include "steam_remote.h"

#include <glib.h>
#include <json-glib/json-glib.h>

#include <cstring>

#include "steam_interfaces.h"

namespace {

// A place in IClientEngine. What is found there is checked by its class.
constexpr int kRemoteClients = 56;
constexpr int kMostComputers = 64;

// RemoteClientStartStreamResult_t: the handle, then an ERemoteClientLaunchResult.
constexpr int kStreamResult = 1100006;
constexpr int kResultSize = 12;
constexpr uint64_t kNotStarted = ~uint64_t{0};

// How a game is started there: its launch option, and what to do about cloud
// saves and settings that differ. Steam's own window passes these.
struct LaunchOptions {
  int32_t option = -1;
  int32_t cloud = 0;
  int32_t config = 0;
};
static_assert(sizeof(LaunchOptions) == 12);

std::string finish(JsonBuilder* json) {
  json_builder_end_object(json);
  JsonNode* root = json_builder_get_root(json);
  gchar* text = json_to_string(root, FALSE);
  std::string out = text;
  g_free(text);
  json_node_unref(root);
  g_object_unref(json);
  return out;
}

JsonBuilder* begin() {
  JsonBuilder* json = json_builder_new();
  json_builder_begin_object(json);
  return json;
}

void put(JsonBuilder* json, const char* key, bool value) {
  json_builder_set_member_name(json, key);
  json_builder_add_boolean_value(json, value);
}

void put(JsonBuilder* json, const char* key, gint64 value) {
  json_builder_set_member_name(json, key);
  json_builder_add_int_value(json, value);
}

void put(JsonBuilder* json, const char* key, const char* value) {
  json_builder_set_member_name(json, key);
  gchar* valid = g_utf8_make_valid(value != nullptr ? value : "", -1);
  json_builder_add_string_value(json, valid);
  g_free(valid);
}

std::string outcome(bool ok) {
  JsonBuilder* json = begin();
  put(json, "ok", ok);
  put(json, "result", static_cast<gint64>(ok));
  return finish(json);
}

}  // namespace

void SteamRemote::start(void* library, int pipe) {
  void* engine = create_engine(library);
  if (engine == nullptr) return;
  void* object = steam_call<void*>(engine, kRemoteClients, pipe);
  if (object != nullptr &&
      class_name(object) == "29IClientRemoteClientManagerMap") {
    object_ = object;
  }
}

template <typename Result, typename... Args>
Result SteamRemote::call(const char* name, Args... args) {
  if (object_ != nullptr) {
    auto found = methods_.find(name);
    if (found == methods_.end()) {
      found = methods_.emplace(name, method_named(object_, name)).first;
    }
    if (found->second >= 0) {
      return steam_call<Result>(object_, found->second, args...);
    }
  }
  missing_ = true;
  return Result();
}

bool SteamRemote::sane() {
  const int count = call<int>("GetRemoteClientCount");
  return !missing_ && count >= 0 && count <= kMostComputers;
}

bool SteamRemote::connected(uint64_t computer) {
  const int count = call<int>("GetRemoteClientCount");
  for (int i = 0; i < count; ++i) {
    if (call<uint64_t>("GetRemoteClientIDByIndex", i) == computer) {
      return computer != 0 && call<bool>("BRemoteClientIsConnected", computer);
    }
  }
  return false;
}

void SteamRemote::heard(int callback, const uint8_t* data, int size) {
  if (callback != kStreamResult || size < kResultSize || data == nullptr) return;
  uint64_t handle = 0;
  int32_t result = 0;
  std::memcpy(&handle, data, sizeof(handle));
  std::memcpy(&result, data + sizeof(handle), sizeof(result));
  // Only for streams started here.
  const auto found = results_.find(handle);
  if (found != results_.end()) found->second = result;
}

bool SteamRemote::knows(const std::string& line) {
  const std::string verb = line.substr(0, line.find(' '));
  return verb == "remote" || verb == "remote-play" || verb == "stream" ||
         verb == "stream-state" || verb == "stop-stream";
}

std::string SteamRemote::ask(const std::string& line) {
  missing_ = false;
  gchar** parts = g_strsplit(line.c_str(), " ", 5);
  const std::string verb = parts[0] != nullptr ? parts[0] : "";
  uint64_t numbers[3] = {};
  for (guint i = 1; i < g_strv_length(parts) && i <= 3; ++i) {
    guint64 value = 0;
    if (g_ascii_string_to_unsigned(parts[i], 10, 0, G_MAXUINT64, &value, nullptr)) {
      numbers[i - 1] = value;
    }
  }
  g_strfreev(parts);
  if (!sane()) return "null";

  if (verb == "remote") {
    const auto app = static_cast<uint32_t>(numbers[0]);
    JsonBuilder* json = begin();
    put(json, "supported", call<bool>("BIsStreamingSupported"));
    put(json, "blocked", call<bool>("BIsStreamingDisabledBySystemPolicy"));
    put(json, "enabled", call<bool>("BIsStreamingEnabled"));
    put(json, "streaming", call<bool>("BIsStreamClientRunning"));
    json_builder_set_member_name(json, "computers");
    json_builder_begin_array(json);
    const int count = call<int>("GetRemoteClientCount");
    for (int i = 0; i < count && i < kMostComputers; ++i) {
      const auto id = call<uint64_t>("GetRemoteClientIDByIndex", i);
      if (id == 0) continue;
      json_builder_begin_object(json);
      put(json, "id", std::to_string(id).c_str());
      // The next call reuses the memory of the name.
      put(json, "name", call<const char*>("GetRemoteClientName", id));
      put(json, "connected", call<bool>("BRemoteClientIsConnected", id));
      put(json, "local", call<bool>("BRemoteClientHasLocalConnection", id));
      put(json, "supported", call<bool>("BRemoteClientHasStreamingSupported", id));
      put(json, "enabled", call<bool>("BRemoteClientHasStreamingEnabled", id));
      put(json, "session", static_cast<gint64>(call<uint32_t>(
                               "GetRemoteClientStreamingSession", id)));
      if (app != 0) {
        put(json, "state",
            static_cast<gint64>(call<int>("GetRemoteClientAppState", id, app)));
      }
      json_builder_end_object(json);
    }
    json_builder_end_array(json);
    const std::string out = finish(json);
    return missing_ ? "null" : out;
  }
  if (verb == "remote-play") {
    const bool on = numbers[0] != 0;
    call<void>("SetStreamingEnabled", on);
    if (missing_) return "null";
    const bool now = call<bool>("BIsStreamingEnabled");
    return missing_ ? "null" : outcome(now == on);
  }
  if (verb == "stream") {
    const auto app = static_cast<uint32_t>(numbers[1]);
    if (app == 0 || !connected(numbers[0]) || missing_) return "null";
    // None is reserved for a controller; the streaming program passes them on.
    const uint16_t controllers[1] = {};
    const auto handle =
        call<uint64_t>("StartStream", numbers[0], app, LaunchOptions(),
                       static_cast<const uint16_t*>(controllers), 0);
    if (missing_) return "null";
    const bool started = handle != 0 && handle != kNotStarted;
    if (started) results_[handle] = 0;
    JsonBuilder* json = begin();
    put(json, "ok", started);
    put(json, "handle", std::to_string(handle).c_str());
    return finish(json);
  }
  if (verb == "stream-state") {
    const auto found = results_.find(numbers[0]);
    const auto app = static_cast<uint32_t>(numbers[2]);
    JsonBuilder* json = begin();
    put(json, "result",
        static_cast<gint64>(found == results_.end() ? 0 : found->second));
    put(json, "starting", call<bool>("BIsStreamStartInProgress", numbers[1], app));
    put(json, "streaming", call<bool>("BIsStreamClientRunning"));
    const std::string out = finish(json);
    return missing_ ? "null" : out;
  }
  if (verb == "stop-stream") {
    const auto session = call<uint32_t>("GetRemoteClientStreamingSession", numbers[0]);
    if (missing_ || session == 0) return "null";
    call<void>("StopStreamingSession", session);
    return missing_ ? "null" : outcome(true);
  }
  return "null";
}
