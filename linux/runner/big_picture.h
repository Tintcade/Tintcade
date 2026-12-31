#ifndef TINTCADE_BIG_PICTURE_H_
#define TINTCADE_BIG_PICTURE_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// The size of the window while it is not full screen.
constexpr int kWindowWidth = 1280;
constexpr int kWindowHeight = 720;

// Fills the screen on request, and tells what is pressed on controllers while
// Tintcade asks for it. [window] and [messenger] live as long as the program.
void big_picture_register(GtkWindow* window, FlBinaryMessenger* messenger);

#endif  // TINTCADE_BIG_PICTURE_H_
