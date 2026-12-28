#ifndef TINTCADE_STEAM_WEB_HELPER_H_
#define TINTCADE_STEAM_WEB_HELPER_H_

// Steam starts its browser again as soon as the browser's main process is
// gone, but does not notice when that process is merely suspended. So that one
// is suspended, and the page and graphics processes below it, which hold most
// of the memory, can be ended.
//
// Every call looks the processes up once; nothing runs in between. Other
// platforms only need their own implementation of these functions.

// Suspends everything. Can be undone without losing anything.
void steam_web_helper_pause();
// Also ends all but the main process.
void steam_web_helper_unload();
// Continues after a pause. After an unload Steam starts a new browser instead,
// without the requests the old one had not handled yet.
void steam_web_helper_resume();

// Removes the browser completely until steam_web_helper_turn_on(). Steam gets
// a sleeping placeholder to watch over instead. Returns false when there was
// no browser to remove.
//
// Steam takes a few seconds to react, and both of these wait for it.
bool steam_web_helper_turn_off();
void steam_web_helper_turn_on();

#endif  // TINTCADE_STEAM_WEB_HELPER_H_
