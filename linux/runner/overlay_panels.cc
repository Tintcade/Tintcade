#include <gio/gio.h>

#include <algorithm>
#include <array>
#include <cstdio>
#include <cstring>
#include <functional>

#include "overlay_state.h"

namespace {

constexpr guint32 kTileColors[] = {0x4F378B, 0x0F5223, 0x633B48,
                                   0x004A77, 0x5C4200, 0x4A4458};
const char* const kCorners[] = {"top-left", "top-right", "bottom-right",
                                "bottom-left"};

}  // namespace

// ---------------------------------------------------------------------------
// Building blocks.

GtkWidget* icon_button(OverlayUi* ui, const char* icon, const char* label,
                       Click clicked, guint32 rgb, int size) {
  GtkWidget* button =
      button_new("icon-button", icon_new(icon, ui->px(size * 0.625), rgb),
                 std::move(clicked));
  gtk_widget_set_size_request(button, ui->px(size), ui->px(size));
  gtk_widget_set_valign(button, GTK_ALIGN_CENTER);
  const Words name(label);
  set_tip(button, name);
  atk_object_set_name(gtk_widget_get_accessible(button), name.text.c_str());
  return button;
}

GtkWidget* row_icon(OverlayUi* ui, const char* icon) {
  return icon_new(icon, ui->px(24), tint::kPrimary);
}

GtkWidget* row_picture(OverlayUi* ui, const std::string& source, const char* icon,
                       bool circle, int size) {
  PictureOptions options;
  options.source = source;
  options.width = options.height = ui->px(size);
  options.radius = circle ? options.width / 2.0 : ui->px(8);
  options.icon = icon;
  options.icon_size = ui->px(24);
  options.background = tint::kRow;
  options.foreground = tint::kPrimary;
  return picture_new(&ui->images, options);
}

// The rounded entry every list is made of.
GtkWidget* row_new(OverlayUi* ui, GtkWidget* lead, const Words& title,
                   const Words& text, Click clicked, GtkWidget* trail,
                   int height) {
  GtkWidget* line = box_new(false, 0);
  GtkWidget* start = box_new(false, 0);
  gtk_widget_set_size_request(start, ui->px(50), -1);
  gtk_box_set_center_widget(GTK_BOX(start), lead);
  append(line, start);
  GtkWidget* copy = box_new(true, ui->px(2));
  gtk_widget_set_valign(copy, GTK_ALIGN_CENTER);
  append(copy, label_new(title, "row-title"));
  GtkWidget* sub = text.empty() ? nullptr : label_new(text, "row-sub");
  if (sub != nullptr) append(copy, sub);
  append(line, copy, true);
  if (trail != nullptr) append(line, trail);
  gtk_widget_set_margin_end(line, ui->px(12));
  GtkWidget* row = line;
  if (clicked) {
    row = button_new("row", line, std::move(clicked));
  } else {
    row = box_new(false, 0);
    add_class(row, "row");
    append(row, line, true);
  }
  gtk_widget_set_size_request(row, -1, ui->px(height));
  // For the few rows whose text changes on its own.
  g_object_set_data(G_OBJECT(row), "row-sub", sub);
  return row;
}

// Fills a panel that has nothing to list. It scrolls because wrapped text
// would otherwise claim more height than a small panel has.
GtkWidget* hint_new(OverlayUi* ui, const char* icon, const Words& text,
                    const char* action, Click clicked) {
  GtkWidget* box = box_new(true, ui->px(12));
  gtk_widget_set_valign(box, GTK_ALIGN_CENTER);
  gtk_widget_set_vexpand(box, TRUE);
  set_margin(box, ui->px(12), ui->px(8), ui->px(12), ui->px(8));
  append(box, icon_new(icon, ui->px(36), tint::kTrack));
  GtkWidget* label = paragraph_new(text, "hint");
  gtk_label_set_justify(GTK_LABEL(label), GTK_JUSTIFY_CENTER);
  gtk_label_set_xalign(GTK_LABEL(label), 0.5);
  append(box, label);
  if (action != nullptr) {
    GtkWidget* button =
        button_new("tonal", caption_new(action), std::move(clicked));
    gtk_widget_set_halign(button, GTK_ALIGN_CENTER);
    append(box, button);
  }
  GtkWidget* scroller = gtk_scrolled_window_new(nullptr, nullptr);
  gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroller), GTK_POLICY_NEVER,
                                 GTK_POLICY_AUTOMATIC);
  gtk_container_add(GTK_CONTAINER(scroller), box);
  return scroller;
}

// A list that scrolls and stays where it was when it is built again. page
// tells different contents of the same panel apart.
GtkWidget* scroller_new(OverlayUi* ui, PanelId id, const std::string& page,
                        GtkWidget* content) {
  Panel* panel = &ui->panels[id];
  GtkWidget* scroller = gtk_scrolled_window_new(nullptr, nullptr);
  gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroller), GTK_POLICY_NEVER,
                                 GTK_POLICY_AUTOMATIC);
  gtk_scrolled_window_set_min_content_height(GTK_SCROLLED_WINDOW(scroller), 1);
  gtk_container_add(GTK_CONTAINER(scroller), content);
  GtkAdjustment* adjustment =
      gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(scroller));
  const double wanted = panel->scroll[page];
  if (wanted > 0) {
    // The height is only known after the first layout.
    g_signal_connect_data(
        adjustment, "changed",
        G_CALLBACK(+[](GtkAdjustment* adjustment, gpointer data) {
          double* wanted = static_cast<double*>(data);
          if (*wanted < 0 || gtk_adjustment_get_upper(adjustment) <=
                                 gtk_adjustment_get_page_size(adjustment)) {
            return;
          }
          const double value = *wanted;
          *wanted = -1;
          gtk_adjustment_set_value(adjustment, value);
        }),
        new double(wanted),
        [](gpointer data, GClosure*) { delete static_cast<double*>(data); },
        static_cast<GConnectFlags>(0));
  }
  struct Place {
    Panel* panel;
    std::string page;
  };
  g_signal_connect_data(
      adjustment, "value-changed",
      G_CALLBACK(+[](GtkAdjustment* adjustment, gpointer data) {
        auto* place = static_cast<Place*>(data);
        place->panel->scroll[place->page] = gtk_adjustment_get_value(adjustment);
      }),
      new Place{panel, page},
      [](gpointer data, GClosure*) { delete static_cast<Place*>(data); },
      static_cast<GConnectFlags>(0));
  return scroller;
}

GtkWidget* list_new(OverlayUi* ui) { return box_new(true, ui->px(8)); }

double content_width(const OverlayUi* ui, PanelId id) {
  return ui->panels[id].rect.width - 2 * ui->px(20);
}

GtkWidget* bar_new(OverlayUi* ui, double height, std::function<double()> share) {
  GtkWidget* bar = gtk_drawing_area_new();
  gtk_widget_set_size_request(bar, -1, ui->px(height));
  gtk_widget_set_valign(bar, GTK_ALIGN_CENTER);
  g_signal_connect_data(
      bar, "draw",
      G_CALLBACK(+[](GtkWidget* widget, cairo_t* cr, gpointer data) -> gboolean {
        const double w = gtk_widget_get_allocated_width(widget);
        const double h = gtk_widget_get_allocated_height(widget);
        const double share = std::clamp(
            (*static_cast<std::function<double()>*>(data))(), 0.0, 1.0);
        rounded_rect_path(cr, 0, 0, w, h, h / 2);
        set_color(cr, tint::kTrack);
        cairo_fill(cr);
        if (share <= 0) return TRUE;
        rounded_rect_path(cr, 0, 0, std::max(h, w * share), h, h / 2);
        set_color(cr, tint::kPrimary);
        cairo_fill(cr);
        return TRUE;
      }),
      new std::function<double()>(std::move(share)),
      [](gpointer data, GClosure*) {
        delete static_cast<std::function<double()>*>(data);
      },
      static_cast<GConnectFlags>(0));
  return bar;
}

std::string date_text(gint64 seconds, const char* format) {
  if (seconds <= 0) return "";
  GDateTime* date = g_date_time_new_from_unix_local(seconds);
  if (date == nullptr) return "";
  gchar* text = g_date_time_format(date, format);
  std::string out = text;
  g_free(text);
  g_date_time_unref(date);
  return out;
}

namespace {

void open_file(OverlayUi* ui, const std::string& path) {
  gchar* uri = g_filename_to_uri(path.c_str(), nullptr, nullptr);
  if (uri == nullptr || !open_outside(uri)) {
    ui_notice(ui, "Could not open the file.", "");
  }
  g_free(uri);
}

// A few choices next to each other, one of which is active.
GtkWidget* choices_new(OverlayUi* ui, const std::vector<std::string>& names,
                       int active, std::function<void(int)> chosen) {
  GtkWidget* line = box_new(false, ui->px(6));
  for (size_t i = 0; i < names.size(); ++i) {
    GtkWidget* button = button_new("choice", caption_new(names[i]),
                                   [chosen, i] { chosen(static_cast<int>(i)); });
    set_class(button, "on", static_cast<int>(i) == active);
    append(line, button);
  }
  return line;
}

// ---------------------------------------------------------------------------
// Guides, threads and news.

GtkWidget* article_new(OverlayUi* ui, PanelId id, const Article& article) {
  const int width = content_width(ui, id) - ui->px(16);
  GtkWidget* column = box_new(true, ui->px(14));
  gtk_widget_set_margin_bottom(column, ui->px(8));
  // Text is set in a little from the edges of the picture.
  const auto add = [&](GtkWidget* widget, int top = 0) {
    set_margin(widget, ui->px(top), ui->px(8), 0, ui->px(8));
    append(column, widget);
  };
  if (!article.image.empty()) {
    PictureOptions options;
    options.source = article.image;
    options.width = width + ui->px(16);
    options.height = std::min(ui->px(200), options.width * 200 / 580);
    options.radius = ui->px(20);
    options.icon = "map";
    options.icon_size = ui->px(64);
    append(column, picture_new(&ui->images, options));
  }
  add(paragraph_new(raw(article.title), "article-title"));
  if (!article.author.empty()) add(paragraph_new(raw(article.author), "row-sub"));
  constexpr int kTiles = 3;
  GtkWidget* tiles = nullptr;
  int tile = 0;
  for (const Block& block : article.blocks) {
    if (block.type != "tile") tiles = nullptr;
    const std::string url = block.url;
    if (block.type == "tile") {
      if (tiles == nullptr) {
        tiles = gtk_grid_new();
        gtk_grid_set_row_spacing(GTK_GRID(tiles), ui->px(10));
        gtk_grid_set_column_spacing(GTK_GRID(tiles), ui->px(10));
        tile = 0;
        add(tiles);
      }
      PictureOptions options;
      options.source = block.image;
      options.width = (width - (kTiles - 1) * ui->px(10)) / kTiles - ui->px(8);
      options.height = options.width * 10 / 16;
      options.radius = ui->px(12);
      options.background = tint::kTrack;
      GtkWidget* box = box_new(true, ui->px(4));
      append(box, picture_new(&ui->images, options));
      if (!block.text.empty()) {
        GtkWidget* label = label_new(raw(block.text), "row-sub");
        gtk_widget_set_size_request(label, options.width, -1);
        gtk_label_set_max_width_chars(GTK_LABEL(label), 1);
        append(box, label);
      }
      GtkWidget* item =
          url.empty() ? box
                      : button_new("picture-button", box,
                                   [ui, url] { ui_open_url(ui, url); });
      const std::string about =
          block.detail.empty() ? block.text : block.text + "\n" + block.detail;
      if (!about.empty()) set_tip(item, raw(about));
      gtk_grid_attach(GTK_GRID(tiles), item, tile % kTiles, tile / kTiles, 1, 1);
      ++tile;
    } else if (block.type == "row") {
      Click open;
      if (!url.empty()) open = [ui, url] { ui_open_url(ui, url); };
      add(row_new(ui,
                  block.image.empty() ? row_icon(ui, url.empty() ? "check" : "open")
                                      : row_picture(ui, block.image, "photos", false, 40),
                  raw(block.text), raw(block.detail), open, nullptr, 60));
    } else if (block.type == "icon") {
      PictureOptions options;
      options.source = block.image;
      options.width = options.height = ui->px(84);
      options.radius = ui->px(12);
      GtkWidget* picture = picture_new(&ui->images, options);
      gtk_widget_set_halign(picture, GTK_ALIGN_START);
      add(picture);
    } else if (block.type == "img") {
      PictureOptions options;
      options.source = block.text;
      options.width = width;
      options.radius = ui->px(12);
      options.background = tint::kTrack;
      GtkWidget* picture = picture_new(&ui->images, options);
      gtk_widget_set_halign(picture, GTK_ALIGN_START);
      add(picture);
    } else if (block.type == "li") {
      GtkWidget* line = box_new(false, ui->px(10));
      GtkWidget* dot = label_new("•", "article-text");
      gtk_widget_set_valign(dot, GTK_ALIGN_START);
      append(line, dot);
      append(line, paragraph_new(raw(block.text), "article-text"), true);
      add(line);
    } else {
      add(paragraph_new(raw(block.text), block.type == "h"    ? "article-heading"
                                    : block.type == "by" ? "article-by"
                                                         : "article-text"),
          block.type == "p" ? 0 : 8);
    }
  }
  return scroller_new(ui, id, article.url, column);
}

void append_article(OverlayUi* ui, PanelId id, GtkWidget* body, Article* article) {
  if (article->loading) {
    append(body, hint_new(ui, "map", "Loading…"), true);
  } else if (!article->error.empty()) {
    const std::string url = article->url;
    append(body, hint_new(ui, "map", article->error, "Open in browser",
                          [ui, url] { ui_open_browser(ui, url); }),
           true);
  } else {
    append(body, article_new(ui, id, *article), true);
  }
}

// Back, a title, and the way out to the normal browser.
GtkWidget* article_bar(OverlayUi* ui, Article* article, PanelId id) {
  GtkWidget* bar = box_new(false, ui->px(8));
  append(bar, icon_button(ui, "back", "Back",
                          [ui, article, id] {
                            if (article == &ui->page) {
                              ui_page_back(ui);
                              return;
                            }
                            *article = Article();
                            ui_refresh(ui, id);
                          },
                          tint::kMuted, 40));
  const std::string url = article->url;
  gtk_box_pack_end(GTK_BOX(bar),
                   icon_button(ui, "open", "Open in browser",
                               [ui, url] { ui_open_browser(ui, url); },
                               tint::kMuted, 40),
                   FALSE, FALSE, 0);
  return bar;
}

// What to show instead of a list that has no items yet. Null: show the list.
GtkWidget* list_state(OverlayUi* ui, PanelId id, WebList* list, const char* what,
                      const char* icon, const char* empty) {
  if (!list->items.empty()) return nullptr;
  if (list->loading) return hint_new(ui, icon, "Loading…");
  if (!list->error.empty()) {
    return hint_new(ui, icon, list->error, "Try again", [ui, id, list, what] {
      ui_load(ui, list, what, list->argument);
      ui_refresh(ui, id);
    });
  }
  return hint_new(ui, icon, empty);
}

// ---------------------------------------------------------------------------
// Overview.

void build_overview(OverlayUi* ui, GtkWidget* body) {
  if (ui->game.on_steam && ui->news.error.empty()) ui_load(ui, &ui->news, "news");
  if (ui->presence.error.empty()) ui_load(ui, &ui->presence, "friends");
  GtkWidget* list = list_new(ui);
  if (!ui->played.empty() || !ui->last_session.empty()) {
    append(list, row_new(ui, row_icon(ui, "schedule"),
                         ui->played.empty() ? ui->last_session : ui->played,
                         ui->played.empty() ? "" : ui->last_session));
  }
  const GameData& game = ui->game;
  if (game.next >= 0) {
    const AchievementData& next = game.achievements[game.next];
    std::string text = next.description;
    if (next.goal > 0) {
      if (!text.empty()) text += ", ";
      text += fill("{0} of {1}", {std::to_string(next.progress),
                                  std::to_string(next.goal)});
    }
    append(list, row_new(ui, row_icon(ui, "trophy"), fill("Next: {0}", {next.title}),
                         raw(text),
                         [ui] { ui_reveal(ui, kAchievements); }));
  } else if (game.total > 0 && game.unlocked >= game.total) {
    append(list, row_new(ui, row_icon(ui, "trophy"), "All achievements unlocked",
                         fill("{0} achievement{s}", {std::to_string(game.total)}),
                         [ui] { ui_reveal(ui, kAchievements); }));
  }

  std::string playing;
  size_t playing_count = 0, online = 0;
  for (const FriendData& person : ui->friends) {
    if (person.state == "ingame") {
      playing += (playing_count++ > 0 ? ", " : "") + person.name;
    } else if (person.state == "online") {
      ++online;
    }
  }
  const auto show_friends = [ui] {
    ui_show_chat(ui, "");
    ui_reveal(ui, kFriends);
  };
  if (ui->presence.loading && playing_count == 0) {
    append(list, row_new(ui, row_icon(ui, "group"), "Friends",
                         "Checking who is playing…", show_friends));
  } else if (!ui->presence.error.empty()) {
    append(list, row_new(ui, row_icon(ui, "group"), "Friends", ui->presence.error,
                         show_friends));
  } else {
    append(list,
           row_new(ui, row_icon(ui, "group"),
                   playing_count == 0
                       ? "No friends playing"
                       : fill("{0} friend{s} playing", {std::to_string(playing_count)}),
                   raw(playing_count > 0
                           ? playing
                           : fill("{0} online", {std::to_string(online)})),
                   show_friends));
  }

  if (!ui->news.items.empty()) {
    const WebItem news = ui->news.items[0];
    append(list, row_new(ui, row_icon(ui, "newspaper"), "News", raw(news.title),
                         [ui, news] {
                           ui->browser_guides = false;
                           ui_open_article(ui, &ui->page, news.url, "News");
                           ui_reveal(ui, kBrowser);
                         }));
  }
  const std::string seconds =
      std::to_string(ui->recorder->active() ? ui->recorder->seconds
                                            : ui->clip_seconds);
  GtkWidget* dot = gtk_drawing_area_new();
  gtk_widget_set_size_request(dot, ui->px(14), ui->px(14));
  gtk_widget_set_valign(dot, GTK_ALIGN_CENTER);
  g_signal_connect(
      dot, "draw", G_CALLBACK(+[](GtkWidget* widget, cairo_t* cr, gpointer) {
        const double size = gtk_widget_get_allocated_width(widget);
        rounded_rect_path(cr, 0, 0, size, size, size / 2);
        set_color(cr, tint::kPrimary);
        cairo_fill(cr);
        return TRUE;
      }),
      nullptr);
  if (!Recorder::installed()) {
    append(list, row_new(ui, dot, "Recording", "Needs GStreamer or gpu-screen-recorder"));
  } else {
    append(list, row_new(ui, dot, "Recording",
                         ui->recorder->active()
                             ? fill("Save last {0} seconds", {seconds})
                             : fill("Off, press to keep the last {0} seconds",
                                    {seconds}),
                         [ui] { ui_record(ui); }));
  }
  append(body, scroller_new(ui, kOverview, "", list), true);
}

// ---------------------------------------------------------------------------
// Achievements.

void build_achievements(OverlayUi* ui, GtkWidget* body) {
  const GameData& game = ui->game;
  if (game.total <= 0) {
    append(body, hint_new(ui, "trophy",
                          "Steam has no achievements for this game."),
           true);
    return;
  }
  const int unlocked = std::max(0, game.unlocked);
  GtkWidget* count = label_new(
      fill("{0} of {1}", {std::to_string(unlocked), std::to_string(game.total)}),
      "big");
  gtk_widget_set_margin_start(count, ui->px(4));
  append(body, count);
  const double share = static_cast<double>(unlocked) / game.total;
  GtkWidget* bar = bar_new(ui, 10, [share] { return share; });
  set_margin(bar, 0, ui->px(4), ui->px(12), ui->px(4));
  append(body, bar);
  if (game.achievements.empty()) {
    append(body, hint_new(ui, "trophy", "Steam has not loaded the list yet."), true);
    return;
  }
  if (ui->rates.error.empty()) ui_load(ui, &ui->rates, "rates");
  GtkWidget* choices =
      choices_new(ui, {"All", "Unlocked", "Locked"}, ui->achievement_filter,
                  [ui](int filter) {
                    ui->achievement_filter = filter;
                    ui->panels[kAchievements].scroll.clear();
                    ui_refresh(ui, kAchievements);
                  });
  gtk_widget_set_margin_bottom(choices, ui->px(6));
  append(body, choices);
  std::vector<const AchievementData*> items;
  for (const AchievementData& item : game.achievements) {
    if (ui->achievement_filter == (item.unlocked ? 2 : 1)) continue;
    items.push_back(&item);
  }
  if (items.empty()) {
    append(body, hint_new(ui, "trophy",
                          ui->achievement_filter == 1 ? "Nothing unlocked yet."
                                                      : "You have all of them."),
           true);
    return;
  }
  // The newest first, then what most other players managed to get.
  std::stable_sort(items.begin(), items.end(),
                   [](const AchievementData* a, const AchievementData* b) {
                     if (a->unlocked != b->unlocked) return a->unlocked;
                     if (a->unlocked) return a->unlocked_at > b->unlocked_at;
                     return a->rate > b->rate;
                   });
  GtkWidget* list = list_new(ui);
  for (const AchievementData* item : items) {
    std::string text = tr(item->unlocked ? "Unlocked" : "Locked");
    if (item->unlocked && item->unlocked_at > 0) {
      text = fill("Unlocked {0}", {date_text(item->unlocked_at)});
    }
    if (!item->unlocked && item->goal > 0) {
      text = fill("{0} of {1}", {std::to_string(item->progress),
                                 std::to_string(item->goal)});
    }
    if (!item->description.empty()) text += " · " + item->description;
    GtkWidget* rate = nullptr;
    std::string tip = item->description;
    if (item->rate >= 0) {
      gchar* number = g_strdup_printf(item->rate < 10 ? "%.1f%%" : "%.0f%%", item->rate);
      rate = label_new(raw(number), "row-sub");
      gtk_label_set_ellipsize(GTK_LABEL(rate), PANGO_ELLIPSIZE_NONE);
      gtk_widget_set_margin_start(rate, ui->px(10));
      tip += (tip.empty() ? "" : "\n") + fill("{0} of players have it", {number});
      g_free(number);
    }
    GtkWidget* row = row_new(
        ui, row_picture(ui, item->icon, item->unlocked ? "trophy" : "lock", false),
        raw(item->title), raw(text), nullptr, rate);
    set_tip(row, raw(tip));
    append(list, row);
  }
  append(body, scroller_new(ui, kAchievements, "", list), true);
}

// ---------------------------------------------------------------------------
// Browser and guides.

void open_address(OverlayUi* ui, const std::string& raw) {
  const std::string text = trim_copy(raw);
  if (text.empty()) return;
  const bool scheme = text.find("://") != std::string::npos;
  const bool address = scheme || (text.find(' ') == std::string::npos &&
                                  text.find('.') != std::string::npos &&
                                  text.back() != '.');
  if (!address) {
    ui->browser_guides = true;
    ui->page = Article();
    ui->page_back.clear();
    ui->browser_draft = text;
    ui_load(ui, &ui->guides, "guides", text);
    ui_refresh(ui, kBrowser);
    ui_update_dock(ui);
    return;
  }
  std::string url = scheme ? text : "https://" + text;
  if (url.compare(0, 7, "http://") == 0) url.insert(4, "s");
  ui->browser_draft.clear();
  ui_open_url(ui, url);
}

GtkWidget* guide_row(OverlayUi* ui, const WebItem& guide) {
  std::string text = guide.author.empty() ? "" : fill("By {0}", {guide.author});
  if (!guide.text.empty()) text += (text.empty() ? "" : " · ") + guide.text;
  return row_new(ui, row_picture(ui, guide.image, "map", false, 40), raw(guide.title),
                 raw(text),
                 [ui, guide] { ui_open_article(ui, &ui->page, guide.url, "Guide"); },
                 nullptr, 60);
}

void build_browser_start(OverlayUi* ui, GtkWidget* list) {
  if (!ui->guides.items.empty()) {
    const WebItem guide = ui->guides.items[0];
    PictureOptions options;
    options.source = guide.image;
    // The list has small pictures; the large one is the same address.
    const size_t width = options.source.find("imw=128");
    if (width != std::string::npos) options.source.replace(width, 7, "imw=1160");
    options.width = content_width(ui, kBrowser);
    options.height = options.width * 200 / 580;
    options.radius = ui->px(20);
    options.icon = "map";
    options.icon_size = ui->px(64);
    GtkWidget* card = box_new(true, ui->px(10));
    append(card, picture_new(&ui->images, options));
    GtkWidget* title = label_new(raw(guide.title), "article-title");
    set_margin(title, ui->px(8), ui->px(8), 0, ui->px(8));
    append(card, title);
    GtkWidget* text = paragraph_new(raw(guide.text), "article-text");
    gtk_label_set_lines(GTK_LABEL(text), 3);
    gtk_label_set_ellipsize(GTK_LABEL(text), PANGO_ELLIPSIZE_END);
    set_margin(text, 0, ui->px(8), ui->px(8), ui->px(8));
    append(card, text);
    append(list, button_new("card", card, [ui, guide] {
             ui_open_article(ui, &ui->page, guide.url, "Guide");
           }));
  }
  for (size_t i = 0; i < ui->news.items.size() && i < 4; ++i) {
    const WebItem news = ui->news.items[i];
    append(list, row_new(ui, row_icon(ui, "newspaper"), raw(news.title),
                         raw(date_text(news.number)), [ui, news] {
                           ui_open_article(ui, &ui->page, news.url, "News");
                         }));
  }
  const std::string app = std::to_string(ui->game.appid);
  const std::array<std::array<std::string, 3>, 3> links = {{
      {"Store page", "https://store.steampowered.com/app/" + app + "/",
       "Price, pictures and what it is about"},
      {"Prices and players", "https://steamdb.info/app/" + app + "/",
       "What it costs elsewhere and who plays it"},
      {"ProtonDB", "https://www.protondb.com/app/" + app, "How it runs on Linux"},
  }};
  for (const auto& link : links) {
    const std::string url = link[1];
    append(list, row_new(ui, row_icon(ui, "globe"), link[0], link[2],
                         [ui, url] { ui_open_url(ui, url); }));
  }
}

void build_browser(OverlayUi* ui, GtkWidget* body) {
  if (ui->news.error.empty()) ui_load(ui, &ui->news, "news");
  if (!ui->guides.asked && ui->guides.error.empty()) {
    ui_load(ui, &ui->guides, "guides", ui->guides.argument);
  }
  const bool reading = !ui->page.url.empty();
  GtkWidget* bar = box_new(false, ui->px(8));
  if (reading) {
    append(bar, icon_button(ui, "back", "Back",
                            [ui] { ui_page_back(ui); },
                            tint::kMuted, 40));
  }
  GtkWidget* entry = gtk_entry_new();
  add_class(entry, "field");
  gtk_entry_set_width_chars(GTK_ENTRY(entry), 1);
  std::string placeholder = tr("Search guides or enter an address");
  if (reading) {
    placeholder = tr(ui->page.kind);
    if (!ui->page.title.empty()) placeholder += ": " + ui->page.title;
  }
  set_placeholder(entry, raw(placeholder));
  if (!reading) gtk_entry_set_text(GTK_ENTRY(entry), ui->browser_draft.c_str());
  g_signal_connect(entry, "changed",
                   G_CALLBACK(+[](GtkEditable* editable, gpointer data) {
                     static_cast<OverlayUi*>(data)->browser_draft =
                         gtk_entry_get_text(GTK_ENTRY(editable));
                   }),
                   ui);
  g_signal_connect(entry, "activate", G_CALLBACK(+[](GtkEntry*, gpointer data) {
                     // Building the panel again would destroy the entry while
                     // it still handles the key.
                     g_idle_add(
                         [](gpointer data) -> gboolean {
                           auto* ui = static_cast<OverlayUi*>(data);
                           open_address(ui, ui->browser_draft);
                           return G_SOURCE_REMOVE;
                         },
                         data);
                   }),
                   ui);
  append(bar, entry, true);
  g_object_set_data(G_OBJECT(body), "field", entry);
  if (reading) {
    const std::string url = ui->page.url;
    append(bar, icon_button(ui, "open", "Open in browser",
                            [ui, url] { ui_open_browser(ui, url); }, tint::kMuted, 40));
  }
  gtk_widget_set_margin_bottom(bar, ui->px(8));
  append(body, bar);
  if (reading) {
    append_article(ui, kBrowser, body, &ui->page);
    return;
  }
  GtkWidget* list = list_new(ui);
  if (!ui->browser_guides) {
    build_browser_start(ui, list);
    append(body, scroller_new(ui, kBrowser, "start", list), true);
    return;
  }
  GtkWidget* state = list_state(ui, kBrowser, &ui->guides, "guides", "book",
                                ui->guides.argument.empty()
                                    ? "Nobody has written a guide for this game yet."
                                    : "No guide matches that search.");
  if (state != nullptr) {
    gtk_widget_destroy(list);
    append(body, state, true);
    return;
  }
  for (const WebItem& guide : ui->guides.items) append(list, guide_row(ui, guide));
  append(body,
         scroller_new(ui, kBrowser, "guides " + ui->guides.argument, list), true);
}

// ---------------------------------------------------------------------------
// Notes.

// The title of a note and the start of its text, without Markdown.
std::pair<std::string, std::string> note_summary(const std::string& markdown) {
  std::string title, text;
  gchar** lines = g_strsplit(markdown.c_str(), "\n", -1);
  for (gchar** line = lines; *line != nullptr && text.size() < 120; ++line) {
    std::string value = *line;
    const bool heading = value.compare(0, 2, "# ") == 0;
    for (const char* mark : {"# ", "- [x] ", "- [ ] "}) {
      if (value.compare(0, std::strlen(mark), mark) == 0) {
        value.erase(0, std::strlen(mark));
      }
    }
    if (value.compare(0, 4, "![](") == 0) value = tr("Picture");
    value.erase(std::remove(value.begin(), value.end(), '*'), value.end());
    value = trim_copy(value);
    if (value.empty()) continue;
    if (heading && title.empty()) {
      title = value;
    } else {
      text += (text.empty() ? "" : ", ") + value;
    }
  }
  g_strfreev(lines);
  return {title.empty() ? tr("Untitled note") : title, text};
}

void add_note(OverlayUi* ui) {
  int last = 1;
  for (const NoteData& note : ui->note_list) {
    last = std::max(last, std::atoi(note.id.c_str()));
  }
  ui_open_note(ui, std::to_string(last + 1));
  if (ui->notes != nullptr) gtk_widget_grab_focus(ui->notes->title());
}

void build_note_list(OverlayUi* ui, GtkWidget* body) {
  ui->notes.reset();
  ui->notes_pictures = nullptr;
  GtkWidget* list = list_new(ui);
  for (const NoteData& note : ui->note_list) {
    const std::string id = note.id;
    const auto summary = note_summary(note.text);
    // Names cannot be empty here, unlike the id of the first note.
    const std::string key = "note " + id;
    const bool asked = ui->note_deleting == key;
    GtkWidget* remove = icon_button(
        ui, "delete", asked ? "Press again to delete" : "Delete",
        [ui, id, key, asked] {
          ui->note_deleting = asked ? "" : key;
          asked ? ui_delete_note(ui, id) : ui_refresh(ui, kNotes);
        },
        asked ? tint::kMarker : tint::kMuted);
    // Next to the row, because a button inside of another gets no clicks.
    GtkWidget* line = box_new(false, ui->px(4));
    append(line,
           row_new(ui, row_icon(ui, "edit_note"), raw(summary.first),
                   raw(asked ? tr("Press again to delete") : summary.second),
                   [ui, id] {
                     ui->note_deleting.clear();
                     ui_open_note(ui, id);
                   }),
           true);
    append(line, remove);
    append(list, line);
  }
  append(body, scroller_new(ui, kNotes, "list", list), true);
  append(body, row_new(ui, row_icon(ui, "add"), "New note", "",
                       [ui] { add_note(ui); }));
}

void build_notes(OverlayUi* ui, GtkWidget* body) {
  if (ui->notes_listed) {
    build_note_list(ui, body);
    return;
  }
  ui->notes = std::make_unique<NoteEditor>(
      ui->scale, content_width(ui, kNotes) - ui->px(24), [ui] {
        if (ui->note_timer != 0) g_source_remove(ui->note_timer);
        ui->note_timer = g_timeout_add(
            800,
            [](gpointer data) -> gboolean {
              auto* ui = static_cast<OverlayUi*>(data);
              ui_save_note(ui);
              return G_SOURCE_REMOVE;
            },
            ui);
      });
  NoteEditor* notes = ui->notes.get();
  notes->set_markdown(ui->note);

  GtkWidget* tools = box_new(false, ui->px(4));
  append(tools, icon_button(ui, "bold", "Bold", [notes] { notes->toggle_bold(); }));
  append(tools,
         icon_button(ui, "italic", "Italic", [notes] { notes->toggle_italic(); }));
  append(tools, icon_button(ui, "checklist", "Checklist",
                            [notes] { notes->toggle_checklist(); }));
  append(tools, icon_button(ui, "image", "Add a screenshot", [ui] {
           ui->picking_picture = !ui->picking_picture;
           gtk_widget_set_visible(ui->notes_pictures, ui->picking_picture);
         }));
  for (GtkWidget* button :
       {icon_button(ui, "add", "New note", [ui] { add_note(ui); }),
        icon_button(ui, "list", "All notes", [ui] {
          ui_save_note(ui);
          ui->notes_listed = true;
          ui_refresh(ui, kNotes);
        })}) {
    gtk_box_pack_end(GTK_BOX(tools), button, FALSE, FALSE, 0);
  }
  append(body, tools);

  // The screenshots of this game, to put into the note.
  GtkWidget* pictures = box_new(false, ui->px(8));
  size_t count = 0;
  for (const Screenshot& shot : ui->screenshots) {
    if (shot.clip || ++count > 12) continue;
    PictureOptions options;
    options.source = shot.thumbnail;
    options.width = ui->px(112);
    options.height = ui->px(64);
    options.radius = ui->px(10);
    options.icon = "picture";
    options.icon_size = ui->px(24);
    const std::string path = shot.path;
    append(pictures, button_new("card", picture_new(&ui->images, options),
                                [ui, notes, path] {
                                  notes->insert_picture(path);
                                  ui->picking_picture = false;
                                  gtk_widget_hide(ui->notes_pictures);
                                }));
  }
  if (count == 0) {
    append(pictures, label_new("No screenshots of this game yet", "row-sub"));
  }
  ui->notes_pictures = gtk_scrolled_window_new(nullptr, nullptr);
  gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(ui->notes_pictures),
                                 GTK_POLICY_AUTOMATIC, GTK_POLICY_NEVER);
  gtk_container_add(GTK_CONTAINER(ui->notes_pictures), pictures);
  gtk_widget_show_all(pictures);
  gtk_widget_show(gtk_bin_get_child(GTK_BIN(ui->notes_pictures)));
  gtk_widget_set_no_show_all(ui->notes_pictures, TRUE);
  gtk_widget_set_visible(ui->notes_pictures, ui->picking_picture);
  append(body, ui->notes_pictures);

  GtkWidget* column = box_new(true, ui->px(10));
  set_margin(column, ui->px(4), ui->px(4), 0, ui->px(6));
  append(column, notes->title());
  append(column, notes->text(), ui->steam_notes.empty());
  for (const auto& note : ui->steam_notes) {
    GtkWidget* title = label_new(fill("From Steam: {0}", {note.first}), "article-by");
    gtk_widget_set_margin_top(title, ui->px(10));
    append(column, title);
    GtkWidget* text = paragraph_new(raw(note.second), "article-text");
    gtk_label_set_selectable(GTK_LABEL(text), TRUE);
    append(column, text);
  }
  append(body, scroller_new(ui, kNotes, "", column), true);
  if (ui->panels[kNotes].pinned) {
    GtkWidget* footer = label_new(
        fill("Pinned · opacity {0}%", {std::to_string(std::lround(ui->opacity * 100))}),
        "row-sub");
    set_margin(footer, 0, 0, ui->px(4), ui->px(4));
    append(body, footer);
  }
}

// ---------------------------------------------------------------------------
// Performance.

// The frames of the last minute, from the lowest to the highest count.
gboolean on_fps_draw(GtkWidget* widget, cairo_t* cr, gpointer data) {
  const auto& values = static_cast<OverlayUi*>(data)->fps_history;
  if (values.size() < 2) return TRUE;
  const double line = 2 * static_cast<OverlayUi*>(data)->scale;
  const double w = gtk_widget_get_allocated_width(widget);
  const double h = gtk_widget_get_allocated_height(widget) - 2 * line;
  const double high = *std::max_element(values.begin(), values.end());
  // Small changes stay small.
  const double low = std::min<double>(
      *std::min_element(values.begin(), values.end()), high * 0.7);
  for (size_t i = 0; i < values.size(); ++i) {
    const double x = w * i / (values.size() - 1);
    const double y =
        line + (high > low ? h * (1 - (values[i] - low) / (high - low)) : h / 2);
    i == 0 ? cairo_move_to(cr, x, y) : cairo_line_to(cr, x, y);
  }
  cairo_set_line_width(cr, line);
  cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
  set_color(cr, tint::kPrimary);
  cairo_stroke(cr);
  return TRUE;
}

void build_performance(OverlayUi* ui, GtkWidget* body) {
  // All of it is there while the overlay is open.
  const int detail = ui->is_open ? kAllDetails : ui->performance_detail;
  std::vector<std::array<std::string, 2>> values;
  if (ui->fps >= 0) values.push_back({"FPS", std::to_string(ui->fps)});
  if (detail != kFpsOnly && ui->system.cpu >= 0) {
    values.push_back({"CPU", std::to_string(ui->system.cpu) + "%"});
  }
  if (detail != kFpsOnly && ui->system.gpu >= 0) {
    values.push_back({"GPU", std::to_string(ui->system.gpu) + "%"});
  }
  if (detail == kAllDetails && ui->system.memory >= 0) {
    values.push_back({"RAM", std::to_string(ui->system.memory) + "%"});
  }
  if (detail == kAllDetails && ui->system.temperature >= 0) {
    values.push_back({fill("{0} TEMP", {ui->system.temperature_of}),
                      std::to_string(ui->system.temperature) + "°"});
  }
  if (values.empty()) {
    GtkWidget* none = label_new(detail == kFpsOnly ? "No FPS" : "Measuring…", "hint");
    gtk_widget_set_margin_start(none, ui->px(20));
    append(body, none, true);
    return;
  }
  GtkWidget* column = box_new(true, ui->px(6));
  gtk_widget_set_valign(column, GTK_ALIGN_CENTER);
  set_margin(column, 0, ui->px(20), 0, ui->px(24));
  GtkWidget* line = box_new(false, 0);
  for (size_t i = 0; i < values.size(); ++i) {
    GtkWidget* cell = box_new(true, ui->px(6));
    // Wide enough for most values, so that the others stay where they are.
    gtk_widget_set_size_request(cell, ui->px(values.size() > 4 ? 40 : 46), -1);
    append(cell, label_new(values[i][0], "metric"));
    GtkWidget* value = label_new(values[i][1], "metric-value");
    set_class(value, "narrow", values.size() > 4);
    append(cell, value);
    gtk_box_pack_start(GTK_BOX(line), cell, i + 1 < values.size(), TRUE, 0);
  }
  append(column, line);
  if (detail == kAllDetails && ui->fps >= 0 && ui->fps_history.size() > 1) {
    GtkWidget* graph = gtk_drawing_area_new();
    gtk_widget_set_size_request(graph, -1, ui->px(18));
    g_signal_connect(graph, "draw", G_CALLBACK(on_fps_draw), ui);
    append(column, graph);
  }
  append(body, column, true);
}

// ---------------------------------------------------------------------------
// Friends.

}  // namespace

std::string friend_status(const FriendData& person) {
  if (person.group) return "Steam group";
  if (!person.status.empty()) return person.status;
  if (person.state == "ingame") {
    return person.game.empty() ? "Playing a game"
                               : fill("Playing {0}", {person.game});
  }
  if (person.state == "online") return "Online";
  if (person.state == "offline") return "Offline";
  return "Steam friend";
}

namespace {

int friend_order(const FriendData& person, const std::string& game) {
  if (person.group) return 5;
  if (person.state == "ingame") return person.game == game ? 0 : 1;
  if (person.state == "online") return 2;
  return person.state.empty() ? 3 : 4;
}

}  // namespace

void message_friend(OverlayUi* ui, const std::string& id) {
  if (ui->chat) {
    ui_show_chat(ui, id);
    return;
  }
  if (ui->callbacks.need_steam != nullptr) ui->callbacks.need_steam(ui->user_data);
  ui_send(ui, "open_steam", {{"what", "message"}, {"arg", id}});
  if (ui->callbacks.close != nullptr) ui->callbacks.close(false, ui->user_data);
}

// Accepts or ignores a request. For anyone else [add] sends one.
void answer_friend(OverlayUi* ui, const std::string& id, bool add) {
  ui_send(ui, add ? "friend_add" : "friend_ignore", {{"id", id}});
}

const FriendData* find_in(const std::vector<FriendData>& list, const std::string& id) {
  for (const FriendData& person : list) {
    if (person.id == id) return &person;
  }
  return nullptr;
}

namespace {

// What a right click on someone offers.
void connect_friend_menu(OverlayUi* ui, GtkWidget* row, const std::string& id) {
  connect_menu(row, [ui, row, id](double x, double y) {
    int left = 0;
    int top = 0;
    gtk_widget_translate_coordinates(row, ui->root, static_cast<int>(x),
                                     static_cast<int>(y), &left, &top);
    const FriendData* person = ui_find_friend(ui, id);
    const bool group = person != nullptr && person->group;
    std::vector<MenuItem> items;
    if (person != nullptr && !group) {
      items.push_back({"chat", "Message", [ui, id] { message_friend(ui, id); }});
      if (person->can_join) {
        items.push_back({"play", "Join game", [ui, id] {
                           ui_send(ui, "join_friend", {{"id", id}});
                         }});
      }
      if (ui->can_invite) {
        items.push_back({"add", "Invite to game", [ui, id] {
                           ui_send(ui, "invite", {{"id", id}});
                         }});
      }
    } else if (find_in(ui->requests, id) != nullptr) {
      items.push_back(
          {"check", "Accept request", [ui, id] { answer_friend(ui, id, true); }});
      items.push_back(
          {"close", "Ignore request", [ui, id] { answer_friend(ui, id, false); }});
    } else if (!group) {
      items.push_back(
          {"add", "Add as friend", [ui, id] { answer_friend(ui, id, true); }});
    }
    items.push_back({"account", group ? "View group" : "View profile",
                     [ui, id, group] {
                       group ? ui_open_url(ui, "https://steamcommunity.com/gid/" + id)
                             : ui_show_profile(ui, id);
                     }});
    if (person != nullptr && !group) {
      // Steam only trades with someone who logged in on its website.
      const std::string trade =
          "https://steamcommunity.com/tradeoffer/new/?partner=" +
          std::to_string(g_ascii_strtoull(id.c_str(), nullptr, 10) & 0xFFFFFFFF);
      items.push_back({"open", "Trade in the browser",
                       [ui, trade] { ui_open_browser(ui, trade); }});
    }
    ui_show_menu(ui, left, top, items);
  });
}

void fill_friends(OverlayUi* ui) {
  clear_container(ui->friend_list);
  const std::string query = fold_case(trim_copy(ui->friend_filter));
  std::vector<const FriendData*> people;
  for (const FriendData& person : ui->friends) {
    if (query.empty() || fold_case(person.name).find(query) != std::string::npos) {
      people.push_back(&person);
    }
  }
  std::stable_sort(people.begin(), people.end(),
                   [ui](const FriendData* a, const FriendData* b) {
                     return friend_order(*a, ui->game.name) <
                            friend_order(*b, ui->game.name);
                   });
  if (people.empty()) {
    GtkWidget* none = label_new("Nobody matches that name", "hint");
    set_margin(none, ui->px(12), ui->px(12), 0, ui->px(12));
    append(ui->friend_list, none);
  }
  // A heading for a group, which also closes it. False when it is closed.
  const auto heading = [ui, &query](const std::string& name, const std::string& key,
                                    size_t count) {
    const bool folded = query.empty() && ui->folded.count(key) != 0;
    GtkWidget* line = box_new(false, ui->px(4));
    append(line, label_new(raw(tr(name) + " · " + std::to_string(count)), "group-name"), true);
    append(line, icon_new(folded ? "fold" : "unfold", ui->px(20), tint::kMuted));
    append(ui->friend_list, button_new("group", line, [ui, key] {
             if (ui->folded.erase(key) == 0) ui->folded.insert(key);
             ui_save_state(ui);
             ui_refresh(ui, kFriends);
           }));
    return !folded;
  };
  const auto unread = [ui](const std::string& id) -> GtkWidget* {
    const auto found = ui->unread.find(id);
    if (found == ui->unread.end()) return nullptr;
    GtkWidget* badge = gtk_label_new(std::to_string(found->second).c_str());
    add_class(badge, "badge");
    gtk_widget_set_valign(badge, GTK_ALIGN_CENTER);
    gtk_widget_set_margin_start(badge, ui->px(10));
    return badge;
  };
  const auto add = [&](const FriendData& person, bool chat) {
    const std::string id = person.id;
    GtkWidget* row =
        row_new(ui, row_picture(ui, person.avatar, "account", true),
                raw(person.name), friend_status(person),
                [ui, id, chat] {
                  const FriendData* person = ui_find_friend(ui, id);
                  if (chat || ui->unread.count(id) != 0) {
                    message_friend(ui, id);
                  } else if (person != nullptr && person->group) {
                    ui_open_url(ui, "https://steamcommunity.com/gid/" + id);
                  } else {
                    ui_show_profile(ui, id);
                  }
                },
                chat ? unread(id) : nullptr);
    connect_friend_menu(ui, row, id);
    if (chat || person.group || !ui->can_invite ||
        (person.state != "online" && person.state != "ingame")) {
      append(ui->friend_list, row);
      return;
    }
    GtkWidget* line = box_new(false, ui->px(4));
    append(line, row, true);
    append(line, icon_button(ui, "add", "Invite to game",
                             [ui, id] { ui_send(ui, "invite", {{"id", id}}); },
                             tint::kPrimary, 40));
    append(ui->friend_list, line);
  };
  if (query.empty() && !ui->invites.empty() &&
      heading("Game invites", "Game invites", ui->invites.size())) {
    for (const InviteData& invited : ui->invites) {
      const std::string id = invited.id;
      const std::string invite = invited.invite;
      const auto accept = [ui, id, invite] {
        ui_send(ui, "join", {{"id", id}, {"invite", invite}});
      };
      GtkWidget* line = box_new(false, ui->px(4));
      append(line,
             row_new(ui, row_picture(ui, invited.avatar, "account", true),
                     raw(invited.name), raw(invited.game), accept),
             true);
      append(line, icon_button(ui, "check", "Join", accept, tint::kPrimary, 40));
      append(line, icon_button(ui, "close", "Ignore",
                               [ui, id] { ui_send(ui, "invite_ignore", {{"id", id}}); },
                               tint::kMuted, 40));
      append(ui->friend_list, line);
    }
  }
  if (query.empty() && !ui->requests.empty() &&
      heading("Friend requests", "Friend requests", ui->requests.size())) {
    for (const FriendData& person : ui->requests) {
      const std::string id = person.id;
      GtkWidget* line = box_new(false, ui->px(4));
      GtkWidget* row =
          row_new(ui, row_picture(ui, person.avatar, "account", true),
                  raw(person.name), friend_status(person), [ui, id] { ui_show_profile(ui, id); });
      connect_friend_menu(ui, row, id);
      append(line, row, true);
      append(line, icon_button(ui, "check", "Accept",
                               [ui, id] { answer_friend(ui, id, true); },
                               tint::kPrimary, 40));
      append(line, icon_button(ui, "close", "Ignore",
                               [ui, id] { answer_friend(ui, id, false); },
                               tint::kMuted, 40));
      append(ui->friend_list, line);
    }
  }
  if (query.empty() && ui->chat && !ui->recent_chats.empty()) {
    GtkWidget* title = label_new("Chats", "group-name");
    set_margin(title, ui->px(4), 0, ui->px(4), ui->px(6));
    append(ui->friend_list, title);
    for (size_t i = 0; i < ui->recent_chats.size(); ++i) {
      const std::string& id = ui->recent_chats[i];
      const FriendData* person = ui_find_friend(ui, id);
      if (i >= 4 && ui->unread.count(id) == 0) continue;
      if (person != nullptr) add(*person, true);
    }
  }
  const std::array<std::string, 6> names = {
      fill("Playing {0}", {ui->game.name}), "In other games", "Online", "Friends", "Offline",
      "Groups"};
  int order = -1;
  bool open = true;
  for (size_t i = 0; i < people.size(); ++i) {
    const int own = friend_order(*people[i], ui->game.name);
    // Names differ from game to game, so the first one is kept as this.
    const std::string key = own == 0 ? "This game" : names[own];
    if (own != order) {
      order = own;
      const size_t count =
          std::count_if(people.begin(), people.end(), [&](const FriendData* person) {
            return friend_order(*person, ui->game.name) == own;
          });
      open = heading(names[own], key, count);
    }
    if (open) add(*people[i], false);
  }
  if (query.empty()) {
    if (!ui->recent.empty() &&
        heading("Recently played with", "Recent", ui->recent.size())) {
      for (const FriendData& person : ui->recent) add(person, false);
    }
    const std::string sent =
        ui->requests_sent == 0
            ? "Write a name or friend code above"
            : fill("{0} request{s} not answered yet",
                   {std::to_string(ui->requests_sent)});
    append(ui->friend_list, row_new(ui, row_icon(ui, "add"), "Add a friend", sent));
  } else {
    const std::string name = trim_copy(ui->friend_filter);
    append(ui->friend_list,
           row_new(ui, row_icon(ui, "search"), fill("Look for \"{0}\" on Steam", {name}),
                   "By name, friend code or address", [ui, name] {
                     gchar* text = g_uri_escape_string(name.c_str(), nullptr, FALSE);
                     ui_open_url(ui,
                                 std::string("https://steamcommunity.com/search/"
                                             "users/#text=") +
                                     text);
                     g_free(text);
                   }));
  }
  gtk_widget_show_all(ui->friend_list);
}

std::string chat_time(gint64 time) {
  if (time <= 0) return tr("Sending…");
  GDateTime* now = g_date_time_new_now_local();
  GDateTime* then = g_date_time_new_from_unix_local(time);
  const bool today = then != nullptr &&
                     g_date_time_get_year(now) == g_date_time_get_year(then) &&
                     g_date_time_get_day_of_year(now) ==
                         g_date_time_get_day_of_year(then);
  gchar* text = then == nullptr
                    ? g_strdup("")
                    : g_date_time_format(then, today ? "%H:%M" : "%-d %B, %H:%M");
  const std::string out = text;
  g_free(text);
  if (then != nullptr) g_date_time_unref(then);
  g_date_time_unref(now);
  return out;
}

std::string economy_url(const char* kind, const std::string& name) {
  gchar* escaped = g_uri_escape_string(name.c_str(), nullptr, FALSE);
  const std::string url =
      std::string("https://community.fastly.steamstatic.com/economy/") + kind +
      "/" + escaped;
  g_free(escaped);
  return url;
}

void send_chat(OverlayUi* ui) {
  const std::string text = trim_copy(ui->chat_draft);
  if (text.empty() || ui->chat_id.empty()) return;
  ui->chat_draft.clear();
  ui->chat_error.clear();
  ui->chat_lines.push_back({text, true, 0, "", {}, ""});
  ui->panels[kFriends].scroll["chat"] = 1e9;
  ui_send(ui, "chat_send", {{"id", ui->chat_id}, {"text", text}});
  ui_refresh(ui, kFriends);
}

void send_sticker(OverlayUi* ui, const std::string& name) {
  ui->stickers_shown = false;
  ui->chat_error.clear();
  ui->chat_lines.push_back({"", true, 0, name, {}, ""});
  ui->panels[kFriends].scroll["chat"] = 1e9;
  ui_send(ui, "chat_send", {{"id", ui->chat_id}, {"text", "/sticker " + name}});
  ui_refresh(ui, kFriends);
}

// Pictures to pick from, as many next to each other as given.
GtkWidget* picture_grid(OverlayUi* ui, const char* kind,
                        const std::vector<std::string>& names, int across,
                        int size, const std::function<void(std::string)>& picked) {
  GtkWidget* grid = gtk_grid_new();
  gtk_grid_set_column_homogeneous(GTK_GRID(grid), TRUE);
  int index = 0;
  for (const std::string& name : names) {
    PictureOptions options;
    options.source = economy_url(kind, name);
    options.width = options.height = ui->px(size);
    options.radius = ui->px(8);
    options.contain = true;
    options.background = tint::kTrack;
    GtkWidget* button =
        button_new("picture-button", picture_new(&ui->images, options),
                   [name, picked] { picked(name); });
    set_tip(button, raw(name));
    atk_object_set_name(gtk_widget_get_accessible(button), name.c_str());
    gtk_grid_attach(GTK_GRID(grid), button, index % across, index / across, 1, 1);
    ++index;
  }
  return grid;
}

void build_stickers(OverlayUi* ui, GtkWidget* body) {
  if (ui->stickers.empty() && ui->emoticons.empty()) {
    append(body,
           hint_new(ui, "face",
                    ui->stickers_loading          ? "Loading…"
                    : !ui->stickers_error.empty() ? ui->stickers_error
                                                  : "You have no stickers yet. "
                                                    "Steam's Points Shop has some."),
           true);
    return;
  }
  GtkWidget* column = box_new(true, ui->px(8));
  gtk_widget_set_margin_end(column, ui->px(12));  // For the scroll bar.
  if (!ui->stickers.empty()) {
    append(column, label_new("Stickers", "section"));
    append(column, picture_grid(ui, "stickerstatic", ui->stickers, 4, 60,
                                [ui](const std::string& name) {
                                  send_sticker(ui, name);
                                }));
  }
  if (!ui->emoticons.empty()) {
    append(column, label_new("Emoticons", "section"));
    append(column,
           picture_grid(ui, "emoticonlarge", ui->emoticons, 7, 28,
                        [ui](const std::string& name) {
                          ui->chat_draft += ":" + name + ":";
                          auto* field = static_cast<GtkWidget*>(g_object_get_data(
                              G_OBJECT(ui->panels[kFriends].body), "field"));
                          if (field == nullptr) return;
                          gtk_entry_set_text(GTK_ENTRY(field),
                                             ui->chat_draft.c_str());
                          gtk_entry_grab_focus_without_selecting(GTK_ENTRY(field));
                          gtk_editable_set_position(GTK_EDITABLE(field), -1);
                        }));
  }
  append(body, scroller_new(ui, kFriends, "stickers", column), true);
}

GtkWidget* chat_line_new(OverlayUi* ui, const ChatLine& line) {
  if (!line.sticker.empty()) {
    PictureOptions options;
    options.source = economy_url("sticker", line.sticker);  // The one that moves.
    options.width = options.height = ui->px(128);
    options.radius = ui->px(12);
    options.contain = true;
    options.background = tint::kTrack;
    GtkWidget* sticker = picture_new(&ui->images, options);
    atk_object_set_name(gtk_widget_get_accessible(sticker),
                        fill("Sticker: {0}", {line.sticker}).c_str());
    return sticker;
  }
  std::vector<std::string> pictures;
  for (const std::string& name : line.emoticons) {
    pictures.push_back(economy_url("emoticonlarge", name));
  }
  GtkWidget* text = picture_label_new(&ui->images, line.text, pictures, ui->px(22));
  gtk_label_set_xalign(GTK_LABEL(text), 0);
  gtk_label_set_line_wrap(GTK_LABEL(text), TRUE);
  gtk_label_set_line_wrap_mode(GTK_LABEL(text), PANGO_WRAP_WORD_CHAR);
  gtk_label_set_max_width_chars(GTK_LABEL(text), 26);
  gtk_label_set_selectable(GTK_LABEL(text), TRUE);
  gtk_widget_set_can_focus(text, FALSE);
  add_class(text, "bubble");
  if (line.mine) add_class(text, "mine");
  return text;
}

void build_messages(OverlayUi* ui, GtkWidget* body) {
  if (ui->chat_lines.empty()) {
    append(body,
           hint_new(ui, "chat",
                    ui->chat_loading          ? "Loading…"
                    : !ui->chat_error.empty() ? ui->chat_error
                    : ui->chat_stickers       ? "No messages yet"
                    : ui->chat_reading ? "Messages from now on show up here"
                                     : "Replies cannot be shown in this game"),
           true);
    return;
  }
  GtkWidget* column = box_new(true, ui->px(4));
  gtk_widget_set_margin_end(column, ui->px(12));  // For the scroll bar.
  gint64 last = -1;
  for (const ChatLine& line : ui->chat_lines) {
    // One time for messages sent close together.
    if (last < 0 || line.time == 0 || line.time - last > 600) {
      GtkWidget* time = label_new(raw(chat_time(line.time)), "row-sub");
      gtk_widget_set_halign(time, line.mine ? GTK_ALIGN_END : GTK_ALIGN_START);
      set_margin(time, ui->px(8), ui->px(8), 0, ui->px(8));
      append(column, time);
    }
    last = line.time;
    GtkWidget* shown = chat_line_new(ui, line);
    gtk_widget_set_halign(shown, line.mine ? GTK_ALIGN_END : GTK_ALIGN_START);
    append(column, shown);
    if (!line.invite.empty()) {
      const std::string invite = line.invite;
      GtkWidget* join =
          button_new("tonal", caption_new("Join game"),
                     [ui, invite] {
                       ui_send(ui, "join", {{"id", ui->chat_id}, {"invite", invite}});
                     });
      gtk_widget_set_halign(join, GTK_ALIGN_START);
      append(column, join);
    }
    if (&line == &ui->chat_lines.back() && ui->chat_drawn > 0 &&
        ui->chat_lines.size() > ui->chat_drawn) {
      Motion motion;
      motion.y = ui->px(18);
      motion.ease = ease_out_back;
      animate_in(shown, motion);
    }
  }
  ui->chat_drawn = ui->chat_lines.size();
  append(body, scroller_new(ui, kFriends, "chat", column), true);
  if (!ui->chat_error.empty()) {
    append(body, paragraph_new(ui->chat_error, "row-sub"));
  } else if (!ui->chat_stickers && !ui->chat_reading) {
    append(body, paragraph_new("Replies cannot be shown in this game.", "row-sub"));
  }
}

void build_chat(OverlayUi* ui, GtkWidget* body) {
  const std::string id = ui->chat_id;
  const FriendData* person = ui_find_friend(ui, id);
  const std::string name = person != nullptr ? person->name : tr("Steam friend");

  GtkWidget* bar = box_new(false, ui->px(8));
  append(bar, icon_button(ui, "back", "Profile",
                          [ui] { ui_show_chat(ui, ""); }, tint::kMuted, 40));
  GtkWidget* title = label_new(raw(name), "row-title");
  gtk_widget_set_valign(title, GTK_ALIGN_CENTER);
  append(bar, title, true);
  append(body, bar);

  if (ui->stickers_shown) {
    build_stickers(ui, body);
  } else {
    build_messages(ui, body);
  }

  GtkWidget* line = box_new(false, ui->px(4));
  GtkWidget* entry = gtk_entry_new();
  add_class(entry, "field");
  gtk_entry_set_width_chars(GTK_ENTRY(entry), 1);
  gtk_entry_set_max_length(GTK_ENTRY(entry), 2000);
  set_placeholder(entry, fill("Message {0}", {name}));
  gtk_entry_set_text(GTK_ENTRY(entry), ui->chat_draft.c_str());
  g_signal_connect(entry, "changed",
                   G_CALLBACK(+[](GtkEditable* editable, gpointer data) {
                     static_cast<OverlayUi*>(data)->chat_draft =
                         gtk_entry_get_text(GTK_ENTRY(editable));
                   }),
                   ui);
  g_signal_connect(entry, "activate", G_CALLBACK(+[](GtkEntry*, gpointer data) {
                     // Sending builds the panel again, see the browser's entry.
                     g_idle_add(
                         [](gpointer data) -> gboolean {
                           send_chat(static_cast<OverlayUi*>(data));
                           return G_SOURCE_REMOVE;
                         },
                         data);
                   }),
                   ui);
  append(line, entry, true);
  if (ui->chat_stickers) {
    append(line, icon_button(
                     ui, "face", "Stickers",
                     [ui] {
                       ui->stickers_shown = !ui->stickers_shown;
                       if (ui->stickers_shown && !ui->stickers_loading &&
                           ui->stickers.empty() && ui->emoticons.empty()) {
                         ui->stickers_loading = true;
                         ui_send(ui, "stickers", {});
                       }
                       ui_refresh(ui, kFriends);
                     },
                     ui->stickers_shown ? tint::kPrimary : tint::kMuted, 44));
  }
  append(line, icon_button(ui, "send", "Send", [ui] { send_chat(ui); },
                           tint::kPrimary, 44));
  append(body, line);
  g_object_set_data(G_OBJECT(body), "field", entry);
}

// Steam calls "do not disturb" busy.
struct OwnState {
  int state;
  const char* icon;
  const char* name;
};
constexpr OwnState kOwnStates[] = {{1, "account", "Online"},
                                   {3, "schedule", "Away"},
                                   {2, "bell", "Do not disturb"},
                                   {7, "lock", "Invisible"},
                                   {0, "close", "Offline"}};

GtkWidget* own_status_new(OverlayUi* ui) {
  const OwnState* own = &kOwnStates[0];
  for (const OwnState& state : kOwnStates) {
    if (state.state == ui->own_state) own = &state;
  }
  GtkWidget* row = nullptr;
  auto* holder = new GtkWidget*(nullptr);
  row = row_new(ui, row_icon(ui, own->icon), own->name, "How friends see you",
                [ui, holder] {
                  std::vector<MenuItem> items;
                  for (const OwnState& state : kOwnStates) {
                    const std::string value = std::to_string(state.state);
                    items.push_back({state.icon, state.name, [ui, value] {
                                       ui_send(ui, "own_state", {{"state", value}});
                                     }});
                  }
                  int x = 0, y = 0;
                  gtk_widget_translate_coordinates(*holder, ui->root, 0,
                                                   ui->px(56), &x, &y);
                  // This builds the panel again, without the row.
                  if (!ui->is_open) ui_reveal(ui, kFriends);
                  ui_show_menu(ui, x, y, items);
                },
                icon_new("unfold", ui->px(20), tint::kMuted));
  *holder = row;
  g_object_set_data_full(G_OBJECT(row), "holder", holder,
                         [](gpointer data) { delete static_cast<GtkWidget**>(data); });
  return row;
}

void build_friends(OverlayUi* ui, GtkWidget* body) {
  ui->friend_list = nullptr;
  if (!ui->chat_id.empty()) {
    build_chat(ui, body);
    return;
  }
  if (ui->own_state >= 0) append(body, own_status_new(ui));
  if (ui->friends.empty() && ui->requests.empty() && ui->recent.empty()) {
    append(body, hint_new(ui, "group",
                          "Friends you add on Steam show up here."),
           true);
    return;
  }
  if (ui->presence.error.empty()) ui_load(ui, &ui->presence, "friends");
  if (ui->friends.size() > 8) {
    GtkWidget* entry = gtk_entry_new();
    add_class(entry, "field");
    gtk_entry_set_width_chars(GTK_ENTRY(entry), 1);
    set_placeholder(entry, "Search friends and groups");
    gtk_entry_set_text(GTK_ENTRY(entry), ui->friend_filter.c_str());
    g_signal_connect(entry, "changed",
                     G_CALLBACK(+[](GtkEditable* editable, gpointer data) {
                       auto* ui = static_cast<OverlayUi*>(data);
                       ui->friend_filter = gtk_entry_get_text(GTK_ENTRY(editable));
                       fill_friends(ui);
                     }),
                     ui);
    append(body, entry);
    g_object_set_data(G_OBJECT(body), "field", entry);
  }
  ui->friend_list = list_new(ui);
  fill_friends(ui);
  append(body, scroller_new(ui, kFriends, "", ui->friend_list), true);
}

// ---------------------------------------------------------------------------
// Discussions and Workshop.

void build_discussions(OverlayUi* ui, GtkWidget* body) {
  if (!ui->topic.url.empty()) {
    append(body, article_bar(ui, &ui->topic, kDiscussions));
    append_article(ui, kDiscussions, body, &ui->topic);
    return;
  }
  if (ui->topics.error.empty()) ui_load(ui, &ui->topics, "topics");
  GtkWidget* state = list_state(ui, kDiscussions, &ui->topics, "topics", "forum",
                                "There are no discussions about this game.");
  GtkWidget* list = list_new(ui);
  for (const WebItem& topic : ui->topics.items) {
    const std::string count = std::to_string(static_cast<gint64>(topic.number));
    std::string text = count == "1" ? tr("1 reply") : fill("{0} replies", {count});
    if (!topic.author.empty()) text += " · " + topic.author;
    if (topic.flag) text = tr("Pinned") + " · " + text;
    append(list, row_new(ui, row_icon(ui, "chat"), raw(topic.title), raw(text),
                         [ui, topic] {
                           ui_open_article(ui, &ui->topic, topic.url, "Discussion");
                         }));
  }
  const std::string url = "https://steamcommunity.com/app/" +
                          std::to_string(ui->game.appid) + "/discussions/";
  GtkWidget* start = row_new(ui, row_icon(ui, "add"), "Start a discussion",
                             "Ask the community, in your browser",
                             [ui, url] { ui_open_browser(ui, url); },
                             icon_new("open", ui->px(18), tint::kMuted));
  append(body, state != nullptr ? state : scroller_new(ui, kDiscussions, "", list),
         true);
  append(body, start);
}

void build_workshop(OverlayUi* ui, GtkWidget* body) {
  if (ui->workshop.error.empty()) ui_load(ui, &ui->workshop, "workshop");
  GtkWidget* state =
      list_state(ui, kWorkshop, &ui->workshop, "workshop", "extension",
                 "This game has no Workshop items.");
  if (state != nullptr) {
    append(body, state, true);
    return;
  }
  GtkWidget* list = list_new(ui);
  for (const WebItem& item : ui->workshop.items) {
    append(list, row_new(ui, row_icon(ui, "extension"), raw(item.title),
                         item.flag ? "Subscribed" : "Not subscribed",
                         [ui, item] { ui_open_url(ui, item.url); }));
  }
  const std::string url = "https://steamcommunity.com/app/" +
                          std::to_string(ui->game.appid) + "/workshop/";
  append(body, scroller_new(ui, kWorkshop, "", list), true);
  append(body, row_new(ui, row_icon(ui, "search"), "Browse the Workshop",
                       "Mods and items",
                       [ui, url] { ui_open_url(ui, url); }));
}

// ---------------------------------------------------------------------------
// Screenshots and recordings.

gboolean on_timeline_draw(GtkWidget* widget, cairo_t* cr, gpointer data) {
  auto* ui = static_cast<OverlayUi*>(data);
  const double w = gtk_widget_get_allocated_width(widget);
  const double h = gtk_widget_get_allocated_height(widget);
  rounded_rect_path(cr, 0, 0, w, h, h / 2);
  set_color(cr, tint::kTrack);
  cairo_fill(cr);
  const gint64 now = g_get_real_time() / G_USEC_PER_SEC;
  const gint64 start = ui->session_start_wall;
  if (start == 0) return TRUE;
  const double length = std::max<gint64>(1, now - start);
  if (ui->recorder->active()) {
    const double kept = std::min<double>(
        ui->recorder->whole() ? length : ui->recorder->seconds,
        (g_get_monotonic_time() - ui->recorder->started_at()) /
            static_cast<double>(G_USEC_PER_SEC));
    const double band = std::clamp(w * kept / length, h, w);
    rounded_rect_path(cr, w - band, 0, band, h, h / 2);
    set_color(cr, tint::kPrimary);
    cairo_fill(cr);
  }
  const double dot = h - 2 * ui->scale;
  const auto mark = [&](gint64 time) {
    if (time < start || time > now) return;
    const double x = std::clamp(w * (time - start) / length, h / 2, w - h / 2);
    rounded_rect_path(cr, x - dot / 2, (h - dot) / 2, dot, dot, dot / 2);
    set_color(cr, tint::kMarker);
    cairo_fill_preserve(cr);
    // Keeps it visible on the bright part of the bar.
    set_color(cr, tint::kOnPrimary);
    cairo_set_line_width(cr, 1.5 * ui->scale);
    cairo_stroke(cr);
  };
  for (const Screenshot& shot : ui->screenshots) mark(shot.created);
  for (const gint64 moment : ui->moments) mark(moment);
  for (const AchievementData& item : ui->game.achievements) mark(item.unlocked_at);
  return TRUE;
}

void view_picture(OverlayUi* ui, const std::string& path) {
  ui->viewed_picture = path;
  ui_refresh(ui, kScreenshots);
}

// The picture is only read when another program asks for it.
void copy_picture(OverlayUi* ui, const std::string& path) {
  GtkTargetList* list = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add_image_targets(list, 0, TRUE);
  gtk_target_list_add_uri_targets(list, 1);
  gint count = 0;
  GtkTargetEntry* targets = gtk_target_table_new_from_list(list, &count);
  const gboolean copied = gtk_clipboard_set_with_data(
      gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), targets, count,
      [](GtkClipboard*, GtkSelectionData* data, guint kind, gpointer path) {
        const auto* file = static_cast<const char*>(path);
        if (kind == 1) {
          gchar* uris[] = {g_filename_to_uri(file, nullptr, nullptr), nullptr};
          if (uris[0] != nullptr) gtk_selection_data_set_uris(data, uris);
          g_free(uris[0]);
          return;
        }
        GdkPixbuf* pixbuf = gdk_pixbuf_new_from_file(file, nullptr);
        if (pixbuf == nullptr) return;
        gtk_selection_data_set_pixbuf(data, pixbuf);
        g_object_unref(pixbuf);
      },
      [](GtkClipboard*, gpointer path) { g_free(path); }, g_strdup(path.c_str()));
  gtk_target_table_free(targets, count);
  gtk_target_list_unref(list);
  ui_notice(ui, copied ? "Picture copied" : "Could not copy the picture", "", "",
            "copy");
}

void trash_picture(OverlayUi* ui, const std::string& path) {
  GFile* file = g_file_new_for_path(path.c_str());
  const bool gone = g_file_trash(file, nullptr, nullptr);
  g_object_unref(file);
  if (!gone) {
    ui_notice(ui, "Could not move it to the trash", "", "", "delete");
    return;
  }
  auto& shots = ui->screenshots;
  const auto shot =
      std::find_if(shots.begin(), shots.end(),
                   [&](const Screenshot& shot) { return shot.path == path; });
  if (shot != shots.end()) {
    if (shot->thumbnail != path) std::remove(shot->thumbnail.c_str());
    shots.erase(shot);
  }
  view_picture(ui, "");
}

void build_viewer(OverlayUi* ui, GtkWidget* body, size_t index) {
  const Screenshot& shot = ui->screenshots[index];
  const std::string path = shot.path;
  GtkWidget* bar = box_new(false, ui->px(8));
  append(bar, icon_button(ui, "back", "All screenshots",
                          [ui] { view_picture(ui, ""); }, tint::kMuted, 40));
  append(bar, label_new(raw(date_text(shot.created, "%-d %B %Y, %H:%M")), "section"),
         true);
  const auto step = [&](int by, const char* icon, const char* label) {
    for (int i = static_cast<int>(index) + by;
         i >= 0 && i < static_cast<int>(ui->screenshots.size()); i += by) {
      if (ui->screenshots[i].clip) continue;
      const std::string other = ui->screenshots[i].path;
      append(bar, icon_button(ui, icon, label,
                              [ui, other] { view_picture(ui, other); },
                              tint::kMuted, 40));
      return;
    }
  };
  step(-1, "previous", "Newer");
  step(1, "next", "Older");
  append(bar, icon_button(ui, "copy", "Copy the picture",
                          [ui, path] { copy_picture(ui, path); }, tint::kMuted, 40));
  if (shot.own) {
    append(bar, icon_button(ui, "delete", "Move to the trash",
                            [ui, path] { trash_picture(ui, path); }, tint::kMuted, 40));
  }
  append(bar, icon_button(ui, "folder", "Show the folder",
                          [ui, path] {
                            open_file(ui, path.substr(0, path.rfind('/')));
                          },
                          tint::kMuted, 40));
  append(body, bar);
  PictureOptions options;
  options.source = path;
  options.width = content_width(ui, kScreenshots);
  options.height = ui->px(64);
  options.radius = ui->px(16);
  options.icon = "picture";
  options.icon_size = ui->px(48);
  options.contain = true;
  GtkWidget* picture = picture_new(&ui->images, options);
  gtk_widget_set_valign(picture, GTK_ALIGN_FILL);
  append(body, picture, true);
}

void build_screenshots(OverlayUi* ui, GtkWidget* body) {
  ui->timeline = nullptr;
  for (size_t i = 0; i < ui->screenshots.size(); ++i) {
    if (!ui->viewed_picture.empty() &&
        ui->screenshots[i].path == ui->viewed_picture) {
      build_viewer(ui, body, i);
      return;
    }
  }
  if (ui->screenshots.empty()) {
    const std::string& key = ui->keys[kScreenshotKey].label;
    append(body, hint_new(ui, "photos",
                          key.empty()
                              ? "Screenshots of this game and clips you save show up "
                                "here."
                              : fill("Screenshots of this game and clips you save show "
                                     "up here. Press {0} while playing to take one.",
                                     {key})),
           true);
  } else {
    constexpr int kAcross = 3;
    const int gap = ui->px(12);
    const int width = (content_width(ui, kScreenshots) - (kAcross - 1) * gap) / kAcross;
    GtkWidget* grid = gtk_grid_new();
    gtk_grid_set_row_spacing(GTK_GRID(grid), gap);
    gtk_grid_set_column_spacing(GTK_GRID(grid), gap);
    int index = 0;
    for (const Screenshot& shot : ui->screenshots) {
      PictureOptions options;
      options.source = shot.thumbnail;
      options.width = width;
      options.height = width * 128 / 212;
      options.radius = ui->px(16);
      options.icon = shot.clip ? "video" : "picture";
      options.icon_size = ui->px(48);
      options.background = kTileColors[index % G_N_ELEMENTS(kTileColors)];
      options.foreground = tint::kText;
      const std::string path = shot.path;
      const bool clip = shot.clip;
      GtkWidget* tile = button_new(
          "card", picture_new(&ui->images, options), [ui, path, clip] {
            clip ? open_file(ui, path) : view_picture(ui, path);
          });
      const std::string label =
          fill(clip ? "Clip, {0}" : "Screenshot, {0}",
               {date_text(shot.created, "%-d %B %H:%M")});
      set_tip(tile, label);
      gtk_grid_attach(GTK_GRID(grid), tile, index % kAcross, index / kAcross, 1, 1);
      ++index;
    }
    append(body, scroller_new(ui, kScreenshots, "", grid), true);
  }

  GtkWidget* title = label_new("Timeline", "section");
  gtk_widget_set_margin_top(title, ui->px(8));
  append(body, title);
  ui->timeline = gtk_drawing_area_new();
  gtk_widget_set_size_request(ui->timeline, -1, ui->px(16));
  set_margin(ui->timeline, ui->px(8), 0, ui->px(12), 0);
  set_tip(
      ui->timeline, "This session, with your screenshots, clips and achievements");
  g_signal_connect(ui->timeline, "draw", G_CALLBACK(on_timeline_draw), ui);
  append(body, ui->timeline);

  GtkWidget* actions = box_new(false, ui->px(12));
  const std::string seconds = std::to_string(
      ui->recorder->active() ? ui->recorder->seconds : ui->clip_seconds);
  if (!Recorder::installed()) {
    append(actions,
           label_new("Install GStreamer or gpu-screen-recorder to save clips",
                     "hint"), true);
  } else {
    const bool active = ui->recorder->active();
    append(actions, button_new("filled", caption_new(active ? "Save clip"
                                                              : "Start recording"),
                               [ui] { ui_record(ui); }));
    if (active) {
      append(actions, button_new("tonal", caption_new("Stop"),
                                 [ui] { ui_stop_recording(ui); }));
      if (ui->recorder->own()) {
        append(actions, button_new("tonal", caption_new("Mark"), [ui] {
                 ui->recorder->mark("moment", "Moment");
                 ui->moments.push_back(g_get_real_time() / G_USEC_PER_SEC);
                 if (ui->timeline != nullptr) gtk_widget_queue_draw(ui->timeline);
               }));
      }
      if (ui->recorder->whole()) {
        append(actions, button_new("tonal", caption_new("Save all"),
                                   [ui] { ui->recorder->save(true); }));
      }
    }
    append(actions,
           label_new(active && ui->recorder->shutter() > 0 && ui->recorder->own() &&
                             !ui->recorder->blurs()
                         ? fill("Saves the last {0} seconds. Sharp for now: motion blur "
                                "needs a game with twice the FPS of the recording.",
                                {seconds})
                     : active ? fill("Saves the last {0} seconds", {seconds})
                              : fill("Keeps the last {0} seconds until you save",
                                     {seconds}),
                     "row-sub"),
           true);
  }
  GtkWidget* camera = icon_button(ui, "camera", "Take a screenshot",
                                  [ui] { ui_screenshot(ui); }, tint::kText, 48);
  const std::string& key = ui->keys[kScreenshotKey].label;
  if (!key.empty()) {
    set_tip(camera, fill("Take a screenshot ({0})", {key}));
  }
  gtk_box_pack_end(GTK_BOX(actions), camera, FALSE, FALSE, 0);
  append(body, actions);
}

// ---------------------------------------------------------------------------
// Music.

double player_share(OverlayUi* ui) {
  const MediaPlayer& player = *ui->player;
  return player.length > 0 ? static_cast<double>(player.position) / player.length : 0;
}

void build_music(OverlayUi* ui, GtkWidget* body) {
  const MediaPlayer& player = *ui->player;
  ui->player_progress = nullptr;
  ui->player_volume = nullptr;
  if (!player.available) {
    append(body, hint_new(ui, "music",
                          "Nothing is playing. Music you start in a player or "
                          "browser shows up here."),
           true);
    return;
  }
  ui->images.trusted = player.art;
  GtkWidget* line = box_new(false, ui->px(26));
  const int art = std::min(ui->px(160),
                           ui->panels[kMusic].rect.height - ui->px(60 + 24));
  PictureOptions options;
  options.source = player.art;
  options.width = options.height = std::max(art, 1);
  options.radius = ui->px(24);
  options.icon = "music";
  options.icon_size = std::min(ui->px(64), art / 2);
  GtkWidget* cover = picture_new(&ui->images, options);
  gtk_widget_set_valign(cover, GTK_ALIGN_START);
  append(line, cover);

  GtkWidget* column = box_new(true, ui->px(4));
  gtk_widget_set_valign(column, GTK_ALIGN_CENTER);
  append(column, label_new(raw(player.title), "track-title"));
  append(column, label_new(raw(player.artist.empty() ? player.player
                                                     : player.artist + " · " +
                                                           player.player),
                           "track-artist"));
  if (player.length > 0) {
    ui->player_progress = bar_new(ui, 8, [ui] { return player_share(ui); });
    GtkWidget* area = gtk_event_box_new();
    gtk_event_box_set_visible_window(GTK_EVENT_BOX(area), FALSE);
    gtk_event_box_set_above_child(GTK_EVENT_BOX(area), TRUE);
    set_margin(ui->player_progress, ui->px(10), 0, ui->px(6), 0);
    gtk_container_add(GTK_CONTAINER(area), ui->player_progress);
    g_signal_connect(area, "button-press-event",
                     G_CALLBACK(+[](GtkWidget* widget, GdkEventButton* event,
                                    gpointer data) -> gboolean {
                       auto* ui = static_cast<OverlayUi*>(data);
                       GtkAllocation size;
                       gtk_widget_get_allocation(widget, &size);
                       ui->player->seek(event->x / std::max(1, size.width));
                       gtk_widget_queue_draw(widget);
                       return TRUE;
                     }),
                     ui);
    append(column, area);
  }
  GtkWidget* controls = box_new(false, ui->px(8));
  gtk_widget_set_halign(controls, GTK_ALIGN_CENTER);
  const auto control = [&](const char* icon, const char* label, const char* method,
                           bool enabled) {
    GtkWidget* button = icon_button(ui, icon, label,
                                    [ui, method] { ui->player->control(method); },
                                    enabled ? tint::kText : tint::kTrack, 48);
    gtk_widget_set_sensitive(button, enabled);
    append(controls, button);
  };
  control("previous", "Previous", "Previous", player.can_previous);
  control(player.playing ? "pause_circle" : "play_circle",
          player.playing ? "Pause" : "Play", "PlayPause", true);
  control("next", "Next", "Next", player.can_next);
  if (player.volume >= 0) {
    append(controls, icon_new("volume", ui->px(20), tint::kMuted));
    GtkWidget* slider = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 0, 1, 0.05);
    gtk_scale_set_draw_value(GTK_SCALE(slider), FALSE);
    gtk_range_set_value(GTK_RANGE(slider), player.volume);
    gtk_widget_set_size_request(slider, ui->px(110), -1);
    gtk_widget_set_valign(slider, GTK_ALIGN_CENTER);
    atk_object_set_name(gtk_widget_get_accessible(slider), tr("Volume").c_str());
    g_signal_connect(slider, "value-changed",
                     G_CALLBACK(+[](GtkRange* range, gpointer data) {
                       auto* ui = static_cast<OverlayUi*>(data);
                       const double value = gtk_range_get_value(range);
                       // Also called when the player changed it.
                       if (std::abs(value - ui->player->volume) < 0.005) return;
                       ui->player->set_volume(value);
                     }),
                     ui);
    append(controls, slider);
    ui->player_volume = slider;
  }
  append(column, controls);
  append(line, column, true);
  append(body, line, true);
}

// ---------------------------------------------------------------------------
// Controller.

gboolean on_sticks_draw(GtkWidget* widget, cairo_t* cr, gpointer data) {
  const auto* ui = static_cast<OverlayUi*>(data);
  const double h = gtk_widget_get_allocated_height(widget);
  for (int stick = 0; stick < 2; ++stick) {
    const double radius = h / 2;
    const double x = radius + stick * (h + ui->px(8));
    cairo_arc(cr, x, radius, radius, 0, 2 * G_PI);
    set_color(cr, tint::kTrack);
    cairo_fill(cr);
    const double dot = h * 0.16;
    cairo_arc(cr, x + ui->controller.sticks[stick * 2] * (radius - dot),
              radius + ui->controller.sticks[stick * 2 + 1] * (radius - dot), dot, 0,
              2 * G_PI);
    set_color(cr, tint::kPrimary);
    cairo_fill(cr);
  }
  return TRUE;
}

void build_controller(OverlayUi* ui, GtkWidget* body) {
  ui->controller_sticks = nullptr;
  ui->controller_button = nullptr;
  Controller& controller = ui->controller;
  controller.update();
  GtkWidget* list = list_new(ui);
  if (!controller.connected) {
    append(list, row_new(ui, row_icon(ui, "gamepad"), "No controller connected",
                         "Connect one and it shows up here", nullptr, nullptr, 68));
  } else {
    controller.listen([ui] {
      if (ui->controller_sticks != nullptr) {
        gtk_widget_queue_draw(ui->controller_sticks);
      }
      if (ui->controller_button != nullptr && !ui->controller.last_button.empty()) {
        gtk_label_set_text(GTK_LABEL(ui->controller_button),
                           tr(ui->controller.last_button).c_str());
      }
    });
    append(list,
           row_new(ui, row_icon(ui, "gamepad"), raw(controller.name),
                   controller.battery >= 0
                       ? fill("Battery {0}%", {std::to_string(controller.battery)})
                       : "Connected",
                   nullptr, nullptr, 68));
  }
  if (ui->game.on_steam) {
    append(list, row_new(ui, row_icon(ui, "dpad"), "Button layout", "Edit in Steam",
                         [ui] {
                           if (ui->callbacks.need_steam != nullptr) {
                             ui->callbacks.need_steam(ui->user_data);
                           }
                           ui_send(ui, "open_steam", {{"what", "controller"}});
                           if (ui->callbacks.close != nullptr) {
                             ui->callbacks.close(false, ui->user_data);
                           }
                         },
                         icon_new("open", ui->px(18), tint::kMuted), 68));
  }
  if (controller.can_rumble) {
    append(list, row_new(ui, row_icon(ui, "vibration"), "Vibration",
                         "Press to try it",
                         [ui] {
                           if (!ui->controller.rumble()) {
                             ui_notice(ui, "The controller did not vibrate.", "");
                           }
                         },
                         nullptr, 68));
  }
  if (controller.listening()) {
    ui->controller_sticks = gtk_drawing_area_new();
    gtk_widget_set_size_request(ui->controller_sticks, ui->px(2 * 44 + 8),
                                ui->px(44));
    gtk_widget_set_valign(ui->controller_sticks, GTK_ALIGN_CENTER);
    g_signal_connect(ui->controller_sticks, "draw", G_CALLBACK(on_sticks_draw), ui);
    GtkWidget* row =
        row_new(ui, row_icon(ui, "tune"), "Sticks and buttons",
                "Press any button", nullptr, ui->controller_sticks, 68);
    append(list, row);
    ui->controller_button = static_cast<GtkWidget*>(
        g_object_get_data(G_OBJECT(row), "row-sub"));
  }
  append(body, scroller_new(ui, kController, "", list), true);
}

// ---------------------------------------------------------------------------
// Settings.

std::string corner_text(const std::string& corner) {
  constexpr const char* kNames[] = {"Top left", "Top right", "Bottom right",
                                    "Bottom left"};
  for (size_t i = 0; i < G_N_ELEMENTS(kCorners); ++i) {
    if (corner == kCorners[i]) return tr(kNames[i]);
  }
  return corner;
}

std::string next_corner(const std::string& corner, bool with_off) {
  for (size_t i = 0; i < G_N_ELEMENTS(kCorners); ++i) {
    if (corner != kCorners[i]) continue;
    if (i + 1 < G_N_ELEMENTS(kCorners)) return kCorners[i + 1];
    return with_off ? "" : kCorners[0];
  }
  return kCorners[0];
}

void build_settings(OverlayUi* ui, GtkWidget* body) {
  GtkWidget* list = list_new(ui);
  append(list,
         row_new(ui, row_icon(ui, "keyboard"), "Overlay shortcut",
                 ui->capturing_shortcut ? "Press the new shortcut, or Esc to cancel"
                                        : ui->shortcut,
                 [ui] {
                   if (!ui->is_open) ui_reveal(ui, kSettings);
                   ui->capturing_shortcut = !ui->capturing_shortcut;
                   ui->capturing_key = -1;
                   ui_refresh(ui, kSettings);
                 },
                 nullptr, 68));

  GtkWidget* slider =
      gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 30, 100, 5);
  gtk_scale_set_draw_value(GTK_SCALE(slider), FALSE);
  gtk_range_set_value(GTK_RANGE(slider), ui->opacity * 100);
  gtk_widget_set_size_request(
      slider, std::min<int>(ui->px(170), content_width(ui, kSettings) * 0.4), -1);
  gtk_widget_set_valign(slider, GTK_ALIGN_CENTER);
  atk_object_set_name(gtk_widget_get_accessible(slider),
                      tr("Pinned opacity").c_str());
  GtkWidget* opacity =
      row_new(ui, row_icon(ui, "opacity"), "Pinned opacity",
              std::to_string(std::lround(ui->opacity * 100)) + "%", nullptr, slider,
              68);
  g_object_set_data(G_OBJECT(slider), "value",
                    g_object_get_data(G_OBJECT(opacity), "row-sub"));
  g_signal_connect(slider, "value-changed",
                   G_CALLBACK(+[](GtkRange* range, gpointer data) {
                     auto* ui = static_cast<OverlayUi*>(data);
                     const long value =
                         std::lround(gtk_range_get_value(range) / 5) * 5;
                     ui->opacity = value / 100.0;
                     gtk_label_set_text(
                         GTK_LABEL(g_object_get_data(G_OBJECT(range), "value")),
                         (std::to_string(value) + "%").c_str());
                     ui_refresh(ui, kNotes);
                     ui_save_state(ui);
                   }),
                   ui);
  append(list, opacity);

  append(list, row_new(ui, row_icon(ui, "bell"), "Notifications",
                       ui->quiet ? "Not shown while playing"
                                 : corner_text(ui->notice_corner),
                       [ui] {
                         // After the last corner comes none.
                         ui->quiet = !ui->quiet && ui->notice_corner == kCorners[3];
                         if (!ui->quiet) {
                           ui->notice_corner = next_corner(ui->notice_corner, false);
                           ui_notice(ui, "Notifications appear here", "", "", "bell");
                         }
                         ui_refresh(ui, kSettings);
                         ui_save_state(ui);
                       },
                       nullptr, 68));
  append(list,
         row_new(ui, row_icon(ui, "speed"), "Performance monitor",
                 ui->performance_corner.empty()
                     ? "Not shown while playing"
                     : fill("{0} while playing",
                            {corner_text(ui->performance_corner)}),
                 [ui] {
                   ui->performance_corner = next_corner(ui->performance_corner, true);
                   ui_refresh(ui, kSettings);
                   ui_save_state(ui);
                 },
                 nullptr, 68));
  const char* const details[] = {"FPS", "FPS, CPU and GPU", "Everything"};
  append(list, row_new(ui, row_icon(ui, "tune"), "Performance details",
                       details[ui->performance_detail],
                       [ui] {
                         ui->performance_detail =
                             (ui->performance_detail + 1) % kDetailCount;
                         ui_refresh(ui, kSettings);
                         ui_save_state(ui);
                       },
                       nullptr, 68));
  constexpr const char* kKeyRows[kKeyCount][2] = {
      {"camera", "Screenshot shortcut"},
      {"video", "Clip shortcut"},
      {"spark", "Ask AI about the screen"},
      {"crosshair", "Crosshair on or off"}};
  for (int id = 0; id < kKeyCount; ++id) {
    const std::string& label = ui->keys[id].label;
    append(list, row_new(ui, row_icon(ui, kKeyRows[id][0]), kKeyRows[id][1],
                         ui->capturing_key == id
                             ? "Press it now, Backspace for none, Esc to cancel"
                         : label.empty() ? "None"
                                         : label,
                         [ui, id] {
                           if (!ui->is_open) ui_reveal(ui, kSettings);
                           ui->capturing_key = ui->capturing_key == id ? -1 : id;
                           ui->capturing_shortcut = false;
                           ui_refresh(ui, kSettings);
                         },
                         nullptr, 68));
  }
  const auto later = [ui](const std::string& text) {
    return ui->recorder->active() ? fill("{0}, from the next recording", {text}) : text;
  };
  append(list, row_new(ui, row_icon(ui, "schedule"), "Clip length",
                       later(fill("{0} seconds", {std::to_string(ui->clip_seconds)})),
                       [ui] {
                         ui->clip_seconds = ui->clip_seconds < 60    ? 60
                                            : ui->clip_seconds < 120 ? 120
                                            : ui->clip_seconds < 300 ? 300
                                            : ui->clip_seconds < 600 ? 600
                                                                     : 30;
                         ui_refresh(ui, kSettings);
                         ui_refresh(ui, kOverview);
                         ui_refresh(ui, kScreenshots);
                         ui_save_state(ui);
                       },
                       nullptr, 68));
  RecordSettings& record = ui->record;
  const auto choice = [&](const char* icon, const char* title, std::string text,
                          std::function<void()> next) {
    append(list, row_new(ui, row_icon(ui, icon), title, later(tr(text)),
                         [ui, next] {
                           next();
                           ui_refresh(ui, kSettings);
                           ui_save_state(ui);
                         },
                         nullptr, 68));
  };
  const char* const modes[] = {"Only when you start it", "Always keep the last moments",
                               "Always record the whole session"};
  choice("video", "Record while playing", modes[record.mode],
         [&record] { record.mode = (record.mode + 1) % 3; });
  choice("photos", "Video format",
         record.codec == "av1"    ? "AV1, the smallest files"
         : record.codec == "hevc" ? "HEVC, small files"
                                  : "H.264, plays everywhere",
         [&record] {
           record.codec = record.codec == "h264"   ? "hevc"
                          : record.codec == "hevc" ? "av1"
                                                   : "h264";
         });
  choice("speed", "Recorded FPS", std::to_string(record.fps), [&record] {
    record.fps = record.fps < 60 ? 60 : record.fps < 120 ? 120 : 30;
  });
  choice("camera", "Motion blur",
         record.shutter == 0
             ? "Off"
             : fill("Shutter angle of {0} degrees, needs a game with at least {1} FPS",
                    {std::to_string(record.shutter), std::to_string(record.fps * 2)}),
         [&record] { record.shutter = record.shutter >= 360 ? 0 : record.shutter + 90; });
  const char* const qualities[] = {"Small files", "Good", "Best"};
  choice("tune", "Video quality", qualities[record.quality - 1],
         [&record] { record.quality = record.quality % 3 + 1; });
  choice("volume", "Record the microphone", record.microphone ? "On" : "Off",
         [&record] { record.microphone = !record.microphone; });
  if (std::any_of(std::begin(ui->panels), std::end(ui->panels), [](const Panel& panel) {
        return panel.moved_x >= 0 || panel.sized_w > 0;
      })) {
    append(list, row_new(ui, row_icon(ui, "move"), "Panel layout",
                         "Put every panel back to its place and size",
                         [ui] {
                           for (Panel& panel : ui->panels) {
                             panel.moved_x = panel.moved_y = -1;
                             panel.sized_w = panel.sized_h = -1;
                           }
                           ui_refresh(ui, kSettings);
                           ui_layout(ui);
                           ui_save_state(ui);
                         },
                         nullptr, 68));
  }
  append(body, scroller_new(ui, kSettings, "", list), true);
}

// ---------------------------------------------------------------------------
// Ask AI.

void build_assistant(OverlayUi* ui, GtkWidget* body) {
  if (ui->ask_name.empty()) {
    append(body,
           hint_new(ui, "spark",
                    "Choose an AI in Tintcade under Settings, AI. A free Gemini key "
                    "or an Ollama on this computer is enough."),
           true);
    return;
  }
  const std::string& key = ui->keys[kAskKey].label;
  if (ui->ask_lines.empty() && !ui->ask_waiting) {
    append(body,
           hint_new(ui, "spark",
                    key.empty()
                        ? fill("Ask {0} about the game.", {ui->ask_name})
                        : fill("Ask {0} about the game. {1} takes a picture of it "
                               "along.",
                               {ui->ask_name, key})),
           true);
  } else {
    GtkWidget* column = box_new(true, ui->px(8));
    gtk_widget_set_margin_end(column, ui->px(12));  // For the scroll bar.
    for (const AskLine& line : ui->ask_lines) {
      GtkWidget* bubble = paragraph_new(raw(line.text), "bubble");
      set_class(bubble, "mine", line.mine);
      gtk_label_set_max_width_chars(GTK_LABEL(bubble), 48);
      gtk_widget_set_halign(bubble, line.mine ? GTK_ALIGN_END : GTK_ALIGN_START);
      append(column, bubble);
      if (!line.picture) continue;
      GtkWidget* note = label_new("With a picture of the game", "row-sub");
      gtk_widget_set_halign(note, GTK_ALIGN_END);
      append(column, note);
    }
    if (ui->ask_waiting) append(column, label_new("Thinking…", "row-sub"));
    append(body, scroller_new(ui, kAssistant, "ask", column), true);
  }
  if (!ui->ask_error.empty()) append(body, paragraph_new(ui->ask_error, "row-sub"));
  if (!ui->ask_picture.empty()) {
    GtkWidget* bar = box_new(false, ui->px(12));
    PictureOptions options;
    options.source = ui->ask_picture;
    options.width = ui->px(128);
    options.height = ui->px(72);
    options.radius = ui->px(12);
    options.icon = "picture";
    options.icon_size = ui->px(32);
    append(bar, picture_new(&ui->images, options));
    append(bar, label_new(fill("Goes to {0} with your question", {ui->ask_name}),
                          "row-sub"),
           true);
    append(bar, icon_button(ui, "close", "Without the picture", [ui] {
             ui_forget_picture(ui);
             ui_refresh(ui, kAssistant);
           }));
    append(body, bar);
  }

  GtkWidget* line = box_new(false, ui->px(4));
  GtkWidget* entry = gtk_entry_new();
  add_class(entry, "field");
  gtk_entry_set_width_chars(GTK_ENTRY(entry), 1);
  gtk_entry_set_max_length(GTK_ENTRY(entry), 2000);
  set_placeholder(entry, "Ask something");
  gtk_entry_set_text(GTK_ENTRY(entry), ui->ask_draft.c_str());
  gtk_editable_set_position(GTK_EDITABLE(entry), -1);
  g_signal_connect(entry, "changed",
                   G_CALLBACK(+[](GtkEditable* editable, gpointer data) {
                     static_cast<OverlayUi*>(data)->ask_draft =
                         gtk_entry_get_text(GTK_ENTRY(editable));
                   }),
                   ui);
  g_signal_connect(entry, "activate", G_CALLBACK(+[](GtkEntry*, gpointer data) {
                     // Sending builds the panel again, see the browser's entry.
                     g_idle_add(
                         [](gpointer data) -> gboolean {
                           ui_ask(static_cast<OverlayUi*>(data));
                           return G_SOURCE_REMOVE;
                         },
                         data);
                   }),
                   ui);
  append(line, entry, true);
  append(line, icon_button(ui, "camera", "Add a picture of the game",
                           [ui] { ui_ask_picture(ui); }, tint::kMuted, 44));
  if (!ui->ask_lines.empty()) {
    append(line, icon_button(ui, "delete", "Start over", [ui] {
             ui->ask_lines.clear();
             ui->ask_error.clear();
             ui->ask_waiting = false;
             ui_send(ui, "ask_clear", {});
             ui_refresh(ui, kAssistant);
           }, tint::kMuted, 44));
  }
  append(line, icon_button(ui, "send", "Send", [ui] { ui_ask(ui); }, tint::kPrimary,
                           44));
  append(body, line);
  g_object_set_data(G_OBJECT(body), "field", entry);
}

// ---------------------------------------------------------------------------
// Sound.

// A row with a slider that calls [changed] while it is moved.
GtkWidget* slider_row_new(OverlayUi* ui, GtkWidget* lead, const Words& title,
                          const Words& text, double value, double low,
                          double high, int width, std::function<void(int)> changed,
                          GtkWidget** slider) {
  *slider = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, low, high, 1);
  gtk_scale_set_draw_value(GTK_SCALE(*slider), FALSE);
  gtk_range_set_value(GTK_RANGE(*slider), value);
  gtk_widget_set_size_request(*slider, width, -1);
  gtk_widget_set_valign(*slider, GTK_ALIGN_CENTER);
  atk_object_set_name(gtk_widget_get_accessible(*slider), title.text.c_str());
  GtkWidget* row = row_new(ui, lead, title, text, nullptr, *slider, 60);
  g_object_set_data(G_OBJECT(*slider), "value",
                    g_object_get_data(G_OBJECT(row), "row-sub"));
  using Changed = std::function<void(int)>;
  g_signal_connect_data(
      *slider, "value-changed", G_CALLBACK(+[](GtkRange* range, gpointer data) {
        if (g_object_get_data(G_OBJECT(range), "reading") != nullptr) return;
        (*static_cast<Changed*>(data))(std::lround(gtk_range_get_value(range)));
      }),
      new Changed(std::move(changed)),
      [](gpointer data, GClosure*) { delete static_cast<Changed*>(data); },
      static_cast<GConnectFlags>(0));
  return row;
}

void set_slider(GtkWidget* slider, int value, const std::string& text) {
  g_object_set_data(G_OBJECT(slider), "reading", slider);
  gtk_range_set_value(GTK_RANGE(slider), value);
  g_object_set_data(G_OBJECT(slider), "reading", nullptr);
  gtk_label_set_text(GTK_LABEL(g_object_get_data(G_OBJECT(slider), "value")),
                     text.c_str());
}

std::string sound_text(int volume, bool muted) {
  return muted ? tr("Muted") : std::to_string(volume) + "%";
}

// Which programs there are, without how loud they are.
std::string sound_state(const SoundMixer& mixer) {
  std::string out = mixer.failed ? "failed" : mixer.known ? "known" : "";
  out += mixer.muted ? "m" : "";
  out += mixer.volume < 0 ? "-" : "";
  for (const AppSound& app : mixer.apps) out += "\n" + app.name + (app.muted ? "m" : "");
  return out;
}

void sound_changed(OverlayUi* ui) {
  if (!ui->panels[kSound].shown || ui->mixer == nullptr) return;
  const SoundMixer& mixer = *ui->mixer;
  if (sound_state(mixer) != ui->mixer_drawn) {
    ui_refresh(ui, kSound);
    return;
  }
  const auto show = [ui](const std::string& name, int volume, bool muted) {
    const auto found = ui->mixer_sliders.find(name);
    // Not while the user is moving it.
    if (found == ui->mixer_sliders.end() ||
        (gtk_widget_get_state_flags(found->second) & GTK_STATE_FLAG_ACTIVE) != 0) {
      return;
    }
    set_slider(found->second, volume, sound_text(volume, muted));
  };
  show("", mixer.volume, mixer.muted);
  for (const AppSound& app : mixer.apps) show(app.name, app.volume, app.muted);
}

void build_sound(OverlayUi* ui, GtkWidget* body) {
  ui->mixer_sliders.clear();
  if (!SoundMixer::installed()) {
    append(body, hint_new(ui, "volume",
                          "Install pactl to change the volume of every program here. "
                          "It comes with PulseAudio's tools."),
           true);
    return;
  }
  if (ui->mixer == nullptr) {
    ui->mixer = std::make_unique<SoundMixer>([ui] { sound_changed(ui); });
    ui->mixer->update();
  }
  const SoundMixer& mixer = *ui->mixer;
  ui->mixer_drawn = sound_state(mixer);
  if (!mixer.known) return;
  GtkWidget* list = list_new(ui);
  const int width = std::min<int>(ui->px(190), content_width(ui, kSound) * 0.45);
  const auto add = [&](const std::string& name, const Words& title, int volume,
                       bool muted) {
    GtkWidget* mute = icon_button(
        ui, "volume", muted ? "Turn the sound on" : "Mute",
        [ui, name, muted] { ui->mixer->set_muted(name, !muted); },
        muted ? tint::kTrack : tint::kPrimary, 36);
    GtkWidget* slider = nullptr;
    append(list, slider_row_new(
                     ui, mute, title, sound_text(volume, muted), volume, 0, 100, width,
                     [ui, name, muted](int value) {
                       ui->mixer->set_volume(name, value);
                       const auto found = ui->mixer_sliders.find(name);
                       if (found == ui->mixer_sliders.end()) return;
                       gtk_label_set_text(
                           GTK_LABEL(g_object_get_data(G_OBJECT(found->second),
                                                       "value")),
                           sound_text(value, muted).c_str());
                     },
                     &slider));
    ui->mixer_sliders[name] = slider;
  };
  if (mixer.volume >= 0) add("", "Everything", mixer.volume, mixer.muted);
  for (const AppSound& app : mixer.apps) {
    add(app.name, raw(app.name), app.volume, app.muted);
  }
  if (mixer.apps.empty()) {
    GtkWidget* none = paragraph_new(
        mixer.failed ? "The sound system did not answer."
                     : "Programs show up here while they play something.",
        "hint");
    set_margin(none, ui->px(12), ui->px(12), 0, ui->px(12));
    append(list, none);
  }
  append(body, scroller_new(ui, kSound, "", list), true);
}

// ---------------------------------------------------------------------------
// Performance helper.

void helper_changed(OverlayUi* ui) {
  if (!ui->panels[kHelper].shown || ui->helper == nullptr) return;
  std::string state;
  for (const Advice& advice : ui->helper->advice()) {
    state += advice.title + "\n" + advice.text + "\n";
  }
  if (state != ui->helper_drawn) ui_refresh(ui, kHelper);
}

void build_helper(OverlayUi* ui, GtkWidget* body) {
  if (ui->helper == nullptr) {
    ui->helper = std::make_unique<PerformanceHelper>([ui] { helper_changed(ui); });
  }
  GtkWidget* list = list_new(ui);
  ui->helper_drawn.clear();
  for (const Advice& advice : ui->helper->advice()) {
    ui->helper_drawn += advice.title + "\n" + advice.text + "\n";
    GtkWidget* line = box_new(false, 0);
    GtkWidget* icon = row_icon(ui, advice.icon);
    set_margin(icon, ui->px(14), ui->px(14), 0, ui->px(14));
    gtk_widget_set_valign(icon, GTK_ALIGN_START);
    append(line, icon);
    GtkWidget* copy = box_new(true, ui->px(2));
    set_margin(copy, ui->px(12), ui->px(14), ui->px(12), 0);
    append(copy, label_new(advice.title, "row-title"));
    append(copy, paragraph_new(advice.text, "row-sub"));
    append(line, copy, true);
    if (advice.power) {
      append(list, button_new("row", line, [ui] { ui->helper->toggle_power(); }));
      continue;
    }
    GtkWidget* row = box_new(false, 0);
    add_class(row, "row");
    append(row, line, true);
    append(list, row);
  }
  append(body, scroller_new(ui, kHelper, "", list), true);
}

// ---------------------------------------------------------------------------
// Crosshair.

void crosshair_changed(OverlayUi* ui) {
  if (ui->crosshair_preview != nullptr) gtk_widget_queue_draw(ui->crosshair_preview);
  ui_save_state(ui);
  // Pinned panels can be used while playing.
  if (!ui->is_open && ui->callbacks.pinned_changed != nullptr) {
    ui->callbacks.pinned_changed(ui->user_data);
  }
}

void build_crosshair(OverlayUi* ui, GtkWidget* body) {
  Crosshair& cross = ui->crosshair;
  ui->crosshair_preview = gtk_drawing_area_new();
  g_signal_connect(ui->crosshair_preview, "destroy",
                   G_CALLBACK(+[](GtkWidget* widget, gpointer data) {
                     auto* ui = static_cast<OverlayUi*>(data);
                     if (ui->crosshair_preview == widget) {
                       ui->crosshair_preview = nullptr;
                     }
                   }),
                   ui);
  gtk_widget_set_size_request(ui->crosshair_preview, -1, ui->px(120));
  // Half dark and half bright, as games are.
  g_signal_connect(ui->crosshair_preview, "draw",
                   G_CALLBACK(+[](GtkWidget* widget, cairo_t* cr, gpointer data) {
                     auto* ui = static_cast<OverlayUi*>(data);
                     const int w = gtk_widget_get_allocated_width(widget);
                     const int h = gtk_widget_get_allocated_height(widget);
                     rounded_rect_path(cr, 0, 0, w, h, ui->px(16));
                     cairo_clip(cr);
                     set_color(cr, 0x2B2F36);
                     cairo_paint(cr);
                     cairo_rectangle(cr, w / 2, 0, w, h);
                     set_color(cr, 0xB9C2C9);
                     cairo_fill(cr);
                     ui->crosshair.draw(cr, w / 2, h / 2);
                     return TRUE;
                   }),
                   ui);
  append(body, ui->crosshair_preview);
  GtkWidget* list = list_new(ui);
  const auto row = [&](const char* icon, const char* title, const std::string& text,
                       std::function<void()> change) {
    append(list, row_new(ui, row_icon(ui, icon), title, text, [ui, change] {
             change();
             crosshair_changed(ui);
             ui_refresh(ui, kCrosshair);
           }));
  };
  const std::string& key = ui->keys[kCrosshairKey].label;
  row("crosshair", "Show while playing",
      tr(cross.on ? "On" : "Off") + (key.empty() ? "" : " · " + key),
      [ui] { ui->crosshair.on = !ui->crosshair.on; });
  row("tune", "Shape", kCrosshairShapes[cross.shape], [ui] {
    ui->crosshair.shape = (ui->crosshair.shape + 1) % G_N_ELEMENTS(kCrosshairShapes);
  });
  row("opacity", "Colour", kCrosshairColors[cross.color].name, [ui] {
    ui->crosshair.color = (ui->crosshair.color + 1) % G_N_ELEMENTS(kCrosshairColors);
  });
  const int width = std::min<int>(ui->px(190), content_width(ui, kCrosshair) * 0.45);
  const auto slide = [&](const char* icon, const char* title, int Crosshair::*value,
                         int low, int high) {
    GtkWidget* slider = nullptr;
    auto* place = new GtkWidget*(nullptr);
    GtkWidget* line = slider_row_new(
        ui, row_icon(ui, icon), title, std::to_string(cross.*value) + " px",
        cross.*value, low, high, width,
        [ui, value, place](int changed) {
          ui->crosshair.*value = changed;
          gtk_label_set_text(
              GTK_LABEL(g_object_get_data(G_OBJECT(*place), "value")),
              (std::to_string(changed) + " px").c_str());
          crosshair_changed(ui);
        },
        &slider);
    *place = slider;
    g_object_set_data_full(G_OBJECT(line), "place", place, [](gpointer data) {
      delete static_cast<GtkWidget**>(data);
    });
    append(list, line);
  };
  if (cross.shape != 2) slide("move", "Size", &Crosshair::size, 2, 40);
  slide("fold", "Thickness", &Crosshair::thickness, 1, 10);
  if (cross.shape <= 1) slide("unfold", "Gap", &Crosshair::gap, 0, 30);
  row("check_box_blank", "Dark outline", cross.outline ? "On" : "Off",
      [ui] { ui->crosshair.outline = !ui->crosshair.outline; });
  append(body, scroller_new(ui, kCrosshair, "", list), true);
}

// ---------------------------------------------------------------------------
// Programs.

void filter_programs(OverlayUi* ui, GtkWidget* list) {
  const std::string wanted = fold_case(trim_copy(ui->program_filter));
  GList* rows = gtk_container_get_children(GTK_CONTAINER(list));
  for (GList* item = rows; item != nullptr; item = item->next) {
    const auto* name =
        static_cast<const char*>(g_object_get_data(G_OBJECT(item->data), "name"));
    gtk_widget_set_visible(GTK_WIDGET(item->data),
                           std::string(name).find(wanted) != std::string::npos);
  }
  g_list_free(rows);
}

// Only loaded once it scrolls into view; there can be hundreds.
GtkWidget* program_icon_new(OverlayUi* ui, const std::string& id) {
  struct Icon {
    std::string id;
    bool tried = false;
    GdkPixbuf* pixbuf = nullptr;
    ~Icon() {
      if (pixbuf != nullptr) g_object_unref(pixbuf);
    }
  };
  GtkWidget* area = gtk_drawing_area_new();
  gtk_widget_set_size_request(area, ui->px(32), ui->px(32));
  gtk_widget_set_valign(area, GTK_ALIGN_CENTER);
  g_signal_connect_data(
      area, "draw", G_CALLBACK(+[](GtkWidget* widget, cairo_t* cr, gpointer data) {
        auto* icon = static_cast<Icon*>(data);
        const int size = gtk_widget_get_allocated_width(widget);
        if (!icon->tried) {
          icon->tried = true;
          icon->pixbuf = program_icon(icon->id, size);
        }
        if (icon->pixbuf == nullptr) {
          draw_icon(cr, "open", size * 0.125, size * 0.125, size * 0.75,
                    tint::kPrimary);
          return TRUE;
        }
        gdk_cairo_set_source_pixbuf(cr, icon->pixbuf, 0, 0);
        cairo_paint(cr);
        return TRUE;
      }),
      new Icon{id}, [](gpointer data, GClosure*) { delete static_cast<Icon*>(data); },
      static_cast<GConnectFlags>(0));
  return area;
}

void build_programs(OverlayUi* ui, GtkWidget* body) {
  GtkWidget* list = list_new(ui);
  GtkWidget* entry = gtk_entry_new();
  add_class(entry, "field");
  gtk_entry_set_width_chars(GTK_ENTRY(entry), 1);
  set_placeholder(entry, "Search programs");
  gtk_entry_set_text(GTK_ENTRY(entry), ui->program_filter.c_str());
  g_object_set_data(G_OBJECT(entry), "list", list);
  g_signal_connect(entry, "changed",
                   G_CALLBACK(+[](GtkEditable* editable, gpointer data) {
                     auto* ui = static_cast<OverlayUi*>(data);
                     ui->program_filter = gtk_entry_get_text(GTK_ENTRY(editable));
                     filter_programs(ui, GTK_WIDGET(g_object_get_data(
                                             G_OBJECT(editable), "list")));
                   }),
                   ui);
  g_object_set_data(G_OBJECT(body), "field", entry);
  gtk_widget_set_margin_bottom(entry, ui->px(8));
  append(body, entry);
  for (const ProgramInfo& program : installed_programs()) {
    const std::string id = program.id;
    GtkWidget* row = row_new(ui, program_icon_new(ui, id), raw(program.name),
                             raw(program.about),
                             [ui, id] { ui_add_program(ui, id); });
    g_object_set_data_full(
        G_OBJECT(row), "name",
        g_strdup(fold_case(program.name + " " + program.about).c_str()), g_free);
    gtk_widget_show_all(row);
    gtk_widget_set_no_show_all(row, TRUE);
    append(list, row);
  }
  filter_programs(ui, list);
  append(body, scroller_new(ui, kPrograms, "", list), true);
}

// What is behind the window of a program while it has none.
void build_program(OverlayUi* ui, GtkWidget* body, int slot) {
  if (ui->host == nullptr) return;
  const std::string& name = ui->programs[slot].name;
  const auto open = [ui, slot] { ui_open_program(ui, slot); };
  GtkWidget* hint = nullptr;
  switch (ui->host->state(slot)) {
    case ProgramState::shown:
      return;
    case ProgramState::opening:
      hint = hint_new(ui, "open", fill("Opening {0}…", {name}));
      break;
    case ProgramState::off:
      hint = hint_new(ui, "open", fill("{0} is not open.", {name}), "Open", open);
      break;
    case ProgramState::hidden:
      hint = hint_new(ui, "open", fill("{0} closed its window but still runs.", {name}),
                      "Show it", open);
      break;
    case ProgramState::failed:
      hint = hint_new(ui, "open", fill("{0} did not open a window here.", {name}), "Try again",
                      open);
      break;
    case ProgramState::elsewhere:
      hint = hint_new(ui, "open",
                      fill("{0} is open on the desktop, but did not come to the front.",
                           {name}),
                      "Try again", open);
      break;
  }
  append(body, hint, true);
}

}  // namespace

void panel_build(OverlayUi* ui, PanelId id) {
  GtkWidget* body = ui->panels[id].body;
  if (body == nullptr) return;
  if (id == kNotes) ui_save_note(ui);
  // Answers arrive while the user is typing in a search field.
  GtkWidget* window = gtk_widget_get_toplevel(body);
  GtkWidget* focus =
      GTK_IS_WINDOW(window) ? gtk_window_get_focus(GTK_WINDOW(window)) : nullptr;
  int cursor = -1;
  if (focus != nullptr && focus == g_object_get_data(G_OBJECT(body), "field")) {
    cursor = gtk_editable_get_position(GTK_EDITABLE(focus));
  }
  g_object_set_data(G_OBJECT(body), "field", nullptr);
  clear_container(body);
  switch (id) {
    case kOverview:
      build_overview(ui, body);
      break;
    case kAchievements:
      build_achievements(ui, body);
      break;
    case kBrowser:
      build_browser(ui, body);
      break;
    case kNotes:
      build_notes(ui, body);
      break;
    case kPerformance:
      build_performance(ui, body);
      break;
    case kFriends:
      build_friends(ui, body);
      break;
    case kDiscussions:
      build_discussions(ui, body);
      break;
    case kController:
      build_controller(ui, body);
      break;
    case kScreenshots:
      build_screenshots(ui, body);
      break;
    case kMusic:
      build_music(ui, body);
      break;
    case kWorkshop:
      build_workshop(ui, body);
      break;
    case kSettings:
      build_settings(ui, body);
      break;
    case kAssistant:
      build_assistant(ui, body);
      break;
    case kSound:
      build_sound(ui, body);
      break;
    case kHelper:
      build_helper(ui, body);
      break;
    case kProfile:
      build_profile(ui, body);
      break;
    case kCrosshair:
      build_crosshair(ui, body);
      break;
    case kPrograms:
      build_programs(ui, body);
      break;
    default:
      build_program(ui, body, id - kFirstProgram);
      break;
  }
  gtk_widget_show_all(body);
  auto* field = static_cast<GtkWidget*>(g_object_get_data(G_OBJECT(body), "field"));
  if (cursor >= 0 && field != nullptr) {
    gtk_entry_grab_focus_without_selecting(GTK_ENTRY(field));
    gtk_editable_set_position(GTK_EDITABLE(field), cursor);
  }
}

void panel_tick(OverlayUi* ui, PanelId id) {
  if (!ui->panels[id].shown) return;
  switch (id) {
    case kPerformance:
      ui_refresh(ui, id);
      break;
    case kScreenshots:
      if (ui->timeline != nullptr) gtk_widget_queue_draw(ui->timeline);
      break;
    case kController:
      if (ui->controller.update()) ui_refresh(ui, id);
      break;
    case kMusic:
      ui->player->update();
      break;
    case kSound:
      if (ui->mixer != nullptr) ui->mixer->update();
      break;
    case kHelper: {
      if (ui->helper == nullptr) break;
      double refresh = 0;
      if (GdkWindow* window = gtk_widget_get_window(ui->root)) {
        refresh = gdk_monitor_get_refresh_rate(gdk_display_get_monitor_at_window(
                      gdk_window_get_display(window), window)) /
                  1000.0;
      }
      ui->helper->sample(ui->system, ui->fps, refresh);
      helper_changed(ui);
      break;
    }
    default:
      break;
  }
}

void panel_player_changed(OverlayUi* ui) {
  if (!ui->panels[kMusic].shown) return;
  const MediaPlayer& player = *ui->player;
  std::string state;
  if (player.available) {
    state = player.player + "\n" + player.title + "\n" + player.artist + "\n" +
            player.art + "\n" + std::to_string(player.length) +
            (player.playing ? "p" : "") + (player.can_next ? "n" : "") +
            (player.can_previous ? "b" : "") + (player.volume >= 0 ? "v" : "");
  }
  // Only the position changes from second to second.
  if (state != ui->player_drawn) {
    ui->player_drawn = state;
    ui_refresh(ui, kMusic);
    return;
  }
  if (ui->player_progress != nullptr) gtk_widget_queue_draw(ui->player_progress);
  // Not while the user is moving it.
  if (ui->player_volume != nullptr &&
      (gtk_widget_get_state_flags(ui->player_volume) & GTK_STATE_FLAG_ACTIVE) == 0) {
    gtk_range_set_value(GTK_RANGE(ui->player_volume), player.volume);
  }
}
