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
constexpr double kHead = 78;
constexpr double kFoot = 44;
constexpr int kLimits[] = {0, 15, 20, 24, 30, 40, 45, 50, 60, 72, 90, 120, 144};
constexpr char kPower[] = "power";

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
    default:
      return "";
  }
}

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

void QuickMenu::open() {
  if (open_) return;
  open_ = true;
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
  std::string board;
  std::getline(std::ifstream("/sys/class/dmi/id/board_name"), board);
  const int low = board == "Galileo" ? 45 : board == "Jupiter" ? 40 : 0;
  if (low == 0 || gamescope_->get("GAMESCOPE_DISPLAY_IS_EXTERNAL") != 0) {
    return {};
  }
  std::vector<int> rates = {0};
  for (int rate = low; rate <= (low == 45 ? 90 : 60); rate += 5) {
    rates.push_back(rate);
  }
  return rates;
}

std::vector<QuickMenu::Row> QuickMenu::rows() const {
  std::vector<Row> all;
  const auto title = [&](const char* text) {
    all.push_back({text, Kind::title, tr(text), "", 0, false});
  };
  const auto slider = [&](const char* id, const char* label,
                          const std::string& value, double part) {
    all.push_back({id, Kind::slider, tr(label), value, part, false});
  };
  const bool own = Gamescope::is_own_session();
  const auto tintcade = [&] {
    title("Tintcade");
    if (own) {
      all.push_back(
          {"close", Kind::action, tr("Back to the game"), "", 0, false});
      all.push_back(
          {"tintcade", Kind::action, tr("Open Tintcade"), "", 0, false});
      all.push_back({"close_game", Kind::action,
                     sure_ ? tr("Press again. Unsaved progress is lost.")
                           : tr("Close the game"),
                     "", 0, false});
    }
    all.push_back(
        {"overlay", Kind::action, tr("Friends, chat and more"), "", 0, false});
    if (!own) {
      all.push_back(
          {"close", Kind::action, tr("Back to the game"), "", 0, false});
    }
  };
  if (own && game_ != kTintcade) tintcade();
  title("Sound and screen");
  if (system_.volume >= 0) {
    slider("volume", "Volume",
           system_.muted ? tr("Muted") : percent(system_.volume),
           system_.muted ? 0 : system_.volume / 100.0);
  }
  if (system_.outputs.size() > 1) {
    all.push_back({"output", Kind::choice, tr("Sound output"),
                   system_.output < 0
                       ? tr("Unknown")
                       : system_.outputs[system_.output].title,
                   0, false});
  }
  if (system_.brightness >= 0) {
    slider("brightness", "Brightness", percent(system_.brightness),
           system_.brightness / 100.0);
  }
  if (system_.has_wifi || system_.has_bluetooth) title("Connections");
  if (system_.has_wifi) {
    all.push_back({"wifi", Kind::toggle, tr("Wi-Fi"), system_.network, 0,
                   system_.wifi});
  }
  if (system_.has_bluetooth) {
    all.push_back({"bluetooth", Kind::toggle, tr("Bluetooth"), "", 0,
                   system_.bluetooth});
    if (system_.bluetooth) {
      for (const QuickSystem::Device& device : system_.devices) {
        all.push_back({device.path, Kind::toggle, device.name, "", 0,
                       device.connected});
      }
    }
  }
  const bool power = system_.power_max > system_.power_min;
  if (gamescope_ != nullptr || power) title("Performance");
  if (gamescope_ != nullptr) {
    const long limit = gamescope_->get(Gamescope::kFrameLimit);
    all.push_back({Gamescope::kFrameLimit, Kind::choice, tr("Frame limit"),
                   limit == 0 ? tr("Off") : std::to_string(limit), 0, false});
    if (!refresh_rates().empty()) {
      const long rate = gamescope_->get(Gamescope::kRefreshRate);
      all.push_back({Gamescope::kRefreshRate, Kind::choice, tr("Refresh rate"),
                     rate == 0 ? tr("Automatic")
                               : std::to_string(rate) + " Hz",
                     0, false});
    }
    const long filter =
        std::clamp(gamescope_->get(Gamescope::kFilter), 0L, 4L);
    const std::string names[] = {tr("Smooth"), tr("Pixels"),
                                 tr("Whole pixels"), "FSR", "NIS"};
    all.push_back({Gamescope::kFilter, Kind::choice, tr("Upscaling"),
                   names[filter], 0, false});
    if (filter >= 3) {
      const long sharp =
          20 - std::clamp(gamescope_->get(Gamescope::kSharpness, 2), 0L, 20L);
      slider(Gamescope::kSharpness, "Sharpness", percent(sharp * 5),
             sharp / 20.0);
    }
  }
  if (power) {
    slider(kPower, "Power limit", std::to_string(system_.power_limit) + " W",
           static_cast<double>(system_.power_limit - system_.power_min) /
               (system_.power_max - system_.power_min));
  }
  if (!own) tintcade();
  return all;
}

void QuickMenu::choose(const char* name, long value) {
  if (g_strcmp0(name, kPower) == 0) {
    if (before_.count(name) == 0) before_[name] = system_.power_limit;
    system_.set_power_limit(static_cast<int>(value));
    value = system_.power_limit;
  } else {
    if (before_.count(name) == 0) {
      before_[name] = gamescope_->get(
          name, g_strcmp0(name, Gamescope::kSharpness) == 0 ? 2 : 0);
    }
    gamescope_->set(name, value);
  }
  chosen_[name] = value;
  save();
}

void QuickMenu::step(const std::string& id, int by) {
  if (id == "volume") {
    if (system_.muted) system_.toggle_muted();
    system_.set_volume(system_.volume + by * 5);
  } else if (id == "brightness") {
    system_.set_brightness(system_.brightness + by * 5);
  } else if (id == "output") {
    const int count = static_cast<int>(system_.outputs.size());
    system_.set_output((std::max(0, system_.output) + by + count) % count);
  } else if (id == kPower) {
    choose(kPower, system_.power_limit + by);
  } else if (id == Gamescope::kSharpness) {
    choose(Gamescope::kSharpness,
           std::clamp(gamescope_->get(id.c_str(), 2) - by * 2, 0L, 20L));
  } else if (id == Gamescope::kFilter) {
    choose(Gamescope::kFilter, (gamescope_->get(id.c_str()) + by + 5) % 5);
  } else if (id == Gamescope::kFrameLimit || id == Gamescope::kRefreshRate) {
    const std::vector<int> all =
        id == Gamescope::kFrameLimit
            ? std::vector<int>(std::begin(kLimits), std::end(kLimits))
            : refresh_rates();
    if (all.empty()) return;
    const long now = gamescope_->get(id.c_str());
    int at = 0;
    for (size_t i = 0; i < all.size(); ++i) {
      if (all[i] <= now) at = static_cast<int>(i);
    }
    const int count = static_cast<int>(all.size());
    choose(id == Gamescope::kFrameLimit ? Gamescope::kFrameLimit
                                        : Gamescope::kRefreshRate,
           all[(at + by + count) % count]);
  }
  redraw();
}

void QuickMenu::slide(const std::string& id, double part) {
  part = std::clamp(part, 0.0, 1.0);
  if (id == "volume") {
    if (system_.muted) system_.toggle_muted();
    system_.set_volume(static_cast<int>(std::lround(part * 100)));
  } else if (id == "brightness") {
    system_.set_brightness(static_cast<int>(std::lround(part * 100)));
  } else if (id == kPower) {
    choose(kPower,
           system_.power_min + std::lround(part * (system_.power_max -
                                                   system_.power_min)));
  } else if (id == Gamescope::kSharpness) {
    choose(Gamescope::kSharpness, 20 - std::lround(part * 20));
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
    system_.toggle_muted();
  } else if (id == "wifi") {
    system_.toggle_wifi();
  } else if (id == "bluetooth") {
    system_.toggle_bluetooth();
  } else if (!id.empty() && id[0] == '/') {
    system_.toggle_device(id);
  } else {
    for (const Row& row : rows()) {
      if (row.id == id && row.kind == Kind::choice) step(id, 1);
    }
  }
  redraw();
}

void QuickMenu::move(int by) {
  sure_ = false;
  std::vector<std::string> ids;
  for (const Row& row : rows()) {
    if (row.kind != Kind::title) ids.push_back(row.id);
  }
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
  }
  for (const Row& row : rows()) {
    const auto place = places_.find(row.id);
    if (row.kind == Kind::title || place == places_.end()) continue;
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

  const std::vector<Row> all = rows();
  const bool known = moved_ && std::any_of(all.begin(), all.end(), [this](const Row& row) {
    return row.id == selected_;
  });
  if (!known) {
    selected_.clear();
    for (const Row& row : all) {
      if (row.kind == Kind::title) continue;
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
  write(cr, tr("Quick menu"), x + 4, 14, kHead - 24, 22, true, tint::kText,
        inner * .6);
  write(cr, status, x, 14, kHead - 24, 16, true, tint::kMuted, inner - 4,
        PANGO_ALIGN_RIGHT);
  hint(cr, x, height - kFoot, inner);
}

void QuickMenu::load() {
  JsonNode* root = read_file();
  if (root == nullptr) return;
  JsonNode* games = json_object_get_member(json_node_get_object(root), "games");
  JsonNode* own = games != nullptr && JSON_NODE_HOLDS_OBJECT(games)
                      ? json_object_get_member(json_node_get_object(games),
                                               game_.c_str())
                      : nullptr;
  if (own != nullptr && JSON_NODE_HOLDS_OBJECT(own)) {
    JsonObject* values = json_node_get_object(own);
    for (const char* name :
         {Gamescope::kFrameLimit, Gamescope::kRefreshRate, Gamescope::kFilter,
          Gamescope::kSharpness, kPower}) {
      JsonNode* value = json_object_get_member(values, name);
      if (value != nullptr && JSON_NODE_HOLDS_VALUE(value) &&
          json_node_get_value_type(value) == G_TYPE_INT64) {
        chosen_[name] = std::clamp<gint64>(json_node_get_int(value), 0, 1000);
      }
    }
  }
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
  JsonObject* own = json_object_new();
  for (const auto& [name, value] : chosen_) {
    json_object_set_int_member(own, name.c_str(), value);
  }
  json_object_set_object_member(json_object_get_object_member(top, "games"),
                                game_.c_str(), own);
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
  const auto set = [this] {
    for (const auto& [name, value] : std::map<std::string, long>(chosen_)) {
      if (name == kPower) continue;
      if (gamescope_ == nullptr) continue;
      if (before_.count(name) == 0) {
        before_[name] =
            gamescope_->get(name.c_str(), name == Gamescope::kSharpness ? 2 : 0);
      }
      gamescope_->set(name.c_str(), value);
    }
  };
  set();
  if (chosen_.count(kPower) != 0) {
    system_.read_power_limit([this] {
      if (system_.power_max <= system_.power_min || before_.count(kPower) != 0) {
        return;
      }
      before_[kPower] = system_.power_limit;
      system_.set_power_limit(static_cast<int>(chosen_[kPower]));
    });
  }
  if (again_ != 0 || gamescope_ == nullptr || chosen_.empty()) return;
  again_ = g_timeout_add_seconds(
      5,
      [](gpointer data) -> gboolean {
        auto* self = static_cast<QuickMenu*>(data);
        self->again_ = 0;
        for (const auto& [name, value] : self->chosen_) {
          if (name != kPower) self->gamescope_->set(name.c_str(), value);
        }
        return G_SOURCE_REMOVE;
      },
      this);
}

void QuickMenu::restore() {
  for (const auto& [name, value] : before_) {
    if (name == kPower) {
      system_.set_power_limit(static_cast<int>(value));
    } else if (gamescope_ != nullptr) {
      gamescope_->set(name.c_str(), value);
    }
  }
  before_.clear();
}
