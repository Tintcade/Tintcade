#ifndef TINTCADE_STEAM_WINDOWS_H_
#define TINTCADE_STEAM_WINDOWS_H_

// Steam opens its news and messages from Steam Support every time its browser
// starts. For as long as that browser runs, this opens the windows whose title
// starts with one of the given texts minimized, and keeps them that way for the
// first seconds. Every other window is left alone: it may be a question Steam
// needs an answer to.
//
// Returns when the browser is gone, or did not come within two minutes.
int steam_windows_minimize(int count, char** titles);

#endif  // TINTCADE_STEAM_WINDOWS_H_
