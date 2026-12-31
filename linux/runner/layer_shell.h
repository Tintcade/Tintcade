#ifndef TINTCADE_LAYER_SHELL_H_
#define TINTCADE_LAYER_SHELL_H_

#include <dlfcn.h>
#include <gtk/gtk.h>

#include <type_traits>

// gtk-layer-shell keeps the overlay above games on compositors such as Hyprland,
// Sway and KDE's. It is looked up while running, as many systems do not have it
// and GNOME has no use for it; the overlay is an X11 window then.
struct LayerShell {
  static constexpr int kOverlay = 3;
  static constexpr int kEdges = 4;
  static constexpr int kNoKeyboard = 0;
  static constexpr int kExclusiveKeyboard = 1;

  gboolean (*is_supported)() = nullptr;
  void (*init_for_window)(GtkWindow*) = nullptr;
  void (*set_namespace)(GtkWindow*, const char*) = nullptr;
  void (*set_layer)(GtkWindow*, int) = nullptr;
  void (*set_exclusive_zone)(GtkWindow*, int) = nullptr;
  void (*set_anchor)(GtkWindow*, int, gboolean) = nullptr;
  void (*set_keyboard_mode)(GtkWindow*, int) = nullptr;
  bool found = false;

  // The same one for everybody; found is false where it is not installed.
  static const LayerShell& get() {
    static const LayerShell shell = load();
    return shell;
  }

 private:
  static LayerShell load() {
    LayerShell shell;
    void* library = dlopen("libgtk-layer-shell.so.0", RTLD_NOW | RTLD_LOCAL);
    if (library == nullptr) return shell;
    const auto find = [library](const char* name, auto* function) {
      *function = reinterpret_cast<std::remove_reference_t<decltype(*function)>>(
          dlsym(library, name));
      return *function != nullptr;
    };
    shell.found = find("gtk_layer_is_supported", &shell.is_supported) &&
                  find("gtk_layer_init_for_window", &shell.init_for_window) &&
                  find("gtk_layer_set_namespace", &shell.set_namespace) &&
                  find("gtk_layer_set_layer", &shell.set_layer) &&
                  find("gtk_layer_set_exclusive_zone", &shell.set_exclusive_zone) &&
                  find("gtk_layer_set_anchor", &shell.set_anchor) &&
                  find("gtk_layer_set_keyboard_mode", &shell.set_keyboard_mode);
    return shell;
  }
};

#endif  // TINTCADE_LAYER_SHELL_H_
