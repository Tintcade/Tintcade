#include "steam_settings.h"

#include <glib.h>
#include <json-glib/json-glib.h>

#include <cstdint>
#include <cstring>

#include "steam_interfaces.h"

namespace {

// Places in IClientEngine. What is found there is checked by its class.
constexpr int kUser = 8;
constexpr int kUtils = 14;
constexpr int kRemoteClients = 56;
constexpr int kShader = 70;

constexpr int kMostDevices = 64;
// Steam itself takes no larger one.
constexpr uint64_t kMostCells = 500;
constexpr size_t kPairDigits = 4;
constexpr size_t kMostPinDigits = 10;

bool digits(const std::string& text) {
  if (text.empty()) return false;
  for (const char c : text) {
    if (!g_ascii_isdigit(c)) return false;
  }
  return true;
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

std::string outcome(bool ok) {
  return std::string("{\"ok\":") + (ok ? "true" : "false") + "}";
}

}  // namespace

void SteamSettings::start(void* library, int pipe, int user) {
  void* engine = create_engine(library);
  if (engine == nullptr) return;
  const auto keep = [](Interface* to, void* object, const char* name) {
    if (object != nullptr && class_name(object) == name) to->object = object;
  };
  keep(&user_, steam_call<void*>(engine, kUser, user, pipe), "14IClientUserMap");
  keep(&shaders_, steam_call<void*>(engine, kShader, user, pipe),
       "16IClientShaderMap");
  // These two are for everybody on this computer.
  keep(&utils_, steam_call<void*>(engine, kUtils, pipe), "15IClientUtilsMap");
  keep(&remote_, steam_call<void*>(engine, kRemoteClients, pipe),
       "29IClientRemoteClientManagerMap");
}

template <typename Result, typename... Args>
Result SteamSettings::call(Interface* of, const char* name, Args... args) {
  if (of->object != nullptr) {
    auto found = of->methods.find(name);
    if (found == of->methods.end()) {
      found = of->methods.emplace(name, method_named(of->object, name)).first;
    }
    if (found->second >= 0) {
      return steam_call<Result>(of->object, found->second, args...);
    }
  }
  missing_ = true;
  return Result();
}

bool SteamSettings::knows(const std::string& line) {
  const std::string verb = line.substr(0, line.find(' '));
  return verb == "settings" || verb == "region" || verb == "shaders" ||
         verb == "shader-work" || verb == "pair" || verb == "refuse" ||
         verb == "unpair" || verb == "unpair-all" || verb == "stream-pin";
}

std::string SteamSettings::ask(const std::string& line) {
  missing_ = false;
  const size_t space = line.find(' ');
  const std::string verb = line.substr(0, space);
  const std::string value =
      space == std::string::npos ? "" : line.substr(space + 1);
  const uint64_t number =
      digits(value) ? g_ascii_strtoull(value.c_str(), nullptr, 10) : 0;

  if (verb == "settings") {
    JsonBuilder* json = json_builder_new();
    json_builder_begin_object(json);
    // Each part is left out when only that one is not there.
    const uint32_t cell = call<uint32_t>(&utils_, "GetCellID");
    if (!missing_ && cell < kMostCells) put(json, "region", gint64{cell});
    missing_ = false;
    const bool on = call<bool>(&shaders_, "BIsShaderManagementEnabled");
    const bool work = call<bool>(&shaders_, "BIsShaderBackgroundProcessingEnabled");
    const auto size =
        call<int64_t>(&shaders_, "GetShaderDepotsTotalDiskUsage");
    if (!missing_) {
      put(json, "shaders", on);
      put(json, "shaderWork", work);
      put(json, "shaderSize", gint64{size});
    }
    missing_ = false;
    const int count = call<int>(&remote_, "GetRemoteDeviceCount");
    if (!missing_ && count >= 0 && count <= kMostDevices) {
      json_builder_set_member_name(json, "devices");
      json_builder_begin_array(json);
      for (int i = 0; i < count; ++i) {
        const auto id = call<uint64_t>(&remote_, "GetRemoteDeviceIDByIndex", i);
        if (id == 0) continue;
        json_builder_begin_object(json);
        put(json, "id", std::to_string(id).c_str());
        // The next call reuses the memory of the name.
        put(json, "name",
            call<const char*>(&remote_, "GetRemoteDeviceNameByIndex", i));
        put(json, "streaming",
            call<bool>(&remote_, "BRemoteDeviceStreaming", id));
        json_builder_end_object(json);
      }
      json_builder_end_array(json);
    }
    return finish(json);
  }

  if (verb == "region") {
    if (number == 0 || number >= kMostCells) return "null";
    call<void>(&user_, "SetCellID", static_cast<uint32_t>(number));
    return missing_ ? "null" : outcome(true);
  }
  if (verb == "shaders" || verb == "shader-work") {
    if (value != "0" && value != "1") return "null";
    const bool all = verb == "shaders";
    const bool on = number == 1;
    const char* const look = all ? "BIsShaderManagementEnabled"
                                 : "BIsShaderBackgroundProcessingEnabled";
    // Something is only changed when it can also be read.
    call<bool>(&shaders_, look);
    if (missing_) return "null";
    call<void>(&shaders_,
               all ? "EnableShaderManagement" : "EnableShaderBackgroundProcessing",
               on);
    if (missing_) return "null";
    return outcome(call<bool>(&shaders_, look) == on);
  }
  if (verb == "pair") {
    if (value.size() != kPairDigits || !digits(value)) return "null";
    call<void>(&remote_, "SetRemoteDeviceAuthorized", true, value.c_str());
    return missing_ ? "null" : outcome(true);
  }
  if (verb == "refuse") {
    call<void>(&remote_, "SetRemoteDeviceAuthorized", false,
               static_cast<const char*>(""));
    return missing_ ? "null" : outcome(true);
  }
  if (verb == "unpair") {
    const int count = call<int>(&remote_, "GetRemoteDeviceCount");
    if (missing_ || number == 0 || count > kMostDevices) return "null";
    for (int i = 0; i < count; ++i) {
      if (call<uint64_t>(&remote_, "GetRemoteDeviceIDByIndex", i) != number) {
        continue;
      }
      call<void>(&remote_, "UnpairRemoteDevice", number);
      return missing_ ? "null" : outcome(true);
    }
    return "null";
  }
  if (verb == "unpair-all") {
    call<void>(&remote_, "UnpairRemoteDevices");
    return missing_ ? "null" : outcome(true);
  }
  if (verb == "stream-pin") {
    if (value != "-" && (!digits(value) || value.size() > kMostPinDigits)) {
      return "null";
    }
    call<void>(&remote_, "SetStreamingPIN", value == "-" ? "" : value.c_str());
    return missing_ ? "null" : outcome(true);
  }
  return "null";
}
