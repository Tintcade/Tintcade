#include "steam_windows.h"

#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <poll.h>

#include <cstdio>
#include <cstring>
#include <ctime>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "steam_web_helper.h"

namespace {

// Steam brings these windows to the front itself once their page is loaded.
// Someone who opens one later wants to read it.
constexpr time_t kKeepSeconds = 10;

// Windows can disappear at any time.
int ignore_error(Display*, XErrorEvent*) { return 0; }

struct Watcher {
  Display* display;
  Window root;
  Atom client_list, name, utf8, state;
  std::vector<std::string> titles;
  std::set<Window> watched, reported;
  std::map<Window, time_t> minimized;  // Since when.
};

std::string property(const Watcher& w, Window window, Atom atom, Atom type) {
  Atom actual = None;
  int format = 0;
  unsigned long count = 0, left = 0;
  unsigned char* data = nullptr;
  std::string text;
  if (XGetWindowProperty(w.display, window, atom, 0, 256, False, type, &actual,
                         &format, &count, &left, &data) == Success &&
      data != nullptr && format == 8) {
    text.assign(reinterpret_cast<char*>(data), count);
  }
  if (data != nullptr) XFree(data);
  return text;
}

bool is_steam(const Watcher& w, Window window) {
  const std::string name = property(w, window, XA_WM_CLASS, XA_STRING);
  // The instance and the class, each with a zero at the end.
  const char* instance = name.c_str();
  return std::strcmp(instance, "steam") == 0 ||
         std::strcmp(instance, "steamwebhelper") == 0;
}

std::string title_of(const Watcher& w, Window window) {
  const std::string title = property(w, window, w.name, w.utf8);
  return title.empty() ? property(w, window, XA_WM_NAME, AnyPropertyType) : title;
}

// Withdrawn until the window manager shows the window.
long state_of(const Watcher& w, Window window) {
  Atom actual = None;
  int format = 0;
  unsigned long count = 0, left = 0;
  unsigned char* data = nullptr;
  XGetWindowProperty(w.display, window, w.state, 0, 1, False, w.state, &actual,
                     &format, &count, &left, &data);
  long state = WithdrawnState;
  if (data != nullptr) {
    if (count > 0 && format == 32) state = *reinterpret_cast<long*>(data);
    XFree(data);
  }
  return state;
}

void set_initial_state(const Watcher& w, Window window, int state) {
  XWMHints* hints = XGetWMHints(w.display, window);
  if (hints == nullptr) hints = XAllocWMHints();
  if (hints == nullptr) return;
  if ((hints->flags & StateHint) == 0 || hints->initial_state != state) {
    hints->flags |= StateHint;
    hints->initial_state = state;
    XSetWMHints(w.display, window, hints);
  }
  XFree(hints);
}

void check(Watcher* w, Window window) {
  const auto known = w->minimized.find(window);
  if (known != w->minimized.end()) {
    if (time(nullptr) - known->second <= kKeepSeconds &&
        state_of(*w, window) == NormalState) {
      XIconifyWindow(w->display, window, DefaultScreen(w->display));
    }
    return;
  }
  if (!is_steam(*w, window)) return;
  const std::string title = title_of(*w, window);
  if (title.empty()) return;
  bool wanted = false;
  for (const std::string& start : w->titles) {
    wanted |= title.compare(0, start.size(), start) == 0;
  }
  const bool shown = state_of(*w, window) != WithdrawnState;
  if (!wanted) {
    if (shown && w->reported.insert(window).second) {
      std::fprintf(stderr, "Steam window left open: %s\n", title.c_str());
    }
    return;
  }
  if (!shown) {
    // It then never appears on the screen.
    set_initial_state(*w, window, IconicState);
    return;
  }
  // Only this once: the window may be hidden and shown again later.
  set_initial_state(*w, window, NormalState);
  XIconifyWindow(w->display, window, DefaultScreen(w->display));
  w->minimized[window] = time(nullptr);
  std::fprintf(stderr, "Steam window minimized: %s\n", title.c_str());
}

void watch(Watcher* w, Window window) {
  if (w->watched.insert(window).second) {
    XSelectInput(w->display, window, PropertyChangeMask);
  }
  check(w, window);
}

void check_clients(Watcher* w) {
  Atom actual = None;
  int format = 0;
  unsigned long count = 0, left = 0;
  unsigned char* data = nullptr;
  if (XGetWindowProperty(w->display, w->root, w->client_list, 0, 4096, False,
                         XA_WINDOW, &actual, &format, &count, &left,
                         &data) == Success &&
      data != nullptr && format == 32) {
    const auto* windows = reinterpret_cast<const unsigned long*>(data);
    for (unsigned long i = 0; i < count; ++i) watch(w, windows[i]);
  }
  if (data != nullptr) XFree(data);
}

}  // namespace

int steam_windows_minimize(int count, char** titles) {
  Watcher w{};
  for (int i = 0; i < count; ++i) {
    if (titles[i][0] != '\0') w.titles.push_back(titles[i]);
  }
  w.display = XOpenDisplay(nullptr);
  if (w.display == nullptr || w.titles.empty()) return 1;
  XSetErrorHandler(ignore_error);
  w.root = DefaultRootWindow(w.display);
  w.client_list = XInternAtom(w.display, "_NET_CLIENT_LIST", False);
  w.name = XInternAtom(w.display, "_NET_WM_NAME", False);
  w.utf8 = XInternAtom(w.display, "UTF8_STRING", False);
  w.state = XInternAtom(w.display, "WM_STATE", False);
  XSelectInput(w.display, w.root, PropertyChangeMask | SubstructureNotifyMask);
  check_clients(&w);

  bool seen = false;
  const time_t started = time(nullptr);
  time_t last_seen = started, looked = 0;
  while (true) {
    while (XPending(w.display) > 0) {
      XEvent event;
      XNextEvent(w.display, &event);
      if (event.type == CreateNotify) {
        if (!event.xcreatewindow.override_redirect) {
          watch(&w, event.xcreatewindow.window);
        }
      } else if (event.type == DestroyNotify) {
        const Window gone = event.xdestroywindow.window;
        w.watched.erase(gone);
        w.minimized.erase(gone);
        w.reported.erase(gone);
      } else if (event.type == PropertyNotify) {
        if (event.xproperty.window != w.root) {
          check(&w, event.xproperty.window);
        } else if (event.xproperty.atom == w.client_list) {
          check_clients(&w);
        }
      }
    }
    const time_t now = time(nullptr);
    if (now != looked) {
      looked = now;
      if (steam_web_helper_running()) {
        seen = true;
        last_seen = now;
      }
      // Steam starts it anew now and then, for example after an update.
      if (now - last_seen > (seen ? 5 : 120)) break;
    }
    pollfd connection{ConnectionNumber(w.display), POLLIN, 0};
    poll(&connection, 1, 1000);
    if ((connection.revents & (POLLERR | POLLHUP)) != 0) break;
  }
  XCloseDisplay(w.display);
  return 0;
}
