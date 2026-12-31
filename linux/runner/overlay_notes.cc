#include "overlay_notes.h"

#include <cmath>
#include <cstring>
#include <utility>

#include "overlay_widgets.h"

namespace {

// Checkboxes and pictures are single images in the text that remember the
// Markdown they stand for.
constexpr char kMarkdownKey[] = "markdown";
constexpr char kChecked[] = "- [x] ";
constexpr char kUnchecked[] = "- [ ] ";

const char* markdown_of(const GtkTextIter* at) {
  GdkPixbuf* image = gtk_text_iter_get_pixbuf(at);
  return image == nullptr ? nullptr
                          : static_cast<const char*>(
                                g_object_get_data(G_OBJECT(image), kMarkdownKey));
}

bool is_box(const GtkTextIter* at) {
  const char* markdown = markdown_of(at);
  return markdown != nullptr && markdown[0] == '-';
}

void insert_image(GtkTextBuffer* buffer, GtkTextIter* at, GdkPixbuf* image,
                  const std::string& markdown) {
  g_object_set_data_full(G_OBJECT(image), kMarkdownKey,
                         g_strdup(markdown.c_str()), g_free);
  gtk_text_buffer_insert_pixbuf(buffer, at, image);
  g_object_unref(image);
}

}  // namespace

NoteEditor::NoteEditor(double scale, int picture_width,
                       std::function<void()> changed)
    : scale_(scale),
      picture_width_(picture_width),
      changed_(std::move(changed)),
      title_(gtk_entry_new()),
      view_(gtk_text_view_new()),
      buffer_(gtk_text_view_get_buffer(GTK_TEXT_VIEW(view_))) {
  add_class(title_, "note-title");
  set_placeholder(title_, "Untitled note");
  gtk_entry_set_width_chars(GTK_ENTRY(title_), 1);
  gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(view_), GTK_WRAP_WORD_CHAR);
  gtk_text_view_set_pixels_below_lines(GTK_TEXT_VIEW(view_),
                                       std::lround(8 * scale));
  gtk_text_view_set_pixels_inside_wrap(GTK_TEXT_VIEW(view_),
                                       std::lround(3 * scale));
  bold_ = gtk_text_buffer_create_tag(buffer_, "bold", "weight",
                                     PANGO_WEIGHT_BOLD, nullptr);
  italic_ = gtk_text_buffer_create_tag(buffer_, "italic", "style",
                                       PANGO_STYLE_ITALIC, nullptr);
  // Images stand on the line the letters stand on, which is too high for a box.
  box_ = gtk_text_buffer_create_tag(
      buffer_, "box", "rise",
      static_cast<int>(std::lround(-6 * scale * PANGO_SCALE)), nullptr);

  g_signal_connect(title_, "changed", G_CALLBACK(+[](GtkEditable*, gpointer data) {
                     auto* self = static_cast<NoteEditor*>(data);
                     if (!self->loading_) self->changed_();
                   }),
                   this);
  g_signal_connect(buffer_, "changed",
                   G_CALLBACK(+[](GtkTextBuffer*, gpointer data) {
                     auto* self = static_cast<NoteEditor*>(data);
                     if (!self->loading_) self->changed_();
                   }),
                   this);
  g_signal_connect_after(
      buffer_, "insert-text",
      G_CALLBACK(+[](GtkTextBuffer* buffer, GtkTextIter* end, gchar* text, gint size,
                     gpointer data) {
        auto* self = static_cast<NoteEditor*>(data);
        if (self->loading_) return;
        GtkTextIter start = *end;
        gtk_text_iter_backward_chars(&start, g_utf8_strlen(text, size));
        if (self->bold_on_) {
          gtk_text_buffer_apply_tag(buffer, self->bold_, &start, end);
        }
        if (self->italic_on_) {
          gtk_text_buffer_apply_tag(buffer, self->italic_, &start, end);
        }
      }),
      this);
  // Moving the cursor continues with the style of the text before it.
  g_signal_connect(
      buffer_, "mark-set",
      G_CALLBACK(+[](GtkTextBuffer* buffer, GtkTextIter* at, GtkTextMark* mark,
                     gpointer data) {
        auto* self = static_cast<NoteEditor*>(data);
        if (mark != gtk_text_buffer_get_insert(buffer)) return;
        GtkTextIter before = *at;
        const bool any = gtk_text_iter_backward_char(&before);
        self->bold_on_ = any && gtk_text_iter_has_tag(&before, self->bold_);
        self->italic_on_ = any && gtk_text_iter_has_tag(&before, self->italic_);
      }),
      this);
  g_signal_connect(view_, "key-press-event",
                   G_CALLBACK(+[](GtkWidget*, GdkEventKey* event,
                                  gpointer data) -> gboolean {
                     auto* self = static_cast<NoteEditor*>(data);
                     if (event->state & GDK_CONTROL_MASK) {
                       const guint key = gdk_keyval_to_lower(event->keyval);
                       if (key == GDK_KEY_b) self->toggle_bold();
                       if (key == GDK_KEY_i) self->toggle_italic();
                       return key == GDK_KEY_b || key == GDK_KEY_i;
                     }
                     return (event->keyval == GDK_KEY_Return ||
                             event->keyval == GDK_KEY_KP_Enter) &&
                            self->on_return();
                   }),
                   this);
  g_signal_connect(view_, "button-press-event",
                   G_CALLBACK(+[](GtkWidget*, GdkEventButton* event,
                                  gpointer data) -> gboolean {
                     return event->button == 1 &&
                            event->type == GDK_BUTTON_PRESS &&
                            static_cast<NoteEditor*>(data)->on_click(event->x,
                                                                     event->y);
                   }),
                   this);
}

void NoteEditor::insert_box(GtkTextIter* at, bool checked) {
  const int size = std::lround(24 * scale_);
  cairo_surface_t* surface =
      cairo_image_surface_create(CAIRO_FORMAT_ARGB32, size, size);
  cairo_t* cr = cairo_create(surface);
  // The box is drawn a little smaller, which leaves a gap before the text.
  draw_icon(cr, checked ? "check_box" : "check_box_blank", 0, 2 * scale_,
            20 * scale_, tint::kPrimary);
  cairo_destroy(cr);
  GdkPixbuf* image = gdk_pixbuf_get_from_surface(surface, 0, 0, size, size);
  cairo_surface_destroy(surface);
  insert_image(buffer_, at, image, checked ? kChecked : kUnchecked);
  GtkTextIter start = *at;
  gtk_text_iter_backward_char(&start);
  gtk_text_buffer_apply_tag(buffer_, box_, &start, at);
}

bool NoteEditor::picture_at(GtkTextIter* at, const std::string& path) {
  GdkPixbuf* image = gdk_pixbuf_new_from_file_at_scale(
      path.c_str(), picture_width_, -1, TRUE, nullptr);
  if (image == nullptr) return false;
  insert_image(buffer_, at, image, "![](" + path + ")");
  return true;
}

void NoteEditor::insert_line(GtkTextIter* at, const std::string& line) {
  size_t i = 0;
  for (const char* box : {kChecked, kUnchecked}) {
    if (line.compare(0, std::strlen(box), box) == 0) {
      insert_box(at, box == kChecked);
      i = std::strlen(box);
    }
  }
  bool bold = false, italic = false;
  std::string run;
  const auto flush = [&] {
    if (run.empty()) return;
    gtk_text_buffer_insert_with_tags(buffer_, at, run.c_str(), -1,
                                     bold ? bold_ : italic ? italic_ : nullptr,
                                     bold && italic ? italic_ : nullptr, nullptr);
    run.clear();
  };
  while (i < line.size()) {
    if (line[i] == '\\' && i + 1 < line.size() &&
        std::strchr("\\*!-", line[i + 1]) != nullptr) {
      run += line[i + 1];
      i += 2;
    } else if (line.compare(i, 2, "**") == 0) {
      flush();
      bold = !bold;
      i += 2;
    } else if (line[i] == '*') {
      flush();
      italic = !italic;
      ++i;
    } else if (line.compare(i, 4, "![](") == 0 &&
               line.find(')', i) != std::string::npos) {
      flush();
      // The name of the file, or the text after it, can have one of these too.
      size_t end = line.find(')', i);
      bool shown = false;
      while (!shown && end != std::string::npos) {
        const std::string path = line.substr(i + 4, end - i - 4);
        shown = g_file_test(path.c_str(), G_FILE_TEST_IS_REGULAR) && picture_at(at, path);
        if (!shown) end = line.find(')', end + 1);
      }
      if (!shown) {
        // A picture that was deleted stays in the note as text.
        end = line.find(')', i);
        run = line.substr(i, end - i + 1);
      }
      i = end + 1;
    } else {
      run += line[i++];
    }
  }
  flush();
}

void NoteEditor::set_markdown(const std::string& markdown) {
  loading_ = true;
  std::string body = markdown;
  std::string title;
  if (body.compare(0, 2, "# ") == 0) {
    const size_t end = body.find('\n');
    title = body.substr(2, end == std::string::npos ? end : end - 2);
    body = end == std::string::npos ? "" : body.substr(end + 1);
  }
  gtk_entry_set_text(GTK_ENTRY(title_), title.c_str());
  gtk_text_buffer_set_text(buffer_, "", 0);
  GtkTextIter at;
  gtk_text_buffer_get_start_iter(buffer_, &at);
  size_t start = 0;
  while (start <= body.size()) {
    const size_t end = body.find('\n', start);
    insert_line(&at, body.substr(start, end == std::string::npos ? end : end - start));
    if (end == std::string::npos) break;
    gtk_text_buffer_insert(buffer_, &at, "\n", 1);
    start = end + 1;
  }
  loading_ = false;
}

std::string NoteEditor::markdown() const {
  std::string out;
  const std::string title = trim_copy(gtk_entry_get_text(GTK_ENTRY(title_)));
  if (!title.empty()) out = "# " + title + "\n";
  bool bold = false, italic = false;
  GtkTextIter at;
  gtk_text_buffer_get_start_iter(buffer_, &at);
  const auto style = [&](bool new_bold, bool new_italic) {
    if (italic && (!new_italic || new_bold != bold)) {
      out += '*';
      italic = false;
    }
    if (new_bold != bold) {
      out += "**";
      bold = new_bold;
    }
    if (new_italic && !italic) {
      out += '*';
      italic = true;
    }
  };
  while (!gtk_text_iter_is_end(&at)) {
    const gunichar c = gtk_text_iter_get_char(&at);
    const char* image = markdown_of(&at);
    if (c == '\n' || image != nullptr) {
      style(false, false);
      out += image != nullptr ? image : "\n";
    } else {
      style(gtk_text_iter_has_tag(&at, bold_), gtk_text_iter_has_tag(&at, italic_));
      char buffer[6];
      if (c == '*' || c == '\\' || c == '!' ||
          (c == '-' && gtk_text_iter_starts_line(&at))) {
        out += '\\';
      }
      out.append(buffer, g_unichar_to_utf8(c, buffer));
    }
    gtk_text_iter_forward_char(&at);
  }
  style(false, false);
  return trim_copy(out).empty() ? "" : out;
}

void NoteEditor::toggle(GtkTextTag* tag, bool& typing) {
  GtkTextIter start, end;
  if (!gtk_text_buffer_get_selection_bounds(buffer_, &start, &end)) {
    typing = !typing;
  } else {
    if (gtk_text_iter_has_tag(&start, tag)) {
      gtk_text_buffer_remove_tag(buffer_, tag, &start, &end);
    } else {
      gtk_text_buffer_apply_tag(buffer_, tag, &start, &end);
    }
    changed_();
  }
  gtk_widget_grab_focus(view_);
}

void NoteEditor::toggle_checklist() {
  GtkTextIter start, end;
  gtk_text_buffer_get_selection_bounds(buffer_, &start, &end);
  const int first = gtk_text_iter_get_line(&start);
  const int last = gtk_text_iter_get_line(&end);
  gtk_text_iter_set_line_offset(&start, 0);
  const bool remove = is_box(&start);
  gtk_text_buffer_begin_user_action(buffer_);
  for (int line = first; line <= last; ++line) {
    GtkTextIter at;
    gtk_text_buffer_get_iter_at_line(buffer_, &at, line);
    if (is_box(&at) != remove) continue;
    if (remove) {
      GtkTextIter after = at;
      gtk_text_iter_forward_char(&after);
      gtk_text_buffer_delete(buffer_, &at, &after);
    } else {
      insert_box(&at, false);
    }
  }
  gtk_text_buffer_end_user_action(buffer_);
  gtk_widget_grab_focus(view_);
}

void NoteEditor::insert_picture(const std::string& path) {
  GtkTextIter at;
  gtk_text_buffer_get_iter_at_mark(buffer_, &at,
                                   gtk_text_buffer_get_insert(buffer_));
  if (!gtk_text_iter_starts_line(&at)) {
    gtk_text_buffer_insert(buffer_, &at, "\n", 1);
  }
  if (picture_at(&at, path)) gtk_text_buffer_insert(buffer_, &at, "\n", 1);
}

// A new line in a checklist gets its own box; an empty entry ends the list.
bool NoteEditor::on_return() {
  if (gtk_text_buffer_get_has_selection(buffer_)) return false;
  GtkTextIter at, line;
  gtk_text_buffer_get_iter_at_mark(buffer_, &at,
                                   gtk_text_buffer_get_insert(buffer_));
  line = at;
  gtk_text_iter_set_line_offset(&line, 0);
  if (!is_box(&line) || gtk_text_iter_equal(&at, &line)) return false;
  GtkTextIter text = line;
  gtk_text_iter_forward_char(&text);
  if (gtk_text_iter_ends_line(&text)) {
    gtk_text_buffer_delete(buffer_, &line, &text);
    return true;
  }
  gtk_text_buffer_insert(buffer_, &at, "\n", 1);
  insert_box(&at, false);
  gtk_text_view_scroll_mark_onscreen(GTK_TEXT_VIEW(view_),
                                     gtk_text_buffer_get_insert(buffer_));
  return true;
}

bool NoteEditor::on_click(double x, double y) {
  int left = 0, top = 0;
  gtk_text_view_window_to_buffer_coords(GTK_TEXT_VIEW(view_), GTK_TEXT_WINDOW_TEXT,
                                        x, y, &left, &top);
  GtkTextIter at;
  if (!gtk_text_view_get_iter_at_location(GTK_TEXT_VIEW(view_), &at, left, top) ||
      !is_box(&at)) {
    return false;
  }
  const bool checked = std::strcmp(markdown_of(&at), kChecked) == 0;
  GtkTextIter after = at;
  gtk_text_iter_forward_char(&after);
  gtk_text_buffer_delete(buffer_, &at, &after);
  insert_box(&at, !checked);
  return true;
}
