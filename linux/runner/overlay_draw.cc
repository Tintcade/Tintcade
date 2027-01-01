#include "overlay_draw.h"

#include <fontconfig/fontconfig.h>

#include <algorithm>
#include <cstring>

#include "overlay_icons.h"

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

namespace {

const char* icon_path(const char* name) {
  for (const OverlayIcon& icon : kOverlayIcons) {
    if (std::strcmp(icon.name, name) == 0) return icon.path;
  }
  return "";
}

void append_path(cairo_t* cr, const char* p) {
  double v[6];
  while (*p != '\0') {
    const char command = *p++;
    const int count = command == 'C' ? 6 : command == 'Q' ? 4 : command == 'Z' ? 0 : 2;
    for (int i = 0; i < count; ++i) {
      char* end = nullptr;
      v[i] = g_ascii_strtod(p, &end);
      if (end == p) return;
      p = end;
    }
    switch (command) {
      case 'M':
        cairo_move_to(cr, v[0], v[1]);
        break;
      case 'L':
        cairo_line_to(cr, v[0], v[1]);
        break;
      case 'C':
        cairo_curve_to(cr, v[0], v[1], v[2], v[3], v[4], v[5]);
        break;
      case 'Q': {
        double x = 0, y = 0;
        cairo_get_current_point(cr, &x, &y);
        cairo_curve_to(cr, x + (v[0] - x) * 2 / 3, y + (v[1] - y) * 2 / 3,
                       v[2] + (v[0] - v[2]) * 2 / 3, v[3] + (v[1] - v[3]) * 2 / 3,
                       v[2], v[3]);
        break;
      }
      case 'Z':
        cairo_close_path(cr);
        break;
      default:
        return;
    }
  }
}

}  // namespace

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

void draw_icon(cairo_t* cr, const char* name, double x, double y, double size,
               guint32 rgb) {
  cairo_save(cr);
  cairo_translate(cr, x, y);
  cairo_scale(cr, size / 24.0, size / 24.0);
  cairo_new_path(cr);
  append_path(cr, icon_path(name));
  set_color(cr, rgb);
  cairo_fill(cr);
  cairo_restore(cr);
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
