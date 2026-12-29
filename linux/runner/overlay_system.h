#ifndef TINTCADE_OVERLAY_SYSTEM_H_
#define TINTCADE_OVERLAY_SYSTEM_H_

#include <gio/gio.h>
#include <glib.h>

#include <functional>
#include <map>
#include <string>
#include <vector>

// Load and temperature of the computer. Values that cannot be read are -1.
class SystemMonitor {
 public:
  ~SystemMonitor();
  // Call about once a second; loads are averages since the last call.
  void update();
  // Lets go of the graphics driver's library, which is large.
  void release();
  int cpu = -1;
  int gpu = -1;
  int temperature = -1;
  int memory = -1;
  // What the temperature belongs to, "GPU" or "CPU".
  const char* temperature_of = "";

 private:
  void read_cpu();
  void read_memory();
  bool read_nvidia();
  void read_sysfs_gpu();
  void read_cpu_temperature();

  guint64 idle_ = 0;
  guint64 total_ = 0;
  void* nvml_ = nullptr;
  void* nvml_device_ = nullptr;
  bool nvml_tried_ = false;
};

// Counts the frames a game hands to the X server. The server announces every
// one of them, so nothing has to be loaded into the game.
class FrameCounter {
 public:
  ~FrameCounter();
  // Follows a window and the ones inside it; 0 stops.
  void watch(guint32 window);
  // Frames per second since the last call, or -1 when none were announced.
  int take();

 private:
  void select(guint32 window, int depth);
  void read();

  void* connection_ = nullptr;
  guint source_ = 0;
  guint8 opcode_ = 0;
  guint32 window_ = 0;
  gint64 since_ = 0;
  std::map<guint32, int> frames_;
};

// The first game controller Linux knows about.
class Controller {
 public:
  ~Controller();
  // Looks for a controller; true when something about it changed.
  bool update();
  // Follows the sticks and buttons while the panel is open.
  void listen(std::function<void()> changed);
  void stop();
  bool listening() const { return fd_ >= 0; }
  bool rumble();

  bool connected = false;
  bool can_rumble = false;
  int battery = -1;
  std::string name;
  // Sticks from -1 to 1: left x and y, right x and y.
  double sticks[4] = {0, 0, 0, 0};
  std::string last_button;

 private:
  void read();

  std::string device_;
  int fd_ = -1;
  int effect_ = -1;
  guint source_ = 0;
  std::map<int, std::pair<int, int>> ranges_;
  bool right_on_z_ = false;
  std::function<void()> changed_;
};

// Whatever is playing, through the MPRIS interface media players share.
class MediaPlayer {
 public:
  explicit MediaPlayer(std::function<void()> changed);
  ~MediaPlayer();
  void update();
  void control(const char* method);
  void seek(double fraction);
  void set_volume(double value);

  bool available = false;
  bool playing = false;
  bool can_next = false;
  bool can_previous = false;
  bool can_seek = false;
  std::string title;
  std::string artist;
  std::string art;
  std::string player;
  gint64 length = 0;    // Microseconds, 0 when unknown.
  gint64 position = 0;
  double volume = -1;   // From 0 to 1, or -1 when the player has none.

 private:
  void query(const std::string& name);
  void apply(GVariant* properties, const std::string& name);
  void lose();

  GDBusConnection* bus_ = nullptr;
  GCancellable* cancel_ = nullptr;
  std::string bus_name_;
  std::string track_;
  std::vector<std::string> candidates_;
  std::function<void()> changed_;
};

// Keeps the last seconds of the screen with gpu-screen-recorder, but only
// after the user asked for it.
class Recorder {
 public:
  // Reports a finished clip (path) or a problem (text).
  using Report = std::function<void(bool saved, const std::string& text)>;
  explicit Recorder(Report report);
  ~Recorder();

  int seconds = 30;  // Used from the next start on.
  static bool installed();
  bool active() const { return process_ != nullptr; }
  gint64 started_at() const { return started_; }
  // monitor is the connector the game is on, such as DP-1.
  void start(const std::string& folder, const std::string& monitor);
  void save();
  void stop();

 private:
  static void on_line(GObject* source, GAsyncResult* result, gpointer data);
  static void on_exit(GObject* source, GAsyncResult* result, gpointer data);

  Report report_;
  GSubprocess* process_ = nullptr;
  GDataInputStream* output_ = nullptr;
  GCancellable* cancel_ = nullptr;
  gint64 started_ = 0;
  bool stopping_ = false;
};

#endif  // TINTCADE_OVERLAY_SYSTEM_H_
