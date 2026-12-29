#ifndef TINTCADE_OVERLAY_NOTES_H_
#define TINTCADE_OVERLAY_NOTES_H_

#include <gtk/gtk.h>

#include <functional>
#include <string>

// A small editor for one note, kept as Markdown: a "# " title, **bold**,
// *italic*, "- [x] " entries and ![](path) pictures.
class NoteEditor {
 public:
  NoteEditor(double scale, int picture_width, std::function<void()> changed);

  GtkWidget* title() const { return title_; }
  GtkWidget* text() const { return view_; }

  void set_markdown(const std::string& markdown);
  std::string markdown() const;

  void toggle_bold() { toggle(bold_, bold_on_); }
  void toggle_italic() { toggle(italic_, italic_on_); }
  // Turns the lines the cursor is on into checklist entries, or back.
  void toggle_checklist();
  void insert_picture(const std::string& path);

 private:
  void toggle(GtkTextTag* tag, bool& typing);
  void insert_box(GtkTextIter* at, bool checked);
  bool picture_at(GtkTextIter* at, const std::string& path);
  void insert_line(GtkTextIter* at, const std::string& line);
  bool on_return();
  bool on_click(double x, double y);

  double scale_;
  int picture_width_;
  std::function<void()> changed_;
  bool loading_ = false;
  bool bold_on_ = false;
  bool italic_on_ = false;
  GtkWidget* title_;
  GtkWidget* view_;
  GtkTextBuffer* buffer_;
  GtkTextTag* bold_;
  GtkTextTag* italic_;
  GtkTextTag* box_;
};

#endif  // TINTCADE_OVERLAY_NOTES_H_
