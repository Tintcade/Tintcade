#ifndef TINTCADE_OVERLAY_QUICK_H_
#define TINTCADE_OVERLAY_QUICK_H_

#include <gtk/gtk.h>

#include <functional>
#include <map>
#include <string>
#include <vector>

#include "gamescope.h"
#include "quick_system.h"

const char* quick_key_name(guint keyval);

class QuickMenu {
 public:
  static constexpr char kTintcade[] = "tintcade";

  QuickMenu(Gamescope* gamescope, std::string game);
  ~QuickMenu();

  GtkWidget* widget() const { return area_; }
  std::function<void()> on_close;
  std::function<void()> on_overlay;
  std::function<void()> on_tintcade;
  std::function<void()> on_close_game;

  void open(bool settings = false);
  void close();
  bool is_open() const { return open_; }
  void key(const std::string& what);

  void apply();
  void restore(bool session_ends);

 private:
  enum class Tab { game, general, connections, performance, battery };
  enum class Kind { title, info, toggle, slider, choice, action };
  struct Row {
    std::string id;
    Kind kind = Kind::action;
    std::string label;
    std::string value;
    double part = 0;
    bool on = false;
  };
  struct Place {
    double top = 0, bottom = 0;
  };
  struct Setting {
    const char* name;
    long usual;
    bool everywhere;
  };
  using Values = std::map<std::string, long>;
  static const Setting kSettings[];

  std::vector<Tab> tabs() const;
  void turn(int by);
  std::vector<Row> rows() const;
  std::vector<Row> game_rows() const;
  std::vector<Row> general_rows() const;
  std::vector<Row> connection_rows() const;
  std::vector<Row> performance_rows() const;
  std::vector<Row> battery_rows() const;
  void step(const std::string& id, int by);
  void slide(const std::string& id, double part);
  void activate(const std::string& id);
  void move(int by);
  void draw(cairo_t* cr);
  void redraw();
  void press(double x, double y, bool first);
  void hint(cairo_t* cr, double x, double y, double width);

  bool is_everywhere(const std::string& name) const;
  Values& values_of(const std::string& name);
  long now(const std::string& name) const;
  long usual(const std::string& name) const;
  void remember(const std::string& name);
  void put(const std::string& name, long value);
  void choose(const std::string& name, long value);
  void toggle_profile();
  void reset();
  void load();
  void save() const;
  std::vector<int> refresh_rates() const;

  Gamescope* gamescope_;
  std::string game_;
  GtkWidget* area_;
  QuickSystem system_;
  bool open_ = false;
  Tab tab_ = Tab::general;
  std::string selected_;
  bool moved_ = false;
  bool sure_ = false;
  std::string sliding_;
  double scroll_ = 0;
  std::map<std::string, Place> places_;
  guint clock_ = 0;
  guint again_ = 0;
  Values shared_;
  Values own_;
  bool profile_ = false;
  Values before_;
};

#endif  // TINTCADE_OVERLAY_QUICK_H_
