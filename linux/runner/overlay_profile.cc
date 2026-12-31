#include <algorithm>
#include <functional>

#include "overlay_state.h"

// A profile the way Steam lays it out: who it is on top, what they show below
// on the left, and what Steam counts on the right.

namespace {

using Objects = std::vector<JsonObject*>;

GtkWidget* card_new(OverlayUi* ui, const Words& title, const Words& note = "") {
  GtkWidget* card = box_new(true, ui->px(10));
  add_class(card, "card-box");
  if (!title.empty()) {
    GtkWidget* line = box_new(false, ui->px(8));
    append(line, label_new(title, "section"), true);
    if (!note.empty()) append(line, label_new(note, "row-sub"));
    append(card, line);
  }
  return card;
}


GtkWidget* words_new(OverlayUi* ui, JsonObject* from, const char* text,
                     const char* pictures, const char* css_class) {
  GtkWidget* label = picture_label_new(&ui->images, json_text(from, text),
                                       json_texts(from, pictures), ui->px(18));
  gtk_label_set_xalign(GTK_LABEL(label), 0);
  gtk_label_set_line_wrap(GTK_LABEL(label), TRUE);
  gtk_label_set_line_wrap_mode(GTK_LABEL(label), PANGO_WRAP_WORD_CHAR);
  gtk_label_set_max_width_chars(GTK_LABEL(label), 1);
  gtk_widget_set_hexpand(label, TRUE);
  add_class(label, css_class);
  return label;
}

// A picture that says what it is, and opens its page.
GtkWidget* picture_button(OverlayUi* ui, JsonObject* item, PictureOptions options) {
  options.source = json_text(item, "image");
  options.background = tint::kEmpty;
  GtkWidget* picture = picture_new(&ui->images, options);
  std::string about = json_text(item, "title");
  const std::string text = json_text(item, "text");
  if (!text.empty()) about += (about.empty() ? "" : "\n") + text;
  const std::string url = json_text(item, "url");
  GtkWidget* out = picture;
  if (!url.empty()) {
    out = button_new("picture-button", picture, [ui, url] { ui_open_url(ui, url); });
    atk_object_set_name(gtk_widget_get_accessible(out), about.c_str());
  }
  gtk_widget_set_valign(out, GTK_ALIGN_START);
  if (!about.empty()) set_tip(out, raw(about));
  return out;
}

// Puts pictures of one size next to each other, in as many lines as it takes.
GtkWidget* grid_new(OverlayUi* ui, const Objects& items, int room, int width,
                    int height, bool contain = true) {
  PictureOptions options;
  options.width = width;
  options.height = height;
  options.radius = ui->px(8);
  options.contain = options.clear = contain;
  const int gap = ui->px(6), cell = width + 2 * ui->px(4);
  const size_t columns = std::max(1, (room + gap) / (cell + gap));
  GtkWidget* grid = box_new(true, gap);
  GtkWidget* line = nullptr;
  for (size_t i = 0; i < items.size(); ++i) {
    if (i % columns == 0) append(grid, line = box_new(false, gap));
    append(line, picture_button(ui, items[i], options));
  }
  return grid;
}

// The first picture is the large one, the others stand next to it.
GtkWidget* artwork_new(OverlayUi* ui, const Objects& items, int room) {
  GtkWidget* line = box_new(false, ui->px(8));
  const int border = 2 * ui->px(4);
  const bool alone = items.size() == 1;
  PictureOptions options;
  options.radius = ui->px(10);
  options.width = (alone ? room : (room - ui->px(8)) * 3 / 4) - border;
  GtkWidget* first = box_new(true, ui->px(4));
  append(first, picture_button(ui, items[0], options));
  const std::string title = trim_copy(json_text(items[0], "title"));
  if (!title.empty()) append(first, label_new(raw(title), "row-sub"));
  append(line, first);
  if (alone) return line;
  options.width = (room - ui->px(8)) / 4 - border;
  GtkWidget* others = box_new(true, ui->px(6));
  for (size_t i = 1; i < items.size(); ++i) {
    append(others, picture_button(ui, items[i], options));
  }
  append(line, others);
  return line;
}

GtkWidget* stats_new(OverlayUi* ui, const Objects& items) {
  GtkWidget* line = box_new(false, ui->px(12));
  gtk_box_set_homogeneous(GTK_BOX(line), TRUE);
  for (JsonObject* item : items) {
    GtkWidget* stat = box_new(true, 0);
    append(stat, label_new(raw(json_text(item, "value")), "stat"));
    append(stat, label_new(raw(json_text(item, "label")), "row-sub"));
    append(line, stat, true);
  }
  return line;
}

GtkWidget* game_new(OverlayUi* ui, JsonObject* game, int room) {
  GtkWidget* column = box_new(true, ui->px(8));
  GtkWidget* line = box_new(false, ui->px(12));
  PictureOptions options;
  options.width = ui->px(150);
  options.height = ui->px(56);
  options.radius = ui->px(8);
  options.icon = "gamepad";
  options.icon_size = ui->px(24);
  append(line, picture_button(ui, game, options));
  GtkWidget* copy = box_new(true, ui->px(2));
  gtk_widget_set_valign(copy, GTK_ALIGN_CENTER);
  append(copy, label_new(raw(json_text(game, "title")), "row-title"));
  std::string text = json_text(game, "text");
  for (size_t at; (at = text.find('\n')) != std::string::npos;) {
    text.replace(at, 1, " · ");
  }
  const std::string more = json_text(game, "more");
  if (!more.empty()) text += (text.empty() ? "" : " · ") + more;
  if (!text.empty()) append(copy, label_new(raw(text), "row-sub"));
  append(line, copy, true);
  append(column, line);
  const double total = json_number(game, "total", 0);
  if (total > 0) {
    const double share = json_number(game, "done", 0) / total;
    GtkWidget* progress = box_new(false, ui->px(12));
    append(progress, label_new(raw(json_text(game, "achievements")), "row-sub"));
    append(progress, bar_new(ui, 6, [share] { return share; }), true);
    append(column, progress);
  }
  const Objects icons = json_objects(game, "icons");
  if (!icons.empty()) {
    append(column, grid_new(ui, icons, room, ui->px(36), ui->px(36)));
  }
  return column;
}

GtkWidget* section_new(OverlayUi* ui, JsonObject* section, int width) {
  GtkWidget* card =
      card_new(ui, raw(json_text(section, "title")),
               raw(json_text(section, "note")));
  const int room = width - 2 * ui->px(12);
  if (JsonObject* group = json_child(section, "group")) {
    const std::string url = json_text(group, "url");
    append(card, row_new(ui, row_picture(ui, json_text(group, "image"), "group", false),
                         raw(json_text(group, "title")), "",
                         [ui, url] { ui_open_url(ui, url); }));
  }
  for (JsonObject* game : json_objects(section, "games")) {
    append(card, game_new(ui, game, room));
  }
  const Objects large = json_objects(section, "large");
  if (!large.empty()) append(card, artwork_new(ui, large, room));
  const Objects wide = json_objects(section, "wide");
  if (!wide.empty()) {
    append(card, grid_new(ui, wide, room, ui->px(184), ui->px(86), false));
  }
  const Objects small = json_objects(section, "small");
  if (!small.empty()) {
    append(card, grid_new(ui, small, room, ui->px(68), ui->px(68)));
  }
  if (!json_text(section, "text").empty()) {
    append(card, words_new(ui, section, "text", "pictures", "article-text"));
  }
  const Objects stats = json_objects(section, "stats");
  if (!stats.empty()) append(card, stats_new(ui, stats));
  return card;
}

void send_comment(OverlayUi* ui) {
  if (ui->comment_sending || ui->profile_id.empty() ||
      ui->comment_draft.find_first_not_of(" \t\n") == std::string::npos) {
    return;
  }
  ui->comment_sending = true;
  ui->comment_error.clear();
  ui_send(ui, "comment_send", {{"id", ui->profile_id}, {"text", ui->comment_draft}});
  ui_refresh(ui, kProfile);
}

GtkWidget* comment_line_new(OverlayUi* ui, GtkWidget* body) {
  GtkWidget* line = box_new(false, ui->px(4));
  GtkWidget* entry = gtk_entry_new();
  add_class(entry, "field");
  gtk_entry_set_width_chars(GTK_ENTRY(entry), 1);
  gtk_entry_set_max_length(GTK_ENTRY(entry), 1000);
  set_placeholder(entry, "Write a comment");
  gtk_entry_set_text(GTK_ENTRY(entry), ui->comment_draft.c_str());
  gtk_editable_set_editable(GTK_EDITABLE(entry), !ui->comment_sending);
  g_signal_connect(entry, "changed",
                   G_CALLBACK(+[](GtkEditable* editable, gpointer data) {
                     static_cast<OverlayUi*>(data)->comment_draft =
                         gtk_entry_get_text(GTK_ENTRY(editable));
                   }),
                   ui);
  g_signal_connect(entry, "activate", G_CALLBACK(+[](GtkEntry*, gpointer data) {
                     // Sending builds the panel again, see the browser's entry.
                     g_idle_add(
                         [](gpointer data) -> gboolean {
                           send_comment(static_cast<OverlayUi*>(data));
                           return G_SOURCE_REMOVE;
                         },
                         data);
                   }),
                   ui);
  append(line, entry, true);
  append(line, icon_button(ui, "send", ui->comment_sending ? "Sending…" : "Send",
                           [ui] { send_comment(ui); },
                           ui->comment_sending ? tint::kMuted : tint::kPrimary, 44));
  g_object_set_data(G_OBJECT(body), "field", entry);
  return line;
}

// Deleting is asked about once more, right where it was clicked.
GtkWidget* deletion_new(OverlayUi* ui, const std::string& gid) {
  const auto ask = [ui](const std::string& about) {
    ui->comment_asked = about;
    ui_refresh(ui, kProfile);
  };
  GtkWidget* out = nullptr;
  if (ui->comment_asked == gid) {
    out = box_new(false, ui->px(6));
    append(out, button_new("filled", caption_new("Delete"), [ui, gid, ask] {
             ui->comment_error.clear();
             ui_send(ui, "comment_delete", {{"id", ui->profile_id}, {"gid", gid}});
             ask("");
           }));
    append(out, button_new("tonal", caption_new("Keep"), [ask] { ask(""); }));
  } else {
    out = icon_button(ui, "delete", "Delete comment", [gid, ask] { ask(gid); },
                      tint::kMuted, 36);
  }
  gtk_widget_set_valign(out, GTK_ALIGN_START);
  return out;
}

GtkWidget* comments_new(OverlayUi* ui, GtkWidget* body, JsonObject* page,
                        const Objects& comments) {
  GtkWidget* card = card_new(ui, "Comments");
  if (json_flag(page, "canComment")) {
    append(card, comment_line_new(ui, body));
  } else if (!json_text(page, "commentHint").empty()) {
    append(card, paragraph_new(raw(json_text(page, "commentHint")), "row-sub"));
  }
  if (!ui->comment_error.empty()) {
    append(card, paragraph_new(ui->comment_error, "hint"));
  }
  for (JsonObject* comment : comments) {
    const std::string id = json_text(comment, "id");
    const std::string name = json_text(comment, "name");
    GtkWidget* line = box_new(false, ui->px(12));
    GtkWidget* face =
        button_new("picture-button",
                   row_picture(ui, json_text(comment, "image"), "account", true, 36),
                   [ui, id] { ui_show_profile(ui, id); });
    gtk_widget_set_valign(face, GTK_ALIGN_START);
    set_tip(face, raw(name));
    append(line, face);
    GtkWidget* copy = box_new(true, ui->px(2));
    GtkWidget* head = box_new(false, ui->px(8));
    append(head, label_new(raw(name), "row-title"));
    append(head, label_new(raw(date_text(json_number(comment, "time", 0))), "row-sub"));
    append(copy, head);
    append(copy, words_new(ui, comment, "text", "pictures", "article-text"));
    append(line, copy, true);
    if (json_flag(comment, "canDelete")) {
      append(line, deletion_new(ui, json_text(comment, "gid")));
    }
    append(card, line);
  }
  return card;
}

// Who it is: the picture with its frame, names, level and favourite badge.
GtkWidget* hero_new(OverlayUi* ui, JsonObject* page, const std::string& name,
                    const std::string& avatar, const std::string& status,
                    int width) {
  const int height = ui->px(168);
  PictureOptions back;
  back.source = json_text(page, "background");
  back.video = json_text(page, "backgroundVideo");
  back.width = width;
  back.height = height;
  back.radius = ui->px(20);
  back.background = tint::kEmpty;
  back.shade = 0.55;
  GtkWidget* hero = gtk_overlay_new();
  gtk_container_add(GTK_CONTAINER(hero), picture_new(&ui->images, back));

  GtkWidget* line = box_new(false, ui->px(16));
  set_margin(line, 0, ui->px(20), 0, ui->px(20));
  GtkWidget* face = gtk_overlay_new();
  gtk_widget_set_valign(face, GTK_ALIGN_CENTER);
  gtk_widget_set_size_request(face, ui->px(136), ui->px(136));
  PictureOptions options;
  options.source = avatar;
  options.width = options.height = ui->px(110);
  options.radius = ui->px(8);
  options.initials = initials_for(name);
  GtkWidget* picture = picture_new(&ui->images, options);
  gtk_container_add(GTK_CONTAINER(face), picture);
  const std::string frame = json_text(page, "frame");
  if (!frame.empty()) {
    options = PictureOptions();
    options.source = frame;
    options.width = options.height = ui->px(134);
    options.contain = options.clear = true;
    gtk_overlay_add_overlay(GTK_OVERLAY(face), picture_new(&ui->images, options));
  }
  append(line, face);

  GtkWidget* copy = box_new(true, ui->px(4));
  gtk_widget_set_valign(copy, GTK_ALIGN_CENTER);
  append(copy, label_new(raw(name), "article-title"));
  std::string about = json_text(page, "realName");
  const std::string place = json_text(page, "location");
  if (!place.empty()) about += (about.empty() ? "" : " · ") + place;
  if (!about.empty()) append(copy, label_new(raw(about), "hint"));
  append(copy, label_new(status, "row-title"));
  append(line, copy, true);

  const int level = json_number(page, "level", 0);
  JsonObject* badge = json_child(page, "badge");
  if (level > 0 || badge != nullptr) {
    GtkWidget* column = box_new(true, ui->px(10));
    gtk_widget_set_valign(column, GTK_ALIGN_CENTER);
    if (level > 0) {
      GtkWidget* row = box_new(false, ui->px(10));
      append(row, label_new("Level", "article-heading"));
      GtkWidget* number = gtk_label_new(std::to_string(level).c_str());
      add_class(number, "level");
      append(row, number);
      append(column, row);
    }
    if (badge != nullptr) {
      GtkWidget* row = box_new(false, ui->px(10));
      PictureOptions icon;
      icon.source = json_text(badge, "image");
      icon.width = icon.height = ui->px(44);
      icon.contain = icon.clear = true;
      append(row, picture_new(&ui->images, icon));
      GtkWidget* text = box_new(true, 0);
      gtk_widget_set_valign(text, GTK_ALIGN_CENTER);
      GtkWidget* title = label_new(raw(json_text(badge, "title")), "row-title");
      gtk_label_set_max_width_chars(GTK_LABEL(title), 20);
      append(text, title);
      append(text, label_new(raw(json_text(badge, "text")), "row-sub"));
      append(row, text);
      append(column, row);
    }
    append(line, column);
  }
  gtk_overlay_add_overlay(GTK_OVERLAY(hero), line);
  return hero;
}

GtkWidget* actions_new(OverlayUi* ui, const std::string& id,
                       const FriendData* person, const std::string& url) {
  GtkWidget* line = box_new(false, ui->px(8));
  const auto add = [&](const char* text, bool first, Click clicked) {
    append(line, button_new(first ? "filled" : "tonal", caption_new(text),
                            std::move(clicked)));
  };
  if (person != nullptr && !person->group) {
    add("Message", true, [ui, id] {
      // First, because the message field gets the keyboard.
      if (ui->chat) ui_reveal(ui, kFriends);
      message_friend(ui, id);
    });
    if (person->can_join) {
      add("Join game", false,
          [ui, id] { ui_send(ui, "join_friend", {{"id", id}}); });
    }
    if (ui->can_invite) {
      add("Invite to game", false,
          [ui, id] { ui_send(ui, "invite", {{"id", id}}); });
    }
  } else if (person == nullptr && id != ui->user.id) {
    const bool request = find_in(ui->requests, id) != nullptr;
    add(request ? "Accept request" : "Add as friend", true,
        [ui, id] { answer_friend(ui, id, true); });
    if (request) {
      add("Ignore request", false, [ui, id] { answer_friend(ui, id, false); });
    }
  }
  add("Open in browser", false, [ui, url] { ui_open_browser(ui, url); });
  return line;
}

// The narrow column on the right.
GtkWidget* side_new(OverlayUi* ui, JsonObject* page, int width) {
  GtkWidget* side = list_new(ui);
  gtk_widget_set_size_request(side, width, -1);
  gtk_widget_set_valign(side, GTK_ALIGN_START);
  const int room = width - 2 * ui->px(12);
  for (const char* kind : {"awards", "badges"}) {
    const Objects items = json_objects(page, kind);
    if (items.empty()) continue;
    GtkWidget* card = card_new(ui, kind[0] == 'a' ? "Profile awards" : "Badges");
    append(card, grid_new(ui, items, room, ui->px(44), ui->px(44)));
    append(side, card);
  }
  const Objects counts = json_objects(page, "counts");
  if (!counts.empty()) {
    GtkWidget* card = card_new(ui, "");
    gtk_box_set_spacing(GTK_BOX(card), 0);
    for (JsonObject* count : counts) {
      const std::string url = json_text(count, "url");
      GtkWidget* line = box_new(false, ui->px(8));
      append(line, label_new(raw(json_text(count, "label")), "row-title"), true);
      append(line, label_new(raw(json_text(count, "value")), "hint"));
      append(card, url.empty() ? line : button_new("group", line, [ui, url] {
               ui_open_url(ui, url);
             }));
    }
    append(side, card);
  }
  const Objects groups = json_objects(page, "groups");
  if (!groups.empty()) {
    GtkWidget* card = card_new(ui, "Groups");
    for (JsonObject* group : groups) {
      const std::string url = json_text(group, "url");
      append(card, row_new(ui,
                           row_picture(ui, json_text(group, "image"), "group", false),
                           raw(json_text(group, "title")),
                           raw(json_text(group, "text")),
                           [ui, url] { ui_open_url(ui, url); }));
    }
    append(side, card);
  }
  const Objects friends = json_objects(page, "friends");
  if (!friends.empty()) {
    GtkWidget* card = card_new(ui, "Friends");
    for (JsonObject* item : friends) {
      const std::string id = json_text(item, "id");
      const int level = json_number(item, "level", 0);
      std::string text = json_text(item, "text");
      if (level > 0) {
        text += " · " + fill("Level {0}", {std::to_string(level)});
      }
      append(card, row_new(ui,
                           row_picture(ui, json_text(item, "image"), "account", true),
                           raw(json_text(item, "name")), raw(text),
                           [ui, id] { ui_show_profile(ui, id); }));
    }
    append(side, card);
  }
  return side;
}

}  // namespace

void build_profile(OverlayUi* ui, GtkWidget* body) {
  const std::string id = ui->profile_id;
  JsonObject* page = ui->profile_page;
  const FriendData* person = ui_find_friend(ui, id);
  const FriendData* known = person;
  if (known == nullptr) known = find_in(ui->requests, id);
  if (known == nullptr) known = find_in(ui->recent, id);
  const bool own = id == ui->user.id;
  // The page is as new as it gets, what is known without it comes first.
  std::string name = json_text(page, "name"), avatar = json_text(page, "avatar");
  if (name.empty()) name = known != nullptr ? known->name : own ? ui->user.name : "";
  if (name.empty()) name = tr("Steam profile");
  if (avatar.empty()) {
    avatar = known != nullptr ? known->avatar : own ? ui->user.avatar : "";
  }
  std::string status = json_text(page, "status");
  const std::string game = json_text(page, "game");
  if (!game.empty()) status += " · " + game;
  if (person != nullptr && (page == nullptr || !person->state.empty())) {
    status = friend_status(*person);
  }
  if (ui->profile_loading && page == nullptr) status = "Loading…";
  std::string url = json_text(page, "url");
  if (url.empty()) {
    url = std::string("https://steamcommunity.com/") +
          (person != nullptr && person->group ? "gid/" : "profiles/") + id;
  }

  const int width = content_width(ui, kProfile) - ui->px(10);
  GtkWidget* column = box_new(true, ui->px(12));
  gtk_widget_set_margin_end(column, ui->px(10));
  append(column, hero_new(ui, page, name, avatar, status, width));

  GtkWidget* bar = box_new(false, ui->px(8));
  if (!ui->profile_back.empty()) {
    const std::string before = ui->profile_back.back();
    append(bar, icon_button(ui, "back", "Back",
                            [ui, before] { ui_show_profile(ui, before, true); },
                            tint::kMuted, 40));
  }
  append(bar, actions_new(ui, id, person, url));
  append(column, bar);

  if (ui->profile_failed) {
    append(column, paragraph_new("Steam did not answer, so this can be out of date.",
                                 "row-sub"));
  }
  const std::string hidden = json_text(page, "private");
  if (!hidden.empty()) append(column, paragraph_new(raw(hidden), "hint"));
  if (!json_text(page, "summary").empty()) {
    GtkWidget* card = card_new(ui, "");
    append(card, words_new(ui, page, "summary", "summaryPictures", "article-text"));
    append(column, card);
  }

  const bool has_side = page != nullptr && (!json_objects(page, "counts").empty() ||
                                            !json_objects(page, "groups").empty() ||
                                            !json_objects(page, "friends").empty() ||
                                            !json_objects(page, "badges").empty());
  // The user can make the panel narrow.
  const bool beside = width >= ui->px(620);
  const int side = beside ? ui->px(270) : width;
  const int main = has_side && beside ? width - side - ui->px(12) : width;
  GtkWidget* left = box_new(true, ui->px(12));
  gtk_widget_set_valign(left, GTK_ALIGN_START);
  for (JsonObject* section : json_objects(page, "sections")) {
    append(left, section_new(ui, section, main));
  }
  const Objects comments = json_objects(page, "comments");
  if (!comments.empty() || (page != nullptr && json_flag(page, "canComment"))) {
    append(left, comments_new(ui, body, page, comments));
  }
  GtkWidget* parts = box_new(!beside, ui->px(12));
  append(parts, left, true);
  if (has_side) append(parts, side_new(ui, page, side));
  append(column, parts);
  append(body, scroller_new(ui, kProfile, id, column), true);
}
