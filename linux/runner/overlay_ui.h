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
  // A program in the overlay is ready for the keyboard. With -1 only what is
  // on screen changed.
  void (*program)(int slot, gpointer user_data) = nullptr;
  void (*log)(const char* message, gpointer user_data) = nullptr;
};

OverlayUi* overlay_ui_new(const OverlayUiCallbacks* callbacks, gpointer user_data);
void overlay_ui_free(OverlayUi* ui);
GtkWidget* overlay_ui_widget(OverlayUi* ui);

// Lets the overlay show other programs inside its X11 window.
void overlay_ui_allow_programs(OverlayUi* ui, GdkWindow* window);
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
// Whether a program is on screen, and which one is at a point.
bool overlay_ui_has_program(OverlayUi* ui);
int overlay_ui_program_at(OverlayUi* ui, int x, int y);
bool overlay_ui_owns(OverlayUi* ui, guint32 window);
// Takes an XEvent. Returns the program that was clicked, or -1.
int overlay_ui_x11_event(OverlayUi* ui, void* event);
void overlay_ui_focus_program(OverlayUi* ui, int slot, guint32 time);
// Whether this program, or with -1 every one on screen, can get its keys from
// the overlay while the game keeps the keyboard.
bool overlay_ui_can_borrow(OverlayUi* ui, int slot);
void overlay_ui_lend_keys(OverlayUi* ui, int slot);
bool overlay_ui_pass_key(OverlayUi* ui, const void* event);
void overlay_ui_moved(OverlayUi* ui);
// The user went to a window on Wayland. True when it is one of a program that the
// overlay opened.
bool overlay_ui_left_game(OverlayUi* ui);
// Whether that can happen any moment.
bool overlay_ui_opens_program(OverlayUi* ui);
// What the overlay looks like, to leave it behind such a window. The caller owns
// it.
cairo_surface_t* overlay_ui_picture(OverlayUi* ui);
// What leads from there to the game again. [back] is false to only hide it.
GtkWidget* overlay_ui_way_back(OverlayUi* ui, void (*clicked)(bool back, gpointer),
                               gpointer data);
// The side of the square the crosshair needs, 0 while it is off.
int overlay_ui_crosshair(OverlayUi* ui);
void overlay_ui_draw_crosshair(OverlayUi* ui, cairo_t* cr, int size);
bool overlay_ui_has_menu(OverlayUi* ui);
// For a click that is not on the overlay.
void overlay_ui_close_menu(OverlayUi* ui);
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
