#ifndef TINTCADE_GAMESCOPE_H_
#define TINTCADE_GAMESCOPE_H_

#include <gtk/gtk.h>

#include <string>
#include <vector>

class Gamescope {
 public:
  static constexpr const char* kFrameLimit = "GAMESCOPE_FPS_LIMIT";
  static constexpr const char* kRefreshRate = "GAMESCOPE_DYNAMIC_REFRESH";
  static constexpr const char* kScaler = "GAMESCOPE_NEW_SCALING_SCALER";
  static constexpr const char* kFilter = "GAMESCOPE_NEW_SCALING_FILTER";
  static constexpr const char* kSharpness = "GAMESCOPE_SHARPNESS";
  static constexpr const char* kTearing = "GAMESCOPE_ALLOW_TEARING";
  static constexpr const char* kVrr = "GAMESCOPE_VRR_ENABLED";
  static constexpr const char* kHdr = "GAMESCOPE_DISPLAY_HDR_ENABLED";

  static constexpr unsigned long kUnknownApp = 0x80000001UL;

  static bool is_own_session();
  static bool is_steams_session();
  static std::string first_display();

  explicit Gamescope(GdkDisplay* display);

  GdkDisplay* display() const { return display_; }
  void size(int* width, int* height) const;
  void make_overlay(GtkWindow* window, unsigned level);
  void take_input(GtkWindow* window, bool on, bool game_stays_active = false);
  bool steam_wants_input(GtkWindow* const* ours, int count) const;
  bool steam_in_front() const;

  long get(const char* name, long fallback = 0) const;
  void set(const char* name, long value);
  void set(const char* name, const std::vector<float>& values);

 private:
  void set_window(GtkWindow* window, const char* name, unsigned long value);

  GdkDisplay* display_;
};

#endif  // TINTCADE_GAMESCOPE_H_
