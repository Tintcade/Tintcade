#ifndef TINTCADE_STEAM_EVENTS_H_
#define TINTCADE_STEAM_EVENTS_H_

// Listens for the overlay requests games send to Steam, such as "show this
// player's profile". Steam publishes them to every connected client, so
// neither the game nor Steam's browser is involved.
//
// Runs in its own process because it loads Steam's client library. It prints
//   ready
//   request <steam id> <appid> <dialog or web address>
//   closing
// and exits when Steam does. It sleeps until Steam sends something.
int steam_events_run(const char* steam_root);

#endif  // TINTCADE_STEAM_EVENTS_H_
