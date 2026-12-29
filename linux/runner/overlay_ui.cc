#include "overlay_ui.h"

#include <fontconfig/fontconfig.h>
#include <malloc.h>
#include <glib/gstdio.h>

#include <algorithm>
#include <cstring>

#include "overlay_state.h"

namespace {

// ---------------------------------------------------------------------------
// Where everything goes, measured on a 1920 x 1080 screen.

constexpr double kMargin = 48;
constexpr double kGap = 24;
constexpr double kTop = 120;
constexpr double kBottom = 156;
constexpr double kDockButton = 64;
constexpr double kDockHeight = 56;
constexpr double kDockGap = 4;
constexpr double kDockBottom = 44;
constexpr int kColumns = 4;
constexpr double kMinWidth = 280;
constexpr double kMinHeight = 200;

struct PanelSpec {
  const char* id;
  const char* title;
  const char* icon;
  int view;
  int column;
  double height;
};

// Panels of one column are stacked in this order.
constexpr PanelSpec kPanels[kPanelCount] = {
    {"overview", "Overview", "dashboard", 0, 0, 380},
    {"achievements", "Achievements", "trophy", 0, 0, 400},
    {"browser", "Browser and guides", "globe", 0, 1, 560},
    {"notes", "Notes", "edit_note", 0, 2, 470},
    {"performance", "Performance", "speed", 0, 2, 100},
    {"friends", "Friends and chat", "group", 0, 3, 620},
    {"discussions", "Discussions", "forum", 1, 0, 400},
    {"controller", "Controller settings", "gamepad", 1, 0, 380},
    {"screenshots", "Screenshots and recordings", "photos", 1, 1, 520},
    {"music", "Music", "music", 1, 1, 260},
    {"workshop", "Workshop", "tools", 1, 2, 400},
    {"settings", "Settings", "settings", 1, 2, 380},
};
constexpr double kColumnWidth[2][kColumns] = {{420, 620, 340, 372},
                                              {600, 700, 476, 0}};

struct DockSpec {
  PanelId panel;
  const char* icon;
  const char* label;
};

constexpr DockSpec kDock[] = {
    {kOverview, "dashboard", "Overview"},
    {kFriends, "group", "Friends and chat"},
    {kAchievements, "trophy", "Achievements"},
    {kBrowser, "book", "Guides"},
    {kDiscussions, "forum", "Discussions"},
    {kBrowser, "globe", "Browser"},
    {kNotes, "edit_note", "Notes"},
    {kScreenshots, "photos", "Screenshots and recordings"},
    {kMusic, "music", "Music"},
    {kWorkshop, "tools", "Workshop"},
    {kController, "gamepad", "Controller settings"},
    {kPerformance, "speed", "Performance"},
    {kSettings, "settings", "Settings"},
};
constexpr int kDockCount = G_N_ELEMENTS(kDock);
constexpr int kDockGuides = 3;

struct Rect {
  double x, y, width, height;
};

bool overlaps(const GdkRectangle& a, const GdkRectangle& b) {
  return gdk_rectangle_intersect(&a, &b, nullptr);
}

// Panels that show what Steam has about a game.
bool has_panel(const OverlayUi* ui, int id) {
  return ui->game.on_steam || (id != kAchievements && id != kBrowser &&
                               id != kDiscussions && id != kWorkshop);
}

Rect design_rect(const OverlayUi* ui, PanelId id) {
  const PanelSpec& spec = kPanels[id];
  const double width = ui->width / ui->scale;
  const double height = ui->height / ui->scale;
  const double* columns = kColumnWidth[spec.view];
  double design_width = 0;
  int count = 0;
  for (; count < kColumns && columns[count] > 0; ++count) {
    design_width += columns[count];
  }
  const double available = width - 2 * kMargin - (count - 1) * kGap;
  // Very wide screens get wider gaps instead of ever wider panels.
  const double stretch = std::min(available / design_width, 1.2);
  const double gap =
      (width - 2 * kMargin - design_width * stretch) / std::max(1, count - 1);
  double x = kMargin;
  for (int i = 0; i < spec.column; ++i) x += columns[i] * stretch + gap;

  // The performance strip keeps its height; the others share what is left.
  double flexible = 0, fixed = -kGap;
  for (int i = 0; i < kPanelCount; ++i) {
    if (kPanels[i].view != spec.view || kPanels[i].column != spec.column) continue;
    (i == kPerformance ? fixed : flexible) += kPanels[i].height;
    fixed += kGap;
  }
  const double room =
      std::min((height - kTop - kBottom) / (1080 - kTop - kBottom), 1.25);
  const double factor = ((flexible + fixed) * room - fixed) / flexible;
  double y = kTop;
  for (int i = 0; i < id; ++i) {
    if (kPanels[i].view != spec.view || kPanels[i].column != spec.column ||
        !has_panel(ui, i)) {
      continue;
    }
    y += kPanels[i].height * (i == kPerformance ? 1 : factor) + kGap;
  }
  return {x, y, columns[spec.column] * stretch,
          spec.height * (id == kPerformance ? 1 : factor)};
}

double scale_for(int width, int height) {
  const double design = std::min(width / 1920.0, height / 1080.0);
  // Text stays readable on small screens as long as the dock still fits.
  const double readable = std::min({0.8, width / 1360.0, height / 760.0});
  return std::max(design, readable);
}

bool shown_when_closed(const OverlayUi* ui, int id) {
  return id == kPerformance ? !ui->performance_corner.empty()
                            : ui->panels[id].pinned && ui->panels[id].open &&
                                  has_panel(ui, id);
}

void place(OverlayUi* ui, int id, int x, int y) {
  Panel& panel = ui->panels[id];
  panel.rect.x = std::clamp(x, 0, std::max(0, ui->width - panel.rect.width));
  panel.rect.y = std::clamp(y, 0, std::max(0, ui->height - panel.rect.height));
  gtk_fixed_move(GTK_FIXED(ui->stage), panel.frame, panel.rect.x, panel.rect.y);
}

// Pinned panels come from both views and can share a place. The nearest free
// one is used then.
void avoid(OverlayUi* ui, int id, const std::vector<GdkRectangle>& taken) {
  Panel& panel = ui->panels[id];
  const auto is_free = [&](const GdkRectangle& rect) {
    return std::none_of(taken.begin(), taken.end(), [&](const GdkRectangle& other) {
      return overlaps(rect, other);
    });
  };
  if (is_free(panel.rect)) return;
  const int step = std::max(8, ui->px(24));
  const int edge = ui->px(kGap);
  GdkRectangle best = panel.rect;
  double nearest = G_MAXDOUBLE;
  GdkRectangle rect = panel.rect;
  for (rect.y = edge; rect.y + rect.height <= ui->height - edge; rect.y += step) {
    for (rect.x = edge; rect.x + rect.width <= ui->width - edge; rect.x += step) {
      const double distance =
          std::hypot(rect.x - panel.rect.x, rect.y - panel.rect.y);
      if (distance >= nearest || !is_free(rect)) continue;
      nearest = distance;
      best = rect;
    }
  }
  place(ui, id, best.x, best.y);
}

void place_in_corner(OverlayUi* ui, int id, const std::string& corner) {
  const GdkRectangle& rect = ui->panels[id].rect;
  const int edge = ui->px(kGap);
  const bool left = corner.find("left") != std::string::npos;
  const bool top = corner.find("top") != std::string::npos;
  place(ui, id, left ? edge : ui->width - rect.width - edge,
        top ? edge : ui->height - rect.height - edge);
}

// ---------------------------------------------------------------------------
// Dock.

struct DockButton {
  OverlayUi* ui;
  int index;
  bool first, last;
  double lit = 0;  // 0 closed, 1 open; in between while it changes.
  double from = 0;
  gint64 start = 0;
};

bool dock_lit(const OverlayUi* ui, int index) {
  const PanelId id = kDock[index].panel;
  if (!ui->panels[id].open || kPanels[id].view != ui->view) return false;
  return id != kBrowser || ui->browser_guides == (index == kDockGuides);
}

guint32 blend(guint32 from, guint32 to, double amount) {
  guint32 out = 0;
  for (const int shift : {16, 8, 0}) {
    const double a = (from >> shift) & 0xff, b = (to >> shift) & 0xff;
    out |= static_cast<guint32>(std::lround(a + (b - a) * amount)) << shift;
  }
  return out;
}

void dock_path(cairo_t* cr, double w, double h, double left, double right) {
  // Corners bulge a little more than a circle.
  constexpr double k = 2.0 / 3.0;
  cairo_new_path(cr);
  cairo_move_to(cr, left, 0);
  cairo_line_to(cr, w - right, 0);
  cairo_curve_to(cr, w - right + right * k, 0, w, right - right * k, w, right);
  cairo_line_to(cr, w, h - right);
  cairo_curve_to(cr, w, h - right + right * k, w - right + right * k, h, w - right,
                 h);
  cairo_line_to(cr, left, h);
  cairo_curve_to(cr, left - left * k, h, 0, h - left + left * k, 0, h - left);
  cairo_line_to(cr, 0, left);
  cairo_curve_to(cr, 0, left - left * k, left - left * k, 0, left, 0);
  cairo_close_path(cr);
}

gboolean on_dock_draw(GtkWidget* widget, cairo_t* cr, gpointer data) {
  const auto* button = static_cast<DockButton*>(data);
  const double w = gtk_widget_get_allocated_width(widget);
  const double h = gtk_widget_get_allocated_height(widget);
  const double small = 8 * button->ui->scale;
  const double radius = small + (h / 2 - small) * button->lit;
  dock_path(cr, w, h, button->first ? h / 2 : radius,
            button->last ? h / 2 : radius);
  const GtkStateFlags state = gtk_widget_get_state_flags(widget);
  const bool hover = state & GTK_STATE_FLAG_PRELIGHT;
  const guint32 closed = hover ? 0x5F469F : tint::kContainer;
  const guint32 open = hover ? 0xDDCEFF : tint::kPrimary;
  set_color(cr, blend(closed, open, button->lit));
  cairo_fill_preserve(cr);
  if (gtk_widget_has_visible_focus(widget)) {
    set_color(cr, tint::kText);
    cairo_set_line_width(cr, 4 * button->ui->scale);
    cairo_save(cr);
    cairo_clip_preserve(cr);
    cairo_stroke(cr);
    cairo_restore(cr);
  }
  const double size = 24 * button->ui->scale;
  draw_icon(cr, kDock[button->index].icon, (w - size) / 2, (h - size) / 2, size,
            blend(tint::kOnContainer, tint::kOnPrimary, button->lit));
  if (kDock[button->index].panel == kFriends &&
      (!button->ui->unread.empty() || !button->ui->requests.empty())) {
    const double r = 7 * button->ui->scale;
    cairo_arc(cr, (w + size) / 2 + r * 0.4, (h - size) / 2 - r * 0.2, r, 0, 2 * G_PI);
    set_color(cr, blend(tint::kMarker, 0x8C1D18, button->lit));
    cairo_fill_preserve(cr);
    set_color(cr, blend(closed, open, button->lit));
    cairo_set_line_width(cr, 2.5 * button->ui->scale);
    cairo_stroke(cr);
  }
  return TRUE;
}

gboolean on_dock_frame(GtkWidget* widget, GdkFrameClock* clock, gpointer data) {
  auto* button = static_cast<DockButton*>(data);
  const gint64 now = gdk_frame_clock_get_frame_time(clock);
  const double target = dock_lit(button->ui, button->index) ? 1 : 0;
  if (button->start == 0) {
    button->start = now;
    button->from = button->lit;
  }
  const double t = std::min((now - button->start) / 260000.0, 1.0);
  button->lit = button->from + (target - button->from) * ease_out_quint(t);
  gtk_widget_queue_draw(widget);
  if (t < 1) return G_SOURCE_CONTINUE;
  button->start = 0;
  g_object_set_data(G_OBJECT(widget), "animating", nullptr);
  return G_SOURCE_REMOVE;
}

// Puts a panel above the others without losing what is typed into it.
void raise_panel(OverlayUi* ui, int id) {
  Panel& panel = ui->panels[id];
  GList* children = gtk_container_get_children(GTK_CONTAINER(ui->stage));
  const bool on_top = g_list_last(children)->data == panel.frame;
  g_list_free(children);
  if (on_top) return;
  g_object_ref(panel.frame);
  gtk_container_remove(GTK_CONTAINER(ui->stage), panel.frame);
  gtk_fixed_put(GTK_FIXED(ui->stage), panel.frame, panel.rect.x, panel.rect.y);
  g_object_unref(panel.frame);
}

void reveal(OverlayUi* ui, PanelId id) {
  ui->panels[id].open = true;
  ui->view = kPanels[id].view;
  ui_layout(ui);
  raise_panel(ui, id);
}

void toggle_panel(OverlayUi* ui, int index) {
  const PanelId id = kDock[index].panel;
  Panel& panel = ui->panels[id];
  const bool guides = index == kDockGuides;
  if (dock_lit(ui, index)) {
    panel.open = false;
    ui_layout(ui);
  } else {
    if (id == kBrowser && ui->browser_guides != guides) {
      ui->browser_guides = guides;
      ui->page = Article();
      ui_refresh(ui, kBrowser);
    }
    reveal(ui, id);
  }
  ui_save_state(ui);
}

void build_dock(OverlayUi* ui) {
  clear_container(ui->dock);
  gtk_box_set_spacing(GTK_BOX(ui->dock), ui->px(kDockGap));
  std::vector<int> shown;
  for (int i = 0; i < kDockCount; ++i) {
    if (has_panel(ui, kDock[i].panel)) shown.push_back(i);
  }
  for (const int i : shown) {
    GtkWidget* button =
        button_new("dock", nullptr, [ui, i] { toggle_panel(ui, i); });
    gtk_widget_set_size_request(button, ui->px(kDockButton), ui->px(kDockHeight));
    gtk_widget_set_tooltip_text(button, kDock[i].label);
    atk_object_set_name(gtk_widget_get_accessible(button), kDock[i].label);
    auto* state = new DockButton{ui, i, i == shown.front(), i == shown.back(),
                                 dock_lit(ui, i) ? 1.0 : 0.0};
    g_object_set_data_full(
        G_OBJECT(button), "dock-button", state,
        [](gpointer data) { delete static_cast<DockButton*>(data); });
    g_signal_connect(button, "draw", G_CALLBACK(on_dock_draw), state);
    append(ui->dock, button);
  }
  gtk_widget_show_all(ui->dock);
}

// ---------------------------------------------------------------------------
// Panels.

void update_pin(OverlayUi* ui, int id) {
  Panel& panel = ui->panels[id];
  if (panel.pin == nullptr) return;
  if (GtkWidget* icon = gtk_bin_get_child(GTK_BIN(panel.pin))) {
    gtk_widget_destroy(icon);
  }
  gtk_container_add(
      GTK_CONTAINER(panel.pin),
      icon_new("pin", ui->px(24), panel.pinned ? tint::kOnPrimary : tint::kMuted));
  gtk_widget_show_all(panel.pin);
  set_class(panel.pin, "on", panel.pinned);
  const char* label = panel.pinned ? "Unpin" : "Keep over the game";
  gtk_widget_set_tooltip_text(panel.pin, label);
  atk_object_set_name(gtk_widget_get_accessible(panel.pin), label);
}

struct Drag {
  OverlayUi* ui;
  int id;
  bool pressed = false;
  bool moving = false;
  double start_x = 0, start_y = 0;
  int panel_x = 0, panel_y = 0;
};

// While the overlay is open it holds the mouse, so X no longer keeps the events
// of a drag with the widget it started on.
gboolean on_drag_event(GtkWidget* area, GdkEvent* event, gpointer data) {
  auto* drag = static_cast<Drag*>(data);
  OverlayUi* ui = drag->ui;
  Panel& panel = ui->panels[drag->id];
  switch (event->type) {
    case GDK_BUTTON_PRESS:
      if (event->button.button != 1 || !ui->is_open) return FALSE;
      drag->pressed = true;
      drag->moving = false;
      gtk_grab_add(area);
      drag->start_x = event->button.x_root;
      drag->start_y = event->button.y_root;
      drag->panel_x = panel.rect.x;
      drag->panel_y = panel.rect.y;
      return TRUE;
    case GDK_MOTION_NOTIFY: {
      if (!drag->pressed) return FALSE;
      if ((event->motion.state & GDK_BUTTON1_MASK) == 0) {
        drag->pressed = false;
        gtk_grab_remove(area);
        return FALSE;
      }
      const double dx = event->motion.x_root - drag->start_x;
      const double dy = event->motion.y_root - drag->start_y;
      if (!drag->moving && std::hypot(dx, dy) < ui->px(6)) return TRUE;
      drag->moving = true;
      place(ui, drag->id, drag->panel_x + dx, drag->panel_y + dy);
      return TRUE;
    }
    case GDK_BUTTON_RELEASE:
      if (!drag->pressed || event->button.button != 1) return FALSE;
      drag->pressed = false;
      gtk_grab_remove(area);
      if (!drag->moving) return TRUE;
      panel.moved_x = static_cast<double>(panel.rect.x) / ui->width;
      panel.moved_y = static_cast<double>(panel.rect.y) / ui->height;
      raise_panel(ui, drag->id);
      ui_refresh(ui, kSettings);
      ui_save_state(ui);
      return TRUE;
    default:
      return FALSE;
  }
}

// The size a panel should have now, in pixels.
void panel_size(const OverlayUi* ui, int id, int* width, int* height) {
  const Panel& panel = ui->panels[id];
  const Rect rect = design_rect(ui, static_cast<PanelId>(id));
  double w = ui->px(rect.width), h = ui->px(rect.height);
  if (id == kPerformance) {
    if (!ui->is_open && ui->performance_detail != kAllDetails) {
      w *= ui->performance_detail == kFpsOnly ? 0.32 : 0.76;
      h *= 0.84;
    }
  } else if (panel.sized_w > 0) {
    w = std::clamp<double>(panel.sized_w * ui->width, ui->px(kMinWidth), ui->width);
    h = std::clamp<double>(panel.sized_h * ui->height, ui->px(kMinHeight),
                           ui->height);
  }
  *width = std::lround(w);
  *height = std::lround(h);
}

struct Resize {
  OverlayUi* ui;
  int id;
  bool wide = false, tall = false;  // What is being pulled at.
  double start_x = 0, start_y = 0;
  int width = 0, height = 0;
  gint64 drawn = 0;
};

// Panels are resized at their right and lower edge. What is inside keeps clear
// of these, so the events reach the frame.
gboolean on_frame_event(GtkWidget* frame, GdkEvent* event, gpointer data) {
  auto* resize = static_cast<Resize*>(data);
  OverlayUi* ui = resize->ui;
  Panel& panel = ui->panels[resize->id];
  GdkWindow* window = gtk_widget_get_window(frame);
  const bool pulling = resize->wide || resize->tall;
  if (!ui->is_open || (!pulling && event->any.window != window)) return FALSE;
  const auto edges = [&](double x, double y, bool* wide, bool* tall) {
    const double right = panel.rect.width - x, lower = panel.rect.height - y;
    const bool corner = right <= ui->px(24) && lower <= ui->px(24);
    *wide = corner || right <= ui->px(10);
    *tall = corner || lower <= ui->px(8);
  };
  switch (event->type) {
    case GDK_BUTTON_PRESS:
      if (event->button.button != 1) return FALSE;
      edges(event->button.x, event->button.y, &resize->wide, &resize->tall);
      if (!resize->wide && !resize->tall) return FALSE;
      resize->start_x = event->button.x_root;
      resize->start_y = event->button.y_root;
      resize->width = panel.rect.width;
      resize->height = panel.rect.height;
      gtk_grab_add(frame);
      return TRUE;
    case GDK_MOTION_NOTIFY: {
      if (!pulling) {
        bool wide = false, tall = false;
        edges(event->motion.x, event->motion.y, &wide, &tall);
        GdkCursor* cursor =
            wide || tall ? gdk_cursor_new_from_name(
                               gdk_window_get_display(window),
                               wide && tall ? "se-resize"
                                            : wide ? "ew-resize" : "ns-resize")
                         : nullptr;
        gdk_window_set_cursor(window, cursor);
        if (cursor != nullptr) g_object_unref(cursor);
        return FALSE;
      }
      if ((event->motion.state & GDK_BUTTON1_MASK) == 0) {
        resize->wide = resize->tall = false;
        gtk_grab_remove(frame);
        return FALSE;
      }
      const double w = resize->width + (event->motion.x_root - resize->start_x);
      const double h = resize->height + (event->motion.y_root - resize->start_y);
      panel.sized_w =
          (resize->wide ? std::clamp<double>(w, ui->px(kMinWidth),
                                             ui->width - panel.rect.x)
                        : panel.rect.width) /
          ui->width;
      panel.sized_h =
          (resize->tall ? std::clamp<double>(h, ui->px(kMinHeight),
                                             ui->height - panel.rect.y)
                        : panel.rect.height) /
          ui->height;
      // The contents are built for a width, which takes a moment.
      const gint64 now = g_get_monotonic_time();
      if (now - resize->drawn < 40000) return TRUE;
      resize->drawn = now;
      ui_layout(ui);
      return TRUE;
    }
    case GDK_BUTTON_RELEASE:
      if (!pulling || event->button.button != 1) return FALSE;
      resize->wide = resize->tall = false;
      gtk_grab_remove(frame);
      ui_layout(ui);
      // Not earlier: it gets another window, which would end the pull.
      raise_panel(ui, resize->id);
      ui_refresh(ui, kSettings);
      ui_save_state(ui);
      return TRUE;
    default:
      return FALSE;
  }
}

GtkWidget* drag_area(OverlayUi* ui, int id) {
  GtkWidget* area = gtk_event_box_new();
  gtk_event_box_set_visible_window(GTK_EVENT_BOX(area), FALSE);
  gtk_widget_add_events(area, GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK |
                                  GDK_BUTTON1_MOTION_MASK);
  g_signal_connect_data(
      area, "event", G_CALLBACK(on_drag_event), new Drag{ui, id},
      [](gpointer data, GClosure*) { delete static_cast<Drag*>(data); },
      static_cast<GConnectFlags>(0));
  return area;
}

void build_frame(OverlayUi* ui, int id) {
  Panel& panel = ui->panels[id];
  const PanelSpec& spec = kPanels[id];
  clear_container(panel.frame);
  panel.pin = nullptr;
  panel.dirty = true;
  if (id == kPerformance) {
    GtkWidget* area = drag_area(ui, id);
    panel.body = box_new(false, 0);
    gtk_container_add(GTK_CONTAINER(area), panel.body);
    gtk_container_add(GTK_CONTAINER(panel.frame), area);
    gtk_widget_show_all(area);
    return;
  }
  // The large count of achievements brings some space of its own.
  GtkWidget* column = box_new(true, ui->px(id == kAchievements ? 6 : 14));
  GtkWidget* area = drag_area(ui, id);
  GtkWidget* header = box_new(false, 0);
  set_margin(header, ui->px(14), ui->px(22), 0, ui->px(22));
  gtk_widget_set_size_request(header, -1, ui->px(32));
  append(header, icon_new(spec.icon, ui->px(24), tint::kPrimary));
  GtkWidget* title = label_new(spec.title, "panel-title");
  gtk_widget_set_margin_start(title, ui->px(10));
  append(header, title, true);

  const int size = ui->px(32);
  panel.pin = button_new("icon-button", nullptr, [ui, id] {
    Panel& panel = ui->panels[id];
    panel.pinned = !panel.pinned;
    update_pin(ui, id);
    ui_refresh(ui, kNotes);
    ui_layout(ui);
    ui_save_state(ui);
  });
  gtk_widget_set_size_request(panel.pin, size, size);
  gtk_widget_set_valign(panel.pin, GTK_ALIGN_CENTER);
  gtk_widget_set_margin_end(panel.pin, ui->px(6));
  update_pin(ui, id);
  append(header, panel.pin);
  GtkWidget* close =
      button_new("icon-button", icon_new("close", ui->px(22), tint::kMuted),
                 [ui, id] {
                   ui->panels[id].open = false;
                   ui_layout(ui);
                   ui_save_state(ui);
                 });
  gtk_widget_set_size_request(close, size, size);
  gtk_widget_set_valign(close, GTK_ALIGN_CENTER);
  gtk_widget_set_tooltip_text(close, "Close");
  atk_object_set_name(gtk_widget_get_accessible(close), "Close");
  append(header, close);
  gtk_container_add(GTK_CONTAINER(area), header);
  append(column, area);

  panel.body = box_new(true, ui->px(8));
  // Five rows fit into the overview exactly.
  set_margin(panel.body, 0, ui->px(20), ui->px(id == kOverview ? 8 : 16),
             ui->px(20));
  append(column, panel.body, true);
  gtk_container_add(GTK_CONTAINER(panel.frame), column);
  gtk_widget_show_all(column);
}

void rebuild(OverlayUi* ui) {
  const std::string css = overlay_css(ui->scale);
  GError* error = nullptr;
  if (!gtk_css_provider_load_from_data(ui->css, css.c_str(), -1, &error)) {
    if (ui->callbacks.log != nullptr) {
      ui->callbacks.log(error->message, ui->user_data);
    }
    g_clear_error(&error);
  }
  for (int i = 0; i < kPanelCount; ++i) {
    if (i == kNotes) ui_save_note(ui);
    build_frame(ui, i);
  }
  build_dock(ui);
  gtk_box_set_spacing(GTK_BOX(gtk_bin_get_child(GTK_BIN(ui->pill))), ui->px(26));
  gtk_widget_set_size_request(ui->pill, ui->px(192), ui->px(48));
  set_margin(ui->pill, ui->px(35), ui->px(kMargin), 0, 0);
}

void update_clock(OverlayUi* ui) {
  GDateTime* now = g_date_time_new_now_local();
  gchar* time = g_date_time_format(now, "%H:%M");
  gtk_label_set_text(GTK_LABEL(ui->clock), time);
  g_free(time);
  g_date_time_unref(now);
  std::string session = "Session just started";
  if (ui->session_start != 0) {
    const gint64 minutes =
        (g_get_monotonic_time() - ui->session_start) / (60 * G_USEC_PER_SEC);
    if (minutes >= 60) {
      session = "Session " + std::to_string(minutes / 60) + " h " +
                std::to_string(minutes % 60) + " min";
    } else if (minutes > 0) {
      session = "Session " + std::to_string(minutes) + " min";
    }
  }
  gtk_label_set_text(GTK_LABEL(ui->session_label), (session + " ·").c_str());
}

gboolean on_tick(gpointer data) {
  auto* ui = static_cast<OverlayUi*>(data);
  if (ui->is_open) update_clock(ui);
  if (ui->panels[kPerformance].shown) {
    ui->system.update();
    ui->fps = ui->frames.take();
    if (ui->fps >= 0) {
      auto& history = ui->fps_history;
      if (history.size() >= 60) history.erase(history.begin());
      history.push_back(ui->fps);
    }
  }
  for (int i = 0; i < kPanelCount; ++i) {
    if (ui->panels[i].shown) panel_tick(ui, static_cast<PanelId>(i));
  }
  return G_SOURCE_CONTINUE;
}

// Nothing runs while there is nothing to see.
void update_ticking(OverlayUi* ui) {
  bool any = ui->is_open;
  for (const Panel& panel : ui->panels) any = any || panel.shown;
  if (any && ui->tick == 0) {
    ui->tick = g_timeout_add(1000, on_tick, ui);
  } else if (!any && ui->tick != 0) {
    g_source_remove(ui->tick);
    ui->tick = 0;
  }
  ui->frames.watch(ui->panels[kPerformance].shown ? ui->game_window : 0);
}

// Most of a session is spent in the game. What is not on screen is built again
// when it is needed.
void release_memory(OverlayUi* ui) {
  ui_save_note(ui);
  for (Panel& panel : ui->panels) {
    if (panel.shown || panel.body == nullptr) continue;
    g_object_set_data(G_OBJECT(panel.body), "field", nullptr);
    clear_container(panel.body);
    panel.dirty = true;
  }
  ui->images.release();
  if (!ui->panels[kPerformance].shown) ui->system.release();
#ifdef __GLIBC__
  malloc_trim(0);
#endif
}

constexpr const char* kKeyNames[kKeyCount] = {"screenshotKey", "clipKey"};
constexpr const char* kDefaultKeys[kKeyCount] = {"F12", "<Control>F11"};

// Writes a shortcut the way GTK reads it and the way people do.
KeyBinding describe_key(guint key, GdkModifierType modifiers) {
  KeyBinding out;
  for (const auto& part : {std::make_pair(GDK_CONTROL_MASK, "Control"),
                           std::make_pair(GDK_MOD1_MASK, "Alt"),
                           std::make_pair(GDK_SHIFT_MASK, "Shift")}) {
    if ((modifiers & part.first) == 0) continue;
    out.accelerator += std::string("<") + part.second + ">";
    out.label +=
        std::string(part.first == GDK_CONTROL_MASK ? "Ctrl" : part.second) + " + ";
  }
  const gchar* known = gdk_keyval_name(key);
  std::string name = known != nullptr ? known : "";
  if (name.size() == 1) name[0] = g_ascii_toupper(name[0]);
  out.accelerator += name;
  out.label += name;
  return out;
}

void set_key(OverlayUi* ui, int id, const std::string& accelerator) {
  guint key = 0;
  auto modifiers = static_cast<GdkModifierType>(0);
  if (!accelerator.empty()) {
    gtk_accelerator_parse(accelerator.c_str(), &key, &modifiers);
  }
  ui->keys[id] = key != 0 ? describe_key(key, modifiers) : KeyBinding();
  if (ui->callbacks.set_key != nullptr) {
    ui->callbacks.set_key(id, key, modifiers, ui->user_data);
  }
}

std::string json_state(OverlayUi* ui) {
  JsonBuilder* b = json_builder_new();
  const auto text = [b](const char* key, const std::string& value) {
    json_builder_set_member_name(b, key);
    json_builder_add_string_value(b, value.c_str());
  };
  json_builder_begin_object(b);
  text("type", "action");
  text("action", "save_state");
  json_builder_set_member_name(b, "state");
  json_builder_begin_object(b);
  json_builder_set_member_name(b, "view");
  json_builder_add_int_value(b, ui->view);
  json_builder_set_member_name(b, "opacity");
  json_builder_add_double_value(b, ui->opacity);
  text("notifications", ui->notice_corner);
  text("performance", ui->performance_corner);
  if (!ui->shortcut_accelerator.empty()) text("shortcut", ui->shortcut_accelerator);
  for (int i = 0; i < kKeyCount; ++i) text(kKeyNames[i], ui->keys[i].accelerator);
  json_builder_set_member_name(b, "performanceDetail");
  json_builder_add_int_value(b, ui->performance_detail);
  json_builder_set_member_name(b, "clipSeconds");
  json_builder_add_int_value(b, ui->clip_seconds);
  json_builder_set_member_name(b, "quiet");
  json_builder_add_boolean_value(b, ui->quiet);
  json_builder_set_member_name(b, "folded");
  json_builder_begin_array(b);
  for (const std::string& group : ui->folded) {
    json_builder_add_string_value(b, group.c_str());
  }
  json_builder_end_array(b);
  json_builder_set_member_name(b, "guides");
  json_builder_add_boolean_value(b, ui->browser_guides);
  json_builder_set_member_name(b, "panels");
  json_builder_begin_object(b);
  for (int i = 0; i < kPanelCount; ++i) {
    const Panel& panel = ui->panels[i];
    json_builder_set_member_name(b, kPanels[i].id);
    json_builder_begin_object(b);
    json_builder_set_member_name(b, "open");
    json_builder_add_boolean_value(b, panel.open);
    json_builder_set_member_name(b, "pinned");
    json_builder_add_boolean_value(b, panel.pinned);
    if (panel.moved_x >= 0) {
      json_builder_set_member_name(b, "x");
      json_builder_add_double_value(b, panel.moved_x);
      json_builder_set_member_name(b, "y");
      json_builder_add_double_value(b, panel.moved_y);
    }
    if (panel.sized_w > 0) {
      json_builder_set_member_name(b, "width");
      json_builder_add_double_value(b, panel.sized_w);
      json_builder_set_member_name(b, "height");
      json_builder_add_double_value(b, panel.sized_h);
    }
    json_builder_end_object(b);
  }
  json_builder_end_object(b);
  json_builder_end_object(b);
  json_builder_end_object(b);
  JsonNode* root = json_builder_get_root(b);
  gchar* line = json_to_string(root, FALSE);
  std::string out = line;
  g_free(line);
  json_node_unref(root);
  g_object_unref(b);
  return out;
}

void send_line(OverlayUi* ui, const std::string& line) {
  if (ui->callbacks.send != nullptr) ui->callbacks.send(line.c_str(), ui->user_data);
}

void flush_saves(OverlayUi* ui) {
  if (ui->state_timer != 0) {
    g_source_remove(ui->state_timer);
    ui->state_timer = 0;
    send_line(ui, json_state(ui));
  }
  ui_save_note(ui);
}

// ---------------------------------------------------------------------------
// Messages from Tintcade.

std::string json_text(JsonObject* object, const char* key,
                      const std::string& fallback = "") {
  JsonNode* node = object != nullptr ? json_object_get_member(object, key) : nullptr;
  if (node == nullptr || !JSON_NODE_HOLDS_VALUE(node) ||
      json_node_get_value_type(node) != G_TYPE_STRING) {
    return fallback;
  }
  return json_node_get_string(node);
}

double json_number(JsonObject* object, const char* key, double fallback) {
  JsonNode* node = object != nullptr ? json_object_get_member(object, key) : nullptr;
  if (node == nullptr || !JSON_NODE_HOLDS_VALUE(node)) return fallback;
  const GType type = json_node_get_value_type(node);
  return type == G_TYPE_INT64 || type == G_TYPE_DOUBLE ? json_node_get_double(node)
                                                       : fallback;
}

bool json_flag(JsonObject* object, const char* key, bool fallback = false) {
  JsonNode* node = object != nullptr ? json_object_get_member(object, key) : nullptr;
  if (node == nullptr || !JSON_NODE_HOLDS_VALUE(node) ||
      json_node_get_value_type(node) != G_TYPE_BOOLEAN) {
    return fallback;
  }
  return json_node_get_boolean(node);
}

JsonObject* json_child(JsonObject* object, const char* key) {
  JsonNode* node = object != nullptr ? json_object_get_member(object, key) : nullptr;
  return node != nullptr && JSON_NODE_HOLDS_OBJECT(node) ? json_node_get_object(node)
                                                         : nullptr;
}

std::vector<JsonObject*> json_objects(JsonObject* object, const char* key) {
  std::vector<JsonObject*> out;
  JsonNode* node = object != nullptr ? json_object_get_member(object, key) : nullptr;
  if (node == nullptr || !JSON_NODE_HOLDS_ARRAY(node)) return out;
  JsonArray* array = json_node_get_array(node);
  for (guint i = 0; i < json_array_get_length(array); ++i) {
    JsonNode* item = json_array_get_element(array, i);
    if (JSON_NODE_HOLDS_OBJECT(item)) out.push_back(json_node_get_object(item));
  }
  return out;
}

std::vector<std::string> json_texts(JsonObject* object, const char* key) {
  std::vector<std::string> out;
  JsonNode* node = object != nullptr ? json_object_get_member(object, key) : nullptr;
  if (node == nullptr || !JSON_NODE_HOLDS_ARRAY(node)) return out;
  JsonArray* array = json_node_get_array(node);
  for (guint i = 0; i < json_array_get_length(array); ++i) {
    JsonNode* item = json_array_get_element(array, i);
    if (!JSON_NODE_HOLDS_VALUE(item) ||
        json_node_get_value_type(item) != G_TYPE_STRING) {
      continue;
    }
    out.emplace_back(json_node_get_string(item));
  }
  return out;
}

ProfileData parse_profile(JsonObject* object) {
  ProfileData profile;
  profile.id = json_text(object, "id");
  profile.name = json_text(object, "name");
  profile.avatar = json_text(object, "avatar");
  profile.status = json_text(object, "status");
  profile.summary = json_text(object, "summary");
  profile.url = json_text(object, "url");
  return profile;
}

GameData parse_game(JsonObject* object) {
  GameData game;
  game.appid = json_number(object, "appid", 0);
  game.on_steam = json_flag(object, "steam", true);
  game.name = json_text(object, "name", "Steam game");
  game.unlocked = json_number(object, "achUnlocked", -1);
  game.total = json_number(object, "achTotal", 0);
  game.next = json_number(object, "next", -1);
  for (JsonObject* item : json_objects(object, "achievements")) {
    AchievementData achievement;
    achievement.title = json_text(item, "title", "Achievement");
    achievement.description = json_text(item, "description");
    achievement.icon = json_text(item, "icon");
    achievement.unlocked = json_flag(item, "unlocked");
    achievement.unlocked_at = json_number(item, "unlockedAt", 0);
    achievement.progress = json_number(item, "progress", 0);
    achievement.goal = json_number(item, "goal", 0);
    achievement.rate = json_number(item, "rate", -1);
    game.achievements.push_back(achievement);
  }
  if (game.next >= static_cast<int>(game.achievements.size())) game.next = -1;
  return game;
}

// What Tintcade made itself stays when Steam's screenshots are read again, and
// the other way round.
void sort_screenshots(OverlayUi* ui) {
  std::stable_sort(ui->screenshots.begin(), ui->screenshots.end(),
                   [](const Screenshot& a, const Screenshot& b) {
                     return a.created > b.created;
                   });
}

std::string thumbnail_for(const std::string& path) {
  gchar* name = g_compute_checksum_for_string(G_CHECKSUM_MD5, path.c_str(), -1);
  const std::string out = std::string(g_get_user_cache_dir()) +
                          "/tintcade/overlay-thumbnails/" + name + ".jpg";
  g_free(name);
  return out;
}

void read_own_files(OverlayUi* ui) {
  auto& shots = ui->screenshots;
  shots.erase(std::remove_if(shots.begin(), shots.end(),
                             [](const Screenshot& shot) { return shot.own; }),
              shots.end());
  for (const bool clips : {false, true}) {
    const std::string folder = clips ? ui_clips_folder(ui) : ui_pictures_folder(ui);
    GDir* dir = g_dir_open(folder.c_str(), 0, nullptr);
    if (dir == nullptr) continue;
    while (const gchar* name = g_dir_read_name(dir)) {
      if (clips ? !g_str_has_suffix(name, ".mp4")
                : !g_str_has_suffix(name, ".jpg") && !g_str_has_suffix(name, ".png")) {
        continue;
      }
      Screenshot shot;
      shot.path = folder + "/" + name;
      shot.clip = clips;
      shot.own = true;
      if (!clips) {
        shot.thumbnail = thumbnail_for(shot.path);
        if (g_access(shot.thumbnail.c_str(), R_OK) != 0) shot.thumbnail = shot.path;
      }
      GStatBuf info;
      if (g_stat(shot.path.c_str(), &info) == 0) shot.created = info.st_mtime;
      shots.push_back(shot);
    }
    g_dir_close(dir);
  }
  sort_screenshots(ui);
}

// A screenshot being written in another thread.
struct SavedShot {
  cairo_surface_t* surface;
  std::string path;  // Without its ending until it is saved.
};

void write_shot(GTask* task, gpointer, gpointer data, GCancellable*) {
  auto* shot = static_cast<SavedShot*>(data);
  const int width = cairo_image_surface_get_width(shot->surface);
  const int height = cairo_image_surface_get_height(shot->surface);
  GdkPixbuf* pixbuf =
      gdk_pixbuf_get_from_surface(shot->surface, 0, 0, width, height);
  const std::string base = shot->path;
  shot->path = base + ".jpg";
  bool saved = pixbuf != nullptr &&
               gdk_pixbuf_save(pixbuf, shot->path.c_str(), "jpeg", nullptr,
                               "quality", "95", nullptr);
  if (!saved) {
    g_unlink(shot->path.c_str());
    shot->path = base + ".png";
    saved = cairo_surface_write_to_png(shot->surface, shot->path.c_str()) ==
            CAIRO_STATUS_SUCCESS;
    if (!saved) g_unlink(shot->path.c_str());
  }
  if (saved && pixbuf != nullptr) {
    // The list of screenshots would take long to read all of them in full.
    const std::string path = thumbnail_for(shot->path);
    gchar* folder = g_path_get_dirname(path.c_str());
    g_mkdir_with_parents(folder, 0755);
    g_free(folder);
    const int small = std::min(width, 480);
    GdkPixbuf* thumbnail = gdk_pixbuf_scale_simple(
        pixbuf, small, std::max(1, height * small / width), GDK_INTERP_BILINEAR);
    if (thumbnail != nullptr) {
      gdk_pixbuf_save(thumbnail, path.c_str(), "jpeg", nullptr, "quality", "85",
                      nullptr);
      g_object_unref(thumbnail);
    }
  }
  if (pixbuf != nullptr) g_object_unref(pixbuf);
  g_task_return_boolean(task, saved);
}

void parse_local(OverlayUi* ui, JsonObject* object) {
  ui->played = json_text(object, "played", ui->played);
  ui->last_session = json_text(object, "lastSession", ui->last_session);
  if (json_object_has_member(object, "screenshots")) {
    auto& shots = ui->screenshots;
    shots.erase(std::remove_if(shots.begin(), shots.end(),
                               [](const Screenshot& shot) { return !shot.own; }),
                shots.end());
    for (JsonObject* item : json_objects(object, "screenshots")) {
      Screenshot shot;
      shot.path = json_text(item, "path");
      shot.thumbnail = json_text(item, "thumbnail");
      shot.created = json_number(item, "created", 0);
      if (!shot.path.empty()) shots.push_back(shot);
    }
    sort_screenshots(ui);
  }
  ui->steam_notes.clear();
  for (JsonObject* item : json_objects(object, "steamNotes")) {
    ui->steam_notes.emplace_back(json_text(item, "title"), json_text(item, "text"));
  }
}

bool is_corner(const std::string& value) {
  return value == "top-left" || value == "top-right" || value == "bottom-left" ||
         value == "bottom-right";
}

void parse_state(OverlayUi* ui, JsonObject* state) {
  for (int i = 0; i < kKeyCount; ++i) {
    set_key(ui, i, json_text(state, kKeyNames[i], kDefaultKeys[i]));
  }
  if (state == nullptr) return;
  ui->performance_detail = std::clamp<int>(
      json_number(state, "performanceDetail", kAllDetails), 0, kDetailCount - 1);
  ui->clip_seconds = std::clamp<int>(json_number(state, "clipSeconds", 30), 15, 300);
  ui->quiet = json_flag(state, "quiet");
  const std::vector<std::string> folded = json_texts(state, "folded");
  ui->folded.insert(folded.begin(), folded.end());
  ui->view = json_number(state, "view", 0) == 1 ? 1 : 0;
  ui->opacity = std::clamp(json_number(state, "opacity", 0.8), 0.3, 1.0);
  const std::string notices = json_text(state, "notifications");
  if (is_corner(notices)) ui->notice_corner = notices;
  const std::string performance = json_text(state, "performance");
  ui->performance_corner = is_corner(performance) ? performance : "";
  ui->shortcut_accelerator = json_text(state, "shortcut");
  ui->browser_guides = json_flag(state, "guides");
  JsonObject* panels = json_child(state, "panels");
  for (int i = 0; i < kPanelCount; ++i) {
    JsonObject* item = json_child(panels, kPanels[i].id);
    if (item == nullptr) continue;
    Panel& panel = ui->panels[i];
    panel.open = json_flag(item, "open", true);
    panel.pinned = json_flag(item, "pinned");
    panel.moved_x = std::min(json_number(item, "x", -1), 1.0);
    panel.moved_y = std::min(json_number(item, "y", -1), 1.0);
    panel.sized_w = std::min(json_number(item, "width", -1), 1.0);
    panel.sized_h = std::min(json_number(item, "height", -1), 1.0);
    if (panel.sized_h <= 0) panel.sized_w = -1;
    update_pin(ui, i);
  }
}

void parse_snapshot(OverlayUi* ui, JsonObject* snapshot) {
  ui->game = parse_game(json_child(snapshot, "game"));
  ui->user = parse_profile(json_child(snapshot, "user"));
  ui->friends.clear();
  for (JsonObject* item : json_objects(snapshot, "friends")) {
    FriendData person;
    person.id = json_text(item, "id");
    if (person.id.empty()) continue;
    person.name = json_text(item, "name", person.id);
    person.avatar = json_text(item, "avatar");
    person.group = json_flag(item, "group");
    ui->friends.push_back(person);
  }
  ui->shortcut = json_text(snapshot, "shortcut", "Shift + Tab");
  ui->chat = json_flag(snapshot, "chat");
  ui->note_list.clear();
  for (JsonObject* item : json_objects(snapshot, "notes")) {
    ui->note_list.push_back({json_text(item, "id"), json_text(item, "text")});
  }
  if (ui->note_list.empty()) ui->note_list.push_back({"", json_text(snapshot, "note")});
  ui->note_id = ui->note_list[0].id;
  ui->note = ui->note_list[0].text;
  parse_state(ui, json_child(snapshot, "state"));
  parse_local(ui, snapshot);
  read_own_files(ui);
}

void receive_article(OverlayUi* ui, JsonObject* message, Article* article,
                     PanelId id) {
  if (article->url.empty() || json_text(message, "arg") != article->url) return;
  article->loading = false;
  article->error = json_text(message, "error");
  JsonObject* page = json_child(message, "page");
  if (page != nullptr) {
    article->title = json_text(page, "title");
    article->author = json_text(page, "author");
    article->image = json_text(page, "image");
    article->blocks.clear();
    for (JsonObject* block : json_objects(page, "blocks")) {
      article->blocks.push_back({json_text(block, "type"), json_text(block, "text")});
    }
  }
  ui_refresh(ui, id);
}

void receive_list(JsonObject* message, WebList* list, const char* number,
                  const char* flag) {
  // An answer to an older search is of no use any more.
  if (json_text(message, "arg") != list->argument) return;
  list->loading = false;
  list->error = json_text(message, "error");
  if (!list->error.empty()) {
    list->asked = false;
    return;
  }
  list->items.clear();
  for (JsonObject* item : json_objects(message, "items")) {
    WebItem out;
    out.title = json_text(item, "title");
    out.author = json_text(item, "author");
    out.text = json_text(item, "text");
    out.image = json_text(item, "image");
    out.url = json_text(item, "url");
    out.number = json_number(item, number, 0);
    out.flag = json_flag(item, flag);
    list->items.push_back(out);
  }
}

// Past any conversation, so that its end is in view.
constexpr double kChatEnd = 1e9;

void receive_chat(OverlayUi* ui, JsonObject* message) {
  if (ui->chat_id.empty() || json_text(message, "arg") != ui->chat_id) return;
  ui->chat_loading = false;
  ui->chat_error = json_text(message, "error");
  const std::string unsent = json_text(message, "unsent");
  if (ui->chat_error.empty()) {
    ui->chat_stickers = json_flag(message, "stickers");
    ui->chat_lines.clear();
    for (JsonObject* item : json_objects(message, "items")) {
      ui->chat_lines.push_back({json_text(item, "text"), json_flag(item, "mine"),
                                static_cast<gint64>(json_number(item, "time", 0)),
                                json_text(item, "sticker"),
                                json_texts(item, "emoticons"),
                                json_text(item, "invite")});
    }
    ui->panels[kFriends].scroll["chat"] = kChatEnd;
  } else {
    if (!ui->chat_lines.empty() && ui->chat_lines.back().time == 0) {
      ui->chat_lines.pop_back();
    }
    if (ui->chat_draft.empty()) ui->chat_draft = unsent;
  }
  // Nothing on screen changed.
  if (ui->stickers_shown) return;
  ui_refresh(ui, kFriends);
  auto* field = static_cast<GtkWidget*>(
      g_object_get_data(G_OBJECT(ui->panels[kFriends].body), "field"));
  if (!unsent.empty() && field != nullptr) {
    gtk_editable_set_position(GTK_EDITABLE(field), -1);
  }
}

void receive_stickers(OverlayUi* ui, JsonObject* message) {
  ui->stickers_loading = false;
  ui->stickers_error = json_text(message, "error");
  ui->stickers = json_texts(message, "stickers");
  ui->emoticons = json_texts(message, "emoticons");
  if (ui->stickers_shown) ui_refresh(ui, kFriends);
}

// A message arrived that nobody has seen yet.
void add_unread(OverlayUi* ui, JsonObject* message) {
  std::string id = json_text(message, "id");
  if (id.empty()) {
    const std::string name = json_text(message, "title");
    int matches = 0;
    for (const FriendData& person : ui->friends) {
      if (person.group || person.name != name) continue;
      id = person.id;
      ++matches;
    }
    if (matches != 1) return;
  }
  ++ui->unread[id];
  auto& recent = ui->recent_chats;
  recent.erase(std::remove(recent.begin(), recent.end(), id), recent.end());
  recent.insert(recent.begin(), id);
  if (ui->chat_id.empty()) ui_refresh(ui, kFriends);
  gtk_widget_queue_draw(ui->dock);
}

void receive_friends(OverlayUi* ui, JsonObject* message) {
  // Only the running Steam knows of requests, and then the list is complete.
  const bool complete = json_object_has_member(message, "requests");
  std::map<std::string, std::string> avatars;
  for (const auto* list : {&ui->friends, &ui->requests, &ui->recent}) {
    for (const FriendData& person : *list) avatars[person.id] = person.avatar;
  }
  const auto read = [&avatars](JsonObject* item, FriendData* person) {
    person->id = json_text(item, "id");
    person->name = json_text(item, "nickname");
    if (person->name.empty()) person->name = json_text(item, "name", person->id);
    person->avatar = json_text(item, "avatar", avatars[person->id]);
    person->state = json_text(item, "state");
    person->game = json_text(item, "game");
    person->status = json_text(item, "status");
    person->level = static_cast<int>(json_number(item, "level", 0));
    person->can_join = json_flag(item, "join");
  };
  if (!complete) {
    for (JsonObject* item : json_objects(message, "items")) {
      const std::string id = json_text(item, "id");
      for (FriendData& person : ui->friends) {
        if (person.id != id) continue;
        person.state = json_text(item, "state");
        person.game = json_text(item, "game");
      }
    }
    return;
  }
  std::vector<FriendData> friends;
  for (JsonObject* item : json_objects(message, "items")) {
    friends.emplace_back();
    read(item, &friends.back());
  }
  for (const FriendData& group : ui->friends) {
    if (group.group) friends.push_back(group);
  }
  ui->friends = std::move(friends);
  const auto fill = [&](const char* key, std::vector<FriendData>* list) {
    list->clear();
    for (JsonObject* item : json_objects(message, key)) {
      list->emplace_back();
      read(item, &list->back());
    }
  };
  fill("requests", &ui->requests);
  for (FriendData& person : ui->requests) person.status = "Wants to be your friend";
  fill("recent", &ui->recent);
  ui->requests_sent = static_cast<int>(json_number(message, "sent", 0));
}

void receive_data(OverlayUi* ui, JsonObject* message) {
  const std::string what = json_text(message, "what");
  if (what == "local") {
    parse_local(ui, message);
    ui_refresh(ui, kOverview);
    ui_refresh(ui, kScreenshots);
    ui_refresh(ui, kNotes);
  } else if (what == "achievements" || what == "rates") {
    if (what == "rates") {
      ui->rates.loading = false;
      // Without them the list is as good as before.
      ui->rates.error = json_text(message, "error");
      if (json_child(message, "game") == nullptr) return;
    }
    ui->game = parse_game(json_child(message, "game"));
    ui_refresh(ui, kOverview);
    ui_refresh(ui, kAchievements);
  } else if (what == "page") {
    receive_article(ui, message, &ui->page, kBrowser);
    receive_article(ui, message, &ui->topic, kDiscussions);
  } else if (what == "news") {
    receive_list(message, &ui->news, "date", "");
    ui_refresh(ui, kOverview);
    ui_refresh(ui, kBrowser);
  } else if (what == "guides") {
    receive_list(message, &ui->guides, "", "");
    ui_refresh(ui, kBrowser);
  } else if (what == "topics") {
    receive_list(message, &ui->topics, "replies", "pinned");
    ui_refresh(ui, kDiscussions);
  } else if (what == "workshop") {
    receive_list(message, &ui->workshop, "", "subscribed");
    ui_refresh(ui, kWorkshop);
  } else if (what == "invites") {
    ui->can_invite = true;
    if (!ui->profile_id.empty()) ui_refresh(ui, kFriends);
  } else if (what == "chat") {
    receive_chat(ui, message);
  } else if (what == "stickers") {
    receive_stickers(ui, message);
  } else if (what == "friends") {
    ui->presence.loading = false;
    ui->presence.error = json_text(message, "error");
    receive_friends(ui, message);
    // A conversation shows none of this.
    if (ui->chat_id.empty()) ui_refresh(ui, kFriends);
    ui_refresh(ui, kOverview);
  }
}

}  // namespace

// ---------------------------------------------------------------------------
// Shared with the panels.

void ui_send(OverlayUi* ui, const char* action, Fields fields) {
  JsonObject* object = json_object_new();
  json_object_set_string_member(object, "type", "action");
  json_object_set_string_member(object, "action", action);
  for (const auto& field : fields) {
    json_object_set_string_member(object, field.first, field.second.c_str());
  }
  JsonNode* node = json_node_init_object(json_node_alloc(), object);
  json_object_unref(object);
  gchar* line = json_to_string(node, FALSE);
  send_line(ui, line);
  g_free(line);
  json_node_unref(node);
}

bool ui_close_menu(OverlayUi* ui) {
  if (ui->menu == nullptr) return false;
  gtk_widget_destroy(ui->menu);
  ui->menu = nullptr;
  return true;
}

void ui_show_menu(OverlayUi* ui, int x, int y, const std::vector<MenuItem>& items) {
  ui_close_menu(ui);
  if (items.empty() || !ui->is_open) return;
  // Covers everything, so a click anywhere else closes the menu.
  ui->menu = gtk_event_box_new();
  g_signal_connect(ui->menu, "button-press-event",
                   G_CALLBACK(+[](GtkWidget*, GdkEventButton*, gpointer data) {
                     ui_close_menu(static_cast<OverlayUi*>(data));
                     return TRUE;
                   }),
                   ui);
  GtkWidget* place = gtk_fixed_new();
  gtk_container_add(GTK_CONTAINER(ui->menu), place);
  GtkWidget* box = box_new(true, 0);
  add_class(box, "popup-menu");
  for (const MenuItem& item : items) {
    GtkWidget* line = box_new(false, ui->px(12));
    append(line, icon_new(item.icon, ui->px(20), tint::kMuted));
    append(line, label_new(item.text, "row-title"), true);
    const auto clicked = item.clicked;
    append(box, button_new("menu-item", line, [ui, clicked] {
             ui_close_menu(ui);
             clicked();
           }));
  }
  gtk_widget_set_size_request(box, ui->px(220), -1);
  gtk_fixed_put(GTK_FIXED(place), box, 0, 0);
  gtk_overlay_add_overlay(GTK_OVERLAY(ui->root), ui->menu);
  gtk_widget_show_all(ui->menu);
  GtkRequisition size;
  gtk_widget_get_preferred_size(box, nullptr, &size);
  const int edge = ui->px(8);
  // Above the pointer where there is no room below it.
  if (y + size.height + edge > ui->height) y -= size.height;
  gtk_fixed_move(GTK_FIXED(place), box,
                 std::max(edge, std::min(x, ui->width - size.width - edge)),
                 std::max(edge, y));
  Motion motion;
  motion.y = ui->px(-6);
  motion.duration = 160;
  animate_in(box, motion);
  gtk_widget_child_focus(box, GTK_DIR_TAB_FORWARD);
}

void ui_open_url(OverlayUi* ui, const std::string& raw) {
  const std::string url = safe_https_url(raw);
  if (url.empty()) {
    ui_notice(ui, "There is no valid link to open.", "");
    return;
  }
  ui_send(ui, "open_url", {{"url", url}});
}

// Several can be there at once. The newest is the one closest to the corner.
void ui_notice(OverlayUi* ui, const std::string& title, const std::string& text,
               const std::string& image, const char* icon) {
  constexpr guint kMost = 3;
  static constexpr char kText[] = "notice-text", kTimer[] = "notice-timer";
  GtkWidget* stack = gtk_bin_get_child(GTK_BIN(ui->notice));
  const bool left = ui->notice_corner.find("left") != std::string::npos;
  const bool top = ui->notice_corner.find("top") != std::string::npos;
  const GtkAlign x = left ? GTK_ALIGN_START : GTK_ALIGN_END;
  const GtkAlign y = top ? GTK_ALIGN_START : GTK_ALIGN_END;
  if (gtk_widget_get_halign(ui->notice) != x || gtk_widget_get_valign(ui->notice) != y) {
    clear_container(stack);
  }
  const std::string key = title + "\n" + text;
  GList* shown = gtk_container_get_children(GTK_CONTAINER(stack));
  for (GList* item = shown; item != nullptr; item = item->next) {
    const auto* other = static_cast<const char*>(
        g_object_get_data(G_OBJECT(item->data), kText));
    if (key == other) gtk_widget_destroy(GTK_WIDGET(item->data));
  }
  g_list_free(shown);
  shown = gtk_container_get_children(GTK_CONTAINER(stack));
  if (g_list_length(shown) >= kMost) {
    gtk_widget_destroy(
        GTK_WIDGET((top ? g_list_last(shown) : g_list_first(shown))->data));
  }
  g_list_free(shown);

  GtkWidget* row = box_new(false, ui->px(12));
  add_class(row, "notice");
  if (!image.empty() || icon != nullptr) {
    PictureOptions options;
    options.source = image;
    options.width = options.height = ui->px(40);
    options.radius = ui->px(10);
    options.icon = icon != nullptr ? icon : "trophy";
    options.icon_size = ui->px(24);
    append(row, picture_new(&ui->images, options));
  }
  GtkWidget* copy = box_new(true, ui->px(2));
  gtk_widget_set_valign(copy, GTK_ALIGN_CENTER);
  for (const auto& line : {std::make_pair(title, "row-title"),
                           std::make_pair(text, "row-sub")}) {
    if (line.first.empty()) continue;
    GtkWidget* label = label_new(line.first, line.second);
    gtk_label_set_max_width_chars(GTK_LABEL(label), 48);
    append(copy, label);
  }
  append(row, copy);
  gtk_widget_set_halign(row, x);
  gtk_box_set_spacing(GTK_BOX(stack), ui->px(10));
  append(stack, row);
  if (top) gtk_box_reorder_child(GTK_BOX(stack), row, 0);
  gtk_widget_set_halign(ui->notice, x);
  gtk_widget_set_valign(ui->notice, y);
  gtk_container_set_border_width(GTK_CONTAINER(ui->notice), ui->px(24));
  gtk_widget_show_all(stack);
  gtk_widget_show(ui->notice);
  Motion motion;
  motion.x = ui->px(left ? -72 : 72);
  motion.duration = 520;
  motion.ease = ease_out_back;
  animate_in(row, motion);
  g_object_set_data_full(G_OBJECT(row), kText, g_strdup(key.c_str()), g_free);
  g_object_set_data(G_OBJECT(row), "overlay", ui);
  const guint timer = g_timeout_add(
      4500,
      [](gpointer data) -> gboolean {
        auto* ui = static_cast<OverlayUi*>(
            g_object_get_data(G_OBJECT(data), "overlay"));
        g_object_steal_data(G_OBJECT(data), kTimer);
        GtkWidget* stack = gtk_widget_get_parent(GTK_WIDGET(data));
        gtk_widget_destroy(GTK_WIDGET(data));
        GList* left = gtk_container_get_children(GTK_CONTAINER(stack));
        if (left == nullptr) gtk_widget_hide(ui->notice);
        g_list_free(left);
        if (ui->callbacks.pinned_changed != nullptr) {
          ui->callbacks.pinned_changed(ui->user_data);
        }
        return G_SOURCE_REMOVE;
      },
      row);
  g_object_set_data_full(G_OBJECT(row), kTimer, GUINT_TO_POINTER(timer),
                         [](gpointer data) {
                           g_source_remove(GPOINTER_TO_UINT(data));
                         });
  if (ui->callbacks.pinned_changed != nullptr) {
    ui->callbacks.pinned_changed(ui->user_data);
  }
}

void ui_save_state(OverlayUi* ui) {
  if (!ui->ready) return;
  if (ui->state_timer != 0) g_source_remove(ui->state_timer);
  ui->state_timer = g_timeout_add(
      600,
      [](gpointer data) -> gboolean {
        auto* ui = static_cast<OverlayUi*>(data);
        ui->state_timer = 0;
        send_line(ui, json_state(ui));
        return G_SOURCE_REMOVE;
      },
      ui);
}

void ui_save_note(OverlayUi* ui) {
  if (ui->note_timer == 0) return;
  g_source_remove(ui->note_timer);
  ui->note_timer = 0;
  ui->note = ui->notes->markdown();
  for (NoteData& note : ui->note_list) {
    if (note.id == ui->note_id) note.text = ui->note;
  }
  ui_send(ui, "save_note", {{"id", ui->note_id}, {"text", ui->note}});
}

void ui_open_note(OverlayUi* ui, const std::string& id) {
  ui_save_note(ui);
  const auto note = std::find_if(ui->note_list.begin(), ui->note_list.end(),
                                 [&](const NoteData& note) { return note.id == id; });
  const bool found = note != ui->note_list.end();
  ui->note = found ? note->text : "";
  ui->note_id = id;
  if (!found) ui->note_list.insert(ui->note_list.begin(), {id, ""});
  ui->notes_listed = false;
  ui->panels[kNotes].scroll.clear();
  ui_refresh(ui, kNotes);
}

void ui_delete_note(OverlayUi* ui, const std::string& id) {
  ui_save_note(ui);
  auto& list = ui->note_list;
  list.erase(std::remove_if(list.begin(), list.end(),
                            [&](const NoteData& note) { return note.id == id; }),
             list.end());
  ui_send(ui, "save_note", {{"id", id}, {"text", ""}});
  if (list.empty()) list.push_back({"", ""});
  if (ui->note_id == id) {
    ui->note_id = list[0].id;
    ui->note = list[0].text;
  }
  ui_refresh(ui, kNotes);
}

void ui_refresh(OverlayUi* ui, PanelId id) {
  Panel& panel = ui->panels[id];
  panel.dirty = true;
  if (!ui->ready || !panel.shown) return;
  panel.dirty = false;
  panel_build(ui, id);
}

void ui_reveal(OverlayUi* ui, PanelId id) {
  reveal(ui, id);
  if (!ui->is_open && ui->callbacks.open != nullptr) {
    ui->callbacks.open(ui->user_data);
  }
}

void ui_update_dock(OverlayUi* ui) {
  GList* buttons = gtk_container_get_children(GTK_CONTAINER(ui->dock));
  for (GList* item = buttons; item != nullptr; item = item->next) {
    auto* state = static_cast<DockButton*>(
        g_object_get_data(G_OBJECT(item->data), "dock-button"));
    GtkWidget* button = GTK_WIDGET(item->data);
    const double target = dock_lit(ui, state->index) ? 1 : 0;
    if (state->lit == target ||
        g_object_get_data(G_OBJECT(button), "animating") != nullptr) {
      continue;
    }
    if (!gtk_widget_get_mapped(button)) {
      state->lit = target;
      continue;
    }
    g_object_set_data(G_OBJECT(button), "animating", ui);
    gtk_widget_add_tick_callback(button, on_dock_frame, state, nullptr);
  }
  g_list_free(buttons);
}

void ui_layout(OverlayUi* ui) {
  if (ui->width <= 1 || ui->height <= 1) return;
  std::vector<GdkRectangle> taken;
  // The strip has a fixed corner, so the others make way for it.
  std::vector<int> order = {kPerformance};
  for (int i = 0; i < kPanelCount; ++i) {
    if (i != kPerformance) order.push_back(i);
  }
  const auto is_shown = [ui](int id) {
    const Panel& panel = ui->panels[id];
    return ui->ready && (ui->is_open ? panel.open && kPanels[id].view == ui->view &&
                                        has_panel(ui, id)
                                  : shown_when_closed(ui, id));
  };
  int appearing = 0;
  for (const int id : order) {
    if (is_shown(id) && !ui->panels[id].shown) ++appearing;
  }
  for (const int id : order) {
    Panel& panel = ui->panels[id];
    const bool shown = is_shown(id);
    if (shown) {
      const Rect rect = design_rect(ui, static_cast<PanelId>(id));
      int width = 0, height = 0;
      panel_size(ui, id, &width, &height);
      if (width != panel.rect.width || height != panel.rect.height) {
        panel.rect.width = width;
        panel.rect.height = height;
        panel.dirty = true;
        gtk_widget_set_size_request(panel.frame, width, height);
      }
      if (!ui->is_open && id == kPerformance) {
        place_in_corner(ui, id, ui->performance_corner);
      } else if (panel.moved_x >= 0) {
        place(ui, id, std::lround(panel.moved_x * ui->width),
              std::lround(panel.moved_y * ui->height));
      } else {
        place(ui, id, ui->px(rect.x), ui->px(rect.y));
      }
      if (!ui->is_open) {
        avoid(ui, id, taken);
        taken.push_back(panel.rect);
      }
    }
    const bool appeared = shown && !panel.shown;
    // Loads are measured between two readings, so the first one is due now.
    if (appeared && id == kPerformance) ui->system.update();
    panel.shown = shown;
    set_opacity(panel.frame, ui->is_open ? 1.0 : ui->opacity);
    if (shown && panel.dirty) {
      panel.dirty = false;
      panel_build(ui, static_cast<PanelId>(id));
    }
    gtk_widget_set_visible(panel.frame, shown);
    if (appeared && ui->is_open && !ui->still) {
      Motion motion;
      motion.y = ui->px(28);
      // One column after the other.
      if (appearing > 1) motion.delay = kPanels[id].column * 40;
      animate_in(panel.frame, motion);
    }
    if (appeared) panel_tick(ui, static_cast<PanelId>(id));
  }
  if (!ui->panels[kController].shown) ui->controller.stop();

  for (GtkWidget* part : {ui->header, ui->pill, ui->dock}) {
    gtk_widget_set_visible(part, ui->is_open);
  }
  set_class(ui->scrim, "scrim", ui->is_open);
  gtk_label_set_text(GTK_LABEL(ui->view_label), ui->view == 0 ? "View 1" : "View 2");
  gtk_fixed_move(GTK_FIXED(ui->stage), ui->header, ui->px(kMargin), ui->px(35));
  gtk_widget_set_size_request(ui->header, ui->width * 6 / 10, -1);
  int dock_width = -ui->px(kDockGap);
  for (const DockSpec& spec : kDock) {
    if (!has_panel(ui, spec.panel)) continue;
    dock_width += ui->px(kDockButton) + ui->px(kDockGap);
  }
  gtk_fixed_move(GTK_FIXED(ui->stage), ui->dock, (ui->width - dock_width) / 2,
                 ui->height - ui->px(kDockBottom + kDockHeight));
  ui_update_dock(ui);
  update_ticking(ui);
  if (!ui->is_open && ui->callbacks.pinned_changed != nullptr) {
    ui->callbacks.pinned_changed(ui->user_data);
  }
}

void ui_open_article(OverlayUi* ui, Article* article, const std::string& url,
                     const std::string& kind) {
  *article = Article();
  article->url = url;
  article->kind = kind;
  article->loading = true;
  ui_send(ui, "load", {{"what", "page"}, {"arg", url}});
  ui_refresh(ui, article == &ui->topic ? kDiscussions : kBrowser);
}

void ui_load(OverlayUi* ui, WebList* list, const char* what,
             const std::string& argument) {
  if (list->asked && list->argument == argument) return;
  if (list->argument != argument) list->items.clear();
  list->asked = true;
  list->loading = true;
  list->error.clear();
  list->argument = argument;
  ui_send(ui, "load", {{"what", what}, {"arg", argument}});
}

const FriendData* ui_find_friend(const OverlayUi* ui, const std::string& id) {
  for (const FriendData& person : ui->friends) {
    if (person.id == id) return &person;
  }
  return nullptr;
}

void ui_show_chat(OverlayUi* ui, const std::string& id) {
  if (ui->chat_id == id) return;
  if (!ui->chat_id.empty()) ui->chat_drafts[ui->chat_id] = ui->chat_draft;
  ui->chat_id = id;
  ui->chat_error.clear();
  ui->chat_draft = id.empty() ? "" : ui->chat_drafts[id];
  if (!id.empty()) {
    auto& recent = ui->recent_chats;
    recent.erase(std::remove(recent.begin(), recent.end(), id), recent.end());
    recent.insert(recent.begin(), id);
    ui->unread.erase(id);
    gtk_widget_queue_draw(ui->dock);
  }
  ui->chat_lines.clear();
  ui->chat_drawn = 0;
  ui->chat_loading = !id.empty();
  ui->stickers_shown = false;
  ui->panels[kFriends].scroll["chat"] = kChatEnd;
  ui_send(ui, "chat", {{"id", id}});
  ui_refresh(ui, kFriends);
  auto* field = static_cast<GtkWidget*>(
      g_object_get_data(G_OBJECT(ui->panels[kFriends].body), "field"));
  if (!id.empty() && field != nullptr) {
    gtk_entry_grab_focus_without_selecting(GTK_ENTRY(field));
    gtk_editable_set_position(GTK_EDITABLE(field), -1);
  }
}

void ui_show_profile(OverlayUi* ui, const std::string& id) {
  if (id != ui->chat_id) ui_show_chat(ui, "");
  ui->profile_id = id;
  if (!id.empty()) {
    ui->profile_loading = true;
    ui->profile_failed = false;
    ui_send(ui, "request_profile", {{"id", id}});
  }
  ui_refresh(ui, kFriends);
}

static std::string game_folder(const OverlayUi* ui, GUserDirectory kind) {
  const gchar* base = g_get_user_special_dir(kind);
  std::string name = trim_copy(ui->game.name);
  for (char& c : name) {
    if (c == '/' || static_cast<unsigned char>(c) < 0x20) c = ' ';
  }
  if (name.empty() || name[0] == '.') name = "Game";
  return std::string(base != nullptr ? base : g_get_home_dir()) + "/Tintcade/" + name;
}

std::string ui_clips_folder(const OverlayUi* ui) {
  return game_folder(ui, G_USER_DIRECTORY_VIDEOS);
}

std::string ui_pictures_folder(const OverlayUi* ui) {
  return game_folder(ui, G_USER_DIRECTORY_PICTURES);
}

void ui_screenshot(OverlayUi* ui) {
  // Holding many of them at once would take a lot of memory.
  if (ui->saving >= 2) return;
  const std::string folder = ui_pictures_folder(ui);
  cairo_surface_t* surface =
      ui->callbacks.picture != nullptr ? ui->callbacks.picture(ui->user_data) : nullptr;
  if (surface == nullptr || g_mkdir_with_parents(folder.c_str(), 0755) != 0) {
    if (surface != nullptr) cairo_surface_destroy(surface);
    ui_notice(ui, "Could not take a screenshot", "", "", "camera");
    return;
  }
  GDateTime* now = g_date_time_new_now_local();
  gchar* name = g_date_time_format(now, "%Y-%m-%d %H-%M-%S");
  const std::string base = folder + "/" + name;
  g_free(name);
  g_date_time_unref(now);
  std::string path = base;
  for (int i = 2; g_access((path + ".jpg").c_str(), F_OK) == 0 ||
                  g_access((path + ".png").c_str(), F_OK) == 0;
       ++i) {
    path = base + " " + std::to_string(i);
  }
  ++ui->saving;
  GTask* task = g_task_new(
      nullptr, nullptr,
      [](GObject*, GAsyncResult* result, gpointer data) {
        auto* ui = static_cast<OverlayUi*>(data);
        const auto* shot =
            static_cast<SavedShot*>(g_task_get_task_data(G_TASK(result)));
        --ui->saving;
        const bool saved = g_task_propagate_boolean(G_TASK(result), nullptr);
        if (saved) read_own_files(ui);
        gchar* name = g_path_get_basename(shot->path.c_str());
        ui_notice(ui, saved ? "Screenshot saved" : "Could not save the screenshot",
                  saved ? name : "", saved ? thumbnail_for(shot->path) : "", "camera");
        g_free(name);
        ui_refresh(ui, kScreenshots);
      },
      ui);
  g_task_set_task_data(task, new SavedShot{surface, path}, [](gpointer data) {
    auto* shot = static_cast<SavedShot*>(data);
    cairo_surface_destroy(shot->surface);
    delete shot;
  });
  g_task_run_in_thread(task, write_shot);
  g_object_unref(task);
}

// Starts keeping the last seconds, or saves them once it does.
void ui_record(OverlayUi* ui) {
  if (ui->recorder->active()) {
    ui->recorder->save();
    return;
  }
  std::string monitor;
  GdkWindow* window = gtk_widget_get_window(ui->root);
  if (window != nullptr) {
    const char* model = gdk_monitor_get_model(gdk_display_get_monitor_at_window(
        gdk_window_get_display(window), window));
    if (model != nullptr) monitor = model;
  }
  ui->recorder->seconds = ui->clip_seconds;
  ui->recorder->start(ui_clips_folder(ui), monitor);
  if (!ui->is_open && ui->recorder->active()) {
    ui_notice(ui, "Recording",
              "Keeps the last " + std::to_string(ui->clip_seconds) +
                  " seconds. Press " + ui->keys[kClipKey].label + " to save them.",
              "", "video");
  }
  ui_refresh(ui, kOverview);
  ui_refresh(ui, kScreenshots);
}

// ---------------------------------------------------------------------------
// Public API.

// The font the rest of Tintcade uses ships with the app.
static void add_app_font() {
  gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) return;
  gchar* folder = g_path_get_dirname(executable);
  gchar* font = g_build_filename(folder, "..", "data", "flutter_assets", "assets",
                                 "fonts", "GoogleSans.ttf", nullptr);
  if (g_file_test(font, G_FILE_TEST_IS_REGULAR)) {
    FcConfigAppFontAddFile(nullptr, reinterpret_cast<const FcChar8*>(font));
  }
  g_free(font);
  g_free(folder);
  g_free(executable);
}

OverlayUi* overlay_ui_new(const OverlayUiCallbacks* callbacks,
                          gpointer user_data) {
  add_app_font();
  auto* ui = new OverlayUi();
  if (callbacks != nullptr) ui->callbacks = *callbacks;
  ui->user_data = user_data;
  ui->player = std::make_unique<MediaPlayer>(
      [ui] { panel_player_changed(ui); });
  ui->recorder = std::make_unique<Recorder>(
      [ui](bool saved, const std::string& text) {
        if (saved) read_own_files(ui);
        gchar* name = saved ? g_path_get_basename(text.c_str()) : nullptr;
        ui_notice(ui, saved ? "Clip saved" : text, saved ? name : "", "",
                  saved ? "video" : nullptr);
        g_free(name);
        ui_refresh(ui, kOverview);
        ui_refresh(ui, kScreenshots);
      });
  ui->css = gtk_css_provider_new();
  gtk_style_context_add_provider_for_screen(
      gdk_screen_get_default(), GTK_STYLE_PROVIDER(ui->css),
      GTK_STYLE_PROVIDER_PRIORITY_USER);

  ui->root = gtk_overlay_new();
  ui->scrim = box_new(true, 0);
  ui->stage = gtk_fixed_new();
  append(ui->scrim, ui->stage, true);
  gtk_container_add(GTK_CONTAINER(ui->root), ui->scrim);

  ui->header = box_new(true, 0);
  ui->game_title = label_new("", "game-title");
  append(ui->header, ui->game_title);
  GtkWidget* line = box_new(false, 0);
  ui->session_label = label_new("", "session");
  append(line, ui->session_label);
  ui->view_label = label_new("View 1", "session");
  GtkWidget* view = button_new("view-button", ui->view_label, [ui] {
    ui->view = 1 - ui->view;
    ui_layout(ui);
    ui_save_state(ui);
  });
  gtk_widget_set_tooltip_text(view, "Switch between the two views");
  append(line, view);
  append(ui->header, line);
  gtk_fixed_put(GTK_FIXED(ui->stage), ui->header, 0, 0);

  GtkWidget* times = box_new(false, 0);
  ui->clock = label_new("", "clock");
  gtk_label_set_ellipsize(GTK_LABEL(ui->clock), PANGO_ELLIPSIZE_NONE);
  append(times, ui->clock);
  ui->shortcut_label = label_new("", "shortcut");
  gtk_label_set_ellipsize(GTK_LABEL(ui->shortcut_label), PANGO_ELLIPSIZE_NONE);
  append(times, ui->shortcut_label);
  ui->pill = button_new("pill", times, [ui] {
    if (ui->callbacks.close != nullptr) ui->callbacks.close(true, ui->user_data);
  });
  gtk_widget_set_tooltip_text(ui->pill, "Back to the game");
  gtk_widget_set_halign(ui->pill, GTK_ALIGN_END);
  gtk_widget_set_valign(ui->pill, GTK_ALIGN_START);
  gtk_overlay_add_overlay(GTK_OVERLAY(ui->root), ui->pill);

  ui->dock = box_new(false, 0);
  gtk_fixed_put(GTK_FIXED(ui->stage), ui->dock, 0, 0);
  for (int i = 0; i < kPanelCount; ++i) {
    GtkWidget* frame = gtk_event_box_new();
    add_class(frame, i == kPerformance ? "strip" : "panel");
    gtk_widget_set_no_show_all(frame, TRUE);
    ui->panels[i].frame = frame;
    gtk_fixed_put(GTK_FIXED(ui->stage), frame, 0, 0);
    if (i == kPerformance) continue;
    gtk_widget_add_events(frame, GDK_POINTER_MOTION_MASK | GDK_BUTTON_PRESS_MASK |
                                     GDK_BUTTON_RELEASE_MASK);
    g_signal_connect_data(
        frame, "event", G_CALLBACK(on_frame_event), new Resize{ui, i},
        [](gpointer data, GClosure*) { delete static_cast<Resize*>(data); },
        static_cast<GConnectFlags>(0));
  }

  ui->notice = gtk_event_box_new();
  gtk_event_box_set_visible_window(GTK_EVENT_BOX(ui->notice), FALSE);
  gtk_container_add(GTK_CONTAINER(ui->notice), box_new(true, 0));
  gtk_widget_set_no_show_all(ui->notice, TRUE);
  gtk_overlay_add_overlay(GTK_OVERLAY(ui->root), ui->notice);
  gtk_overlay_set_overlay_pass_through(GTK_OVERLAY(ui->root), ui->notice, TRUE);
  g_signal_connect(
      ui->root, "size-allocate",
      G_CALLBACK(+[](GtkWidget*, GdkRectangle* size, gpointer data) {
        auto* ui = static_cast<OverlayUi*>(data);
        if ((size->width == ui->width && size->height == ui->height) ||
            ui->resize_idle != 0) {
          return;
        }
        // Size requests changed during an allocation are ignored by GTK.
        ui->resize_idle = g_idle_add(
            [](gpointer data) -> gboolean {
              auto* ui = static_cast<OverlayUi*>(data);
              ui->resize_idle = 0;
              overlay_ui_set_size(ui, gtk_widget_get_allocated_width(ui->root),
                                  gtk_widget_get_allocated_height(ui->root));
              return G_SOURCE_REMOVE;
            },
            ui);
      }),
      ui);
  gtk_widget_show_all(ui->root);
  return ui;
}

void overlay_ui_free(OverlayUi* ui) {
  if (ui == nullptr) return;
  flush_saves(ui);
  while (ui->saving > 0) g_main_context_iteration(nullptr, TRUE);
  for (guint* timer :
       {&ui->tick, &ui->resize_idle, &ui->release_timer}) {
    if (*timer != 0) g_source_remove(*timer);
  }
  ui->controller.stop();
  gtk_widget_destroy(ui->root);
  g_object_unref(ui->css);
  delete ui;
}

GtkWidget* overlay_ui_widget(OverlayUi* ui) {
  return ui != nullptr ? ui->root : nullptr;
}

void overlay_ui_set_size(OverlayUi* ui, int width, int height) {
  if (width == ui->width && height == ui->height) return;
  if (width <= 1 || height <= 1) return;
  ui->width = width;
  ui->height = height;
  const double scale = scale_for(width, height);
  if (std::abs(scale - ui->scale) > 0.001 || ui->panels[0].body == nullptr) {
    ui->scale = scale;
    rebuild(ui);
  }
  ui_layout(ui);
}

void overlay_ui_set_game(OverlayUi* ui, guint32 window) {
  if (window == ui->game_window) return;
  ui->game_window = window;
  ui->fps_history.clear();
  if (window != 0 && ui->session_start == 0) {
    ui->session_start = g_get_monotonic_time();
    ui->session_start_wall = g_get_real_time() / G_USEC_PER_SEC;
  }
  update_ticking(ui);
}

void overlay_ui_set_open(OverlayUi* ui, bool open, bool away) {
  if (ui->is_open == open) return;
  ui_close_menu(ui);
  ui->is_open = open;
  if (ui->release_timer != 0) {
    g_source_remove(ui->release_timer);
    ui->release_timer = 0;
  }
  if (open && !away) {
    Motion motion;
    motion.y = ui->px(-20);
    animate_in(ui->header, motion);
    animate_in(ui->pill, motion);
    motion.y = ui->px(48);
    motion.duration = 460;
    motion.ease = ease_out_back;
    animate_in(ui->dock, motion);
    update_clock(ui);
    // Friends come and go, unlike everything else that is loaded.
    ui->presence.asked = false;
    // What could not be loaded is tried again.
    const std::pair<WebList*, std::vector<PanelId>> lists[] = {
        {&ui->news, {kOverview, kBrowser}}, {&ui->guides, {kBrowser}},
        {&ui->topics, {kDiscussions}},      {&ui->workshop, {kWorkshop}},
        {&ui->presence, {kFriends, kOverview}}, {&ui->rates, {kAchievements}}};
    for (const auto& [list, panels] : lists) {
      if (list->error.empty()) continue;
      list->error.clear();
      list->asked = false;
      for (const PanelId id : panels) ui->panels[id].dirty = true;
    }
    if (ui->panels[kFriends].open && ui->view == kPanels[kFriends].view) {
      ui->unread.erase(ui->chat_id);
    }
    if (ui->panels[kFriends].open || ui->panels[kOverview].open) {
      ui->panels[kFriends].dirty = ui->panels[kOverview].dirty = true;
    }
  } else if (!open) {
    // Closed in the middle of a drag.
    while (GtkWidget* held = gtk_grab_get_current()) gtk_grab_remove(held);
    ui->capturing_shortcut = false;
    ui->capturing_key = -1;
    ui->picking_picture = false;
    ui->note_deleting.clear();
    if (!away) ui->panels[kSettings].dirty = ui->panels[kNotes].dirty = true;
    flush_saves(ui);
    // Opening it again right away stays quick, and so does coming back.
    ui->release_timer = g_timeout_add_seconds(
        away ? 120 : 15,
        [](gpointer data) -> gboolean {
          auto* ui = static_cast<OverlayUi*>(data);
          ui->release_timer = 0;
          release_memory(ui);
          return G_SOURCE_REMOVE;
        },
        ui);
  }
  ui->still = away;
  ui_layout(ui);
  ui->still = false;
}

bool overlay_ui_has_pinned(OverlayUi* ui) {
  if (!ui->ready) return false;
  if (gtk_widget_get_visible(ui->notice)) return true;
  for (int i = 0; i < kPanelCount; ++i) {
    if (shown_when_closed(ui, i)) return true;
  }
  return false;
}

cairo_region_t* overlay_ui_input_region(OverlayUi* ui) {
  cairo_region_t* region = cairo_region_create();
  for (int i = 0; i < kPanelCount; ++i) {
    // The performance strip has nothing to click.
    if (i == kPerformance || !ui->panels[i].shown) continue;
    cairo_region_union_rectangle(region, &ui->panels[i].rect);
  }
  return region;
}

bool overlay_ui_key(OverlayUi* ui, GdkEventKey* event) {
  const auto modifiers = static_cast<GdkModifierType>(
      event->state & (GDK_SHIFT_MASK | GDK_CONTROL_MASK | GDK_MOD1_MASK));
  // Shift turns Tab into another key symbol.
  const guint key = event->keyval == GDK_KEY_ISO_Left_Tab
                        ? static_cast<guint>(GDK_KEY_Tab)
                        : gdk_keyval_to_lower(event->keyval);
  const int id = ui->capturing_key;
  if (!ui->capturing_shortcut && id < 0) {
    if (key == GDK_KEY_Escape && ui_close_menu(ui)) return true;
    if (key != GDK_KEY_Tab || modifiers != GDK_CONTROL_MASK ||
        ui->shortcut_accelerator == "<Control>Tab") {
      return false;
    }
    ui->view = 1 - ui->view;
    ui_layout(ui);
    ui_save_state(ui);
    return true;
  }
  if (event->is_modifier) return true;
  ui->capturing_shortcut = false;
  ui->capturing_key = -1;
  const KeyBinding wanted = describe_key(key, modifiers);
  const bool alone = (key >= GDK_KEY_F1 && key <= GDK_KEY_F35) ||
                     key == GDK_KEY_Print || key == GDK_KEY_Pause;
  bool taken = id >= 0 && wanted.label == ui->shortcut;
  for (int i = 0; i < kKeyCount; ++i) {
    taken = taken || (i != id && ui->keys[i].accelerator == wanted.accelerator);
  }
  if (id >= 0 && key == GDK_KEY_BackSpace && modifiers == 0) {
    set_key(ui, id, "");
    ui_save_state(ui);
  } else if (key != GDK_KEY_Escape) {
    if (taken) {
      ui_notice(ui, "That shortcut is already used", "Press another one.");
    } else if (id >= 0 && (modifiers != 0 || alone)) {
      set_key(ui, id, wanted.accelerator);
      ui_save_state(ui);
      ui_refresh(ui, kScreenshots);
    } else if (id >= 0 || modifiers == 0 || ui->callbacks.set_shortcut == nullptr ||
               !ui->callbacks.set_shortcut(key, modifiers, ui->user_data)) {
      ui_notice(ui, "That shortcut cannot be used",
                "Hold Ctrl, Alt or Shift and press another key.");
    } else {
      ui->shortcut_accelerator = wanted.accelerator;
      ui->shortcut = wanted.label;
      gtk_label_set_text(GTK_LABEL(ui->shortcut_label), ui->shortcut.c_str());
      ui_save_state(ui);
      ui_layout(ui);
    }
  }
  ui_refresh(ui, kSettings);
  return true;
}

void overlay_ui_shortcut(OverlayUi* ui, int id) {
  if (!ui->ready || ui->capturing_shortcut || ui->capturing_key >= 0) return;
  if (id == kScreenshotKey) {
    ui_screenshot(ui);
  } else if (Recorder::installed()) {
    ui_record(ui);
  } else {
    ui_notice(ui, "Clips need gpu-screen-recorder", "Install it to record.", "",
              "video");
  }
}

void overlay_ui_open_profile(OverlayUi* ui, const char* id) {
  if (ui == nullptr || id == nullptr || *id == '\0') return;
  ui_show_profile(ui, id);
  reveal(ui, kFriends);
}

void overlay_ui_receive(OverlayUi* ui, JsonObject* message) {
  if (ui == nullptr || message == nullptr) return;
  const std::string type = json_text(message, "type");
  if (type == "init") {
    parse_snapshot(ui, json_child(message, "snapshot"));
    ui->ready = true;
    gtk_label_set_text(GTK_LABEL(ui->game_title), ui->game.name.c_str());
    gtk_label_set_text(GTK_LABEL(ui->shortcut_label), ui->shortcut.c_str());
    for (Panel& panel : ui->panels) panel.dirty = true;
    build_dock(ui);
    ui_layout(ui);
  } else if (type == "command") {
    const std::string target = json_text(message, "view");
    if (target == "friends" || target == "home") {
      ui_show_profile(ui, "");
      reveal(ui, target == "home" ? kOverview : kFriends);
    } else if (target == "achievements") {
      reveal(ui, kAchievements);
    } else if (target == "profile") {
      ui_show_profile(ui, ui->profile_id.empty() ? ui->user.id : ui->profile_id);
      reveal(ui, kFriends);
    }
  } else if (type == "profile") {
    const std::string id = json_text(message, "id");
    JsonObject* profile = json_child(message, "profile");
    if (id.empty()) return;
    if (profile != nullptr) ui->profiles[id] = parse_profile(profile);
    // A reply can arrive after the user has already moved on.
    if (ui->profile_id != id) return;
    ui->profile_loading = false;
    ui->profile_failed = !json_text(message, "error").empty();
    ui_refresh(ui, kFriends);
  } else if (type == "data") {
    receive_data(ui, message);
  } else if (type == "toast") {
    ui_notice(ui, json_text(message, "message"), "");
  } else if (type == "notice") {
    const std::string icon = json_text(message, "icon");
    const bool chat = icon == "chat";
    if (chat) add_unread(ui, message);
    if (ui->quiet && !ui->is_open) return;
    ui_notice(ui, json_text(message, "title"), json_text(message, "message"),
              json_text(message, "image"),
              chat ? "chat" : icon == "account" ? "account" : "trophy");
  }
}
