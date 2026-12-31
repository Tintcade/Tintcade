#ifndef TINTCADE_OPEN_FILES_H_
#define TINTCADE_OPEN_FILES_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Opens {"uri": …} with the program the desktop has for it: a folder, a file or a
// page. With "select" the file manager shows the file in its folder instead.
//
// The program is told that the user asked for it from this window. Without that
// a desktop leaves its window behind this one, as if nothing had happened.
//
// Answers with null, or with what went wrong.
void open_files(GtkWindow* window, FlMethodCall* call);

#endif  // TINTCADE_OPEN_FILES_H_
