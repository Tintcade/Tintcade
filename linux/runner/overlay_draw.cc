#include "overlay_draw.h"

#include <fontconfig/fontconfig.h>

#include <algorithm>

namespace tint {
guint32 kText = 0xE6E0E9;
guint32 kMuted = 0xCAC4D0;
guint32 kPrimary = 0xD0BCFF;
guint32 kOnPrimary = 0x381E72;
guint32 kContainer = 0x4F378B;
guint32 kOnContainer = 0xEADDFF;
guint32 kTrack = 0x4A4458;
guint32 kMarker = 0xEFB8C8;
guint32 kRow = 0x36343B;
guint32 kEmpty = 0x2B2930;
}  // namespace tint

void set_color(cairo_t* cr, guint32 rgb, double alpha) {
  cairo_set_source_rgba(cr, ((rgb >> 16) & 0xff) / 255.0,
                        ((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0, alpha);
}

double corner_scale = 1;

double corner(double radius) { return radius * corner_scale; }

void rounded_rect_path(cairo_t* cr, double x, double y, double width,
                       double height, double radius) {
  radius = std::clamp(corner(radius), 0.0, std::min(width, height) / 2.0);
  cairo_new_sub_path(cr);
  cairo_arc(cr, x + width - radius, y + radius, radius, -G_PI / 2.0, 0);
  cairo_arc(cr, x + width - radius, y + height - radius, radius, 0, G_PI / 2.0);
  cairo_arc(cr, x + radius, y + height - radius, radius, G_PI / 2.0, G_PI);
  cairo_arc(cr, x + radius, y + radius, radius, G_PI, 3.0 * G_PI / 2.0);
  cairo_close_path(cr);
}

void add_app_font() {
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) return;
  g_autofree gchar* folder = g_path_get_dirname(executable);
  for (const char* bundle : {".", ".."}) {
    g_autofree gchar* font =
        g_build_filename(folder, bundle, "data", "flutter_assets", "assets",
                         "fonts", "GoogleSans.ttf", nullptr);
    if (!g_file_test(font, G_FILE_TEST_IS_REGULAR)) continue;
    FcConfigAppFontAddFile(nullptr, reinterpret_cast<const FcChar8*>(font));
    return;
  }
}
