#include "nest.h"

#include <signal.h>
#include <sys/prctl.h>
#include <sys/wait.h>
#include <unistd.h>
#include <xcb/present.h>
#include <xcb/shape.h>
#include <xcb/xfixes.h>
#include <xcb/xcb_event.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <set>

#include "fractional-scale-v1-server.h"
#include "viewporter-server.h"

Nest nest;

namespace {

// Callbacks that the program still waits for.
std::set<wl_resource*> live_callbacks;
wl_event_source* slow_timer = nullptr;
std::vector<wl_resource*> slow_callbacks;

pid_t child = 0;
int clients = 0;
bool running = true;
wl_event_source* end_timer = nullptr;

void answer(std::vector<wl_resource*>& callbacks) {
  std::vector<wl_resource*> all;
  all.swap(callbacks);
  for (wl_resource* callback : all) {
    if (live_callbacks.count(callback) == 0) continue;
    wl_callback_send_done(callback, now_ms());
    wl_resource_destroy(callback);
  }
}

struct Placed {
  Surface* surface;
  int x, y;
};

// All surfaces that show something, from the back to the front.
void collect(Surface* surface, int x, int y, std::vector<Placed>& out) {
  if (!surface->mapped()) return;
  for (Surface* one : surface->stack) {
    if (one == surface) {
      out.push_back({surface, x, y});
    } else {
      collect(one, x + one->x, y + one->y, out);
    }
  }
}

void unschedule(std::vector<Buffer*>& buffers) {
  std::vector<Buffer*> all;
  all.swap(buffers);
  for (Buffer* buffer : all) buffer->unlock();
}

xcb_render_transform_t transform_of(double sx, double sy, double x, double y) {
  const auto fixed = [](double v) {
    return static_cast<xcb_render_fixed_t>(std::lround(v * 65536));
  };
  xcb_render_transform_t t{};
  t.matrix11 = fixed(sx);
  t.matrix13 = fixed(x);
  t.matrix22 = fixed(sy);
  t.matrix23 = fixed(y);
  t.matrix33 = fixed(1);
  return t;
}

}  // namespace

uint32_t now_ms() {
  timespec time{};
  clock_gettime(CLOCK_MONOTONIC, &time);
  return static_cast<uint32_t>(time.tv_sec * 1000 + time.tv_nsec / 1000000);
}

void Box::add(const Box& other) {
  if (other.empty()) return;
  if (empty()) {
    *this = other;
    return;
  }
  const int right = std::max(x + w, other.x + other.w);
  const int bottom = std::max(y + h, other.y + other.h);
  x = std::min(x, other.x);
  y = std::min(y, other.y);
  w = right - x;
  h = bottom - y;
}

void Region::cut(const Box& b) {
  pixman_region32_t other;
  pixman_region32_init_rect(&other, b.x, b.y, b.w, b.h);
  pixman_region32_subtract(&region_, &region_, &other);
  pixman_region32_fini(&other);
}

bool Region::covers(const Box& b) const {
  pixman_box32_t box{b.x, b.y, b.x + b.w, b.y + b.h};
  return pixman_region32_contains_rectangle(const_cast<pixman_region32_t*>(&region_),
                                            &box) == PIXMAN_REGION_IN;
}

std::vector<Box> Region::boxes() const {
  int count = 0;
  const pixman_box32_t* all = pixman_region32_rectangles(
      const_cast<pixman_region32_t*>(&region_), &count);
  std::vector<Box> out;
  for (int i = 0; i < count; ++i) {
    out.push_back({all[i].x1, all[i].y1, all[i].x2 - all[i].x1, all[i].y2 - all[i].y1});
  }
  return out;
}

Pixmap::~Pixmap() {
  if (picture != XCB_NONE) xcb_render_free_picture(nest.x, picture);
  if (pixmap != XCB_NONE) xcb_free_pixmap(nest.x, pixmap);
}

xcb_atom_t Nest::atom(const std::string& name) {
  static std::map<std::string, xcb_atom_t> known;
  const auto found = known.find(name);
  if (found != known.end()) return found->second;
  xcb_intern_atom_reply_t* reply = xcb_intern_atom_reply(
      x, xcb_intern_atom(x, 0, static_cast<uint16_t>(name.size()), name.c_str()),
      nullptr);
  const xcb_atom_t atom = reply != nullptr ? reply->atom : XCB_ATOM_NONE;
  free(reply);
  known[name] = atom;
  return atom;
}

std::string Nest::atom_name(xcb_atom_t atom) {
  static std::map<xcb_atom_t, std::string> known;
  const auto found = known.find(atom);
  if (found != known.end()) return found->second;
  xcb_get_atom_name_reply_t* reply =
      xcb_get_atom_name_reply(x, xcb_get_atom_name(x, atom), nullptr);
  std::string name;
  if (reply != nullptr) {
    name.assign(xcb_get_atom_name_name(reply),
                static_cast<size_t>(xcb_get_atom_name_name_length(reply)));
  }
  free(reply);
  known[atom] = name;
  return name;
}

int Nest::px(double logical) const {
  return static_cast<int>(std::lround(logical * scale));
}

std::vector<uint32_t> x_property(xcb_window_t window, const std::string& name) {
  xcb_get_property_reply_t* reply = xcb_get_property_reply(
      nest.x,
      xcb_get_property(nest.x, 0, window, nest.atom(name), XCB_ATOM_ANY, 0, 1024),
      nullptr);
  std::vector<uint32_t> out;
  if (reply != nullptr && reply->format == 32) {
    const auto* values = static_cast<uint32_t*>(xcb_get_property_value(reply));
    out.assign(values, values + xcb_get_property_value_length(reply) / 4);
  }
  free(reply);
  return out;
}

void set_x_property(xcb_window_t window, const std::string& name, xcb_atom_t type,
                    const std::vector<uint32_t>& values) {
  xcb_change_property(nest.x, XCB_PROP_MODE_REPLACE, window, nest.atom(name), type, 32,
                      static_cast<uint32_t>(values.size()), values.data());
}

// To the window manager.
void x_message(xcb_window_t window, const std::string& type,
               const std::vector<uint32_t>& data) {
  xcb_client_message_event_t event{};
  event.response_type = XCB_CLIENT_MESSAGE;
  event.format = 32;
  event.window = window;
  event.type = nest.atom(type);
  std::copy(data.begin(), data.end(), event.data.data32);
  xcb_send_event(nest.x, 0, nest.screen->root,
                 XCB_EVENT_MASK_SUBSTRUCTURE_REDIRECT | XCB_EVENT_MASK_SUBSTRUCTURE_NOTIFY,
                 reinterpret_cast<const char*>(&event));
}

// ---- Windows

View::View(Surface* root, XdgSurface* xdg, int x, int y, int width, int height, bool menu)
    : root(root), xdg(xdg), width(std::max(1, width)), height(std::max(1, height)) {
  window = xcb_generate_id(nest.x);
  const uint32_t mask = XCB_CW_BACK_PIXEL | XCB_CW_BORDER_PIXEL | XCB_CW_BIT_GRAVITY |
                        XCB_CW_OVERRIDE_REDIRECT | XCB_CW_EVENT_MASK | XCB_CW_COLORMAP;
  const uint32_t values[] = {
      0,  // Nothing to see until it is drawn.
      0,
      XCB_GRAVITY_NORTH_WEST,
      menu ? 1u : 0u,
      XCB_EVENT_MASK_EXPOSURE | XCB_EVENT_MASK_STRUCTURE_NOTIFY |
          XCB_EVENT_MASK_PROPERTY_CHANGE | XCB_EVENT_MASK_FOCUS_CHANGE |
          XCB_EVENT_MASK_KEY_PRESS | XCB_EVENT_MASK_KEY_RELEASE |
          XCB_EVENT_MASK_BUTTON_PRESS | XCB_EVENT_MASK_BUTTON_RELEASE |
          XCB_EVENT_MASK_POINTER_MOTION | XCB_EVENT_MASK_ENTER_WINDOW |
          XCB_EVENT_MASK_LEAVE_WINDOW,
      nest.colormap};
  xcb_create_window(nest.x, 32, window, nest.screen->root, static_cast<int16_t>(x),
                    static_cast<int16_t>(y), static_cast<uint16_t>(this->width),
                    static_cast<uint16_t>(this->height), 0,
                    XCB_WINDOW_CLASS_INPUT_OUTPUT, nest.visual, mask, values);
  picture = xcb_generate_id(nest.x);
  xcb_render_create_picture(nest.x, picture, window, nest.argb, 0, nullptr);
  event_id = xcb_generate_id(nest.x);
  xcb_present_select_input(nest.x, event_id, window,
                           XCB_PRESENT_EVENT_MASK_COMPLETE_NOTIFY);
  damage = {0, 0, this->width, this->height};
  nest.views[window] = this;
  root->view = this;
}

View::~View() {
  if (nap != nullptr) wl_event_source_remove(nap);
  if (waiting && !asleep) xcb_discard_reply(nest.x, looked.sequence);
  answer(callbacks);
  unschedule(retired);
  nest.views.erase(window);
  seat_forget_view(this);
  if (root != nullptr) root->view = nullptr;
  xcb_present_select_input(nest.x, event_id, window, 0);
  xcb_render_free_picture(nest.x, picture);
  xcb_destroy_window(nest.x, window);
}

void View::resized(int new_width, int new_height) {
  if (new_width == width && new_height == height) return;
  width = new_width;
  height = new_height;
  back.reset();
  damage = {0, 0, width, height};
  schedule();
}

// [box] is in the units of the program.
void View::damaged(const Box& box) {
  if (box.empty()) return;
  const int left = static_cast<int>(std::floor(box.x * nest.scale)) - 1;
  const int top = static_cast<int>(std::floor(box.y * nest.scale)) - 1;
  const int right = static_cast<int>(std::ceil((box.x + box.w) * nest.scale)) + 1;
  const int bottom = static_cast<int>(std::ceil((box.y + box.h) * nest.scale)) + 1;
  damage.add({left, top, right - left, bottom - top});
}

void View::outline(bool nothing) {
  const auto scaled = [](const Region& region) {
    std::vector<Box> out;
    for (const Box& b : region.boxes()) {
      const int left = nest.px(b.x), top = nest.px(b.y);
      out.push_back({left, top, nest.px(b.x + b.w) - left, nest.px(b.y + b.h) - top});
    }
    return out;
  };
  const SurfaceState& state = root->current;
  const bool all = state.input_everywhere && !nothing;
  std::vector<Box> next;
  if (!all && !nothing) next = scaled(state.input);
  if (shaped == all || next != shape) {
    shaped = !all;
    shape = next;
    xcb_xfixes_region_t region = XCB_NONE;
    if (shaped) {
      std::vector<xcb_rectangle_t> parts;
      for (const Box& b : shape) {
        const int right = std::min(b.x + b.w, 32767), bottom = std::min(b.y + b.h, 32767);
        const int left = std::max(b.x, 0), top = std::max(b.y, 0);
        if (right <= left || bottom <= top) continue;
        parts.push_back({static_cast<int16_t>(left), static_cast<int16_t>(top),
                         static_cast<uint16_t>(right - left),
                         static_cast<uint16_t>(bottom - top)});
      }
      region = xcb_generate_id(nest.x);
      xcb_xfixes_create_region(nest.x, region, static_cast<uint32_t>(parts.size()),
                               parts.data());
    }
    xcb_xfixes_set_window_shape_region(nest.x, window, XCB_SHAPE_SK_INPUT, 0, 0, region);
    if (region != XCB_NONE) xcb_xfixes_destroy_region(nest.x, region);
  }
  next.clear();
  if (xdg != nullptr && xdg->toplevel != nullptr && xdg->toplevel->late) {
    // The desktop would show what is not drawn yet as black.
  } else if (root->image != nullptr && root->image->opaque) {
    next = {{0, 0, std::min(width, nest.px(root->width)),
             std::min(height, nest.px(root->height))}};
  } else {
    next = scaled(state.opaque);
  }
  if (next != solid) {
    solid = next;
    std::vector<uint32_t> values;
    for (const Box& b : solid) {
      const int right = std::min(b.x + b.w, width), bottom = std::min(b.y + b.h, height);
      const int left = std::max(b.x, 0), top = std::max(b.y, 0);
      if (right <= left || bottom <= top) continue;
      for (const int value : {left, top, right - left, bottom - top}) {
        values.push_back(static_cast<uint32_t>(value));
      }
    }
    set_x_property(window, "_NET_WM_OPAQUE_REGION", XCB_ATOM_CARDINAL, values);
  }
}

void View::schedule() {
  // The desktop holds back every picture of a window until its new size is there.
  const Toplevel* top = xdg != nullptr ? xdg->toplevel : nullptr;
  if (!waiting || (top != nullptr && (top->resizing || top->late))) paint();
}

void View::paint() {
  if (root == nullptr) return;
  Toplevel* window_of = xdg != nullptr ? xdg->toplevel : nullptr;
  const bool was_late = window_of != nullptr && window_of->late;
  if (window_of != nullptr) window_of->drawn();
  // Until the program has drawn its new size, the last picture fills it.
  const bool stretched = window_of != nullptr && window_of->late &&
                         root->width > 0 && root->height > 0;
  const double grow_x = stretched ? 1.0 * width / nest.px(root->width) : 1;
  const double grow_y = stretched ? 1.0 * height / nest.px(root->height) : 1;
  if (stretched) damage = {0, 0, width, height};
  std::vector<Placed> all;
  collect(root, 0, 0, all);
  for (const Placed& placed : all) {
    auto& wanted = placed.surface->current.callbacks;
    callbacks.insert(callbacks.end(), wanted.begin(), wanted.end());
    wanted.clear();
  }
  const int right = std::min(width, damage.x + damage.w);
  const int bottom = std::min(height, damage.y + damage.h);
  damage.x = std::max(0, damage.x);
  damage.y = std::max(0, damage.y);
  damage.w = right - damage.x;
  damage.h = bottom - damage.y;
  if (!damage.empty() && !all.empty()) {
    const xcb_rectangle_t part = {
        static_cast<int16_t>(damage.x), static_cast<int16_t>(damage.y),
        static_cast<uint16_t>(damage.w), static_cast<uint16_t>(damage.h)};
    const bool simple = all.size() == 1 &&
                        (stretched || (nest.px(all[0].surface->width) >= width &&
                                       nest.px(all[0].surface->height) >= height));
    if (simple) {
      back.reset();
    } else if (back == nullptr) {
      back = std::make_unique<Pixmap>();
      back->pixmap = xcb_generate_id(nest.x);
      xcb_create_pixmap(nest.x, 32, back->pixmap, window, static_cast<uint16_t>(width),
                        static_cast<uint16_t>(height));
      back->picture = xcb_generate_id(nest.x);
      xcb_render_create_picture(nest.x, back->picture, back->pixmap, nest.argb, 0,
                                nullptr);
    }
    const xcb_render_picture_t to = simple ? picture : back->picture;
    xcb_render_set_picture_clip_rectangles(nest.x, to, 0, 0, 1, &part);
    if (!simple) {
      const xcb_render_color_t clear{0, 0, 0, 0};
      xcb_render_fill_rectangles(nest.x, XCB_RENDER_PICT_OP_SRC, to, clear, 1, &part);
    }
    for (const Placed& placed : all) {
      const Surface& s = *placed.surface;
      const SurfaceState& state = s.current;
      Pixmap& image = *s.image;
      const auto across = [&](int at) {
        return static_cast<int>(std::lround(nest.px(at) * grow_x));
      };
      const auto down = [&](int at) {
        return static_cast<int>(std::lround(nest.px(at) * grow_y));
      };
      const int left = across(placed.x), top = down(placed.y);
      const int wide = across(placed.x + s.width) - left;
      const int high = down(placed.y + s.height) - top;
      if (wide <= 0 || high <= 0) continue;
      const double sx = state.cropped ? state.src[0] * state.scale : 0;
      const double sy = state.cropped ? state.src[1] * state.scale : 0;
      const double sw = state.cropped ? state.src[2] * state.scale : image.width;
      const double sh = state.cropped ? state.src[3] * state.scale : image.height;
      // Sizes are rounded by each side in its own way.
      const bool plain = std::abs(sw - wide) <= 1 && std::abs(sh - high) <= 1 &&
                         sx == std::floor(sx) && sy == std::floor(sy);
      if (!plain) {
        const auto how = transform_of(sw / wide, sh / high, sx, sy);
        xcb_render_set_picture_transform(nest.x, image.picture, how);
        const char* filter = "bilinear";
        xcb_render_set_picture_filter(nest.x, image.picture, 8, filter, 0, nullptr);
        image.scaled = true;
      } else if (image.scaled) {
        xcb_render_set_picture_transform(nest.x, image.picture,
                                         transform_of(1, 1, 0, 0));
        xcb_render_set_picture_filter(nest.x, image.picture, 7, "nearest", 0, nullptr);
        image.scaled = false;
      }
      const bool solid =
          simple || image.opaque || state.opaque.covers({0, 0, s.width, s.height});
      xcb_render_composite(
          nest.x, solid ? XCB_RENDER_PICT_OP_SRC : XCB_RENDER_PICT_OP_OVER, image.picture,
          XCB_NONE, to, plain ? static_cast<int16_t>(sx) : 0,
          plain ? static_cast<int16_t>(sy) : 0, 0, 0, static_cast<int16_t>(left),
          static_cast<int16_t>(top), static_cast<uint16_t>(wide),
          static_cast<uint16_t>(high));
    }
    if (!simple) {
      xcb_render_composite(nest.x, XCB_RENDER_PICT_OP_SRC, back->picture, XCB_NONE,
                           picture, part.x, part.y, 0, 0, part.x, part.y, part.width,
                           part.height);
    }
  }
  damage = Box();
  if (was_late && !window_of->late) outline();
  if (callbacks.empty() && retired.empty()) return;
  const bool again = waiting && !asleep;
  waiting = true;
  // An empty picture for the next frame of the screen. The answer comes once that
  // is there, and the X server lets it wait while other windows cover this one.
  static xcb_pixmap_t dot = XCB_NONE;
  static xcb_xfixes_region_t nothing = XCB_NONE;
  if (dot == XCB_NONE) {
    dot = xcb_generate_id(nest.x);
    xcb_create_pixmap(nest.x, 32, dot, nest.screen->root, 1, 1);
    nothing = xcb_generate_id(nest.x);
    xcb_xfixes_create_region(nest.x, nothing, 0, nullptr);
  }
  if (again) xcb_discard_reply(nest.x, looked.sequence);
  asleep = false;
  looked = xcb_get_window_attributes(nest.x, window);
  xcb_present_pixmap(nest.x, window, dot, ++frame, nothing, nothing, 0, 0, XCB_NONE,
                     XCB_NONE, XCB_NONE, XCB_PRESENT_OPTION_COPY, last_shown + 1, 0, 0,
                     0, nullptr);
}

void View::finished() {
  unschedule(retired);
  auto* now = xcb_get_window_attributes_reply(nest.x, looked, nullptr);
  const bool hidden = now != nullptr && now->map_state != XCB_MAP_STATE_VIEWABLE;
  free(now);
  if (!hidden) {
    wake();
    return;
  }
  asleep = true;
  if (nap == nullptr) {
    nap = wl_event_loop_add_timer(
        nest.loop,
        [](void* view) {
          static_cast<View*>(view)->wake();
          return 0;
        },
        this);
  }
  wl_event_source_timer_update(nap, 1000);
}

void View::wake() {
  if (nap != nullptr) wl_event_source_remove(nap);
  nap = nullptr;
  asleep = waiting = false;
  answer(callbacks);
  if (!damage.empty()) paint();
}

// ---- Surfaces

Surface::Surface(wl_resource* resource) : resource(resource) {
  stack = next_stack = {this};
}

Surface::~Surface() {
  seat_forget(this);
  drag_forget(this);
  if (view != nullptr) view->root = nullptr;
  if (parent != nullptr) {
    for (auto* list : {&parent->stack, &parent->next_stack}) {
      list->erase(std::remove(list->begin(), list->end(), this), list->end());
    }
    if (View* seen = parent->top()->view) {
      seen->damage = {0, 0, seen->width, seen->height};
      seen->schedule();
    }
  }
  for (auto* list : {&stack, &next_stack}) {
    for (Surface* one : *list) {
      if (one != this) one->parent = nullptr;
    }
  }
  if (xdg != nullptr) xdg->surface = nullptr;
  if (sub != nullptr) wl_resource_set_user_data(sub, nullptr);
  if (viewport != nullptr) wl_resource_set_user_data(viewport, nullptr);
  if (fractional != nullptr) wl_resource_set_user_data(fractional, nullptr);
  if (held != nullptr) held->unlock();
  if (has_cached && cached.buffer != nullptr) cached.buffer->unlock();
}

bool Surface::synced() const {
  for (const Surface* at = this; at != nullptr && at->role == Role::sub; at = at->parent) {
    if (at->sync) return true;
  }
  return false;
}

Surface* Surface::top() {
  Surface* at = this;
  while (at->role == Role::sub && at->parent != nullptr) at = at->parent;
  return at;
}

bool Surface::takes(double px, double py) const {
  return px >= 0 && py >= 0 && px < width && py < height &&
         (current.input_everywhere ||
          current.input.has(static_cast<int>(px), static_cast<int>(py)));
}

void Surface::commit() {
  if (!take_sync_points()) return;
  if (pending.attached && pending.buffer != nullptr) pending.buffer->lock();
  // Everything since the last time it was applied.
  if (has_cached) {
    if (!pending.attached) {
      pending.attached = cached.attached;
      pending.buffer = cached.buffer;
    } else if (cached.attached && cached.buffer != nullptr) {
      cached.buffer->unlock();
    }
    pending.damaged |= cached.damaged;
    pending.damage.add(cached.damage);
    pending.buffer_damage.add(cached.buffer_damage);
    pending.callbacks.insert(pending.callbacks.begin(), cached.callbacks.begin(),
                             cached.callbacks.end());
  }
  if (synced()) {
    cached = pending;
    has_cached = true;
  } else {
    has_cached = false;
    apply(pending);
  }
  pending.attached = pending.damaged = false;
  pending.buffer = nullptr;
  pending.damage = pending.buffer_damage = Box();
  pending.callbacks.clear();
  if (role == Role::cursor) {
    seat_cursor_changed(this);
  } else if (xdg != nullptr) {
    xdg->committed();
  }
  if (role == Role::cursor || (role == Role::drag && view == nullptr)) {
    // A moving pointer must not run faster than anybody can see.
    auto& waiting = current.callbacks;
    slow_callbacks.insert(slow_callbacks.end(), waiting.begin(), waiting.end());
    waiting.clear();
    if (!slow_callbacks.empty()) wl_event_source_timer_update(slow_timer, 40);
  }
  if (View* seen = top()->view) seen->schedule();
}

void Surface::apply(SurfaceState& state) {
  const int old_width = width, old_height = height;
  Box changed;
  const bool attached = state.attached;
  Buffer* buffer = state.buffer;
  auto waiting = std::move(current.callbacks);
  waiting.insert(waiting.end(), state.callbacks.begin(), state.callbacks.end());
  current = state;
  current.callbacks = std::move(waiting);
  View* seen = top()->view;
  if (attached) {
    Buffer* last = held;
    held = nullptr;
    if (buffer == nullptr) {
      image.reset();
    } else if (buffer->image != nullptr) {
      image = buffer->image;
      held = buffer;
    } else {
      wl_shm_buffer* shared =
          buffer->resource != nullptr ? wl_shm_buffer_get(buffer->resource) : nullptr;
      if (shared != nullptr) {
        Box part = state.buffer_damage;
        if (!state.damage.empty()) {
          if (state.cropped || state.dst_width > 0) {
            part = {0, 0, 1 << 20, 1 << 20};
          } else {
            part.add({state.damage.x * state.scale, state.damage.y * state.scale,
                      state.damage.w * state.scale, state.damage.h * state.scale});
          }
        }
        image = upload(shared, last == nullptr ? image : nullptr, part);
      }
      buffer->unlock();
    }
    if (last != nullptr) {
      // The X server can still be reading it.
      if (seen != nullptr) {
        seen->retired.push_back(last);
      } else {
        last->unlock();
      }
    }
  }
  current.buffer = nullptr;
  width = height = 0;
  if (image != nullptr) {
    if (state.dst_width > 0) {
      width = state.dst_width;
      height = state.dst_height;
    } else if (state.cropped) {
      width = static_cast<int>(state.src[2]);
      height = static_cast<int>(state.src[3]);
    } else {
      width = image->width / state.scale;
      height = image->height / state.scale;
    }
  }
  if (width != old_width || height != old_height) {
    changed = {0, 0, std::max(width, old_width), std::max(height, old_height)};
  } else if (state.damaged && image != nullptr) {
    changed = state.damage;
    if (!state.buffer_damage.empty()) {
      const Box& b = state.buffer_damage;
      const double left = state.cropped ? state.src[0] * state.scale : 0;
      const double top = state.cropped ? state.src[1] * state.scale : 0;
      const double fx =
          width / (state.cropped ? state.src[2] * state.scale : 1.0 * image->width);
      const double fy =
          height / (state.cropped ? state.src[3] * state.scale : 1.0 * image->height);
      const double x0 = std::max(0.0, std::floor((b.x - left) * fx));
      const double y0 = std::max(0.0, std::floor((b.y - top) * fy));
      const double x1 = std::min(1.0 * width, std::ceil((b.x * 1.0 + b.w - left) * fx));
      const double y1 = std::min(1.0 * height, std::ceil((b.y * 1.0 + b.h - top) * fy));
      changed.add({static_cast<int>(x0), static_cast<int>(y0), static_cast<int>(x1 - x0),
                   static_cast<int>(y1 - y0)});
    }
  }
  if (stack != next_stack) {
    stack = next_stack;
    changed.add({0, 0, width, height});
  }
  if (seen != nullptr && !changed.empty()) {
    for (const Surface* at = this; at != nullptr && at->role == Role::sub;
         at = at->parent) {
      changed.x += at->x;
      changed.y += at->y;
    }
    seen->damaged(changed);
  }
  const std::vector<Surface*> children = stack;
  for (Surface* one : children) {
    if (one == this) continue;
    if (one->x != one->next_x || one->y != one->next_y) {
      one->x = one->next_x;
      one->y = one->next_y;
      if (seen != nullptr) seen->damage = {0, 0, seen->width, seen->height};
    }
    if (one->has_cached && one->synced()) {
      one->has_cached = false;
      SurfaceState state = one->cached;
      one->cached = SurfaceState();
      one->apply(state);
    }
  }
}

namespace {

Surface* surface_in(Surface* surface, double x, double y, double* sx, double* sy) {
  if (!surface->mapped()) return nullptr;
  for (auto at = surface->stack.rbegin(); at != surface->stack.rend(); ++at) {
    Surface* one = *at;
    if (one != surface) {
      if (Surface* found = surface_in(one, x - one->x, y - one->y, sx, sy)) return found;
    } else if (surface->takes(x, y)) {
      *sx = x;
      *sy = y;
      return surface;
    }
  }
  return nullptr;
}

const struct wl_surface_interface surface_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, wl_resource* buffer, int32_t, int32_t) {
      auto* surface = from<Surface>(resource);
      surface->pending.attached = true;
      surface->pending.buffer = buffer != nullptr ? Buffer::of(buffer) : nullptr;
    },
    [](wl_client*, wl_resource* resource, int32_t x, int32_t y, int32_t w, int32_t h) {
      auto& pending = from<Surface>(resource)->pending;
      pending.damaged = true;
      x = std::max(x, 0);
      y = std::max(y, 0);
      pending.damage.add({x, y, std::min(w, 1 << 20), std::min(h, 1 << 20)});
    },
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      wl_resource* callback = wl_resource_create(client, &wl_callback_interface, 1, id);
      live_callbacks.insert(callback);
      wl_resource_set_implementation(callback, nullptr, nullptr, [](wl_resource* gone) {
        live_callbacks.erase(gone);
      });
      from<Surface>(resource)->pending.callbacks.push_back(callback);
    },
    [](wl_client*, wl_resource* resource, wl_resource* region) {
      from<Surface>(resource)->pending.opaque =
          region != nullptr ? *from<Region>(region) : Region();
    },
    [](wl_client*, wl_resource* resource, wl_resource* region) {
      auto& pending = from<Surface>(resource)->pending;
      pending.input_everywhere = region == nullptr;
      pending.input = region != nullptr ? *from<Region>(region) : Region();
    },
    [](wl_client*, wl_resource* resource) { from<Surface>(resource)->commit(); },
    [](wl_client*, wl_resource*, int32_t) {},
    [](wl_client*, wl_resource* resource, int32_t scale) {
      from<Surface>(resource)->pending.scale = std::max(1, scale);
    },
    [](wl_client*, wl_resource* resource, int32_t x, int32_t y, int32_t w, int32_t h) {
      auto& pending = from<Surface>(resource)->pending;
      pending.damaged = true;
      x = std::max(x, 0);
      y = std::max(y, 0);
      pending.buffer_damage.add({x, y, std::min(w, 1 << 20), std::min(h, 1 << 20)});
    },
    [](wl_client*, wl_resource*, int32_t, int32_t) {},
};

const struct wl_region_interface region_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, int32_t x, int32_t y, int32_t w, int32_t h) {
      from<Region>(resource)->add({x, y, w, h});
    },
    [](wl_client*, wl_resource* resource, int32_t x, int32_t y, int32_t w, int32_t h) {
      from<Region>(resource)->cut({x, y, w, h});
    },
};

const struct wl_compositor_interface compositor_requests = {
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      const int version = wl_resource_get_version(resource);
      wl_resource* made = wl_resource_create(client, &wl_surface_interface, version, id);
      wl_resource_set_implementation(
          made, &surface_requests, new Surface(made),
          [](wl_resource* gone) { delete from<Surface>(gone); });
      if (version >= WL_SURFACE_PREFERRED_BUFFER_SCALE_SINCE_VERSION) {
        wl_surface_send_preferred_buffer_scale(
            made, static_cast<int>(std::ceil(nest.scale)));
      }
    },
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      wl_resource* made = wl_resource_create(client, &wl_region_interface,
                                             wl_resource_get_version(resource), id);
      wl_resource_set_implementation(made, &region_requests, new Region(),
                                     [](wl_resource* gone) { delete from<Region>(gone); });
    },
};

void restack(Surface* surface, wl_resource* beside, bool above) {
  if (surface == nullptr || surface->parent == nullptr) return;
  auto& stack = surface->parent->next_stack;
  auto* other = from<Surface>(beside);
  if (other == surface || std::find(stack.begin(), stack.end(), other) == stack.end()) {
    return;
  }
  stack.erase(std::remove(stack.begin(), stack.end(), surface), stack.end());
  const auto at = std::find(stack.begin(), stack.end(), other);
  stack.insert(above ? at + 1 : at, surface);
}

const struct wl_subsurface_interface subsurface_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, int32_t x, int32_t y) {
      if (auto* surface = from<Surface>(resource)) {
        surface->next_x = x;
        surface->next_y = y;
      }
    },
    [](wl_client*, wl_resource* resource, wl_resource* beside) {
      restack(from<Surface>(resource), beside, true);
    },
    [](wl_client*, wl_resource* resource, wl_resource* beside) {
      restack(from<Surface>(resource), beside, false);
    },
    [](wl_client*, wl_resource* resource) {
      if (auto* surface = from<Surface>(resource)) surface->sync = true;
    },
    [](wl_client*, wl_resource* resource) {
      auto* surface = from<Surface>(resource);
      if (surface == nullptr) return;
      surface->sync = false;
      if (surface->has_cached && !surface->synced()) {
        surface->has_cached = false;
        SurfaceState state = surface->cached;
        surface->cached = SurfaceState();
        surface->apply(state);
        if (View* seen = surface->top()->view) seen->schedule();
      }
    },
};

const struct wl_subcompositor_interface subcompositor_requests = {
    destroy_resource,
    [](wl_client* client, wl_resource* resource, uint32_t id, wl_resource* child,
       wl_resource* parent) {
      auto* surface = from<Surface>(child);
      auto* over = from<Surface>(parent);
      if ((surface->role != Role::none && surface->role != Role::sub) ||
          surface->sub != nullptr || surface == over || over->top() == surface) {
        wl_resource_post_error(resource, WL_SUBCOMPOSITOR_ERROR_BAD_SURFACE,
                               "not a surface for this");
        return;
      }
      surface->role = Role::sub;
      surface->parent = over;
      surface->sync = true;
      over->next_stack.push_back(surface);
      surface->sub = wl_resource_create(client, &wl_subsurface_interface, 1, id);
      wl_resource_set_implementation(
          surface->sub, &subsurface_requests, surface, [](wl_resource* gone) {
            auto* surface = from<Surface>(gone);
            if (surface == nullptr) return;
            surface->sub = nullptr;
            if (surface->parent == nullptr) return;
            for (auto* list : {&surface->parent->stack, &surface->parent->next_stack}) {
              list->erase(std::remove(list->begin(), list->end(), surface), list->end());
            }
            if (View* seen = surface->parent->top()->view) {
              seen->damage = {0, 0, seen->width, seen->height};
              seen->schedule();
            }
            surface->parent = nullptr;
          });
    },
};

const struct wp_viewport_interface viewport_requests = {
    destroy_resource,
    [](wl_client*, wl_resource* resource, wl_fixed_t x, wl_fixed_t y, wl_fixed_t w,
       wl_fixed_t h) {
      auto* surface = from<Surface>(resource);
      if (surface == nullptr) return;
      auto& pending = surface->pending;
      pending.cropped = w > 0 && h > 0;
      if (!pending.cropped) return;
      const wl_fixed_t values[] = {x, y, w, h};
      for (int i = 0; i < 4; ++i) pending.src[i] = wl_fixed_to_double(values[i]);
    },
    [](wl_client*, wl_resource* resource, int32_t w, int32_t h) {
      auto* surface = from<Surface>(resource);
      if (surface == nullptr) return;
      surface->pending.dst_width = w > 0 && h > 0 ? w : 0;
      surface->pending.dst_height = w > 0 && h > 0 ? h : 0;
    },
};

const struct wp_viewporter_interface viewporter_requests = {
    destroy_resource,
    [](wl_client* client, wl_resource*, uint32_t id, wl_resource* of) {
      auto* surface = from<Surface>(of);
      wl_resource* made = wl_resource_create(client, &wp_viewport_interface, 1, id);
      surface->viewport = made;
      wl_resource_set_implementation(made, &viewport_requests, surface,
                                     [](wl_resource* gone) {
                                       auto* surface = from<Surface>(gone);
                                       if (surface == nullptr) return;
                                       surface->viewport = nullptr;
                                       surface->pending.cropped = false;
                                       surface->pending.dst_width = 0;
                                       surface->pending.dst_height = 0;
                                     });
    },
};

const struct wp_fractional_scale_v1_interface fractional_requests = {destroy_resource};

const struct wp_fractional_scale_manager_v1_interface fractional_manager_requests = {
    destroy_resource,
    [](wl_client* client, wl_resource*, uint32_t id, wl_resource* of) {
      auto* surface = from<Surface>(of);
      wl_resource* made =
          wl_resource_create(client, &wp_fractional_scale_v1_interface, 1, id);
      surface->fractional = made;
      wl_resource_set_implementation(made, &fractional_requests, surface,
                                     [](wl_resource* gone) {
                                       if (auto* surface = from<Surface>(gone)) {
                                         surface->fractional = nullptr;
                                       }
                                     });
      wp_fractional_scale_v1_send_preferred_scale(
          made, static_cast<uint32_t>(std::lround(nest.scale * 120)));
    },
};

const struct wl_output_interface output_requests = {destroy_resource};

template <auto* kInterface, auto* kRequests>
void bind_plain(wl_client* client, void*, uint32_t version, uint32_t id) {
  wl_resource* made =
      wl_resource_create(client, kInterface, static_cast<int>(version), id);
  wl_resource_set_implementation(made, kRequests, nullptr, nullptr);
}

void bind_output(wl_client* client, void*, uint32_t version, uint32_t id) {
  wl_resource* made =
      wl_resource_create(client, &wl_output_interface, static_cast<int>(version), id);
  wl_resource_set_implementation(made, &output_requests, nullptr, nullptr);
  const xcb_screen_t& screen = *nest.screen;
  wl_output_send_geometry(made, 0, 0, screen.width_in_millimeters,
                          screen.height_in_millimeters, WL_OUTPUT_SUBPIXEL_UNKNOWN,
                          "Tintcade", "Overlay", WL_OUTPUT_TRANSFORM_NORMAL);
  wl_output_send_mode(made, WL_OUTPUT_MODE_CURRENT | WL_OUTPUT_MODE_PREFERRED,
                      screen.width_in_pixels, screen.height_in_pixels, 0);
  if (version >= 2) wl_output_send_scale(made, static_cast<int>(std::ceil(nest.scale)));
  if (version >= 4) wl_output_send_name(made, "TINTCADE-1");
  if (version >= 2) wl_output_send_done(made);
}

// ---- The program itself

void count_client(wl_listener*, void* data) {
  ++clients;
  auto* gone = new wl_listener{};
  gone->notify = [](wl_listener* listener, void*) {
    delete listener;
    if (--clients == 0) wl_event_source_timer_update(end_timer, 2000);
  };
  wl_client_add_destroy_late_listener(static_cast<wl_client*>(data), gone);
}

int child_ended(int, void*) {
  int status = 0;
  for (pid_t pid; (pid = waitpid(-1, &status, WNOHANG)) > 0;) {
    if (pid == child) child = 0;
  }
  // One that updates itself starts again as a process of its own.
  if (child == 0 && waitpid(-1, &status, WNOHANG) == 0) child = -1;
  if (child == -1 && waitpid(-1, &status, WNOHANG) < 0) child = 0;
  if (child == 0 && clients == 0) wl_event_source_timer_update(end_timer, 200);
  return 0;
}

double x_scale() {
  xcb_get_property_reply_t* reply = xcb_get_property_reply(
      nest.x,
      xcb_get_property(nest.x, 0, nest.screen->root, XCB_ATOM_RESOURCE_MANAGER,
                       XCB_ATOM_STRING, 0, 16384),
      nullptr);
  double dpi = 96;
  if (reply != nullptr) {
    const std::string all(static_cast<char*>(xcb_get_property_value(reply)),
                          static_cast<size_t>(xcb_get_property_value_length(reply)));
    const size_t at = all.find("Xft.dpi:");
    if (at != std::string::npos) dpi = std::atof(all.c_str() + at + 8);
  }
  free(reply);
  return std::min(4.0, std::max(1.0, dpi / 96));
}

bool connect_x() {
  int number = 0;
  nest.x = xcb_connect(nullptr, &number);
  if (xcb_connection_has_error(nest.x) != 0) return false;
  auto screens = xcb_setup_roots_iterator(xcb_get_setup(nest.x));
  for (; number > 0 && screens.rem > 1; --number) xcb_screen_next(&screens);
  nest.screen = screens.data;
  for (auto depth = xcb_screen_allowed_depths_iterator(nest.screen); depth.rem > 0;
       xcb_depth_next(&depth)) {
    if (depth.data->depth != 32) continue;
    for (auto one = xcb_depth_visuals_iterator(depth.data); one.rem > 0;
         xcb_visualtype_next(&one)) {
      if (one.data->_class == XCB_VISUAL_CLASS_TRUE_COLOR &&
          one.data->red_mask == 0xff0000) {
        nest.visual = one.data->visual_id;
        break;
      }
    }
  }
  const auto* render = xcb_get_extension_data(nest.x, &xcb_render_id);
  const auto* present = xcb_get_extension_data(nest.x, &xcb_present_id);
  if (nest.visual == 0 || render == nullptr || render->present == 0 ||
      present == nullptr || present->present == 0) {
    return false;
  }
  nest.present_opcode = present->major_opcode;
  free(xcb_render_query_version_reply(nest.x, xcb_render_query_version(nest.x, 0, 11),
                                      nullptr));
  free(xcb_present_query_version_reply(nest.x, xcb_present_query_version(nest.x, 1, 0),
                                       nullptr));
  auto* formats = xcb_render_query_pict_formats_reply(
      nest.x, xcb_render_query_pict_formats(nest.x), nullptr);
  if (formats == nullptr) return false;
  for (auto at = xcb_render_query_pict_formats_formats_iterator(formats); at.rem > 0;
       xcb_render_pictforminfo_next(&at)) {
    const auto& f = *at.data;
    if (f.type != XCB_RENDER_PICT_TYPE_DIRECT || f.direct.red_shift != 16 ||
        f.direct.green_shift != 8 || f.direct.blue_shift != 0 || f.direct.red_mask != 255) {
      continue;
    }
    if (f.depth == 32 && f.direct.alpha_mask == 255 && nest.argb == 0) nest.argb = f.id;
    if (f.depth == 24 && f.direct.alpha_mask == 0 && nest.rgb == 0) nest.rgb = f.id;
  }
  free(formats);
  nest.colormap = xcb_generate_id(nest.x);
  xcb_create_colormap(nest.x, XCB_COLORMAP_ALLOC_NONE, nest.colormap, nest.screen->root,
                      nest.visual);
  nest.scale = x_scale();
  return nest.argb != 0 && nest.rgb != 0;
}

void handle_event(xcb_generic_event_t* event) {
  const uint8_t type = XCB_EVENT_RESPONSE_TYPE(event);
  if (type == XCB_GE_GENERIC) {
    const auto* ge = reinterpret_cast<xcb_ge_generic_event_t*>(event);
    if (ge->extension == nest.present_opcode &&
        ge->event_type == XCB_PRESENT_COMPLETE_NOTIFY) {
      const auto* done = reinterpret_cast<xcb_present_complete_notify_event_t*>(event);
      const auto view = nest.views.find(done->window);
      if (view != nest.views.end() && view->second->frame == done->serial) {
        view->second->last_shown = done->msc;
        view->second->finished();
      }
    }
    return;
  }
  if (type == XCB_EXPOSE) {
    const auto* part = reinterpret_cast<xcb_expose_event_t*>(event);
    const auto view = nest.views.find(part->window);
    if (view != nest.views.end()) {
      view->second->damage.add({part->x, part->y, part->width, part->height});
      if (part->count != 0) return;
      if (view->second->asleep) view->second->wake();
      view->second->schedule();
    }
    return;
  }
  if (handle_clipboard(event) || handle_seat(event)) return;
  handle_shell(event);
}

}  // namespace

Surface* surface_at(View* view, double x, double y, double* sx, double* sy) {
  return view->root != nullptr ? surface_in(view->root, x, y, sx, sy) : nullptr;
}

void init_surfaces() {
  wl_display* d = nest.display;
  wl_global_create(d, &wl_compositor_interface, 6, nullptr,
                   bind_plain<&wl_compositor_interface, &compositor_requests>);
  wl_global_create(d, &wl_subcompositor_interface, 1, nullptr,
                   bind_plain<&wl_subcompositor_interface, &subcompositor_requests>);
  wl_global_create(d, &wp_viewporter_interface, 1, nullptr,
                   bind_plain<&wp_viewporter_interface, &viewporter_requests>);
  wl_global_create(
      d, &wp_fractional_scale_manager_v1_interface, 1, nullptr,
      bind_plain<&wp_fractional_scale_manager_v1_interface, &fractional_manager_requests>);
  wl_global_create(d, &wl_output_interface, 4, nullptr, bind_output);
}

// usage: tintcade-nest [--id example.desktop] -- program [arguments]
int main(int argc, char** argv) {
  // Whether it can be started at all.
  if (argc == 2 && std::strcmp(argv[1], "--check") == 0) return 0;
  int at = 1;
  if (at + 1 < argc && std::strcmp(argv[at], "--id") == 0) {
    nest.id = argv[at + 1];
    at += 2;
  }
  if (at < argc && std::strcmp(argv[at], "--") == 0) ++at;
  if (at >= argc) return 2;
  signal(SIGPIPE, SIG_IGN);
  signal(SIGHUP, SIG_IGN);

  std::string socket;
  if (connect_x() && (nest.display = wl_display_create()) != nullptr) {
    nest.loop = wl_display_get_event_loop(nest.display);
    socket = "tintcade-" + std::to_string(getpid());
    if (wl_display_add_socket(nest.display, socket.c_str()) != 0) socket.clear();
  }
  if (socket.empty()) {
    // It still opens the way it always does.
    signal(SIGPIPE, SIG_DFL);
    signal(SIGHUP, SIG_DFL);
    execvp(argv[at], argv + at);
    return 127;
  }
  slow_timer = wl_event_loop_add_timer(
      nest.loop,
      [](void*) {
        answer(slow_callbacks);
        return 0;
      },
      nullptr);
  end_timer = wl_event_loop_add_timer(
      nest.loop,
      [](void*) {
        if (child == 0 && clients == 0) running = false;
        return 0;
      },
      nullptr);
  wl_event_loop_add_signal(nest.loop, SIGCHLD, child_ended, nullptr);
  wl_listener created{};
  created.notify = count_client;
  wl_display_add_client_created_listener(nest.display, &created);
  init_surfaces();
  init_buffers();
  init_shell();
  init_seat();
  init_clipboard();

  prctl(PR_SET_CHILD_SUBREAPER, 1);
  child = fork();
  if (child == 0) {
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, nullptr);
    signal(SIGPIPE, SIG_DFL);
    signal(SIGHUP, SIG_DFL);
    setenv("WAYLAND_DISPLAY", socket.c_str(), 1);
    execvp(argv[at], argv + at);
    _exit(127);
  }
  if (child < 0) return 1;

  wl_event_loop_add_fd(
      nest.loop, xcb_get_file_descriptor(nest.x), WL_EVENT_READABLE,
      [](int, uint32_t, void*) { return 0; }, nullptr);
  while (running && xcb_connection_has_error(nest.x) == 0) {
    xcb_flush(nest.x);
    if (xcb_generic_event_t* event = xcb_poll_for_event(nest.x)) {
      handle_event(event);
      free(event);
      continue;
    }
    // What was put off until now has something to say to the programs as well.
    wl_event_loop_dispatch_idle(nest.loop);
    xcb_flush(nest.x);
    wl_display_flush_clients(nest.display);
    wl_event_loop_dispatch(nest.loop, -1);
  }
  wl_display_destroy_clients(nest.display);
  wl_display_destroy(nest.display);
  xcb_disconnect(nest.x);
  return 0;
}
