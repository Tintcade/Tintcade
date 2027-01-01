#include "gamescope.h"

#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <gdk/gdkx.h>

#include <cstring>

namespace {

long read_cardinal(Display* display, Window window, const char* name,
                   long fallback) {
  const Atom property = XInternAtom(display, name, False);
  Atom type = None;
  int format = 0;
  unsigned long count = 0, left = 0;
  unsigned char* data = nullptr;
  long value = fallback;
  if (XGetWindowProperty(display, window, property, 0, 1, False, XA_CARDINAL,
                         &type, &format, &count, &left, &data) == Success &&
      format == 32 && count == 1) {
    value = static_cast<long>(*reinterpret_cast<unsigned long*>(data) &
                              0xFFFFFFFF);
  }
  if (data != nullptr) XFree(data);
  return value;
}

bool is_first(const char* name) {
  Display* display = XOpenDisplay(name);
  if (display == nullptr) return false;
  const bool first = read_cardinal(display, DefaultRootWindow(display),
                                   "GAMESCOPE_XWAYLAND_SERVER_ID", -1) == 0;
  XCloseDisplay(display);
  return first;
}

}  // namespace

bool Gamescope::is_own_session() {
  return g_strcmp0(g_getenv("TINTCADE_SESSION"), "1") == 0;
}

bool Gamescope::is_steams_session() {
  if (is_own_session()) return false;
  const char* desktop = g_getenv("XDG_CURRENT_DESKTOP");
  return g_getenv("SteamGamepadUI") != nullptr ||
         (desktop != nullptr && g_ascii_strcasecmp(desktop, "gamescope") == 0);
}

std::string Gamescope::first_display() {
  if (g_getenv("GAMESCOPE_WAYLAND_DISPLAY") == nullptr && !is_steams_session()) {
    return "";
  }
  const char* own = g_getenv("DISPLAY");
  if (own != nullptr && is_first(own)) return own;
  GDir* folder = g_dir_open("/tmp/.X11-unix", 0, nullptr);
  if (folder == nullptr) return "";
  std::string found;
  while (const gchar* entry = g_dir_read_name(folder)) {
    if (entry[0] != 'X') continue;
    const std::string name = std::string(":") + (entry + 1);
    if ((own != nullptr && name == own) || !is_first(name.c_str())) continue;
    found = name;
    break;
  }
  g_dir_close(folder);
  return found;
}

Gamescope::Gamescope(GdkDisplay* display) : display_(display) {}

void Gamescope::size(int* width, int* height) const {
  Display* display = GDK_DISPLAY_XDISPLAY(display_);
  XWindowAttributes root{};
  XGetWindowAttributes(display, DefaultRootWindow(display), &root);
  *width = root.width;
  *height = root.height;
}

void Gamescope::set_window(GtkWindow* window, const char* name,
                           unsigned long value) {
  GdkWindow* target = gtk_widget_get_window(GTK_WIDGET(window));
  if (target == nullptr) return;
  Display* display = GDK_DISPLAY_XDISPLAY(display_);
  XChangeProperty(display, GDK_WINDOW_XID(target),
                  XInternAtom(display, name, False), XA_CARDINAL, 32,
                  PropModeReplace, reinterpret_cast<unsigned char*>(&value), 1);
  XFlush(display);
}

void Gamescope::make_overlay(GtkWindow* window, unsigned level) {
  int width = 0, height = 0;
  size(&width, &height);
  gtk_window_set_default_size(window, width, height);
  gtk_window_move(window, 0, 0);
  gtk_widget_realize(GTK_WIDGET(window));
  set_window(window, "_NET_WM_WINDOW_OPACITY", 0);
  g_object_set_data(G_OBJECT(window), "gamescope", this);
  g_object_set_data(G_OBJECT(window), "level", GUINT_TO_POINTER(level));
  const auto shown = +[](GtkWidget* widget, gpointer on) {
    auto* self =
        static_cast<Gamescope*>(g_object_get_data(G_OBJECT(widget), "gamescope"));
    const unsigned level =
        GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(widget), "level"));
    self->set_window(GTK_WINDOW(widget), "_NET_WM_WINDOW_OPACITY",
                     on != nullptr ? 0xFFFFFF00u + level : 0);
  };
  g_signal_connect(window, "map", G_CALLBACK(shown), this);
  g_signal_connect(window, "unmap", G_CALLBACK(shown), nullptr);
  set_window(window, "STEAM_OVERLAY", 1);
  take_input(window, false);
}

void Gamescope::take_input(GtkWindow* window, bool on, bool game_stays_active) {
  set_window(window, "STEAM_INPUT_FOCUS", !on ? 0 : game_stays_active ? 2 : 1);
}

bool Gamescope::steam_wants_input(GtkWindow* const* ours, int count) const {
  Display* display = GDK_DISPLAY_XDISPLAY(display_);
  Window root = None, parent = None, *windows = nullptr;
  unsigned int all = 0;
  gdk_x11_display_error_trap_push(display_);
  bool wants = false;
  if (XQueryTree(display, DefaultRootWindow(display), &root, &parent, &windows,
                 &all)) {
    for (unsigned int i = 0; i < all && !wants; ++i) {
      bool own = false;
      for (int each = 0; each < count; ++each) {
        GdkWindow* window =
            ours[each] == nullptr
                ? nullptr
                : gtk_widget_get_window(GTK_WIDGET(ours[each]));
        own = own || (window != nullptr && GDK_WINDOW_XID(window) == windows[i]);
      }
      wants = !own &&
              read_cardinal(display, windows[i], "STEAM_OVERLAY", 0) != 0 &&
              read_cardinal(display, windows[i], "STEAM_INPUT_FOCUS", 0) != 0;
    }
    if (windows != nullptr) XFree(windows);
  }
  gdk_x11_display_error_trap_pop_ignored(display_);
  return wants;
}

bool Gamescope::steam_in_front() const {
  constexpr long kSteam = 769;
  return get("GAMESCOPE_FOCUSED_APP") == kSteam;
}

long Gamescope::get(const char* name, long fallback) const {
  Display* display = GDK_DISPLAY_XDISPLAY(display_);
  return read_cardinal(display, DefaultRootWindow(display), name, fallback);
}

void Gamescope::set(const char* name, long value) {
  Display* display = GDK_DISPLAY_XDISPLAY(display_);
  unsigned long data = static_cast<unsigned long>(value);
  XChangeProperty(display, DefaultRootWindow(display),
                  XInternAtom(display, name, False), XA_CARDINAL, 32,
                  PropModeReplace, reinterpret_cast<unsigned char*>(&data), 1);
  XFlush(display);
}

void Gamescope::set(const char* name, const std::vector<float>& values) {
  Display* display = GDK_DISPLAY_XDISPLAY(display_);
  std::vector<unsigned long> data;
  for (const float value : values) {
    guint32 bits = 0;
    std::memcpy(&bits, &value, sizeof(bits));
    data.push_back(bits);
  }
  XChangeProperty(display, DefaultRootWindow(display),
                  XInternAtom(display, name, False), XA_CARDINAL, 32,
                  PropModeReplace,
                  reinterpret_cast<const unsigned char*>(data.data()),
                  static_cast<int>(data.size()));
  XFlush(display);
}
