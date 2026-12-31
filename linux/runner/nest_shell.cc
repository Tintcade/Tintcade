#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <set>

#include <xcb/sync.h>

#include "nest.h"
#include "xdg-decoration-unstable-v1-server.h"
#include "xdg-shell-server.h"

namespace {

std::vector<Popup*> grabbing;  // The newest is last.
std::set<Toplevel*> toplevels;  // Also the ones without a window yet.

// Whether new windows are to come into the overlay, which then takes each one
// before the desktop sees it.
bool into_overlay = std::getenv("TINTCADE_OVERLAY_PROGRAM") != nullptr;

void set_text(xcb_window_t window, const char* name, const char* type,
              const std::string& text) {
  xcb_change_property(nest.x, XCB_PROP_MODE_REPLACE, window, nest.atom(name),
                      nest.atom(type), 8, static_cast<uint32_t>(text.size()),
                      text.data());
}

bool server_draws_frame(const Toplevel& top) {
  return top.decoration != nullptr &&
         wl_resource_get_user_data(top.decoration) == &top;
}

// Where the visible part of a window is on the screen, in its pixels.
bool place_of(const XdgSurface& xdg, int* x, int* y) {
  const View* view = xdg.toplevel != nullptr ? xdg.toplevel->view.get()
                     : xdg.popup != nullptr  ? xdg.popup->view.get()
                                             : nullptr;
  if (view == nullptr) return false;
  auto* reply = xcb_translate_coordinates_reply(
      nest.x,
      xcb_translate_coordinates(nest.x, view->window, nest.screen->root, 0, 0), nullptr);
  if (reply == nullptr) return false;
  const Box visible = xdg.visible();
  *x = reply->dst_x + nest.px(visible.x);
  *y = reply->dst_y + nest.px(visible.y);
  free(reply);
  return true;
}

}  // namespace

Popup* top_grab() { return grabbing.empty() ? nullptr : grabbing.back(); }

Box XdgSurface::visible() const {
  if (surface == nullptr) return {};
  const Box all{0, 0, surface->width, surface->height};
  if (!has_geometry || geometry.empty()) return all;
  Box out = geometry;
  out.x = std::max(0, out.x);
  out.y = std::max(0, out.y);
  out.w = std::min(geometry.x + geometry.w, all.w) - out.x;
  out.h = std::min(geometry.y + geometry.h, all.h) - out.y;
  return out.empty() ? all : out;
}

void XdgSurface::configure() {
  sent = nest.serial();
  xdg_surface_send_configure(resource, sent);
}

void XdgSurface::unmap() {
  for (Popup* one : std::vector<Popup*>(popups)) one->dismiss();
  if (toplevel != nullptr) toplevel->view.reset();
  if (popup != nullptr) {
    popup->view.reset();
    grabbing.erase(std::remove(grabbing.begin(), grabbing.end(), popup), grabbing.end());
    seat_popups_changed();
  }
  initial = false;
}

void XdgSurface::committed() {
  if (surface == nullptr || (toplevel == nullptr && popup == nullptr)) return;
  if (has_geometry) geometry = next_geometry;
  if (toplevel != nullptr) {
    Toplevel& top = *toplevel;
    top.min_width = top.next_min_width;
    top.min_height = top.next_min_height;
    top.max_width = top.next_max_width;
    top.max_height = top.next_max_height;
  }
  if (!surface->mapped()) {
    if ((toplevel != nullptr && toplevel->view != nullptr) ||
        (popup != nullptr && popup->view != nullptr)) {
      unmap();
      return;
    }
    if (initial) return;
    initial = true;
    if (toplevel != nullptr) {
      if (wl_resource_get_version(toplevel->resource) >=
          XDG_TOPLEVEL_WM_CAPABILITIES_SINCE_VERSION) {
        wl_array can{};
        wl_array_init(&can);
        for (uint32_t i = 1; i <= 4; ++i) {
          *static_cast<uint32_t*>(wl_array_add(&can, sizeof(uint32_t))) = i;
        }
        xdg_toplevel_send_wm_capabilities(toplevel->resource, &can);
        wl_array_release(&can);
      }
      toplevel->send_size();
    } else {
      popup->find_place();
      xdg_popup_send_configure(popup->resource, popup->place.x, popup->place.y,
                               popup->place.w, popup->place.h);
      configure();
    }
    return;
  }
  const int width = nest.px(surface->width), height = nest.px(surface->height);
  if (popup != nullptr) {
    int x = 0, y = 0;
    popup->origin(&x, &y);
    if (popup->view == nullptr) {
      popup->view = std::make_unique<View>(surface, this, x, y, width, height, true);
      popup->view->outline();
      set_x_property(popup->view->window, "_NET_WM_WINDOW_TYPE", XCB_ATOM_ATOM,
                     {nest.atom("_NET_WM_WINDOW_TYPE_POPUP_MENU")});
      xcb_map_window(nest.x, popup->view->window);
      if (popup->grabs) {
        grabbing.push_back(popup);
        seat_popups_changed();
      }
    } else {
      const uint32_t values[] = {static_cast<uint32_t>(x), static_cast<uint32_t>(y),
                                 static_cast<uint32_t>(std::max(1, width)),
                                 static_cast<uint32_t>(std::max(1, height))};
      xcb_configure_window(nest.x, popup->view->window,
                           XCB_CONFIG_WINDOW_X | XCB_CONFIG_WINDOW_Y |
                               XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT,
                           values);
      popup->view->resized(std::max(1, width), std::max(1, height));
      popup->view->outline();
    }
    return;
  }
  Toplevel& top = *toplevel;
  if (top.view == nullptr) {
    top.map();
    return;
  }
  top.view->outline();
  top.write_extents();
  top.write_hints();
  if (sent != acked) return;
  if (top.wants_configure) {
    top.send_size();
    return;
  }
  const int slack = static_cast<int>(std::ceil(nest.scale));
  if (top.maximized || top.fullscreen ||
      (std::abs(width - top.view->width) < slack &&
       std::abs(height - top.view->height) < slack)) {
    top.wished_width = top.wished_height = 0;
    return;
  }
  if (width == top.wished_width && height == top.wished_height) return;
  top.wished_width = width;
  top.wished_height = height;
  const uint32_t values[] = {static_cast<uint32_t>(std::max(1, width)),
                             static_cast<uint32_t>(std::max(1, height))};
  xcb_configure_window(nest.x, top.view->window,
                       XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT, values);
}

// ---- Toplevel windows

void Toplevel::write_title() {
  if (view == nullptr) return;
  set_text(view->window, "_NET_WM_NAME", "UTF8_STRING", title);
  set_text(view->window, "WM_NAME", "UTF8_STRING", title);
}

void Toplevel::write_extents() {
  const Box visible = xdg->visible();
  const Surface& s = *xdg->surface;
  const Box next{nest.px(visible.x), nest.px(visible.y),
                 nest.px(s.width - visible.x - visible.w),
                 nest.px(s.height - visible.y - visible.h)};
  if (next == extents) return;
  extents = next;
  set_x_property(view->window, "_GTK_FRAME_EXTENTS", XCB_ATOM_CARDINAL,
                 {static_cast<uint32_t>(next.x), static_cast<uint32_t>(next.w),
                  static_cast<uint32_t>(next.y), static_cast<uint32_t>(next.h)});
}

void Toplevel::write_hints() {
  // PMinSize, PMaxSize
  std::vector<uint32_t> size(18, 0);
  const auto full = [](int value, int edges) {
    return static_cast<uint32_t>(nest.px(value) + edges);
  };
  const int across = extents.x + extents.w, down = extents.y + extents.h;
  if (min_width > 0 || min_height > 0) {
    size[0] |= 1u << 4;
    size[5] = full(std::max(1, min_width), across);
    size[6] = full(std::max(1, min_height), down);
  }
  if (max_width > 0 || max_height > 0) {
    size[0] |= 1u << 5;
    size[7] = max_width > 0 ? full(max_width, across) : 32767;
    size[8] = max_height > 0 ? full(max_height, down) : 32767;
  }
  static std::map<xcb_window_t, std::vector<uint32_t>> known;
  auto& last = known[view->window];
  if (last == size) return;
  last = size;
  set_x_property(view->window, "WM_NORMAL_HINTS", XCB_ATOM_WM_SIZE_HINTS, size);
}

void Toplevel::map() {
  const Surface& s = *xdg->surface;
  view = std::make_unique<View>(xdg->surface, xdg, 0, 0, nest.px(s.width),
                                nest.px(s.height), false);
  asked_width = view->width;
  asked_height = view->height;
  const xcb_window_t window = view->window;
  std::string named = app_id;
  if (named.empty()) named = nest.id.substr(0, nest.id.rfind(".desktop"));
  std::string both = named;
  both.push_back('\0');
  both += named;
  both.push_back('\0');
  set_text(window, "WM_CLASS", "STRING", both);
  // So the overlay finds it again, whatever it calls itself.
  set_text(window, "_TINTCADE_PROGRAM", "UTF8_STRING", nest.id);
  set_x_property(window, "WM_PROTOCOLS", XCB_ATOM_ATOM,
                 {nest.atom("WM_DELETE_WINDOW"), nest.atom("_NET_WM_SYNC_REQUEST")});
  if (counter == 0) {
    counter = xcb_generate_id(nest.x);
    xcb_sync_create_counter(nest.x, counter, {0, 0});
  }
  set_x_property(window, "_NET_WM_SYNC_REQUEST_COUNTER", XCB_ATOM_CARDINAL, {counter});
  set_x_property(window, "_NET_WM_PID", XCB_ATOM_CARDINAL,
                 {static_cast<uint32_t>(getpid())});
  // It takes the keyboard, and starts as a normal window.
  set_x_property(window, "WM_HINTS", XCB_ATOM_WM_HINTS, {3, 1, 1, 0, 0, 0, 0, 0, 0});
  set_x_property(window, "_MOTIF_WM_HINTS", nest.atom("_MOTIF_WM_HINTS"),
                 {2, 0, server_draws_frame(*this) ? 1u : 0u, 0, 0});
  set_x_property(window, "XdndAware", XCB_ATOM_ATOM, {5});
  if (parent != nullptr && parent->view != nullptr) {
    set_x_property(window, "WM_TRANSIENT_FOR", XCB_ATOM_WINDOW, {parent->view->window});
    set_x_property(window, "_NET_WM_WINDOW_TYPE", XCB_ATOM_ATOM,
                   {nest.atom("_NET_WM_WINDOW_TYPE_DIALOG")});
  } else {
    set_x_property(window, "_NET_WM_WINDOW_TYPE", XCB_ATOM_ATOM,
                   {nest.atom("_NET_WM_WINDOW_TYPE_NORMAL")});
  }
  std::vector<uint32_t> states;
  if (maximized) {
    states = {nest.atom("_NET_WM_STATE_MAXIMIZED_VERT"),
              nest.atom("_NET_WM_STATE_MAXIMIZED_HORZ")};
  }
  if (fullscreen) states.push_back(nest.atom("_NET_WM_STATE_FULLSCREEN"));
  if (!states.empty()) set_x_property(window, "_NET_WM_STATE", XCB_ATOM_ATOM, states);
  // The first window answers the click that started the program.
  static bool answered = false;
  const char* click = std::getenv("DESKTOP_STARTUP_ID");
  if (click == nullptr) click = std::getenv("XDG_ACTIVATION_TOKEN");
  if (!answered && click != nullptr && *click != '\0') {
    set_text(window, "_NET_STARTUP_ID", "UTF8_STRING", click);
  }
  answered = true;
  extents = Box();
  write_title();
  write_extents();
  write_hints();
  view->outline();
  if (!into_overlay && !nest.id.empty()) {
    // It can also be called back later.
    auto* wanted = xcb_get_property_reply(
        nest.x,
        xcb_get_property(nest.x, 0, nest.screen->root, nest.atom("_TINTCADE_OPENS"),
                         XCB_ATOM_ANY, 0, 256),
        nullptr);
    if (wanted != nullptr) {
      into_overlay =
          nest.id == std::string(static_cast<char*>(xcb_get_property_value(wanted)),
                                 static_cast<size_t>(xcb_get_property_value_length(wanted)));
    }
    free(wanted);
  }
  if (!into_overlay) {
    show();
    return;
  }
  unseen = wl_event_loop_add_timer(
      nest.loop,
      [](void* data) {
        // Nobody takes it.
        into_overlay = false;
        static_cast<Toplevel*>(data)->show();
        return 0;
      },
      this);
  wl_event_source_timer_update(unseen, 400);
}

void Toplevel::drawn() {
  if (!resizing && !late) return;
  const Surface& s = *xdg->surface;
  const bool fits =
      nest.px(s.width) == view->width && nest.px(s.height) == view->height;
  // Some programs only have certain sizes.
  const bool answered = resize_sent != 0 && !wants_configure &&
                        static_cast<int32_t>(xdg->acked - resize_sent) >= 0;
  if (!fits && !answered) return;
  resize_sent = 0;
  if (late) view->damage = {0, 0, view->width, view->height};
  late = false;
  if (resizing) xcb_sync_set_counter(nest.x, counter, {size_high, size_low});
  resizing = false;
}

void Toplevel::show() {
  if (unseen != nullptr) wl_event_source_remove(unseen);
  unseen = nullptr;
  if (view != nullptr) xcb_map_window(nest.x, view->window);
}

void Toplevel::read_states() {
  const std::vector<uint32_t> all = x_property(view->window, "_NET_WM_STATE");
  const auto has = [&](const char* name) {
    return std::find(all.begin(), all.end(), nest.atom(name)) != all.end();
  };
  const bool now_maximized =
      has("_NET_WM_STATE_MAXIMIZED_VERT") && has("_NET_WM_STATE_MAXIMIZED_HORZ");
  const bool now_fullscreen = has("_NET_WM_STATE_FULLSCREEN");
  const bool now_focused = has("_NET_WM_STATE_FOCUSED");
  if (now_maximized == maximized && now_fullscreen == fullscreen &&
      now_focused == focused) {
    return;
  }
  maximized = now_maximized;
  fullscreen = now_fullscreen;
  focused = now_focused;
  send_soon();
}

Toplevel::~Toplevel() {
  if (soon != nullptr) wl_event_source_remove(soon);
  if (unseen != nullptr) wl_event_source_remove(unseen);
  if (counter != 0) xcb_sync_destroy_counter(nest.x, counter);
}

void Toplevel::send_soon() {
  if (soon != nullptr) return;
  soon = wl_event_loop_add_idle(
      nest.loop,
      [](void* data) {
        auto* top = static_cast<Toplevel*>(data);
        top->soon = nullptr;
        if (top->xdg != nullptr && top->xdg->surface != nullptr) top->send_size();
      },
      this);
}

void Toplevel::send_size() {
  // One at a time: a window that is dragged larger changes faster than it draws.
  if (view != nullptr && xdg->sent != xdg->acked) {
    wants_configure = true;
    return;
  }
  wants_configure = false;
  int width = 0, height = 0;
  if (view != nullptr) {
    // Nothing is around it then.
    const bool filled = maximized || fullscreen;
    width = asked_width - (filled ? 0 : extents.x + extents.w);
    height = asked_height - (filled ? 0 : extents.y + extents.h);
    width = std::max(1, static_cast<int>(std::lround(width / nest.scale)));
    height = std::max(1, static_cast<int>(std::lround(height / nest.scale)));
  }
  wl_array states{};
  wl_array_init(&states);
  const auto add = [&](uint32_t state) {
    *static_cast<uint32_t*>(wl_array_add(&states, sizeof(uint32_t))) = state;
  };
  if (maximized) add(XDG_TOPLEVEL_STATE_MAXIMIZED);
  if (fullscreen) add(XDG_TOPLEVEL_STATE_FULLSCREEN);
  if (focused) add(XDG_TOPLEVEL_STATE_ACTIVATED);
  xdg_toplevel_send_configure(resource, width, height, &states);
  wl_array_release(&states);
  if (decoration != nullptr) {
    zxdg_toplevel_decoration_v1_send_configure(
        decoration, server_draws_frame(*this)
                        ? ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE
                        : ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE);
  }
  xdg->configure();
  if (resizing || late) resize_sent = xdg->sent;
}

void Toplevel::ask_state(bool on, const char* first, const char* second) {
  if (view == nullptr) {
    bool& state = second != nullptr ? maximized : fullscreen;
    state = on;
    if (xdg->initial) send_size();
    return;
  }
  x_message(view->window, "_NET_WM_STATE",
            {on ? 1u : 0u, nest.atom(first), second != nullptr ? nest.atom(second) : 0, 1});
  // It waits for an answer, also when nothing changes.
  send_size();
}

namespace {

void move_or_resize(Toplevel* top, uint32_t how) {
  if (top->view == nullptr || !seat_pressed()) return;
  auto* at = xcb_query_pointer_reply(
      nest.x, xcb_query_pointer(nest.x, nest.screen->root), nullptr);
  if (at == nullptr) return;
  xcb_ungrab_pointer(nest.x, nest.time);
  x_message(top->view->window, "_NET_WM_MOVERESIZE",
            {static_cast<uint32_t>(at->root_x), static_cast<uint32_t>(at->root_y), how, 1,
             1});
  free(at);
  seat_hand_over();
}

const struct xdg_toplevel_interface toplevel_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, wl_resource* parent) {
      auto* top = from<Toplevel>(resource);
      top->parent = parent != nullptr ? from<Toplevel>(parent) : nullptr;
      if (top->view != nullptr && top->parent != nullptr && top->parent->view != nullptr) {
        set_x_property(top->view->window, "WM_TRANSIENT_FOR", XCB_ATOM_WINDOW,
                       {top->parent->view->window});
      }
    },
    [](wl_client*, wl_resource* resource, const char* title) {
      auto* top = from<Toplevel>(resource);
      if (top->title == title) return;
      top->title = title;
      top->write_title();
    },
    [](wl_client*, wl_resource* resource, const char* id) {
      from<Toplevel>(resource)->app_id = id;
    },
    [](wl_client*, wl_resource* resource, wl_resource*, uint32_t, int32_t x, int32_t y) {
      auto* top = from<Toplevel>(resource);
      int left = 0, up = 0;
      if (top->view == nullptr || !place_of(*top->xdg, &left, &up)) return;
      xcb_ungrab_pointer(nest.x, nest.time);
      x_message(top->view->window, "_GTK_SHOW_WINDOW_MENU",
                {0, static_cast<uint32_t>(left + nest.px(x)),
                 static_cast<uint32_t>(up + nest.px(y))});
      seat_hand_over();
    },
    [](wl_client*, wl_resource* resource, wl_resource*, uint32_t) {
      move_or_resize(from<Toplevel>(resource), 8);
    },
    [](wl_client*, wl_resource* resource, wl_resource*, uint32_t, uint32_t edge) {
      static const std::map<uint32_t, uint32_t> kEdges = {{1, 1}, {2, 5}, {4, 7}, {5, 0},
                                                          {6, 6}, {8, 3}, {9, 2}, {10, 4}};
      const auto found = kEdges.find(edge);
      if (found != kEdges.end()) move_or_resize(from<Toplevel>(resource), found->second);
    },
    [](wl_client*, wl_resource* resource, int32_t width, int32_t height) {
      auto* top = from<Toplevel>(resource);
      top->next_max_width = std::max(0, width);
      top->next_max_height = std::max(0, height);
    },
    [](wl_client*, wl_resource* resource, int32_t width, int32_t height) {
      auto* top = from<Toplevel>(resource);
      top->next_min_width = std::max(0, width);
      top->next_min_height = std::max(0, height);
    },
    [](wl_client*, wl_resource* resource) {
      from<Toplevel>(resource)->ask_state(true, "_NET_WM_STATE_MAXIMIZED_VERT",
                                          "_NET_WM_STATE_MAXIMIZED_HORZ");
    },
    [](wl_client*, wl_resource* resource) {
      from<Toplevel>(resource)->ask_state(false, "_NET_WM_STATE_MAXIMIZED_VERT",
                                          "_NET_WM_STATE_MAXIMIZED_HORZ");
    },
    [](wl_client*, wl_resource* resource, wl_resource*) {
      from<Toplevel>(resource)->ask_state(true, "_NET_WM_STATE_FULLSCREEN", nullptr);
    },
    [](wl_client*, wl_resource* resource) {
      from<Toplevel>(resource)->ask_state(false, "_NET_WM_STATE_FULLSCREEN", nullptr);
    },
    [](wl_client*, wl_resource* resource) {
      auto* top = from<Toplevel>(resource);
      if (top->view != nullptr) x_message(top->view->window, "WM_CHANGE_STATE", {3});
    },
};

// ---- Menus

const struct xdg_popup_interface popup_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, wl_resource*, uint32_t) {
      from<Popup>(resource)->grabs = true;
    },
    [](wl_client*, wl_resource* resource, wl_resource* positioner, uint32_t token) {
      auto* popup = from<Popup>(resource);
      popup->positioner = *from<Positioner>(positioner);
      popup->find_place();
      xdg_popup_send_repositioned(resource, token);
      xdg_popup_send_configure(resource, popup->place.x, popup->place.y, popup->place.w,
                               popup->place.h);
      popup->xdg->configure();
    },
};

const struct xdg_positioner_interface positioner_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, int32_t width, int32_t height) {
      auto* p = from<Positioner>(resource);
      p->width = width;
      p->height = height;
    },
    [](wl_client*, wl_resource* resource, int32_t x, int32_t y, int32_t w, int32_t h) {
      from<Positioner>(resource)->anchor_rect = {x, y, w, h};
    },
    [](wl_client*, wl_resource* resource, uint32_t anchor) {
      from<Positioner>(resource)->anchor = anchor;
    },
    [](wl_client*, wl_resource* resource, uint32_t gravity) {
      from<Positioner>(resource)->gravity = gravity;
    },
    [](wl_client*, wl_resource* resource, uint32_t constraint) {
      from<Positioner>(resource)->constraint = constraint;
    },
    [](wl_client*, wl_resource* resource, int32_t x, int32_t y) {
      auto* p = from<Positioner>(resource);
      p->offset_x = x;
      p->offset_y = y;
    },
    [](wl_client*, wl_resource*) {},
    [](wl_client*, wl_resource*, int32_t, int32_t) {},
    [](wl_client*, wl_resource*, uint32_t) {},
};

const struct xdg_surface_interface xdg_surface_requests = {
    destroy_resource,
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      auto* xdg = from<XdgSurface>(resource);
      if (xdg->surface == nullptr || xdg->toplevel != nullptr || xdg->popup != nullptr) {
        wl_resource_post_error(resource, XDG_SURFACE_ERROR_ALREADY_CONSTRUCTED,
                               "has a role");
        return;
      }
      auto* top = new Toplevel();
      toplevels.insert(top);
      top->xdg = xdg;
      xdg->toplevel = top;
      xdg->surface->role = Role::toplevel;
      top->resource = wl_resource_create(client, &xdg_toplevel_interface,
                                         wl_resource_get_version(resource), id);
      wl_resource_set_implementation(
          top->resource, &toplevel_requests, top, [](wl_resource* gone) {
            auto* top = from<Toplevel>(gone);
            toplevels.erase(top);
            for (Toplevel* other : toplevels) {
              if (other->parent == top) other->parent = nullptr;
            }
            if (top->xdg != nullptr) {
              top->xdg->unmap();
              top->xdg->toplevel = nullptr;
            }
            if (top->decoration != nullptr) {
              wl_resource_set_user_data(top->decoration, nullptr);
            }
            delete top;
          });
    },
    [](wl_client* client, wl_resource* resource, uint32_t id, wl_resource* parent,
       wl_resource* positioner) {
      auto* xdg = from<XdgSurface>(resource);
      if (xdg->surface == nullptr || xdg->toplevel != nullptr || xdg->popup != nullptr) {
        wl_resource_post_error(resource, XDG_SURFACE_ERROR_ALREADY_CONSTRUCTED,
                               "has a role");
        return;
      }
      auto* popup = new Popup();
      popup->xdg = xdg;
      popup->parent = parent != nullptr ? from<XdgSurface>(parent) : nullptr;
      popup->positioner = *from<Positioner>(positioner);
      if (popup->parent != nullptr) popup->parent->popups.push_back(popup);
      xdg->popup = popup;
      xdg->surface->role = Role::popup;
      popup->resource = wl_resource_create(client, &xdg_popup_interface,
                                           wl_resource_get_version(resource), id);
      wl_resource_set_implementation(
          popup->resource, &popup_requests, popup, [](wl_resource* gone) {
            auto* popup = from<Popup>(gone);
            if (popup->xdg != nullptr) {
              popup->xdg->unmap();
              popup->xdg->popup = nullptr;
            }
            grabbing.erase(std::remove(grabbing.begin(), grabbing.end(), popup),
                           grabbing.end());
            if (popup->parent != nullptr) {
              auto& all = popup->parent->popups;
              all.erase(std::remove(all.begin(), all.end(), popup), all.end());
            }
            delete popup;
            seat_popups_changed();
          });
    },
    [](wl_client*, wl_resource* resource, int32_t x, int32_t y, int32_t w, int32_t h) {
      auto* xdg = from<XdgSurface>(resource);
      xdg->has_geometry = true;
      xdg->next_geometry = {x, y, w, h};
    },
    [](wl_client*, wl_resource* resource, uint32_t serial) {
      from<XdgSurface>(resource)->acked = serial;
    },
};

const struct xdg_wm_base_interface base_requests = {
    destroy_resource,
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      wl_resource* made = wl_resource_create(client, &xdg_positioner_interface,
                                             wl_resource_get_version(resource), id);
      wl_resource_set_implementation(
          made, &positioner_requests, new Positioner(),
          [](wl_resource* gone) { delete from<Positioner>(gone); });
    },
    [](wl_client* client, wl_resource* resource, uint32_t id, wl_resource* of) {
      auto* surface = from<Surface>(of);
      if (surface->xdg != nullptr || surface->role == Role::sub ||
          surface->role == Role::cursor || surface->role == Role::drag) {
        wl_resource_post_error(resource, XDG_WM_BASE_ERROR_ROLE, "has another role");
        return;
      }
      auto* xdg = new XdgSurface();
      xdg->surface = surface;
      surface->xdg = xdg;
      xdg->resource = wl_resource_create(client, &xdg_surface_interface,
                                         wl_resource_get_version(resource), id);
      wl_resource_set_implementation(
          xdg->resource, &xdg_surface_requests, xdg, [](wl_resource* gone) {
            auto* xdg = from<XdgSurface>(gone);
            xdg->unmap();
            for (Popup* one : xdg->popups) one->parent = nullptr;
            if (xdg->toplevel != nullptr) xdg->toplevel->xdg = nullptr;
            if (xdg->popup != nullptr) xdg->popup->xdg = nullptr;
            if (xdg->surface != nullptr) xdg->surface->xdg = nullptr;
            delete xdg;
          });
    },
    [](wl_client*, wl_resource*, uint32_t) {},
};

const struct zxdg_toplevel_decoration_v1_interface decoration_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, uint32_t mode) {
      auto* top = from<Toplevel>(resource);
      if (top == nullptr || mode != ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE) return;
      // It wants to draw its own.
      top->decoration = nullptr;
      wl_resource_set_user_data(resource, nullptr);
      zxdg_toplevel_decoration_v1_send_configure(resource, mode);
      if (top->view != nullptr) {
        set_x_property(top->view->window, "_MOTIF_WM_HINTS", nest.atom("_MOTIF_WM_HINTS"),
                       {2, 0, 0, 0, 0});
      }
      if (top->xdg != nullptr && top->xdg->initial) top->send_size();
    },
    [](wl_client*, wl_resource*) {},
};

const struct zxdg_decoration_manager_v1_interface decorations_requests = {
    destroy_resource,
    [](wl_client* client, wl_resource*, uint32_t id, wl_resource* of) {
      auto* top = from<Toplevel>(of);
      wl_resource* made =
          wl_resource_create(client, &zxdg_toplevel_decoration_v1_interface, 1, id);
      wl_resource_set_implementation(
          made, &decoration_requests, top, [](wl_resource* gone) {
            if (auto* top = from<Toplevel>(gone)) top->decoration = nullptr;
          });
      top->decoration = made;
      if (top->xdg != nullptr && top->xdg->initial) top->send_size();
    },
};

}  // namespace

// Where the program wants it, moved to where there is room.
Box Positioner::place(const Box& room) const {
  enum { kTop = 1, kBottom = 2, kLeft = 4, kRight = 8 };
  static const uint32_t kSides[] = {0,
                                    kTop,
                                    kBottom,
                                    kLeft,
                                    kRight,
                                    kTop | kLeft,
                                    kBottom | kLeft,
                                    kTop | kRight,
                                    kBottom | kRight};
  const auto at = [&](uint32_t anchor, uint32_t gravity, int dx, int dy) {
    Box out{anchor_rect.x + anchor_rect.w / 2, anchor_rect.y + anchor_rect.h / 2, width,
            height};
    if ((anchor & kLeft) != 0) out.x = anchor_rect.x;
    if ((anchor & kRight) != 0) out.x = anchor_rect.x + anchor_rect.w;
    if ((anchor & kTop) != 0) out.y = anchor_rect.y;
    if ((anchor & kBottom) != 0) out.y = anchor_rect.y + anchor_rect.h;
    if ((gravity & kLeft) != 0) {
      out.x -= width;
    } else if ((gravity & kRight) == 0) {
      out.x -= width / 2;
    }
    if ((gravity & kTop) != 0) {
      out.y -= height;
    } else if ((gravity & kBottom) == 0) {
      out.y -= height / 2;
    }
    out.x += dx;
    out.y += dy;
    return out;
  };
  const auto flip = [](uint32_t sides, uint32_t pair) {
    return (sides & pair) != 0 ? sides ^ pair : sides;
  };
  const uint32_t a = kSides[anchor < 9 ? anchor : 0], g = kSides[gravity < 9 ? gravity : 0];
  Box out = at(a, g, offset_x, offset_y);
  const int right = room.x + room.w, bottom = room.y + room.h;
  const auto wide_ok = [&](const Box& b) { return b.x >= room.x && b.x + b.w <= right; };
  const auto high_ok = [&](const Box& b) { return b.y >= room.y && b.y + b.h <= bottom; };
  if (!wide_ok(out)) {
    const uint32_t pair = kLeft | kRight;
    const Box other = at(flip(a, pair), flip(g, pair), -offset_x, offset_y);
    if ((constraint & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_FLIP_X) != 0 && wide_ok(other)) {
      out.x = other.x;
    } else if ((constraint & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_X) != 0) {
      out.x = std::max(room.x, std::min(out.x, right - out.w));
    }
    if (!wide_ok(out) &&
        (constraint & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_RESIZE_X) != 0) {
      const int left = std::max(out.x, room.x);
      const int end = std::min(out.x + out.w, right);
      if (end > left) {
        out.x = left;
        out.w = end - left;
      }
    }
  }
  if (!high_ok(out)) {
    const uint32_t pair = kTop | kBottom;
    const Box other = at(flip(a, pair), flip(g, pair), offset_x, -offset_y);
    if ((constraint & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_FLIP_Y) != 0 && high_ok(other)) {
      out.y = other.y;
    } else if ((constraint & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_Y) != 0) {
      out.y = std::max(room.y, std::min(out.y, bottom - out.h));
    }
    if (!high_ok(out) &&
        (constraint & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_RESIZE_Y) != 0) {
      const int top = std::max(out.y, room.y);
      const int end = std::min(out.y + out.h, bottom);
      if (end > top) {
        out.y = top;
        out.h = end - top;
      }
    }
  }
  return out;
}

void Popup::find_place() {
  Box room{-(1 << 20), -(1 << 20), 1 << 21, 1 << 21};
  int x = 0, y = 0;
  if (parent != nullptr && place_of(*parent, &x, &y)) {
    room.x = -static_cast<int>(x / nest.scale);
    room.y = -static_cast<int>(y / nest.scale);
    room.w = static_cast<int>(nest.screen->width_in_pixels / nest.scale);
    room.h = static_cast<int>(nest.screen->height_in_pixels / nest.scale);
  }
  place = positioner.place(room);
}

void Popup::origin(int* x, int* y) const {
  if (parent != nullptr) place_of(*parent, x, y);
  const Box visible = xdg->visible();
  *x += nest.px(place.x) - nest.px(visible.x);
  *y += nest.px(place.y) - nest.px(visible.y);
}

void Popup::dismiss() {
  if (xdg != nullptr) {
    for (Popup* one : std::vector<Popup*>(xdg->popups)) one->dismiss();
  }
  grabbing.erase(std::remove(grabbing.begin(), grabbing.end(), this), grabbing.end());
  view.reset();
  xdg_popup_send_popup_done(resource);
  seat_popups_changed();
}

bool handle_shell(const xcb_generic_event_t* event) {
  const auto top_of = [](xcb_window_t window) -> Toplevel* {
    const auto found = nest.views.find(window);
    if (found == nest.views.end() || found->second->xdg == nullptr) return nullptr;
    return found->second->xdg->toplevel;
  };
  switch (event->response_type & 0x7f) {
    case XCB_CONFIGURE_NOTIFY: {
      const auto* now = reinterpret_cast<const xcb_configure_notify_event_t*>(event);
      Toplevel* top = top_of(now->window);
      if (top == nullptr) return false;
      if (now->width == top->view->width && now->height == top->view->height) {
        top->drawn();
        return true;
      }
      top->late = true;
      top->resize_sent = 0;
      top->view->outline();
      // Its next picture must not wait for the last one to be seen.
      top->view->wake();
      top->view->resized(now->width, now->height);
      top->asked_width = now->width;
      top->asked_height = now->height;
      const Surface& s = *top->xdg->surface;
      if (nest.px(s.width) != now->width || nest.px(s.height) != now->height) {
        top->send_soon();
      }
      return true;
    }
    case XCB_REPARENT_NOTIFY: {
      const auto* now = reinterpret_cast<const xcb_reparent_notify_event_t*>(event);
      Toplevel* top = top_of(now->window);
      if (top == nullptr) return false;
      // The desktop only takes windows that are shown.
      if (now->parent == nest.screen->root) {
        into_overlay = false;
      } else if (!top->shown) {
        into_overlay = true;
        if (top->unseen != nullptr) top->show();
      }
      return true;
    }
    case XCB_MAP_NOTIFY:
    case XCB_UNMAP_NOTIFY: {
      const auto* now = reinterpret_cast<const xcb_map_notify_event_t*>(event);
      Toplevel* top = top_of(now->window);
      if (top != nullptr) top->shown = (event->response_type & 0x7f) == XCB_MAP_NOTIFY;
      return top != nullptr;
    }
    case XCB_PROPERTY_NOTIFY: {
      const auto* changed = reinterpret_cast<const xcb_property_notify_event_t*>(event);
      Toplevel* top = top_of(changed->window);
      if (top == nullptr || changed->atom != nest.atom("_NET_WM_STATE")) return false;
      top->read_states();
      return true;
    }
    case XCB_CLIENT_MESSAGE: {
      const auto* message = reinterpret_cast<const xcb_client_message_event_t*>(event);
      Toplevel* top = top_of(message->window);
      if (top != nullptr && message->type == nest.atom("WM_PROTOCOLS") &&
          message->data.data32[0] == nest.atom("_NET_WM_SYNC_REQUEST")) {
        top->size_low = message->data.data32[2];
        top->size_high = static_cast<int32_t>(message->data.data32[3]);
        top->resizing = true;
        top->resize_sent = 0;
        return true;
      }
      if (top == nullptr || message->type != nest.atom("WM_PROTOCOLS") ||
          message->data.data32[0] != nest.atom("WM_DELETE_WINDOW")) {
        return false;
      }
      xdg_toplevel_send_close(top->resource);
      return true;
    }
    default:
      return false;
  }
}

void init_shell() {
  wl_global_create(nest.display, &xdg_wm_base_interface, 5, nullptr,
                   [](wl_client* client, void*, uint32_t version, uint32_t id) {
                     wl_resource* made = wl_resource_create(
                         client, &xdg_wm_base_interface, static_cast<int>(version), id);
                     wl_resource_set_implementation(made, &base_requests, nullptr, nullptr);
                   });
  wl_global_create(nest.display, &zxdg_decoration_manager_v1_interface, 1, nullptr,
                   [](wl_client* client, void*, uint32_t, uint32_t id) {
                     wl_resource* made = wl_resource_create(
                         client, &zxdg_decoration_manager_v1_interface, 1, id);
                     wl_resource_set_implementation(made, &decorations_requests, nullptr,
                                                    nullptr);
                   });
}
