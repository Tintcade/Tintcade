#ifndef TINTCADE_OVERLAY_TOOLS_H_
#define TINTCADE_OVERLAY_TOOLS_H_

#include <gio/gio.h>
#include <gtk/gtk.h>

#include <functional>
#include <map>
#include <string>
#include <vector>

#include "overlay_system.h"

// What one program plays, which can be several streams.
struct AppSound {
  std::string name;
  std::vector<int> streams;
  int volume = 0;  // Percent.
  bool muted = false;
};

// Volumes of the computer and of every program that plays something. Asks
// through pactl, which PipeWire and PulseAudio both answer, and only when told
// to, so nothing stays in memory for it.
class SoundMixer {
 public:
  explicit SoundMixer(std::function<void()> changed);
  ~SoundMixer();
  static bool installed();
  void update();
  // An empty name is the whole computer.
  void set_volume(const std::string& name, int percent);
  void set_muted(const std::string& name, bool muted);

  bool known = false;  // Whether pactl answered.
  bool failed = false;
  int volume = -1;
  bool muted = false;
  std::vector<AppSound> apps;

 private:
  using Answer = std::function<void(const std::string&)>;
  void run(const std::vector<std::string>& arguments, Answer answer);
  void send();
  std::vector<std::string> targets(const std::string& name) const;
  void read_apps(const std::string& text);

  std::function<void()> changed_;
  GCancellable* cancel_ = nullptr;
  int waiting_ = 0;
  int sending_ = 0;
  gint64 sent_ = 0;
  // Sliders change faster than programs start. Only the last value counts.
  std::map<std::string, int> wanted_;
};

struct Advice {
  const char* icon;
  std::string title;
  std::string text;
  bool power = false;  // Pressing it holds the performance profile.
};

// Finds out what holds a game back.
class PerformanceHelper {
 public:
  explicit PerformanceHelper(std::function<void()> changed);
  ~PerformanceHelper();
  // Once a second while it is on screen. [refresh] is what the monitor shows.
  void sample(const SystemMonitor& system, int fps, double refresh);
  std::vector<Advice> advice() const;
  // Lasts until the overlay ends with the game, or until it is called again.
  void toggle_power();
  bool power_held() const { return hold_ != 0; }

 private:
  struct Reading {
    int fps, cpu, core, gpu;
  };
  void read_programs();
  void read_power();
  void power_call(const char* interface, const char* method, GVariant* arguments,
                  std::function<void(GVariant*)> answer);

  std::function<void()> changed_;
  GCancellable* cancel_ = nullptr;
  GDBusConnection* bus_ = nullptr;
  std::vector<Reading> readings_;
  double refresh_ = 0;
  int memory_ = -1;
  int temperature_ = -1;
  std::string temperature_of_;
  std::vector<std::pair<std::string, double>> largest_;  // Name and gigabytes.
  std::string power_;  // Empty where the computer has no such profiles.
  bool power_offered_ = false;
  guint32 hold_ = 0;
  bool power_busy_ = false;
  int ticks_ = 0;
};

// Drawn over the middle of the game.
struct Crosshair {
  bool on = false;
  int shape = 0;
  int color = 0;
  int size = 12;       // From the middle to the end of a line, in pixels.
  int thickness = 2;
  int gap = 4;
  bool outline = true;

  // The side of the square it needs.
  int extent() const;
  void draw(cairo_t* cr, double x, double y) const;
};
extern const char* const kCrosshairShapes[4];
struct CrosshairColor {
  const char* name;
  guint32 rgb;
};
extern const CrosshairColor kCrosshairColors[6];

#endif  // TINTCADE_OVERLAY_TOOLS_H_
