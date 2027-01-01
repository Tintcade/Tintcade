#include "couch_mode.h"

#include "pads.h"

#include <dirent.h>
#include <fcntl.h>
#include <glib-unix.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstdlib>
#include <fstream>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

namespace {

// How long a direction is held before it repeats, and how often it does then.
constexpr guint kRepeatAfter = 380;
constexpr guint kRepeatEvery = 105;

std::string read_line(const std::string& path) {
  std::string line;
  std::getline(std::ifstream(path), line);
  return line;
}

// Whether the keys of a device, as the kernel lists them, have [code]. This way
// no keyboard or mouse is ever opened.
bool lists_key(const std::string& capabilities, int code) {
  constexpr int kBits = sizeof(long) * 8;
  std::vector<std::string> words;
  size_t at = 0;
  while (at < capabilities.size()) {
    size_t end = capabilities.find(' ', at);
    if (end == std::string::npos) end = capabilities.size();
    if (end > at) words.push_back(capabilities.substr(at, end - at));
    at = end + 1;
  }
  const size_t word = code / kBits;
  if (word >= words.size()) return false;
  const unsigned long bits =
      std::strtoul(words[words.size() - 1 - word].c_str(), nullptr, 16);
  return (bits >> (code % kBits)) & 1;
}

class Pads {
 public:
  explicit Pads(FlMethodChannel* channel) : channel_(channel) {}

  void start() {
    if (watch_ >= 0) return;
    watch_ = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (watch_ < 0) return;
    // Who may read a new device is only settled a moment after it is there.
    inotify_add_watch(watch_, "/dev/input", IN_CREATE | IN_ATTRIB | IN_DELETE);
    watch_source_ = g_unix_fd_add(
        watch_, G_IO_IN,
        [](gint fd, GIOCondition, gpointer data) -> gboolean {
          char ignored[4096];
          while (read(fd, ignored, sizeof(ignored)) > 0) {
          }
          auto* self = static_cast<Pads*>(data);
          if (self->look_ != 0) g_source_remove(self->look_);
          self->look_ = g_timeout_add(
              300,
              [](gpointer data) -> gboolean {
                auto* self = static_cast<Pads*>(data);
                self->look_ = 0;
                self->look();
                return G_SOURCE_REMOVE;
              },
              self);
          return G_SOURCE_CONTINUE;
        },
        this);
    look();
  }

  void rumble(double strong, double weak, int milliseconds) {
    for (const auto& pad : pads_) {
      if (pad->fd != last_) continue;
      const auto part = [](double value) {
        return static_cast<__u16>(std::clamp(value, 0.0, 1.0) * 0xffff);
      };
      ff_effect effect{};
      effect.type = FF_RUMBLE;
      effect.id = static_cast<__s16>(pad->effect);
      effect.u.rumble.strong_magnitude = part(strong);
      effect.u.rumble.weak_magnitude = part(weak);
      effect.replay.length =
          static_cast<__u16>(std::clamp(milliseconds, 0, 1000));
      if (ioctl(pad->fd, EVIOCSFF, &effect) < 0) return;
      pad->effect = effect.id;
      input_event play{};
      play.type = EV_FF;
      play.code = static_cast<__u16>(effect.id);
      play.value = 1;
      if (write(pad->fd, &play, sizeof(play)) < 0) return;
    }
  }

  void stop() {
    if (watch_ < 0) return;
    g_source_remove(watch_source_);
    if (look_ != 0) g_source_remove(look_);
    look_ = 0;
    close(watch_);
    watch_ = -1;
    hold("");
    pads_.clear();
  }

  // Also tells where every stick and trigger is, as often as the screen needs
  // it. Not without start().
  void watch(bool on) {
    if (tell_ != 0) g_source_remove(tell_);
    tell_ = 0;
    if (!on) return;
    for (const auto& pad : pads_) pad->changed = true;
    tell_ = g_timeout_add(
        16,
        [](gpointer data) -> gboolean {
          for (const auto& pad : static_cast<Pads*>(data)->pads_) {
            if (pad->changed) static_cast<Pads*>(data)->tell_all(pad.get());
          }
          return G_SOURCE_CONTINUE;
        },
        this);
  }

 private:
  struct Pad {
    Pads* owner = nullptr;
    std::string device;
    std::string name;
    PadState state;
    int fd = -1;
    guint source = 0;
    // Everything it says, for the page that shows it.
    int vendor = 0;
    int product = 0;
    std::map<int, int> axes;
    std::set<int> buttons;
    bool changed = true;
    int effect = -1;

    ~Pad() {
      if (source != 0) g_source_remove(source);
      if (fd >= 0) close(fd);
    }
  };

  // Opens the controllers that came, and lets go of those that left.
  void look() {
    struct Found {
      std::string device;
      std::string name;
      int vendor;
      int product;
      bool copy;
    };
    std::vector<Found> found;
    DIR* folder = opendir("/dev/input");
    if (folder == nullptr) return;
    while (const dirent* entry = readdir(folder)) {
      const std::string event = entry->d_name;
      if (event.compare(0, 5, "event") != 0) continue;
      const std::string about = "/sys/class/input/" + event + "/device/";
      if (!lists_key(read_line(about + "capabilities/key"), BTN_GAMEPAD)) continue;
      const int vendor =
          std::strtol(read_line(about + "id/vendor").c_str(), nullptr, 16);
      // Steam adds a controller of its own for every real one.
      const int product =
          std::strtol(read_line(about + "id/product").c_str(), nullptr, 16);
      const bool copy = vendor == 0x28de && product == 0x11ff;
      found.push_back({"/dev/input/" + event, read_line(about + "name"), vendor,
                       product, copy});
    }
    closedir(folder);
    const bool real = std::any_of(found.begin(), found.end(),
                                  [](const Found& pad) { return !pad.copy; });
    if (real) {
      found.erase(std::remove_if(found.begin(), found.end(),
                                 [](const Found& pad) { return pad.copy; }),
                  found.end());
    }
    const size_t before = pads_.size();
    pads_.erase(std::remove_if(pads_.begin(), pads_.end(),
                               [&](const std::unique_ptr<Pad>& pad) {
                                 return std::none_of(
                                     found.begin(), found.end(),
                                     [&](const Found& other) {
                                       return other.device == pad->device;
                                     });
                               }),
                pads_.end());
    if (pads_.size() != before) hold("");
    for (const Found& pad : found) {
      if (std::none_of(pads_.begin(), pads_.end(),
                       [&](const std::unique_ptr<Pad>& other) {
                         return other->device == pad.device;
                       })) {
        open_pad(pad.device, pad.name, pad.vendor, pad.product);
      }
    }
  }

  void open_pad(const std::string& device, const std::string& name, int vendor,
                int product) {
    int fd = open(device.c_str(), O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) fd = open(device.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return;
    auto pad = std::make_unique<Pad>();
    pad->owner = this;
    pad->device = device;
    pad->name = name;
    pad->state = PadState(pad_kind(vendor));
    pad->fd = fd;
    pad->vendor = vendor;
    pad->product = product;
    for (const int axis : {ABS_X, ABS_Y, ABS_Z, ABS_RX, ABS_RY, ABS_RZ,
                           ABS_GAS, ABS_BRAKE}) {
      input_absinfo info{};
      if (ioctl(fd, EVIOCGABS(axis), &info) == 0 && info.maximum > info.minimum) {
        pad->state.set_range(axis, info.minimum, info.maximum);
        pad->axes[axis] = info.value;
      }
    }
    pad->source = g_unix_fd_add(
        fd, static_cast<GIOCondition>(G_IO_IN | G_IO_HUP | G_IO_ERR),
        [](gint, GIOCondition, gpointer data) -> gboolean {
          auto* pad = static_cast<Pad*>(data);
          if (pad->owner->read_pad(pad)) return G_SOURCE_CONTINUE;
          // It is gone, which the folder tells as well.
          pad->source = 0;
          return G_SOURCE_REMOVE;
        },
        pad.get());
    tell("connected", pad.get());
    pads_.push_back(std::move(pad));
  }

  bool read_pad(Pad* pad) {
    input_event events[32];
    ssize_t size = 0;
    while ((size = read(pad->fd, events, sizeof(events))) > 0) {
      for (size_t i = 0; i < size / sizeof(input_event); ++i) {
        const input_event& event = events[i];
        if (event.type == EV_ABS) {
          pad->axes[event.code] = event.value;
          pad->changed = true;
        } else if (event.type == EV_KEY && event.value != 2) {
          if (event.value != 0) {
            pad->buttons.insert(event.code);
          } else {
            pad->buttons.erase(event.code);
          }
          pad->changed = true;
        }
        const std::string before = pad->state.direction();
        for (const std::string& what : pad->state.feed(events[i])) {
          tell(what.c_str(), pad);
        }
        if (pad->state.direction() != before) {
          holding_ = pad;
          hold(pad->state.direction());
        }
      }
    }
    return size < 0 && errno == EAGAIN;
  }

  void hold(const std::string& direction) {
    if (repeat_ != 0) g_source_remove(repeat_);
    repeat_ = 0;
    if (direction.empty()) return;
    const auto again = [](gpointer data) -> gboolean {
      auto* self = static_cast<Pads*>(data);
      self->tell(self->holding_->state.direction().c_str(), self->holding_);
      return G_SOURCE_CONTINUE;
    };
    static const GSourceFunc repeat = again;
    repeat_ = g_timeout_add(
        kRepeatAfter,
        [](gpointer data) -> gboolean {
          auto* self = static_cast<Pads*>(data);
          self->repeat_ = g_timeout_add(kRepeatEvery, repeat, self);
          repeat(self);
          return G_SOURCE_REMOVE;
        },
        this);
  }

  void tell(const char* what, const Pad* pad) {
    last_ = pad->fd;
    g_autoptr(FlValue) message = fl_value_new_map();
    fl_value_set_string_take(message, "key", fl_value_new_string(what));
    fl_value_set_string_take(
        message, "kind", fl_value_new_string(pad_kind_name(pad->state.kind())));
    fl_value_set_string_take(message, "name",
                             fl_value_new_string(pad->name.c_str()));
    fl_method_channel_invoke_method(channel_, "pad", message, nullptr, nullptr,
                                    nullptr);
  }

  void tell_all(Pad* pad) {
    pad->changed = false;
    g_autoptr(FlValue) message = fl_value_new_map();
    const auto text = [&](const char* key, const std::string& value) {
      fl_value_set_string_take(message, key, fl_value_new_string(value.c_str()));
    };
    text("id", pad->device);
    text("name", pad->name);
    text("kind", pad_kind_name(pad->state.kind()));
    fl_value_set_string_take(message, "vendor", fl_value_new_int(pad->vendor));
    fl_value_set_string_take(message, "product", fl_value_new_int(pad->product));
    // Sticks from -1 to 1; the others as the device counts them.
    FlValue* axes = fl_value_new_map();
    for (const auto& [axis, value] : pad->axes) {
      fl_value_set_take(axes, fl_value_new_int(axis),
                        fl_value_new_float(pad->state.has_range(axis)
                                               ? pad->state.part(axis, value)
                                               : value));
    }
    fl_value_set_string_take(message, "axes", axes);
    FlValue* buttons = fl_value_new_list();
    for (const int button : pad->buttons) {
      fl_value_append_take(buttons, fl_value_new_int(button));
    }
    fl_value_set_string_take(message, "buttons", buttons);
    fl_method_channel_invoke_method(channel_, "pad-state", message, nullptr,
                                    nullptr, nullptr);
  }

  FlMethodChannel* channel_;
  std::vector<std::unique_ptr<Pad>> pads_;
  const Pad* holding_ = nullptr;
  int last_ = -1;
  int watch_ = -1;
  guint watch_source_ = 0;
  guint look_ = 0;
  guint repeat_ = 0;
  guint tell_ = 0;
};

GtkWindow* window_ = nullptr;
Pads* pads_ = nullptr;

// How large the user wants everything.
double scale_ = 1;

// The size of the window, which has to fit on the screen as well.
void window_size(int* width, int* height) {
  double scale = scale_;
  GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(window_));
  if (scale > 1 && window != nullptr) {
    GdkMonitor* monitor = gdk_display_get_monitor_at_window(
        gdk_window_get_display(window), window);
    GdkRectangle area = {};
    if (monitor != nullptr) gdk_monitor_get_workarea(monitor, &area);
    if (area.width > 0 && area.height > 0) {
      scale = std::max(1.0, std::min({scale,
                                      area.width / double{kWindowWidth},
                                      area.height / double{kWindowHeight}}));
    }
  }
  *width = static_cast<int>(kWindowWidth * scale);
  *height = static_cast<int>(kWindowHeight * scale);
}

void set_fixed_size(bool fixed) {
  GdkGeometry geometry = {};
  window_size(&geometry.min_width, &geometry.min_height);
  geometry.max_width = geometry.min_width;
  geometry.max_height = geometry.min_height;
  gtk_window_set_geometry_hints(
      window_, nullptr, &geometry,
      fixed ? static_cast<GdkWindowHints>(GDK_HINT_MIN_SIZE | GDK_HINT_MAX_SIZE)
            : static_cast<GdkWindowHints>(0));
  gtk_window_set_resizable(window_, !fixed);
}

bool wanted_ = false;
bool full_ = false;
std::string screen_;

std::string plug_name(int monitor) {
  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  g_autofree gchar* name = gdk_screen_get_monitor_plug_name(
      gtk_window_get_screen(window_), monitor);
  G_GNUC_END_IGNORE_DEPRECATIONS
  return name == nullptr ? "" : name;
}

FlValue* screens() {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window_));
  FlValue* all = fl_value_new_list();
  for (int i = 0; i < gdk_display_get_n_monitors(display); ++i) {
    const gchar* model =
        gdk_monitor_get_model(gdk_display_get_monitor(display, i));
    FlValue* screen = fl_value_new_map();
    fl_value_set_string_take(screen, "name",
                             fl_value_new_string(plug_name(i).c_str()));
    fl_value_set_string_take(
        screen, "model", fl_value_new_string(model == nullptr ? "" : model));
    fl_value_append_take(all, screen);
  }
  return all;
}

void fill_screen() {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window_));
  for (int i = 0; i < gdk_display_get_n_monitors(display); ++i) {
    if (screen_.empty() || plug_name(i) != screen_) continue;
    gtk_window_fullscreen_on_monitor(window_, gtk_window_get_screen(window_),
                                     i);
    return;
  }
  gtk_window_fullscreen(window_);
}

gboolean back_to_size(gpointer) {
  if (!wanted_ && !full_) {
    int width = 0, height = 0;
    window_size(&width, &height);
    gtk_window_resize(window_, width, height);
    set_fixed_size(true);
  }
  return G_SOURCE_REMOVE;
}

// Wayland leaves fullscreen later than it is asked to. A size that is fixed
// before that would be the one of the screen.
gboolean on_state(GtkWidget*, GdkEventWindowState* event, gpointer) {
  const bool full = event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN;
  if (full_ && !full && !wanted_) g_idle_add(back_to_size, nullptr);
  full_ = full;
  return FALSE;
}

void set_fullscreen(bool on) {
  wanted_ = on;
  if (on) {
    // A window of one size cannot fill the screen.
    set_fixed_size(false);
    // The window manager has to know that before it is asked.
    gtk_container_check_resize(GTK_CONTAINER(window_));
    fill_screen();
    return;
  }
  gtk_window_unfullscreen(window_);
  if (!full_) back_to_size(nullptr);
}

void on_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* name = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);
  const bool on = arguments != nullptr &&
                  fl_value_get_type(arguments) == FL_VALUE_TYPE_BOOL &&
                  fl_value_get_bool(arguments);
  if (g_strcmp0(name, "fullscreen") == 0) {
    set_fullscreen(on);
  } else if (g_strcmp0(name, "screen") == 0) {
    screen_ = arguments != nullptr &&
                      fl_value_get_type(arguments) == FL_VALUE_TYPE_STRING
                  ? fl_value_get_string(arguments)
                  : "";
  } else if (g_strcmp0(name, "screens") == 0) {
    g_autoptr(FlValue) all = screens();
    fl_method_call_respond_success(call, all, nullptr);
    return;
  } else if (g_strcmp0(name, "rumble") == 0) {
    if (arguments != nullptr &&
        fl_value_get_type(arguments) == FL_VALUE_TYPE_LIST &&
        fl_value_get_length(arguments) == 3) {
      const auto number = [&](size_t at) {
        FlValue* value = fl_value_get_list_value(arguments, at);
        switch (fl_value_get_type(value)) {
          case FL_VALUE_TYPE_FLOAT:
            return fl_value_get_float(value);
          case FL_VALUE_TYPE_INT:
            return static_cast<double>(fl_value_get_int(value));
          default:
            return 0.0;
        }
      };
      pads_->rumble(number(0), number(1), static_cast<int>(number(2)));
    }
  } else if (g_strcmp0(name, "scale") == 0) {
    const double scale = arguments != nullptr && fl_value_get_type(arguments) ==
                                                     FL_VALUE_TYPE_FLOAT
                             ? fl_value_get_float(arguments)
                             : 1;
    scale_ = std::clamp(scale, .5, 2.0);
    if (!wanted_ && !full_) {
      set_fixed_size(false);
      back_to_size(nullptr);
    }
  } else if (g_strcmp0(name, "pads") == 0) {
    on ? pads_->start() : pads_->stop();
  } else if (g_strcmp0(name, "watch-pads") == 0) {
    pads_->watch(on);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

}  // namespace

void couch_mode_register(GtkWindow* window, FlBinaryMessenger* messenger) {
  window_ = window;
  g_signal_connect(window, "window-state-event", G_CALLBACK(on_state), nullptr);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      messenger, "tintcade/couch_mode", FL_METHOD_CODEC(codec));
  pads_ = new Pads(channel);
  fl_method_channel_set_method_call_handler(channel, on_call, nullptr, nullptr);
}
