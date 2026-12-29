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

using Click = std::function<void()>;

// ---------------------------------------------------------------------------
// Building blocks.

GtkWidget* icon_button(OverlayUi* ui, const char* icon, const char* label,
                       Click clicked, guint32 rgb = tint::kMuted, int size = 32) {
  GtkWidget* button =
      button_new("icon-button", icon_new(icon, ui->px(size * 0.625), rgb),
                 std::move(clicked));
  gtk_widget_set_size_request(button, ui->px(size), ui->px(size));
  gtk_widget_set_valign(button, GTK_ALIGN_CENTER);
  gtk_widget_set_tooltip_text(button, label);
  atk_object_set_name(gtk_widget_get_accessible(button), label);
  return button;
}

GtkWidget* row_icon(OverlayUi* ui, const char* icon) {
  return icon_new(icon, ui->px(24), tint::kPrimary);
}

GtkWidget* row_picture(OverlayUi* ui, const std::string& source, const char* icon,
                       bool circle, int size = 32) {
  PictureOptions options;
  options.source = source;
  options.width = options.height = ui->px(size);
  options.radius = circle ? options.width / 2.0 : ui->px(8);
  options.icon = icon;
  options.icon_size = ui->px(24);
  options.background = 0x36343B;
  options.foreground = tint::kPrimary;
  return picture_new(&ui->images, options);
}

// The rounded entry every list is made of.
GtkWidget* row_new(OverlayUi* ui, GtkWidget* lead, const std::string& title,
                   const std::string& text, Click clicked = nullptr,
                   GtkWidget* trail = nullptr, int height = 56) {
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
GtkWidget* hint_new(OverlayUi* ui, const char* icon, const std::string& text,
                    const char* action = nullptr, Click clicked = nullptr) {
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
        button_new("tonal", gtk_label_new(action), std::move(clicked));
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

std::string date_text(gint64 seconds, const char* format = "%-d %B %Y") {
  if (seconds <= 0) return "";
  GDateTime* date = g_date_time_new_from_unix_local(seconds);
  if (date == nullptr) return "";
  gchar* text = g_date_time_format(date, format);
  std::string out = text;
  g_free(text);
  g_date_time_unref(date);
  return out;
}

std::string plural(size_t count, const char* one, const char* many) {
  return std::to_string(count) + " " + (count == 1 ? one : many);
}

void open_file(OverlayUi* ui, const std::string& path) {
  gchar* uri = g_filename_to_uri(path.c_str(), nullptr, nullptr);
  GError* error = nullptr;
  if (uri == nullptr || !g_app_info_launch_default_for_uri(uri, nullptr, &error)) {
    ui_notice(ui, "Could not open the file.", "");
  }
  g_clear_error(&error);
  g_free(uri);
}

// A few choices next to each other, one of which is active.
GtkWidget* choices_new(OverlayUi* ui, const std::vector<std::string>& names,
                       int active, std::function<void(int)> chosen) {
  GtkWidget* line = box_new(false, ui->px(6));
  for (size_t i = 0; i < names.size(); ++i) {
    GtkWidget* button = button_new("choice", gtk_label_new(names[i].c_str()),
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
  add(paragraph_new(article.title, "article-title"));
  if (!article.author.empty()) add(label_new(article.author, "row-sub"));
  for (const Block& block : article.blocks) {
    if (block.type == "img") {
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
      append(line, paragraph_new(block.text, "article-text"), true);
      add(line);
    } else {
      add(paragraph_new(block.text, block.type == "h"    ? "article-heading"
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
                          [ui, url] { ui_open_url(ui, url); }),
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
                            *article = Article();
                            ui_refresh(ui, id);
                          },
                          tint::kMuted, 40));
  const std::string url = article->url;
  gtk_box_pack_end(GTK_BOX(bar),
                   icon_button(ui, "open", "Open in browser",
                               [ui, url] { ui_open_url(ui, url); },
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
      text += std::to_string(next.progress) + " of " + std::to_string(next.goal);
    }
    append(list, row_new(ui, row_icon(ui, "trophy"), "Next: " + next.title, text,
                         [ui] { ui_reveal(ui, kAchievements); }));
  } else if (game.total > 0 && game.unlocked >= game.total) {
    append(list, row_new(ui, row_icon(ui, "trophy"), "All achievements unlocked",
                         plural(game.total, "achievement", "achievements"),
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
    ui_show_profile(ui, "");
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
                       : plural(playing_count, "friend playing", "friends playing"),
                   playing_count > 0 ? playing
                                     : std::to_string(online) + " online",
                   show_friends));
  }

  if (!ui->news.items.empty()) {
    const WebItem news = ui->news.items[0];
    append(list, row_new(ui, row_icon(ui, "newspaper"), "News", news.title,
                         [ui, news] {
                           ui->browser_guides = false;
                           ui_open_article(ui, &ui->page, news.url, "News");
                           ui_reveal(ui, kBrowser);
                         }));
  }
  const std::string seconds =
      std::to_string(ui->recorder->active() ? ui->recorder->seconds
                                            : ui->clip_seconds) +
      " seconds";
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
    append(list, row_new(ui, dot, "Recording", "Needs gpu-screen-recorder"));
  } else {
    append(list, row_new(ui, dot, "Recording",
                         ui->recorder->active() ? "Save last " + seconds
                                                : "Off, press to keep the last " +
                                                      seconds,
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
      std::to_string(unlocked) + " of " + std::to_string(game.total), "big");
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
    std::string text = item->unlocked ? "Unlocked" : "Locked";
    if (item->unlocked && item->unlocked_at > 0) {
      text += " " + date_text(item->unlocked_at);
    }
    if (!item->unlocked && item->goal > 0) {
      text = std::to_string(item->progress) + " of " + std::to_string(item->goal);
    }
    if (!item->description.empty()) text += " · " + item->description;
    GtkWidget* rate = nullptr;
    std::string tip = item->description;
    if (item->rate >= 0) {
      gchar* number = g_strdup_printf(item->rate < 10 ? "%.1f%%" : "%.0f%%", item->rate);
      rate = label_new(number, "row-sub");
      gtk_label_set_ellipsize(GTK_LABEL(rate), PANGO_ELLIPSIZE_NONE);
      gtk_widget_set_margin_start(rate, ui->px(10));
      tip += (tip.empty() ? "" : "\n") + std::string(number) + " of players have it";
      g_free(number);
    }
    GtkWidget* row = row_new(
        ui, row_picture(ui, item->icon, item->unlocked ? "trophy" : "lock", false),
        item->title, text, nullptr, rate);
    gtk_widget_set_tooltip_text(row, tip.c_str());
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
    ui->browser_draft = text;
    ui_load(ui, &ui->guides, "guides", text);
    ui_refresh(ui, kBrowser);
    ui_update_dock(ui);
    return;
  }
  std::string url = scheme ? text : "https://" + text;
  if (url.compare(0, 7, "http://") == 0) url.insert(4, "s");
  const bool readable =
      url.compare(0, 27, "https://steamcommunity.com/") == 0 &&
      (url.find("/filedetails/") != std::string::npos ||
       url.find("/discussions/") != std::string::npos);
  if (readable) {
    ui->browser_draft.clear();
    ui_open_article(ui, &ui->page, url, "Steam");
  } else {
    ui_open_url(ui, url);
  }
}

GtkWidget* guide_row(OverlayUi* ui, const WebItem& guide) {
  std::string text = guide.author.empty() ? "" : "By " + guide.author;
  if (!guide.text.empty()) text += (text.empty() ? "" : " · ") + guide.text;
  return row_new(ui, row_picture(ui, guide.image, "map", false, 40), guide.title,
                 text,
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
    GtkWidget* title = label_new(guide.title, "article-title");
    set_margin(title, ui->px(8), ui->px(8), 0, ui->px(8));
    append(card, title);
    GtkWidget* text = paragraph_new(guide.text, "article-text");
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
    append(list, row_new(ui, row_icon(ui, "newspaper"), news.title,
                         date_text(news.number), [ui, news] {
                           ui_open_article(ui, &ui->page, news.url, "News");
                         }));
  }
  const std::string app = std::to_string(ui->game.appid);
  const std::array<std::array<std::string, 2>, 3> links = {{
      {"Store page", "https://store.steampowered.com/app/" + app + "/"},
      {"Community hub", "https://steamcommunity.com/app/" + app + "/"},
      {"Support", "https://help.steampowered.com/en/wizard/HelpWithGame/?appid=" +
                      app},
  }};
  for (const auto& link : links) {
    const std::string url = link[1];
    append(list, row_new(ui, row_icon(ui, "globe"), link[0],
                         "Opens in your browser", [ui, url] { ui_open_url(ui, url); },
                         icon_new("open", ui->px(18), tint::kMuted)));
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
                            [ui] {
                              ui->page = Article();
                              ui_refresh(ui, kBrowser);
                            },
                            tint::kMuted, 40));
  }
  GtkWidget* entry = gtk_entry_new();
  add_class(entry, "field");
  gtk_entry_set_width_chars(GTK_ENTRY(entry), 1);
  std::string placeholder = "Search guides or enter an address";
  if (reading) {
    placeholder = ui->page.kind;
    if (!ui->page.title.empty()) placeholder += ": " + ui->page.title;
  }
  gtk_entry_set_placeholder_text(GTK_ENTRY(entry), placeholder.c_str());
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
                            [ui, url] { ui_open_url(ui, url); }, tint::kMuted, 40));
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
    if (value.compare(0, 4, "![](") == 0) value = "Picture";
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
  return {title.empty() ? "Untitled note" : title, text};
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
           row_new(ui, row_icon(ui, "edit_note"), summary.first,
                   asked ? "Press again to delete" : summary.second,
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
    GtkWidget* title = label_new("From Steam: " + note.first, "article-by");
    gtk_widget_set_margin_top(title, ui->px(10));
    append(column, title);
    GtkWidget* text = paragraph_new(note.second, "article-text");
    gtk_label_set_selectable(GTK_LABEL(text), TRUE);
    append(column, text);
  }
  append(body, scroller_new(ui, kNotes, "", column), true);
  if (ui->panels[kNotes].pinned) {
    GtkWidget* footer = label_new(
        "Pinned · opacity " + std::to_string(std::lround(ui->opacity * 100)) + "%",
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
    values.push_back({std::string(ui->system.temperature_of) + " TEMP",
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

std::string friend_status(const FriendData& person) {
  if (person.group) return "Steam group";
  if (!person.status.empty()) return person.status;
  if (person.state == "ingame") {
    return person.game.empty() ? "Playing a game" : "Playing " + person.game;
  }
  if (person.state == "online") return "Online";
  if (person.state == "offline") return "Offline";
  return "Steam friend";
}

int friend_order(const FriendData& person, const std::string& game) {
  if (person.group) return 5;
  if (person.state == "ingame") return person.game == game ? 0 : 1;
  if (person.state == "online") return 2;
  return person.state.empty() ? 3 : 4;
}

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

constexpr char kAddFriendUrl[] = "https://steamcommunity.com/my/friends/add";

const FriendData* find_in(const std::vector<FriendData>& list, const std::string& id) {
  for (const FriendData& person : list) {
    if (person.id == id) return &person;
  }
  return nullptr;
}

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
                     [ui, id] { ui_show_profile(ui, id); }});
    const std::string url = std::string("https://steamcommunity.com/") +
                            (group ? "gid/" : "profiles/") + id;
    items.push_back({"open", "Open in browser", [ui, url] { ui_open_url(ui, url); }});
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
    append(line, label_new(name + " · " + std::to_string(count), "group-name"), true);
    append(line, icon_new(folded ? "fold" : "unfold", ui->px(20), tint::kMuted));
    append(ui->friend_list, button_new("group", line, [ui, key] {
             if (ui->folded.erase(key) == 0) ui->folded.insert(key);
             ui_save_state(ui);
             ui_refresh(ui, kFriends);
           }));
    return !folded;
  };
  const auto link = [ui](const char* icon, const char* title, const char* text,
                         const char* url) {
    append(ui->friend_list,
           row_new(ui, row_icon(ui, icon), title, text,
                   [ui, url] { ui_open_url(ui, url); },
                   icon_new("open", ui->px(20), tint::kMuted)));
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
        row_new(ui, row_picture(ui, person.avatar, "account", true), person.name,
                friend_status(person),
                [ui, id, chat] {
                  chat || ui->unread.count(id) != 0 ? message_friend(ui, id)
                                                    : ui_show_profile(ui, id);
                },
                chat ? unread(id) : nullptr);
    connect_friend_menu(ui, row, id);
    append(ui->friend_list, row);
  };
  if (query.empty() && !ui->requests.empty() &&
      heading("Friend requests", "Friend requests", ui->requests.size())) {
    for (const FriendData& person : ui->requests) {
      const std::string id = person.id;
      GtkWidget* line = box_new(false, ui->px(4));
      GtkWidget* row =
          row_new(ui, row_picture(ui, person.avatar, "account", true), person.name,
                  friend_status(person), [ui, id] { ui_show_profile(ui, id); });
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
      "Playing " + ui->game.name, "In other games", "Online", "Friends", "Offline",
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
            ? "On Steam's page, in your browser"
            : plural(ui->requests_sent, "request", "requests") + " not answered yet";
    link("add", "Add a friend", sent.c_str(), kAddFriendUrl);
  }
  gtk_widget_show_all(ui->friend_list);
}

void build_profile(OverlayUi* ui, GtkWidget* body) {
  const std::string id = ui->profile_id;
  const FriendData* person = ui_find_friend(ui, id);
  const bool group = person != nullptr && person->group;
  const bool request = find_in(ui->requests, id) != nullptr;
  const FriendData* known = person;
  if (known == nullptr) known = find_in(request ? ui->requests : ui->recent, id);
  ProfileData profile;
  const auto loaded = ui->profiles.find(id);
  if (loaded != ui->profiles.end()) {
    profile = loaded->second;
  } else if (id == ui->user.id) {
    profile = ui->user;
  } else if (known != nullptr) {
    profile.name = known->name;
    profile.avatar = known->avatar;
  }
  // Newer than what the profile page said.
  if (person != nullptr && !group && !person->status.empty()) {
    profile.status = person->status;
  } else if (known != nullptr && profile.status.empty()) {
    profile.status = friend_status(*known);
  }
  if (known != nullptr && known->level > 0) {
    profile.status += " · Level " + std::to_string(known->level);
  }
  if (profile.name.empty()) profile.name = "Steam profile";
  if (profile.url.empty()) {
    profile.url = std::string("https://steamcommunity.com/") +
                  (group ? "gid/" : "profiles/") + id;
  }

  GtkWidget* bar = box_new(false, ui->px(8));
  append(bar, icon_button(ui, "back", "All friends",
                          [ui] { ui_show_profile(ui, ""); }, tint::kMuted, 40));
  const std::string url = profile.url;
  gtk_box_pack_end(GTK_BOX(bar),
                   icon_button(ui, "open", "Open in browser",
                               [ui, url] { ui_open_url(ui, url); }, tint::kMuted, 40),
                   FALSE, FALSE, 0);
  append(body, bar);

  GtkWidget* column = box_new(true, ui->px(8));
  PictureOptions options;
  options.source = profile.avatar;
  options.width = options.height = ui->px(112);
  options.radius = ui->px(56);
  options.initials = initials_for(profile.name);
  append(column, picture_new(&ui->images, options));
  for (const auto& line : {std::make_pair(profile.name, "article-title"),
                           std::make_pair(ui->profile_loading ? "Loading…"
                                                              : profile.status,
                                          "hint")}) {
    GtkWidget* label = paragraph_new(line.first, line.second);
    gtk_label_set_justify(GTK_LABEL(label), GTK_JUSTIFY_CENTER);
    gtk_label_set_xalign(GTK_LABEL(label), 0.5);
    append(column, label);
  }
  if (ui->profile_failed) {
    GtkWidget* label =
        paragraph_new("Steam did not answer, so this can be out of date.", "row-sub");
    gtk_label_set_justify(GTK_LABEL(label), GTK_JUSTIFY_CENTER);
    gtk_label_set_xalign(GTK_LABEL(label), 0.5);
    append(column, label);
  }
  if (!profile.summary.empty()) {
    GtkWidget* summary = paragraph_new(profile.summary, "article-text");
    set_margin(summary, ui->px(8), ui->px(4), 0, ui->px(4));
    append(column, summary);
  }
  append(body, scroller_new(ui, kFriends, id, column), true);

  if (person == nullptr && id != ui->user.id) {
    append(body, button_new("tonal",
                            gtk_label_new(request ? "Accept request" : "Add as friend"),
                            [ui, id] { answer_friend(ui, id, true); }));
    if (request) {
      append(body, button_new("tonal", gtk_label_new("Ignore request"),
                              [ui, id] { answer_friend(ui, id, false); }));
    }
  }
  if (person != nullptr && !group) {
    if (person->can_join) {
      append(body, button_new("tonal", gtk_label_new("Join game"), [ui, id] {
               ui_send(ui, "join_friend", {{"id", id}});
             }));
    }
    if (ui->can_invite) {
      append(body, button_new("tonal", gtk_label_new("Invite to game"), [ui, id] {
               ui_send(ui, "invite", {{"id", id}});
             }));
    }
    GtkWidget* line = box_new(false, 0);
    append(line, label_new("Message " + profile.name, "message-text"), true);
    append(line, icon_new("send", ui->px(24), tint::kPrimary));
    GtkWidget* message =
        button_new("field", line, [ui, id] { message_friend(ui, id); });
    add_class(message, "message");
    if (!ui->chat) gtk_widget_set_tooltip_text(message, "Opens the chat in Steam");
    append(body, message);
  }
}

std::string chat_time(gint64 time) {
  if (time <= 0) return "Sending…";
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
    gtk_widget_set_tooltip_text(button, name.c_str());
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
    options.source = economy_url("stickerstatic", line.sticker);
    options.width = options.height = ui->px(128);
    options.radius = ui->px(12);
    options.contain = true;
    options.background = tint::kTrack;
    GtkWidget* sticker = picture_new(&ui->images, options);
    atk_object_set_name(gtk_widget_get_accessible(sticker),
                        ("Sticker: " + line.sticker).c_str());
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
                    : ui->can_invite ? "Messages from now on show up here"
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
      GtkWidget* time = label_new(chat_time(line.time), "row-sub");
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
          button_new("tonal", gtk_label_new("Join game"),
                     [ui, invite] { ui_send(ui, "join", {{"invite", invite}}); });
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
  } else if (!ui->chat_stickers && !ui->can_invite) {
    append(body, paragraph_new("Replies cannot be shown in this game.", "row-sub"));
  }
}

void build_chat(OverlayUi* ui, GtkWidget* body) {
  const std::string id = ui->chat_id;
  const FriendData* person = ui_find_friend(ui, id);
  const std::string name = person != nullptr ? person->name : "Steam friend";

  GtkWidget* bar = box_new(false, ui->px(8));
  append(bar, icon_button(ui, "back", "Profile",
                          [ui] { ui_show_chat(ui, ""); }, tint::kMuted, 40));
  GtkWidget* title = label_new(name, "row-title");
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
  gtk_entry_set_placeholder_text(GTK_ENTRY(entry), ("Message " + name).c_str());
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

void build_friends(OverlayUi* ui, GtkWidget* body) {
  ui->friend_list = nullptr;
  if (!ui->chat_id.empty()) {
    build_chat(ui, body);
    return;
  }
  if (!ui->profile_id.empty()) {
    build_profile(ui, body);
    return;
  }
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
    gtk_entry_set_placeholder_text(GTK_ENTRY(entry), "Search friends and groups");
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
    std::string text = plural(topic.number, "reply", "replies");
    if (!topic.author.empty()) text += " · " + topic.author;
    if (topic.flag) text = "Pinned · " + text;
    append(list, row_new(ui, row_icon(ui, "chat"), topic.title, text,
                         [ui, topic] {
                           ui_open_article(ui, &ui->topic, topic.url, "Discussion");
                         }));
  }
  const std::string url = "https://steamcommunity.com/app/" +
                          std::to_string(ui->game.appid) + "/discussions/";
  GtkWidget* start = row_new(ui, row_icon(ui, "add"), "Start a discussion",
                             "Ask the community, in your browser",
                             [ui, url] { ui_open_url(ui, url); },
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
    append(list, row_new(ui, row_icon(ui, "extension"), item.title,
                         item.flag ? "Subscribed" : "Not subscribed",
                         [ui, item] { ui_open_url(ui, item.url); },
                         icon_new("open", ui->px(18), tint::kMuted)));
  }
  const std::string url = "https://steamcommunity.com/app/" +
                          std::to_string(ui->game.appid) + "/workshop/";
  append(body, scroller_new(ui, kWorkshop, "", list), true);
  append(body, row_new(ui, row_icon(ui, "search"), "Browse the Workshop",
                       "Mods and items, in your browser",
                       [ui, url] { ui_open_url(ui, url); },
                       icon_new("open", ui->px(18), tint::kMuted)));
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
        ui->recorder->seconds,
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
  append(bar, label_new(date_text(shot.created, "%-d %B %Y, %H:%M"), "section"),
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
                          "Screenshots of this game and clips you save show up here." +
                              (key.empty() ? "" : " Press " + key +
                                                      " while playing to take one.")),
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
          (clip ? "Clip, " : "Screenshot, ") + date_text(shot.created, "%-d %B %H:%M");
      gtk_widget_set_tooltip_text(tile, label.c_str());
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
  gtk_widget_set_tooltip_text(
      ui->timeline, "This session, with your screenshots, clips and achievements");
  g_signal_connect(ui->timeline, "draw", G_CALLBACK(on_timeline_draw), ui);
  append(body, ui->timeline);

  GtkWidget* actions = box_new(false, ui->px(12));
  const std::string seconds = std::to_string(
      ui->recorder->active() ? ui->recorder->seconds : ui->clip_seconds);
  if (!Recorder::installed()) {
    append(actions,
           label_new("Install gpu-screen-recorder to save clips", "hint"), true);
  } else {
    const bool active = ui->recorder->active();
    append(actions, button_new("filled", gtk_label_new(active ? "Save clip"
                                                              : "Start recording"),
                               [ui] { ui_record(ui); }));
    if (active) {
      append(actions, button_new("tonal", gtk_label_new("Stop"),
                                 [ui] { ui->recorder->stop(); }));
    }
    append(actions,
           label_new(active ? "Saves the last " + seconds + " seconds"
                            : "Keeps the last " + seconds + " seconds until you save",
                     "row-sub"),
           true);
  }
  GtkWidget* camera = icon_button(ui, "camera", "Take a screenshot",
                                  [ui] { ui_screenshot(ui); }, tint::kText, 48);
  const std::string& key = ui->keys[kScreenshotKey].label;
  if (!key.empty()) {
    gtk_widget_set_tooltip_text(camera, ("Take a screenshot (" + key + ")").c_str());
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
  append(column, label_new(player.title, "track-title"));
  append(column, label_new(player.artist.empty() ? player.player
                                                 : player.artist + " · " +
                                                       player.player,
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
    atk_object_set_name(gtk_widget_get_accessible(slider), "Volume");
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
                           ui->controller.last_button.c_str());
      }
    });
    append(list,
           row_new(ui, row_icon(ui, "gamepad"), controller.name,
                   controller.battery >= 0
                       ? "Battery " + std::to_string(controller.battery) + "%"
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
  std::string text = corner;
  std::replace(text.begin(), text.end(), '-', ' ');
  if (!text.empty()) text[0] = g_ascii_toupper(text[0]);
  return text;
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
  atk_object_set_name(gtk_widget_get_accessible(slider), "Pinned opacity");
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
                     : corner_text(ui->performance_corner) + " while playing",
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
  for (int id = 0; id < kKeyCount; ++id) {
    const std::string& label = ui->keys[id].label;
    append(list, row_new(ui, row_icon(ui, id == kClipKey ? "video" : "camera"),
                         id == kClipKey ? "Clip shortcut" : "Screenshot shortcut",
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
  append(list, row_new(ui, row_icon(ui, "schedule"), "Clip length",
                       std::to_string(ui->clip_seconds) + " seconds" +
                           (ui->recorder->active() ? ", from the next recording" : ""),
                       [ui] {
                         ui->clip_seconds = ui->clip_seconds < 60    ? 60
                                            : ui->clip_seconds < 120 ? 120
                                                                     : 30;
                         ui_refresh(ui, kSettings);
                         ui_refresh(ui, kOverview);
                         ui_refresh(ui, kScreenshots);
                         ui_save_state(ui);
                       },
                       nullptr, 68));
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
    case kPanelCount:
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
