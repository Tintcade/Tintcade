#include "overlay_quick.h"

#include <json-glib/json-glib.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <fstream>

#include "overlay_draw.h"
#include "overlay_words.h"

namespace {

constexpr double kWidth = 440;
constexpr double kSide = 20;
constexpr double kRow = 54;
constexpr double kTitle = 42;
constexpr double kHead = 126;
constexpr double kTabs = 70;
constexpr double kTab = 42;
constexpr double kBumper = 34;
constexpr double kFoot = 44;
constexpr int kLimits[] = {0, 15, 20, 24, 30, 40, 45, 50, 60, 72, 90, 120, 144};
constexpr int kFilters[] = {0, 4, 2, 3};
constexpr char kPower[] = "power";
constexpr char kClock[] = "gpu_clock";
constexpr char kShading[] = "half_shading";
constexpr char kHud[] = "overlay_level";
constexpr char kNight[] = "night";
constexpr char kWarmth[] = "night_warmth";
constexpr char kVibrance[] = "vibrance";
constexpr char kHudFile[] = "MANGOHUD_CONFIGFILE";
constexpr char kShadingFile[] = "RADV_FORCE_VRS_CONFIG_FILE";
constexpr char kOldFilter[] = "GAMESCOPE_SCALING_FILTER";

double scale_of(GtkWidget* area) {
  const double width = gtk_widget_get_allocated_width(area) / 1280.0;
  const double height = gtk_widget_get_allocated_height(area) / 720.0;
  return std::max(1.0, std::min(width, height));
}

void write(cairo_t* cr, const std::string& text, double x, double y,
           double height, double size, bool bold, guint32 color, double width,
           PangoAlignment align = PANGO_ALIGN_LEFT) {
  PangoLayout* layout = pango_cairo_create_layout(cr);
  PangoFontDescription* font = pango_font_description_new();
  pango_font_description_set_family(font, "Google Sans, sans-serif");
  pango_font_description_set_weight(
      font, bold ? PANGO_WEIGHT_MEDIUM : PANGO_WEIGHT_NORMAL);
  pango_font_description_set_absolute_size(font, size * PANGO_SCALE);
  pango_layout_set_font_description(layout, font);
  pango_layout_set_text(layout, text.c_str(), -1);
  pango_layout_set_width(layout, static_cast<int>(width * PANGO_SCALE));
  pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);
  pango_layout_set_alignment(layout, align);
  int tall = 0;
  pango_layout_get_pixel_size(layout, nullptr, &tall);
  set_color(cr, color);
  cairo_move_to(cr, x, y + (height - tall) / 2);
  pango_cairo_show_layout(cr, layout);
  pango_font_description_free(font);
  g_object_unref(layout);
}

bool is_atom(const std::string& name) {
  return g_str_has_prefix(name.c_str(), "GAMESCOPE_");
}

bool has_file(const char* variable) {
  const gchar* path = g_getenv(variable);
  return path != nullptr && *path != '\0';
}

void write_into(const char* variable, const std::string& text) {
  if (!has_file(variable)) return;
  std::ofstream(g_getenv(variable), std::ios::trunc) << text << '\n';
}

std::string board() {
  std::string name;
  std::getline(std::ifstream("/sys/class/dmi/id/board_name"), name);
  return name;
}

std::string profile_name(const std::string& name) {
  if (name == "low-power") return tr("Low power");
  if (name == "balanced") return tr("Balanced");
  if (name == "performance") return tr("Performance");
  return name;
}

std::string duration(int minutes) {
  if (minutes < 60) return fill("{0} min", {std::to_string(minutes)});
  return fill("{0} h {1} min",
              {std::to_string(minutes / 60), std::to_string(minutes % 60)});
}

std::string percent(int value) { return std::to_string(value) + "%"; }

std::string file_path() {
  gchar* path = g_build_filename(g_get_user_config_dir(), "Tintcade",
                                 "quick-menu.json", nullptr);
  const std::string result = path;
  g_free(path);
  return result;
}

JsonNode* read_file() {
  JsonParser* parser = json_parser_new();
  JsonNode* root = nullptr;
  if (json_parser_load_from_file(parser, file_path().c_str(), nullptr)) {
    JsonNode* found = json_parser_get_root(parser);
    if (found != nullptr && JSON_NODE_HOLDS_OBJECT(found)) {
      root = json_node_copy(found);
    }
  }
  g_object_unref(parser);
  return root;
}

}  // namespace

const char* quick_key_name(guint keyval) {
  switch (keyval) {
    case GDK_KEY_Up:
      return "up";
    case GDK_KEY_Down:
      return "down";
    case GDK_KEY_Left:
      return "left";
    case GDK_KEY_Right:
      return "right";
    case GDK_KEY_Return:
    case GDK_KEY_space:
      return "accept";
    case GDK_KEY_Escape:
      return "back";
    case GDK_KEY_Page_Up:
      return "l1";
    case GDK_KEY_Page_Down:
    case GDK_KEY_Tab:
      return "r1";
    default:
      return "";
  }
}

const QuickMenu::Setting QuickMenu::kSettings[] = {
    {Gamescope::kFrameLimit, 0, false}, {Gamescope::kRefreshRate, 0, false},
    {Gamescope::kTearing, 0, false},    {Gamescope::kScaler, 0, false},
    {Gamescope::kFilter, 0, false},     {Gamescope::kSharpness, 2, false},
    {kShading, 0, false},               {kPower, 0, false},
    {kClock, 0, false},                 {Gamescope::kVrr, 0, true},
    {Gamescope::kHdr, 0, true},         {kHud, 0, true},
    {kNight, 0, true},                  {kWarmth, 40, true},
    {kVibrance, 0, true},
};

QuickMenu::QuickMenu(Gamescope* gamescope, std::string game)
    : gamescope_(gamescope),
      game_(std::move(game)),
      area_(gtk_drawing_area_new()),
      system_([this] {
        if (open_) redraw();
      }) {
  gtk_widget_add_events(area_, GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK |
                                   GDK_BUTTON1_MOTION_MASK | GDK_SCROLL_MASK |
                                   GDK_SMOOTH_SCROLL_MASK);
  g_signal_connect(area_, "draw",
                   G_CALLBACK(+[](GtkWidget*, cairo_t* cr, gpointer data) {
                     static_cast<QuickMenu*>(data)->draw(cr);
                     return static_cast<gboolean>(TRUE);
                   }),
                   this);
  g_signal_connect(
      area_, "button-press-event",
      G_CALLBACK(+[](GtkWidget*, GdkEventButton* event, gpointer data) {
        if (event->type == GDK_BUTTON_PRESS && event->button == 1) {
          static_cast<QuickMenu*>(data)->press(event->x, event->y, true);
        }
        return static_cast<gboolean>(TRUE);
      }),
      this);
  g_signal_connect(
      area_, "motion-notify-event",
      G_CALLBACK(+[](GtkWidget*, GdkEventMotion* event, gpointer data) {
        static_cast<QuickMenu*>(data)->press(event->x, event->y, false);
        return static_cast<gboolean>(TRUE);
      }),
      this);
  g_signal_connect(area_, "button-release-event",
                   G_CALLBACK(+[](GtkWidget*, GdkEventButton*, gpointer data) {
                     static_cast<QuickMenu*>(data)->sliding_.clear();
                     return static_cast<gboolean>(TRUE);
                   }),
                   this);
  g_signal_connect(
      area_, "scroll-event",
      G_CALLBACK(+[](GtkWidget*, GdkEventScroll* event, gpointer data) {
        const double by = event->direction == GDK_SCROLL_UP     ? -1
                          : event->direction == GDK_SCROLL_DOWN ? 1
                          : event->direction == GDK_SCROLL_SMOOTH
                              ? event->delta_y
                              : 0;
        if (by != 0) static_cast<QuickMenu*>(data)->key(by > 0 ? "down" : "up");
        return static_cast<gboolean>(TRUE);
      }),
      this);
  load();
}

QuickMenu::~QuickMenu() {
  if (clock_ != 0) g_source_remove(clock_);
  if (again_ != 0) g_source_remove(again_);
}

void QuickMenu::open(bool settings) {
  if (open_) return;
  open_ = true;
  load();
  if (game_ != kTintcade) {
    if (!settings) tab_ = Tab::game;
    if (settings && tab_ == Tab::game) tab_ = Tab::general;
  }
  scroll_ = 0;
  sure_ = false;
  selected_.clear();
  moved_ = false;
  system_.update();
  clock_ = g_timeout_add_seconds(
      5,
      [](gpointer data) -> gboolean {
        static_cast<QuickMenu*>(data)->system_.update();
        return G_SOURCE_CONTINUE;
      },
      this);
  redraw();
}

void QuickMenu::close() {
  if (!open_) return;
  open_ = false;
  sliding_.clear();
  if (clock_ != 0) g_source_remove(clock_);
  clock_ = 0;
}

std::vector<int> QuickMenu::refresh_rates() const {
  const std::string name = board();
  const int low = name == "Galileo" ? 45 : name == "Jupiter" ? 40 : 0;
  if (low == 0 || gamescope_->get("GAMESCOPE_DISPLAY_IS_EXTERNAL") != 0) {
    return {};
  }
  std::vector<int> rates = {0};
  for (int rate = low; rate <= (low == 45 ? 90 : 60); rate += 5) {
    rates.push_back(rate);
  }
  return rates;
}

std::vector<QuickMenu::Tab> QuickMenu::tabs() const {
  std::vector<Tab> all;
  if (game_ != kTintcade) all.push_back(Tab::game);
  all.push_back(Tab::general);
  if (system_.has_wifi || system_.has_bluetooth) {
    all.push_back(Tab::connections);
  }
  all.push_back(Tab::performance);
  if (system_.battery >= 0) all.push_back(Tab::battery);
  return all;
}

void QuickMenu::turn(int by) {
  const std::vector<Tab> all = tabs();
  const int count = static_cast<int>(all.size());
  const auto at = std::find(all.begin(), all.end(), tab_);
  const int now = at == all.end() ? 0 : static_cast<int>(at - all.begin());
  tab_ = all[(now + by + count) % count];
  selected_.clear();
  sliding_.clear();
  sure_ = false;
  scroll_ = 0;
  redraw();
}

std::vector<QuickMenu::Row> QuickMenu::rows() const {
  switch (tab_) {
    case Tab::game:
      return game_rows();
    case Tab::general:
      return general_rows();
    case Tab::connections:
      return connection_rows();
    case Tab::performance:
      return performance_rows();
    case Tab::battery:
      return battery_rows();
  }
  return {};
}

std::vector<QuickMenu::Row> QuickMenu::game_rows() const {
  std::vector<Row> all;
  const auto action = [&](const char* id, const std::string& label) {
    all.push_back({id, Kind::action, label, "", 0, false});
  };
  action("close", tr("Back to the game"));
  if (Gamescope::is_own_session()) {
    action("tintcade", tr("Open Tintcade"));
    action("close_game", sure_ ? tr("Press again. Unsaved progress is lost.")
                               : tr("Close the game"));
  }
  action("overlay", tr("Friends, chat and more"));
  return all;
}

std::vector<QuickMenu::Row> QuickMenu::general_rows() const {
  std::vector<Row> all;
  const auto title = [&](const char* text) {
    all.push_back({"", Kind::title, tr(text), "", 0, false});
  };
  const auto sound = [&](const char* id, const char* label,
                         const QuickSystem::Sound& from) {
    if (from.volume < 0) return;
    all.push_back({id, Kind::slider, tr(label),
                   from.muted ? tr("Muted") : percent(from.volume),
                   from.muted ? 0 : from.volume / 100.0, false});
  };
  title("Sound");
  sound("volume", "Volume", system_.speakers);
  if (system_.outputs.size() > 1) {
    all.push_back({"output", Kind::choice, tr("Sound output"),
                   system_.output < 0
                       ? tr("Unknown")
                       : system_.outputs[system_.output].title,
                   0, false});
  }
  sound("microphone", "Microphone", system_.microphone);
  if (all.size() == 1) all.clear();
  const size_t before = all.size();
  title("Screen");
  if (system_.brightness >= 0) {
    all.push_back({"brightness", Kind::slider, tr("Brightness"),
                   percent(system_.brightness), system_.brightness / 100.0,
                   false});
  }
  if (gamescope_ != nullptr && Gamescope::is_own_session()) {
    const bool night = now(kNight) != 0;
    all.push_back({kNight, Kind::toggle, tr("Night light"), "", 0, night});
    if (night) {
      const long warmth = now(kWarmth);
      all.push_back({kWarmth, Kind::slider, tr("Warmth"),
                     percent(static_cast<int>(warmth)), warmth / 100.0, false});
    }
    if (board() == "Galileo" &&
        gamescope_->get("GAMESCOPE_DISPLAY_IS_EXTERNAL") == 0) {
      const long vivid = now(kVibrance);
      all.push_back({kVibrance, Kind::slider, tr("Color vibrance"),
                     percent(static_cast<int>(vivid)), vivid / 100.0, false});
    }
    if (gamescope_->get("GAMESCOPE_DISPLAY_SUPPORTS_HDR") != 0) {
      all.push_back({Gamescope::kHdr, Kind::toggle, "HDR", "", 0,
                     now(Gamescope::kHdr) != 0});
    }
  }
  if (all.size() == before + 1) all.pop_back();
  return all;
}

std::vector<QuickMenu::Row> QuickMenu::connection_rows() const {
  std::vector<Row> all;
  all.push_back({"airplane", Kind::toggle, tr("Airplane mode"), "", 0,
                 !system_.wifi && !system_.bluetooth});
  if (system_.has_wifi) {
    all.push_back({"wifi", Kind::toggle, tr("Wi-Fi"), system_.network, 0,
                   system_.wifi});
  }
  if (!system_.has_bluetooth) return all;
  all.push_back({"bluetooth", Kind::toggle, tr("Bluetooth"), "", 0,
                 system_.bluetooth});
  if (!system_.bluetooth || system_.devices.empty()) return all;
  all.push_back({"", Kind::title, tr("Bluetooth devices"), "", 0, false});
  for (const QuickSystem::Device& device : system_.devices) {
    all.push_back(
        {device.path, Kind::toggle, device.name, "", 0, device.connected});
  }
  return all;
}

std::vector<QuickMenu::Row> QuickMenu::performance_rows() const {
  std::vector<Row> all;
  const auto title = [&](const char* text) {
    all.push_back({"", Kind::title, tr(text), "", 0, false});
  };
  const auto toggle = [&](const char* id, const char* label, bool on) {
    all.push_back({id, Kind::toggle, tr(label), "", 0, on});
  };
  const auto choice = [&](const char* id, const char* label,
                          const std::string& value) {
    all.push_back({id, Kind::choice, tr(label), value, 0, false});
  };
  const auto slider = [&](const char* id, const char* label,
                          const std::string& value, double part) {
    all.push_back({id, Kind::slider, tr(label), value, part, false});
  };
  if (Gamescope::is_own_session() && has_file(kHudFile)) {
    const std::string levels[] = {tr("Off"), tr("Frame rate"), tr("Bar"),
                                  tr("Details"), tr("Everything")};
    choice(kHud, "Performance overlay", levels[std::clamp(now(kHud), 0L, 4L)]);
  }
  if (game_ != kTintcade) toggle("profile", "Only for this game", profile_);
  if (gamescope_ != nullptr) {
    title("Frames");
    const long limit = now(Gamescope::kFrameLimit);
    choice(Gamescope::kFrameLimit, "Frame limit",
           limit == 0 ? tr("Off") : std::to_string(limit));
    if (!refresh_rates().empty()) {
      const long rate = now(Gamescope::kRefreshRate);
      choice(Gamescope::kRefreshRate, "Refresh rate",
             rate == 0 ? tr("Automatic") : std::to_string(rate) + " Hz");
    }
    if (Gamescope::is_own_session() &&
        gamescope_->get("GAMESCOPE_VRR_CAPABLE") != 0) {
      toggle(Gamescope::kVrr, "Variable refresh rate",
             now(Gamescope::kVrr) != 0);
    }
    toggle(Gamescope::kTearing, "Allow tearing", now(Gamescope::kTearing) != 0);
    title("Picture");
    const std::string modes[] = {tr("Automatic"), tr("Whole pixels"), tr("Fit"),
                                 tr("Fill"), tr("Stretch")};
    choice(Gamescope::kScaler, "Scaling",
           modes[std::clamp(now(Gamescope::kScaler), 0L, 4L)]);
    const long filter = std::clamp(now(Gamescope::kFilter), 0L, 4L);
    const std::string filters[] = {tr("Smooth"), tr("Pixels"), "FSR", "NIS",
                                   tr("Pixels")};
    choice(Gamescope::kFilter, "Upscaling", filters[filter]);
    if (filter == 2 || filter == 3) {
      const long sharp =
          20 - std::clamp(now(Gamescope::kSharpness), 0L, 20L);
      slider(Gamescope::kSharpness, "Sharpness",
             percent(static_cast<int>(sharp * 5)), sharp / 20.0);
    }
    if (has_file(kShadingFile)) {
      toggle(kShading, "Half rate shading", now(kShading) != 0);
    }
  }
  const size_t before = all.size();
  title("Power");
  if (!system_.profiles.empty()) {
    choice("performance_profile", "Power profile",
           system_.profile < 0
               ? tr("Unknown")
               : profile_name(system_.profiles[system_.profile]));
  }
  if (system_.power_max > system_.power_min) {
    slider(kPower, "Power limit", std::to_string(system_.power_limit) + " W",
           static_cast<double>(system_.power_limit - system_.power_min) /
               (system_.power_max - system_.power_min));
  }
  if (system_.gpu_max > system_.gpu_min) {
    const long clock = now(kClock);
    toggle("fixed_clock", "Fixed graphics clock", clock != 0);
    if (clock != 0) {
      slider(kClock, "Graphics clock", std::to_string(clock) + " MHz",
             static_cast<double>(clock - system_.gpu_min) /
                 (system_.gpu_max - system_.gpu_min));
    }
  }
  if (system_.cpu_boost >= 0) {
    toggle("cpu_boost", "Processor boost", system_.cpu_boost != 0);
  }
  if (system_.fan_control >= 0) {
    toggle("fan_control", "Quieter fan", system_.fan_control != 0);
  }
  if (all.size() == before + 1) all.pop_back();
  title("Reset");
  all.push_back({"reset", Kind::action, tr("Use the usual settings"), "", 0,
                 false});
  return all;
}

std::vector<QuickMenu::Row> QuickMenu::battery_rows() const {
  std::vector<Row> all;
  const auto info = [&](const char* id, const char* label,
                        const std::string& value) {
    all.push_back({id, Kind::info, tr(label), value, 0, false});
  };
  info("charge", "Charge", percent(system_.battery));
  if (system_.minutes_left >= 0 && system_.battery < 100) {
    info("left", system_.charging ? "Full in" : "Time left",
         duration(system_.minutes_left));
  }
  if (system_.watts > 0) {
    gchar* text = g_strdup_printf("%.1f W", system_.watts);
    info("watts", system_.charging ? "Charging with" : "Power use", text);
    g_free(text);
  }
  if (system_.charge_limit > 0) {
    all.push_back({"charge_limit", Kind::choice, tr("Charge up to"),
                   percent(system_.charge_limit), 0, false});
  }
  return all;
}

bool QuickMenu::is_everywhere(const std::string& name) const {
  return std::any_of(std::begin(kSettings), std::end(kSettings),
                     [&](const Setting& setting) {
                       return setting.everywhere && name == setting.name;
                     });
}

QuickMenu::Values& QuickMenu::values_of(const std::string& name) {
  return profile_ && !is_everywhere(name) ? own_ : shared_;
}

long QuickMenu::usual(const std::string& name) const {
  if (name == kPower) return system_.power_max;
  for (const Setting& setting : kSettings) {
    if (name == setting.name) return setting.usual;
  }
  return 0;
}

long QuickMenu::now(const std::string& name) const {
  if (is_atom(name)) return gamescope_->get(name.c_str(), usual(name));
  if (name == kPower) return system_.power_limit;
  const Values& from = profile_ && !is_everywhere(name) ? own_ : shared_;
  const auto found = from.find(name);
  return found == from.end() ? usual(name) : found->second;
}

void QuickMenu::put(const std::string& name, long value) {
  if (name == kPower) {
    system_.set_power_limit(static_cast<int>(value));
  } else if (name == kClock) {
    system_.set_gpu_clock(static_cast<int>(value));
  } else if (name == kShading) {
    write_into(kShadingFile, value != 0 ? "2x2" : "1x1");
  } else if (name == kHud) {
    write_into(kHudFile,
               value == 0 ? "no_display" : "preset=" + std::to_string(value));
  } else if (gamescope_ == nullptr) {
    return;
  } else if (name == kNight || name == kWarmth) {
    constexpr float kOrange = .08f;
    const bool on = (name == kNight ? value : now(kNight)) != 0;
    const long warmth = name == kWarmth ? value : now(kWarmth);
    gamescope_->set("GAMESCOPE_COLOR_NIGHT_MODE",
                    std::vector<float>{on ? warmth / 100.f : 0.f, kOrange, 1.f});
  } else if (name == kVibrance) {
    gamescope_->set("GAMESCOPE_COLOR_SDR_GAMUT_WIDENESS",
                    std::vector<float>{value / 100.f});
  } else {
    gamescope_->set(name.c_str(), value);
  }
}

void QuickMenu::remember(const std::string& name) {
  if (before_.count(name) != 0) return;
  before_[name] =
      is_atom(name) || name == kPower ? now(name) : usual(name);
}

void QuickMenu::choose(const std::string& name, long value) {
  remember(name);
  values_of(name)[name] = value;
  put(name, value);
  save();
}

void QuickMenu::toggle_profile() {
  profile_ = !profile_;
  if (profile_) {
    own_ = shared_;
    for (const Setting& setting : kSettings) {
      if (setting.everywhere) own_.erase(setting.name);
    }
  } else {
    for (const auto& [name, value] : own_) {
      const auto found = shared_.find(name);
      put(name, found == shared_.end() ? usual(name) : found->second);
    }
    own_.clear();
  }
  save();
}

void QuickMenu::reset() {
  for (const Setting& setting : kSettings) {
    if (setting.everywhere || values_of(setting.name).erase(setting.name) == 0) {
      continue;
    }
    put(setting.name, usual(setting.name));
  }
  save();
}

void QuickMenu::step(const std::string& id, int by) {
  const auto next = [by](const auto& all, long now) {
    const int count = static_cast<int>(std::size(all));
    int at = 0;
    for (int i = 0; i < count; ++i) {
      if (all[i] == now) at = i;
    }
    return static_cast<long>(all[(at + by + count) % count]);
  };
  if (id == "volume" || id == "microphone") {
    QuickSystem::Sound& sound =
        id == "volume" ? system_.speakers : system_.microphone;
    if (sound.muted) system_.toggle_muted(sound);
    system_.set_volume(sound, sound.volume + by * 5);
  } else if (id == "brightness") {
    system_.set_brightness(system_.brightness + by * 5);
  } else if (id == "output") {
    const int count = static_cast<int>(system_.outputs.size());
    system_.set_output((std::max(0, system_.output) + by + count) % count);
  } else if (id == "performance_profile") {
    const int count = static_cast<int>(system_.profiles.size());
    system_.set_profile((std::max(0, system_.profile) + by + count) % count);
  } else if (id == "charge_limit") {
    system_.set_charge_limit(system_.charge_limit + by * 5);
  } else if (id == kPower) {
    choose(kPower, std::clamp<long>(system_.power_limit + by, system_.power_min,
                                    system_.power_max));
  } else if (id == kClock) {
    choose(kClock, std::clamp<long>(now(kClock) + by * 100, system_.gpu_min,
                                    system_.gpu_max));
  } else if (id == kWarmth || id == kVibrance) {
    choose(id, std::clamp(now(id) + by * 5, 0L, 100L));
  } else if (id == kHud) {
    choose(kHud, std::clamp(now(kHud) + by, 0L, 4L));
  } else if (id == Gamescope::kSharpness) {
    choose(id, std::clamp(now(id) - by * 2, 0L, 20L));
  } else if (id == Gamescope::kScaler) {
    choose(id, (now(id) + by + 5) % 5);
  } else if (id == Gamescope::kFilter) {
    choose(id, next(kFilters, now(id)));
  } else if (id == Gamescope::kFrameLimit) {
    choose(id, next(kLimits, now(id)));
  } else if (id == Gamescope::kRefreshRate && !refresh_rates().empty()) {
    choose(id, next(refresh_rates(), now(id)));
  }
  redraw();
}

void QuickMenu::slide(const std::string& id, double part) {
  part = std::clamp(part, 0.0, 1.0);
  const long hundred = std::lround(part * 100);
  if (id == "volume" || id == "microphone") {
    QuickSystem::Sound& sound =
        id == "volume" ? system_.speakers : system_.microphone;
    if (sound.muted) system_.toggle_muted(sound);
    system_.set_volume(sound, static_cast<int>(hundred));
  } else if (id == "brightness") {
    system_.set_brightness(static_cast<int>(hundred));
  } else if (id == kPower) {
    choose(kPower,
           system_.power_min + std::lround(part * (system_.power_max -
                                                   system_.power_min)));
  } else if (id == kClock) {
    const double clock =
        system_.gpu_min + part * (system_.gpu_max - system_.gpu_min);
    choose(kClock, std::clamp<long>(std::lround(clock / 50) * 50,
                                    system_.gpu_min, system_.gpu_max));
  } else if (id == kWarmth || id == kVibrance) {
    choose(id, hundred);
  } else if (id == Gamescope::kSharpness) {
    choose(id, 20 - std::lround(part * 20));
  }
  redraw();
}

void QuickMenu::activate(const std::string& id) {
  if (id == "close_game") {
    if (sure_ && on_close_game) on_close_game();
    sure_ = !sure_;
    redraw();
    return;
  }
  sure_ = false;
  if (id == "close") {
    if (on_close) on_close();
    return;
  }
  if (id == "overlay") {
    if (on_overlay) on_overlay();
    return;
  }
  if (id == "tintcade") {
    if (on_tintcade) on_tintcade();
    return;
  }
  if (id == "volume") {
    system_.toggle_muted(system_.speakers);
  } else if (id == "microphone") {
    system_.toggle_muted(system_.microphone);
  } else if (id == "wifi") {
    system_.toggle_wifi();
  } else if (id == "bluetooth") {
    system_.toggle_bluetooth();
  } else if (id == "airplane") {
    system_.toggle_airplane();
  } else if (id == "cpu_boost") {
    system_.toggle_cpu_boost();
  } else if (id == "fan_control") {
    system_.toggle_fan_control();
  } else if (id == "profile") {
    toggle_profile();
  } else if (id == "reset") {
    reset();
  } else if (id == "fixed_clock") {
    choose(kClock, now(kClock) != 0 ? 0 : system_.gpu_max);
  } else if (!id.empty() && id[0] == '/') {
    system_.toggle_device(id);
  } else {
    for (const Row& row : rows()) {
      if (row.id != id) continue;
      if (row.kind == Kind::choice) step(id, 1);
      if (row.kind == Kind::toggle) choose(id, row.on ? 0 : 1);
    }
  }
  redraw();
}

void QuickMenu::move(int by) {
  sure_ = false;
  std::vector<std::string> ids;
  for (const Row& row : rows()) {
    if (row.kind != Kind::title && row.kind != Kind::info) {
      ids.push_back(row.id);
    }
  }
  if (ids.empty()) return;
  const auto found = std::find(ids.begin(), ids.end(), selected_);
  const int at =
      found == ids.end() ? 0 : static_cast<int>(found - ids.begin());
  selected_ =
      ids[std::clamp(at + by, 0, static_cast<int>(ids.size()) - 1)];
  redraw();
}

void QuickMenu::key(const std::string& what) {
  if (!open_) return;
  moved_ = true;
  if (what == "up" || what == "down") {
    move(what == "up" ? -1 : 1);
  } else if (what == "left" || what == "right") {
    step(selected_, what == "left" ? -1 : 1);
  } else if (what == "l1" || what == "r1") {
    turn(what == "l1" ? -1 : 1);
  } else if (what == "accept") {
    activate(selected_);
  } else if (what == "back" && on_close) {
    on_close();
  }
}

void QuickMenu::press(double x, double y, bool first) {
  const double scale = scale_of(area_);
  const double width = gtk_widget_get_allocated_width(area_) / scale;
  x /= scale;
  y /= scale;
  const double left = width - kWidth;
  moved_ = true;
  if (first) {
    sliding_.clear();
    if (x < left) {
      if (on_close) on_close();
      return;
    }
    if (y >= kTabs && y < kTabs + kTab) {
      const std::vector<Tab> all = tabs();
      const double inner = kWidth - 2 * (kSide + kBumper);
      const int at = static_cast<int>(
          std::floor((x - left - kSide - kBumper) / inner * all.size()));
      if (at >= 0 && at < static_cast<int>(all.size())) {
        tab_ = all[at];
        turn(0);
      }
      return;
    }
  }
  for (const Row& row : rows()) {
    const auto place = places_.find(row.id);
    if (row.kind == Kind::title || row.kind == Kind::info ||
        place == places_.end()) {
      continue;
    }
    const bool inside = y >= place->second.top && y < place->second.bottom &&
                        y >= kHead;
    if (row.kind == Kind::slider && (first ? inside : sliding_ == row.id)) {
      sliding_ = selected_ = row.id;
      const double start = left + kSide + 14;
      slide(row.id, (x - start) / (kWidth - 2 * kSide - 28));
      return;
    }
    if (!first || !inside) continue;
    selected_ = row.id;
    if (row.kind == Kind::choice) {
      step(row.id, x < left + kWidth * .7 ? -1 : 1);
    } else {
      activate(row.id);
    }
    return;
  }
}

void QuickMenu::redraw() { gtk_widget_queue_draw(area_); }

void QuickMenu::hint(cairo_t* cr, double x, double y, double width) {
  write(cr, tr("A Select") + "     " + tr("B Close"), x, y, kFoot, 14, true,
        tint::kMuted, width, PANGO_ALIGN_RIGHT);
}

void QuickMenu::draw(cairo_t* cr) {
  const double scale = scale_of(area_);
  const double width = gtk_widget_get_allocated_width(area_) / scale;
  const double height = gtk_widget_get_allocated_height(area_) / scale;
  cairo_scale(cr, scale, scale);
  if (game_ != kTintcade) cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_set_source_rgba(cr, 0, 0, 0, .35);
  cairo_paint(cr);
  cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
  const double left = width - kWidth;
  rounded_rect_path(cr, left, 0, kWidth + 40, height, 28);
  set_color(cr, tint::kEmpty);
  cairo_fill(cr);

  const std::vector<Tab> pages = tabs();
  if (std::find(pages.begin(), pages.end(), tab_) == pages.end()) {
    tab_ = Tab::general;
  }
  const std::vector<Row> all = rows();
  const bool known = moved_ && std::any_of(all.begin(), all.end(), [this](const Row& row) {
    return !row.id.empty() && row.id == selected_;
  });
  if (!known) {
    selected_.clear();
    for (const Row& row : all) {
      if (row.kind == Kind::title || row.kind == Kind::info) continue;
      selected_ = row.id;
      break;
    }
  }
  double total = 0;
  double chosen = 0;
  for (const Row& row : all) {
    if (row.id == selected_) chosen = total;
    total += row.kind == Kind::title ? kTitle : kRow;
  }
  const double room = height - kHead - kFoot;
  if (chosen - kTitle < scroll_) scroll_ = chosen - kTitle;
  if (chosen + kRow > scroll_ + room) scroll_ = chosen + kRow - room;
  scroll_ = std::clamp(scroll_, 0.0, std::max(0.0, total - room));

  const double x = left + kSide;
  const double inner = kWidth - 2 * kSide;
  places_.clear();
  cairo_save(cr);
  cairo_rectangle(cr, left, kHead, kWidth, room);
  cairo_clip(cr);
  double y = kHead - scroll_;
  for (const Row& row : all) {
    if (row.kind == Kind::title) {
      write(cr, row.label, x + 4, y + 6, kTitle - 6, 14, true, tint::kPrimary,
            inner);
      y += kTitle;
      continue;
    }
    places_[row.id] = {y, y + kRow};
    const double box = kRow - 6;
    rounded_rect_path(cr, x, y, inner, box, 14);
    set_color(cr, tint::kRow);
    cairo_fill(cr);
    const double text = inner - 28;
    if (row.kind == Kind::slider) {
      write(cr, row.label, x + 14, y + 2, 28, 15, true, tint::kText, text);
      write(cr, row.value, x + 14, y + 2, 28, 14, false, tint::kMuted, text,
            PANGO_ALIGN_RIGHT);
      rounded_rect_path(cr, x + 14, y + 33, text, 6, 3);
      set_color(cr, tint::kTrack);
      cairo_fill(cr);
      if (row.part > 0) {
        rounded_rect_path(cr, x + 14, y + 33, std::max(6.0, text * row.part), 6,
                          3);
        set_color(cr, tint::kPrimary);
        cairo_fill(cr);
      }
    } else if (row.kind == Kind::toggle) {
      write(cr, row.label, x + 14, y, box, 15, true, tint::kText, text * .55);
      write(cr, row.value, x + 14 + text * .5, y, box, 14, false, tint::kMuted,
            text * .5 - 58, PANGO_ALIGN_RIGHT);
      const double at = x + 14 + text - 46;
      rounded_rect_path(cr, at, y + box / 2 - 13, 46, 26, 13);
      set_color(cr, row.on ? tint::kPrimary : tint::kTrack);
      cairo_fill(cr);
      cairo_arc(cr, row.on ? at + 33 : at + 13, y + box / 2, row.on ? 9 : 7, 0,
                2 * G_PI);
      set_color(cr, row.on ? tint::kOnPrimary : tint::kMuted);
      cairo_fill(cr);
    } else if (row.kind == Kind::choice) {
      write(cr, row.label, x + 14, y, box, 15, true, tint::kText, text * .45);
      const double from = x + 14 + text * .45;
      const double wide = text * .55;
      write(cr, "‹", from, y, box, 20, true, tint::kMuted, 16);
      write(cr, "›", from + wide - 12, y, box, 20, true, tint::kMuted, 16);
      write(cr, row.value, from + 18, y, box, 14, false, tint::kText, wide - 36,
            PANGO_ALIGN_CENTER);
    } else {
      write(cr, row.label, x + 14, y, box, 15, true, tint::kText, text);
      write(cr, row.value, x + 14, y, box, 15, false, tint::kMuted, text,
            PANGO_ALIGN_RIGHT);
    }
    if (row.id == selected_) {
      rounded_rect_path(cr, x + 1, y + 1, inner - 2, box - 2, 13);
      set_color(cr, tint::kPrimary);
      cairo_set_line_width(cr, 2);
      cairo_stroke(cr);
    }
    y += kRow;
  }
  cairo_restore(cr);

  GDateTime* now = g_date_time_new_now_local();
  gchar* clock = g_date_time_format(now, "%H:%M");
  std::string status = clock;
  g_free(clock);
  g_date_time_unref(now);
  if (system_.battery >= 0) {
    status += "   " + percent(system_.battery);
    if (system_.charging) status += " ⚡";
  }
  const auto named = [](Tab tab) -> std::pair<const char*, const char*> {
    switch (tab) {
      case Tab::game:
        return {"gamepad", "Game"};
      case Tab::general:
        return {"tune", "Sound and screen"};
      case Tab::connections:
        return {"wifi", "Connections"};
      case Tab::performance:
        return {"speed", "Performance"};
      case Tab::battery:
        return {"battery", "Battery"};
    }
    return {"", ""};
  };
  write(cr, tr(named(tab_).second), x + 4, 12, 50, 22, true, tint::kText,
        inner * .7);
  write(cr, status, x, 12, 50, 16, true, tint::kMuted, inner - 4,
        PANGO_ALIGN_RIGHT);
  write(cr, "LB", x, kTabs, kTab, 12, true, tint::kMuted, kBumper - 8,
        PANGO_ALIGN_CENTER);
  write(cr, "RB", x + inner - kBumper + 8, kTabs, kTab, 12, true, tint::kMuted,
        kBumper - 8, PANGO_ALIGN_CENTER);
  const double each = (inner - 2 * kBumper) / pages.size();
  for (size_t i = 0; i < pages.size(); ++i) {
    const double from = x + kBumper + i * each;
    const bool chosen = pages[i] == tab_;
    rounded_rect_path(cr, from + 3, kTabs, each - 6, kTab, kTab / 2);
    set_color(cr, chosen ? tint::kPrimary : tint::kRow);
    cairo_fill(cr);
    draw_icon(cr, named(pages[i]).first, from + each / 2 - 11,
              kTabs + kTab / 2 - 11, 22,
              chosen ? tint::kOnPrimary : tint::kMuted);
  }
  hint(cr, x, height - kFoot, inner);
}

void QuickMenu::load() {
  shared_.clear();
  own_.clear();
  profile_ = false;
  JsonNode* root = read_file();
  if (root == nullptr) return;
  JsonNode* games = json_object_get_member(json_node_get_object(root), "games");
  const auto read = [games](const std::string& game, Values* into) {
    JsonNode* own = games != nullptr && JSON_NODE_HOLDS_OBJECT(games)
                        ? json_object_get_member(json_node_get_object(games),
                                                 game.c_str())
                        : nullptr;
    if (own == nullptr || !JSON_NODE_HOLDS_OBJECT(own)) return false;
    const auto number = [own](const char* name) -> gint64 {
      JsonNode* value =
          json_object_get_member(json_node_get_object(own), name);
      const bool is_number = value != nullptr && JSON_NODE_HOLDS_VALUE(value) &&
                             json_node_get_value_type(value) == G_TYPE_INT64;
      return is_number ? std::clamp<gint64>(json_node_get_int(value), 0, 10000)
                       : -1;
    };
    for (const Setting& setting : kSettings) {
      const gint64 value = number(setting.name);
      if (value >= 0) (*into)[setting.name] = value;
    }
    const gint64 old = number(kOldFilter);
    if (old >= 0 && old <= 4 && into->count(Gamescope::kFilter) == 0) {
      constexpr int kFilterOf[] = {0, 4, 4, 2, 3};
      (*into)[Gamescope::kFilter] = kFilterOf[old];
      if (old == 2) (*into)[Gamescope::kScaler] = 1;
    }
    return true;
  };
  read(kTintcade, &shared_);
  if (game_ != kTintcade) profile_ = read(game_, &own_);
  json_node_unref(root);
}

void QuickMenu::save() const {
  JsonNode* root = read_file();
  if (root == nullptr) {
    root = json_node_new(JSON_NODE_OBJECT);
    json_node_take_object(root, json_object_new());
  }
  JsonObject* top = json_node_get_object(root);
  JsonNode* found = json_object_get_member(top, "games");
  if (found == nullptr || !JSON_NODE_HOLDS_OBJECT(found)) {
    json_object_set_object_member(top, "games", json_object_new());
  }
  JsonObject* games = json_object_get_object_member(top, "games");
  const auto write = [games](const std::string& game, const Values& values) {
    JsonObject* own = json_object_new();
    for (const auto& [name, value] : values) {
      json_object_set_int_member(own, name.c_str(), value);
    }
    json_object_set_object_member(games, game.c_str(), own);
  };
  write(kTintcade, shared_);
  if (profile_) {
    write(game_, own_);
  } else if (game_ != kTintcade) {
    json_object_remove_member(games, game_.c_str());
  }
  gchar* text = json_to_string(root, TRUE);
  const std::string path = file_path();
  gchar* folder = g_path_get_dirname(path.c_str());
  g_mkdir_with_parents(folder, 0700);
  g_free(folder);
  g_file_set_contents(path.c_str(), text, -1, nullptr);
  g_free(text);
  json_node_unref(root);
}

void QuickMenu::apply() {
  for (const Setting& setting : kSettings) {
    const std::string name = setting.name;
    if (setting.everywhere && game_ != kTintcade) continue;
    const Values& from = values_of(name);
    const auto found = from.find(name);
    const bool undo = found == from.end() && profile_ && shared_.count(name) != 0;
    if (found == from.end() && !undo) continue;
    if (name == kPower) {
      const long value = undo ? 0 : found->second;
      system_.read_power_limit([this, undo, value] {
        if (system_.power_max <= system_.power_min || before_.count(kPower) != 0) {
          return;
        }
        remember(kPower);
        put(kPower, undo ? usual(kPower) : value);
      });
      continue;
    }
    if (is_atom(name) && gamescope_ == nullptr) continue;
    remember(name);
    put(name, undo ? setting.usual : found->second);
  }
  if (again_ != 0 || gamescope_ == nullptr || before_.empty()) return;
  again_ = g_timeout_add_seconds(
      5,
      [](gpointer data) -> gboolean {
        auto* self = static_cast<QuickMenu*>(data);
        self->again_ = 0;
        for (const Setting& setting : kSettings) {
          const std::string name = setting.name;
          if (name == kPower || name == kClock) continue;
          if (setting.everywhere && self->game_ != kTintcade) continue;
          const Values& from = self->values_of(name);
          const auto found = from.find(name);
          if (found != from.end()) self->put(name, found->second);
        }
        return G_SOURCE_REMOVE;
      },
      this);
}

void QuickMenu::restore(bool session_ends) {
  const bool own = Gamescope::is_own_session();
  const bool leaves = own && session_ends;
  if (leaves) {
    load();
    for (const auto& [name, value] : shared_) {
      if (name == kPower && system_.power_max <= system_.power_min) continue;
      before_[name] = usual(name);
    }
  }
  if (leaves || !own) shared_.clear();
  profile_ = false;
  for (const auto& [name, value] : before_) {
    if (own && !leaves && is_everywhere(name)) continue;
    const auto found = shared_.find(name);
    put(name, found == shared_.end() ? value : found->second);
  }
  before_.clear();
}
