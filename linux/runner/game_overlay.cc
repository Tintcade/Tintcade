#include <gdk/gdkx.h>
#include <glib-unix.h>
#include <gtk/gtk.h>
#ifdef HAVE_LAYER_SHELL
#include <gtk-layer-shell.h>
#endif
#include <json-glib/json-glib.h>
#include "overlay_ui.h"
#include "steam_events.h"
#include "steam_web_helper.h"
#include <X11/Xatom.h>
#include <X11/XKBlib.h>
#include <X11/extensions/XInput2.h>
#include <sqlite3.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cctype>
#include <csignal>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>

enum class FocusKind { none, game, overlay, steam };

// Steamworks never tells us which profile a game asked for. With Steam's own
// overlay disabled, Steam opens the profile in its main window instead, so the
// id is recovered from the webhelper history and shown in our overlay.
struct ProfileWatch {
  const char* history = nullptr;
  Window game = None;   // Window to return to once the profile is known.
  gint64 since = 0;     // Wall clock, for matching history visits.
  gint64 deadline = 0;  // Monotonic; 0 while idle.
  bool returning = false;
};

struct Overlay {
  GtkWindow* popup = nullptr;
  OverlayUi* ui = nullptr;
  GdkDisplay* x11 = nullptr;
  bool layer = false;
  Display* display = nullptr;
  Window root = None;
  Window overlay_xid = None;
  unsigned long appid = 0;
  int keycode = 0;
  unsigned int modifiers = 0;
  Atom steam_id = None;
  Atom net_pid = None;
  bool held = false;
  int xi_opcode = 0;
  // Modifiers followed through raw events, see on_shortcut_event().
  unsigned char modifier_keys[256] = {};
  unsigned int raw_modifiers = 0;

  // The top-level game window we are currently attached to, and the X11
  // window/key grabs we hold for it.
  Window game = None;
  Window overlay_focus = None;
  int last_x = 0, last_y = 0, last_width = 0, last_height = 0;
  Window window_grabbed = None;
  bool root_grabbed = false;
  gint64 root_retry_at = 0;
  gint64 window_retry_at = 0;
  gint64 focus_grace_until = 0;
  int focus_retries = 0;
  Time last_event_time = CurrentTime;

  ProfileWatch profile;

  // Steam's browser is off while playing. With events_ready it stays off until
  // the game exits or the user goes to Steam, otherwise only while the game
  // has focus.
  enum class SteamBrowser { on, paused, unloaded };
  SteamBrowser steam_browser = SteamBrowser::on;
  gint64 steam_needed_until = 0;
  bool steam_held = false;
  // The user wants it gone for good, not just while playing.
  bool steam_browser_unwanted = false;

  // Overlay requests straight from Steam, see steam_events.h.
  const char* steam_root = nullptr;
  GSubprocess* events = nullptr;
  GDataInputStream* events_output = nullptr;
  bool events_ready = false;

  GString* input = nullptr;
  gboolean quit = FALSE;
};

static void overlay_log(const char* format, ...) {
  va_list args;
  va_start(args, format);
  std::fprintf(stderr, "tintcade-overlay: ");
  std::vfprintf(stderr, format, args);
  std::fprintf(stderr, "\n");
  std::fflush(stderr);
  va_end(args);
}

static void send_raw(const char* json) {
  std::fputs(json, stdout);
  std::fputc('\n', stdout);
  std::fflush(stdout);
}

static void send_action(const char* action) {
  gchar* message = g_strdup_printf(
      "{\"type\":\"action\",\"action\":\"%s\"}", action);
  send_raw(message);
  g_free(message);
}

static void send_ui_action(const char* action, const char* id, const char* url) {
  JsonBuilder* builder = json_builder_new();
  json_builder_begin_object(builder);
  json_builder_set_member_name(builder, "type");
  json_builder_add_string_value(builder, "action");
  json_builder_set_member_name(builder, "action");
  json_builder_add_string_value(builder, action);
  if (id != nullptr) {
    json_builder_set_member_name(builder, "id");
    json_builder_add_string_value(builder, id);
  }
  if (url != nullptr) {
    json_builder_set_member_name(builder, "url");
    json_builder_add_string_value(builder, url);
  }
  json_builder_end_object(builder);
  JsonNode* root = json_builder_get_root(builder);
  JsonGenerator* generator = json_generator_new();
  json_generator_set_root(generator, root);
  gchar* payload = json_generator_to_data(generator, nullptr);
  if (payload != nullptr) send_raw(payload);
  g_free(payload);
  json_node_free(root);
  g_object_unref(generator);
  g_object_unref(builder);
}

static unsigned long cardinal(Display* d, Window w, Atom property) {
  Atom type;
  int format;
  unsigned long count, remaining;
  unsigned char* bytes = nullptr;
  unsigned long value = 0;
  if (XGetWindowProperty(d, w, property, 0, 1, False, XA_CARDINAL, &type,
                         &format, &count, &remaining, &bytes) == Success &&
      format == 32 && count == 1) {
    value = *reinterpret_cast<unsigned long*>(bytes);
  }
  if (bytes) XFree(bytes);
  return value;
}

static bool steam_window(Display* display, Window w) {
  XClassHint hint{};
  if (!XGetClassHint(display, w, &hint)) return false;
  const bool steam = hint.res_class && !g_ascii_strcasecmp(hint.res_class, "steam");
  XFree(hint.res_name);
  XFree(hint.res_class);
  return steam;
}

static bool steam_main_window(Display* display, Window w) {
  char* title = nullptr;
  if (!steam_window(display, w) || !XFetchName(display, w, &title)) return false;
  const bool main = g_strcmp0(title, "Steam") == 0;
  XFree(title);
  return main;
}

static bool environ_matches(pid_t pid, unsigned long appid) {
  std::ifstream env("/proc/" + std::to_string(pid) + "/environ",
                    std::ios::binary);
  if (!env) return false;
  const std::string wanted = std::to_string(appid);
  std::string entry;
  while (std::getline(env, entry, '\0')) {
    for (const char* key : {"SteamAppId=", "SteamGameId=", "STEAM_COMPAT_APP_ID="}) {
      const size_t length = std::strlen(key);
      if (entry.compare(0, length, key) == 0 && entry.substr(length) == wanted) {
        return true;
      }
    }
  }
  return false;
}

static pid_t parent_pid(pid_t pid) {
  std::ifstream stat("/proc/" + std::to_string(pid) + "/stat");
  if (!stat) return 0;
  std::string line;
  std::getline(stat, line);
  const size_t close = line.rfind(')');
  if (close == std::string::npos || close + 2 >= line.size()) return 0;
  int ppid = 0;
  // Fields after ") ": state, ppid, ...
  if (std::sscanf(line.c_str() + close + 2, "%*c %d", &ppid) != 1) return 0;
  return ppid > 1 ? ppid : 0;
}

static bool pid_matches_game(pid_t pid, unsigned long appid) {
  // A window's _NET_WM_PID is usually the game process itself, but Proton
  // helpers and launchers can own the window. Check a few ancestors too.
  for (int depth = 0; pid > 1 && depth < 6; ++depth) {
    if (environ_matches(pid, appid)) return true;
    const pid_t parent = parent_pid(pid);
    if (parent == pid) break;
    pid = parent;
  }
  return false;
}

static FocusKind classify_focus(Overlay* o, Window* game, Window* steam) {
  *game = None;
  *steam = None;
  Window w;
  int revert;
  XGetInputFocus(o->display, &w, &revert);
  while (w != None && w != PointerRoot && w != o->root) {
    if (o->overlay_xid != None && w == o->overlay_xid) {
      return FocusKind::overlay;
    }
    if (o->profile.history &&
        (o->game != None || o->profile.deadline != 0) &&
        steam_main_window(o->display, w)) {
      *steam = w;
      return FocusKind::steam;
    }
    if (o->steam_held && steam_window(o->display, w)) {
      *steam = w;
      return FocusKind::steam;
    }
    const auto id = cardinal(o->display, w, o->steam_id);
    if (id) {
      if (id == o->appid) {
        *game = w;
        return FocusKind::game;
      }
    } else {
      const auto pid = cardinal(o->display, w, o->net_pid);
      if (pid && pid_matches_game(static_cast<pid_t>(pid), o->appid)) {
        *game = w;
        return FocusKind::game;
      }
    }
    Window root, parent, *children = nullptr;
    unsigned int count;
    if (!XQueryTree(o->display, w, &root, &parent, &children, &count)) break;
    if (children) XFree(children);
    w = parent;
  }
  return FocusKind::none;
}

static bool profile_id_from_url(const char* url, char id[18]) {
  if (url == nullptr) return false;
  const char* marker = std::strstr(url, "steamcommunity.com/profiles/");
  if (marker == nullptr) return false;
  const char* digits = marker + std::strlen("steamcommunity.com/profiles/");
  for (int i = 0; i < 17; ++i) {
    if (!std::isdigit(static_cast<unsigned char>(digits[i]))) return false;
  }
  const char next = digits[17];
  if (next != '\0' && next != '/' && next != '?' && next != '#') return false;
  std::memcpy(id, digits, 17);
  id[17] = '\0';
  return true;
}

static bool profile_opened(const ProfileWatch& profile, char id[18]) {
  constexpr gint64 epoch = 11644473600000000LL;
  struct stat before{};
  if (stat(profile.history, &before) || !S_ISREG(before.st_mode)) return false;
  const gint64 written = before.st_mtim.tv_sec * G_USEC_PER_SEC +
                         before.st_mtim.tv_nsec / 1000;
  if (written < profile.since - 500000 || g_get_real_time() - written < 200000) {
    return false;
  }
  constexpr char query[] =
      "SELECT u.url FROM visits v JOIN urls u ON v.url = u.id "
      "WHERE v.visit_time BETWEEN ?1 AND ?2 AND v.from_visit = 0 "
      "AND (v.transition & 255) = 1 "
      "AND u.url LIKE '%steamcommunity.com/profiles/%' "
      "ORDER BY v.visit_time DESC LIMIT 8";
  sqlite3* db = nullptr;
  sqlite3_stmt* statement = nullptr;
  bool found = false;
  if (sqlite3_open_v2(profile.history, &db, SQLITE_OPEN_READONLY, "unix-none") == SQLITE_OK &&
      sqlite3_prepare_v2(db, query, -1, &statement, nullptr) == SQLITE_OK) {
    sqlite3_bind_int64(statement, 1, epoch + profile.since - 500000);
    sqlite3_bind_int64(statement, 2, epoch + profile.since + 4 * G_USEC_PER_SEC);
    while (sqlite3_step(statement) == SQLITE_ROW) {
      const unsigned char* url = sqlite3_column_text(statement, 0);
      if (url != nullptr &&
          profile_id_from_url(reinterpret_cast<const char*>(url), id)) {
        found = true;
        break;
      }
    }
  }
  sqlite3_finalize(statement);
  sqlite3_close(db);
  struct stat after{};
  return found && !stat(profile.history, &after) && before.st_ino == after.st_ino &&
         before.st_mtim.tv_sec == after.st_mtim.tv_sec &&
         before.st_mtim.tv_nsec == after.st_mtim.tv_nsec;
}

static bool overlay_visible(Overlay* o) {
  return o->popup != nullptr && gtk_widget_get_visible(GTK_WIDGET(o->popup));
}

static guint32 event_time(Overlay* o) {
  const guint32 time = o->last_event_time;
  o->last_event_time = CurrentTime;
  if (time != CurrentTime) return time;
  GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(o->popup));
  if (window != nullptr && !o->layer) return gdk_x11_get_server_time(window);
  return CurrentTime;
}

static void focus_window(Overlay* o, Window window) {
  if (window == None) return;
  GdkWindow* target = gdk_x11_window_foreign_new_for_display(
      o->x11, window);
  if (!target) return;
  const guint32 time = event_time(o);
  gdk_window_raise(target);
  gdk_window_focus(target, time);
  g_object_unref(target);
  o->focus_grace_until = g_get_monotonic_time() + 800 * G_USEC_PER_SEC / 1000;
}

static void position_popup(Overlay* o) {
  if (o->layer || o->game == None) return;
  GdkDisplay* display = o->x11;
  GdkWindow* game =
      gdk_x11_window_foreign_new_for_display(display, o->game);
  if (!game) return;
  int x = 0, y = 0, width = 0, height = 0;
  gdk_window_get_origin(game, &x, &y);
  gdk_window_get_geometry(game, nullptr, nullptr, &width, &height);
  if (width < 2 || height < 2) {
    g_object_unref(game);
    return;
  }
  const bool moved = x != o->last_x || y != o->last_y;
  const bool resized = width != o->last_width || height != o->last_height;
  if (moved) gtk_window_move(o->popup, x, y);
  if (resized) {
    overlay_ui_set_size(o->ui, width, height);
    gtk_window_resize(o->popup, width, height);
  }
  if (moved || resized) {
    o->last_x = x;
    o->last_y = y;
    o->last_width = width;
    o->last_height = height;
  }
  GdkWindow* popup = gtk_widget_get_window(GTK_WIDGET(o->popup));
  if (popup != nullptr && o->overlay_focus != o->game) {
    gdk_window_set_transient_for(popup, game);
    o->overlay_focus = o->game;
  }
  g_object_unref(game);
}

static bool modifiers_match(unsigned int state, unsigned int wanted) {
  const unsigned int locks = LockMask | Mod2Mask | Mod3Mask | Mod5Mask;
  // Bits above the eight modifiers hold mouse buttons and the active keyboard
  // layout; neither may stop the shortcut from matching.
  const unsigned int relevant = 0xffu & ~(locks & ~wanted);
  return (state & relevant) == wanted;
}

static bool grab_root(Overlay* o) {
  GdkDisplay* gdk = o->x11;
  gdk_x11_display_error_trap_push(gdk);
  for (unsigned int locks : {0u, static_cast<unsigned int>(LockMask),
                             static_cast<unsigned int>(Mod2Mask),
                             static_cast<unsigned int>(LockMask | Mod2Mask)}) {
    XGrabKey(o->display, o->keycode, o->modifiers | locks, o->root, True,
             GrabModeAsync, GrabModeAsync);
  }
  XSync(o->display, False);
  const int error = gdk_x11_display_error_trap_pop(gdk);
  if (error != 0) {
    XUngrabKey(o->display, o->keycode, AnyModifier, o->root);
    XSync(o->display, False);
    return false;
  }
  return true;
}

static bool grab_window(Overlay* o, Window window) {
  GdkDisplay* gdk = o->x11;
  gdk_x11_display_error_trap_push(gdk);
  for (unsigned int locks : {0u, static_cast<unsigned int>(LockMask),
                             static_cast<unsigned int>(Mod2Mask),
                             static_cast<unsigned int>(LockMask | Mod2Mask)}) {
    XGrabKey(o->display, o->keycode, o->modifiers | locks, window, True,
             GrabModeAsync, GrabModeAsync);
  }
  XSync(o->display, False);
  const int error = gdk_x11_display_error_trap_pop(gdk);
  if (error != 0) {
    XUngrabKey(o->display, o->keycode, AnyModifier, window);
    XSync(o->display, False);
    return false;
  }
  return true;
}

static void release_grabs(Overlay* o) {
  if (o->root_grabbed) {
    XUngrabKey(o->display, o->keycode, AnyModifier, o->root);
    o->root_grabbed = false;
  }
  if (o->window_grabbed != None) {
    XUngrabKey(o->display, o->keycode, AnyModifier, o->window_grabbed);
    o->window_grabbed = None;
  }
  XSync(o->display, False);
}

static void update_grabs(Overlay* o, bool wanted, gint64 now) {
  if (!wanted) {
    release_grabs(o);
    o->root_retry_at = 0;
    o->window_retry_at = 0;
    return;
  }
  // A root grab catches the shortcut no matter which window of the game has
  // focus, including transient/override-redirect game windows.
  if (!o->root_grabbed && now >= o->root_retry_at) {
    if (grab_root(o)) {
      o->root_grabbed = true;
      overlay_log("shortcut grabbed on root window");
    } else {
      o->root_retry_at = now + 2 * G_USEC_PER_SEC;
      if (o->window_grabbed == None) {
        overlay_log("root shortcut grab unavailable (another overlay may own it); trying window grab");
      }
    }
  }
  if (!o->root_grabbed && o->game != None &&
      o->window_grabbed != o->game && now >= o->window_retry_at) {
    if (grab_window(o, o->game)) {
      o->window_grabbed = o->game;
      overlay_log("shortcut grabbed on game window");
    } else {
      o->window_retry_at = now + 2 * G_USEC_PER_SEC;
    }
  }
}

static void send_visibility(Overlay* o, bool visible) {
  (void)o;
  send_action(visible ? "opened" : "closed");
}

static void focus_popup(Overlay* o) {
  if (o->layer) return;
  GdkWindow* popup = gtk_widget_get_window(GTK_WIDGET(o->popup));
  if (popup == nullptr) return;
  const guint32 time = event_time(o);
  gdk_window_raise(popup);
  gdk_x11_window_set_user_time(popup, time);
  gtk_window_present_with_time(o->popup, time);
  gdk_window_focus(popup, time);
}

static void show_overlay(Overlay* o) {
  if (o->game == None || overlay_visible(o)) return;
  position_popup(o);
  gtk_widget_show(GTK_WIDGET(o->popup));
  focus_popup(o);
  o->focus_retries = 10;
  o->focus_grace_until = g_get_monotonic_time() + 900 * G_USEC_PER_SEC / 1000;
  send_visibility(o, true);
}

static void hide_overlay(Overlay* o, bool refocus) {
  if (!overlay_visible(o)) return;
  gtk_widget_hide(GTK_WIDGET(o->popup));
  if (o->layer) {
    o->held = false;
    o->raw_modifiers = 0;
  } else if (refocus) {
    focus_window(o, o->game);
  }
  o->focus_grace_until = g_get_monotonic_time() + 900 * G_USEC_PER_SEC / 1000;
  send_visibility(o, false);
}

static void toggle_overlay(Overlay* o) {
  if (overlay_visible(o)) {
    hide_overlay(o, true);
  } else {
    show_overlay(o);
  }
}

static void load_modifier_keys(Overlay* o) {
  std::memset(o->modifier_keys, 0, sizeof(o->modifier_keys));
  XModifierKeymap* map = XGetModifierMapping(o->display);
  if (map == nullptr) return;
  for (int modifier = 0; modifier < 8; ++modifier) {
    for (int i = 0; i < map->max_keypermod; ++i) {
      const KeyCode key = map->modifiermap[modifier * map->max_keypermod + i];
      if (key != 0) o->modifier_keys[key] |= 1u << modifier;
    }
  }
  XFreeModifiermap(map);
}

static void detach_game(Overlay* o) {
  o->raw_modifiers = 0;
  if (overlay_visible(o)) hide_overlay(o, false);
  o->game = None;
  o->overlay_focus = None;
  if (o->window_grabbed != None) {
    XUngrabKey(o->display, o->keycode, AnyModifier, o->window_grabbed);
    o->window_grabbed = None;
  }
}

static void watch_profile(Overlay* o) {
  if (o->profile.history == nullptr || o->game == None) return;
  o->profile.game = o->game;
  o->profile.since = g_get_real_time();
  // Chromium can take around ten seconds to write its history.
  o->profile.deadline = g_get_monotonic_time() + 15 * G_USEC_PER_SEC;
  o->profile.returning = false;
}

static void return_to_game(Overlay* o) {
  // niri ignores activation requests from X11 clients.
  if (g_getenv("NIRI_SOCKET") != nullptr &&
      g_spawn_command_line_async("niri msg action focus-window-previous",
                                 nullptr)) {
    return;
  }
  focus_window(o, o->profile.game);
}

// Returns true when the overlay should be shown for a profile.
static bool check_profile(Overlay* o, FocusKind kind, Window focused, gint64 now) {
  ProfileWatch& profile = o->profile;
  if (profile.deadline == 0) return false;
  if (now >= profile.deadline) {
    profile.deadline = 0;
    return false;
  }
  const bool in_game =
      kind == FocusKind::overlay ||
      (kind == FocusKind::game && focused == profile.game);
  if (profile.returning) {
    if (!in_game) return false;
    profile.deadline = 0;
    return true;
  }
  if (!in_game && kind != FocusKind::steam) return false;
  char id[18];
  if (!profile_opened(profile, id)) return false;
  overlay_log("the game opened a Steam profile");
  overlay_ui_open_profile(o->ui, id);
  if (in_game) {
    profile.deadline = 0;
    return true;
  }
  profile.returning = true;
  profile.deadline = now + 4 * G_USEC_PER_SEC;
  return_to_game(o);
  return false;
}

static void update_steam_browser(Overlay* o, gint64 now) {
  if (o->steam_browser_unwanted) return;
  using SteamBrowser = Overlay::SteamBrowser;
  const bool needed = o->profile.deadline != 0 || now < o->steam_needed_until;
  if (o->game != None && o->events_ready && !needed) o->steam_held = true;
  if (needed || (o->game == None && !o->steam_held)) {
    if (o->steam_browser == SteamBrowser::on) return;
    o->steam_browser = SteamBrowser::on;
    steam_web_helper_resume();
    overlay_log("Steam's browser is back on");
  } else if (o->steam_held && o->steam_browser != SteamBrowser::unloaded) {
    o->steam_browser = SteamBrowser::unloaded;
    steam_web_helper_unload();
    overlay_log("Steam's browser is off");
  } else if (o->steam_browser == SteamBrowser::on) {
    o->steam_browser = SteamBrowser::paused;
    steam_web_helper_pause();
    overlay_log("Steam's browser is paused");
  }
}

static void remove_steam_browser() {
  // Waits for Steam, so it cannot run in here.
  GError* error = nullptr;
  GSubprocess* process =
      g_subprocess_new(G_SUBPROCESS_FLAGS_NONE, &error, "/proc/self/exe",
                       "--steam-browser", "off", nullptr);
  if (process == nullptr) {
    overlay_log("could not turn off Steam's browser: %s", error->message);
    g_clear_error(&error);
    return;
  }
  g_object_unref(process);
}

static void need_steam_browser(Overlay* o, int seconds) {
  const gint64 now = g_get_monotonic_time();
  o->steam_held = false;
  o->steam_needed_until = now + seconds * G_USEC_PER_SEC;
  update_steam_browser(o, now);
}

static void follow_steam_requests(Overlay* o);

static void refresh(Overlay* o) {
  GdkDisplay* gdk = o->x11;
  gdk_x11_display_error_trap_push(gdk);
  const gint64 now = g_get_monotonic_time();

  Window focused_game = None;
  Window focused_steam = None;
  FocusKind kind = classify_focus(o, &focused_game, &focused_steam);
  if (overlay_visible(o) && (o->layer ||
      (kind == FocusKind::none && gtk_window_is_active(o->popup)))) {
    kind = FocusKind::overlay;
  }

  // CS2 runs natively, so there is no Proton trace to announce the request;
  // Steam taking focus from the game is the only sign.
  if (kind == FocusKind::steam && o->appid == 730 && o->game != None &&
      o->profile.deadline == 0 && !o->events_ready) {
    watch_profile(o);
  }

  switch (kind) {
    case FocusKind::game:
      o->focus_grace_until = 0;
      if (o->game != focused_game) {
        detach_game(o);
        o->game = focused_game;
        o->window_retry_at = 0;
        load_modifier_keys(o);
        overlay_log("attached to game window 0x%lx", o->game);
        // Steam is certainly running by now.
        follow_steam_requests(o);
        if (o->steam_browser_unwanted) remove_steam_browser();
      }
      break;
    case FocusKind::overlay:
      break;
    case FocusKind::steam:
      o->steam_held = false;
      detach_game(o);
      break;
    case FocusKind::none:
      if (now >= o->focus_grace_until) detach_game(o);
      break;
  }

  if (check_profile(o, kind, focused_game, now)) show_overlay(o);
  if (overlay_visible(o)) {
    position_popup(o);
    if (kind == FocusKind::overlay) {
      o->focus_retries = 0;
    } else if (kind == FocusKind::game && o->focus_retries > 0) {
      // Activating the game just before can overtake our own request.
      --o->focus_retries;
      focus_popup(o);
    }
  }
  const bool want_grab = o->game != None && (kind == FocusKind::game ||
                                             kind == FocusKind::overlay ||
                                             now < o->focus_grace_until);
  update_grabs(o, want_grab, now);
  update_steam_browser(o, now);
  gdk_x11_display_error_trap_pop_ignored(gdk);
}

static gboolean refresh_tick(gpointer data) {
  refresh(static_cast<Overlay*>(data));
  return G_SOURCE_CONTINUE;
}

static gboolean on_shortcut_event(Overlay* o, XEvent* e, bool* handled) {
  *handled = false;
  if (o->layer && overlay_visible(o)) return false;
  if (e->type == GenericEvent && o->xi_opcode != 0 &&
      e->xgeneric.extension == o->xi_opcode) {
    // Games that grab the keyboard starve our passive grab, but raw events
    // still arrive. GDK has already claimed the cookie data for its filters.
    const auto* raw = static_cast<const XIRawEvent*>(e->xcookie.data);
    if (raw == nullptr || raw->detail < 0 || raw->detail > 255) return false;
    const unsigned int modifier = o->modifier_keys[raw->detail];
    if (e->xcookie.evtype == XI_RawKeyPress) {
      o->raw_modifiers |= modifier;
    } else if (e->xcookie.evtype == XI_RawKeyRelease) {
      o->raw_modifiers &= ~modifier;
    }
    if (raw->detail != o->keycode) return false;
    if (e->xcookie.evtype == XI_RawKeyRelease) {
      o->held = false;
    } else if (e->xcookie.evtype == XI_RawKeyPress && !o->held) {
      Window root, child;
      int rx, ry, wx, wy;
      unsigned int state = 0;
      XQueryPointer(o->display, o->root, &root, &child, &rx, &ry, &wx, &wy,
                    &state);
      // The queried state is the current one. On a busy system the modifier may
      // already be up again, so the state followed so far counts as well.
      if (!modifiers_match(state, o->modifiers) &&
          !modifiers_match(o->raw_modifiers, o->modifiers)) {
        return false;
      }
      refresh(o);
      if (o->game == None) return false;
      o->held = true;
      o->last_event_time = raw->time;
      toggle_overlay(o);
    }
    return false;
  }
  if (e->type != KeyPress && e->type != KeyRelease) return false;
  const bool press = e->type == KeyPress;
  if (e->xkey.keycode == o->keycode &&
      modifiers_match(e->xkey.state, o->modifiers)) {
    *handled = true;
    if (press && !o->held) {
      o->last_event_time = e->xkey.time;
      toggle_overlay(o);
    }
    o->held = press;
    return true;
  }
  return false;
}

static GdkFilterReturn event_filter(GdkXEvent* raw, GdkEvent*, gpointer data) {
  auto* o = static_cast<Overlay*>(data);
  auto* event = static_cast<XEvent*>(raw);
  bool handled = false;
  on_shortcut_event(o, event, &handled);
  return handled ? GDK_FILTER_REMOVE : GDK_FILTER_CONTINUE;
}

static gboolean on_popup_key(GtkWidget*, GdkEventKey* event, gpointer data) {
  auto* o = static_cast<Overlay*>(data);
  if (event->hardware_keycode == o->keycode &&
      modifiers_match(event->state, o->modifiers)) {
    if (o->layer) hide_overlay(o, true);
    return TRUE;  // The shortcut itself must not move keyboard focus.
  }
  if (event->keyval != GDK_KEY_Escape) return FALSE;
  o->last_event_time = event->time;
  hide_overlay(o, true);
  return TRUE;
}

static gboolean on_popup_delete(GtkWidget*, GdkEvent*, gpointer data) {
  hide_overlay(static_cast<Overlay*>(data), true);
  return TRUE;
}

static void process_message(Overlay* o, const char* line) {
  const size_t length = std::strlen(line);
  if (length == 0) return;
  JsonParser* parser = json_parser_new();
  GError* error = nullptr;
  if (!json_parser_load_from_data(parser, line, -1, &error)) {
    overlay_log("invalid message from host: %s",
                error != nullptr ? error->message : "parse error");
    if (error != nullptr) g_clear_error(&error);
    g_object_unref(parser);
    return;
  }
  JsonNode* root = json_parser_get_root(parser);
  if (root == nullptr || !JSON_NODE_HOLDS_OBJECT(root)) {
    g_object_unref(parser);
    return;
  }
  JsonObject* object = json_node_get_object(root);
  const gchar* type = json_object_has_member(object, "type") &&
                              json_object_get_string_member(object, "type")
                          ? json_object_get_string_member(object, "type")
                          : "";
  if (g_strcmp0(type, "quit") == 0) {
    o->quit = TRUE;
    gtk_main_quit();
    g_object_unref(parser);
    return;
  }
  if (g_strcmp0(type, "log") == 0) {
    const gchar* message = json_object_has_member(object, "message")
                               ? json_object_get_string_member(object, "message")
                               : "";
    overlay_log("host: %s", message ? message : "");
    g_object_unref(parser);
    return;
  }
  if (g_strcmp0(type, "command") == 0) {
    const gchar* command = json_object_has_member(object, "command") &&
                                   json_object_get_string_member(object, "command")
                               ? json_object_get_string_member(object, "command")
                               : "";
    if (g_strcmp0(command, "open") == 0) {
      const gchar* request = json_object_has_member(object, "request")
                                 ? json_object_get_string_member(object, "request")
                                 : nullptr;
      // Steam tells us the same thing, including which profile it is about.
      if (request != nullptr && o->events_ready) {
        g_object_unref(parser);
        return;
      }
      if (o->ui != nullptr) overlay_ui_receive(o->ui, object);
      refresh(o);
      if (g_strcmp0(request, "user") == 0 ||
          g_strcmp0(request, "webPage") == 0) {
        watch_profile(o);
      }
      if (request != nullptr) {
        need_steam_browser(o, 15);
      }
      show_overlay(o);
      g_object_unref(parser);
      return;
    }
    if (g_strcmp0(command, "close") == 0) {
      hide_overlay(o, true);
      g_object_unref(parser);
      return;
    }
  }
  // init / profile / toast / commands are handled by the native GTK UI.
  if (o->ui != nullptr) overlay_ui_receive(o->ui, object);
  g_object_unref(parser);
}

static void open_view(Overlay* o, const char* view) {
  JsonObject* command = json_object_new();
  json_object_set_string_member(command, "type", "command");
  json_object_set_string_member(command, "command", "open");
  json_object_set_string_member(command, "view", view);
  overlay_ui_receive(o->ui, command);
  json_object_unref(command);
}

static void on_steam_request(Overlay* o, guint64 steam_id, guint64 appid,
                             const char* dialog) {
  refresh(o);
  // Not from this game, or the user already left it: Steam handles it.
  if (o->game == None || o->ui == nullptr) return;

  // The high half of a personal account's ID is always the same.
  constexpr guint64 kPerson = 0x01100001;
  char id[18] = "";
  if ((steam_id >> 32) == kPerson) {
    g_snprintf(id, sizeof(id), "%" G_GUINT64_FORMAT, steam_id);
  } else {
    profile_id_from_url(dialog, id);
  }
  const char* view = nullptr;
  if (g_ascii_strcasecmp(dialog, "friends") == 0 ||
      g_ascii_strcasecmp(dialog, "players") == 0) {
    view = "friends";
  } else if (g_ascii_strcasecmp(dialog, "achievements") == 0 ||
             g_ascii_strcasecmp(dialog, "stats") == 0) {
    view = "achievements";
  }

  if (id[0] == '\0' && view == nullptr) {
    std::string page;
    if (g_ascii_strcasecmp(dialog, "store") == 0) {
      page = "https://store.steampowered.com/";
      if (appid != 0) page += "app/" + std::to_string(appid);
    } else if (g_str_has_prefix(dialog, "https://") ||
               g_str_has_prefix(dialog, "http://")) {
      page = dialog;
    }
    GError* error = nullptr;
    if (!page.empty() &&
        g_app_info_launch_default_for_uri(page.c_str(), nullptr, &error)) {
      overlay_log("opened a page from the game in the default browser");
      return;
    }
    g_clear_error(&error);
    // Invites only exist in Steam, which has to start its browser again.
    overlay_log("the game asked for something only Steam can show");
    need_steam_browser(o, 60);
    return;
  }
  overlay_log("the game asked for %s", id[0] != '\0' ? "a profile" : view);
  if (id[0] != '\0') {
    overlay_ui_open_profile(o->ui, id);
  } else {
    open_view(o, view);
  }
  show_overlay(o);
}

static void on_events_line(GObject* source, GAsyncResult* result, gpointer data) {
  GError* error = nullptr;
  gchar* line = g_data_input_stream_read_line_finish(
      G_DATA_INPUT_STREAM(source), result, nullptr, &error);
  if (line == nullptr) {
    // Steam closed or cannot be followed; the older ways still work.
    g_clear_error(&error);
    auto* o = static_cast<Overlay*>(data);
    if (o->events_ready) overlay_log("Steam's requests ended");
    o->events_ready = false;
    g_clear_object(&o->events_output);
    g_clear_object(&o->events);
    return;
  }
  auto* o = static_cast<Overlay*>(data);
  if (g_strcmp0(line, "ready") == 0) {
    o->events_ready = true;
    overlay_log("listening for requests from Steam");
  } else if (g_str_has_prefix(line, "request ")) {
    char* rest = nullptr;
    const guint64 id = g_ascii_strtoull(line + std::strlen("request "), &rest, 10);
    const guint64 appid = g_ascii_strtoull(rest, &rest, 10);
    if (*rest == ' ') on_steam_request(o, id, appid, rest + 1);
  } else if (g_strcmp0(line, "closing") == 0) {
    // Steam waits for its browser before it exits.
    need_steam_browser(o, 20);
  }
  g_free(line);
  g_data_input_stream_read_line_async(o->events_output, G_PRIORITY_DEFAULT,
                                      nullptr, on_events_line, o);
}

static void follow_steam_requests(Overlay* o) {
  if (o->steam_root == nullptr || o->events != nullptr) return;
  GError* error = nullptr;
  o->events = g_subprocess_new(
      static_cast<GSubprocessFlags>(G_SUBPROCESS_FLAGS_STDOUT_PIPE |
                                    G_SUBPROCESS_FLAGS_STDERR_SILENCE),
      &error, "/proc/self/exe", "--steam-events", o->steam_root,
      nullptr);
  if (o->events == nullptr) {
    overlay_log("could not follow Steam: %s", error->message);
    g_clear_error(&error);
    return;
  }
  o->events_output =
      g_data_input_stream_new(g_subprocess_get_stdout_pipe(o->events));
  g_data_input_stream_read_line_async(o->events_output, G_PRIORITY_DEFAULT,
                                      nullptr, on_events_line, o);
}

static gboolean on_stdin(GIOChannel*, GIOCondition, gpointer data) {
  auto* o = static_cast<Overlay*>(data);
  char buffer[16384];
  const ssize_t count = read(STDIN_FILENO, buffer, sizeof(buffer));
  if (count < 0) return G_SOURCE_CONTINUE;
  if (count == 0) {
    gtk_main_quit();
    return G_SOURCE_REMOVE;
  }
  g_string_append_len(o->input, buffer, count);
  if (o->input->len > 8u * 1024u * 1024u) {
    overlay_log("discarding oversized host message");
    g_string_truncate(o->input, 0);
  }
  char* start = o->input->str;
  char* newline = nullptr;
  while ((newline = std::strchr(start, '\n')) != nullptr) {
    const size_t line_length = static_cast<size_t>(newline - start);
    gchar* line = g_strndup(start, line_length);
    g_strchomp(line);
    process_message(o, line);
    g_free(line);
    start = newline + 1;
    if (o->quit) return G_SOURCE_REMOVE;
  }
  const size_t consumed = static_cast<size_t>(start - o->input->str);
  if (consumed > 0) g_string_erase(o->input, 0, static_cast<gssize>(consumed));
  return G_SOURCE_CONTINUE;
}

static void ui_request_profile_cb(const char* id, gpointer) {
  send_ui_action("request_profile", id != nullptr ? id : "", nullptr);
}

static void ui_open_url_cb(const char* url, gpointer) {
  send_ui_action("open_url", nullptr, url != nullptr ? url : "");
}

static void ui_close_cb(gpointer data) {
  auto* o = static_cast<Overlay*>(data);
  if (o != nullptr) hide_overlay(o, true);
}

static void ui_log_cb(const char* message, gpointer) {
  overlay_log("ui: %s", message != nullptr ? message : "");
}

static bool setup_ui(Overlay* o) {
  GtkWidget* popup_widget = GTK_WIDGET(o->popup);
  GdkScreen* screen = gtk_widget_get_screen(popup_widget);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual != nullptr) gtk_widget_set_visual(popup_widget, visual);
  gtk_widget_set_app_paintable(popup_widget, TRUE);
  OverlayUiCallbacks callbacks;
  callbacks.request_profile = ui_request_profile_cb;
  callbacks.open_url = ui_open_url_cb;
  callbacks.close = ui_close_cb;
  callbacks.log = ui_log_cb;
  o->ui = overlay_ui_new(&callbacks, o);
  if (o->ui == nullptr) return false;
  GtkWidget* widget = overlay_ui_widget(o->ui);
  if (widget == nullptr) return false;
  gtk_widget_show_all(widget);
  gtk_container_add(GTK_CONTAINER(o->popup), widget);
  g_signal_connect(o->popup, "key-press-event", G_CALLBACK(on_popup_key), o);
  g_signal_connect(o->popup, "delete-event", G_CALLBACK(on_popup_delete), o);
  return true;
}

static bool setup_xinput(Overlay* o) {
  int event = 0, error = 0;
  // GDK already negotiates the XInput2 version during gtk_init(); calling
  // XIQueryVersion again from here can raise BadValue on XWayland.
  if (!XQueryExtension(o->display, "XInputExtension", &o->xi_opcode, &event,
                       &error)) {
    o->xi_opcode = 0;
    return false;
  }
  return true;
}

static void enable_raw_events(Overlay* o) {
  if (o->xi_opcode == 0) return;
  unsigned char mask[4] = {0};
  XISetMask(mask, XI_RawKeyPress);
  XISetMask(mask, XI_RawKeyRelease);
  XIEventMask event_mask;
  event_mask.deviceid = XIAllMasterDevices;
  event_mask.mask_len = sizeof(mask);
  event_mask.mask = mask;
  GdkDisplay* gdk = o->x11;
  gdk_x11_display_error_trap_push(gdk);
  XISelectEvents(o->display, o->root, &event_mask, 1);
  XSync(o->display, False);
  if (gdk_x11_display_error_trap_pop(gdk) == 0) {
    overlay_log("watching shortcut through XInput2 raw events");
  } else {
    overlay_log("XInput2 raw events are unavailable");
  }
}

static gboolean on_terminate(gpointer) {
  gtk_main_quit();
  return G_SOURCE_CONTINUE;
}

int main(int argc, char** argv) {
  // Used by Tintcade when a helper died without cleaning up.
  if (argc == 2 && std::strcmp(argv[1], "--resume-steam") == 0) {
    steam_web_helper_resume();
    return 0;
  }
  if (argc == 3 && std::strcmp(argv[1], "--steam-browser") == 0) {
    if (std::strcmp(argv[2], "on") == 0) {
      steam_web_helper_turn_on();
      return 0;
    }
    return steam_web_helper_turn_off() ? 0 : 1;
  }
  if (argc == 3 && std::strcmp(argv[1], "--steam-events") == 0) {
    return steam_events_run(argv[2]);
  }
#ifdef HAVE_LAYER_SHELL
  g_setenv("GDK_BACKEND", g_getenv("WAYLAND_DISPLAY") ? "wayland,x11" : "x11", TRUE);
#else
  g_setenv("GDK_BACKEND", "x11", TRUE);
#endif
  if (argc < 3 || argc > 5 || !gtk_init_check(&argc, &argv)) {
    return 1;
  }
  Overlay o;
  o.x11 = gdk_display_get_default();
#ifdef HAVE_LAYER_SHELL
  if (!GDK_IS_X11_DISPLAY(o.x11)) {
    o.layer = gtk_layer_is_supported();
    o.x11 = gdk_display_open(g_getenv("DISPLAY"));
    if (!o.layer && o.x11 != nullptr) {
      gdk_display_manager_set_default_display(gdk_display_manager_get(), o.x11);
    }
  }
#endif
  if (!GDK_IS_X11_DISPLAY(o.x11)) {
    overlay_log("X11 or XWayland is required for game shortcuts");
    return 1;
  }
  o.display = GDK_DISPLAY_XDISPLAY(o.x11);
  o.root = DefaultRootWindow(o.display);
  o.appid = g_ascii_strtoull(argv[1], nullptr, 10);
  guint key = 0;
  GdkModifierType gdk_modifiers = static_cast<GdkModifierType>(0);
  gtk_accelerator_parse(argv[2], &key, &gdk_modifiers);
  o.keycode = key != 0 ? XKeysymToKeycode(o.display, key) : 0;
  if (o.appid == 0 || o.keycode == 0) {
    overlay_log("usage: tintcade-game-overlay <appid> <shortcut> [history] [steam]");
    return 1;
  }
  if (gdk_modifiers & GDK_SHIFT_MASK) o.modifiers |= ShiftMask;
  if (gdk_modifiers & GDK_CONTROL_MASK) o.modifiers |= ControlMask;
  if (gdk_modifiers & GDK_MOD1_MASK) o.modifiers |= Mod1Mask;
  if (gdk_modifiers & GDK_MOD4_MASK) o.modifiers |= Mod4Mask;
  if (gdk_modifiers & GDK_SUPER_MASK) o.modifiers |= Mod4Mask;
  if (gdk_modifiers & GDK_MOD5_MASK) o.modifiers |= Mod5Mask;
  o.steam_id = XInternAtom(o.display, "STEAM_GAME", False);
  o.net_pid = XInternAtom(o.display, "_NET_WM_PID", False);
  if (argc >= 4 && *argv[3] != '\0') o.profile.history = argv[3];
  if (argc == 5) o.steam_root = argv[4];
  o.steam_browser_unwanted =
      g_strcmp0(g_getenv("TINTCADE_STEAM_BROWSER"), "off") == 0;
  o.input = g_string_new(nullptr);

  o.popup = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  GtkWidget* popup_widget = GTK_WIDGET(o.popup);
#ifdef HAVE_LAYER_SHELL
  if (o.layer) {
    gtk_layer_init_for_window(o.popup);
    gtk_layer_set_namespace(o.popup, "tintcade-game-overlay");
    gtk_layer_set_layer(o.popup, GTK_LAYER_SHELL_LAYER_OVERLAY);
    gtk_layer_set_exclusive_zone(o.popup, -1);
    for (int i = 0; i < GTK_LAYER_SHELL_EDGE_ENTRY_NUMBER; ++i) {
      gtk_layer_set_anchor(o.popup, static_cast<GtkLayerShellEdge>(i), TRUE);
    }
    gtk_layer_set_keyboard_mode(o.popup, GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE);
    overlay_log("using Wayland overlay layer");
  }
#endif
  gtk_window_set_title(o.popup, "Tintcade game overlay");
  gtk_window_set_decorated(o.popup, FALSE);
  gtk_window_set_resizable(o.popup, TRUE);
  gtk_window_set_skip_taskbar_hint(o.popup, TRUE);
  gtk_window_set_skip_pager_hint(o.popup, TRUE);
  gtk_window_set_keep_above(o.popup, TRUE);
  gtk_window_set_accept_focus(o.popup, TRUE);
  gtk_window_set_focus_on_map(o.popup, TRUE);
  gtk_window_set_type_hint(o.popup, GDK_WINDOW_TYPE_HINT_NORMAL);
  if (!setup_ui(&o)) {
    return 1;
  }
  if (!o.layer) {
    gtk_widget_realize(popup_widget);
    o.overlay_xid = GDK_WINDOW_XID(gtk_widget_get_window(popup_widget));
  }

  Bool supported = False;
  XkbSetDetectableAutoRepeat(o.display, True, &supported);
  if (setup_xinput(&o)) enable_raw_events(&o);
  gdk_window_add_filter(nullptr, event_filter, &o);

  GIOChannel* input = g_io_channel_unix_new(STDIN_FILENO);
  g_io_channel_set_encoding(input, nullptr, nullptr);
  g_io_channel_set_buffered(input, FALSE);
  g_io_add_watch(input, static_cast<GIOCondition>(G_IO_IN | G_IO_HUP | G_IO_ERR),
                 on_stdin, &o);
  g_timeout_add(100, refresh_tick, &o);
  overlay_log("started for appid %lu (shortcut %s)", o.appid, argv[2]);
  for (const int signal : {SIGTERM, SIGINT, SIGHUP}) {
    g_unix_signal_add(signal, on_terminate, nullptr);
  }
  gtk_main();
  if (o.events != nullptr) g_subprocess_force_exit(o.events);
  if (o.steam_browser != Overlay::SteamBrowser::on) steam_web_helper_resume();
  release_grabs(&o);
  g_io_channel_unref(input);
  overlay_ui_free(o.ui);
  g_string_free(o.input, TRUE);
  return 0;
}
