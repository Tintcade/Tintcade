#ifndef TINTCADE_STEAM_EVENTS_H_
#define TINTCADE_STEAM_EVENTS_H_

#include <cstdint>

// Listens for the overlay requests games send to Steam, such as "show this
// player's profile". Steam publishes them to every connected client, so
// neither the game nor Steam's browser is involved.
//
// Runs in its own process because it loads Steam's client library. It prints
//   ready
//   request <steam id> <appid> <dialog or web address>
//   closing
//   friends <JSON: friends, requests, sent, blocked, recent;
//   see people() in the source>
// the last again whenever something about them changes.
// With chat it also sends direct messages, through the calls Steamworks has for
// games that show Steam's chat themselves. It prints
//   chat
//   sent <number> <0 or 1>
// and reads what to send from its input:
//   send <number> <steam id> <base64 text>
// Steam passes received messages on only to a game. With the [appid] of the one
// being played it connects as that one and prints
//   reading
//   message <steam id> <base64 text>
// Friends see nothing new, as they already see that game.
// With [playing], the appid of the game on Steam being played or 0, it prints
//   invites
// and also reads, and answers like "send",
//   invite <number> <steam id>
// It exits when Steam does and sleeps until there is something to do.
int steam_events_run(const char* steam_root, bool chat, const char* appid,
                     uint32_t playing);

// Asks Steam's services on behalf of the signed-in user. Prints "service" once
// it can, then for every line "call <number> <method> <base64 request>" one
// "answer <number> <EResult, 0: none> <base64 answer>". A line
// "do <number> <verb> <arguments>" is for steam_apps.h or steam_remote.h, or with the verb
// "people" what is after "friends" above, and gets one "did <number> <JSON>". Ends with its input.
int steam_service_run(const char* steam_root);

// Changes how friends see the user, as an EPersonaState. Prints "state <number>"
// with the one Steam has afterwards.
int steam_state_run(const char* steam_root, int state);

#endif  // TINTCADE_STEAM_EVENTS_H_
