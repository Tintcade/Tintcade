#ifndef TINTCADE_QUICK_SETTINGS_H_
#define TINTCADE_QUICK_SETTINGS_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

GtkWidget* quick_settings_around(GtkWindow* window, GtkWidget* view);
void quick_settings_toggle(FlValue* words);
bool quick_settings_close();
bool quick_settings_key(const char* what);

#endif  // TINTCADE_QUICK_SETTINGS_H_
