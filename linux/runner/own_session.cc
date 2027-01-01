#include "own_session.h"

#include "gamescope.h"
#include "pad_reader.h"

#include <X11/XF86keysym.h>
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <gdk/gdkx.h>
#include <linux/input.h>

#include <cstdio>
#include <string>
#include <vector>

namespace {

constexpr unsigned long kSteam = 769;
constexpr unsigned long kOther = 0x80000001UL;
constexpr int kSmallest = 16;
constexpr gint64 kLongPress = 1000 * 1000;
constexpr gint64 kJustAwake = 2 * G_USEC_PER_SEC;

Display* display_ = nullptr;
GdkDisplay* gdk_ = nullptr;
Window root_ = None;
Window own_ = None;
gint64 pressed_ = 0;
gint64 woke_ = 0;

void set_cardinals(Window window, const char* name,
                   const std::vector<unsigned long>& values) {
  XChangeProperty(display_, window, XInternAtom(display_, name, False),
                  XA_CARDINAL, 32, PropModeReplace,
                  reinterpret_cast<const unsigned char*>(values.data()),
                  static_cast<int>(values.size()));
}

bool has_property(Window window, const char* name) {
  Atom type = None;
  int format = 0;
  unsigned long count = 0, left = 0;
  unsigned char* data = nullptr;
  XGetWindowProperty(display_, window, XInternAtom(display_, name, False), 0, 0,
                     False, AnyPropertyType, &type, &format, &count, &left,
                     &data);
  if (data != nullptr) XFree(data);
  return type != None;
}

bool is_own(Window window) {
  constexpr Window kOfOneProgram = ~static_cast<Window>(0x1FFFFF);
  return (window & kOfOneProgram) == (own_ & kOfOneProgram);
}

void mark(Window window) {
  gdk_x11_display_error_trap_push(gdk_);
  XWindowAttributes look{};
  if (XGetWindowAttributes(display_, window, &look) &&
      look.c_class == InputOutput && !has_property(window, "STEAM_OVERLAY")) {
    if (is_own(window)) {
      set_cardinals(window, "STEAM_GAME", {kSteam});
    } else {
      set_cardinals(window, "STEAM_GAME", {kOther});
      if (!look.override_redirect && look.map_state == IsViewable &&
          look.width > kSmallest && look.height > kSmallest) {
        own_session_front(false);
      }
    }
  }
  XSync(display_, False);
  gdk_x11_display_error_trap_pop_ignored(gdk_);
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

gboolean on_shown(GtkWidget*, GdkEvent*, gpointer) {
  g_autofree gchar* path =
      g_build_filename(g_get_user_runtime_dir(), "tintcade-shown", nullptr);
  g_file_set_contents(path, "", 0, nullptr);
  return FALSE;
}

}  // namespace

void own_session_front(bool tintcade) {
  if (display_ == nullptr) return;
  set_cardinals(root_, "GAMESCOPECTRL_BASELAYER_APPID",
                tintcade ? std::vector<unsigned long>{kSteam, kOther}
                         : std::vector<unsigned long>{kOther, kSteam});
  XFlush(display_);
}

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
                                      GDK_SUBSTRUCTURE_MASK));
  gdk_window_add_filter(nullptr, on_event, nullptr);
  own_session_front(true);
  mark_all();
  grab_volume_keys();
  watch_power_button();
}
