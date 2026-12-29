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
//   friends <JSON: friends, requests, sent, recent; see people() in the source>
// the last again whenever something about them changes.
// With chat it also sends direct messages, through the calls Steamworks has for
// games that show Steam's chat themselves. It prints
//   chat
//   sent <number> <0 or 1>
// and reads what to send from its input:
//   send <number> <steam id> <base64 text>
// Steam passes received messages on, and takes invites, only for a game. With
// the appid of the one being played it prints
//   reading
//   message <steam id> <base64 text>
// and also reads
//   invite <number> <steam id>
// Friends see nothing new, as they already see that game.
// It exits when Steam does and sleeps until there is something to do.
int steam_events_run(const char* steam_root, bool chat, const char* appid);

// Asks Steam's services on behalf of the signed-in user. Prints "service" once
// it can, then for every line "call <number> <method> <base64 request>" one
// "answer <number> <EResult, 0: none> <base64 answer>". Ends with its input.
int steam_service_run(const char* steam_root);

// Only prints the friends line.
int steam_friends_print(const char* steam_root);

#endif  // TINTCADE_STEAM_EVENTS_H_
