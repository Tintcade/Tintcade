#ifndef TINTCADE_STEAM_SOCIAL_H_
#define TINTCADE_STEAM_SOCIAL_H_

// One change to the friends of the user that Steam has no service for, through
// the running Steam:
//   group-new <name>                    a category of the friends list
//   group-rename <group> <name>
//   group-delete <group>
//   group-member <group> <steam id> <0 or 1>
//   together <appid> <steam id>         invites a friend to play the running
//                                       game along, over Remote Play Together
// Prints "done" when Steam did it. Exits with 2 when Steam is closed.
//
// Runs in its own process because it loads Steam's client library.
int steam_social_run(const char* steam_root, int count, char** change);

#endif  // TINTCADE_STEAM_SOCIAL_H_
