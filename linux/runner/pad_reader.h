#ifndef TINTCADE_PAD_READER_H_
#define TINTCADE_PAD_READER_H_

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
#include <functional>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

// How long a direction is held before it repeats, and how often it does then.
inline constexpr guint kRepeatAfter = 380;
inline constexpr guint kRepeatEvery = 105;

inline std::string read_line(const std::string& path) {
  std::string line;
  std::getline(std::ifstream(path), line);
  return line;
}

// Whether the keys of a device, as the kernel lists them, have [code]. This way
// no keyboard or mouse is ever opened.
inline bool lists_key(const std::string& capabilities, int code) {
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

class PadReader {
 public:
  struct Pad {
    PadReader* owner = nullptr;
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
  std::function<void(const char* what, const Pad& pad)> on_key;
  std::function<void(const Pad& pad)> on_state;
  bool copies_first = false;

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
          auto* self = static_cast<PadReader*>(data);
          if (self->look_ != 0) g_source_remove(self->look_);
          self->look_ = g_timeout_add(
              300,
              [](gpointer data) -> gboolean {
                auto* self = static_cast<PadReader*>(data);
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

  void quiet(bool on) {
    quiet_ = on;
    hold("");
    for (const auto& pad : pads_) {
      mask(pad->fd, on);
      pad->state.release();
      pad->buttons.clear();
    }
  }

  void take(bool on) {
    if (taking_ != 0) g_source_remove(taking_);
    taking_ = 0;
    if (!on) {
      for (const int fd : taken_) close(fd);
      taken_.clear();
      for (const auto& pad : pads_) ioctl(pad->fd, EVIOCGRAB, nullptr);
      return;
    }
    taking_ = g_timeout_add(
        20,
        [](gpointer data) -> gboolean {
          auto* self = static_cast<PadReader*>(data);
          for (const auto& pad : self->pads_) {
            alignas(long) unsigned char down[KEY_CNT / 8] = {};
            if (ioctl(pad->fd, EVIOCGKEY(sizeof(down)), down) < 0) continue;
            if (std::any_of(std::begin(down), std::end(down),
                            [](unsigned char part) { return part != 0; })) {
              return G_SOURCE_CONTINUE;
            }
          }
          self->taking_ = 0;
          for (const auto& pad : self->pads_) ioctl(pad->fd, EVIOCGRAB, 1);
          for (const std::string& device : self->devices_) {
            if (std::any_of(self->pads_.begin(), self->pads_.end(),
                            [&](const std::unique_ptr<Pad>& pad) {
                              return pad->device == device;
                            })) {
              continue;
            }
            const int fd =
                open(device.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
            if (fd < 0) continue;
            ioctl(fd, EVIOCGRAB, 1);
            self->taken_.push_back(fd);
          }
          return G_SOURCE_REMOVE;
        },
        this);
  }

  void stop() {
    if (watch_ < 0) return;
    g_source_remove(watch_source_);
    if (look_ != 0) g_source_remove(look_);
    look_ = 0;
    take(false);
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
          for (const auto& pad : static_cast<PadReader*>(data)->pads_) {
            if (pad->changed) static_cast<PadReader*>(data)->tell_all(pad.get());
          }
          return G_SOURCE_CONTINUE;
        },
        this);
  }

 private:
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
    devices_.clear();
    for (const Found& pad : found) devices_.push_back(pad.device);
    const bool wanted = std::any_of(
        found.begin(), found.end(),
        [this](const Found& pad) { return pad.copy == copies_first; });
    if (wanted) {
      found.erase(std::remove_if(found.begin(), found.end(),
                                 [this](const Found& pad) {
                                   return pad.copy != copies_first;
                                 }),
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

  static void mask(int fd, bool on) {
    alignas(long) unsigned char keys[KEY_CNT / 8];
    std::fill(std::begin(keys), std::end(keys), on ? 0 : 0xff);
    if (on) {
      for (const int key : {BTN_SELECT, BTN_START}) keys[key / 8] |= 1 << key % 8;
    }
    alignas(long) unsigned char axes[ABS_CNT / 8];
    std::fill(std::begin(axes), std::end(axes), on ? 0 : 0xff);
    input_mask wanted{};
    wanted.type = EV_KEY;
    wanted.codes_size = sizeof(keys);
    wanted.codes_ptr = reinterpret_cast<__u64>(keys);
    ioctl(fd, EVIOCSMASK, &wanted);
    wanted.type = EV_ABS;
    wanted.codes_size = sizeof(axes);
    wanted.codes_ptr = reinterpret_cast<__u64>(axes);
    ioctl(fd, EVIOCSMASK, &wanted);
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
    if (quiet_) mask(fd, true);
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
      auto* self = static_cast<PadReader*>(data);
      self->tell(self->holding_->state.direction().c_str(), self->holding_);
      return G_SOURCE_CONTINUE;
    };
    static const GSourceFunc repeat = again;
    repeat_ = g_timeout_add(
        kRepeatAfter,
        [](gpointer data) -> gboolean {
          auto* self = static_cast<PadReader*>(data);
          self->repeat_ = g_timeout_add(kRepeatEvery, repeat, self);
          repeat(self);
          return G_SOURCE_REMOVE;
        },
        this);
  }

  void tell(const char* what, const Pad* pad) {
    last_ = pad->fd;
    if (on_key) on_key(what, *pad);
  }

  void tell_all(Pad* pad) {
    pad->changed = false;
    if (on_state) on_state(*pad);
  }

  std::vector<std::unique_ptr<Pad>> pads_;
  const Pad* holding_ = nullptr;
  int last_ = -1;
  bool quiet_ = false;
  guint taking_ = 0;
  std::vector<int> taken_;
  std::vector<std::string> devices_;
  int watch_ = -1;
  guint watch_source_ = 0;
  guint look_ = 0;
  guint repeat_ = 0;
  guint tell_ = 0;
};

#endif  // TINTCADE_PAD_READER_H_
