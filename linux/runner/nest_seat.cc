#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#include <xcb/xfixes.h>
#define explicit explicit_
#include <xcb/xkb.h>
#undef explicit
#include <xkbcommon/xkbcommon-x11.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <set>

#include "nest.h"

namespace {

std::vector<wl_resource*> pointers, keyboards;

Surface* under = nullptr;  // The one the pointer is in.
View* under_view = nullptr;
double under_x = 0, under_y = 0;
std::set<uint8_t> buttons;

View* active = nullptr;     // Has the keyboard of the X server.
bool by_pointer = false;    // Only while the pointer is in it.
Surface* typed = nullptr;   // Gets the keys.
std::set<uint8_t> keys;
uint32_t mods[4] = {0, 0, 0, 0};

xkb_context* context = nullptr;
int32_t device = -1;
int keymap = -1;
uint32_t keymap_size = 0;
int32_t repeat_rate = 25, repeat_delay = 600;

Surface* cursor_surface = nullptr;
int hot_x = 0, hot_y = 0;
xcb_cursor_t cursor = XCB_NONE;
bool pointer_held = false;

template <typename Send>
void to_client(const std::vector<wl_resource*>& all, const Surface* surface, Send send) {
  if (surface == nullptr) return;
  wl_client* client = wl_resource_get_client(surface->resource);
  for (wl_resource* one : all) {
    if (wl_resource_get_client(one) == client) send(one);
  }
}

void frame(wl_resource* pointer) {
  if (wl_resource_get_version(pointer) >= WL_POINTER_FRAME_SINCE_VERSION) {
    wl_pointer_send_frame(pointer);
  }
}

void show_cursor(View* view) {
  if (view == nullptr) return;
  xcb_change_window_attributes(nest.x, view->window, XCB_CW_CURSOR, &cursor);
}

void set_cursor(xcb_cursor_t next) {
  const xcb_cursor_t last = cursor;
  cursor = next;
  show_cursor(under_view);
  if (last != XCB_NONE) xcb_free_cursor(nest.x, last);
}

void hide_cursor() {
  const xcb_pixmap_t nothing = xcb_generate_id(nest.x);
  xcb_create_pixmap(nest.x, 1, nothing, nest.screen->root, 1, 1);
  const xcb_gcontext_t gc = xcb_generate_id(nest.x);
  const uint32_t black = 0;
  xcb_create_gc(nest.x, gc, nothing, XCB_GC_FOREGROUND, &black);
  const xcb_rectangle_t all{0, 0, 1, 1};
  xcb_poly_fill_rectangle(nest.x, nothing, gc, 1, &all);
  const xcb_cursor_t next = xcb_generate_id(nest.x);
  xcb_create_cursor(nest.x, next, nothing, nothing, 0, 0, 0, 0, 0, 0, 0, 0);
  xcb_free_gc(nest.x, gc);
  xcb_free_pixmap(nest.x, nothing);
  set_cursor(next);
}

// Where a surface is in its view.
void offset_of(const Surface* surface, int* x, int* y) {
  *x = *y = 0;
  for (; surface != nullptr && surface->role == Role::sub; surface = surface->parent) {
    *x += surface->x;
    *y += surface->y;
  }
}

void point_at(Surface* next, View* view, double sx, double sy) {
  if (next == under) return;
  if (under != nullptr) {
    const uint32_t serial = nest.serial();
    to_client(pointers, under, [&](wl_resource* one) {
      wl_pointer_send_leave(one, serial, under->resource);
      frame(one);
    });
  }
  under = next;
  under_view = next != nullptr ? view : nullptr;
  if (next == nullptr) return;
  show_cursor(view);
  const uint32_t serial = nest.serial();
  to_client(pointers, next, [&](wl_resource* one) {
    wl_pointer_send_enter(one, serial, next->resource, wl_fixed_from_double(sx),
                          wl_fixed_from_double(sy));
    frame(one);
  });
}

void move(View* view, int px, int py, uint32_t time) {
  const double x = px / nest.scale, y = py / nest.scale;
  under_x = x;
  under_y = y;
  if (dragging()) {
    drag_motion(view, x, y, time);
    return;
  }
  double sx = 0, sy = 0;
  if (!buttons.empty() && under != nullptr && under->top()->view == view) {
    int left = 0, top = 0;
    offset_of(under, &left, &top);
    sx = x - left;
    sy = y - top;
  } else if (buttons.empty()) {
    Surface* next = surface_at(view, x, y, &sx, &sy);
    if (next != under) {
      point_at(next, view, sx, sy);
      return;
    }
  }
  to_client(pointers, under, [&](wl_resource* one) {
    wl_pointer_send_motion(one, time, wl_fixed_from_double(sx), wl_fixed_from_double(sy));
    frame(one);
  });
}

void send_mods(wl_resource* keyboard) {
  wl_keyboard_send_modifiers(keyboard, nest.serial(), mods[0], mods[1], mods[2], mods[3]);
}

void enter_keyboard(wl_resource* keyboard, Surface* surface) {
  wl_array none{};
  wl_array_init(&none);
  wl_keyboard_send_enter(keyboard, nest.serial(), surface->resource, &none);
  wl_array_release(&none);
  send_mods(keyboard);
}

void type_into(Surface* next) {
  if (next == typed) return;
  if (typed != nullptr) {
    const uint32_t serial = nest.serial();
    to_client(keyboards, typed, [&](wl_resource* one) {
      wl_keyboard_send_leave(one, serial, typed->resource);
    });
  }
  typed = next;
  keys.clear();
  if (next == nullptr) {
    clipboard_focus(nullptr);
    return;
  }
  clipboard_focus(wl_resource_get_client(next->resource));
  to_client(keyboards, next, [&](wl_resource* one) { enter_keyboard(one, next); });
}

// A menu that is open gets the keys of its window.
void find_typed() {
  Surface* next = active != nullptr ? active->root : nullptr;
  if (Popup* menu = top_grab(); next != nullptr && menu != nullptr &&
                                menu->view != nullptr && menu->xdg != nullptr) {
    next = menu->xdg->surface;
  }
  type_into(next);
}

void set_active(View* view, bool pointer) {
  active = view;
  by_pointer = view != nullptr && pointer;
  find_typed();
}

void read_mods() {
  auto* reply = xcb_xkb_get_state_reply(
      nest.x, xcb_xkb_get_state(nest.x, static_cast<uint16_t>(device)), nullptr);
  if (reply == nullptr) return;
  mods[0] = reply->baseMods;
  mods[1] = reply->latchedMods;
  mods[2] = reply->lockedMods;
  mods[3] = reply->group;
  free(reply);
}

void send_keymap(wl_resource* keyboard) {
  wl_keyboard_send_keymap(keyboard, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1, keymap, keymap_size);
}

// The one the desktop uses, with all its languages.
void read_keymap() {
  xkb_keymap* map = xkb_x11_keymap_new_from_device(context, nest.x, device,
                                                   XKB_KEYMAP_COMPILE_NO_FLAGS);
  if (map == nullptr) map = xkb_keymap_new_from_names(context, nullptr, XKB_KEYMAP_COMPILE_NO_FLAGS);
  char* text = map != nullptr
                   ? xkb_keymap_get_as_string(map, XKB_KEYMAP_FORMAT_TEXT_V1)
                   : nullptr;
  if (map != nullptr) xkb_keymap_unref(map);
  if (text == nullptr) return;
  const size_t size = std::strlen(text) + 1;
  const int fd = memfd_create("tintcade-keymap", MFD_CLOEXEC | MFD_ALLOW_SEALING);
  if (fd >= 0 && write(fd, text, size) == static_cast<ssize_t>(size)) {
    fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_WRITE | F_SEAL_SEAL);
    if (keymap >= 0) close(keymap);
    keymap = fd;
    keymap_size = static_cast<uint32_t>(size);
  } else if (fd >= 0) {
    close(fd);
  }
  free(text);
}

void forget_resource(std::vector<wl_resource*>& all, wl_resource* gone) {
  all.erase(std::remove(all.begin(), all.end(), gone), all.end());
}

const struct wl_pointer_interface pointer_requests = {
    [](wl_client* client, wl_resource*, uint32_t, wl_resource* of, int32_t x, int32_t y) {
      if (under == nullptr || wl_resource_get_client(under->resource) != client) return;
      hot_x = x;
      hot_y = y;
      cursor_surface = of != nullptr ? from<Surface>(of) : nullptr;
      if (cursor_surface == nullptr) {
        hide_cursor();
        return;
      }
      if (cursor_surface->role == Role::none) cursor_surface->role = Role::cursor;
      seat_cursor_changed(cursor_surface);
    },
    destroy_resource,
};
const struct wl_keyboard_interface keyboard_requests = {destroy_resource};
const struct wl_touch_interface touch_requests = {destroy_resource};

const struct wl_seat_interface seat_requests = {
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      wl_resource* made = wl_resource_create(client, &wl_pointer_interface,
                                             wl_resource_get_version(resource), id);
      wl_resource_set_implementation(made, &pointer_requests, nullptr, [](wl_resource* gone) {
        forget_resource(pointers, gone);
      });
      pointers.push_back(made);
      if (under != nullptr && wl_resource_get_client(under->resource) == client) {
        int left = 0, top = 0;
        offset_of(under, &left, &top);
        wl_pointer_send_enter(made, nest.serial(), under->resource,
                              wl_fixed_from_double(under_x - left),
                              wl_fixed_from_double(under_y - top));
        frame(made);
      }
    },
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      wl_resource* made = wl_resource_create(client, &wl_keyboard_interface,
                                             wl_resource_get_version(resource), id);
      wl_resource_set_implementation(
          made, &keyboard_requests, nullptr,
          [](wl_resource* gone) { forget_resource(keyboards, gone); });
      keyboards.push_back(made);
      send_keymap(made);
      if (wl_resource_get_version(made) >= WL_KEYBOARD_REPEAT_INFO_SINCE_VERSION) {
        wl_keyboard_send_repeat_info(made, repeat_rate, repeat_delay);
      }
      if (typed != nullptr && wl_resource_get_client(typed->resource) == client) {
        enter_keyboard(made, typed);
      }
    },
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      wl_resource* made = wl_resource_create(client, &wl_touch_interface,
                                             wl_resource_get_version(resource), id);
      wl_resource_set_implementation(made, &touch_requests, nullptr, nullptr);
    },
    destroy_resource,
};

void scroll(uint8_t button, uint32_t time) {
  const bool across = button >= 6;
  const int way = button == 4 || button == 6 ? -1 : 1;
  const uint32_t axis =
      across ? WL_POINTER_AXIS_HORIZONTAL_SCROLL : WL_POINTER_AXIS_VERTICAL_SCROLL;
  to_client(pointers, under, [&](wl_resource* one) {
    const int version = wl_resource_get_version(one);
    if (version >= WL_POINTER_AXIS_SOURCE_SINCE_VERSION) {
      wl_pointer_send_axis_source(one, WL_POINTER_AXIS_SOURCE_WHEEL);
    }
    if (version >= WL_POINTER_AXIS_VALUE120_SINCE_VERSION) {
      wl_pointer_send_axis_value120(one, axis, way * 120);
    } else if (version >= WL_POINTER_AXIS_DISCRETE_SINCE_VERSION) {
      wl_pointer_send_axis_discrete(one, axis, way);
    }
    wl_pointer_send_axis(one, time, axis, wl_fixed_from_int(way * 15));
    frame(one);
  });
}

void press(const xcb_button_press_event_t& event, View* view, bool down) {
  const uint8_t button = event.detail;
  move(view, event.event_x, event.event_y, event.time);
  if (button >= 4 && button <= 7) {
    if (down) scroll(button, event.time);
    return;
  }
  if (down) {
    set_x_property(view->window, "_NET_WM_USER_TIME", XCB_ATOM_CARDINAL, {event.time});
    if (top_grab() != nullptr && under == nullptr) {
      // Next to the menu.
      while (Popup* menu = top_grab()) menu->dismiss();
      return;
    }
    if (under == nullptr) return;
    buttons.insert(button);
  } else if (buttons.erase(button) == 0) {
    return;
  }
  if (dragging()) {
    if (buttons.empty()) {
      drag_drop();
      move(view, event.event_x, event.event_y, event.time);
    }
    return;
  }
  static const std::map<uint8_t, uint32_t> kCodes = {
      {1, 0x110}, {2, 0x112}, {3, 0x111}, {8, 0x113}, {9, 0x114}};
  const auto code = kCodes.find(button);
  if (code == kCodes.end()) return;
  const uint32_t serial = nest.serial();
  to_client(pointers, under, [&](wl_resource* one) {
    wl_pointer_send_button(
        one, serial, event.time, code->second,
        down ? WL_POINTER_BUTTON_STATE_PRESSED : WL_POINTER_BUTTON_STATE_RELEASED);
    frame(one);
  });
  if (!down && buttons.empty()) move(view, event.event_x, event.event_y, event.time);
}

}  // namespace

bool seat_pressed() { return !buttons.empty(); }

void seat_hand_over() {
  buttons.clear();
  point_at(nullptr, nullptr, 0, 0);
}

void seat_pointer(double* x, double* y) {
  *x = under_x;
  *y = under_y;
}

wl_client* seat_client() {
  return typed != nullptr ? wl_resource_get_client(typed->resource) : nullptr;
}

void seat_forget_view(View* view) {
  if (under_view == view) under_view = nullptr;
  if (active == view) active = nullptr;
}

void seat_forget(Surface* surface) {
  if (under == surface) {
    under = nullptr;
    under_view = nullptr;
    buttons.clear();
  }
  if (cursor_surface == surface) cursor_surface = nullptr;
  if (active != nullptr && active->root == surface) active = nullptr;
  if (typed == surface) {
    typed = nullptr;
    clipboard_focus(nullptr);
  }
}

// Clicks anywhere else have to close an open menu.
void seat_popups_changed() {
  Popup* menu = top_grab();
  if (menu != nullptr && menu->view != nullptr) {
    const auto cookie = xcb_grab_pointer(
        nest.x, 1, menu->view->window,
        XCB_EVENT_MASK_BUTTON_PRESS | XCB_EVENT_MASK_BUTTON_RELEASE |
            XCB_EVENT_MASK_POINTER_MOTION | XCB_EVENT_MASK_ENTER_WINDOW |
            XCB_EVENT_MASK_LEAVE_WINDOW,
        XCB_GRAB_MODE_ASYNC, XCB_GRAB_MODE_ASYNC, XCB_NONE, XCB_NONE, XCB_CURRENT_TIME);
    free(xcb_grab_pointer_reply(nest.x, cookie, nullptr));
    pointer_held = true;
  } else if (pointer_held) {
    pointer_held = false;
    xcb_ungrab_pointer(nest.x, XCB_CURRENT_TIME);
  }
  // Its view can be gone.
  if (under != nullptr && under->top()->view == nullptr) {
    buttons.clear();
    point_at(nullptr, nullptr, 0, 0);
  }
  if (active != nullptr) {
    const bool there =
        std::any_of(nest.views.begin(), nest.views.end(),
                    [](const auto& one) { return one.second == active; });
    if (!there) active = nullptr;
  }
  find_typed();
}

void seat_cursor_changed(Surface* surface) {
  if (surface != cursor_surface) return;
  if (!surface->mapped() || surface->image->opaque || surface->width == 0) {
    hide_cursor();
    return;
  }
  const Pixmap& image = *surface->image;
  const double fx = 1.0 * image.width / surface->width;
  const double fy = 1.0 * image.height / surface->height;
  const auto hot = [](double value, int size) {
    return static_cast<uint16_t>(
        std::max(0, std::min(size - 1, static_cast<int>(std::lround(value)))));
  };
  const xcb_cursor_t next = xcb_generate_id(nest.x);
  xcb_render_create_cursor(nest.x, next, image.picture, hot(hot_x * fx, image.width),
                           hot(hot_y * fy, image.height));
  set_cursor(next);
}

bool handle_seat(xcb_generic_event_t* event) {
  const auto view_of = [](xcb_window_t window) -> View* {
    const auto found = nest.views.find(window);
    return found != nest.views.end() ? found->second : nullptr;
  };
  const uint8_t type = event->response_type & 0x7f;
  if (nest.xkb_event != 0 && type == nest.xkb_event) {
    struct Any {
      uint8_t response_type, xkb_type;
      uint16_t sequence;
      xcb_timestamp_t time;
      uint8_t device;
    };
    switch (reinterpret_cast<const Any*>(event)->xkb_type) {
      case XCB_XKB_STATE_NOTIFY: {
        const auto* state = reinterpret_cast<const xcb_xkb_state_notify_event_t*>(event);
        mods[0] = state->baseMods;
        mods[1] = state->latchedMods;
        mods[2] = state->lockedMods;
        mods[3] = state->group;
        to_client(keyboards, typed, send_mods);
        break;
      }
      case XCB_XKB_NEW_KEYBOARD_NOTIFY:
      case XCB_XKB_MAP_NOTIFY: {
        // A change comes as many events.
        static wl_event_source* timer = wl_event_loop_add_timer(
            nest.loop,
            [](void*) {
              read_keymap();
              read_mods();
              for (wl_resource* one : keyboards) send_keymap(one);
              to_client(keyboards, typed, send_mods);
              return 0;
            },
            nullptr);
        wl_event_source_timer_update(timer, 30);
        break;
      }
      default:
        break;
    }
    return true;
  }
  switch (type) {
    case XCB_MOTION_NOTIFY: {
      const auto* at = reinterpret_cast<const xcb_motion_notify_event_t*>(event);
      nest.time = at->time;
      if (View* view = view_of(at->event)) move(view, at->event_x, at->event_y, at->time);
      return true;
    }
    case XCB_ENTER_NOTIFY: {
      const auto* at = reinterpret_cast<const xcb_enter_notify_event_t*>(event);
      nest.time = at->time;
      View* view = view_of(at->event);
      if (view == nullptr) return true;
      if ((at->same_screen_focus & 1) != 0 && active == nullptr &&
          view->xdg != nullptr && view->xdg->toplevel != nullptr) {
        set_active(view, true);
      }
      move(view, at->event_x, at->event_y, at->time);
      return true;
    }
    case XCB_LEAVE_NOTIFY: {
      const auto* at = reinterpret_cast<const xcb_leave_notify_event_t*>(event);
      nest.time = at->time;
      // Somebody only looks at the next click.
      if (at->mode == XCB_NOTIFY_MODE_GRAB || !buttons.empty()) return true;
      if (under_view != nullptr && under_view->window == at->event) {
        point_at(nullptr, nullptr, 0, 0);
      }
      if (by_pointer && active != nullptr && active->window == at->event) {
        set_active(nullptr, false);
      }
      return true;
    }
    case XCB_BUTTON_PRESS:
    case XCB_BUTTON_RELEASE: {
      const auto* at = reinterpret_cast<const xcb_button_press_event_t*>(event);
      nest.time = at->time;
      if (View* view = view_of(at->event)) press(*at, view, type == XCB_BUTTON_PRESS);
      return true;
    }
    case XCB_KEY_PRESS:
    case XCB_KEY_RELEASE: {
      const auto* at = reinterpret_cast<const xcb_key_press_event_t*>(event);
      nest.time = at->time;
      const bool down = type == XCB_KEY_PRESS;
      // Programs repeat keys themselves.
      if (down ? !keys.insert(at->detail).second : keys.erase(at->detail) == 0) return true;
      if (down && active != nullptr) {
        set_x_property(active->window, "_NET_WM_USER_TIME", XCB_ATOM_CARDINAL, {at->time});
      }
      const uint32_t serial = nest.serial();
      to_client(keyboards, typed, [&](wl_resource* one) {
        wl_keyboard_send_key(
            one, serial, at->time, static_cast<uint32_t>(at->detail - 8),
            down ? WL_KEYBOARD_KEY_STATE_PRESSED : WL_KEYBOARD_KEY_STATE_RELEASED);
      });
      return true;
    }
    case XCB_FOCUS_IN:
    case XCB_FOCUS_OUT: {
      const auto* at = reinterpret_cast<const xcb_focus_in_event_t*>(event);
      View* view = view_of(at->event);
      if (view == nullptr || at->mode == XCB_NOTIFY_MODE_GRAB ||
          at->mode == XCB_NOTIFY_MODE_UNGRAB) {
        return true;
      }
      if (type == XCB_FOCUS_IN) {
        read_mods();
        set_active(view, at->detail == XCB_NOTIFY_DETAIL_POINTER);
      } else if (active == view) {
        while (Popup* menu = top_grab()) menu->dismiss();
        set_active(nullptr, false);
      }
      return true;
    }
    default:
      return false;
  }
}

void init_seat() {
  uint8_t first = 0;
  context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
  if (xkb_x11_setup_xkb_extension(nest.x, XKB_X11_MIN_MAJOR_XKB_VERSION,
                                  XKB_X11_MIN_MINOR_XKB_VERSION,
                                  XKB_X11_SETUP_XKB_EXTENSION_NO_FLAGS, nullptr, nullptr,
                                  &first, nullptr) != 0) {
    nest.xkb_event = first;
    device = xkb_x11_get_core_keyboard_device_id(nest.x);
    const uint16_t events = XCB_XKB_EVENT_TYPE_NEW_KEYBOARD_NOTIFY |
                            XCB_XKB_EVENT_TYPE_MAP_NOTIFY |
                            XCB_XKB_EVENT_TYPE_STATE_NOTIFY;
    const uint16_t parts = XCB_XKB_MAP_PART_KEY_TYPES | XCB_XKB_MAP_PART_KEY_SYMS |
                           XCB_XKB_MAP_PART_MODIFIER_MAP;
    xcb_xkb_select_events(nest.x, static_cast<uint16_t>(device), events, 0, events, parts,
                          parts, nullptr);
    // A key that is held down must not look like it was let go in between.
    xcb_xkb_per_client_flags_unchecked(
        nest.x, static_cast<uint16_t>(device),
        XCB_XKB_PER_CLIENT_FLAG_DETECTABLE_AUTO_REPEAT,
        XCB_XKB_PER_CLIENT_FLAG_DETECTABLE_AUTO_REPEAT, 0, 0, 0);
    auto* controls = xcb_xkb_get_controls_reply(
        nest.x, xcb_xkb_get_controls(nest.x, static_cast<uint16_t>(device)), nullptr);
    if (controls != nullptr && controls->repeatInterval > 0) {
      repeat_rate = std::max(1, 1000 / controls->repeatInterval);
      repeat_delay = controls->repeatDelay;
    }
    free(controls);
    read_mods();
  }
  read_keymap();
  wl_global_create(nest.display, &wl_seat_interface, 8, nullptr,
                   [](wl_client* client, void*, uint32_t version, uint32_t id) {
                     wl_resource* made = wl_resource_create(
                         client, &wl_seat_interface, static_cast<int>(version), id);
                     wl_resource_set_implementation(made, &seat_requests, nullptr, nullptr);
                     wl_seat_send_capabilities(
                         made, WL_SEAT_CAPABILITY_POINTER | WL_SEAT_CAPABILITY_KEYBOARD);
                     if (version >= WL_SEAT_NAME_SINCE_VERSION) {
                       wl_seat_send_name(made, "seat0");
                     }
                   });
}
