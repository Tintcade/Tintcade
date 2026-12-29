#include "overlay_widgets.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <utility>
#include <vector>

#include "overlay_icons.h"

namespace {

constexpr size_t kMaxImages = 160;
constexpr gsize kMaxImageBytes = 8u * 1024u * 1024u;

struct ImageFetch {
  ImageStore* images;
  std::string source;
  SoupMessage* message;
};

struct Picture {
  ImageStore* images;
  PictureOptions options;
};

bool ends_with(const std::string& value, const std::string& suffix) {
  return value.size() >= suffix.size() &&
         value.compare(value.size() - suffix.size(), suffix.size(), suffix) == 0;
}

bool image_host_allowed(const std::string& url) {
  const std::string valid = safe_https_url(url);
  if (valid.empty()) return false;
  std::string host = valid.substr(8, valid.find_first_of("/?#", 8) - 8);
  if (host.find('@') != std::string::npos) return false;
  for (char& c : host) c = g_ascii_tolower(c);
  for (const char* suffix :
       {"steamstatic.com", "steampowered.com", "steamcommunity.com",
        "steamusercontent.com", "akamaihd.net"}) {
    if (host == suffix || ends_with(host, std::string(".") + suffix)) return true;
  }
  return false;
}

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

struct Icon {
  const char* name;
  guint32 rgb;
};

gboolean on_icon_draw(GtkWidget* widget, cairo_t* cr, gpointer data) {
  const auto* icon = static_cast<Icon*>(data);
  const double width = gtk_widget_get_allocated_width(widget);
  const double height = gtk_widget_get_allocated_height(widget);
  const double size = std::min(width, height);
  draw_icon(cr, icon->name, (width - size) / 2, (height - size) / 2, size,
            icon->rgb);
  return TRUE;
}

void draw_initials(cairo_t* cr, GtkWidget* widget, const std::string& text,
                   double size, guint32 rgb, double width, double height) {
  PangoLayout* layout = gtk_widget_create_pango_layout(widget, text.c_str());
  PangoFontDescription* font = pango_font_description_new();
  pango_font_description_set_weight(font, PANGO_WEIGHT_BOLD);
  pango_font_description_set_absolute_size(font, size * PANGO_SCALE);
  pango_layout_set_font_description(layout, font);
  pango_font_description_free(font);
  int text_width = 0, text_height = 0;
  pango_layout_get_pixel_size(layout, &text_width, &text_height);
  set_color(cr, rgb);
  cairo_move_to(cr, (width - text_width) / 2.0, (height - text_height) / 2.0);
  pango_cairo_show_layout(cr, layout);
  g_object_unref(layout);
}

gboolean on_picture_draw(GtkWidget* widget, cairo_t* cr, gpointer data) {
  auto* picture = static_cast<Picture*>(data);
  const PictureOptions& options = picture->options;
  const double width = gtk_widget_get_allocated_width(widget);
  const double height = gtk_widget_get_allocated_height(widget);
  // Only what is actually on screen gets loaded.
  picture->images->request(options.source, std::max(options.width, 1));
  GdkPixbuf* pixbuf = picture->images->find(options.source);
  rounded_rect_path(cr, 0, 0, width, height, options.radius);
  cairo_clip(cr);
  if (pixbuf == nullptr || !options.contain) {
    set_color(cr, options.background);
    cairo_paint(cr);
  }
  if (pixbuf != nullptr) {
    const double pw = gdk_pixbuf_get_width(pixbuf);
    const double ph = gdk_pixbuf_get_height(pixbuf);
    const double scale = options.contain ? std::min(width / pw, height / ph)
                                         : std::max(width / pw, height / ph);
    cairo_translate(cr, (width - pw * scale) / 2, (height - ph * scale) / 2);
    cairo_scale(cr, scale, scale);
    gdk_cairo_set_source_pixbuf(cr, pixbuf, 0, 0);
    cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
    cairo_paint(cr);
  } else if (!options.initials.empty()) {
    draw_initials(cr, widget, options.initials, height * 0.4, options.foreground,
                  width, height);
  } else if (options.icon != nullptr) {
    const double size = options.icon_size;
    draw_icon(cr, options.icon, (width - size) / 2, (height - size) / 2, size,
              options.foreground);
  }
  return TRUE;
}

// A picture without a fixed height gets one as soon as its shape is known.
void fit_picture(GtkWidget* widget, const Picture& picture) {
  if (picture.options.height > 0) return;
  GdkPixbuf* pixbuf = picture.images->find(picture.options.source);
  if (pixbuf == nullptr) return;
  const double pw = gdk_pixbuf_get_width(pixbuf);
  const double ph = gdk_pixbuf_get_height(pixbuf);
  // Small pictures stay small instead of turning blurry.
  const int width = std::min<double>(picture.options.width, pw);
  gtk_widget_set_size_request(
      widget, width, std::max<int>(1, std::lround(width * ph / pw)));
}

}  // namespace

ImageStore::~ImageStore() {
  if (cancel_ != nullptr) {
    g_cancellable_cancel(cancel_);
    g_object_unref(cancel_);
  }
  if (soup_ != nullptr) g_object_unref(soup_);
  for (auto& image : images_) g_object_unref(image.second);
}

GdkPixbuf* ImageStore::find(const std::string& source) {
  const auto image = images_.find(source);
  return image == images_.end() ? nullptr : image->second;
}

void ImageStore::release() {
  std::set<std::string> used;
  for (GtkWidget* tile : tiles_) {
    auto* picture =
        static_cast<Picture*>(g_object_get_data(G_OBJECT(tile), "picture"));
    if (picture != nullptr) used.insert(picture->options.source);
  }
  for (auto image = images_.begin(); image != images_.end();) {
    if (used.count(image->first) != 0) {
      ++image;
      continue;
    }
    g_object_unref(image->second);
    tried_.erase(image->first);
    image = images_.erase(image);
  }
}

void ImageStore::store(const std::string& source, GdkPixbuf* pixbuf) {
  if (images_.size() >= kMaxImages) release();
  GdkPixbuf*& image = images_[source];
  if (image != nullptr) g_object_unref(image);
  image = pixbuf;
  for (GtkWidget* tile : tiles_) {
    auto* picture =
        static_cast<Picture*>(g_object_get_data(G_OBJECT(tile), "picture"));
    if (picture == nullptr) {  // A label with pictures.
      gtk_widget_queue_draw(tile);
      continue;
    }
    if (picture->options.source != source) continue;
    fit_picture(tile, *picture);
    gtk_widget_queue_draw(tile);
  }
}

void ImageStore::on_loaded(GObject* object, GAsyncResult* result, gpointer data) {
  auto* fetch = static_cast<ImageFetch*>(data);
  GError* error = nullptr;
  GBytes* bytes = soup_session_send_and_read_finish(SOUP_SESSION(object), result,
                                                    &error);
  const guint status = soup_message_get_status(fetch->message);
  GdkPixbuf* pixbuf = nullptr;
  if (bytes != nullptr && status >= 200 && status < 300 &&
      g_bytes_get_size(bytes) <= kMaxImageBytes) {
    GInputStream* stream = g_memory_input_stream_new_from_bytes(bytes);
    pixbuf = gdk_pixbuf_new_from_stream(stream, nullptr, nullptr);
    g_object_unref(stream);
  }
  // The store is gone when the request was cancelled.
  const bool cancelled =
      error != nullptr && g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED);
  if (pixbuf != nullptr) {
    cancelled ? g_object_unref(pixbuf) : fetch->images->store(fetch->source, pixbuf);
  }
  g_clear_error(&error);
  if (bytes != nullptr) g_bytes_unref(bytes);
  g_object_unref(fetch->message);
  delete fetch;
}

void ImageStore::request(const std::string& source, int width) {
  if (source.empty()) return;
  const auto tried = tried_.insert({source, width});
  if (!tried.second) {
    if (source[0] != '/' || width <= tried.first->second) return;
    tried.first->second = width;
  }
  if (source[0] == '/') {
    GdkPixbuf* pixbuf =
        gdk_pixbuf_new_from_file_at_scale(source.c_str(), width, -1, TRUE, nullptr);
    if (pixbuf != nullptr) store(source, pixbuf);
    return;
  }
  if (!image_host_allowed(source) &&
      (source != trusted || safe_https_url(source).empty())) {
    return;
  }
  if (soup_ == nullptr) {
    soup_ = soup_session_new();
    cancel_ = g_cancellable_new();
    soup_session_set_timeout(soup_, 12);
    soup_session_set_idle_timeout(soup_, 8);
  }
  SoupMessage* message = soup_message_new(SOUP_METHOD_GET, source.c_str());
  if (message == nullptr) return;
  SoupMessageHeaders* headers = soup_message_get_request_headers(message);
  soup_message_headers_replace(headers, "User-Agent", "Tintcade/1.0");
  soup_message_headers_replace(headers, "Accept", "image/*");
  soup_session_send_and_read_async(soup_, message, G_PRIORITY_DEFAULT, cancel_,
                                   on_loaded,
                                   new ImageFetch{this, source, message});
}

double ease_out_cubic(double t) { return 1 - std::pow(1 - t, 3); }

double ease_out_quint(double t) { return 1 - std::pow(1 - t, 5); }

double ease_out_expo(double t) { return t >= 1 ? 1 : 1 - std::pow(2, -10 * t); }

double ease_out_back(double t) {
  constexpr double k = 1.70158;
  return 1 + (k + 1) * std::pow(t - 1, 3) + k * std::pow(t - 1, 2);
}

namespace {

struct Moving {
  Motion motion;
  double opacity = 1;  // Once it is there.
  gint64 start = 0;
  int x = 0, y = 0;
  guint tick = 0;
  gulong draw = 0;
};

constexpr char kMoving[] = "moving";

Moving* moving(GtkWidget* widget) {
  return static_cast<Moving*>(g_object_get_data(G_OBJECT(widget), kMoving));
}

gboolean on_moving_draw(GtkWidget* widget, cairo_t* cr, gpointer data) {
  const auto* state = static_cast<Moving*>(data);
  // GTK undoes this after every handler, so the widget is drawn in here.
  cairo_translate(cr, state->x, state->y);
  GTK_WIDGET_GET_CLASS(widget)->draw(widget, cr);
  return TRUE;
}

// Where a widget may draw. It grows while the widget is on its way.
void set_reach(GtkWidget* widget, double x, double y) {
  GtkAllocation area;
  gtk_widget_get_allocation(widget, &area);
  const int dx = std::ceil(std::abs(x)), dy = std::ceil(std::abs(y));
  area.x -= dx;
  area.y -= dy;
  area.width += 2 * dx;
  area.height += 2 * dy;
  gtk_widget_set_clip(widget, &area);
}

gboolean on_moving_frame(GtkWidget* widget, GdkFrameClock* clock, gpointer data) {
  auto* state = static_cast<Moving*>(data);
  const gint64 now = gdk_frame_clock_get_frame_time(clock);
  if (state->start == 0) state->start = now + state->motion.delay * 1000;
  const double t = std::clamp(
      (now - state->start) / (state->motion.duration * 1000.0), 0.0, 1.0);
  // Closed before it was there.
  const bool hidden = !gtk_widget_get_visible(widget);
  if (t >= 1 || hidden) {
    const double opacity = state->opacity;
    state->tick = 0;  // Returning removes it.
    g_signal_handler_disconnect(widget, state->draw);
    g_object_set_data(G_OBJECT(widget), kMoving, nullptr);
    gtk_widget_set_opacity(widget, opacity);
    if (hidden) return G_SOURCE_REMOVE;  // GTK has no area for it.
    gtk_widget_queue_draw(widget);
    set_reach(widget, 0, 0);
    return G_SOURCE_REMOVE;
  }
  const double left = 1 - state->motion.ease(t);
  state->x = std::lround(state->motion.x * left);
  state->y = std::lround(state->motion.y * left);
  set_reach(widget, state->motion.x, state->motion.y);
  gtk_widget_set_opacity(widget, state->opacity * ease_out_cubic(t));
  gtk_widget_queue_draw(widget);
  return G_SOURCE_CONTINUE;
}

}  // namespace

void animate_in(GtkWidget* widget, const Motion& motion) {
  gboolean enabled = TRUE;
  g_object_get(gtk_widget_get_settings(widget), "gtk-enable-animations", &enabled,
               nullptr);
  if (!enabled) return;
  Moving* state = moving(widget);
  if (state == nullptr) {
    state = new Moving();
    state->opacity = gtk_widget_get_opacity(widget);
    state->draw =
        g_signal_connect(widget, "draw", G_CALLBACK(on_moving_draw), state);
    state->tick = gtk_widget_add_tick_callback(widget, on_moving_frame, state,
                                               nullptr);
    g_object_set_data_full(G_OBJECT(widget), kMoving, state, [](gpointer data) {
      delete static_cast<Moving*>(data);
    });
  }
  state->motion = motion;
  state->start = 0;
  state->x = std::lround(motion.x);
  state->y = std::lround(motion.y);
  gtk_widget_set_opacity(widget, 0);
}

void set_opacity(GtkWidget* widget, double opacity) {
  if (Moving* state = moving(widget)) {
    state->opacity = opacity;
  } else {
    gtk_widget_set_opacity(widget, opacity);
  }
}

void set_color(cairo_t* cr, guint32 rgb, double alpha) {
  cairo_set_source_rgba(cr, ((rgb >> 16) & 0xff) / 255.0,
                        ((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0, alpha);
}

void rounded_rect_path(cairo_t* cr, double x, double y, double width,
                       double height, double radius) {
  radius = std::clamp(radius, 0.0, std::min(width, height) / 2.0);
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

GtkWidget* icon_new(const char* name, int size, guint32 rgb) {
  GtkWidget* area = gtk_drawing_area_new();
  gtk_widget_set_size_request(area, size, size);
  gtk_widget_set_halign(area, GTK_ALIGN_CENTER);
  gtk_widget_set_valign(area, GTK_ALIGN_CENTER);
  g_signal_connect_data(
      area, "draw", G_CALLBACK(on_icon_draw), new Icon{name, rgb},
      [](gpointer data, GClosure*) { delete static_cast<Icon*>(data); },
      static_cast<GConnectFlags>(0));
  return area;
}

GtkWidget* picture_new(ImageStore* images, const PictureOptions& options) {
  GtkWidget* area = gtk_drawing_area_new();
  gtk_widget_set_size_request(area, options.width,
                              options.height > 0 ? options.height : 1);
  gtk_widget_set_halign(area, GTK_ALIGN_CENTER);
  gtk_widget_set_valign(area, GTK_ALIGN_CENTER);
  auto* picture = new Picture{images, options};
  g_object_set_data(G_OBJECT(area), "picture", picture);
  images->add(area);
  fit_picture(area, *picture);
  g_signal_connect(area, "draw", G_CALLBACK(on_picture_draw), picture);
  g_signal_connect(area, "destroy",
                   G_CALLBACK(+[](GtkWidget* widget, gpointer data) {
                     auto* picture = static_cast<Picture*>(data);
                     g_signal_handlers_disconnect_by_data(widget, data);
                     picture->images->remove(widget);
                     delete picture;
                   }),
                   picture);
  return area;
}

namespace {

struct InlinePicture {
  ImageStore* images;
  std::string source;
};

void draw_inline_picture(cairo_t* cr, PangoAttrShape* shape, gboolean do_path,
                         gpointer) {
  const auto* picture = static_cast<InlinePicture*>(shape->data);
  double x = 0, y = 0;
  cairo_get_current_point(cr, &x, &y);
  const double size = shape->ink_rect.width / static_cast<double>(PANGO_SCALE);
  y += shape->ink_rect.y / static_cast<double>(PANGO_SCALE);
  if (do_path) return;
  picture->images->request(picture->source, static_cast<int>(size));
  GdkPixbuf* pixbuf = picture->images->find(picture->source);
  if (pixbuf == nullptr) return;
  cairo_save(cr);
  cairo_translate(cr, x, y);
  const double scale = size / std::max(gdk_pixbuf_get_width(pixbuf),
                                       gdk_pixbuf_get_height(pixbuf));
  cairo_scale(cr, scale, scale);
  gdk_cairo_set_source_pixbuf(cr, pixbuf, 0, 0);
  cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
  cairo_paint(cr);
  cairo_restore(cr);
}

}  // namespace

GtkWidget* picture_label_new(ImageStore* images, const std::string& text,
                             const std::vector<std::string>& pictures, int size) {
  GtkWidget* label = gtk_label_new(text.c_str());
  if (pictures.empty()) return label;
  pango_cairo_context_set_shape_renderer(gtk_widget_get_pango_context(label),
                                         draw_inline_picture, nullptr, nullptr);
  PangoAttrList* attributes = pango_attr_list_new();
  const std::string mark = "\xEF\xBF\xBC";
  size_t at = 0;
  for (const std::string& source : pictures) {
    at = text.find(mark, at);
    if (at == std::string::npos) break;
    const PangoRectangle area{0, -size * PANGO_SCALE * 4 / 5, size * PANGO_SCALE,
                              size * PANGO_SCALE};
    PangoAttribute* shape = pango_attr_shape_new_with_data(
        &area, &area, new InlinePicture{images, source},
        [](gconstpointer data) -> gpointer {
          return new InlinePicture(*static_cast<const InlinePicture*>(data));
        },
        [](gpointer data) { delete static_cast<InlinePicture*>(data); });
    shape->start_index = at;
    at += mark.size();
    shape->end_index = at;
    pango_attr_list_insert(attributes, shape);
  }
  gtk_label_set_attributes(GTK_LABEL(label), attributes);
  pango_attr_list_unref(attributes);
  images->add(label);
  g_signal_connect(label, "destroy",
                   G_CALLBACK(+[](GtkWidget* widget, gpointer data) {
                     static_cast<ImageStore*>(data)->remove(widget);
                   }),
                   images);
  return label;
}

void add_class(GtkWidget* widget, const char* name) {
  gtk_style_context_add_class(gtk_widget_get_style_context(widget), name);
}

void set_class(GtkWidget* widget, const char* name, bool enabled) {
  GtkStyleContext* context = gtk_widget_get_style_context(widget);
  enabled ? gtk_style_context_add_class(context, name)
          : gtk_style_context_remove_class(context, name);
}

void set_margin(GtkWidget* widget, int top, int right, int bottom, int left) {
  gtk_widget_set_margin_top(widget, top);
  gtk_widget_set_margin_end(widget, right);
  gtk_widget_set_margin_bottom(widget, bottom);
  gtk_widget_set_margin_start(widget, left);
}

void clear_container(GtkWidget* container) {
  gtk_container_foreach(
      GTK_CONTAINER(container),
      [](GtkWidget* child, gpointer) { gtk_widget_destroy(child); }, nullptr);
}

GtkWidget* label_new(const std::string& text, const char* css_class) {
  GtkWidget* label = gtk_label_new(text.c_str());
  gtk_label_set_xalign(GTK_LABEL(label), 0);
  gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
  gtk_label_set_single_line_mode(GTK_LABEL(label), TRUE);
  add_class(label, css_class);
  return label;
}

GtkWidget* paragraph_new(const std::string& text, const char* css_class) {
  GtkWidget* label = gtk_label_new(text.c_str());
  gtk_label_set_xalign(GTK_LABEL(label), 0);
  gtk_label_set_line_wrap(GTK_LABEL(label), TRUE);
  gtk_label_set_line_wrap_mode(GTK_LABEL(label), PANGO_WRAP_WORD_CHAR);
  // Without this the text asks for its full width and widens the panel.
  gtk_label_set_max_width_chars(GTK_LABEL(label), 1);
  gtk_widget_set_hexpand(label, TRUE);
  gtk_widget_set_halign(label, GTK_ALIGN_FILL);
  add_class(label, css_class);
  return label;
}

GtkWidget* box_new(bool vertical, int spacing) {
  return gtk_box_new(
      vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL, spacing);
}

void append(GtkWidget* box, GtkWidget* child, bool expand) {
  gtk_box_pack_start(GTK_BOX(box), child, expand, expand, 0);
}

void connect_clicked(GtkWidget* button, std::function<void()> clicked) {
  g_signal_connect_data(
      button, "clicked",
      G_CALLBACK(+[](GtkButton*, gpointer data) {
        (*static_cast<std::function<void()>*>(data))();
      }),
      new std::function<void()>(std::move(clicked)),
      [](gpointer data, GClosure*) {
        delete static_cast<std::function<void()>*>(data);
      },
      static_cast<GConnectFlags>(0));
}

void connect_menu(GtkWidget* widget, std::function<void(double, double)> open) {
  using Open = std::function<void(double, double)>;
  auto* shared = new Open(std::move(open));
  g_signal_connect_data(
      widget, "button-press-event",
      G_CALLBACK(+[](GtkWidget*, GdkEventButton* event, gpointer data) -> gboolean {
        if (!gdk_event_triggers_context_menu(reinterpret_cast<GdkEvent*>(event))) {
          return FALSE;
        }
        (*static_cast<Open*>(data))(event->x, event->y);
        return TRUE;
      }),
      shared, [](gpointer data, GClosure*) { delete static_cast<Open*>(data); },
      static_cast<GConnectFlags>(0));
  // The menu key and Shift+F10.
  g_signal_connect(widget, "popup-menu",
                   G_CALLBACK(+[](GtkWidget* widget, gpointer data) -> gboolean {
                     (*static_cast<Open*>(data))(
                         gtk_widget_get_allocated_width(widget) / 2.0,
                         gtk_widget_get_allocated_height(widget) / 2.0);
                     return TRUE;
                   }),
                   shared);
}

GtkWidget* button_new(const char* css_class, GtkWidget* child,
                      std::function<void()> clicked) {
  GtkWidget* button = gtk_button_new();
  add_class(button, css_class);
  gtk_widget_set_focus_on_click(button, FALSE);
  if (child != nullptr) gtk_container_add(GTK_CONTAINER(button), child);
  connect_clicked(button, std::move(clicked));
  return button;
}

std::string trim_copy(const std::string& value) {
  const char* space = " \t\r\n";
  const size_t start = value.find_first_not_of(space);
  if (start == std::string::npos) return "";
  return value.substr(start, value.find_last_not_of(space) - start + 1);
}

std::string fold_case(const std::string& value) {
  gchar* folded = g_utf8_casefold(value.c_str(), -1);
  std::string out = folded;
  g_free(folded);
  return out;
}

std::string initials_for(const std::string& name) {
  std::string result;
  int words = 0;
  bool start = true;
  for (const char* p = name.c_str(); *p != '\0' && words < 2;
       p = g_utf8_next_char(p)) {
    const gunichar c = g_utf8_get_char(p);
    if (g_unichar_isspace(c)) {
      start = true;
    } else if (start) {
      char buffer[6];
      result.append(buffer, g_unichar_to_utf8(g_unichar_toupper(c), buffer));
      start = false;
      ++words;
    }
  }
  return result.empty() ? "?" : result;
}

std::string safe_https_url(const std::string& raw) {
  const std::string value = trim_copy(raw);
  if (value.compare(0, 8, "https://") != 0) return "";
  for (unsigned char c : value) {
    if (c <= 0x20 || c == '"' || c == '\'' || c == '<' || c == '>' || c == '`') {
      return "";
    }
  }
  return value.size() > 8 && value[8] != '/' ? value : "";
}

static const char kCss[] = R"CSS(
* {
  font-family: "Google Sans", "Roboto", "Noto Sans", sans-serif;
  text-shadow: none;
  -gtk-icon-shadow: none;
}
window { background-color: transparent; }
.scrim { background-color: rgba(11, 10, 15, 0.55); }
.game-title { font-size: 26px; font-weight: 700; color: #e6e0e9; }
.session, .shortcut { font-size: 14px; color: #cac4d0; }
.view-button { padding: 0 6px; min-height: 22px; border-radius: 8px; }
.view-button:hover { background-color: rgba(230, 224, 233, 0.14); }
.clock { font-size: 16px; font-weight: 500; color: #e6e0e9; }
button, entry {
  background-image: none;
  background-color: transparent;
  border: none;
  box-shadow: none;
  outline: none;
  padding: 0;
  margin: 0;
  min-width: 0;
  min-height: 0;
}
button.pill {
  background-color: #211f26;
  border-radius: 24px;
  padding: 0 24px;
}
button.pill:hover { background-color: #2f2d35; }
.panel {
  background-color: rgba(33, 31, 38, 0.97);
  border-radius: 28px;
}
.strip { background-color: rgba(33, 31, 38, 0.9); border-radius: 24px; }
.panel-title { font-size: 16px; font-weight: 500; color: #e6e0e9; }
button.icon-button { border-radius: 10px; }
button.icon-button:hover { background-color: rgba(230, 224, 233, 0.12); }
button.icon-button.on { background-color: #d0bcff; }
button.icon-button:focus, button.row:focus, button.pill:focus,
button.view-button:focus { box-shadow: inset 0 0 0 2px #d0bcff; }
.row { background-color: #36343b; border-radius: 16px; }
button.row:hover { background-color: #423f48; }
.popup-menu { background-color: #2f2d35; border-radius: 16px; padding: 6px; }
button.menu-item { border-radius: 10px; min-height: 40px; padding: 0 12px; }
button.menu-item:hover, button.menu-item:focus { background-color: #423f48; }
.row-title { font-size: 15px; color: #e6e0e9; }
.row-sub { font-size: 12px; color: #cac4d0; }
button.card { border-radius: 20px; }
button.card:hover { background-color: rgba(230, 224, 233, 0.1); }
button.card:focus { box-shadow: inset 0 0 0 2px #d0bcff; }
.big { font-size: 30px; font-weight: 700; color: #d0bcff; }
.field {
  background-color: #141218;
  border-radius: 22px;
  color: #e6e0e9;
  caret-color: #d0bcff;
  font-size: 14px;
  min-height: 44px;
  padding: 0 20px;
}
entry.field:focus { box-shadow: inset 0 0 0 2px #4f378b; }
entry selection, textview text selection {
  background-color: #4f378b;
  color: #eaddff;
}
entry image { color: #cac4d0; }
.message { min-height: 52px; border-radius: 26px; color: #cac4d0; }
button.message:hover { background-color: #201d26; color: #e6e0e9; }
.bubble {
  background-color: rgba(230, 224, 233, 0.12);
  border-radius: 18px;
  color: #e6e0e9;
  font-size: 14px;
  padding: 8px 14px;
}
.picture-button { border-radius: 12px; padding: 4px; }
.picture-button:hover { background-color: rgba(230, 224, 233, 0.12); }
.bubble.mine { background-color: #4f378b; color: #eaddff; }
.article-title { font-size: 24px; font-weight: 700; color: #e6e0e9; }
.article-heading { font-size: 18px; font-weight: 700; color: #e6e0e9; }
.article-text { font-size: 15px; color: #d6d0da; }
.article-by { font-size: 13px; font-weight: 700; color: #d0bcff; }
.hint { font-size: 14px; color: #cac4d0; }
.section { font-size: 16px; font-weight: 500; color: #e6e0e9; }
.group-name { font-size: 13px; font-weight: 700; color: #cac4d0; }
button.group { border-radius: 10px; padding: 4px 6px; }
button.group:hover { background-color: rgba(230, 224, 233, 0.1); }
.badge {
  background-color: #efb8c8;
  color: #492532;
  border-radius: 10px;
  min-width: 8px;
  min-height: 20px;
  padding: 0 6px;
  font-size: 12px;
  font-weight: 700;
}
button.choice {
  background-color: #36343b;
  color: #cac4d0;
  border-radius: 16px;
  min-height: 32px;
  padding: 0 14px;
  font-size: 13px;
}
button.choice:hover { background-color: #423f48; }
button.choice.on { background-color: #d0bcff; color: #381e72; }
button.group:focus, button.choice:focus { box-shadow: inset 0 0 0 2px #d0bcff; }
button.choice.on:focus { box-shadow: inset 0 0 0 2px #381e72; }
.metric { font-size: 11px; color: #cac4d0; }
.metric-value { font-size: 22px; font-weight: 700; color: #e6e0e9; }
.metric-value.narrow { font-size: 18px; }
button.filled {
  background-color: #d0bcff;
  color: #381e72;
  border-radius: 24px;
  min-height: 48px;
  padding: 0 32px;
  font-size: 15px;
  font-weight: 700;
}
button.filled:hover { background-color: #ddceff; }
button.tonal {
  background-color: #4a4458;
  color: #e6e0e9;
  border-radius: 24px;
  min-height: 48px;
  padding: 0 24px;
  font-size: 15px;
  font-weight: 500;
}
button.tonal:hover { background-color: #575066; }
entry.note-title { font-size: 20px; font-weight: 700; color: #e6e0e9; }
textview, textview text {
  background-color: transparent;
  color: #e6e0e9;
  caret-color: #d0bcff;
  font-size: 15px;
}
.track-title { font-size: 22px; font-weight: 700; color: #e6e0e9; }
.track-artist { font-size: 14px; color: #cac4d0; }
scrolledwindow, viewport { background-color: transparent; border: none; }
scrolledwindow undershoot, scrolledwindow overshoot { background: none; }
scrollbar { background-color: transparent; border: none; }
scrollbar slider {
  min-width: 6px;
  min-height: 24px;
  border-radius: 99px;
  border: none;
  background-color: rgba(202, 196, 208, 0.4);
}
scale { padding: 0; min-width: 0; }
scale trough {
  min-height: 8px;
  border: none;
  border-radius: 4px;
  background-image: none;
  background-color: #4a4458;
}
scale highlight {
  border: none;
  border-radius: 4px;
  background-image: none;
  background-color: #d0bcff;
}
scale slider {
  min-width: 16px;
  min-height: 16px;
  margin: -4px;
  border: none;
  border-radius: 8px;
  box-shadow: none;
  background-image: none;
  background-color: #eaddff;
}
.notice {
  background-color: rgba(47, 45, 53, 0.98);
  border-radius: 20px;
  padding: 12px 20px 12px 14px;
}
tooltip { background-color: #36343b; border-radius: 10px; }
tooltip * { font-size: 13px; color: #e6e0e9; }
)CSS";

std::string overlay_css(double scale) {
  std::string out;
  for (const char* p = kCss; *p != '\0';) {
    char* end = nullptr;
    const bool number =
        g_ascii_isdigit(*p) &&
        (p == kCss || (!g_ascii_isalnum(p[-1]) && p[-1] != '#' && p[-1] != '.'));
    const double value = number ? g_ascii_strtod(p, &end) : 0;
    if (number && end[0] == 'p' && end[1] == 'x') {
      out += std::to_string(std::max(1L, std::lround(value * scale))) + "px";
      p = end + 2;
    } else if (number) {
      out.append(p, end - p);
      p = end;
    } else {
      out += *p++;
    }
  }
  return out;
}
