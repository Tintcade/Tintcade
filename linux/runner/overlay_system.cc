#include "overlay_system.h"

#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <glib-unix.h>
#include <linux/input.h>
#include <signal.h>
#include <sys/ioctl.h>
#include <unistd.h>
#ifdef HAVE_XCB_PRESENT
#include <xcb/present.h>
#include <xcb/xcb.h>
#endif

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <utility>

namespace {

std::string read_line(const std::string& path) {
  std::ifstream file(path);
  std::string line;
  std::getline(file, line);
  return line;
}

int read_int(const std::string& path, int fallback) {
  const std::string line = read_line(path);
  return line.empty() ? fallback : std::atoi(line.c_str());
}

// The entries of a folder that start with prefix, in natural order.
std::vector<std::string> list(const std::string& folder, const char* prefix) {
  std::vector<std::string> names;
  DIR* dir = opendir(folder.c_str());
  if (dir == nullptr) return names;
  while (const dirent* entry = readdir(dir)) {
    if (g_str_has_prefix(entry->d_name, prefix) && entry->d_name[0] != '.') {
      names.push_back(entry->d_name);
    }
  }
  closedir(dir);
  std::sort(names.begin(), names.end(),
            [](const std::string& a, const std::string& b) {
              return strverscmp(a.c_str(), b.c_str()) < 0;
            });
  return names;
}

}  // namespace

// ---------------------------------------------------------------------------
// Load and temperature.

SystemMonitor::~SystemMonitor() { release(); }

void SystemMonitor::release() {
  nvml_tried_ = false;
  nvml_device_ = nullptr;
  if (nvml_ == nullptr) return;
  if (auto* shutdown = reinterpret_cast<int (*)()>(dlsym(nvml_, "nvmlShutdown"))) {
    shutdown();
  }
  dlclose(nvml_);
  nvml_ = nullptr;
}

void SystemMonitor::read_cpu() {
  std::ifstream file("/proc/stat");
  std::string label;
  guint64 value = 0, total = 0, idle = 0;
  file >> label;
  // user nice system idle iowait irq softirq steal; guest time is in user.
  for (int i = 0; i < 8 && file >> value; ++i) {
    total += value;
    if (i == 3 || i == 4) idle += value;
  }
  if (label != "cpu" || total == 0) return;
  if (total_ != 0 && total > total_) {
    const double busy = 1.0 - static_cast<double>(idle - idle_) / (total - total_);
    cpu = std::clamp<int>(std::lround(busy * 100), 0, 100);
  }
  total_ = total;
  idle_ = idle;
}

void SystemMonitor::read_memory() {
  std::ifstream file("/proc/meminfo");
  std::string line;
  double total = 0, available = 0;
  while ((total == 0 || available == 0) && std::getline(file, line)) {
    std::sscanf(line.c_str(), "MemTotal: %lf", &total);
    std::sscanf(line.c_str(), "MemAvailable: %lf", &available);
  }
  memory = total > 0 ? std::lround((1 - available / total) * 100) : -1;
}

bool SystemMonitor::read_nvidia() {
  if (!nvml_tried_) {
    nvml_tried_ = true;
    nvml_ = dlopen("libnvidia-ml.so.1", RTLD_LAZY | RTLD_LOCAL);
    if (nvml_ != nullptr) {
      auto* init = reinterpret_cast<int (*)()>(dlsym(nvml_, "nvmlInit_v2"));
      auto* device = reinterpret_cast<int (*)(unsigned int, void**)>(
          dlsym(nvml_, "nvmlDeviceGetHandleByIndex_v2"));
      if (init == nullptr || device == nullptr || init() != 0 ||
          device(0, &nvml_device_) != 0) {
        nvml_device_ = nullptr;
      }
    }
  }
  if (nvml_device_ == nullptr) return false;
  struct {
    unsigned int gpu, memory;
  } load{};
  unsigned int degrees = 0;
  auto* get_load = reinterpret_cast<int (*)(void*, void*)>(
      dlsym(nvml_, "nvmlDeviceGetUtilizationRates"));
  auto* get_temperature = reinterpret_cast<int (*)(void*, int, unsigned int*)>(
      dlsym(nvml_, "nvmlDeviceGetTemperature"));
  if (get_load != nullptr && get_load(nvml_device_, &load) == 0) gpu = load.gpu;
  if (get_temperature != nullptr &&
      get_temperature(nvml_device_, 0, &degrees) == 0) {
    temperature = degrees;
    temperature_of = "GPU";
  }
  return gpu >= 0;
}

void SystemMonitor::read_sysfs_gpu() {
  const std::string cards = "/sys/class/drm/";
  for (const std::string& card : list(cards, "card")) {
    const std::string device = cards + card + "/device/";
    const int busy = read_int(device + "gpu_busy_percent", -1);
    if (busy < 0) continue;
    gpu = busy;
    for (const std::string& monitor : list(device + "hwmon", "hwmon")) {
      const int value =
          read_int(device + "hwmon/" + monitor + "/temp1_input", -1);
      if (value > 0) {
        temperature = value / 1000;
        temperature_of = "GPU";
      }
    }
    return;
  }
}

void SystemMonitor::read_cpu_temperature() {
  const std::string monitors = "/sys/class/hwmon/";
  for (const std::string& monitor : list(monitors, "hwmon")) {
    const std::string name = read_line(monitors + monitor + "/name");
    if (name != "coretemp" && name != "k10temp" && name != "zenpower" &&
        name != "cpu_thermal") {
      continue;
    }
    const int value = read_int(monitors + monitor + "/temp1_input", -1);
    if (value <= 0) continue;
    temperature = value / 1000;
    temperature_of = "CPU";
    return;
  }
}

void SystemMonitor::update() {
  gpu = temperature = -1;
  read_cpu();
  read_memory();
  if (!read_nvidia()) read_sysfs_gpu();
  if (temperature < 0) read_cpu_temperature();
}

// ---------------------------------------------------------------------------
// Frames.

#ifdef HAVE_XCB_PRESENT
static xcb_connection_t* xcb(void* connection) {
  return static_cast<xcb_connection_t*>(connection);
}

void FrameCounter::select(guint32 window, int depth) {
  if (depth > 4 || frames_.size() >= 32) return;
  xcb_connection_t* c = xcb(connection_);
  // The window can disappear at any time, which only makes this fail.
  xcb_generic_error_t* error = xcb_request_check(
      c, xcb_present_select_input_checked(
             c, xcb_generate_id(c), window,
             XCB_PRESENT_EVENT_MASK_COMPLETE_NOTIFY));
  if (error != nullptr) {
    std::free(error);
    return;
  }
  frames_[window] = 0;
  xcb_query_tree_reply_t* tree =
      xcb_query_tree_reply(c, xcb_query_tree(c, window), nullptr);
  if (tree == nullptr) return;
  const xcb_window_t* children = xcb_query_tree_children(tree);
  for (int i = 0; i < xcb_query_tree_children_length(tree); ++i) {
    select(children[i], depth + 1);
  }
  std::free(tree);
}

void FrameCounter::read() {
  while (xcb_generic_event_t* event = xcb_poll_for_event(xcb(connection_))) {
    const auto* frame =
        reinterpret_cast<xcb_present_complete_notify_event_t*>(event);
    if ((event->response_type & 0x7f) == XCB_GE_GENERIC &&
        frame->extension == opcode_ &&
        frame->event_type == XCB_PRESENT_COMPLETE_NOTIFY &&
        frame->kind == XCB_PRESENT_COMPLETE_KIND_PIXMAP) {
      ++frames_[frame->window];
    }
    std::free(event);
  }
}

void FrameCounter::watch(guint32 window) {
  if (window == window_) return;
  if (source_ != 0) g_source_remove(source_);
  // Dropping the connection also drops every selection made with it.
  if (connection_ != nullptr) xcb_disconnect(xcb(connection_));
  source_ = 0;
  connection_ = nullptr;
  frames_.clear();
  window_ = window;
  if (window == 0) return;
  xcb_connection_t* c = xcb_connect(nullptr, nullptr);
  connection_ = c;
  if (xcb_connection_has_error(c)) return;
  const xcb_query_extension_reply_t* present =
      xcb_get_extension_data(c, &xcb_present_id);
  if (present == nullptr || !present->present) return;
  opcode_ = present->major_opcode;
  std::free(xcb_present_query_version_reply(
      c, xcb_present_query_version(c, 1, 0), nullptr));
  select(window, 0);
  since_ = g_get_monotonic_time();
  source_ = g_unix_fd_add(
      xcb_get_file_descriptor(c),
      static_cast<GIOCondition>(G_IO_IN | G_IO_HUP | G_IO_ERR),
      [](gint, GIOCondition, gpointer data) -> gboolean {
        auto* self = static_cast<FrameCounter*>(data);
        self->read();
        if (!xcb_connection_has_error(xcb(self->connection_))) {
          return G_SOURCE_CONTINUE;
        }
        self->source_ = 0;
        return G_SOURCE_REMOVE;
      },
      this);
}

int FrameCounter::take() {
  if (source_ == 0) return -1;
  // Replies read elsewhere can leave events in the queue.
  read();
  const gint64 now = g_get_monotonic_time();
  const double seconds = (now - since_) / static_cast<double>(G_USEC_PER_SEC);
  int most = 0;
  for (auto& window : frames_) {
    most = std::max(most, window.second);
    window.second = 0;
  }
  since_ = now;
  return most == 0 || seconds <= 0 ? -1 : std::lround(most / seconds);
}
#else
void FrameCounter::watch(guint32 window) { window_ = window; }
int FrameCounter::take() { return -1; }
#endif

FrameCounter::~FrameCounter() { watch(0); }

// ---------------------------------------------------------------------------
// Controller.

static const char* button_name(int code, bool playstation) {
  switch (code) {
    case BTN_SOUTH:
      return playstation ? "Cross" : "A";
    case BTN_EAST:
      return playstation ? "Circle" : "B";
    case BTN_NORTH:
      return playstation ? "Triangle" : "X";
    case BTN_WEST:
      return playstation ? "Square" : "Y";
    case BTN_TL:
      return "Left bumper";
    case BTN_TR:
      return "Right bumper";
    case BTN_TL2:
      return "Left trigger";
    case BTN_TR2:
      return "Right trigger";
    case BTN_SELECT:
      return "Select";
    case BTN_START:
      return "Start";
    case BTN_MODE:
      return "Guide";
    case BTN_THUMBL:
      return "Left stick press";
    case BTN_THUMBR:
      return "Right stick press";
    case BTN_DPAD_UP:
      return "D-pad up";
    case BTN_DPAD_DOWN:
      return "D-pad down";
    case BTN_DPAD_LEFT:
      return "D-pad left";
    case BTN_DPAD_RIGHT:
      return "D-pad right";
    default:
      return nullptr;
  }
}

static bool has_bit(const unsigned char* bits, int bit) {
  return bits[bit / 8] & (1 << (bit % 8));
}

Controller::~Controller() { stop(); }

bool Controller::update() {
  const std::string inputs = "/sys/class/input/";
  std::string found;
  std::string folder;
  for (const std::string& joystick : list(inputs, "js")) {
    const std::string device = inputs + joystick + "/device/";
    const std::vector<std::string> events = list(device, "event");
    if (events.empty()) continue;
    // Steam adds a virtual pad of its own for every real one.
    const bool copy = read_line(device + "id/vendor") == "28de" &&
                      read_line(device + "id/product") == "11ff";
    if (copy && !found.empty()) continue;
    found = "/dev/input/" + events[0];
    folder = device;
    if (!copy) break;
  }
  int charge = -1;
  for (const std::string& supply : list(folder + "device/power_supply", "")) {
    if (folder.empty()) break;
    charge = read_int(folder + "device/power_supply/" + supply + "/capacity", -1);
  }
  const bool changed = found != device_ || charge != battery;
  battery = charge;
  if (found != device_) {
    auto changed_handler = changed_;
    stop();
    device_ = found;
    connected = !found.empty();
    name = connected ? read_line(folder + "name") : "";
    if (changed_handler) listen(changed_handler);
  }
  return changed;
}

void Controller::listen(std::function<void()> changed) {
  stop();
  changed_ = std::move(changed);
  can_rumble = false;
  if (device_.empty()) return;
  fd_ = open(device_.c_str(), O_RDWR | O_NONBLOCK | O_CLOEXEC);
  if (fd_ < 0) fd_ = open(device_.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  if (fd_ < 0) return;
  unsigned char axes[ABS_CNT / 8 + 1] = {};
  unsigned char effects[FF_CNT / 8 + 1] = {};
  ioctl(fd_, EVIOCGBIT(EV_ABS, sizeof(axes)), axes);
  ioctl(fd_, EVIOCGBIT(EV_FF, sizeof(effects)), effects);
  can_rumble = has_bit(effects, FF_RUMBLE);
  right_on_z_ = !has_bit(axes, ABS_RX);
  for (const int axis : {ABS_X, ABS_Y, ABS_Z, ABS_RX, ABS_RY, ABS_RZ}) {
    input_absinfo info{};
    if (has_bit(axes, axis) && ioctl(fd_, EVIOCGABS(axis), &info) == 0) {
      ranges_[axis] = {info.minimum, info.maximum};
    }
  }
  source_ = g_unix_fd_add(
      fd_, static_cast<GIOCondition>(G_IO_IN | G_IO_HUP | G_IO_ERR),
      [](gint, GIOCondition condition, gpointer data) -> gboolean {
        auto* self = static_cast<Controller*>(data);
        if (condition & (G_IO_HUP | G_IO_ERR)) {
          self->source_ = 0;
          return G_SOURCE_REMOVE;
        }
        self->read();
        return G_SOURCE_CONTINUE;
      },
      this);
}

void Controller::read() {
  input_event events[32];
  bool changed = false;
  ssize_t size = 0;
  while ((size = ::read(fd_, events, sizeof(events))) > 0) {
    for (size_t i = 0; i < size / sizeof(input_event); ++i) {
      const input_event& event = events[i];
      if (event.type == EV_KEY && event.value == 1) {
        const char* button =
            button_name(event.code, name.find("Sony") != std::string::npos ||
                                        name.find("DualSense") != std::string::npos);
        last_button = button != nullptr
                          ? button
                          : "Button " + std::to_string(event.code - BTN_MISC);
        changed = true;
      } else if (event.type == EV_ABS && event.value != 0 &&
                 (event.code == ABS_HAT0X || event.code == ABS_HAT0Y)) {
        const bool negative = event.value < 0;
        last_button = event.code == ABS_HAT0X
                          ? (negative ? "D-pad left" : "D-pad right")
                          : (negative ? "D-pad up" : "D-pad down");
        changed = true;
      } else if (event.type == EV_ABS) {
        const int code = event.code;
        const int stick = code == ABS_X                           ? 0
                          : code == ABS_Y                         ? 1
                          : code == (right_on_z_ ? ABS_Z : ABS_RX) ? 2
                          : code == (right_on_z_ ? ABS_RZ : ABS_RY)
                              ? 3
                              : -1;
        const auto range = ranges_.find(code);
        if (stick < 0 || range == ranges_.end()) continue;
        const double low = range->second.first, high = range->second.second;
        if (high <= low) continue;
        sticks[stick] = (event.value - low) / (high - low) * 2 - 1;
        changed = true;
      }
    }
  }
  if (changed && changed_) changed_();
}

void Controller::stop() {
  if (source_ != 0) g_source_remove(source_);
  // Closing the device also ends an effect that is still playing.
  if (fd_ >= 0) close(fd_);
  source_ = 0;
  fd_ = -1;
  effect_ = -1;
  ranges_.clear();
  std::fill(std::begin(sticks), std::end(sticks), 0.0);
  last_button.clear();
  changed_ = nullptr;
}

bool Controller::rumble() {
  if (fd_ < 0 || !can_rumble) return false;
  ff_effect effect{};
  effect.type = FF_RUMBLE;
  effect.id = effect_;
  effect.replay.length = 400;
  effect.u.rumble.strong_magnitude = 0xb000;
  effect.u.rumble.weak_magnitude = 0xb000;
  if (ioctl(fd_, EVIOCSFF, &effect) < 0) return false;
  effect_ = effect.id;
  input_event play{};
  play.type = EV_FF;
  play.code = effect_;
  play.value = 1;
  return write(fd_, &play, sizeof(play)) == sizeof(play);
}

// ---------------------------------------------------------------------------
// Music.

constexpr char kMprisPrefix[] = "org.mpris.MediaPlayer2.";
constexpr char kMprisPath[] = "/org/mpris/MediaPlayer2";
constexpr char kMprisPlayer[] = "org.mpris.MediaPlayer2.Player";

struct PlayerCall {
  MediaPlayer* self;
  std::string name;
};

MediaPlayer::MediaPlayer(std::function<void()> changed)
    : cancel_(g_cancellable_new()), changed_(std::move(changed)) {}

MediaPlayer::~MediaPlayer() {
  g_cancellable_cancel(cancel_);
  g_object_unref(cancel_);
  if (bus_ != nullptr) g_object_unref(bus_);
}

void MediaPlayer::lose() {
  if (!available) return;
  available = playing = false;
  bus_name_.clear();
  changed_();
}

void MediaPlayer::update() {
  if (bus_ == nullptr) {
    bus_ = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    if (bus_ == nullptr) return;
    // The bus going away must not take the overlay with it.
    g_dbus_connection_set_exit_on_close(bus_, FALSE);
  }
  g_dbus_connection_call(
      bus_, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "ListNames", nullptr, G_VARIANT_TYPE("(as)"),
      G_DBUS_CALL_FLAGS_NONE, 2000, cancel_,
      [](GObject* source, GAsyncResult* result, gpointer data) {
        GError* error = nullptr;
        GVariant* reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source),
                                                        result, &error);
        if (reply == nullptr) {
          g_clear_error(&error);
          return;
        }
        auto* self = static_cast<MediaPlayer*>(data);
        self->candidates_.clear();
        GVariantIter* names = nullptr;
        const gchar* name = nullptr;
        g_variant_get(reply, "(as)", &names);
        while (g_variant_iter_next(names, "&s", &name)) {
          if (!g_str_has_prefix(name, kMprisPrefix)) continue;
          // Stay with the current player unless another one is playing.
          if (self->bus_name_ == name) {
            self->candidates_.insert(self->candidates_.begin(), name);
          } else {
            self->candidates_.push_back(name);
          }
        }
        g_variant_iter_free(names);
        g_variant_unref(reply);
        if (self->candidates_.empty() ||
            self->candidates_.front() != self->bus_name_) {
          self->lose();
        }
        for (const std::string& candidate : self->candidates_) {
          self->query(candidate);
        }
      },
      this);
}

void MediaPlayer::query(const std::string& name) {
  g_dbus_connection_call(
      bus_, name.c_str(), kMprisPath, "org.freedesktop.DBus.Properties", "GetAll",
      g_variant_new("(s)", kMprisPlayer), G_VARIANT_TYPE("(a{sv})"),
      G_DBUS_CALL_FLAGS_NO_AUTO_START, 2000, cancel_,
      [](GObject* source, GAsyncResult* result, gpointer data) {
        auto* call = static_cast<PlayerCall*>(data);
        GVariant* reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source),
                                                        result, nullptr);
        if (reply != nullptr) {
          GVariant* properties = g_variant_get_child_value(reply, 0);
          call->self->apply(properties, call->name);
          g_variant_unref(properties);
          g_variant_unref(reply);
        }
        delete call;
      },
      new PlayerCall{this, name});
}

static std::string variant_text(GVariant* dictionary, const char* key) {
  const gchar* text = nullptr;
  return g_variant_lookup(dictionary, key, "&s", &text) ? text : "";
}

static bool variant_flag(GVariant* dictionary, const char* key) {
  gboolean value = FALSE;
  return g_variant_lookup(dictionary, key, "b", &value) && value;
}

static gint64 variant_number(GVariant* dictionary, const char* key) {
  GVariant* value = g_variant_lookup_value(dictionary, key, nullptr);
  if (value == nullptr) return 0;
  // Players disagree about the type of these.
  gint64 number = 0;
  if (g_variant_is_of_type(value, G_VARIANT_TYPE_INT64)) {
    number = g_variant_get_int64(value);
  } else if (g_variant_is_of_type(value, G_VARIANT_TYPE_UINT64)) {
    number = static_cast<gint64>(g_variant_get_uint64(value));
  } else if (g_variant_is_of_type(value, G_VARIANT_TYPE_INT32)) {
    number = g_variant_get_int32(value);
  } else if (g_variant_is_of_type(value, G_VARIANT_TYPE_DOUBLE)) {
    number = static_cast<gint64>(g_variant_get_double(value));
  }
  g_variant_unref(value);
  return std::max<gint64>(0, number);
}

void MediaPlayer::apply(GVariant* properties, const std::string& from) {
  const std::string status = variant_text(properties, "PlaybackStatus");
  const bool plays = status == "Playing";
  if (from != bus_name_ && available && (playing || !plays)) return;
  GVariant* metadata = g_variant_lookup_value(properties, "Metadata",
                                              G_VARIANT_TYPE_VARDICT);
  std::string new_title, new_artist, new_art, new_track;
  gint64 new_length = 0;
  if (metadata != nullptr) {
    new_title = variant_text(metadata, "xesam:title");
    new_art = variant_text(metadata, "mpris:artUrl");
    new_length = variant_number(metadata, "mpris:length");
    GVariant* track = g_variant_lookup_value(metadata, "mpris:trackid", nullptr);
    if (track != nullptr) {
      if (g_variant_is_of_type(track, G_VARIANT_TYPE_OBJECT_PATH) ||
          g_variant_is_of_type(track, G_VARIANT_TYPE_STRING)) {
        new_track = g_variant_get_string(track, nullptr);
      }
      g_variant_unref(track);
    }
    gchar** artists = nullptr;
    if (g_variant_lookup(metadata, "xesam:artist", "^as", &artists)) {
      gchar* joined = g_strjoinv(", ", artists);
      new_artist = joined;
      g_free(joined);
      g_strfreev(artists);
    }
    g_variant_unref(metadata);
  }
  if (new_title.empty() && status != "Playing" && status != "Paused") {
    if (from == bus_name_) lose();
    return;
  }
  if (g_str_has_prefix(new_art.c_str(), "file://")) {
    gchar* path = g_filename_from_uri(new_art.c_str(), nullptr, nullptr);
    new_art = path != nullptr ? path : "";
    g_free(path);
  }
  bus_name_ = from;
  available = true;
  playing = plays;
  title = new_title.empty() ? "Unknown track" : new_title;
  artist = new_artist;
  art = new_art;
  track_ = new_track;
  length = new_length;
  position = variant_number(properties, "Position");
  can_next = variant_flag(properties, "CanGoNext");
  can_previous = variant_flag(properties, "CanGoPrevious");
  if (!g_variant_lookup(properties, "Volume", "d", &volume)) volume = -1;
  can_seek = variant_flag(properties, "CanSeek") && length > 0 &&
             g_variant_is_object_path(track_.c_str());
  player = from.substr(std::strlen(kMprisPrefix));
  player = player.substr(0, player.find('.'));
  if (!player.empty()) player[0] = g_ascii_toupper(player[0]);
  changed_();
}

void MediaPlayer::control(const char* method) {
  if (!available) return;
  g_dbus_connection_call(bus_, bus_name_.c_str(), kMprisPath, kMprisPlayer,
                         method, nullptr, nullptr,
                         G_DBUS_CALL_FLAGS_NO_AUTO_START, 2000, nullptr, nullptr,
                         nullptr);
}

void MediaPlayer::set_volume(double value) {
  if (!available || volume < 0) return;
  volume = std::clamp(value, 0.0, 1.0);
  g_dbus_connection_call(
      bus_, bus_name_.c_str(), kMprisPath, "org.freedesktop.DBus.Properties", "Set",
      g_variant_new("(ssv)", kMprisPlayer, "Volume", g_variant_new_double(volume)),
      nullptr, G_DBUS_CALL_FLAGS_NO_AUTO_START, 2000, nullptr, nullptr, nullptr);
}

void MediaPlayer::seek(double fraction) {
  if (!available || !can_seek) return;
  position = static_cast<gint64>(std::clamp(fraction, 0.0, 1.0) * length);
  g_dbus_connection_call(
      bus_, bus_name_.c_str(), kMprisPath, kMprisPlayer, "SetPosition",
      g_variant_new("(ox)", track_.c_str(), position), nullptr,
      G_DBUS_CALL_FLAGS_NO_AUTO_START, 2000, nullptr, nullptr, nullptr);
}

// ---------------------------------------------------------------------------
// Recording.

constexpr char kRecorder[] = "gpu-screen-recorder";

Recorder::Recorder(Report report) : report_(std::move(report)) {}

Recorder::~Recorder() {
  if (process_ == nullptr) return;
  g_cancellable_cancel(cancel_);
  g_subprocess_send_signal(process_, SIGINT);
  g_object_unref(output_);
  g_object_unref(process_);
  g_object_unref(cancel_);
}

bool Recorder::installed() {
  gchar* path = g_find_program_in_path(kRecorder);
  const bool found = path != nullptr;
  g_free(path);
  return found;
}

// Capturing a monitor directly needs no permission dialog, but not every
// desktop allows it. Lines look like "DP-1|1920x1080" or "portal".
static std::string capture_target(const std::string& monitor) {
  gchar* output = nullptr;
  const gchar* argv[] = {kRecorder, "--list-capture-options", nullptr};
  std::string target = "portal";
  std::vector<std::string> monitors;
  if (g_spawn_sync(nullptr, const_cast<gchar**>(argv), nullptr,
                   static_cast<GSpawnFlags>(G_SPAWN_SEARCH_PATH |
                                            G_SPAWN_STDERR_TO_DEV_NULL),
                   nullptr, nullptr, &output, nullptr, nullptr, nullptr)) {
    gchar** lines = g_strsplit(output, "\n", -1);
    for (gchar** line = lines; *line != nullptr; ++line) {
      gchar* bar = std::strchr(*line, '|');
      if (bar != nullptr) monitors.emplace_back(*line, bar);
    }
    g_strfreev(lines);
  }
  g_free(output);
  if (monitors.size() == 1) return monitors[0];
  return std::find(monitors.begin(), monitors.end(), monitor) != monitors.end()
             ? monitor
             : target;
}

void Recorder::start(const std::string& folder, const std::string& monitor) {
  if (process_ != nullptr) return;
  if (g_mkdir_with_parents(folder.c_str(), 0755) != 0) {
    report_(false, "Could not create the folder for clips.");
    return;
  }
  const std::string target = capture_target(monitor);
  const std::string length = std::to_string(seconds);
  GError* error = nullptr;
  process_ = g_subprocess_new(
      static_cast<GSubprocessFlags>(G_SUBPROCESS_FLAGS_STDOUT_PIPE |
                                    G_SUBPROCESS_FLAGS_STDERR_SILENCE),
      &error, kRecorder, "-w", target.c_str(), "-f", "60", "-r", length.c_str(),
      "-c", "mp4", "-a", "default_output", "-o", folder.c_str(), nullptr);
  if (process_ == nullptr) {
    report_(false, error->message);
    g_clear_error(&error);
    return;
  }
  stopping_ = false;
  started_ = g_get_monotonic_time();
  cancel_ = g_cancellable_new();
  output_ = g_data_input_stream_new(g_subprocess_get_stdout_pipe(process_));
  g_data_input_stream_read_line_async(output_, G_PRIORITY_DEFAULT, cancel_,
                                      on_line, this);
  g_subprocess_wait_async(process_, cancel_, on_exit, this);
}

void Recorder::on_line(GObject* source, GAsyncResult* result, gpointer data) {
  GError* error = nullptr;
  gchar* line = g_data_input_stream_read_line_finish(G_DATA_INPUT_STREAM(source),
                                                     result, nullptr, &error);
  if (error != nullptr || line == nullptr) {
    g_clear_error(&error);
    return;
  }
  auto* self = static_cast<Recorder*>(data);
  if (line[0] == '/') self->report_(true, line);
  g_free(line);
  if (self->output_ == nullptr) return;
  g_data_input_stream_read_line_async(self->output_, G_PRIORITY_DEFAULT,
                                      self->cancel_, on_line, self);
}

void Recorder::on_exit(GObject* source, GAsyncResult* result, gpointer data) {
  GError* error = nullptr;
  g_subprocess_wait_finish(G_SUBPROCESS(source), result, &error);
  if (error != nullptr) {
    const bool cancelled = g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED);
    g_clear_error(&error);
    if (cancelled) return;
  }
  auto* self = static_cast<Recorder*>(data);
  const bool wanted = self->stopping_;
  g_cancellable_cancel(self->cancel_);
  g_clear_object(&self->output_);
  g_clear_object(&self->process_);
  g_clear_object(&self->cancel_);
  self->started_ = 0;
  self->report_(false, wanted ? "Recording stopped." : "Recording could not start.");
}

void Recorder::save() {
  if (process_ != nullptr) g_subprocess_send_signal(process_, SIGUSR1);
}

void Recorder::stop() {
  if (process_ == nullptr) return;
  stopping_ = true;
  g_subprocess_send_signal(process_, SIGINT);
}
