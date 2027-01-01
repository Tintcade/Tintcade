#include "quick_settings.h"

#include <gdk/gdkx.h>
#include <glib-unix.h>

#include <csignal>
#include <string>
#include <unordered_map>
#include <utility>

#include "gamescope.h"
#include "overlay_draw.h"
#include "overlay_quick.h"
#include "overlay_words.h"

namespace {

QuickMenu* menu_ = nullptr;

gboolean on_window_key(GtkWidget*, GdkEventKey* event, gpointer) {
  if (!menu_->is_open()) return FALSE;
  if (event->type == GDK_KEY_PRESS) menu_->key(quick_key_name(event->keyval));
  return TRUE;
}

gboolean on_terminate(gpointer) {
  menu_->restore(true);
  if (GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr)) {
    g_dbus_connection_flush_sync(bus, nullptr, nullptr);
  }
  std::signal(SIGTERM, SIG_DFL);
  std::raise(SIGTERM);
  return G_SOURCE_REMOVE;
}

}  // namespace

GtkWidget* quick_settings_around(GtkWindow* window, GtkWidget* view) {
  if (!Gamescope::is_own_session()) return view;
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  add_app_font();
  menu_ = new QuickMenu(
      GDK_IS_X11_DISPLAY(display) ? new Gamescope(display) : nullptr,
      QuickMenu::kTintcade);
  menu_->on_close = [] { quick_settings_close(); };
  gtk_widget_set_no_show_all(menu_->widget(), TRUE);
  GtkWidget* both = gtk_overlay_new();
  gtk_container_add(GTK_CONTAINER(both), view);
  gtk_overlay_add_overlay(GTK_OVERLAY(both), menu_->widget());
  gtk_widget_show(both);
  g_signal_connect(window, "key-press-event", G_CALLBACK(on_window_key), nullptr);
  g_signal_connect(window, "key-release-event", G_CALLBACK(on_window_key), nullptr);
  g_unix_signal_add(SIGTERM, on_terminate, nullptr);
  menu_->apply();
  return both;
}

void quick_settings_toggle(FlValue* words) {
  if (menu_ == nullptr || quick_settings_close()) return;
  std::unordered_map<std::string, std::string> texts;
  if (words != nullptr && fl_value_get_type(words) == FL_VALUE_TYPE_MAP) {
    for (size_t i = 0; i < fl_value_get_length(words); ++i) {
      FlValue* from = fl_value_get_map_key(words, i);
      FlValue* to = fl_value_get_map_value(words, i);
      if (fl_value_get_type(from) != FL_VALUE_TYPE_STRING ||
          fl_value_get_type(to) != FL_VALUE_TYPE_STRING) {
        continue;
      }
      texts[fl_value_get_string(from)] = fl_value_get_string(to);
    }
  }
  set_words("", std::move(texts));
  menu_->open();
  gtk_widget_show(menu_->widget());
}

bool quick_settings_close() {
  if (menu_ == nullptr || !menu_->is_open()) return false;
  menu_->close();
  gtk_widget_hide(menu_->widget());
  return true;
}

bool quick_settings_key(const char* what) {
  if (menu_ == nullptr || !menu_->is_open()) return false;
  menu_->key(what);
  return true;
}
