#include "steam_apps.h"

#include <glib.h>
#include <json-glib/json-glib.h>
#include <sys/statvfs.h>

#include <cstdint>
#include <cstring>
#include <vector>

#include "steam_interfaces.h"

namespace {

// Places in IClientEngine. What is found there is checked by its class.
constexpr int kApps = 17;
constexpr int kCloud = 24;
constexpr int kAppManager = 43;
constexpr int kFriends = 13;

constexpr int kMostFolders = 64;
constexpr int kPathSize = 4096;
constexpr int kMostBetas = 100;
constexpr int kMostDlc = 500;
constexpr int kMostUpdateBehavior = 3;

// AppUpdateInfo_s: the time it began, the state, seconds, the current and the
// wanted build, and seven steps of {done, total, seconds, fraction}.
constexpr size_t kUpdateSize = 248;
constexpr size_t kUpdateSteps = 80;
constexpr size_t kStepSize = 24;
constexpr int kDownloading = 2;
constexpr int kStaging = 3;

class Json {
 public:
  Json() : builder_(json_builder_new()) { json_builder_begin_object(builder_); }
  ~Json() { g_object_unref(builder_); }

  void number(const char* key, gint64 value) {
    json_builder_set_member_name(builder_, key);
    json_builder_add_int_value(builder_, value);
  }
  void on(const char* key, bool value) {
    json_builder_set_member_name(builder_, key);
    json_builder_add_boolean_value(builder_, value);
  }
  void text(const char* key, const char* value) {
    json_builder_set_member_name(builder_, key);
    gchar* valid = g_utf8_make_valid(value, -1);
    json_builder_add_string_value(builder_, valid);
    g_free(valid);
  }
  void list(const char* key) {
    json_builder_set_member_name(builder_, key);
    json_builder_begin_array(builder_);
  }
  void end_list() { json_builder_end_array(builder_); }
  void begin(const char* key = nullptr) {
    if (key != nullptr) json_builder_set_member_name(builder_, key);
    json_builder_begin_object(builder_);
  }
  void end() { json_builder_end_object(builder_); }

  std::string finish() {
    json_builder_end_object(builder_);
    JsonNode* root = json_builder_get_root(builder_);
    gchar* text = json_to_string(root, FALSE);
    std::string out = text;
    g_free(text);
    json_node_unref(root);
    return out;
  }

 private:
  JsonBuilder* builder_;
};

std::string decoded(const char* text) {
  gsize size = 0;
  guchar* bytes = g_base64_decode(text, &size);
  std::string out(reinterpret_cast<char*>(bytes), size);
  g_free(bytes);
  return out;
}

bool is_number(const char* text) {
  if (*text == '\0' || std::strlen(text) > 20) return false;
  for (; *text != '\0'; ++text) {
    if (!g_ascii_isdigit(*text)) return false;
  }
  return true;
}

std::string outcome(bool ok, int result) {
  Json json;
  json.on("ok", ok);
  json.number("result", result);
  return json.finish();
}

}  // namespace

void SteamApps::start(void* library, int pipe, int user) {
  settings_.start(library, pipe, user);
  void* engine = create_engine(library);
  if (engine == nullptr) return;
  const auto find = [&](Interface* to, int place, const char* name) {
    void* object = steam_call<void*>(engine, place, user, pipe);
    if (object != nullptr && class_name(object) == name) to->object = object;
  };
  find(&apps_, kAppManager, "20IClientAppManagerMap");
  find(&info_, kApps, "14IClientAppsMap");
  find(&cloud_, kCloud, "23IClientRemoteStorageMap");
  find(&friends_, kFriends, "17IClientFriendsMap");
}

template <typename Result, typename... Args>
Result SteamApps::call_named(Interface* of, const char* name, Args... args) {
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

// Whether the answers still mean what they did.
bool SteamApps::sane() {
  const int folders = call_named<int>(&apps_, "GetNumLibraryFolders");
  if (folders < 1 || folders > kMostFolders) return false;
  std::vector<char> path(kPathSize);
  call_named<int>(&apps_, "GetLibraryFolderPath", 0, path.data(), kPathSize - 1);
  return path[0] == '/' && !missing_;
}

std::string SteamApps::ask(const std::string& line) {
  if (SteamSettings::knows(line)) return settings_.ask(line);
  missing_ = false;
  gchar** parts = g_strsplit(line.c_str(), " ", 200);
  const guint count = g_strv_length(parts);
  const std::string verb = count > 0 ? parts[0] : "";
  const auto number = [&](guint at) -> uint64_t {
    return at < count && is_number(parts[at])
               ? g_ascii_strtoull(parts[at], nullptr, 10)
               : 0;
  };
  const auto app = static_cast<uint32_t>(number(1));
  const auto second = static_cast<int>(number(2));
  // Of what comes as base64.
  const std::string text =
      count > 1 && (verb == "beta" || verb == "password" || verb == "nickname")
          ? decoded(count > 2 ? parts[2] : "")
          : verb == "library" && count > 1 ? decoded(parts[1]) : "";
  std::vector<uint32_t> asked;
  for (guint i = 1; i < count; ++i) {
    if (const auto id = static_cast<uint32_t>(number(i)); id != 0) {
      asked.push_back(id);
    }
  }
  g_strfreev(parts);

  if (verb == "nickname") {
    const uint64_t id = asked.empty() ? 0 : g_ascii_strtoull(line.c_str() + 9, nullptr, 10);
    // Only people have one.
    if (id >> 52 != 0x11) return "null";
    const bool ok = call_named<bool>(&friends_, "SetPlayerNickname", id, text.c_str());
    return missing_ ? "null" : outcome(ok, ok);
  }
  if (!sane()) return "null";

  const auto progress = [&](Json* json, uint32_t id) {
    json->number("app", id);
    json->number("state", call_named<int>(&apps_, "GetAppInstallState", id));
    json->number("queue", call_named<int>(&apps_, "GetAppDownloadQueueIndex", id));
    json->number("folder", call_named<int>(&apps_, "GetAppLibraryFolder", id));
    // Longer than it is, in case it grows.
    std::vector<uint8_t> update(4 * kUpdateSize);
    if (call_named<bool>(&apps_, "GetUpdateInfo", id,
                         static_cast<void*>(update.data()))) {
      const auto step = [&](const char* name, int which) {
        uint64_t values[2];
        std::memcpy(values, update.data() + kUpdateSteps + which * kStepSize,
                    sizeof(values));
        const std::string total = std::string(name) + "Total";
        const std::string done = std::string(name) + "Done";
        json->number(done.c_str(), static_cast<gint64>(values[0]));
        json->number(total.c_str(), static_cast<gint64>(values[1]));
      };
      uint32_t builds[2];
      std::memcpy(builds, update.data() + 32, sizeof(builds));
      json->number("build", builds[0]);
      json->number("target", builds[1]);
      step("download", kDownloading);
      step("staging", kStaging);
    }
    uint64_t moved = 0, all = 0;
    uint32_t left = 0;
    if (call_named<bool>(&apps_, "GetMoveAppProgress", id, &moved, &all, &left)) {
      json->number("moved", static_cast<gint64>(moved));
      json->number("moveTotal", static_cast<gint64>(all));
    }
  };

  if (verb == "overview") {
    Json json;
    json.list("folders");
    const int folders = call_named<int>(&apps_, "GetNumLibraryFolders");
    for (int i = 0; i < folders && i < kMostFolders; ++i) {
      std::vector<char> path(kPathSize), label(256);
      call_named<int>(&apps_, "GetLibraryFolderPath", i, path.data(), kPathSize - 1);
      call_named<int>(&apps_, "GetLibraryFolderLabel", i, label.data(), 255);
      if (path[0] != '/') continue;
      json.begin();
      json.number("index", i);
      json.text("path", path.data());
      json.text("label", label.data());
      struct statvfs disk{};
      if (statvfs(path.data(), &disk) == 0) {
        json.number("free", static_cast<gint64>(disk.f_bavail) * disk.f_frsize);
        json.number("total", static_cast<gint64>(disk.f_blocks) * disk.f_frsize);
      }
      json.end();
    }
    json.end_list();
    json.number("downloading", call_named<uint32_t>(&apps_, "GetDownloadingAppID"));
    json.on("enabled", call_named<bool>(&apps_, "BIsDownloadingEnabled"));
    json.number("limit", call_named<int>(&apps_, "GetDownloadThrottleRateKbps", false));
    json.on("restricted",
            call_named<bool>(&apps_, "GetAutoUpdateTimeRestrictionEnabled"));
    int from = 0, to = 0;
    call_named<bool>(&apps_, "GetAutoUpdateTimeRestrictionHours", &from, &to);
    json.number("from", from);
    json.number("to", to);
    return missing_ ? "null" : json.finish();
  }
  if (verb == "status") {
    Json json;
    json.number("downloading", call_named<uint32_t>(&apps_, "GetDownloadingAppID"));
    json.on("enabled", call_named<bool>(&apps_, "BIsDownloadingEnabled"));
    json.list("apps");
    for (const uint32_t id : asked) {
      json.begin();
      progress(&json, id);
      json.end();
    }
    json.end_list();
    return missing_ ? "null" : json.finish();
  }
  if (verb == "limit") {
    // Kilobits; 0 is none.
    const bool ok = call_named<bool>(&apps_, "SetDownloadThrottleRateKbps",
                                     static_cast<int>(app), false);
    return missing_ ? "null" : outcome(ok, ok);
  }
  if (verb == "downloading") {
    const bool ok = call_named<bool>(&apps_, "SetDownloadingEnabled", app != 0);
    return missing_ ? "null" : outcome(ok, ok);
  }
  if (verb == "hours") {
    const auto to = static_cast<int>(
        g_ascii_strtoull(line.c_str() + line.rfind(' ') + 1, nullptr, 10));
    if (second > 23 || to > 23) return "null";
    call_named<bool>(&apps_, "SetAutoUpdateTimeRestrictionStartHour", second);
    call_named<bool>(&apps_, "SetAutoUpdateTimeRestrictionEndHour", to);
    call_named<bool>(&apps_, "SetAutoUpdateTimeRestrictionEnabled", app != 0);
    if (missing_) return "null";
    const bool now =
        call_named<bool>(&apps_, "GetAutoUpdateTimeRestrictionEnabled");
    return outcome(now == (app != 0), now);
  }
  if (verb == "library") {
    if (text.empty() || text[0] != '/' || text.size() >= kPathSize) return "null";
    const int index = call_named<int>(&apps_, "AddLibraryFolder", text.c_str());
    return missing_ ? "null" : outcome(index >= 0, index);
  }
  if (app == 0) return "null";

  if (verb == "languages") {
    // What a game speaks, and which of them it is set to.
    std::vector<char> all(4096), current(64);
    call_named<int>(&apps_, "GetAvailableLanguages", app, false, all.data(), 4095);
    call_named<int>(&apps_, "GetCurrentLanguage", app, current.data(), 63);
    if (missing_) return "null";
    Json json;
    json.text("all", all.data());
    json.text("current", current.data());
    return json.finish();
  }

  if (verb == "language") {
    // By its number in Steam's list.
    if (second > 63) return "null";
    const int result = call_named<int>(&apps_, "SetCurrentLanguage", app, second);
    return missing_ ? "null" : outcome(true, result);
  }

  if (verb == "app") {
    Json json;
    progress(&json, app);
    uint32_t build = 0, time = 0;
    uint64_t size = 0, extra = 0;
    // Also knows it of games that are not installed.
    call_named<int>(&apps_, "GetAppContentInfo", app, false, &build, &time, &size,
                    &extra);
    json.number("size", static_cast<gint64>(size));
    json.number("dlcSize", static_cast<gint64>(extra));
    json.number("updated", time);
    json.on("current", call_named<bool>(&apps_, "BIsAppUpToDate", app));
    // The rest is still worth showing without it.
    if (const bool before = missing_; !before) {
      const int behavior = call_named<int>(&apps_, "GetAppAutoUpdateBehavior", app);
      if (!missing_) json.number("autoUpdate", behavior);
      missing_ = before;
    }
    uint32_t reason = 0;
    json.on("movable", call_named<int>(&apps_, "CanMoveApp", app, &reason) == 0);

    std::vector<char> workshop(16);
    call_named<int>(&info_, "GetAppData", app,
                    static_cast<const char*>("common/category/category_30"),
                    workshop.data(), 15);
    json.on("workshop", workshop[0] == '1');

    std::vector<char> beta(256);
    call_named<bool>(&apps_, "GetActiveBeta", app, beta.data(), 255);
    json.text("beta", beta.data());
    json.list("betas");
    int open = 0, locked = 0;
    const int betas = call_named<int>(&apps_, "GetNumBetas", app, &open, &locked);
    for (int i = 0; i < betas && i < kMostBetas; ++i) {
      uint32_t flags = 0, number_of = 0, changed = 0;
      std::vector<char> name(256), about(1024);
      if (!call_named<bool>(&apps_, "GetBetaInfo", app, i, &flags, &number_of,
                            name.data(), 255, about.data(), 1023, &changed)) {
        continue;
      }
      json.begin();
      json.text("name", name.data());
      json.text("about", about.data());
      json.number("flags", flags);
      json.number("updated", changed);
      json.end();
    }
    json.end_list();
    json.number("lockedBetas", locked);

    json.list("dlc");
    const int dlcs = call_named<int>(&info_, "GetDLCCount", app);
    for (int i = 0; i < dlcs && i < kMostDlc; ++i) {
      uint32_t id = 0;
      bool available = false, managed = false;
      std::vector<char> name(256);
      if (!call_named<bool>(&info_, "BGetDLCDataByIndex", app, i, &id, &available,
                            name.data(), 255)) {
        continue;
      }
      json.begin();
      json.number("app", id);
      json.text("name", name.data());
      json.on("available", available);
      json.on("enabled", call_named<bool>(&apps_, "BIsDlcEnabled", app, id, &managed));
      json.on("installed", call_named<bool>(&apps_, "IsAppDlcInstalled", app, id));
      json.end();
    }
    json.end_list();

    json.begin("cloud");
    json.on("account", call_named<bool>(&cloud_, "IsCloudEnabledForAccount"));
    json.on("enabled", call_named<bool>(&cloud_, "IsCloudEnabledForApp", app));
    json.number("state", call_named<int>(&cloud_, "GetRemoteStorageSyncState", app));
    json.number("files", call_named<int>(&cloud_, "GetFileCount", app, false));
    uint32_t here = 0, there = 0;
    if (call_named<bool>(&cloud_, "GetConflictingFileTimestamps", app, &here, &there)) {
      json.number("here", here);
      json.number("there", there);
    }
    uint64_t total = 0, free = 0;
    if (call_named<bool>(&cloud_, "GetQuota", app, &total, &free)) {
      json.number("total", static_cast<gint64>(total));
      json.number("free", static_cast<gint64>(free));
    }
    json.end();
    return missing_ ? "null" : json.finish();
  }

  // An EAppUpdateError, 0 is none.
  const auto told = [&](int result) {
    return missing_ ? std::string("null") : outcome(result == 0, result);
  };
  const auto done = [&](bool ok) {
    return missing_ ? std::string("null") : outcome(ok, ok);
  };
  const bool on = second != 0;
  const auto folder_exists = [&] {
    return second < call_named<int>(&apps_, "GetNumLibraryFolders");
  };
  if (verb == "install") {
    if (!folder_exists()) return "null";
    if (!call_named<bool>(&apps_, "BIsDownloadingEnabled")) {
      call_named<bool>(&apps_, "SetDownloadingEnabled", true);
    }
    if (missing_) return "null";
    return told(call_named<int>(&apps_, "InstallApp", app, second, false));
  }
  if (verb == "uninstall") return told(call_named<int>(&apps_, "UninstallApp", app));
  if (verb == "update") {
    constexpr int kFirst = 1;  // EAppDownloadQueuePlacement
    if (!call_named<bool>(&apps_, "BIsDownloadingEnabled")) {
      call_named<bool>(&apps_, "SetDownloadingEnabled", true);
    }
    if (missing_) return "null";
    return done(call_named<bool>(&apps_, "ChangeAppDownloadQueuePlacement", app,
                                 kFirst));
  }
  if (verb == "validate") {
    return done(call_named<bool>(&apps_, "StartValidatingApp", app));
  }
  if (verb == "stop-validate") {
    return done(call_named<bool>(&apps_, "CancelValidation", app));
  }
  if (verb == "move") {
    if (!folder_exists()) return "null";
    return told(call_named<int>(&apps_, "MoveApp", app, second));
  }
  if (verb == "stop-move") return done(call_named<bool>(&apps_, "CancelMoveApp", app));
  if (verb == "beta") {
    return done(call_named<bool>(&apps_, "SetActiveBeta", app, text.c_str()));
  }
  if (verb == "password") {
    return done(call_named<bool>(&apps_, "CheckBetaPassword", app, text.c_str()));
  }
  if (verb == "auto-update") {
    if (second > kMostUpdateBehavior) return "null";
    return done(call_named<bool>(&apps_, "SetAppAutoUpdateBehavior", app, second));
  }
  if (verb == "dlc") {
    const uint32_t dlc = asked.size() > 1 ? asked[1] : 0;
    if (dlc == 0) return "null";
    const bool enable = line.back() == '1';
    call_named<void>(&apps_, "SetDlcEnabled", app, dlc, enable);
    if (missing_) return "null";
    bool managed = false;
    return done(call_named<bool>(&apps_, "BIsDlcEnabled", app, dlc, &managed) == enable);
  }
  if (verb == "cloud") {
    call_named<void>(&cloud_, "SetCloudEnabledForApp", app, on);
    if (missing_) return "null";
    return done(call_named<bool>(&cloud_, "IsCloudEnabledForApp", app) == on);
  }
  if (verb == "keep") {
    return done(call_named<bool>(&cloud_, "ResolveSyncConflict", app, on));
  }
  return "null";
}
