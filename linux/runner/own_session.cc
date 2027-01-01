#include "own_session.h"

#include "deck.h"
#include "gamescope.h"
#include "pad_reader.h"

#include <X11/XF86keysym.h>
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <gdk/gdkx.h>
#include <linux/input.h>

#include <algorithm>
#include <cerrno>
#include <fstream>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace {

constexpr unsigned long kSteam = 769;
constexpr unsigned long kSteamWindow = 0x80000002UL;
constexpr int kSmallest = 16;
constexpr gint64 kLongPress = 1000 * 1000;
constexpr gint64 kJustAwake = 2 * G_USEC_PER_SEC;
constexpr gint64 kLongHold = G_USEC_PER_SEC;

Display* display_ = nullptr;
GdkDisplay* gdk_ = nullptr;
Window root_ = None;
Window own_ = None;
Atom focusable_ = None;
gint64 pressed_ = 0;
gint64 woke_ = 0;
bool front_ = true;
std::vector<unsigned long> games_, order_;
std::set<Window> small_;
std::function<void(bool)> on_front_;
std::function<void(bool)> on_button_;
int deck_ = -1;
guint deck_source_ = 0;
gint64 held_since_ = 0;
bool chord_ = false;
bool more_ = false;

void set_cardinals(Window window, const char* name,
                   const std::vector<unsigned long>& values) {
  XChangeProperty(display_, window, XInternAtom(display_, name, False),
                  XA_CARDINAL, 32, PropModeReplace,
                  reinterpret_cast<const unsigned char*>(values.data()),
                  static_cast<int>(values.size()));
}

std::vector<unsigned long> cardinals(Window window, const char* name) {
  Atom type = None;
  int format = 0;
  unsigned long count = 0, left = 0;
  unsigned char* data = nullptr;
  std::vector<unsigned long> values;
  if (XGetWindowProperty(display_, window, XInternAtom(display_, name, False),
                         0, 4096, False, AnyPropertyType, &type, &format, &count,
                         &left, &data) == Success &&
      data != nullptr && format == 32) {
    const auto* all = reinterpret_cast<const unsigned long*>(data);
    for (unsigned long i = 0; i < count; ++i) {
      values.push_back(all[i] & 0xFFFFFFFFUL);
    }
  }
  if (data != nullptr) XFree(data);
  return values;
}

unsigned long cardinal(Window window, const char* name) {
  const std::vector<unsigned long> values = cardinals(window, name);
  return values.empty() ? 0 : values.front();
}

bool is_own(Window window) {
  constexpr Window kOfOneProgram = ~static_cast<Window>(0x1FFFFF);
  return (window & kOfOneProgram) == (own_ & kOfOneProgram);
}

bool is_steams(Window window) {
  XClassHint hint{};
  if (!XGetClassHint(display_, window, &hint)) return false;
  const bool steams =
      hint.res_name != nullptr &&
      (g_ascii_strcasecmp(hint.res_name, "steam") == 0 ||
       g_ascii_strcasecmp(hint.res_name, "steamwebhelper") == 0);
  if (hint.res_name != nullptr) XFree(hint.res_name);
  if (hint.res_class != nullptr) XFree(hint.res_class);
  return steams;
}

unsigned long app_of(Window window) {
  const unsigned long pid = cardinal(window, "_NET_WM_PID");
  if (pid == 0) return Gamescope::kUnknownApp;
  std::ifstream file("/proc/" + std::to_string(pid) + "/environ",
                     std::ios::binary);
  std::string entry;
  while (std::getline(file, entry, '\0')) {
    for (const std::string key : {"SteamAppId=", "SteamGameId="}) {
      if (entry.compare(0, key.size(), key) != 0) continue;
      guint64 id = g_ascii_strtoull(entry.c_str() + key.size(), nullptr, 10);
      if (id > 0xFFFFFFFFULL) id >>= 32;
      if (id != 0 && id != kSteam) return static_cast<unsigned long>(id);
    }
  }
  return Gamescope::kUnknownApp;
}

bool is_tiny(const XWindowAttributes& look) {
  return look.width <= kSmallest || look.height <= kSmallest;
}

void mark(Window window) {
  gdk_x11_display_error_trap_push(gdk_);
  XWindowAttributes look{};
  if (XGetWindowAttributes(display_, window, &look) &&
      look.c_class == InputOutput && cardinal(window, "STEAM_OVERLAY") == 0) {
    const unsigned long now = cardinal(window, "STEAM_GAME");
    unsigned long app = now;
    if (is_own(window)) {
      if (!is_tiny(look)) app = kSteam;
    } else if (is_steams(window)) {
      app = kSteamWindow;
    } else if (now == 0 || now == kSteam) {
      app = app_of(window);
    }
    if (app != now) set_cardinals(window, "STEAM_GAME", {app});
  }
  XSync(display_, False);
  gdk_x11_display_error_trap_pop_ignored(gdk_);
}

bool is_small(Window window, unsigned long app) {
  gdk_x11_display_error_trap_push(gdk_);
  XWindowAttributes look{};
  const bool small = XGetWindowAttributes(display_, window, &look) &&
                     cardinal(window, "STEAM_GAME") == app && is_tiny(look);
  gdk_x11_display_error_trap_pop_ignored(gdk_);
  return small;
}

void watch_focus(Window window) {
  gdk_x11_display_error_trap_push(gdk_);
  XWindowAttributes look{};
  if (XGetWindowAttributes(display_, window, &look) &&
      (look.your_event_mask & FocusChangeMask) == 0) {
    XSelectInput(display_, window, look.your_event_mask | FocusChangeMask);
  }
  gdk_x11_display_error_trap_pop_ignored(gdk_);
}

void activate(Window window) {
  gdk_x11_display_error_trap_push(gdk_);
  const Atom state = XInternAtom(display_, "WM_STATE", False);
  if (cardinal(window, "WM_STATE") == IconicState) {
    const long normal[] = {NormalState, None};
    XChangeProperty(display_, window, state, state, 32, PropModeReplace,
                    reinterpret_cast<const unsigned char*>(normal), 2);
  }
  const Atom take = XInternAtom(display_, "WM_TAKE_FOCUS", False);
  Atom* protocols = nullptr;
  int count = 0;
  if (XGetWMProtocols(display_, window, &protocols, &count)) {
    if (std::find(protocols, protocols + count, take) != protocols + count) {
      XEvent event{};
      event.xclient.type = ClientMessage;
      event.xclient.window = window;
      event.xclient.message_type = XInternAtom(display_, "WM_PROTOCOLS", False);
      event.xclient.format = 32;
      event.xclient.data.l[0] = static_cast<long>(take);
      event.xclient.data.l[1] = CurrentTime;
      XSendEvent(display_, window, False, NoEventMask, &event);
    }
    XFree(protocols);
  }
  XFlush(display_);
  gdk_x11_display_error_trap_pop_ignored(gdk_);
}

bool lists(const std::vector<unsigned long>& all, unsigned long one) {
  return std::find(all.begin(), all.end(), one) != all.end();
}

bool plays() {
  return std::any_of(games_.begin(), games_.end(),
                     [](unsigned long app) { return app != kSteamWindow; });
}

void arrange(bool front) {
  std::vector<unsigned long> order = games_;
  order.insert(front ? order.begin() : order.end(), kSteam);
  if (order != order_) {
    order_ = order;
    set_cardinals(root_, "GAMESCOPECTRL_BASELAYER_APPID", order);
    XFlush(display_);
  }
  if (front == front_) return;
  front_ = front;
  if (on_front_) on_front_(front);
}

void follow() {
  const std::vector<unsigned long> all =
      cardinals(root_, "GAMESCOPE_FOCUSABLE_WINDOWS");
  std::vector<unsigned long> there;
  small_.clear();
  for (size_t i = 0; i + 2 < all.size(); i += 3) {
    const Window window = all[i];
    const unsigned long app = all[i + 1];
    if (app == 0 || all[i + 2] == static_cast<unsigned long>(getpid())) continue;
    if (app != kSteam) watch_focus(window);
    if (app == kSteam) {
      mark(window);
    } else if (is_small(window, app)) {
      small_.insert(window);
    } else if (!lists(there, app)) {
      there.push_back(app);
    }
  }
  const bool played = plays();
  bool came = false;
  std::vector<unsigned long> games;
  for (const unsigned long app : there) {
    if (app == kSteamWindow || lists(games_, app)) continue;
    games.push_back(app);
    came = true;
  }
  for (const unsigned long app : games_) {
    if (app != kSteamWindow && lists(there, app)) games.push_back(app);
  }
  const bool over = played && games.empty();
  if (lists(there, kSteamWindow)) {
    came = came || (games.empty() && !lists(games_, kSteamWindow));
    games.push_back(kSteamWindow);
  }
  games_ = games;
  arrange(!came && (front_ || over || games_.empty()));
}

void mark_all() {
  Window root = None, parent = None, *windows = nullptr;
  unsigned int count = 0;
  if (!XQueryTree(display_, root_, &root, &parent, &windows, &count)) return;
  const std::vector<Window> all(windows, windows + count);
  if (windows != nullptr) XFree(windows);
  for (const Window window : all) mark(window);
}

void run(const char* const* command) {
  g_spawn_async(nullptr, const_cast<gchar**>(command), nullptr,
                static_cast<GSpawnFlags>(G_SPAWN_SEARCH_PATH |
                                         G_SPAWN_STDOUT_TO_DEV_NULL |
                                         G_SPAWN_STDERR_TO_DEV_NULL),
                nullptr, nullptr, nullptr, nullptr);
}

void on_volume_key(KeySym key) {
  if (key == XF86XK_AudioMute) {
    const char* command[] = {"pactl", "set-sink-mute", "@DEFAULT_SINK@",
                             "toggle", nullptr};
    return run(command);
  }
  const char* command[] = {"wpctl", "set-volume", "-l", "1",
                           "@DEFAULT_AUDIO_SINK@",
                           key == XF86XK_AudioRaiseVolume ? "5%+" : "5%-",
                           nullptr};
  run(command);
}

GdkFilterReturn on_event(GdkXEvent* raw, GdkEvent*, gpointer) {
  auto* event = static_cast<XEvent*>(raw);
  if (event->type == MapNotify && event->xmap.event == root_) {
    mark(event->xmap.window);
  } else if (event->type == PropertyNotify && event->xproperty.window == root_ &&
             event->xproperty.atom == focusable_) {
    follow();
  } else if (event->type == ConfigureNotify &&
             event->xconfigure.event == root_ &&
             small_.count(event->xconfigure.window) != 0 &&
             event->xconfigure.width > kSmallest &&
             event->xconfigure.height > kSmallest) {
    follow();
  } else if (event->type == FocusIn && event->xfocus.window != root_ &&
             event->xfocus.window != own_ &&
             event->xfocus.mode == NotifyNormal &&
             event->xfocus.detail != NotifyPointer) {
    activate(event->xfocus.window);
  } else if (event->type == KeyPress && event->xkey.window == root_) {
    const KeySym key = XLookupKeysym(&event->xkey, 0);
    if (key == XF86XK_AudioRaiseVolume || key == XF86XK_AudioLowerVolume ||
        key == XF86XK_AudioMute) {
      on_volume_key(key);
      return GDK_FILTER_REMOVE;
    }
  }
  return GDK_FILTER_CONTINUE;
}

void grab_volume_keys() {
  gdk_x11_display_error_trap_push(gdk_);
  for (const KeySym key : {XF86XK_AudioRaiseVolume, XF86XK_AudioLowerVolume,
                           XF86XK_AudioMute}) {
    const KeyCode code = XKeysymToKeycode(display_, key);
    if (code == 0) continue;
    XGrabKey(display_, code, AnyModifier, root_, False, GrabModeAsync,
             GrabModeAsync);
  }
  XSync(display_, False);
  gdk_x11_display_error_trap_pop_ignored(gdk_);
}

gboolean on_power_button(gint fd, GIOCondition condition, gpointer) {
  input_event event{};
  while (read(fd, &event, sizeof(event)) == sizeof(event)) {
    if (event.type != EV_KEY || event.code != KEY_POWER) continue;
    const gint64 now = g_get_monotonic_time();
    if (event.value == 1) {
      pressed_ = now;
    } else if (event.value == 0 && pressed_ != 0) {
      const bool meant =
          now - pressed_ < kLongPress && (woke_ == 0 || now - woke_ > kJustAwake);
      pressed_ = 0;
      if (!meant) continue;
      const char* command[] = {"systemctl", "suspend", nullptr};
      run(command);
    }
  }
  if (condition & (G_IO_HUP | G_IO_ERR)) {
    close(fd);
    return G_SOURCE_REMOVE;
  }
  return G_SOURCE_CONTINUE;
}

void on_sleep(GDBusConnection*, const gchar*, const gchar*, const gchar*,
              const gchar*, GVariant* arguments, gpointer) {
  gboolean asleep = FALSE;
  g_variant_get(arguments, "(b)", &asleep);
  if (!asleep) woke_ = g_get_monotonic_time();
}

void watch_power_button() {
  GDir* folder = g_dir_open("/dev/input", 0, nullptr);
  if (folder == nullptr) return;
  while (const gchar* name = g_dir_read_name(folder)) {
    if (!g_str_has_prefix(name, "event")) continue;
    if (!lists_key(read_line(std::string("/sys/class/input/") + name +
                             "/device/capabilities/key"),
                   KEY_POWER)) {
      continue;
    }
    const int fd = open((std::string("/dev/input/") + name).c_str(),
                        O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) continue;
    g_unix_fd_add(fd, static_cast<GIOCondition>(G_IO_IN | G_IO_HUP | G_IO_ERR),
                  on_power_button, nullptr);
  }
  g_dir_close(folder);
  if (GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr)) {
    g_dbus_connection_signal_subscribe(
        bus, "org.freedesktop.login1", "org.freedesktop.login1.Manager",
        "PrepareForSleep", "/org/freedesktop/login1", nullptr,
        G_DBUS_SIGNAL_FLAGS_NONE, on_sleep, nullptr, nullptr);
  }
}

void let_go_of_deck() {
  if (deck_ >= 0) close(deck_);
  deck_ = -1;
  if (deck_source_ != 0) g_source_remove(deck_source_);
  deck_source_ = 0;
  held_since_ = 0;
}

void on_report(const unsigned char* data) {
  const bool steam = deck::steam_button(data), more = deck::more_button(data);
  if (steam || more) {
    if (held_since_ == 0) {
      held_since_ = g_get_monotonic_time();
      chord_ = false;
    }
    more_ = more;
    chord_ = chord_ || (steam && more) || data[8] != 0 || (data[9] & ~0x20) != 0;
    return;
  }
  if (held_since_ != 0 && !chord_ &&
      g_get_monotonic_time() - held_since_ < kLongHold && on_button_) {
    on_button_(more_);
  }
  held_since_ = 0;
}

gboolean read_deck(gpointer) {
  unsigned char data[deck::kReport];
  ssize_t size = 0;
  while ((size = read(deck_, data, sizeof(data))) > 0) {
    if (deck::is_report(data, size)) on_report(data);
  }
  if (size < 0 && (errno == EAGAIN || errno == EINTR)) return G_SOURCE_CONTINUE;
  deck_source_ = 0;
  let_go_of_deck();
  return G_SOURCE_REMOVE;
}

gboolean look_for_deck(gpointer) {
  const std::string device = deck::device();
  if (device.empty()) {
    let_go_of_deck();
  } else if (deck_ < 0) {
    deck_ = open(device.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (deck_ >= 0) deck_source_ = g_timeout_add(40, read_deck, nullptr);
  }
  return G_SOURCE_CONTINUE;
}

gboolean on_shown(GtkWidget*, GdkEvent*, gpointer) {
  g_autofree gchar* path =
      g_build_filename(g_get_user_runtime_dir(), "tintcade-shown", nullptr);
  g_file_set_contents(path, "", 0, nullptr);
  return FALSE;
}

}  // namespace

void own_session_listen(std::function<void(bool)> on_front,
                        std::function<void(bool)> on_button) {
  on_front_ = std::move(on_front);
  on_button_ = std::move(on_button);
}

void own_session_front(bool tintcade) {
  if (display_ == nullptr || (!tintcade && games_.empty())) return;
  arrange(tintcade);
}

bool own_session_plays() { return plays(); }

void own_session_start(GtkWindow* window) {
  if (!Gamescope::is_own_session()) return;
  g_signal_connect(window, "map-event", G_CALLBACK(on_shown), nullptr);
  gdk_ = gtk_widget_get_display(GTK_WIDGET(window));
  if (!GDK_IS_X11_DISPLAY(gdk_)) return;
  gtk_widget_realize(GTK_WIDGET(window));
  display_ = GDK_DISPLAY_XDISPLAY(gdk_);
  root_ = DefaultRootWindow(display_);
  own_ = GDK_WINDOW_XID(gtk_widget_get_window(GTK_WIDGET(window)));
  GdkWindow* root = gdk_get_default_root_window();
  gdk_window_set_events(
      root, static_cast<GdkEventMask>(gdk_window_get_events(root) |
                                      GDK_SUBSTRUCTURE_MASK |
                                      GDK_PROPERTY_CHANGE_MASK));
  gdk_window_add_filter(nullptr, on_event, nullptr);
  focusable_ = XInternAtom(display_, "GAMESCOPE_FOCUSABLE_WINDOWS", False);
  arrange(true);
  mark_all();
  follow();
  grab_volume_keys();
  watch_power_button();
  look_for_deck(nullptr);
  g_timeout_add_seconds(2, look_for_deck, nullptr);
}
