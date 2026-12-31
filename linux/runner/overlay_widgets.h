#ifndef TINTCADE_OVERLAY_WIDGETS_H_
#define TINTCADE_OVERLAY_WIDGETS_H_

#include <gtk/gtk.h>
#include <libsoup/soup.h>

#include <functional>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

#include "overlay_animation.h"
#include "overlay_words.h"

// Colours of the overlay, as 0xRRGGBB. The user's style sheet can change them.
namespace tint {
extern guint32 kText;
extern guint32 kMuted;
extern guint32 kPrimary;
extern guint32 kOnPrimary;
extern guint32 kContainer;
extern guint32 kOnContainer;
extern guint32 kTrack;
extern guint32 kMarker;
extern guint32 kRow;
extern guint32 kEmpty;
}  // namespace tint

// What can be drawn of a picture right now.
struct ImageView {
  GdkPixbuf* pixbuf = nullptr;
  cairo_surface_t* surface = nullptr;  // When it moves.
  int width = 0, height = 0;

  explicit operator bool() const { return pixbuf != nullptr || surface != nullptr; }
  void set_source(cairo_t* cr) const;
  bool opaque() const;
};

// Loads pictures from Steam's servers and from disk, and keeps them. Those that
// move do so only as long as somebody draws them: every new frame needs the one
// before to have been drawn, so without that nothing runs.
class ImageStore {
 public:
  ~ImageStore();
  // Empty while the picture is loading or when there is none.
  ImageView find(const std::string& source);
  // The same for a widget that is being drawn, which is drawn again when the
  // picture has moved on.
  ImageView show(const std::string& source, GtkWidget* widget);
  // A picture out of a video, for a widget that is being drawn. Empty while there
  // is none, for example because the video cannot be played.
  ImageView show_video(const std::string& video, int width, int height,
                       GtkWidget* widget);
  // Starts loading unless that was already tried. Pictures are only kept as
  // large as they are shown, so they load again when one is needed larger.
  void request(const std::string& source, int width, int height = 0);
  void add(GtkWidget* tile) { tiles_.insert(tile); }
  void remove(GtkWidget* tile);
  // Forgets every picture that no widget shows.
  void release();

  // Set for pictures a media player points at, which can be anywhere.
  std::string trusted;

 private:
  struct Image {
    GdkPixbuf* still = nullptr;
    std::unique_ptr<Animation> moving;
    gint64 due = 0;  // When the next frame shows, 0 when there is none.
    std::set<GtkWidget*> shown_by;  // Since the last frame.
  };

  static void on_loaded(GObject* source, GAsyncResult* result, gpointer data);
  static Image moving_image(GBytes* bytes, int width, int height);
  void store(const std::string& source, Image image);
  void drop(Image* image);
  void decode_later(const std::string& source, int width);
  GCancellable* cancel();
  SoupSession* session();
  void redraw_video(const std::string& video);
  void plan();
  void move_on();

  SoupSession* soup_ = nullptr;
  SoupCache* cache_ = nullptr;
  GCancellable* cancel_ = nullptr;
  std::map<std::string, Image> images_;
  std::map<std::string, std::unique_ptr<Video>> videos_;
  std::map<std::string, int> tried_;  // With the width asked for.
  std::set<GtkWidget*> tiles_;
  guint timer_ = 0;        // One for everything that moves.
  gint64 timer_due_ = 0;
  gint64 moved_ = 0;       // When it last ran.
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
  // Plays instead of the picture once it can. More than one address has spaces
  // in between, the best one first.
  std::string video;
  int width = 0;
  int height = 0;  // 0 follows the picture once it is there.
  double radius = 0;
  const char* icon = nullptr;  // Shown instead of a missing picture.
  double icon_size = 0;
  std::string initials;
  guint32 background = tint::kContainer;
  guint32 foreground = tint::kOnContainer;
  bool contain = false;  // Show all of it instead of filling the frame.
  bool clear = false;    // Nothing behind the picture.
  double shade = 0;  // How much darker it gets, for text on top.
};
GtkWidget* picture_new(ImageStore* images, const PictureOptions& options);
// What people wrote: a wrapping label that shows a picture for every U+FFFC in the text.
GtkWidget* picture_label_new(ImageStore* images, const std::string& text,
                             const std::vector<std::string>& pictures, int size);

// Right clicks, and the keys that stand for one. [open] gets the point inside
// the widget.
void connect_menu(GtkWidget* widget, std::function<void(double, double)> open);
void add_class(GtkWidget* widget, const char* name);
void set_class(GtkWidget* widget, const char* name, bool enabled);
void set_margin(GtkWidget* widget, int top, int right, int bottom, int left);
void clear_container(GtkWidget* container);
GtkWidget* label_new(const Words& text, const char* css_class);
// What a button says.
GtkWidget* caption_new(const Words& text);
// Takes as many lines as it needs.
GtkWidget* paragraph_new(const Words& text, const char* css_class);
void set_tip(GtkWidget* widget, const Words& text);
void set_placeholder(GtkWidget* entry, const Words& text);
GtkWidget* box_new(bool vertical, int spacing);
void append(GtkWidget* box, GtkWidget* child, bool expand = false);
GtkWidget* button_new(const char* css_class, GtkWidget* child,
                      std::function<void()> clicked);
void connect_clicked(GtkWidget* button, std::function<void()> clicked);

// The overlay's style sheet with every length multiplied.
std::string overlay_css(double scale);
// Lengths in a style sheet of the user, for the size of the overlay.
std::string scale_css(const std::string& css, double scale);
// Colours by the names they have in the app, such as "primary", and how round
// corners are: 1 as they are meant to be, 0 not at all.
void set_theme(const std::map<std::string, guint32>& colors, double corners);
double corner(double radius);
// Widgets with one of these classes are never shown.
void set_hidden_classes(const std::set<std::string>& names);

std::string trim_copy(const std::string& value);
std::string fold_case(const std::string& value);
std::string initials_for(const std::string& name);
// Empty unless the value is a plain https address.
std::string safe_https_url(const std::string& raw);
// Whether it is an address of Steam's servers.
bool image_host_allowed(const std::string& url);

#endif  // TINTCADE_OVERLAY_WIDGETS_H_
