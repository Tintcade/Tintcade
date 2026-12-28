#include "overlay_ui.h"

#include <libsoup/soup.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <map>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace {

constexpr int kNavCount = 4;

enum class UiView { home = 0, friends, achievements, profile };
enum class TileShape { circle, rounded };
enum class FallbackIcon { none, star, lock };

struct ProfileData {
  std::string id;
  std::string name;
  std::string avatar;
  std::string status;
  std::string summary;
  std::string url;
};

struct FriendData {
  std::string id;
  std::string name;
  std::string avatar;
  std::string status;
  bool group = false;
};

struct AchievementData {
  std::string title;
  std::string description;
  std::string icon;
  bool unlocked = false;
};

struct GameData {
  int appid = 0;
  std::string name = "Steam game";
  std::string playtime;
  int ach_unlocked = -1;
  int ach_total = 0;
  std::vector<AchievementData> achievements;
};

struct SnapshotData {
  int appid = 0;
  GameData game;
  ProfileData user;
  std::vector<FriendData> friends;
  std::string shortcut = "Shift + Tab";
};

struct ProfileEntry {
  bool loading = false;
  bool has_profile = false;
  bool has_fallback = false;
  std::string error;
  ProfileData profile;
  ProfileData fallback;
};

struct ImageFetch {
  OverlayUi* ui = nullptr;
  std::string url;
  SoupMessage* message = nullptr;
};

struct ImageTile {
  GtkWidget* area = nullptr;
  OverlayUi* ui = nullptr;
  std::string url;
  int size = 48;
  TileShape shape = TileShape::circle;
  std::string initials;
  FallbackIcon fallback = FallbackIcon::none;
  GdkPixbuf* pixbuf = nullptr;
};

}  // namespace

struct OverlayUi {
  OverlayUiCallbacks callbacks;
  gpointer user_data = nullptr;

  GtkWidget* root = nullptr;
  GtkWidget* overlay = nullptr;
  GtkWidget* stage = nullptr;
  GtkWidget* loading = nullptr;
  GtkWidget* shell = nullptr;
  GtkWidget* rail = nullptr;
  GtkWidget* brand = nullptr;
  GtkWidget* brand_text = nullptr;
  GtkWidget* rail_foot = nullptr;
  GtkWidget* rail_shortcut_slot = nullptr;
  GtkWidget* top_shortcut_slot = nullptr;
  GtkWidget* game_pill = nullptr;
  GtkWidget* game_pill_label = nullptr;
  GtkWidget* crumb_title = nullptr;
  GtkWidget* nav_buttons[kNavCount] = {nullptr, nullptr, nullptr, nullptr};
  GtkWidget* nav_contents[kNavCount] = {nullptr, nullptr, nullptr, nullptr};
  GtkWidget* nav_labels[kNavCount] = {nullptr, nullptr, nullptr, nullptr};
  GtkWidget* nav_badges[kNavCount] = {nullptr, nullptr, nullptr, nullptr};
  GtkWidget* scrolled = nullptr;
  GtkWidget* content_box = nullptr;
  GtkWidget* toast = nullptr;
  GtkWidget* toast_label = nullptr;
  guint toast_timer = 0;

  bool chrome_built = false;
  bool compact_rail = false;
  int width = 0;
  int height = 0;
  guint layout_idle = 0;

  bool has_snapshot = false;
  SnapshotData snap;
  UiView view = UiView::home;
  UiView return_view = UiView::friends;
  std::string profile_id;
  std::map<std::string, ProfileEntry> profiles;
  std::string friend_filter;
  GtkWidget* friends_body = nullptr;

  SoupSession* soup = nullptr;
  std::map<std::string, GdkPixbuf*> image_cache;
  std::set<std::string> image_pending;
  std::set<GtkWidget*> image_tiles;
};

namespace {

// ---------------------------------------------------------------------------
// Small text / JSON helpers.

static std::string trim_copy(const std::string& value) {
  const char* start = value.c_str();
  while (*start && g_ascii_isspace(*start)) ++start;
  const char* end = value.c_str() + value.size();
  while (end > start && g_ascii_isspace(*(end - 1))) --end;
  return std::string(start, static_cast<size_t>(end - start));
}

static bool starts_with(const std::string& value, const char* prefix) {
  const size_t length = std::strlen(prefix);
  return value.size() >= length && value.compare(0, length, prefix) == 0;
}

static bool ends_with(const std::string& value, const char* suffix) {
  const size_t length = std::strlen(suffix);
  return value.size() >= length &&
         value.compare(value.size() - length, length, suffix) == 0;
}

static std::string ascii_lower(std::string value) {
  for (char& ch : value) {
    ch = static_cast<char>(g_ascii_tolower(static_cast<guchar>(ch)));
  }
  return value;
}

static std::string fold_case(const std::string& value) {
  gchar* folded = g_utf8_casefold(value.c_str(), -1);
  std::string out = folded != nullptr ? folded : "";
  g_free(folded);
  return out;
}

static std::string count_label(int count, const char* one, const char* many) {
  return std::to_string(count) + " " + (count == 1 ? one : many);
}

static std::string first_char_upper(const std::string& word) {
  if (word.empty()) return "";
  char buffer[8];
  const int count =
      g_unichar_to_utf8(g_unichar_toupper(g_utf8_get_char(word.c_str())), buffer);
  return std::string(buffer, static_cast<size_t>(count));
}

static std::string initials_for(const std::string& name) {
  std::vector<std::string> words;
  const char* p = name.c_str();
  while (*p) {
    while (*p && g_unichar_isspace(g_utf8_get_char(p))) p = g_utf8_next_char(p);
    if (!*p) break;
    const char* start = p;
    while (*p && !g_unichar_isspace(g_utf8_get_char(p))) p = g_utf8_next_char(p);
    words.emplace_back(start, static_cast<size_t>(p - start));
  }
  if (words.empty()) return "?";
  std::string result = first_char_upper(words[0]);
  if (words.size() > 1) result += first_char_upper(words[1]);
  if (result.empty()) return "?";
  return result;
}

static std::vector<std::string> shortcut_parts(const std::string& shortcut) {
  std::vector<std::string> parts;
  const std::string value = shortcut.empty() ? "Shift + Tab" : shortcut;
  size_t start = 0;
  while (start <= value.size()) {
    const size_t plus = value.find('+', start);
    const std::string part = trim_copy(
        value.substr(start, plus == std::string::npos ? std::string::npos
                                                       : plus - start));
    if (!part.empty()) parts.push_back(part);
    if (plus == std::string::npos) break;
    start = plus + 1;
  }
  if (parts.empty()) {
    parts.push_back("Shift");
    parts.push_back("Tab");
  }
  return parts;
}

static std::string safe_https_url(const std::string& raw) {
  const std::string value = trim_copy(raw);
  if (!starts_with(value, "https://")) return "";
  for (unsigned char c : value) {
    if (c <= 0x20 || c == '"' || c == '\'' || c == '<' || c == '>' ||
        c == '`') {
      return "";
    }
  }
  const std::string rest = value.substr(8);
  const size_t slash = rest.find('/');
  const std::string host = slash == std::string::npos ? rest : rest.substr(0, slash);
  if (host.empty()) return "";
  return value;
}

static bool image_host_allowed(const std::string& url) {
  const std::string valid = safe_https_url(url);
  if (valid.empty()) return false;
  std::string host = valid.substr(8);
  const size_t slash = host.find('/');
  if (slash != std::string::npos) host = host.substr(0, slash);
  const size_t at = host.rfind('@');
  if (at != std::string::npos) host = host.substr(at + 1);
  host = ascii_lower(host);
  for (const char* suffix : {"steamstatic.com", "steampowered.com",
                             "steamcommunity.com", "akamaihd.net"}) {
    if (host == suffix || ends_with(host, (std::string(".") + suffix).c_str())) {
      return true;
    }
  }
  return false;
}

static std::string steam_url_for(const std::string& id, bool group) {
  if (id.empty()) return "";
  if (group) {
    gchar* escaped = g_uri_escape_string(id.c_str(), nullptr, FALSE);
    std::string url = "https://steamcommunity.com/gid/";
    if (escaped) url += escaped;
    g_free(escaped);
    return url;
  }
  if (id.size() == 17 &&
      std::all_of(id.begin(), id.end(),
                  [](unsigned char c) { return g_ascii_isdigit(c); })) {
    return "https://steamcommunity.com/profiles/" + id;
  }
  if (id.size() >= 1 && id.size() <= 64 &&
      std::all_of(id.begin(), id.end(), [](unsigned char c) {
        return g_ascii_isalnum(c) || c == '_' || c == '-';
      })) {
    return "https://steamcommunity.com/id/" + id;
  }
  return "";
}

static std::string json_string(JsonObject* object, const char* key,
                               const std::string& fallback = "") {
  if (object == nullptr || !json_object_has_member(object, key)) {
    return fallback;
  }
  JsonNode* node = json_object_get_member(object, key);
  if (node == nullptr || !JSON_NODE_HOLDS_VALUE(node) ||
      json_node_get_value_type(node) != G_TYPE_STRING) {
    return fallback;
  }
  const gchar* value = json_node_get_string(node);
  return value != nullptr ? std::string(value) : fallback;
}

static gint64 json_integer(JsonObject* object, const char* key,
                           gint64 fallback) {
  if (object == nullptr || !json_object_has_member(object, key)) {
    return fallback;
  }
  JsonNode* node = json_object_get_member(object, key);
  if (node == nullptr || !JSON_NODE_HOLDS_VALUE(node)) return fallback;
  const GType type = json_node_get_value_type(node);
  if (type == G_TYPE_INT64) return json_node_get_int(node);
  if (type == G_TYPE_DOUBLE) {
    return static_cast<gint64>(json_node_get_double(node));
  }
  return fallback;
}

static bool json_boolean(JsonObject* object, const char* key, bool fallback) {
  if (object == nullptr || !json_object_has_member(object, key)) {
    return fallback;
  }
  JsonNode* node = json_object_get_member(object, key);
  if (node == nullptr || !JSON_NODE_HOLDS_VALUE(node) ||
      json_node_get_value_type(node) != G_TYPE_BOOLEAN) {
    return fallback;
  }
  return json_node_get_boolean(node) != FALSE;
}

static JsonObject* json_object_member(JsonObject* object, const char* key) {
  if (object == nullptr || !json_object_has_member(object, key)) {
    return nullptr;
  }
  JsonNode* node = json_object_get_member(object, key);
  if (node == nullptr || !JSON_NODE_HOLDS_OBJECT(node)) return nullptr;
  return json_node_get_object(node);
}

static JsonArray* json_array_member(JsonObject* object, const char* key) {
  if (object == nullptr || !json_object_has_member(object, key)) {
    return nullptr;
  }
  JsonNode* node = json_object_get_member(object, key);
  if (node == nullptr || !JSON_NODE_HOLDS_ARRAY(node)) return nullptr;
  return json_node_get_array(node);
}

static ProfileData parse_profile(JsonObject* object, const ProfileData& def) {
  ProfileData profile = def;
  if (object == nullptr) return profile;
  profile.id = json_string(object, "id", def.id);
  profile.name = json_string(object, "name", def.name);
  profile.avatar = json_string(object, "avatar", def.avatar);
  profile.status = json_string(object, "status", def.status);
  profile.summary = json_string(object, "summary", def.summary);
  profile.url = json_string(object, "url", def.url);
  return profile;
}

static SnapshotData parse_snapshot(JsonObject* snapshot) {
  SnapshotData out;
  JsonObject* game = json_object_member(snapshot, "game");
  JsonObject* user = json_object_member(snapshot, "user");
  out.appid = static_cast<int>(json_integer(snapshot, "appid",
                                            game ? json_integer(game, "appid", 0) : 0));
  out.game.appid = static_cast<int>(json_integer(game, "appid", out.appid));
  if (out.game.appid == 0) out.game.appid = out.appid;
  out.game.name = json_string(game, "name", "Steam game");
  if (out.game.name.empty()) out.game.name = "Steam game";
  out.game.playtime = json_string(game, "playtime", "");
  out.game.ach_unlocked = static_cast<int>(json_integer(game, "achUnlocked", -1));
  out.game.ach_total = static_cast<int>(json_integer(game, "achTotal", 0));
  JsonArray* achievements = json_array_member(game, "achievements");
  if (achievements != nullptr) {
    const guint count = json_array_get_length(achievements);
    for (guint i = 0; i < count; ++i) {
      JsonNode* node = json_array_get_element(achievements, i);
      if (node == nullptr || !JSON_NODE_HOLDS_OBJECT(node)) continue;
      JsonObject* item = json_node_get_object(node);
      AchievementData achievement;
      achievement.title = json_string(item, "title", "Achievement");
      if (achievement.title.empty()) achievement.title = "Achievement";
      achievement.description = json_string(item, "description", "");
      achievement.unlocked = json_boolean(item, "unlocked", false);
      achievement.icon = json_string(item, "icon", "");
      out.game.achievements.push_back(achievement);
    }
  }
  out.user = parse_profile(user, ProfileData{"", "Steam", "", "Steam", "", ""});
  if (out.user.name.empty()) out.user.name = "Steam";
  if (out.user.status.empty()) out.user.status = "Steam";

  JsonArray* friends = json_array_member(snapshot, "friends");
  if (friends != nullptr) {
    const guint count = json_array_get_length(friends);
    for (guint i = 0; i < count; ++i) {
      JsonNode* node = json_array_get_element(friends, i);
      if (node == nullptr || !JSON_NODE_HOLDS_OBJECT(node)) continue;
      JsonObject* item = json_node_get_object(node);
      FriendData friend_data;
      friend_data.id = json_string(item, "id", "");
      if (friend_data.id.empty()) continue;
      friend_data.name = json_string(item, "name", friend_data.id);
      if (friend_data.name.empty()) friend_data.name = friend_data.id;
      friend_data.avatar = json_string(item, "avatar", "");
      friend_data.status = json_string(item, "status", "");
      friend_data.group = json_boolean(item, "group", false);
      out.friends.push_back(friend_data);
    }
  }
  out.shortcut = json_string(snapshot, "shortcut", "Shift + Tab");
  if (out.shortcut.empty()) out.shortcut = "Shift + Tab";
  return out;
}

// ---------------------------------------------------------------------------
// Material You stylesheet.

static const char* kOverlayCss = R"CSS(
window {
  background-color: transparent;
  font-family: "Noto Sans";
}
.scrim {
  background-color: rgba(9, 7, 13, 0.78);
}
.shell {
  border-radius: 28px;
  border: 1px solid rgba(211, 201, 223, 0.13);
  background-image: linear-gradient(180deg, rgba(34, 30, 42, 0.97), rgba(16, 13, 21, 0.98));
  box-shadow: 0 26px 70px rgba(0, 0, 0, 0.55);
}
.shell.full-bleed {
  border-radius: 0;
  border: none;
}
.rail.full-bleed {
  border-radius: 0;
}
.rail.compact {
  padding: 24px 10px 20px;
}
.rail.compact button.nav-item {
  padding: 0;
}
.rail {
  padding: 24px 14px 20px;
  background-image: linear-gradient(180deg, rgba(48, 42, 55, 0.9), rgba(29, 26, 35, 0.94));
  border-top-left-radius: 28px;
  border-bottom-left-radius: 28px;
  border-right: 1px solid rgba(211, 201, 223, 0.08);
}
.main-pane {
  background-color: transparent;
}
.brand-mark {
  min-width: 38px;
  min-height: 38px;
  border-radius: 14px;
  background-image: linear-gradient(140deg, #d3bcfd, #b79cf5 55%, #efb8d0);
  color: #2b2150;
}
.brand-name {
  font-size: 19px;
  font-weight: 700;
  color: #f5efff;
}
.brand-sub {
  font-size: 9px;
  font-weight: 700;
  color: #d3bcfd;
}
.nav-label {
  font-size: 14px;
  font-weight: 600;
  color: inherit;
}
button.nav-item {
  background-color: transparent;
  background-image: none;
  border: none;
  box-shadow: none;
  text-shadow: none;
  padding: 0 14px;
  min-height: 44px;
  border-radius: 999px;
  color: #d3c9df;
}
button.nav-item:hover {
  background-color: rgba(245, 239, 255, 0.07);
  color: #f5efff;
}
button.nav-item.active {
  background-color: #4d3d7d;
  color: #eadcff;
}
button.nav-item image {
  color: inherit;
}
.nav-badge {
  min-width: 22px;
  min-height: 22px;
  padding: 0 7px;
  border-radius: 999px;
  background-color: rgba(245, 239, 255, 0.1);
  color: #d3c9df;
  font-size: 11px;
  font-weight: 700;
}
button.nav-item.active .nav-badge {
  background-color: rgba(43, 33, 80, 0.22);
  color: #eadcff;
}
.rail-foot {
  padding-top: 14px;
  border-top: 1px solid rgba(211, 201, 223, 0.09);
}
.kbd {
  min-width: 26px;
  min-height: 26px;
  padding: 0 8px;
  border-radius: 9px;
  border: 1px solid rgba(211, 201, 223, 0.22);
  background-color: rgba(245, 239, 255, 0.07);
  color: #f5efff;
  font-size: 11px;
  font-weight: 700;
}
.shortcut-plus {
  color: #998fa5;
  font-size: 11px;
}
.shortcut-note {
  color: #d3c9df;
  font-size: 11px;
}
.topbar {
  padding: 20px 28px 12px;
}
.eyebrow {
  font-size: 10px;
  font-weight: 700;
  color: #d3bcfd;
}
.crumb-title {
  font-size: 17px;
  font-weight: 700;
  color: #f5efff;
}
.game-pill {
  padding: 0 13px;
  min-height: 36px;
  border-radius: 999px;
  background-color: rgba(48, 42, 55, 0.78);
  border: 1px solid rgba(211, 201, 223, 0.09);
  color: #d3c9df;
}
.game-pill-label {
  font-size: 12px;
  font-weight: 600;
  color: #d3c9df;
}
button.close-btn {
  padding: 0 11px 0 10px;
  min-height: 36px;
  border-radius: 999px;
  border: 1px solid rgba(211, 201, 223, 0.15);
  background-color: rgba(48, 42, 55, 0.72);
  background-image: none;
  box-shadow: none;
  text-shadow: none;
  color: #d3c9df;
}
button.close-btn:hover {
  background-color: #3b3442;
  color: #f5efff;
}
.close-btn .kbd {
  min-height: 21px;
  min-width: 0;
  padding: 0 6px;
  border: none;
  background-color: rgba(245, 239, 255, 0.09);
  font-size: 10px;
}
scrolledwindow, viewport {
  background-color: transparent;
  border: none;
}
scrolledwindow undershoot, scrolledwindow overshoot {
  background: none;
}
scrollbar {
  background-color: transparent;
  border: none;
}
scrollbar slider {
  min-width: 8px;
  min-height: 24px;
  border-radius: 99px;
  background-color: rgba(211, 201, 223, 0.24);
  border: none;
}
.content {
  padding: 6px 28px 28px;
}
.view-title {
  font-size: 30px;
  font-weight: 700;
  color: #f5efff;
}
.view-sub {
  font-size: 13px;
  color: #d3c9df;
}
button.btn {
  border: 1px solid transparent;
  border-radius: 999px;
  padding: 0 18px;
  min-height: 42px;
  font-size: 13px;
  font-weight: 700;
  box-shadow: none;
  text-shadow: none;
  background-image: none;
}
button.btn.filled {
  background-color: #d3bcfd;
  color: #2b2150;
}
button.btn.filled:hover {
  background-color: #e2d1ff;
}
button.btn.tonal {
  background-color: #43384f;
  color: #eadff8;
}
button.btn.tonal:hover {
  background-color: #4f435e;
}
button.btn.outlined {
  background-color: rgba(245, 239, 255, 0.03);
  border-color: rgba(211, 201, 223, 0.28);
  color: #f5efff;
}
button.btn.outlined:hover {
  background-color: rgba(245, 239, 255, 0.08);
  border-color: rgba(211, 201, 223, 0.42);
}
button.btn.small {
  min-height: 36px;
  padding: 0 14px;
  font-size: 12px;
}
button.icon-btn {
  min-width: 38px;
  min-height: 38px;
  padding: 0;
  border-radius: 999px;
  border: 1px solid rgba(211, 201, 223, 0.18);
  background-color: rgba(245, 239, 255, 0.04);
  background-image: none;
  box-shadow: none;
  text-shadow: none;
  color: #d3c9df;
}
button.icon-btn:hover {
  background-color: rgba(245, 239, 255, 0.1);
  color: #f5efff;
}
.btn-label {
  font-weight: inherit;
  font-size: inherit;
  color: inherit;
}
.card {
  padding: 20px;
  border-radius: 24px;
  border: 1px solid rgba(211, 201, 223, 0.1);
  background-color: rgba(48, 42, 55, 0.58);
}
.hero {
  padding: 30px;
  border-radius: 26px;
  border: 1px solid rgba(234, 220, 255, 0.13);
  background-image: radial-gradient(circle at 100% 0%, rgba(239, 184, 208, 0.28), transparent 60%), linear-gradient(140deg, rgba(77, 61, 125, 0.96), rgba(67, 56, 79, 0.9) 54%, rgba(99, 58, 81, 0.76));
}
.live-pill {
  padding: 7px 12px;
  border-radius: 999px;
  background-color: rgba(16, 13, 21, 0.38);
  border: 1px solid rgba(255, 255, 255, 0.1);
  color: #eadcff;
}
.live-dot {
  color: #9df2b6;
  font-size: 11px;
}
.live-copy {
  font-size: 11px;
  font-weight: 700;
  color: #eadcff;
}
.hero-title {
  font-size: 38px;
  font-weight: 700;
  color: #f5efff;
}
.hero-copy {
  font-size: 14px;
  color: rgba(234, 220, 255, 0.82);
}
.meta-chip {
  padding: 0 12px;
  min-height: 34px;
  border-radius: 999px;
  background-color: rgba(16, 13, 21, 0.34);
  border: 1px solid rgba(255, 255, 255, 0.08);
  color: #eadcff;
}
.meta-label {
  font-size: 12px;
  font-weight: 600;
  color: #eadcff;
}
.progress-label-strong {
  font-size: 13px;
  font-weight: 700;
  color: #eadcff;
}
.progress-label-text {
  font-size: 12px;
  font-weight: 600;
  color: rgba(234, 220, 255, 0.72);
}
progressbar {
  background-color: transparent;
  min-height: 9px;
}
progressbar trough {
  min-height: 9px;
  border-radius: 999px;
  background-color: rgba(16, 13, 21, 0.38);
  border: none;
  padding: 0;
}
progressbar progress {
  min-height: 9px;
  border-radius: 999px;
  background-image: linear-gradient(90deg, #d3bcfd, #efb8d0);
  border: none;
}
.me-name {
  font-size: 16px;
  font-weight: 700;
  color: #f5efff;
}
.me-status {
  font-size: 12px;
  color: #d3c9df;
}
.status-dot {
  color: #d3bcfd;
  font-size: 11px;
}
.tips-title {
  font-size: 12px;
  font-weight: 700;
  color: #d3c9df;
}
.tip-row {
  padding-top: 9px;
  border-top: 1px solid rgba(211, 201, 223, 0.08);
  font-size: 12px;
  color: #d3c9df;
}
.tip-row-first {
  padding-top: 0;
  border-top: none;
}
.tip-label {
  font-size: 12px;
  color: #d3c9df;
}
entry.search-input {
  min-height: 44px;
  padding: 0 16px;
  border-radius: 999px;
  border: 1px solid transparent;
  background-color: #302a37;
  background-image: none;
  color: #f5efff;
  font-size: 13px;
  box-shadow: none;
}
entry.search-input:focus {
  border-color: rgba(211, 188, 253, 0.55);
  background-color: #3b3442;
}
entry.search-input selection {
  background-color: #4d3d7d;
  color: #eadcff;
}
.section-head {
  font-size: 11px;
  font-weight: 700;
  color: #d3c9df;
}
.section-count {
  font-size: 11px;
  font-weight: 600;
  color: #998fa5;
}
button.friend-card {
  padding: 10px 12px;
  border-radius: 18px;
  border: 1px solid rgba(211, 201, 223, 0.07);
  background-color: rgba(48, 42, 55, 0.58);
  background-image: none;
  box-shadow: none;
  text-shadow: none;
  min-height: 0;
}
button.friend-card:hover {
  background-color: #3b3442;
  border-color: rgba(211, 188, 253, 0.3);
}
.friend-name {
  font-size: 13px;
  font-weight: 700;
  color: #f5efff;
}
.friend-sub {
  font-size: 11px;
  color: #d3c9df;
}
.friend-arrow {
  color: #998fa5;
}
.empty-state {
  padding: 30px 24px;
  min-height: 220px;
  border-radius: 24px;
  border: 1px dashed rgba(211, 201, 223, 0.17);
  background-color: rgba(48, 42, 55, 0.3);
}
.empty-icon {
  min-width: 54px;
  min-height: 54px;
  border-radius: 18px;
  background-color: #302a37;
  color: #d3bcfd;
}
.empty-title {
  font-size: 16px;
  font-weight: 700;
  color: #f5efff;
}
.empty-copy {
  font-size: 13px;
  color: #d3c9df;
}
.achievements-head {
  padding: 18px 20px;
  border-radius: 22px;
  background-image: linear-gradient(135deg, rgba(77, 61, 125, 0.54), rgba(48, 42, 55, 0.62));
  border: 1px solid rgba(211, 201, 223, 0.1);
}
.achievements-count {
  font-size: 13px;
  font-weight: 700;
  color: #eadcff;
}
.ach-row {
  padding: 12px 14px;
  border-radius: 18px;
  border: 1px solid rgba(211, 201, 223, 0.07);
  background-color: rgba(48, 42, 55, 0.54);
}
.ach-title {
  font-size: 13px;
  font-weight: 700;
  color: #f5efff;
}
.ach-desc {
  font-size: 12px;
  color: #d3c9df;
}
.ach-state {
  font-size: 11px;
  font-weight: 700;
  color: #d3c9df;
}
.ach-state.done {
  color: #d3bcfd;
}
.profile-card {
  padding: 30px;
  border-radius: 28px;
  border: 1px solid rgba(234, 220, 255, 0.13);
  background-image: radial-gradient(circle at 100% 0%, rgba(239, 184, 208, 0.2), transparent 60%), linear-gradient(140deg, rgba(77, 61, 125, 0.66), rgba(48, 42, 55, 0.78));
}
.profile-name {
  font-size: 34px;
  font-weight: 700;
  color: #f5efff;
}
.profile-status {
  font-size: 13px;
  font-weight: 600;
  color: #d3c9df;
}
.profile-summary {
  font-size: 13px;
  color: #d3c9df;
}
.profile-actions {
  margin-top: 20px;
}
.loading-row {
  font-size: 12px;
  font-weight: 600;
  color: #d3c9df;
}
spinner {
  color: #d3bcfd;
}
.notice {
  padding: 12px 14px;
  border-radius: 16px;
  background-color: rgba(147, 0, 10, 0.26);
  border: 1px solid rgba(255, 180, 171, 0.25);
  color: #ffdad6;
}
.notice-label {
  font-size: 12px;
  color: #ffdad6;
}
.toast {
  padding: 12px 18px;
  border-radius: 999px;
  background-color: #3b3442;
  border: 1px solid rgba(211, 201, 223, 0.2);
  box-shadow: 0 16px 40px rgba(0, 0, 0, 0.45);
}
.toast-label {
  font-size: 13px;
  font-weight: 600;
  color: #f5efff;
}
.boot {
  font-size: 14px;
  color: #d3c9df;
}
)CSS";

static void install_css(OverlayUi* ui) {
  GtkCssProvider* provider = gtk_css_provider_new();
  GError* error = nullptr;
  if (!gtk_css_provider_load_from_data(provider, kOverlayCss, -1, &error)) {
    if (ui->callbacks.log != nullptr) {
      ui->callbacks.log(error != nullptr ? error->message : "invalid stylesheet",
                        ui->user_data);
    }
    if (error != nullptr) g_error_free(error);
  }
  gtk_style_context_add_provider_for_screen(
      gdk_screen_get_default(), GTK_STYLE_PROVIDER(provider),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_object_unref(provider);
}

static void add_class(GtkWidget* widget, const char* name) {
  if (widget == nullptr) return;
  gtk_style_context_add_class(gtk_widget_get_style_context(widget), name);
}

static void set_class_enabled(GtkWidget* widget, const char* name, bool enabled) {
  if (widget == nullptr) return;
  GtkStyleContext* context = gtk_widget_get_style_context(widget);
  if (enabled) {
    gtk_style_context_add_class(context, name);
  } else {
    gtk_style_context_remove_class(context, name);
  }
}

// ---------------------------------------------------------------------------
// Native Cairo-drawn avatars and remote image tiles (libsoup + GdkPixbuf).

static void rounded_rect_path(cairo_t* cr, double x, double y, double width,
                              double height, double radius) {
  const double limit = std::min(width, height) / 2.0;
  radius = std::max(0.0, std::min(radius, limit));
  cairo_new_sub_path(cr);
  cairo_arc(cr, x + width - radius, y + radius, radius, -G_PI / 2.0, 0);
  cairo_arc(cr, x + width - radius, y + height - radius, radius, 0, G_PI / 2.0);
  cairo_arc(cr, x + radius, y + height - radius, radius, G_PI / 2.0, G_PI);
  cairo_arc(cr, x + radius, y + radius, radius, G_PI, 3.0 * G_PI / 2.0);
  cairo_close_path(cr);
}

static void draw_centered_text(cairo_t* cr, GtkWidget* widget,
                               const std::string& text, double font_size,
                               double r, double g, double b, double area) {
  PangoLayout* layout =
      gtk_widget_create_pango_layout(widget, text.c_str());
  PangoFontDescription* desc = pango_font_description_new();
  pango_font_description_set_family(desc, "Noto Sans");
  pango_font_description_set_weight(desc, PANGO_WEIGHT_BOLD);
  pango_font_description_set_absolute_size(desc, font_size * PANGO_SCALE);
  pango_layout_set_font_description(layout, desc);
  pango_font_description_free(desc);
  int text_width = 0, text_height = 0;
  pango_layout_get_pixel_size(layout, &text_width, &text_height);
  cairo_set_source_rgb(cr, r, g, b);
  cairo_move_to(cr, (area - text_width) / 2.0, (area - text_height) / 2.0);
  pango_cairo_show_layout(cr, layout);
  g_object_unref(layout);
}

static void draw_lock_glyph(cairo_t* cr, double size) {
  const double center = size / 2.0;
  cairo_set_source_rgb(cr, 0xd3 / 255.0, 0xc9 / 255.0, 0xdf / 255.0);
  const double body_width = size * 0.38;
  const double body_height = size * 0.30;
  const double body_x = center - body_width / 2.0;
  const double body_y = size * 0.47;
  rounded_rect_path(cr, body_x, body_y, body_width, body_height, size * 0.07);
  cairo_fill(cr);
  cairo_set_line_width(cr, size * 0.055);
  cairo_arc(cr, center, body_y, size * 0.145, G_PI, 2.0 * G_PI);
  cairo_stroke(cr);
}

static gboolean on_tile_draw(GtkWidget* widget, cairo_t* cr, gpointer data) {
  auto* tile = static_cast<ImageTile*>(data);
  if (tile == nullptr) return FALSE;
  const int width = gtk_widget_get_allocated_width(widget);
  const int height = gtk_widget_get_allocated_height(widget);
  const double size = std::min(width, height);
  if (size <= 1.0) return FALSE;
  const double offset_x = (width - size) / 2.0;
  const double offset_y = (height - size) / 2.0;
  const double radius = tile->shape == TileShape::circle
                            ? size / 2.0
                            : std::min(14.0, size * 0.3);
  cairo_save(cr);
  cairo_translate(cr, offset_x, offset_y);
  rounded_rect_path(cr, 0, 0, size, size, radius);
  cairo_clip(cr);
  if (tile->shape == TileShape::circle) {
    cairo_pattern_t* pattern = cairo_pattern_create_linear(0, 0, size, size);
    cairo_pattern_add_color_stop_rgb(pattern, 0.0, 0x4d / 255.0, 0x3d / 255.0,
                                     0x7d / 255.0);
    cairo_pattern_add_color_stop_rgb(pattern, 1.0, 0x63 / 255.0, 0x3a / 255.0,
                                     0x51 / 255.0);
    cairo_set_source(cr, pattern);
    cairo_paint(cr);
    cairo_pattern_destroy(pattern);
  } else {
    cairo_set_source_rgb(cr, 0x30 / 255.0, 0x2a / 255.0, 0x37 / 255.0);
    cairo_paint(cr);
  }
  if (tile->pixbuf != nullptr) {
    const int pw = gdk_pixbuf_get_width(tile->pixbuf);
    const int ph = gdk_pixbuf_get_height(tile->pixbuf);
    if (pw > 0 && ph > 0) {
      const double scale = std::max(size / pw, size / ph);
      const double dw = pw * scale;
      const double dh = ph * scale;
      cairo_save(cr);
      cairo_translate(cr, (size - dw) / 2.0, (size - dh) / 2.0);
      cairo_scale(cr, scale, scale);
      gdk_cairo_set_source_pixbuf(cr, tile->pixbuf, 0, 0);
      cairo_paint(cr);
      cairo_restore(cr);
    }
  } else if (!tile->initials.empty()) {
    draw_centered_text(cr, widget, tile->initials, size * 0.4, 0xea / 255.0,
                       0xdc / 255.0, 0xff / 255.0, size);
  } else if (tile->fallback == FallbackIcon::star) {
    draw_centered_text(cr, widget, "★", size * 0.46, 0xd3 / 255.0,
                       0xbc / 255.0, 0xfd / 255.0, size);
  } else if (tile->fallback == FallbackIcon::lock) {
    draw_lock_glyph(cr, size);
  }
  if (tile->shape == TileShape::circle && tile->size >= 100) {
    cairo_new_path(cr);
    cairo_arc(cr, size / 2.0, size / 2.0, size / 2.0 - 2.0, 0.0, 2.0 * G_PI);
    cairo_set_source_rgba(cr, 0xd3 / 255.0, 0xbc / 255.0, 0xfd / 255.0, 0.22);
    cairo_set_line_width(cr, 3.0);
    cairo_stroke(cr);
  }
  cairo_restore(cr);
  return TRUE;
}

static void on_tile_destroy(GtkWidget* widget, gpointer data) {
  auto* tile = static_cast<ImageTile*>(data);
  if (tile == nullptr) return;
  if (tile->ui != nullptr) tile->ui->image_tiles.erase(widget);
  if (tile->pixbuf != nullptr) g_object_unref(tile->pixbuf);
  delete tile;
  g_object_set_data(G_OBJECT(widget), "image-tile", nullptr);
}

static void on_image_loaded(GObject* source, GAsyncResult* result,
                            gpointer data) {
  auto* fetch = static_cast<ImageFetch*>(data);
  if (fetch == nullptr) return;
  OverlayUi* ui = fetch->ui;
  const std::string url = fetch->url;
  GError* error = nullptr;
  GBytes* bytes = soup_session_send_and_read_finish(SOUP_SESSION(source),
                                                     result, &error);
  GdkPixbuf* loaded = nullptr;
  if (bytes != nullptr) {
    const guint status = fetch->message != nullptr
                             ? soup_message_get_status(fetch->message)
                             : 0;
    gsize length = 0;
    const guint8* raw = static_cast<const guint8*>(g_bytes_get_data(bytes, &length));
    if (error == nullptr && status >= 200 && status < 300 && raw != nullptr &&
        length > 0 && length <= 4u * 1024u * 1024u) {
      GdkPixbufLoader* loader = gdk_pixbuf_loader_new();
      GError* load_error = nullptr;
      if (gdk_pixbuf_loader_write(loader, raw, length, &load_error) &&
          gdk_pixbuf_loader_close(loader, &load_error)) {
        GdkPixbuf* pixbuf = gdk_pixbuf_loader_get_pixbuf(loader);
        if (pixbuf != nullptr) loaded = GDK_PIXBUF(g_object_ref(pixbuf));
      }
      if (load_error != nullptr) g_error_free(load_error);
      g_object_unref(loader);
    }
  }
  if (error != nullptr) g_error_free(error);
  if (bytes != nullptr) g_bytes_unref(bytes);
  if (fetch->message != nullptr) g_object_unref(fetch->message);
  delete fetch;
  if (ui == nullptr) {
    if (loaded != nullptr) g_object_unref(loaded);
    return;
  }
  ui->image_pending.erase(url);
  if (loaded != nullptr) {
    ui->image_cache[url] = loaded;
    for (GtkWidget* area : ui->image_tiles) {
      auto* tile = static_cast<ImageTile*>(
          g_object_get_data(G_OBJECT(area), "image-tile"));
      if (tile != nullptr && tile->url == url && tile->pixbuf == nullptr) {
        tile->pixbuf = GDK_PIXBUF(g_object_ref(loaded));
        gtk_widget_queue_draw(area);
      }
    }
  }
}

static void request_image(OverlayUi* ui, const std::string& url) {
  if (ui == nullptr || url.empty() || !image_host_allowed(url)) return;
  if (ui->image_pending.count(url) != 0) return;
  if (ui->image_cache.find(url) != ui->image_cache.end()) return;
  if (ui->soup == nullptr) {
    ui->soup = soup_session_new();
    soup_session_set_timeout(ui->soup, 8);
    soup_session_set_idle_timeout(ui->soup, 8);
  }
  SoupMessage* message = soup_message_new(SOUP_METHOD_GET, url.c_str());
  if (message == nullptr) return;
  soup_message_headers_replace(soup_message_get_request_headers(message),
                               "User-Agent", "Tintcade/1.0");
  soup_message_headers_replace(soup_message_get_request_headers(message),
                               "Accept", "image/*");
  ui->image_pending.insert(url);
  auto* fetch = new ImageFetch{ui, url, message};
  soup_session_send_and_read_async(ui->soup, message, G_PRIORITY_DEFAULT,
                                   nullptr, on_image_loaded, fetch);
}

static GtkWidget* image_tile_new(OverlayUi* ui, const std::string& url,
                                 const std::string& initials, int size,
                                 TileShape shape, FallbackIcon fallback) {
  GtkWidget* area = gtk_drawing_area_new();
  gtk_widget_set_size_request(area, size, size);
  gtk_widget_set_halign(area, GTK_ALIGN_CENTER);
  gtk_widget_set_valign(area, GTK_ALIGN_CENTER);
  auto* tile = new ImageTile();
  tile->area = area;
  tile->ui = ui;
  tile->url = safe_https_url(url);
  tile->size = size;
  tile->shape = shape;
  tile->initials = initials;
  tile->fallback = fallback;
  g_object_set_data(G_OBJECT(area), "image-tile", tile);
  g_signal_connect(area, "draw", G_CALLBACK(on_tile_draw), tile);
  g_signal_connect(area, "destroy", G_CALLBACK(on_tile_destroy), tile);
  ui->image_tiles.insert(area);
  if (!tile->url.empty()) {
    auto cached = ui->image_cache.find(tile->url);
    if (cached != ui->image_cache.end()) {
      tile->pixbuf = GDK_PIXBUF(g_object_ref(cached->second));
    } else {
      request_image(ui, tile->url);
    }
  }
  return area;
}

static GtkWidget* avatar_widget(OverlayUi* ui, const std::string& url,
                                const std::string& name, int size) {
  return image_tile_new(ui, url, initials_for(name), size, TileShape::circle,
                        FallbackIcon::none);
}

// ---------------------------------------------------------------------------
// Basic widget builders.

static void clear_container(GtkWidget* container) {
  if (container == nullptr) return;
  GList* children = gtk_container_get_children(GTK_CONTAINER(container));
  for (GList* item = children; item != nullptr; item = item->next) {
    gtk_widget_destroy(GTK_WIDGET(item->data));
  }
  g_list_free(children);
}

static GtkWidget* make_label(const std::string& text, const char* css_class,
                             bool wrap = false, int max_chars = 0,
                             float xalign = 0.0f) {
  GtkWidget* label = gtk_label_new(text.c_str());
  gtk_label_set_xalign(GTK_LABEL(label), xalign);
  if (wrap) {
    gtk_label_set_line_wrap(GTK_LABEL(label), TRUE);
    gtk_label_set_line_wrap_mode(GTK_LABEL(label), PANGO_WRAP_WORD_CHAR);
    if (max_chars > 0) gtk_label_set_max_width_chars(GTK_LABEL(label), max_chars);
  }
  if (css_class != nullptr) add_class(label, css_class);
  return label;
}

static GtkWidget* make_ellipsis_label(const std::string& text,
                                      const char* css_class, int max_chars) {
  GtkWidget* label = make_label(text, css_class, false, 0, 0.0f);
  gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
  gtk_label_set_max_width_chars(GTK_LABEL(label), max_chars);
  gtk_label_set_single_line_mode(GTK_LABEL(label), TRUE);
  gtk_widget_set_hexpand(label, TRUE);
  return label;
}

static GtkWidget* make_icon(const char* icon_name, int pixel_size,
                            const char* css_class = nullptr) {
  GtkWidget* image = gtk_image_new_from_icon_name(icon_name,
                                                  GTK_ICON_SIZE_BUTTON);
  gtk_image_set_pixel_size(GTK_IMAGE(image), pixel_size);
  if (css_class != nullptr) add_class(image, css_class);
  return image;
}

static void attach_ui(GtkWidget* widget, OverlayUi* ui) {
  g_object_set_data(G_OBJECT(widget), "overlay-ui", ui);
}

static GtkWidget* make_plain_button(const char* css_class) {
  GtkWidget* button = gtk_button_new();
  add_class(button, css_class);
  gtk_button_set_relief(GTK_BUTTON(button), GTK_RELIEF_NONE);
  gtk_widget_set_focus_on_click(button, FALSE);
  return button;
}

static GtkWidget* make_button(const std::string& text, const char* icon_name,
                              const char* css_class) {
  GtkWidget* button = make_plain_button("btn");
  if (css_class != nullptr) add_class(button, css_class);
  GtkWidget* box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  gtk_widget_set_halign(box, GTK_ALIGN_CENTER);
  gtk_widget_set_valign(box, GTK_ALIGN_CENTER);
  if (icon_name != nullptr) {
    gtk_box_pack_start(GTK_BOX(box), make_icon(icon_name, 17), FALSE, FALSE, 0);
  }
  GtkWidget* label = make_label(text, "btn-label", false, 0, 0.0f);
  gtk_box_pack_start(GTK_BOX(box), label, FALSE, FALSE, 0);
  gtk_container_add(GTK_CONTAINER(button), box);
  return button;
}

static GtkWidget* make_chip(OverlayUi* ui, const char* icon_name,
                            const std::string& text) {
  (void)ui;
  GtkWidget* chip = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 7);
  add_class(chip, "meta-chip");
  gtk_widget_set_valign(chip, GTK_ALIGN_CENTER);
  gtk_widget_set_halign(chip, GTK_ALIGN_START);
  if (icon_name != nullptr) {
    gtk_box_pack_start(GTK_BOX(chip), make_icon(icon_name, 15), FALSE, FALSE, 0);
  }
  gtk_box_pack_start(GTK_BOX(chip), make_label(text, "meta-label"), FALSE, FALSE, 0);
  return chip;
}

static GtkWidget* shortcut_keys_widget(const std::string& shortcut) {
  GtkWidget* row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 5);
  const std::vector<std::string> parts = shortcut_parts(shortcut);
  for (size_t i = 0; i < parts.size(); ++i) {
    if (i > 0) {
      GtkWidget* plus = make_label("+", "shortcut-plus", false, 0, 0.5f);
      gtk_widget_set_valign(plus, GTK_ALIGN_CENTER);
      gtk_box_pack_start(GTK_BOX(row), plus, FALSE, FALSE, 0);
    }
    GtkWidget* key = make_label(parts[i], "kbd", false, 0, 0.5f);
    gtk_widget_set_valign(key, GTK_ALIGN_CENTER);
    gtk_box_pack_start(GTK_BOX(row), key, FALSE, FALSE, 0);
  }
  return row;
}

static GtkWidget* centered_widget(GtkWidget* child) {
  GtkWidget* column = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  gtk_widget_set_hexpand(column, TRUE);
  gtk_widget_set_vexpand(column, TRUE);
  GtkWidget* top = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  gtk_widget_set_vexpand(top, TRUE);
  gtk_box_pack_start(GTK_BOX(column), top, TRUE, TRUE, 0);
  GtkWidget* row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_box_set_center_widget(GTK_BOX(row), child);
  gtk_box_pack_start(GTK_BOX(column), row, FALSE, FALSE, 0);
  GtkWidget* bottom = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  gtk_widget_set_vexpand(bottom, TRUE);
  gtk_box_pack_start(GTK_BOX(column), bottom, TRUE, TRUE, 0);
  return column;
}

static GtkWidget* section_head(const std::string& title, int count) {
  GtkWidget* row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 9);
  gtk_widget_set_valign(row, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(row), make_label(title, "section-head"), FALSE,
                     FALSE, 0);
  gtk_box_pack_start(GTK_BOX(row),
                     make_label(std::to_string(count), "section-count"), FALSE,
                     FALSE, 0);
  return row;
}

static GtkWidget* empty_state(const char* icon_name, const std::string& title,
                              const std::string& copy,
                              GtkWidget* action = nullptr) {
  GtkWidget* box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
  add_class(box, "empty-state");
  gtk_widget_set_halign(box, GTK_ALIGN_FILL);
  gtk_widget_set_valign(box, GTK_ALIGN_START);
  GtkWidget* icon = make_icon(icon_name, 26, "empty-icon");
  gtk_widget_set_size_request(icon, 54, 54);
  gtk_widget_set_halign(icon, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(box), icon, FALSE, FALSE, 0);
  GtkWidget* title_label = make_label(title, "empty-title", false, 0, 0.5f);
  gtk_widget_set_halign(title_label, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(box), title_label, FALSE, FALSE, 0);
  GtkWidget* copy_label = make_label(copy, "empty-copy", true, 46, 0.5f);
  gtk_label_set_justify(GTK_LABEL(copy_label), GTK_JUSTIFY_CENTER);
  gtk_widget_set_halign(copy_label, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(box), copy_label, FALSE, FALSE, 0);
  if (action != nullptr) {
    gtk_widget_set_halign(action, GTK_ALIGN_CENTER);
    gtk_box_pack_start(GTK_BOX(box), action, FALSE, FALSE, 0);
  }
  return box;
}

static GtkWidget* make_progress_bar(double percent) {
  GtkWidget* bar = gtk_progress_bar_new();
  gtk_progress_bar_set_show_text(GTK_PROGRESS_BAR(bar), FALSE);
  gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(bar),
                                std::max(0.0, std::min(1.0, percent / 100.0)));
  gtk_widget_set_hexpand(bar, TRUE);
  return bar;
}

static void set_margin(GtkWidget* widget, int top, int right, int bottom,
                       int left) {
  gtk_widget_set_margin_top(widget, top);
  gtk_widget_set_margin_end(widget, right);
  gtk_widget_set_margin_bottom(widget, bottom);
  gtk_widget_set_margin_start(widget, left);
}

static void append_child(GtkWidget* parent, GtkWidget* child) {
  gtk_box_pack_start(GTK_BOX(parent), child, FALSE, FALSE, 0);
}

// ---------------------------------------------------------------------------
// State helpers and callbacks.

static UiView view_from_id(const std::string& id) {
  if (id == "friends") return UiView::friends;
  if (id == "achievements") return UiView::achievements;
  if (id == "profile") return UiView::profile;
  return UiView::home;
}

static const char* view_id(UiView view) {
  switch (view) {
    case UiView::friends:
      return "friends";
    case UiView::achievements:
      return "achievements";
    case UiView::profile:
      return "profile";
    case UiView::home:
    default:
      return "home";
  }
}

static const char* view_title(UiView view) {
  switch (view) {
    case UiView::friends:
      return "Friends";
    case UiView::achievements:
      return "Achievements";
    case UiView::profile:
      return "Profile";
    case UiView::home:
    default:
      return "Home";
  }
}

static void render(OverlayUi* ui);
static void render_friends_body(OverlayUi* ui);

static const FriendData* find_friend(const SnapshotData& snap,
                                     const std::string& id) {
  for (const FriendData& friend_data : snap.friends) {
    if (friend_data.id == id) return &friend_data;
  }
  return nullptr;
}

static ProfileData fallback_profile(const OverlayUi* ui, const std::string& id) {
  ProfileData profile;
  profile.id = id;
  profile.name = id;
  profile.status = "Steam profile";
  const SnapshotData& snap = ui->snap;
  if (!id.empty() && snap.user.id == id) {
    profile.name = snap.user.name.empty() ? id : snap.user.name;
    profile.avatar = snap.user.avatar;
    profile.status = snap.user.status.empty() ? "Steam" : snap.user.status;
    profile.summary = snap.user.summary;
    profile.url = snap.user.url.empty() ? steam_url_for(id, false) : snap.user.url;
    return profile;
  }
  const FriendData* person = find_friend(snap, id);
  if (person != nullptr) {
    profile.name = person->name.empty() ? id : person->name;
    profile.avatar = person->avatar;
    profile.status = person->group ? "Steam group" : "Steam friend";
    profile.url = steam_url_for(id, person->group);
    return profile;
  }
  profile.url = steam_url_for(id, false);
  return profile;
}

static void ui_show_toast(OverlayUi* ui, const std::string& message) {
  const std::string text = trim_copy(message);
  if (ui == nullptr || text.empty() || ui->toast == nullptr) return;
  gtk_label_set_text(GTK_LABEL(ui->toast_label), text.c_str());
  gtk_widget_show(ui->toast);
  if (ui->toast_timer != 0) {
    g_source_remove(ui->toast_timer);
    ui->toast_timer = 0;
  }
  ui->toast_timer = g_timeout_add(
      3200,
      [](gpointer data) -> gboolean {
        auto* state = static_cast<OverlayUi*>(data);
        state->toast_timer = 0;
        if (state->toast != nullptr) gtk_widget_hide(state->toast);
        return G_SOURCE_REMOVE;
      },
      ui);
}

static void ui_open_url(OverlayUi* ui, const std::string& raw_url) {
  const std::string url = safe_https_url(raw_url);
  if (url.empty()) {
    ui_show_toast(ui, "There is no valid link to open.");
    return;
  }
  if (ui->callbacks.open_url != nullptr) {
    ui->callbacks.open_url(url.c_str(), ui->user_data);
  } else {
    ui_show_toast(ui, "Could not open the link.");
  }
}

static void ui_request_profile(OverlayUi* ui, const std::string& id) {
  if (ui->callbacks.request_profile != nullptr) {
    ui->callbacks.request_profile(id.c_str(), ui->user_data);
  }
}

static void ui_navigate(OverlayUi* ui, UiView view);

static void ui_open_profile(OverlayUi* ui, const std::string& id,
                            const std::string& from) {
  if (id.empty()) {
    ui->view = UiView::profile;
    ui->profile_id.clear();
    render(ui);
    return;
  }
  if (ui->view != UiView::profile) ui->return_view = ui->view;
  if (!from.empty() && from != "profile") ui->return_view = view_from_id(from);

  auto existing = ui->profiles.find(id);
  const bool needs_request =
      existing == ui->profiles.end() || !existing->second.loading;
  if (needs_request) {
    ProfileEntry entry;
    if (existing != ui->profiles.end()) {
      entry.has_profile = existing->second.has_profile;
      entry.profile = existing->second.profile;
      entry.has_fallback = existing->second.has_fallback;
      entry.fallback = existing->second.fallback;
    }
    if (!entry.has_fallback) {
      entry.fallback = fallback_profile(ui, id);
      entry.has_fallback = true;
    }
    entry.loading = true;
    entry.error.clear();
    ui->profiles[id] = entry;
  }
  ui->view = UiView::profile;
  ui->profile_id = id;
  render(ui);
  if (needs_request) ui_request_profile(ui, id);
}

static void ui_navigate(OverlayUi* ui, UiView view) {
  if (view == UiView::profile) {
    const std::string self_id = ui->snap.user.id;
    if (self_id.empty()) {
      ui->view = UiView::profile;
      ui->profile_id.clear();
      render(ui);
      return;
    }
    ui_open_profile(ui, self_id,
                    ui->view == UiView::profile ? view_id(ui->return_view)
                                                : view_id(ui->view));
    return;
  }
  ui->view = view;
  ui->profile_id.clear();
  if (view != UiView::friends) ui->friend_filter.clear();
  render(ui);
}

static void on_nav_clicked(GtkButton* button, gpointer) {
  auto* ui = static_cast<OverlayUi*>(
      g_object_get_data(G_OBJECT(button), "overlay-ui"));
  const char* target = static_cast<const char*>(
      g_object_get_data(G_OBJECT(button), "view-id"));
  if (ui == nullptr || target == nullptr) return;
  ui_navigate(ui, view_from_id(target));
}

static void on_close_clicked(GtkButton* button, gpointer) {
  auto* ui = static_cast<OverlayUi*>(
      g_object_get_data(G_OBJECT(button), "overlay-ui"));
  if (ui == nullptr || ui->callbacks.close == nullptr) return;
  ui->callbacks.close(ui->user_data);
}

static void on_back_clicked(GtkButton* button, gpointer) {
  auto* ui = static_cast<OverlayUi*>(
      g_object_get_data(G_OBJECT(button), "overlay-ui"));
  const char* target = static_cast<const char*>(
      g_object_get_data(G_OBJECT(button), "back-view"));
  if (ui == nullptr) return;
  ui_navigate(ui, view_from_id(target != nullptr ? target : "friends"));
}

static void on_profile_clicked(GtkButton* button, gpointer) {
  auto* ui = static_cast<OverlayUi*>(
      g_object_get_data(G_OBJECT(button), "overlay-ui"));
  const char* id = static_cast<const char*>(
      g_object_get_data(G_OBJECT(button), "profile-id"));
  const char* from = static_cast<const char*>(
      g_object_get_data(G_OBJECT(button), "from-view"));
  if (ui == nullptr || id == nullptr) return;
  ui_open_profile(ui, id, from != nullptr ? from : view_id(ui->view));
}

static void on_open_url_clicked(GtkButton* button, gpointer) {
  auto* ui = static_cast<OverlayUi*>(
      g_object_get_data(G_OBJECT(button), "overlay-ui"));
  const char* url = static_cast<const char*>(
      g_object_get_data(G_OBJECT(button), "open-url"));
  if (ui == nullptr) return;
  ui_open_url(ui, url != nullptr ? url : "");
}

static void set_button_data(GtkWidget* button, OverlayUi* ui, const char* key,
                            const std::string& value) {
  attach_ui(button, ui);
  g_object_set_data_full(G_OBJECT(button), key, g_strdup(value.c_str()), g_free);
}

static void on_friend_search_changed(GtkEditable* editable, gpointer data) {
  auto* ui = static_cast<OverlayUi*>(data);
  if (ui == nullptr) return;
  const char* text = gtk_entry_get_text(GTK_ENTRY(editable));
  ui->friend_filter = text != nullptr ? text : "";
  render_friends_body(ui);
}

static void refresh_shortcut_slots(OverlayUi* ui) {
  GtkWidget* slots[2] = {ui->rail_shortcut_slot, ui->top_shortcut_slot};
  for (GtkWidget* slot : slots) {
    if (slot == nullptr) continue;
    clear_container(slot);
    append_child(slot, shortcut_keys_widget(ui->snap.shortcut));
    gtk_widget_show_all(slot);
  }
}

static void refresh_chrome_content(OverlayUi* ui) {
  const SnapshotData& snap = ui->snap;
  int friend_count = 0;
  for (const FriendData& friend_data : snap.friends) {
    if (!friend_data.group) ++friend_count;
  }
  for (int i = 0; i < kNavCount; ++i) {
    set_class_enabled(ui->nav_buttons[i], "active",
                      static_cast<int>(ui->view) == i);
  }
  if (ui->nav_badges[1] != nullptr) {
    const bool has_badge = friend_count > 0;
    const std::string value = has_badge ? std::to_string(friend_count) : "";
    gtk_label_set_text(GTK_LABEL(ui->nav_badges[1]), value.c_str());
    gtk_widget_set_no_show_all(ui->nav_badges[1], !has_badge);
    gtk_widget_set_visible(ui->nav_badges[1],
                           has_badge && !ui->compact_rail);
  }
  if (ui->crumb_title != nullptr) {
    gtk_label_set_text(GTK_LABEL(ui->crumb_title), view_title(ui->view));
  }
  if (ui->game_pill_label != nullptr) {
    gtk_label_set_text(GTK_LABEL(ui->game_pill_label),
                       snap.game.name.c_str());
    gtk_widget_set_tooltip_text(ui->game_pill, snap.game.name.c_str());
  }
  refresh_shortcut_slots(ui);
}

static void apply_compact_rail(OverlayUi* ui, bool compact) {
  ui->compact_rail = compact;
  set_class_enabled(ui->rail, "compact", compact);
  gtk_widget_set_size_request(ui->rail, compact ? 76 : 236, -1);
  if (ui->brand != nullptr) {
    gtk_widget_set_halign(ui->brand, compact ? GTK_ALIGN_CENTER : GTK_ALIGN_FILL);
  }
  if (ui->brand_text != nullptr) gtk_widget_set_visible(ui->brand_text, !compact);
  for (int i = 0; i < kNavCount; ++i) {
    if (ui->nav_labels[i] != nullptr) {
      gtk_widget_set_visible(ui->nav_labels[i], !compact);
    }
    if (ui->nav_contents[i] != nullptr) {
      gtk_widget_set_halign(ui->nav_contents[i],
                            compact ? GTK_ALIGN_CENTER : GTK_ALIGN_FILL);
    }
    if (ui->nav_badges[i] != nullptr) {
      const bool has_text =
          gtk_label_get_text(GTK_LABEL(ui->nav_badges[i]))[0] != '\0';
      gtk_widget_set_visible(ui->nav_badges[i], has_text && !compact);
    }
  }
  if (ui->rail_foot != nullptr) gtk_widget_set_visible(ui->rail_foot, !compact);
  if (ui->game_pill != nullptr) gtk_widget_set_visible(ui->game_pill, !compact);
}

static void apply_layout(OverlayUi* ui) {
  const int width = ui->width;
  const int height = ui->height;
  if (ui->shell == nullptr || width <= 1 || height <= 1) return;
  const bool full_bleed = width < 700;
  const int margin_x =
      full_bleed ? 0
                 : std::clamp(static_cast<int>(std::lround(width * 0.03)), 16, 44);
  const int margin_y =
      full_bleed ? 0
                 : std::clamp(static_cast<int>(std::lround(height * 0.03)), 14, 36);
  const int shell_width = std::min(1180, std::max(320, width - margin_x * 2));
  set_margin(ui->shell, margin_y, 0, margin_y, 0);
  gtk_widget_set_size_request(ui->shell, shell_width, -1);
  set_class_enabled(ui->shell, "full-bleed", full_bleed);
  set_class_enabled(ui->rail, "full-bleed", full_bleed);
  const bool compact = shell_width < 760;
  if (compact != ui->compact_rail) {
    apply_compact_rail(ui, compact);
    render(ui);  // Some views stack their columns when space is tight.
  }
}

static void on_root_size_allocate(GtkWidget*, GdkRectangle* allocation,
                                  gpointer data) {
  auto* ui = static_cast<OverlayUi*>(data);
  if (allocation->width == ui->width && allocation->height == ui->height) return;
  ui->width = allocation->width;
  ui->height = allocation->height;
  // Size requests changed during an allocation are ignored by GTK.
  if (ui->layout_idle == 0) {
    ui->layout_idle = g_idle_add(
        [](gpointer state) -> gboolean {
          auto* ui = static_cast<OverlayUi*>(state);
          ui->layout_idle = 0;
          apply_layout(ui);
          return G_SOURCE_REMOVE;
        },
        ui);
  }
}

static GtkWidget* make_loading_widget() {
  GtkWidget* content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
  gtk_widget_set_halign(content, GTK_ALIGN_CENTER);
  gtk_widget_set_valign(content, GTK_ALIGN_CENTER);
  GtkWidget* spinner = gtk_spinner_new();
  gtk_widget_set_halign(spinner, GTK_ALIGN_CENTER);
  gtk_spinner_start(GTK_SPINNER(spinner));
  gtk_box_pack_start(GTK_BOX(content), spinner, FALSE, FALSE, 0);
  GtkWidget* label = make_label("Loading…", "boot", false, 0, 0.5f);
  gtk_widget_set_halign(label, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(content), label, FALSE, FALSE, 0);
  return centered_widget(content);
}

static void build_chrome(OverlayUi* ui) {
  if (ui->chrome_built) return;
  ui->shell = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  add_class(ui->shell, "shell");
  gtk_widget_set_halign(ui->shell, GTK_ALIGN_CENTER);
  gtk_widget_set_valign(ui->shell, GTK_ALIGN_FILL);

  // Rail.
  ui->rail = gtk_box_new(GTK_ORIENTATION_VERTICAL, 22);
  add_class(ui->rail, "rail");
  gtk_widget_set_size_request(ui->rail, 236, -1);
  gtk_widget_set_hexpand(ui->rail, FALSE);

  ui->brand = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 11);
  add_class(ui->brand, "brand");
  set_margin(ui->brand, 2, 8, 0, 8);
  GtkWidget* brand_mark = make_icon("applications-games-symbolic", 22, "brand-mark");
  gtk_widget_set_size_request(brand_mark, 38, 38);
  gtk_box_pack_start(GTK_BOX(ui->brand), brand_mark, FALSE, FALSE, 0);
  ui->brand_text = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
  add_class(ui->brand_text, "brand-text");
  gtk_box_pack_start(GTK_BOX(ui->brand_text),
                     make_label("Tintcade", "brand-name"), FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(ui->brand_text),
                     make_label("IN-GAME", "brand-sub"), FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(ui->brand), ui->brand_text, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(ui->rail), ui->brand, FALSE, FALSE, 0);

  struct NavSpec {
    const char* id;
    const char* label;
    const char* icon;
  };
  const NavSpec nav_specs[kNavCount] = {
      {"home", "Home", "go-home-symbolic"},
      {"friends", "Friends", "system-users-symbolic"},
      {"achievements", "Achievements", "starred-symbolic"},
      {"profile", "Profile", "avatar-default-symbolic"},
  };
  GtkWidget* nav_box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 5);
  add_class(nav_box, "nav");
  for (int i = 0; i < kNavCount; ++i) {
    GtkWidget* button = make_plain_button("nav-item");
    attach_ui(button, ui);
    g_object_set_data(G_OBJECT(button), "view-id",
                      const_cast<char*>(nav_specs[i].id));
    GtkWidget* content = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12);
    add_class(content, "nav-content");
    gtk_widget_set_valign(content, GTK_ALIGN_CENTER);
    gtk_box_pack_start(GTK_BOX(content),
                       make_icon(nav_specs[i].icon, 20), FALSE, FALSE, 0);
    GtkWidget* label = make_label(nav_specs[i].label, "nav-label", false, 0, 0.0f);
    gtk_widget_set_hexpand(label, TRUE);
    gtk_box_pack_start(GTK_BOX(content), label, TRUE, TRUE, 0);
    GtkWidget* badge = nullptr;
    if (i == 1) {
      badge = make_label("0", "nav-badge", false, 0, 0.5f);
      gtk_widget_set_valign(badge, GTK_ALIGN_CENTER);
      gtk_widget_set_halign(badge, GTK_ALIGN_END);
      gtk_widget_set_no_show_all(badge, TRUE);
      gtk_widget_hide(badge);
      gtk_box_pack_end(GTK_BOX(content), badge, FALSE, FALSE, 0);
    }
    ui->nav_buttons[i] = button;
    ui->nav_contents[i] = content;
    ui->nav_labels[i] = label;
    ui->nav_badges[i] = badge;
    gtk_container_add(GTK_CONTAINER(button), content);
    g_signal_connect(button, "clicked", G_CALLBACK(on_nav_clicked), nullptr);
    gtk_box_pack_start(GTK_BOX(nav_box), button, FALSE, FALSE, 0);
  }
  gtk_box_pack_start(GTK_BOX(ui->rail), nav_box, FALSE, FALSE, 0);

  ui->rail_foot = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
  add_class(ui->rail_foot, "rail-foot");
  ui->rail_shortcut_slot = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_box_pack_start(GTK_BOX(ui->rail_foot), ui->rail_shortcut_slot, FALSE,
                     FALSE, 0);
  GtkWidget* note = make_label(
      "Use this shortcut to open or close the overlay.", "shortcut-note",
      true, 24, 0.0f);
  gtk_box_pack_start(GTK_BOX(ui->rail_foot), note, FALSE, FALSE, 0);
  gtk_box_pack_end(GTK_BOX(ui->rail), ui->rail_foot, FALSE, FALSE, 0);

  // Main pane.
  GtkWidget* main_pane = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  add_class(main_pane, "main-pane");
  gtk_widget_set_hexpand(main_pane, TRUE);
  gtk_widget_set_vexpand(main_pane, TRUE);

  GtkWidget* topbar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 16);
  add_class(topbar, "topbar");
  GtkWidget* crumb = gtk_box_new(GTK_ORIENTATION_VERTICAL, 3);
  gtk_widget_set_valign(crumb, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(crumb),
                     make_label("TINTCADE OVERLAY", "eyebrow"), FALSE, FALSE, 0);
  ui->crumb_title = make_label("Home", "crumb-title");
  gtk_box_pack_start(GTK_BOX(crumb), ui->crumb_title, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(topbar), crumb, FALSE, FALSE, 0);

  GtkWidget* actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  gtk_widget_set_valign(actions, GTK_ALIGN_CENTER);
  gtk_widget_set_halign(actions, GTK_ALIGN_END);
  gtk_widget_set_hexpand(actions, TRUE);

  ui->game_pill = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 7);
  add_class(ui->game_pill, "game-pill");
  gtk_widget_set_valign(ui->game_pill, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(ui->game_pill),
                     make_icon("applications-games-symbolic", 16), FALSE,
                     FALSE, 0);
  ui->game_pill_label = make_ellipsis_label("Steam game", "game-pill-label", 24);
  gtk_box_pack_start(GTK_BOX(ui->game_pill), ui->game_pill_label, TRUE, TRUE, 0);
  gtk_box_pack_start(GTK_BOX(actions), ui->game_pill, FALSE, FALSE, 0);

  ui->top_shortcut_slot = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_widget_set_valign(ui->top_shortcut_slot, GTK_ALIGN_CENTER);
  set_margin(ui->top_shortcut_slot, 0, 4, 0, 4);
  gtk_box_pack_start(GTK_BOX(actions), ui->top_shortcut_slot, FALSE, FALSE, 0);

  GtkWidget* close_button = make_plain_button("close-btn");
  attach_ui(close_button, ui);
  GtkWidget* close_content = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 7);
  gtk_widget_set_valign(close_content, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(close_content),
                     make_icon("window-close-symbolic", 17), FALSE, FALSE, 0);
  GtkWidget* esc = make_label("Esc", "kbd", false, 0, 0.5f);
  gtk_widget_set_valign(esc, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(close_content), esc, FALSE, FALSE, 0);
  gtk_container_add(GTK_CONTAINER(close_button), close_content);
  g_signal_connect(close_button, "clicked", G_CALLBACK(on_close_clicked),
                   nullptr);
  gtk_box_pack_start(GTK_BOX(actions), close_button, FALSE, FALSE, 0);
  gtk_box_pack_end(GTK_BOX(topbar), actions, TRUE, TRUE, 0);
  gtk_box_pack_start(GTK_BOX(main_pane), topbar, FALSE, FALSE, 0);

  ui->scrolled = gtk_scrolled_window_new(nullptr, nullptr);
  gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(ui->scrolled),
                                 GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
  gtk_scrolled_window_set_overlay_scrolling(GTK_SCROLLED_WINDOW(ui->scrolled),
                                            FALSE);
  gtk_scrolled_window_set_shadow_type(GTK_SCROLLED_WINDOW(ui->scrolled),
                                      GTK_SHADOW_NONE);
  gtk_widget_set_hexpand(ui->scrolled, TRUE);
  gtk_widget_set_vexpand(ui->scrolled, TRUE);
  ui->content_box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  add_class(ui->content_box, "content");
  gtk_widget_set_hexpand(ui->content_box, TRUE);
  gtk_container_add(GTK_CONTAINER(ui->scrolled), ui->content_box);
  gtk_box_pack_start(GTK_BOX(main_pane), ui->scrolled, TRUE, TRUE, 0);

  gtk_box_pack_start(GTK_BOX(ui->shell), ui->rail, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(ui->shell), main_pane, TRUE, TRUE, 0);

  gtk_box_set_center_widget(GTK_BOX(ui->stage), nullptr);
  ui->loading = nullptr;
  gtk_box_set_center_widget(GTK_BOX(ui->stage), ui->shell);

  ui->toast = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  add_class(ui->toast, "toast");
  gtk_widget_set_halign(ui->toast, GTK_ALIGN_CENTER);
  gtk_widget_set_valign(ui->toast, GTK_ALIGN_END);
  set_margin(ui->toast, 0, 0, 42, 0);
  ui->toast_label = make_label("", "toast-label", true, 56, 0.5f);
  gtk_label_set_justify(GTK_LABEL(ui->toast_label), GTK_JUSTIFY_CENTER);
  gtk_box_pack_start(GTK_BOX(ui->toast), ui->toast_label, FALSE, FALSE, 0);
  gtk_overlay_add_overlay(GTK_OVERLAY(ui->overlay), ui->toast);
  gtk_widget_show_all(ui->toast);
  gtk_widget_set_no_show_all(ui->toast, TRUE);
  gtk_widget_hide(ui->toast);

  ui->chrome_built = true;
  gtk_widget_show_all(ui->shell);
  apply_compact_rail(ui, false);
  apply_layout(ui);
  refresh_chrome_content(ui);
}

// ---------------------------------------------------------------------------
// View renderers.

static double ach_percent(int total, int unlocked) {
  if (total <= 0) return 0.0;
  const int value = unlocked < 0 ? 0 : unlocked;
  const double percent = std::round(100.0 * value / total);
  return std::max(0.0, std::min(100.0, percent));
}

static int friend_count_of(const SnapshotData& snap) {
  int count = 0;
  for (const FriendData& friend_data : snap.friends) {
    if (!friend_data.group) ++count;
  }
  return count;
}

static GtkWidget* tip_row(const std::string& text, GtkWidget* trailing,
                          bool first) {
  GtkWidget* row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12);
  add_class(row, "tip-row");
  if (first) add_class(row, "tip-row-first");
  gtk_widget_set_valign(row, GTK_ALIGN_CENTER);
  GtkWidget* label = make_label(text, "tip-label", true, 26, 0.0f);
  gtk_widget_set_hexpand(label, TRUE);
  gtk_box_pack_start(GTK_BOX(row), label, TRUE, TRUE, 0);
  gtk_box_pack_end(GTK_BOX(row), trailing, FALSE, FALSE, 0);
  return row;
}

static GtkWidget* build_home_view(OverlayUi* ui) {
  const SnapshotData& snap = ui->snap;
  const GameData& game = snap.game;
  const bool has_ach = game.ach_total > 0;
  const int unlocked = has_ach ? std::max(0, game.ach_unlocked) : 0;
  const double percent = has_ach ? ach_percent(game.ach_total, unlocked) : 0.0;

  GtkWidget* grid = gtk_box_new(ui->compact_rail ? GTK_ORIENTATION_VERTICAL
                                                 : GTK_ORIENTATION_HORIZONTAL,
                                16);
  gtk_widget_set_hexpand(grid, TRUE);

  GtkWidget* hero = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  add_class(hero, "hero");
  gtk_widget_set_hexpand(hero, TRUE);
  gtk_widget_set_vexpand(hero, TRUE);
  gtk_widget_set_valign(hero, GTK_ALIGN_FILL);

  GtkWidget* live_pill = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  add_class(live_pill, "live-pill");
  gtk_widget_set_halign(live_pill, GTK_ALIGN_START);
  gtk_widget_set_valign(live_pill, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(live_pill), make_label("●", "live-dot"), FALSE,
                     FALSE, 0);
  gtk_box_pack_start(GTK_BOX(live_pill),
                     make_label("NOW PLAYING", "live-copy"), FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(hero), live_pill, FALSE, FALSE, 0);

  GtkWidget* title = make_label(game.name, "hero-title", true, 22, 0.0f);
  set_margin(title, 18, 0, 10, 0);
  gtk_box_pack_start(GTK_BOX(hero), title, FALSE, FALSE, 0);

  GtkWidget* copy = make_label(
      "Reach your friends, achievements and Steam profile without leaving "
      "the game.",
      "hero-copy", true, 48, 0.0f);
  gtk_box_pack_start(GTK_BOX(hero), copy, FALSE, FALSE, 0);

  GtkWidget* meta = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  set_margin(meta, 18, 0, 0, 0);
  if (!game.playtime.empty()) {
    gtk_box_pack_start(GTK_BOX(meta),
                       make_chip(ui, "preferences-system-time-symbolic",
                                 game.playtime),
                       FALSE, FALSE, 0);
  }
  gtk_box_pack_start(GTK_BOX(meta),
                     make_chip(ui, "applications-games-symbolic",
                               "App ID " + std::to_string(game.appid)),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(meta),
                     make_chip(ui, "system-users-symbolic",
                               count_label(friend_count_of(snap), "friend",
                                           "friends")),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(hero), meta, FALSE, FALSE, 0);

  GtkWidget* bottom = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  GtkWidget* progress_box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 9);
  GtkWidget* progress_label = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12);
  gtk_box_pack_start(GTK_BOX(progress_label),
                     make_label("Achievements", "progress-label-strong"), FALSE,
                     FALSE, 0);
  const std::string progress_text =
      has_ach ? std::to_string(unlocked) + " / " +
                    std::to_string(game.ach_total) + " · " +
                    std::to_string(static_cast<int>(percent)) + "%"
              : "No data";
  GtkWidget* progress_value =
      make_label(progress_text, "progress-label-text", false, 0, 1.0f);
  gtk_widget_set_hexpand(progress_value, TRUE);
  gtk_box_pack_end(GTK_BOX(progress_label), progress_value, TRUE, TRUE, 0);
  gtk_box_pack_start(GTK_BOX(progress_box), progress_label, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(progress_box), make_progress_bar(percent), FALSE,
                     FALSE, 0);
  gtk_box_pack_start(GTK_BOX(bottom), progress_box, FALSE, FALSE, 0);

  GtkWidget* actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 9);
  set_margin(actions, 18, 0, 0, 0);
  GtkWidget* ach_button = make_button("View achievements", "starred-symbolic",
                                      "filled");
  attach_ui(ach_button, ui);
  g_object_set_data(G_OBJECT(ach_button), "view-id",
                    const_cast<char*>("achievements"));
  g_signal_connect(ach_button, "clicked", G_CALLBACK(on_nav_clicked), nullptr);
  gtk_box_pack_start(GTK_BOX(actions), ach_button, FALSE, FALSE, 0);
  if (game.appid > 0) {
    const std::string store_url =
        "https://store.steampowered.com/app/" + std::to_string(game.appid) + "/";
    GtkWidget* store_button =
        make_button("Store page", "web-browser-symbolic", "outlined");
    set_button_data(store_button, ui, "open-url", store_url);
    g_signal_connect(store_button, "clicked", G_CALLBACK(on_open_url_clicked),
                     nullptr);
    gtk_box_pack_start(GTK_BOX(actions), store_button, FALSE, FALSE, 0);
  }
  gtk_box_pack_start(GTK_BOX(bottom), actions, FALSE, FALSE, 0);
  set_margin(bottom, 26, 0, 0, 0);
  gtk_box_pack_end(GTK_BOX(hero), bottom, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(grid), hero, TRUE, TRUE, 0);

  // Side stack: own profile card + quick tips.
  GtkWidget* side = gtk_box_new(GTK_ORIENTATION_VERTICAL, 16);
  gtk_widget_set_size_request(side, 300, -1);
  gtk_widget_set_hexpand(side, ui->compact_rail);
  gtk_widget_set_valign(side, GTK_ALIGN_FILL);

  GtkWidget* me_card = gtk_box_new(GTK_ORIENTATION_VERTICAL, 16);
  add_class(me_card, "card");
  gtk_widget_set_vexpand(me_card, TRUE);
  GtkWidget* me_head = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 13);
  gtk_widget_set_valign(me_head, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(me_head),
                     avatar_widget(ui, snap.user.avatar, snap.user.name, 64),
                     FALSE, FALSE, 0);
  GtkWidget* me_copy = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
  gtk_widget_set_hexpand(me_copy, TRUE);
  gtk_widget_set_valign(me_copy, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(me_copy),
                     make_ellipsis_label(snap.user.name, "me-name", 20), FALSE,
                     FALSE, 0);
  GtkWidget* me_status = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
  gtk_box_pack_start(GTK_BOX(me_status), make_label("●", "status-dot"), FALSE,
                     FALSE, 0);
  gtk_box_pack_start(GTK_BOX(me_status),
                     make_label(snap.user.status.empty() ? "Steam"
                                                         : snap.user.status,
                                "me-status"),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(me_copy), me_status, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(me_head), me_copy, TRUE, TRUE, 0);
  gtk_box_pack_start(GTK_BOX(me_card), me_head, FALSE, FALSE, 0);

  GtkWidget* own_profile = make_button("Open your profile", "avatar-default-symbolic",
                                       "tonal");
  attach_ui(own_profile, ui);
  g_object_set_data(G_OBJECT(own_profile), "view-id",
                    const_cast<char*>("profile"));
  g_signal_connect(own_profile, "clicked", G_CALLBACK(on_nav_clicked), nullptr);
  gtk_widget_set_hexpand(own_profile, TRUE);
  gtk_box_pack_start(GTK_BOX(me_card), own_profile, FALSE, FALSE, 0);
  GtkWidget* friend_list = make_button("Friends list", "system-users-symbolic",
                                       "outlined");
  attach_ui(friend_list, ui);
  g_object_set_data(G_OBJECT(friend_list), "view-id",
                    const_cast<char*>("friends"));
  g_signal_connect(friend_list, "clicked", G_CALLBACK(on_nav_clicked), nullptr);
  gtk_widget_set_hexpand(friend_list, TRUE);
  gtk_box_pack_start(GTK_BOX(me_card), friend_list, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(side), me_card, TRUE, TRUE, 0);

  GtkWidget* tips_card = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
  add_class(tips_card, "card");
  GtkWidget* tips_title = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  gtk_box_pack_start(GTK_BOX(tips_title), make_icon("starred-symbolic", 16),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(tips_title),
                     make_label("QUICK TIPS", "tips-title"), FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(tips_card), tips_title, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(tips_card),
                     tip_row("Open / close overlay",
                             shortcut_keys_widget(snap.shortcut), true),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(tips_card),
                     tip_row("Open in your browser",
                             make_icon("web-browser-symbolic", 15, "friend-arrow"),
                             false),
                     FALSE, FALSE, 0);
  GtkWidget* esc_key = make_label("Esc", "kbd", false, 0, 0.5f);
  gtk_widget_set_valign(esc_key, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(tips_card), tip_row("Close", esc_key, false),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(side), tips_card, FALSE, FALSE, 0);

  gtk_box_pack_start(GTK_BOX(grid), side, FALSE, TRUE, 0);
  return grid;
}

static bool friend_matches(const FriendData& friend_data,
                           const std::string& query) {
  if (query.empty()) return true;
  return fold_case(friend_data.name).find(query) != std::string::npos ||
         fold_case(friend_data.id).find(query) != std::string::npos;
}

static GtkWidget* friend_card(OverlayUi* ui, const FriendData& friend_data) {
  GtkWidget* card = make_plain_button("friend-card");
  set_button_data(card, ui, "profile-id", friend_data.id);
  set_button_data(card, ui, "from-view", "friends");
  gtk_widget_set_hexpand(card, TRUE);
  gtk_widget_set_tooltip_text(card, friend_data.name.c_str());
  GtkWidget* content = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 11);
  gtk_widget_set_valign(content, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(content),
                     avatar_widget(ui, friend_data.avatar, friend_data.name, 48),
                     FALSE, FALSE, 0);
  GtkWidget* copy = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
  gtk_widget_set_hexpand(copy, TRUE);
  gtk_widget_set_valign(copy, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(copy),
                     make_ellipsis_label(friend_data.name, "friend-name", 18),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(copy),
                     make_label(friend_data.group ? "Steam group"
                                                  : "Steam friend",
                                "friend-sub"),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(content), copy, TRUE, TRUE, 0);
  gtk_box_pack_end(GTK_BOX(content),
                   make_icon("go-next-symbolic", 15, "friend-arrow"), FALSE,
                   FALSE, 0);
  gtk_container_add(GTK_CONTAINER(card), content);
  g_signal_connect(card, "clicked", G_CALLBACK(on_profile_clicked), nullptr);
  return card;
}

static GtkWidget* friend_flow(OverlayUi* ui,
                              const std::vector<const FriendData*>& people) {
  GtkWidget* flow = gtk_flow_box_new();
  GtkFlowBox* box = GTK_FLOW_BOX(flow);
  gtk_flow_box_set_selection_mode(box, GTK_SELECTION_NONE);
  gtk_flow_box_set_homogeneous(box, TRUE);
  gtk_flow_box_set_column_spacing(box, 9);
  gtk_flow_box_set_row_spacing(box, 9);
  gtk_flow_box_set_min_children_per_line(box, 1);
  gtk_flow_box_set_max_children_per_line(box, 4);
  gtk_widget_set_hexpand(flow, TRUE);
  for (const FriendData* person : people) {
    GtkWidget* card = friend_card(ui, *person);
    gtk_container_add(GTK_CONTAINER(flow), card);
  }
  return flow;
}

static void render_friends_body(OverlayUi* ui) {
  if (ui == nullptr || ui->friends_body == nullptr) return;
  clear_container(ui->friends_body);
  const SnapshotData& snap = ui->snap;
  const std::string raw_query = trim_copy(ui->friend_filter);
  const std::string query = fold_case(raw_query);

  if (snap.friends.empty()) {
    GtkWidget* empty = empty_state(
        "system-users-symbolic", "Your friends list is empty",
        "Friends you add and community groups you join on Steam show up "
        "here.");
    gtk_box_pack_start(GTK_BOX(ui->friends_body), empty, FALSE, FALSE, 0);
    gtk_widget_show_all(ui->friends_body);
    return;
  }

  std::vector<const FriendData*> friends;
  std::vector<const FriendData*> groups;
  for (const FriendData& person : snap.friends) {
    if (!friend_matches(person, query)) continue;
    if (person.group) {
      groups.push_back(&person);
    } else {
      friends.push_back(&person);
    }
  }
  if (friends.empty() && groups.empty()) {
    GtkWidget* empty = empty_state(
        "system-search-symbolic", "No results",
        "No friend or group matches \"" + raw_query + "\".");
    gtk_box_pack_start(GTK_BOX(ui->friends_body), empty, FALSE, FALSE, 0);
    gtk_widget_show_all(ui->friends_body);
    return;
  }
  bool first_section = true;
  if (!friends.empty()) {
    GtkWidget* head = section_head("FRIENDS",
                                   static_cast<int>(friends.size()));
    set_margin(head, 0, 0, 10, 0);
    gtk_box_pack_start(GTK_BOX(ui->friends_body), head, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(ui->friends_body), friend_flow(ui, friends),
                       FALSE, FALSE, 0);
    first_section = false;
  }
  if (!groups.empty()) {
    GtkWidget* head = section_head("GROUPS", static_cast<int>(groups.size()));
    set_margin(head, first_section ? 0 : 18, 0, 10, 0);
    gtk_box_pack_start(GTK_BOX(ui->friends_body), head, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(ui->friends_body), friend_flow(ui, groups),
                       FALSE, FALSE, 0);
  }
  gtk_widget_show_all(ui->friends_body);
}

static GtkWidget* build_friends_view(OverlayUi* ui) {
  const SnapshotData& snap = ui->snap;
  GtkWidget* wrapper = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  GtkWidget* head = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 18);
  set_margin(head, 0, 0, 18, 0);
  GtkWidget* copy = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
  gtk_widget_set_hexpand(copy, TRUE);
  gtk_widget_set_valign(copy, GTK_ALIGN_END);
  gtk_box_pack_start(GTK_BOX(copy), make_label("Friends", "view-title"),
                     FALSE, FALSE, 0);
  const int total = friend_count_of(snap);
  const int group_count = static_cast<int>(snap.friends.size()) - total;
  std::string sub = count_label(total, "friend", "friends");
  if (group_count > 0) sub += " · " + count_label(group_count, "group", "groups");
  sub += " · Select someone to open their profile.";
  gtk_box_pack_start(GTK_BOX(copy), make_label(sub, "view-sub", true, 60),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(head), copy, TRUE, TRUE, 0);

  GtkWidget* search = gtk_search_entry_new();
  gtk_entry_set_placeholder_text(GTK_ENTRY(search), "Search friends or groups");
  gtk_entry_set_text(GTK_ENTRY(search), ui->friend_filter.c_str());
  gtk_widget_set_size_request(search, 260, -1);
  gtk_widget_set_valign(search, GTK_ALIGN_END);
  add_class(search, "search-input");
  g_signal_connect(search, "search-changed",
                   G_CALLBACK(on_friend_search_changed), ui);
  gtk_box_pack_end(GTK_BOX(head), search, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(wrapper), head, FALSE, FALSE, 0);

  ui->friends_body = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  gtk_box_pack_start(GTK_BOX(wrapper), ui->friends_body, FALSE, FALSE, 0);
  render_friends_body(ui);
  return wrapper;
}

static GtkWidget* build_achievements_view(OverlayUi* ui) {
  const SnapshotData& snap = ui->snap;
  const GameData& game = snap.game;
  GtkWidget* wrapper = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  GtkWidget* head = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
  set_margin(head, 0, 0, 18, 0);
  gtk_box_pack_start(GTK_BOX(head), make_label("Achievements", "view-title"),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(head), make_label(game.name, "view-sub", true, 50),
                     FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(wrapper), head, FALSE, FALSE, 0);

  const std::vector<AchievementData>& items = game.achievements;
  const int total = game.ach_total > 0 ? game.ach_total
                                       : static_cast<int>(items.size());
  int unlocked = game.ach_unlocked;
  if (unlocked < 0) {
    unlocked = 0;
    for (const AchievementData& item : items) {
      if (item.unlocked) ++unlocked;
    }
  }
  if (items.empty() && total <= 0) {
    gtk_box_pack_start(
        GTK_BOX(wrapper),
        empty_state("starred-symbolic", "No achievement data",
                    "This game has no achievements, or Tintcade has not loaded "
                    "them yet."),
        FALSE, FALSE, 0);
    return wrapper;
  }
  const double percent = ach_percent(total, unlocked);
  GtkWidget* summary = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 18);
  add_class(summary, "achievements-head");
  gtk_widget_set_valign(summary, GTK_ALIGN_CENTER);
  set_margin(summary, 0, 0, 18, 0);
  gtk_box_pack_start(GTK_BOX(summary), make_progress_bar(percent), TRUE, TRUE,
                     0);
  const std::string count_text = std::to_string(unlocked) + " / " +
                                 std::to_string(total) + " · " +
                                 std::to_string(static_cast<int>(percent)) + "%";
  gtk_box_pack_end(GTK_BOX(summary),
                   make_label(count_text, "achievements-count"), FALSE, FALSE,
                   0);
  gtk_box_pack_start(GTK_BOX(wrapper), summary, FALSE, FALSE, 0);

  if (items.empty()) {
    gtk_box_pack_start(
        GTK_BOX(wrapper),
        empty_state("starred-symbolic", "Achievement list not loaded",
                    "Open the game's details page in Tintcade to load the "
                    "individual achievements."),
        FALSE, FALSE, 0);
    return wrapper;
  }

  GtkWidget* list = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
  for (const AchievementData& item : items) {
    GtkWidget* row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 14);
    add_class(row, "ach-row");
    gtk_widget_set_valign(row, GTK_ALIGN_CENTER);
    if (!item.unlocked) gtk_widget_set_opacity(row, 0.68);
    gtk_box_pack_start(
        GTK_BOX(row),
        image_tile_new(ui, item.unlocked ? item.icon : "", "", 48,
                       TileShape::rounded,
                       item.unlocked ? FallbackIcon::star : FallbackIcon::lock),
        FALSE, FALSE, 0);
    GtkWidget* copy = gtk_box_new(GTK_ORIENTATION_VERTICAL, 3);
    gtk_widget_set_hexpand(copy, TRUE);
    gtk_widget_set_valign(copy, GTK_ALIGN_CENTER);
    gtk_box_pack_start(GTK_BOX(copy),
                       make_label(item.title, "ach-title", true, 52),
                       FALSE, FALSE, 0);
    if (!item.description.empty()) {
      gtk_box_pack_start(GTK_BOX(copy),
                         make_label(item.description, "ach-desc", true, 60),
                         FALSE, FALSE, 0);
    }
    gtk_box_pack_start(GTK_BOX(row), copy, TRUE, TRUE, 0);
    GtkWidget* state = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 5);
    add_class(state, "ach-state");
    if (item.unlocked) add_class(state, "done");
    gtk_widget_set_valign(state, GTK_ALIGN_CENTER);
    gtk_box_pack_start(GTK_BOX(state),
                       make_icon(item.unlocked ? "object-select-symbolic"
                                               : "changes-prevent-symbolic",
                                 14),
                       FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(state),
                       make_label(item.unlocked ? "Unlocked" : "Locked",
                                  "ach-state"),
                       FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(row), state, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(list), row, FALSE, FALSE, 0);
  }
  gtk_box_pack_start(GTK_BOX(wrapper), list, FALSE, FALSE, 0);
  return wrapper;
}

static GtkWidget* back_icon_button(OverlayUi* ui, UiView target) {
  GtkWidget* button = make_plain_button("icon-btn");
  gtk_widget_set_halign(button, GTK_ALIGN_CENTER);
  gtk_widget_set_valign(button, GTK_ALIGN_CENTER);
  gtk_container_add(GTK_CONTAINER(button),
                    make_icon("go-previous-symbolic", 19));
  set_button_data(button, ui, "back-view", view_id(target));
  g_signal_connect(button, "clicked", G_CALLBACK(on_back_clicked), nullptr);
  return button;
}

static GtkWidget* build_profile_view(OverlayUi* ui) {
  const SnapshotData& snap = ui->snap;
  const std::string id = ui->profile_id;
  GtkWidget* wrapper = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  const UiView back_target = ui->return_view;

  if (id.empty()) {
    GtkWidget* head = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
    set_margin(head, 0, 0, 18, 0);
    gtk_box_pack_start(GTK_BOX(head), make_label("Profile", "view-title"),
                       FALSE, FALSE, 0);
    gtk_box_pack_start(
        GTK_BOX(head),
        make_label("Your Steam account was not found.", "view-sub"), FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(wrapper), head, FALSE, FALSE, 0);
    GtkWidget* back = make_button("Go back", "go-previous-symbolic",
                                  "tonal small");
    set_button_data(back, ui, "back-view", view_id(back_target));
    g_signal_connect(back, "clicked", G_CALLBACK(on_back_clicked), nullptr);
    gtk_box_pack_start(
        GTK_BOX(wrapper),
        empty_state("avatar-default-symbolic", "No Steam account found",
                    "Sign in to Steam and your profile will be available "
                    "here.",
                    back),
        FALSE, FALSE, 0);
    return wrapper;
  }

  ProfileEntry entry;
  auto existing = ui->profiles.find(id);
  if (existing != ui->profiles.end()) {
    entry = existing->second;
  } else {
    entry.fallback = fallback_profile(ui, id);
    entry.has_fallback = true;
  }
  const FriendData* person = find_friend(snap, id);
  const bool is_self = !snap.user.id.empty() && snap.user.id == id;
  const ProfileData profile =
      entry.has_profile
          ? entry.profile
          : (entry.has_fallback ? entry.fallback : fallback_profile(ui, id));
  std::string url = safe_https_url(profile.url);
  if (url.empty()) url = steam_url_for(id, person != nullptr && person->group);
  const bool loading = entry.loading;
  const std::string status =
      profile.status.empty() ? (is_self ? "Steam" : "Steam profile")
                             : profile.status;
  const std::string display_name = profile.name.empty() ? id : profile.name;

  GtkWidget* head = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 18);
  set_margin(head, 0, 0, 18, 0);
  GtkWidget* head_copy = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
  gtk_widget_set_hexpand(head_copy, TRUE);
  gtk_box_pack_start(
      GTK_BOX(head_copy),
      make_label(is_self ? "Your profile" : "Profile", "view-title"), FALSE, FALSE,
      0);
  gtk_box_pack_start(GTK_BOX(head_copy),
                     make_label(person != nullptr && person->group
                                    ? "Steam community group"
                                    : "Steam community profile", "view-sub"), FALSE,
                     FALSE, 0);
  gtk_box_pack_start(GTK_BOX(head), head_copy, TRUE, TRUE, 0);
  gtk_box_pack_end(GTK_BOX(head), back_icon_button(ui, back_target), FALSE,
                   FALSE, 0);
  gtk_box_pack_start(GTK_BOX(wrapper), head, FALSE, FALSE, 0);

  GtkWidget* body = gtk_box_new(GTK_ORIENTATION_VERTICAL, 14);
  GtkWidget* card = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 26);
  add_class(card, "profile-card");
  gtk_widget_set_valign(card, GTK_ALIGN_CENTER);
  gtk_box_pack_start(GTK_BOX(card),
                     avatar_widget(ui, profile.avatar, display_name, 136),
                     FALSE, FALSE, 0);
  GtkWidget* copy = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  gtk_widget_set_hexpand(copy, TRUE);
  gtk_box_pack_start(
      GTK_BOX(copy),
      make_label(is_self ? "YOUR STEAM PROFILE"
                 : (person != nullptr && person->group ? "STEAM GROUP"
                                                       : "STEAM PROFILE"), "eyebrow"),
      FALSE, FALSE, 0);
  GtkWidget* name = make_label(display_name, "profile-name", true, 26, 0.0f);
  set_margin(name, 7, 0, 0, 0);
  gtk_box_pack_start(GTK_BOX(copy), name, FALSE, FALSE, 0);
  GtkWidget* status_row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 7);
  set_margin(status_row, 10, 0, 0, 0);
  gtk_box_pack_start(GTK_BOX(status_row), make_label("●", "status-dot"), FALSE,
                     FALSE, 0);
  gtk_box_pack_start(GTK_BOX(status_row),
                     make_label(status, "profile-status"), FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(copy), status_row, FALSE, FALSE, 0);
  if (!profile.summary.empty()) {
    GtkWidget* summary = make_label(profile.summary, "profile-summary", true,
                                    62, 0.0f);
    gtk_label_set_selectable(GTK_LABEL(summary), TRUE);
    set_margin(summary, 14, 0, 0, 0);
    gtk_box_pack_start(GTK_BOX(copy), summary, FALSE, FALSE, 0);
  }
  GtkWidget* meta = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  set_margin(meta, 15, 0, 0, 0);
  gtk_box_pack_start(GTK_BOX(meta),
                     make_chip(ui, "avatar-default-symbolic", id), FALSE,
                     FALSE, 0);
  if (person != nullptr && person->group) {
    gtk_box_pack_start(GTK_BOX(meta),
                       make_chip(ui, "system-users-symbolic", "Steam group"),
                       FALSE, FALSE, 0);
  }
  gtk_box_pack_start(GTK_BOX(copy), meta, FALSE, FALSE, 0);

  GtkWidget* actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 9);
  add_class(actions, "profile-actions");
  set_margin(actions, 20, 0, 0, 0);
  if (!url.empty()) {
    GtkWidget* open_button =
        make_button("Open in browser", "web-browser-symbolic", "filled");
    set_button_data(open_button, ui, "open-url", url);
    g_signal_connect(open_button, "clicked", G_CALLBACK(on_open_url_clicked),
                     nullptr);
    gtk_box_pack_start(GTK_BOX(actions), open_button, FALSE, FALSE, 0);
  }
  GtkWidget* back_button =
      make_button("Back", "go-previous-symbolic", "outlined");
  set_button_data(back_button, ui, "back-view", view_id(back_target));
  g_signal_connect(back_button, "clicked", G_CALLBACK(on_back_clicked),
                   nullptr);
  gtk_box_pack_start(GTK_BOX(actions), back_button, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(copy), actions, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(card), copy, TRUE, TRUE, 0);
  gtk_box_pack_start(GTK_BOX(body), card, FALSE, FALSE, 0);

  if (loading) {
    GtkWidget* loading_row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 9);
    add_class(loading_row, "loading-row");
    gtk_widget_set_valign(loading_row, GTK_ALIGN_CENTER);
    set_margin(loading_row, 0, 4, 0, 4);
    GtkWidget* spinner = gtk_spinner_new();
    gtk_spinner_start(GTK_SPINNER(spinner));
    gtk_box_pack_start(GTK_BOX(loading_row), spinner, FALSE, FALSE, 0);
    gtk_box_pack_start(
        GTK_BOX(loading_row),
        make_label("Getting profile details from Steam…", "loading-row"),
        FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(body), loading_row, FALSE, FALSE, 0);
  }
  if (!entry.error.empty()) {
    GtkWidget* notice = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 9);
    add_class(notice, "notice");
    gtk_widget_set_valign(notice, GTK_ALIGN_CENTER);
    gtk_box_pack_start(GTK_BOX(notice), make_icon("view-refresh-symbolic", 17),
                       FALSE, FALSE, 0);
    gtk_box_pack_start(
        GTK_BOX(notice),
        make_label("Could not refresh this profile. Showing cached details.",
                   "notice-label", true, 60),
        TRUE, TRUE, 0);
    gtk_box_pack_start(GTK_BOX(body), notice, FALSE, FALSE, 0);
  }
  gtk_box_pack_start(GTK_BOX(wrapper), body, FALSE, FALSE, 0);
  return wrapper;
}

static void render(OverlayUi* ui) {
  if (ui == nullptr || !ui->has_snapshot) return;
  if (!ui->chrome_built) build_chrome(ui);
  refresh_chrome_content(ui);
  clear_container(ui->content_box);
  ui->friends_body = nullptr;
  GtkWidget* view = nullptr;
  switch (ui->view) {
    case UiView::friends:
      view = build_friends_view(ui);
      break;
    case UiView::achievements:
      view = build_achievements_view(ui);
      break;
    case UiView::profile:
      view = build_profile_view(ui);
      break;
    case UiView::home:
    default:
      view = build_home_view(ui);
      break;
  }
  if (view != nullptr) {
    gtk_widget_set_vexpand(view, FALSE);
    gtk_widget_set_valign(view, GTK_ALIGN_START);
    gtk_box_pack_start(GTK_BOX(ui->content_box), view, FALSE, FALSE, 0);
  }
  gtk_widget_show_all(ui->content_box);
  if (ui->scrolled != nullptr) {
    GtkAdjustment* adjustment = gtk_scrolled_window_get_vadjustment(
        GTK_SCROLLED_WINDOW(ui->scrolled));
    if (adjustment != nullptr) gtk_adjustment_set_value(adjustment, 0.0);
  }
}

// ---------------------------------------------------------------------------
// Public API.

}  // namespace

OverlayUi* overlay_ui_new(const OverlayUiCallbacks* callbacks,
                          gpointer user_data) {
  auto* ui = new OverlayUi();
  if (callbacks != nullptr) ui->callbacks = *callbacks;
  ui->user_data = user_data;
  install_css(ui);

  ui->root = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  add_class(ui->root, "scrim");
  gtk_widget_set_hexpand(ui->root, TRUE);
  gtk_widget_set_vexpand(ui->root, TRUE);

  ui->overlay = gtk_overlay_new();
  gtk_widget_set_hexpand(ui->overlay, TRUE);
  gtk_widget_set_vexpand(ui->overlay, TRUE);
  gtk_box_pack_start(GTK_BOX(ui->root), ui->overlay, TRUE, TRUE, 0);
  ui->stage = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_widget_set_hexpand(ui->stage, TRUE);
  gtk_widget_set_vexpand(ui->stage, TRUE);
  gtk_container_add(GTK_CONTAINER(ui->overlay), ui->stage);
  ui->loading = make_loading_widget();
  gtk_box_set_center_widget(GTK_BOX(ui->stage), ui->loading);
  g_signal_connect(ui->root, "size-allocate",
                   G_CALLBACK(on_root_size_allocate), ui);
  return ui;
}

void overlay_ui_free(OverlayUi* ui) {
  if (ui == nullptr) return;
  if (ui->toast_timer != 0) g_source_remove(ui->toast_timer);
  if (ui->layout_idle != 0) g_source_remove(ui->layout_idle);
  if (ui->root != nullptr) gtk_widget_destroy(ui->root);
  if (ui->soup != nullptr) {
    soup_session_abort(ui->soup);
    g_object_unref(ui->soup);
    ui->soup = nullptr;
  }
  for (auto& entry : ui->image_cache) {
    if (entry.second != nullptr) g_object_unref(entry.second);
  }
  ui->image_cache.clear();
  delete ui;
}

void overlay_ui_open_profile(OverlayUi* ui, const char* id) {
  if (ui == nullptr || id == nullptr || *id == '\0') return;
  ui_open_profile(ui, id, "");
}

void overlay_ui_set_size(OverlayUi* ui, int width, int height) {
  if (ui == nullptr || (width == ui->width && height == ui->height)) return;
  ui->width = width;
  ui->height = height;
  apply_layout(ui);
}

GtkWidget* overlay_ui_widget(OverlayUi* ui) {
  return ui != nullptr ? ui->root : nullptr;
}

void overlay_ui_receive(OverlayUi* ui, JsonObject* message) {
  if (ui == nullptr || message == nullptr) return;
  const std::string type = json_string(message, "type", "");
  if (type == "init") {
    JsonObject* snapshot = json_object_member(message, "snapshot");
    ui->snap = parse_snapshot(snapshot);
    ui->has_snapshot = true;
    if (!ui->chrome_built) build_chrome(ui);
    render(ui);
    return;
  }
  if (type == "command") {
    const std::string target = json_string(message, "view", "");
    if (target == "home" || target == "friends" || target == "achievements") {
      const UiView next = view_from_id(target);
      if (ui->view == UiView::profile) ui->return_view = next;
      ui->view = next;
      ui->profile_id.clear();
      if (next != UiView::friends) ui->friend_filter.clear();
      render(ui);
    } else if (target == "profile") {
      if (!ui->profile_id.empty()) {
        ui_open_profile(ui, ui->profile_id, "profile");
      } else {
        ui_navigate(ui, UiView::profile);
      }
    }
    return;
  }
  if (type == "profile") {
    const std::string id = json_string(message, "id", "");
    if (id.empty()) return;
    ProfileEntry entry;
    auto previous = ui->profiles.find(id);
    if (previous != ui->profiles.end()) {
      entry.has_fallback = previous->second.has_fallback;
      entry.fallback = previous->second.fallback;
    }
    entry.loading = false;
    entry.error = json_string(message, "error", "");
    JsonObject* profile_object = json_object_member(message, "profile");
    if (profile_object != nullptr) {
      ProfileData def;
      def.id = id;
      def.name = "Steam";
      def.status = "Steam";
      entry.profile = parse_profile(profile_object, def);
      entry.has_profile = true;
    }
    if (!entry.has_fallback) {
      entry.fallback = fallback_profile(ui, id);
      entry.has_fallback = true;
    }
    ui->profiles[id] = entry;
    // A reply can arrive after the user has already moved on.
    if (ui->view == UiView::profile && ui->profile_id == id) render(ui);
    return;
  }
  if (type == "toast") {
    ui_show_toast(ui, json_string(message, "message", ""));
    return;
  }
}

