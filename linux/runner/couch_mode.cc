#include "couch_mode.h"

#include "gamescope.h"
#include "own_session.h"
#include "pad_reader.h"
#include "quick_settings.h"
#include "power.h"

#include <algorithm>
#include <array>
#include <string>

namespace {

void tell_key(FlMethodChannel* channel, const char* what,
            const PadReader::Pad& pad) {
  g_autoptr(FlValue) message = fl_value_new_map();
  fl_value_set_string_take(message, "key", fl_value_new_string(what));
  fl_value_set_string_take(
      message, "kind", fl_value_new_string(pad_kind_name(pad.state.kind())));
  fl_value_set_string_take(message, "name",
                           fl_value_new_string(pad.name.c_str()));
  fl_method_channel_invoke_method(channel, "pad", message, nullptr, nullptr,
                                  nullptr);
}

void tell_state(FlMethodChannel* channel, const PadReader::Pad& pad) {
  g_autoptr(FlValue) message = fl_value_new_map();
  const auto text = [&](const char* key, const std::string& value) {
    fl_value_set_string_take(message, key, fl_value_new_string(value.c_str()));
  };
  text("id", pad.device);
  text("name", pad.name);
  text("kind", pad_kind_name(pad.state.kind()));
  fl_value_set_string_take(message, "vendor", fl_value_new_int(pad.vendor));
  fl_value_set_string_take(message, "product", fl_value_new_int(pad.product));
  // Sticks from -1 to 1; the others as the device counts them.
  FlValue* axes = fl_value_new_map();
  for (const auto& [axis, value] : pad.axes) {
    fl_value_set_take(axes, fl_value_new_int(axis),
                      fl_value_new_float(pad.state.has_range(axis)
                                             ? pad.state.part(axis, value)
                                             : value));
  }
  fl_value_set_string_take(message, "axes", axes);
  FlValue* buttons = fl_value_new_list();
  for (const int button : pad.buttons) {
    fl_value_append_take(buttons, fl_value_new_int(button));
  }
  fl_value_set_string_take(message, "buttons", buttons);
  fl_method_channel_invoke_method(channel, "pad-state", message, nullptr,
                                  nullptr, nullptr);
}

void tell_thumbs(FlMethodChannel* channel,
                 const std::array<deck::Thumb, 2>& thumbs) {
  g_autoptr(FlValue) message = fl_value_new_list();
  for (const deck::Thumb& thumb : thumbs) {
    FlValue* one = fl_value_new_list();
    fl_value_append_take(one, fl_value_new_bool(thumb.touched));
    fl_value_append_take(one, fl_value_new_bool(thumb.pressed));
    fl_value_append_take(one, fl_value_new_float(thumb.x));
    fl_value_append_take(one, fl_value_new_float(thumb.y));
    fl_value_append_take(message, one);
  }
  fl_method_channel_invoke_method(channel, "trackpads", message, nullptr,
                                  nullptr, nullptr);
}

GtkWindow* window_ = nullptr;
PadReader* pads_ = nullptr;

// How large the user wants everything.
double scale_ = 1;

// The size of the window, which has to fit on the screen as well.
void window_size(int* width, int* height) {
  double scale = scale_;
  GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(window_));
  if (scale > 1 && window != nullptr) {
    GdkMonitor* monitor = gdk_display_get_monitor_at_window(
        gdk_window_get_display(window), window);
    GdkRectangle area = {};
    if (monitor != nullptr) gdk_monitor_get_workarea(monitor, &area);
    if (area.width > 0 && area.height > 0) {
      scale = std::max(1.0, std::min({scale,
                                      area.width / double{kWindowWidth},
                                      area.height / double{kWindowHeight}}));
    }
  }
  *width = static_cast<int>(kWindowWidth * scale);
  *height = static_cast<int>(kWindowHeight * scale);
}

void set_fixed_size(bool fixed) {
  GdkGeometry geometry = {};
  window_size(&geometry.min_width, &geometry.min_height);
  geometry.max_width = geometry.min_width;
  geometry.max_height = geometry.min_height;
  gtk_window_set_geometry_hints(
      window_, nullptr, &geometry,
      fixed ? static_cast<GdkWindowHints>(GDK_HINT_MIN_SIZE | GDK_HINT_MAX_SIZE)
            : static_cast<GdkWindowHints>(0));
  gtk_window_set_resizable(window_, !fixed);
}

bool wanted_ = false;
bool full_ = false;
std::string screen_;

std::string plug_name(int monitor) {
  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  g_autofree gchar* name = gdk_screen_get_monitor_plug_name(
      gtk_window_get_screen(window_), monitor);
  G_GNUC_END_IGNORE_DEPRECATIONS
  return name == nullptr ? "" : name;
}

FlValue* screens() {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window_));
  FlValue* all = fl_value_new_list();
  for (int i = 0; i < gdk_display_get_n_monitors(display); ++i) {
    const gchar* model =
        gdk_monitor_get_model(gdk_display_get_monitor(display, i));
    FlValue* screen = fl_value_new_map();
    fl_value_set_string_take(screen, "name",
                             fl_value_new_string(plug_name(i).c_str()));
    fl_value_set_string_take(
        screen, "model", fl_value_new_string(model == nullptr ? "" : model));
    fl_value_append_take(all, screen);
  }
  return all;
}

void fill_screen() {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window_));
  for (int i = 0; i < gdk_display_get_n_monitors(display); ++i) {
    if (screen_.empty() || plug_name(i) != screen_) continue;
    gtk_window_fullscreen_on_monitor(window_, gtk_window_get_screen(window_),
                                     i);
    return;
  }
  gtk_window_fullscreen(window_);
}

gboolean back_to_size(gpointer) {
  if (!wanted_ && !full_) {
    int width = 0, height = 0;
    window_size(&width, &height);
    gtk_window_resize(window_, width, height);
    set_fixed_size(true);
  }
  return G_SOURCE_REMOVE;
}

// Wayland leaves fullscreen later than it is asked to. A size that is fixed
// before that would be the one of the screen.
gboolean on_state(GtkWidget*, GdkEventWindowState* event, gpointer) {
  const bool full = event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN;
  if (full_ && !full && !wanted_) g_idle_add(back_to_size, nullptr);
  full_ = full;
  return FALSE;
}

void set_fullscreen(bool on) {
  wanted_ = on;
  if (on) {
    // A window of one size cannot fill the screen.
    set_fixed_size(false);
    // The window manager has to know that before it is asked.
    gtk_container_check_resize(GTK_CONTAINER(window_));
    fill_screen();
    return;
  }
  gtk_window_unfullscreen(window_);
  if (!full_) back_to_size(nullptr);
}

void on_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* name = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);
  const bool on = arguments != nullptr &&
                  fl_value_get_type(arguments) == FL_VALUE_TYPE_BOOL &&
                  fl_value_get_bool(arguments);
  if (g_strcmp0(name, "fullscreen") == 0) {
    set_fullscreen(on);
  } else if (g_strcmp0(name, "screen") == 0) {
    screen_ = arguments != nullptr &&
                      fl_value_get_type(arguments) == FL_VALUE_TYPE_STRING
                  ? fl_value_get_string(arguments)
                  : "";
  } else if (g_strcmp0(name, "keepAwake") == 0) {
    power_keep_awake(on);
  } else if (g_strcmp0(name, "restScreen") == 0) {
    power_rest_screen(on);
  } else if (g_strcmp0(name, "screens") == 0) {
    g_autoptr(FlValue) all = screens();
    fl_method_call_respond_success(call, all, nullptr);
    return;
  } else if (g_strcmp0(name, "rumble") == 0) {
    if (arguments != nullptr &&
        fl_value_get_type(arguments) == FL_VALUE_TYPE_LIST &&
        fl_value_get_length(arguments) == 3) {
      const auto number = [&](size_t at) {
        FlValue* value = fl_value_get_list_value(arguments, at);
        switch (fl_value_get_type(value)) {
          case FL_VALUE_TYPE_FLOAT:
            return fl_value_get_float(value);
          case FL_VALUE_TYPE_INT:
            return static_cast<double>(fl_value_get_int(value));
          default:
            return 0.0;
        }
      };
      pads_->rumble(number(0), number(1), static_cast<int>(number(2)));
    }
  } else if (g_strcmp0(name, "scale") == 0) {
    const double scale = arguments != nullptr && fl_value_get_type(arguments) ==
                                                     FL_VALUE_TYPE_FLOAT
                             ? fl_value_get_float(arguments)
                             : 1;
    scale_ = std::clamp(scale, .5, 2.0);
    if (!wanted_ && !full_) {
      set_fixed_size(false);
      back_to_size(nullptr);
    }
  } else if (g_strcmp0(name, "front") == 0) {
    own_session_front(on);
  } else if (g_strcmp0(name, "quick-settings") == 0) {
    quick_settings_toggle(arguments);
  } else if (g_strcmp0(name, "pads") == 0) {
    on ? pads_->start() : pads_->stop();
    if (on && own_session_plays()) pads_->take(true);
  } else if (g_strcmp0(name, "watch-pads") == 0) {
    pads_->watch(on);
  } else if (g_strcmp0(name, "trackpads") == 0) {
    pads_->feel(on);
  } else if (g_strcmp0(name, "tick") == 0) {
    if (arguments != nullptr &&
        fl_value_get_type(arguments) == FL_VALUE_TYPE_LIST &&
        fl_value_get_length(arguments) == 2) {
      FlValue* side = fl_value_get_list_value(arguments, 0);
      FlValue* strong = fl_value_get_list_value(arguments, 1);
      if (fl_value_get_type(side) == FL_VALUE_TYPE_INT &&
          fl_value_get_type(strong) == FL_VALUE_TYPE_BOOL) {
        pads_->tick(fl_value_get_int(side) == 0 ? 0 : 1,
                    fl_value_get_bool(strong));
      }
    }
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

}  // namespace

void couch_mode_register(GtkWindow* window, FlBinaryMessenger* messenger) {
  window_ = window;
  g_signal_connect(window, "window-state-event", G_CALLBACK(on_state), nullptr);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      messenger, "tintcade/couch_mode", FL_METHOD_CODEC(codec));
  pads_ = new PadReader();
  pads_->copies_first = g_getenv("SteamGamepadUI") != nullptr;
  pads_->reads_deck = Gamescope::is_own_session();
  const auto on_button = [channel](bool quick) {
    if (quick_settings_close()) return;
    fl_method_channel_invoke_method(channel,
                                    quick ? "quick-button" : "steam-button",
                                    nullptr, nullptr, nullptr, nullptr);
  };
  own_session_listen(
      [channel](bool tintcade) {
        if (!tintcade) quick_settings_close();
        g_autoptr(FlValue) front = fl_value_new_bool(tintcade);
        fl_method_channel_invoke_method(channel, "front", front, nullptr,
                                        nullptr, nullptr);
      },
      on_button);
  pads_->on_key = [channel, on_button](const char* what,
                                       const PadReader::Pad& pad) {
    const bool quick = g_strcmp0(what, "quick") == 0;
    if (quick || g_strcmp0(what, "guide") == 0) {
      if (Gamescope::is_own_session() && is_system_button(what, pad)) {
        on_button(quick);
      }
      return;
    }
    if (g_strcmp0(what, "connected") != 0 && quick_settings_key(what)) return;
    tell_key(channel, what, pad);
  };
  pads_->on_state = [channel](const PadReader::Pad& pad) {
    tell_state(channel, pad);
  };
  pads_->on_thumbs = [channel](const std::array<deck::Thumb, 2>& thumbs) {
    tell_thumbs(channel, thumbs);
  };
  fl_method_channel_set_method_call_handler(channel, on_call, nullptr, nullptr);
}
