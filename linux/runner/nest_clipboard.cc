#include <fcntl.h>
#include <unistd.h>
#include <xcb/xfixes.h>

#include <algorithm>
#include <cmath>
#include <cstring>

#include "nest.h"
#include "primary-selection-unstable-v1-server.h"

namespace {

constexpr size_t kPiece = 256 * 1024;  // Of what is too much to send at once.
constexpr char kText[] = "text/plain;charset=utf-8";

xcb_window_t helper = XCB_NONE;
std::vector<wl_resource*> devices, primary_devices;
wl_client* focused = nullptr;

// What is on the clipboard, or marked with the mouse.
struct Selection {
  const char* name;
  bool primary;
  Source* source = nullptr;  // Of a program in here.
  std::vector<std::string> types;
  xcb_timestamp_t since = 0;
  uint32_t asked = 0;  // The last time it was taken or given up from here.
};
Selection clipboard{"CLIPBOARD", false}, marked{"PRIMARY", true};

// Something that is dragged, over a window in here.
struct Drag {
  bool active = false;
  bool outside = false;  // From another program.
  Source* source = nullptr;
  wl_client* client = nullptr;  // That started it.
  Surface* icon = nullptr;
  std::unique_ptr<View> icon_view;
  Surface* over = nullptr;
  wl_resource* offer = nullptr;
  std::string accepted;
  uint32_t action = 0;
  // Of the other program.
  xcb_window_t from = XCB_NONE, onto = XCB_NONE;
  std::vector<std::string> types;
  xcb_timestamp_t time = XCB_CURRENT_TIME;
  bool dropped = false;
} drag;

xcb_atom_t target_of(const std::string& type, const std::vector<std::string>& all) {
  // Programs on X11 have a name of their own for text.
  if (type.compare(0, 10, "text/plain") == 0 &&
      std::find(all.begin(), all.end(), "UTF8_STRING") != all.end()) {
    return nest.atom("UTF8_STRING");
  }
  return nest.atom(type);
}

std::vector<std::string> offered(const std::vector<std::string>& all) {
  std::vector<std::string> out;
  bool text = false;
  for (const std::string& one : all) {
    if (one.find('/') != std::string::npos) {
      out.push_back(one);
    } else if (one == "UTF8_STRING") {
      text = true;
    }
  }
  if (text) {
    for (const char* one : {kText, "text/plain"}) {
      if (std::find(out.begin(), out.end(), one) == out.end()) out.push_back(one);
    }
  }
  return out;
}

// ---- From other programs to the ones in here

struct Incoming {
  xcb_window_t window = XCB_NONE;
  int fd = -1;
  std::string data;
  bool parts = false, complete = false;
  wl_event_source* writer = nullptr;
  wl_event_source* timer = nullptr;
};
std::vector<Incoming*> incoming;

void finish(Incoming* in) {
  incoming.erase(std::remove(incoming.begin(), incoming.end(), in), incoming.end());
  if (in->writer != nullptr) wl_event_source_remove(in->writer);
  wl_event_source_remove(in->timer);
  close(in->fd);
  xcb_destroy_window(nest.x, in->window);
  delete in;
}

int write_on(int, uint32_t, void* data) {
  auto* in = static_cast<Incoming*>(data);
  while (!in->data.empty()) {
    const ssize_t count = write(in->fd, in->data.data(), in->data.size());
    if (count > 0) {
      in->data.erase(0, static_cast<size_t>(count));
      continue;
    }
    if (count < 0 && (errno == EAGAIN || errno == EINTR)) {
      if (in->writer == nullptr) {
        in->writer = wl_event_loop_add_fd(nest.loop, in->fd, WL_EVENT_WRITABLE, write_on, in);
      }
      return 0;
    }
    finish(in);
    return 0;
  }
  if (in->writer != nullptr) wl_event_source_remove(in->writer);
  in->writer = nullptr;
  if (in->complete) finish(in);
  return 0;
}

void fetch(const char* selection, const std::string& type,
           const std::vector<std::string>& all, int fd, xcb_timestamp_t time) {
  auto* in = new Incoming();
  in->fd = fd;
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
  in->window = xcb_generate_id(nest.x);
  const uint32_t events = XCB_EVENT_MASK_PROPERTY_CHANGE;
  xcb_create_window(nest.x, 0, in->window, nest.screen->root, -1, -1, 1, 1, 0,
                    XCB_WINDOW_CLASS_INPUT_ONLY, XCB_COPY_FROM_PARENT, XCB_CW_EVENT_MASK,
                    &events);
  // Its owner can be gone or stuck.
  in->timer = wl_event_loop_add_timer(
      nest.loop,
      [](void* data) {
        finish(static_cast<Incoming*>(data));
        return 0;
      },
      in);
  wl_event_source_timer_update(in->timer, 5000);
  incoming.push_back(in);
  xcb_convert_selection(nest.x, in->window, nest.atom(selection), target_of(type, all),
                        nest.atom("_TINTCADE_DATA"), time);
}

void read_part(Incoming* in) {
  auto* reply = xcb_get_property_reply(
      nest.x,
      xcb_get_property(nest.x, 1, in->window, nest.atom("_TINTCADE_DATA"), XCB_ATOM_ANY, 0,
                       0x1fffffff),
      nullptr);
  if (reply == nullptr) {
    finish(in);
    return;
  }
  wl_event_source_timer_update(in->timer, 5000);
  const auto size = static_cast<size_t>(xcb_get_property_value_length(reply));
  if (reply->type == nest.atom("INCR")) {
    in->parts = true;
  } else {
    in->data.append(static_cast<char*>(xcb_get_property_value(reply)), size);
    if (!in->parts || size == 0) in->complete = true;
  }
  free(reply);
  if (in->complete || !in->data.empty()) write_on(0, 0, in);
}

// ---- From the programs in here to others

struct Outgoing {
  xcb_selection_request_event_t request{};
  int fd = -1;
  std::string data;
  size_t sent = 0;
  bool parts = false;
  wl_event_source* reader = nullptr;
};
std::vector<Outgoing*> outgoing;

void reply_to(const xcb_selection_request_event_t& request, bool done) {
  xcb_selection_notify_event_t event{};
  event.response_type = XCB_SELECTION_NOTIFY;
  event.time = request.time;
  event.requestor = request.requestor;
  event.selection = request.selection;
  event.target = request.target;
  event.property = done ? request.property : static_cast<xcb_atom_t>(XCB_ATOM_NONE);
  xcb_send_event(nest.x, 0, request.requestor, 0, reinterpret_cast<const char*>(&event));
}

int read_on(int fd, uint32_t, void* data) {
  auto* out = static_cast<Outgoing*>(data);
  char bytes[16384];
  const ssize_t count = read(fd, bytes, sizeof(bytes));
  if (count > 0) {
    out->data.append(bytes, static_cast<size_t>(count));
    return 0;
  }
  if (count < 0 && (errno == EAGAIN || errno == EINTR)) return 0;
  wl_event_source_remove(out->reader);
  close(fd);
  const auto& request = out->request;
  // Not every reader copes with parts.
  const size_t most = xcb_get_maximum_request_length(nest.x) * size_t{4} - 256;
  if (out->data.size() <= most) {
    xcb_change_property(nest.x, XCB_PROP_MODE_REPLACE, request.requestor, request.property,
                        request.target, 8, static_cast<uint32_t>(out->data.size()),
                        out->data.data());
    reply_to(request, true);
    outgoing.erase(std::remove(outgoing.begin(), outgoing.end(), out), outgoing.end());
    delete out;
    return 0;
  }
  out->parts = true;
  const uint32_t events = XCB_EVENT_MASK_PROPERTY_CHANGE;
  xcb_change_window_attributes(nest.x, request.requestor, XCB_CW_EVENT_MASK, &events);
  const auto size = static_cast<uint32_t>(out->data.size());
  xcb_change_property(nest.x, XCB_PROP_MODE_REPLACE, request.requestor, request.property,
                      nest.atom("INCR"), 32, 1, &size);
  reply_to(request, true);
  return 0;
}

void send_part(Outgoing* out) {
  const size_t size = std::min(kPiece, out->data.size() - out->sent);
  xcb_change_property(nest.x, XCB_PROP_MODE_REPLACE, out->request.requestor,
                      out->request.property, out->request.target, 8,
                      static_cast<uint32_t>(size), out->data.data() + out->sent);
  out->sent += size;
  if (size > 0) return;
  outgoing.erase(std::remove(outgoing.begin(), outgoing.end(), out), outgoing.end());
  delete out;
}

void answer(const xcb_selection_request_event_t& event) {
  xcb_selection_request_event_t request = event;
  if (request.property == XCB_ATOM_NONE) request.property = request.target;
  const Selection& selection =
      request.selection == nest.atom(clipboard.name) ? clipboard : marked;
  if (selection.source == nullptr) {
    reply_to(request, false);
    return;
  }
  const std::vector<std::string>& types = selection.source->types;
  const auto text = std::find_if(types.begin(), types.end(), [](const std::string& one) {
    return one == kText || one == "UTF8_STRING" || one == "text/plain";
  });
  const std::string target = nest.atom_name(request.target);
  if (target == "TARGETS") {
    std::vector<uint32_t> all = {nest.atom("TARGETS"), nest.atom("TIMESTAMP")};
    for (const std::string& one : types) all.push_back(nest.atom(one));
    if (text != types.end()) all.push_back(nest.atom("UTF8_STRING"));
    xcb_change_property(nest.x, XCB_PROP_MODE_REPLACE, request.requestor, request.property,
                        XCB_ATOM_ATOM, 32, static_cast<uint32_t>(all.size()), all.data());
    reply_to(request, true);
    return;
  }
  if (target == "TIMESTAMP") {
    xcb_change_property(nest.x, XCB_PROP_MODE_REPLACE, request.requestor, request.property,
                        XCB_ATOM_INTEGER, 32, 1, &selection.since);
    reply_to(request, true);
    return;
  }
  auto type = std::find(types.begin(), types.end(), target);
  if (type == types.end() && (target == "UTF8_STRING" || target == "STRING" ||
                              target.compare(0, 10, "text/plain") == 0)) {
    type = text;
  }
  int ends[2];
  if (type == types.end() || pipe2(ends, O_CLOEXEC) != 0) {
    reply_to(request, false);
    return;
  }
  selection.source->send(*type, ends[1]);
  fcntl(ends[0], F_SETFL, O_NONBLOCK);
  auto* out = new Outgoing();
  out->request = request;
  out->fd = ends[0];
  outgoing.push_back(out);
  out->reader = wl_event_loop_add_fd(nest.loop, ends[0], WL_EVENT_READABLE, read_on, out);
}

// ---- Offers

struct Offer {
  Selection* selection = nullptr;  // Or what is dragged.
  std::vector<std::string> types;
};

void receive(Offer* offer, const char* type, int fd) {
  Selection* selection = offer->selection;
  Source* source = selection != nullptr ? selection->source : drag.source;
  if (source != nullptr) {
    source->send(type, fd);
  } else if (selection != nullptr) {
    fetch(selection->name, type, selection->types, fd, XCB_CURRENT_TIME);
  } else if (drag.outside) {
    fetch("XdndSelection", type, drag.types, fd, drag.time);
  } else {
    close(fd);
  }
}

void tell_other(const char* what, uint32_t flags, uint32_t action) {
  xcb_client_message_event_t event{};
  event.response_type = XCB_CLIENT_MESSAGE;
  event.format = 32;
  event.window = drag.from;
  event.type = nest.atom(what);
  event.data.data32[0] = drag.onto;
  event.data.data32[1] = flags;
  const bool status = std::strcmp(what, "XdndStatus") == 0;
  event.data.data32[status ? 4 : 2] = action;
  xcb_send_event(nest.x, 0, drag.from, 0, reinterpret_cast<const char*>(&event));
}

void leave_drag() {
  if (drag.over == nullptr) return;
  wl_client* client = wl_resource_get_client(drag.over->resource);
  for (wl_resource* one : devices) {
    if (wl_resource_get_client(one) == client) wl_data_device_send_leave(one);
  }
  drag.over = nullptr;
  if (!drag.dropped) drag.offer = nullptr;
}

void end_drag() {
  drag.icon_view.reset();
  drag = Drag();
}

const struct wl_data_offer_interface offer_requests = {
    [](wl_client*, wl_resource* resource, uint32_t, const char* type) {
      if (resource != drag.offer) return;
      drag.accepted = type != nullptr ? type : "";
      if (drag.source != nullptr) wl_data_source_send_target(drag.source->resource, type);
    },
    [](wl_client*, wl_resource* resource, const char* type, int32_t fd) {
      receive(from<Offer>(resource), type, fd);
    },
    destroy_resource,
    [](wl_client*, wl_resource* resource) {
      if (resource != drag.offer || !drag.dropped) return;
      if (drag.source != nullptr && wl_resource_get_version(drag.source->resource) >=
                                        WL_DATA_SOURCE_DND_FINISHED_SINCE_VERSION) {
        wl_data_source_send_dnd_finished(drag.source->resource);
      }
      if (drag.outside) tell_other("XdndFinished", 1, nest.atom("XdndActionCopy"));
      end_drag();
    },
    [](wl_client*, wl_resource* resource, uint32_t actions, uint32_t preferred) {
      if (resource != drag.offer) return;
      const uint32_t given = drag.source != nullptr
                                 ? drag.source->actions
                                 : static_cast<uint32_t>(WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY);
      const uint32_t both = actions & given;
      uint32_t action = both & preferred;
      for (uint32_t one = 1; action == 0 && one <= 4; one <<= 1) action = both & one;
      if (action == drag.action) return;
      drag.action = action;
      wl_data_offer_send_action(resource, action);
      if (drag.source != nullptr && wl_resource_get_version(drag.source->resource) >=
                                        WL_DATA_SOURCE_ACTION_SINCE_VERSION) {
        wl_data_source_send_action(drag.source->resource, action);
      }
    },
};

const struct zwp_primary_selection_offer_v1_interface primary_offer_requests = {
    [](wl_client*, wl_resource* resource, const char* type, int32_t fd) {
      receive(from<Offer>(resource), type, fd);
    },
    destroy_resource,
};

void offer_gone(wl_resource* resource) {
  if (resource == drag.offer) {
    const bool dropped = drag.dropped;
    if (dropped && drag.outside) tell_other("XdndFinished", 0, 0);
    drag.offer = nullptr;
    if (dropped) end_drag();
  }
  delete from<Offer>(resource);
}

wl_resource* make_offer(wl_resource* device, Selection* selection,
                        const std::vector<std::string>& types) {
  auto* offer = new Offer();
  offer->selection = selection;
  offer->types = types;
  wl_client* client = wl_resource_get_client(device);
  const int version = wl_resource_get_version(device);
  wl_resource* made = nullptr;
  if (selection != nullptr && selection->primary) {
    made = wl_resource_create(client, &zwp_primary_selection_offer_v1_interface, version, 0);
    wl_resource_set_implementation(made, &primary_offer_requests, offer, offer_gone);
    zwp_primary_selection_device_v1_send_data_offer(device, made);
    for (const std::string& one : types) {
      zwp_primary_selection_offer_v1_send_offer(made, one.c_str());
    }
  } else {
    made = wl_resource_create(client, &wl_data_offer_interface, version, 0);
    wl_resource_set_implementation(made, &offer_requests, offer, offer_gone);
    wl_data_device_send_data_offer(device, made);
    for (const std::string& one : types) wl_data_offer_send_offer(made, one.c_str());
  }
  return made;
}

void show_selection(Selection& selection, wl_resource* device) {
  const std::vector<std::string> types =
      selection.source != nullptr ? selection.source->types : offered(selection.types);
  wl_resource* offer =
      types.empty() ? nullptr : make_offer(device, &selection, types);
  if (selection.primary) {
    zwp_primary_selection_device_v1_send_selection(device, offer);
  } else {
    wl_data_device_send_selection(device, offer);
  }
}

void show_selection(Selection& selection) {
  if (focused == nullptr) return;
  for (wl_resource* one : selection.primary ? primary_devices : devices) {
    if (wl_resource_get_client(one) == focused) show_selection(selection, one);
  }
}

void hold(Selection& selection) {
  const xcb_window_t owner = selection.source != nullptr ? helper : static_cast<xcb_window_t>(XCB_NONE);
  selection.asked = xcb_set_selection_owner(nest.x, owner, nest.atom(selection.name),
                                            XCB_CURRENT_TIME)
                        .sequence;
}

void select(Selection& selection, Source* source) {
  if (selection.source == source) return;
  if (selection.source != nullptr) selection.source->cancel();
  selection.source = source;
  selection.types.clear();
  selection.since = nest.time;
  hold(selection);
  show_selection(selection);
}

void source_gone(wl_resource* resource) {
  auto* source = from<Source>(resource);
  for (Selection* one : {&clipboard, &marked}) {
    if (one->source != source) continue;
    one->source = nullptr;
    hold(*one);
    show_selection(*one);
  }
  if (drag.source == source) {
    leave_drag();
    end_drag();
  }
  delete source;
}

const struct wl_data_source_interface source_requests = {
    [](wl_client*, wl_resource* resource, const char* type) {
      from<Source>(resource)->types.push_back(type);
    },
    destroy_resource,
    [](wl_client*, wl_resource* resource, uint32_t actions) {
      from<Source>(resource)->actions = actions;
    },
};

const struct zwp_primary_selection_source_v1_interface primary_source_requests = {
    [](wl_client*, wl_resource* resource, const char* type) {
      from<Source>(resource)->types.push_back(type);
    },
    destroy_resource,
};

const struct wl_data_device_interface device_requests = {
    [](wl_client* client, wl_resource*, wl_resource* source, wl_resource*,
       wl_resource* icon, uint32_t) {
      if (!seat_pressed() || drag.active) return;
      end_drag();
      drag.active = true;
      drag.client = client;
      drag.source = source != nullptr ? from<Source>(source) : nullptr;
      if (icon != nullptr) {
        drag.icon = from<Surface>(icon);
        drag.icon->role = Role::drag;
      }
    },
    [](wl_client* client, wl_resource*, wl_resource* source, uint32_t) {
      if (client != focused) return;
      select(clipboard, source != nullptr ? from<Source>(source) : nullptr);
    },
    destroy_resource,
};

const struct zwp_primary_selection_device_v1_interface primary_device_requests = {
    [](wl_client* client, wl_resource*, wl_resource* source, uint32_t) {
      if (client != focused) return;
      select(marked, source != nullptr ? from<Source>(source) : nullptr);
    },
    destroy_resource,
};

const struct wl_data_device_manager_interface manager_requests = {
    [](wl_client* client, wl_resource* resource, uint32_t id) {
      auto* source = new Source();
      source->resource = wl_resource_create(client, &wl_data_source_interface,
                                            wl_resource_get_version(resource), id);
      wl_resource_set_implementation(source->resource, &source_requests, source,
                                     source_gone);
    },
    [](wl_client* client, wl_resource* resource, uint32_t id, wl_resource*) {
      wl_resource* made = wl_resource_create(client, &wl_data_device_interface,
                                             wl_resource_get_version(resource), id);
      wl_resource_set_implementation(made, &device_requests, nullptr, [](wl_resource* gone) {
        devices.erase(std::remove(devices.begin(), devices.end(), gone), devices.end());
      });
      devices.push_back(made);
      if (client == focused) show_selection(clipboard, made);
    },
};

const struct zwp_primary_selection_device_manager_v1_interface primary_manager_requests = {
    [](wl_client* client, wl_resource*, uint32_t id) {
      auto* source = new Source();
      source->primary = true;
      source->resource =
          wl_resource_create(client, &zwp_primary_selection_source_v1_interface, 1, id);
      wl_resource_set_implementation(source->resource, &primary_source_requests, source,
                                     source_gone);
    },
    [](wl_client* client, wl_resource*, uint32_t id, wl_resource*) {
      wl_resource* made =
          wl_resource_create(client, &zwp_primary_selection_device_v1_interface, 1, id);
      wl_resource_set_implementation(
          made, &primary_device_requests, nullptr, [](wl_resource* gone) {
            primary_devices.erase(
                std::remove(primary_devices.begin(), primary_devices.end(), gone),
                primary_devices.end());
          });
      primary_devices.push_back(made);
      if (client == focused) show_selection(marked, made);
    },
    destroy_resource,
};

void ask_types(const Selection& selection) {
  xcb_convert_selection(nest.x, helper, nest.atom(selection.name), nest.atom("TARGETS"),
                        nest.atom(std::string("_TINTCADE_") + selection.name),
                        XCB_CURRENT_TIME);
}

// Files and pictures from a program next to this one.
bool handle_drag(const xcb_client_message_event_t& event) {
  const std::string type = nest.atom_name(event.type);
  if (type.compare(0, 4, "Xdnd") != 0) return false;
  const uint32_t* data = event.data.data32;
  const auto found = nest.views.find(event.window);
  if (type == "XdndEnter") {
    leave_drag();
    end_drag();
    drag.active = drag.outside = true;
    drag.from = data[0];
    drag.onto = event.window;
    std::vector<uint32_t> atoms;
    if ((data[1] & 1) != 0) {
      atoms = x_property(drag.from, "XdndTypeList");
    } else {
      atoms.assign(data + 2, data + 5);
    }
    for (const uint32_t one : atoms) {
      if (one != XCB_ATOM_NONE) drag.types.push_back(nest.atom_name(one));
    }
    return true;
  }
  if (!drag.outside || drag.from != data[0]) return true;
  if (type == "XdndPosition" && found != nest.views.end()) {
    drag.time = data[3];
    auto* at = xcb_translate_coordinates_reply(
        nest.x,
        xcb_translate_coordinates(nest.x, nest.screen->root, event.window,
                                  static_cast<int16_t>(data[2] >> 16),
                                  static_cast<int16_t>(data[2] & 0xffff)),
        nullptr);
    if (at != nullptr) {
      drag_motion(found->second, at->dst_x / nest.scale, at->dst_y / nest.scale, now_ms());
      free(at);
    }
    const bool wanted = !drag.accepted.empty();
    tell_other("XdndStatus", wanted ? 3 : 2, wanted ? nest.atom("XdndActionCopy") : 0);
  } else if (type == "XdndLeave") {
    leave_drag();
    end_drag();
  } else if (type == "XdndDrop") {
    drag.time = data[2];
    drag_drop();
  }
  return true;
}

}  // namespace

void Source::send(const std::string& type, int fd) const {
  if (primary) {
    zwp_primary_selection_source_v1_send_send(resource, type.c_str(), fd);
  } else {
    wl_data_source_send_send(resource, type.c_str(), fd);
  }
  close(fd);
}

void Source::cancel() const {
  if (primary) {
    zwp_primary_selection_source_v1_send_cancelled(resource);
  } else {
    wl_data_source_send_cancelled(resource);
  }
}

void clipboard_focus(wl_client* client) {
  if (client == focused) return;
  focused = client;
  show_selection(clipboard);
  show_selection(marked);
}

bool dragging() { return drag.active && !drag.outside && !drag.dropped; }

void drag_motion(View* view, double x, double y, uint32_t time) {
  if (drag.icon != nullptr && drag.icon->mapped()) {
    auto* at = xcb_translate_coordinates_reply(
        nest.x,
        xcb_translate_coordinates(nest.x, view->window, nest.screen->root,
                                  static_cast<int16_t>(nest.px(x)),
                                  static_cast<int16_t>(nest.px(y))),
        nullptr);
    if (at != nullptr && drag.icon_view == nullptr) {
      drag.icon_view = std::make_unique<View>(
          drag.icon, nullptr, at->dst_x + 2, at->dst_y + 2, nest.px(drag.icon->width),
          nest.px(drag.icon->height), true);
      drag.icon_view->outline(true);
      xcb_map_window(nest.x, drag.icon_view->window);
    } else if (at != nullptr) {
      const uint32_t values[] = {static_cast<uint32_t>(at->dst_x + 2),
                                 static_cast<uint32_t>(at->dst_y + 2)};
      xcb_configure_window(nest.x, drag.icon_view->window,
                           XCB_CONFIG_WINDOW_X | XCB_CONFIG_WINDOW_Y, values);
    }
    free(at);
  }
  double sx = 0, sy = 0;
  Surface* next = surface_at(view, x, y, &sx, &sy);
  const bool inside = !drag.outside && drag.source == nullptr;
  if (next != nullptr && inside && wl_resource_get_client(next->resource) != drag.client) {
    next = nullptr;
  }
  wl_client* client = next != nullptr ? wl_resource_get_client(next->resource) : nullptr;
  if (next != drag.over) {
    leave_drag();
    drag.over = next;
    drag.accepted.clear();
    drag.action = 0;
    if (next == nullptr) return;
    const uint32_t serial = nest.serial();
    for (wl_resource* one : devices) {
      if (wl_resource_get_client(one) != client) continue;
      if (!inside) {
        drag.offer = make_offer(
            one, nullptr, drag.source != nullptr ? drag.source->types : offered(drag.types));
        if (wl_resource_get_version(drag.offer) >=
            WL_DATA_OFFER_SOURCE_ACTIONS_SINCE_VERSION) {
          wl_data_offer_send_source_actions(
              drag.offer, drag.source != nullptr
                              ? drag.source->actions
                              : static_cast<uint32_t>(WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY));
        }
      }
      wl_data_device_send_enter(one, serial, next->resource, wl_fixed_from_double(sx),
                                wl_fixed_from_double(sy), drag.offer);
    }
    return;
  }
  for (wl_resource* one : devices) {
    if (client != nullptr && wl_resource_get_client(one) == client) {
      wl_data_device_send_motion(one, time, wl_fixed_from_double(sx),
                                 wl_fixed_from_double(sy));
    }
  }
}

void drag_drop() {
  drag.icon_view.reset();
  drag.icon = nullptr;
  const bool inside = !drag.outside && drag.source == nullptr;
  const bool modern =
      drag.offer != nullptr && wl_resource_get_version(drag.offer) >= 3;
  if (drag.over != nullptr &&
      (inside || (!drag.accepted.empty() && (!modern || drag.action != 0)))) {
    wl_client* client = wl_resource_get_client(drag.over->resource);
    drag.dropped = !inside;
    for (wl_resource* one : devices) {
      if (wl_resource_get_client(one) == client) wl_data_device_send_drop(one);
    }
    if (drag.source != nullptr && wl_resource_get_version(drag.source->resource) >=
                                      WL_DATA_SOURCE_DND_DROP_PERFORMED_SINCE_VERSION) {
      wl_data_source_send_dnd_drop_performed(drag.source->resource);
    }
    leave_drag();
    if (inside) end_drag();
    return;
  }
  if (drag.source != nullptr) drag.source->cancel();
  if (drag.outside) tell_other("XdndFinished", 0, 0);
  leave_drag();
  end_drag();
}

void drag_forget(Surface* surface) {
  if (drag.over == surface) drag.over = nullptr;
  if (drag.icon == surface) {
    drag.icon = nullptr;
    drag.icon_view.reset();
  }
}

bool handle_clipboard(xcb_generic_event_t* event) {
  const uint8_t type = event->response_type & 0x7f;
  if (nest.xfixes_event != 0 && type == nest.xfixes_event + XCB_XFIXES_SELECTION_NOTIFY) {
    const auto* changed = reinterpret_cast<xcb_xfixes_selection_notify_event_t*>(event);
    Selection& selection =
        changed->selection == nest.atom(clipboard.name) ? clipboard : marked;
    if (changed->owner == helper) return true;
    // Programs give up what they copied before they copy something else. That
    // must not end the new one.
    if (static_cast<int32_t>(event->full_sequence - selection.asked) < 0) return true;
    if (selection.source != nullptr) selection.source->cancel();
    selection.source = nullptr;
    selection.types.clear();
    if (changed->owner != XCB_NONE) {
      ask_types(selection);
    } else {
      show_selection(selection);
    }
    return true;
  }
  switch (type) {
    case XCB_SELECTION_NOTIFY: {
      const auto* done = reinterpret_cast<xcb_selection_notify_event_t*>(event);
      if (done->requestor == helper) {
        Selection& selection =
            done->selection == nest.atom(clipboard.name) ? clipboard : marked;
        if (selection.source != nullptr) return true;
        selection.types.clear();
        if (done->property != XCB_ATOM_NONE) {
          for (const uint32_t one : x_property(helper, nest.atom_name(done->property))) {
            selection.types.push_back(nest.atom_name(one));
          }
        }
        show_selection(selection);
        return true;
      }
      for (Incoming* in : incoming) {
        if (in->window != done->requestor) continue;
        if (done->property == XCB_ATOM_NONE) {
          finish(in);
        } else {
          read_part(in);
        }
        break;
      }
      return true;
    }
    case XCB_SELECTION_REQUEST:
      answer(*reinterpret_cast<xcb_selection_request_event_t*>(event));
      return true;
    case XCB_PROPERTY_NOTIFY: {
      const auto* changed = reinterpret_cast<xcb_property_notify_event_t*>(event);
      for (Incoming* in : incoming) {
        if (in->window != changed->window) continue;
        if (in->parts && changed->state == XCB_PROPERTY_NEW_VALUE) read_part(in);
        return true;
      }
      if (changed->state != XCB_PROPERTY_DELETE) return false;
      for (Outgoing* out : outgoing) {
        if (!out->parts || out->request.requestor != changed->window ||
            out->request.property != changed->atom) {
          continue;
        }
        send_part(out);
        return true;
      }
      return false;
    }
    case XCB_CLIENT_MESSAGE:
      return handle_drag(*reinterpret_cast<xcb_client_message_event_t*>(event));
    default:
      return false;
  }
}

void init_clipboard() {
  helper = xcb_generate_id(nest.x);
  xcb_create_window(nest.x, 0, helper, nest.screen->root, -1, -1, 1, 1, 0,
                    XCB_WINDOW_CLASS_INPUT_ONLY, XCB_COPY_FROM_PARENT, 0, nullptr);
  const auto* extension = xcb_get_extension_data(nest.x, &xcb_xfixes_id);
  if (extension != nullptr && extension->present != 0) {
    nest.xfixes_event = extension->first_event;
    free(xcb_xfixes_query_version_reply(nest.x, xcb_xfixes_query_version(nest.x, 5, 0),
                                        nullptr));
    for (const Selection* one : {&clipboard, &marked}) {
      xcb_xfixes_select_selection_input(
          nest.x, helper, nest.atom(one->name),
          XCB_XFIXES_SELECTION_EVENT_MASK_SET_SELECTION_OWNER |
              XCB_XFIXES_SELECTION_EVENT_MASK_SELECTION_WINDOW_DESTROY |
              XCB_XFIXES_SELECTION_EVENT_MASK_SELECTION_CLIENT_CLOSE);
      ask_types(*one);
    }
  }
  wl_global_create(nest.display, &wl_data_device_manager_interface, 3, nullptr,
                   [](wl_client* client, void*, uint32_t version, uint32_t id) {
                     wl_resource* made =
                         wl_resource_create(client, &wl_data_device_manager_interface,
                                            static_cast<int>(version), id);
                     wl_resource_set_implementation(made, &manager_requests, nullptr, nullptr);
                   });
  wl_global_create(nest.display, &zwp_primary_selection_device_manager_v1_interface, 1,
                   nullptr, [](wl_client* client, void*, uint32_t, uint32_t id) {
                     wl_resource* made = wl_resource_create(
                         client, &zwp_primary_selection_device_manager_v1_interface, 1, id);
                     wl_resource_set_implementation(made, &primary_manager_requests, nullptr,
                                                    nullptr);
                   });
}
