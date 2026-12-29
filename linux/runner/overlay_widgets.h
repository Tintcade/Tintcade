#ifndef TINTCADE_OVERLAY_WIDGETS_H_
#define TINTCADE_OVERLAY_WIDGETS_H_

#include <gtk/gtk.h>
#include <libsoup/soup.h>

#include <functional>
#include <map>
#include <set>
#include <string>
#include <vector>

// Colours of the overlay, as 0xRRGGBB.
namespace tint {
constexpr guint32 kText = 0xE6E0E9;
constexpr guint32 kMuted = 0xCAC4D0;
constexpr guint32 kPrimary = 0xD0BCFF;
constexpr guint32 kOnPrimary = 0x381E72;
constexpr guint32 kContainer = 0x4F378B;
constexpr guint32 kOnContainer = 0xEADDFF;
constexpr guint32 kTrack = 0x4A4458;
constexpr guint32 kMarker = 0xEFB8C8;
}  // namespace tint

// Loads pictures from Steam's servers and from disk, and keeps them.
class ImageStore {
 public:
  ~ImageStore();
  // Null while the picture is loading or when there is none.
  GdkPixbuf* find(const std::string& source);
  // Starts loading unless that was already tried. Files are read again when
  // they are needed larger than before.
  void request(const std::string& source, int width);
  void add(GtkWidget* tile) { tiles_.insert(tile); }
  void remove(GtkWidget* tile) { tiles_.erase(tile); }
  // Forgets every picture that no widget shows.
  void release();

  // Set for pictures a media player points at, which can be anywhere.
  std::string trusted;

 private:
  static void on_loaded(GObject* source, GAsyncResult* result, gpointer data);
  void store(const std::string& source, GdkPixbuf* pixbuf);

  SoupSession* soup_ = nullptr;
  GCancellable* cancel_ = nullptr;
  std::map<std::string, GdkPixbuf*> images_;
  std::map<std::string, int> tried_;  // With the width asked for.
  std::set<GtkWidget*> tiles_;
};

// Curves from https://easings.net, for 0 to 1.
double ease_out_cubic(double t);
double ease_out_quint(double t);
double ease_out_expo(double t);
double ease_out_back(double t);  // Goes a little too far and comes back.

struct Motion {
  int delay = 0;       // Milliseconds.
  int duration = 380;  // Milliseconds.
  double x = 0, y = 0;  // Where it comes from, in pixels.
  double (*ease)(double) = ease_out_expo;
};
// Fades a widget in while it moves to its place. Only drawing changes, so
// nothing is laid out again for it.
void animate_in(GtkWidget* widget, const Motion& motion);
// Use this for widgets that animate_in() may be busy with.
void set_opacity(GtkWidget* widget, double opacity);

void set_color(cairo_t* cr, guint32 rgb, double alpha = 1.0);
void rounded_rect_path(cairo_t* cr, double x, double y, double width,
                       double height, double radius);
// Draws an icon from overlay_icons.h into a square.
void draw_icon(cairo_t* cr, const char* name, double x, double y, double size,
               guint32 rgb);

GtkWidget* icon_new(const char* name, int size, guint32 rgb);

struct PictureOptions {
  std::string source;
  int width = 0;
  int height = 0;  // 0 follows the picture once it is there.
  double radius = 0;
  const char* icon = nullptr;  // Shown instead of a missing picture.
  double icon_size = 0;
  std::string initials;
  guint32 background = tint::kContainer;
  guint32 foreground = tint::kOnContainer;
  bool contain = false;  // Show all of it instead of filling the frame.
};
GtkWidget* picture_new(ImageStore* images, const PictureOptions& options);
// A wrapping label that shows a picture for every U+FFFC in the text.
GtkWidget* picture_label_new(ImageStore* images, const std::string& text,
                             const std::vector<std::string>& pictures, int size);

// Right clicks, and the keys that stand for one. [open] gets the point inside
// the widget.
void connect_menu(GtkWidget* widget, std::function<void(double, double)> open);
void add_class(GtkWidget* widget, const char* name);
void set_class(GtkWidget* widget, const char* name, bool enabled);
void set_margin(GtkWidget* widget, int top, int right, int bottom, int left);
void clear_container(GtkWidget* container);
GtkWidget* label_new(const std::string& text, const char* css_class);
// Takes as many lines as it needs.
GtkWidget* paragraph_new(const std::string& text, const char* css_class);
GtkWidget* box_new(bool vertical, int spacing);
void append(GtkWidget* box, GtkWidget* child, bool expand = false);
GtkWidget* button_new(const char* css_class, GtkWidget* child,
                      std::function<void()> clicked);
void connect_clicked(GtkWidget* button, std::function<void()> clicked);

// The overlay's style sheet with every length multiplied.
std::string overlay_css(double scale);

std::string trim_copy(const std::string& value);
std::string fold_case(const std::string& value);
std::string initials_for(const std::string& name);
// Empty unless the value is a plain https address.
std::string safe_https_url(const std::string& raw);

#endif  // TINTCADE_OVERLAY_WIDGETS_H_
