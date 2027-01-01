#ifndef TINTCADE_QUICK_SYSTEM_H_
#define TINTCADE_QUICK_SYSTEM_H_

#include <gio/gio.h>

#include <functional>
#include <map>
#include <string>
#include <utility>
#include <vector>

class QuickSystem {
 public:
  struct Output {
    std::string name;
    std::string title;
  };
  struct Device {
    std::string path;
    std::string name;
    bool connected = false;
  };

  explicit QuickSystem(std::function<void()> changed);
  ~QuickSystem();

  void update();
  void read_power_limit(std::function<void()> ready = nullptr);

  void set_volume(int percent);
  void toggle_muted();
  void set_output(int index);
  void set_brightness(int percent);
  void toggle_wifi();
  void toggle_bluetooth();
  void toggle_device(const std::string& path);
  void set_power_limit(int watts);

  int volume = -1;
  bool muted = false;
  std::vector<Output> outputs;
  int output = -1;

  int brightness = -1;

  bool has_wifi = false;
  bool wifi = false;
  std::string network;

  bool has_bluetooth = false;
  bool bluetooth = false;
  std::vector<Device> devices;

  int power_limit = -1;
  int power_min = 0;
  int power_max = 0;

  int battery = -1;
  bool charging = false;

 private:
  using Answer = std::function<void(GVariant*)>;
  void call(GDBusConnection* bus, const char* name, const std::string& path,
            const char* interface, const char* method, GVariant* arguments,
            Answer answer);
  void get(GDBusConnection* bus, const char* name, const std::string& path,
           const char* interface, const char* property, Answer answer);
  void set(GDBusConnection* bus, const char* name, const std::string& path,
           const char* interface, const char* property, GVariant* value);
  void run(const std::vector<std::string>& command,
           std::function<void(const std::string&)> answer);
  void update_sound();
  void update_wifi();
  void update_bluetooth();
  void read_files();
  void update_soon();

  std::function<void()> changed_;
  GCancellable* cancel_;
  GDBusConnection* system_ = nullptr;
  GDBusConnection* session_ = nullptr;
  std::string backlight_;
  int brightest_ = 0;
  std::string adapter_;
  guint soon_ = 0;
  bool sending_volume_ = false;
  int wanted_volume_ = -1;
};

#endif  // TINTCADE_QUICK_SYSTEM_H_
