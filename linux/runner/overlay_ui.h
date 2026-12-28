#ifndef TINTCADE_OVERLAY_UI_H_
#define TINTCADE_OVERLAY_UI_H_

#include <gtk/gtk.h>
#include <json-glib/json-glib.h>

struct OverlayUi;

struct OverlayUiCallbacks {
  void (*request_profile)(const char* id, gpointer user_data) = nullptr;
  void (*open_url)(const char* url, gpointer user_data) = nullptr;
  void (*close)(gpointer user_data) = nullptr;
  void (*log)(const char* message, gpointer user_data) = nullptr;
};

// Builds the GTK overlay UI.
OverlayUi* overlay_ui_new(const OverlayUiCallbacks* callbacks,
                          gpointer user_data);
void overlay_ui_free(OverlayUi* ui);
GtkWidget* overlay_ui_widget(OverlayUi* ui);
// Lays the UI out for a window of this size before it is shown.
void overlay_ui_set_size(OverlayUi* ui, int width, int height);
// Switches to a profile and requests its details from the host.
void overlay_ui_open_profile(OverlayUi* ui, const char* id);
void overlay_ui_receive(OverlayUi* ui, JsonObject* message);

#endif  // TINTCADE_OVERLAY_UI_H_
