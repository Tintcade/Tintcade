#ifndef TINTCADE_OVERLAY_UI_H_
#define TINTCADE_OVERLAY_UI_H_

#include <gtk/gtk.h>
#include <json-glib/json-glib.h>

struct OverlayUi;

struct OverlayUiCallbacks {
  // One line of JSON for Tintcade.
  void (*send)(const char* json, gpointer user_data) = nullptr;
  // Opens the overlay, for clicks on pinned panels that need all of it.
  void (*open)(gpointer user_data) = nullptr;
  // Closes the overlay. Without refocus another window is about to take over.
  void (*close)(bool refocus, gpointer user_data) = nullptr;
  // Something is about to open in Steam.
  void (*need_steam)(gpointer user_data) = nullptr;
  // What stays on screen while the overlay is closed has changed.
  void (*pinned_changed)(gpointer user_data) = nullptr;
  // Uses another shortcut from now on; false when it cannot be used.
  bool (*set_shortcut)(guint key, GdkModifierType modifiers,
                       gpointer user_data) = nullptr;
  // The same for a KeyId. key 0 turns it off.
  bool (*set_key)(int id, guint key, GdkModifierType modifiers,
                  gpointer user_data) = nullptr;
  // What the game shows right now; the caller owns it. Null when that fails.
  cairo_surface_t* (*picture)(gpointer user_data) = nullptr;
  void (*log)(const char* message, gpointer user_data) = nullptr;
};

// Builds the GTK overlay UI.
OverlayUi* overlay_ui_new(const OverlayUiCallbacks* callbacks,
                          gpointer user_data);
void overlay_ui_free(OverlayUi* ui);
GtkWidget* overlay_ui_widget(OverlayUi* ui);
// Lays the UI out for a window of this size before it is shown.
void overlay_ui_set_size(OverlayUi* ui, int width, int height);
// The X11 window of the game, 0 when it has no focus.
void overlay_ui_set_game(OverlayUi* ui, guint32 window);
// Shows everything, or only what is pinned over the game.
// [away] when the user left the game, or came back to it: everything stays as it
// was, without animations.
void overlay_ui_set_open(OverlayUi* ui, bool open, bool away = false);
// Whether anything is left to see while the overlay is closed.
bool overlay_ui_has_pinned(OverlayUi* ui);
// Where pinned panels take clicks. The game gets all others.
cairo_region_t* overlay_ui_input_region(OverlayUi* ui);
// Returns true when the UI used the key itself.
bool overlay_ui_key(OverlayUi* ui, GdkEventKey* event);
// The user pressed the shortcut of a KeyId.
void overlay_ui_shortcut(OverlayUi* ui, int id);
// Switches to a profile and requests its details from the host.
void overlay_ui_open_profile(OverlayUi* ui, const char* id);
void overlay_ui_receive(OverlayUi* ui, JsonObject* message);

#endif  // TINTCADE_OVERLAY_UI_H_
