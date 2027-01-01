#ifndef TINTCADE_OWN_SESSION_H_
#define TINTCADE_OWN_SESSION_H_

#include <gtk/gtk.h>

#include <functional>

void own_session_start(GtkWindow* window);
void own_session_listen(std::function<void(bool)> on_front,
                        std::function<void(bool)> on_button);
void own_session_front(bool tintcade);
bool own_session_plays();

#endif  // TINTCADE_OWN_SESSION_H_
