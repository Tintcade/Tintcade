#ifndef TINTCADE_OVERLAY_DRAW_H_
#define TINTCADE_OVERLAY_DRAW_H_

#include <gtk/gtk.h>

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

// How round corners are, compared to how they are meant to be.
extern double corner_scale;

double corner(double radius);
void set_color(cairo_t* cr, guint32 rgb, double alpha = 1.0);
void rounded_rect_path(cairo_t* cr, double x, double y, double width,
                       double height, double radius);

// Draws an icon from overlay_icons.h into a square.
void draw_icon(cairo_t* cr, const char* name, double x, double y, double size,
               guint32 rgb);

// The font the rest of Tintcade uses ships with the app.
void add_app_font();

#endif  // TINTCADE_OVERLAY_DRAW_H_
