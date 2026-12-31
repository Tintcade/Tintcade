#include "steam_social.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include "steam_interfaces.h"

namespace {

constexpr int kClosed = 2;
constexpr int kRefused = 4;
constexpr useconds_t kSettle = 500000;

bool number(const char* text, uint64_t* value) {
  char* end = nullptr;
  *value = std::strtoull(text, &end, 10);
  return end != text && *end == '\0' && *text != '-';
}

struct Steam {
  void* library = nullptr;
  int pipe = 0;
  int user = 0;
};

// As the game [appid], or as a plain client without one.
bool connect(const std::string& root, const char* appid, Steam* steam) {
  for (const char* name : {"SteamAppId", "SteamGameId", "SteamOverlayGameId"}) {
    unsetenv(name);
  }
  if (appid != nullptr) setenv("SteamAppId", appid, 1);
  if (chdir("/") != 0) return false;
  steam->library = dlopen((root + "/linux64/steamclient.so").c_str(), RTLD_NOW);
  if (steam->library == nullptr) return false;
  const auto create = reinterpret_cast<int (*)()>(
      dlsym(steam->library, "Steam_CreateSteamPipe"));
  const auto join = reinterpret_cast<int (*)(int)>(
      dlsym(steam->library, "Steam_ConnectToGlobalUser"));
  if (create == nullptr || join == nullptr) return false;
  steam->pipe = create();
  steam->user = steam->pipe != 0 ? join(steam->pipe) : 0;
  return true;
}

// ISteamRemotePlay, which Valve published with the Steamworks SDK. Steam only
// lets the game itself invite.
bool play_together(const Steam& steam, uint64_t id) {
  using CreateInterface = void* (*)(const char*, int*);
  const auto create = reinterpret_cast<CreateInterface>(
      dlsym(steam.library, "CreateInterface"));
  void* client = create != nullptr ? create("SteamClient020", nullptr) : nullptr;
  if (client == nullptr) return false;
  // GetISteamGenericInterface
  void* remote = steam_call<void*>(client, 12, steam.user, steam.pipe,
                                   "STEAMREMOTEPLAY_INTERFACE_VERSION004");
  // BSendRemotePlayTogetherInvite
  return remote != nullptr && steam_call<bool>(remote, 12, id);
}

// The categories, which Steam's own friends list changes with messages of its
// browser. IClientFriends can do the same.
bool change_group(const Steam& steam, const std::string& verb, int count,
                  char** change) {
  constexpr int kGetFriends = 13;
  void* engine = create_engine(steam.library);
  void* friends = engine != nullptr ? steam_call<void*>(engine, kGetFriends,
                                                        steam.user, steam.pipe)
                                    : nullptr;
  if (friends == nullptr || class_name(friends) != "17IClientFriendsMap") {
    return false;
  }
  if (verb == "group-new" && count == 2) {
    const int method = method_named(friends, "CreateFriendsGroup");
    return method >= 0 &&
           steam_call<bool>(friends, method, static_cast<const char*>(change[1]));
  }
  uint64_t group = 0;
  if (count < 2 || !number(change[1], &group) || group > INT16_MAX) return false;
  const auto id = static_cast<int16_t>(group);
  if (verb == "group-rename" && count == 3) {
    const int method = method_named(friends, "RenameFriendsGroup");
    return method >= 0 && steam_call<bool>(friends, method,
                                           static_cast<const char*>(change[2]), id);
  }
  if (verb == "group-delete" && count == 2) {
    const int method = method_named(friends, "DeleteFriendsGroup");
    return method >= 0 && steam_call<bool>(friends, method, id);
  }
  uint64_t person = 0;
  if (verb != "group-member" || count != 4 || !number(change[2], &person)) {
    return false;
  }
  const bool in = std::strcmp(change[3], "1") == 0;
  const int method =
      method_named(friends, in ? "AddFriendToGroup" : "RemoveFriendFromGroup");
  return method >= 0 && steam_call<bool>(friends, method, person, id);
}

}  // namespace

int steam_social_run(const char* steam_root, int count, char** change) {
  // Steam's library prints on its own.
  FILE* out = fdopen(fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3), "w");
  const int null = open("/dev/null", O_RDWR | O_CLOEXEC);
  if (out == nullptr || null < 0 || count < 1) return 1;
  for (const int fd : {STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO}) {
    dup2(null, fd);
  }
  const std::string verb = change[0];
  const bool together = verb == "together";
  uint64_t app = 0;
  uint64_t person = 0;
  if (together && (count != 3 || !number(change[1], &app) || app == 0 ||
                   !number(change[2], &person))) {
    return 1;
  }
  Steam steam;
  if (!connect(steam_root, together ? change[1] : nullptr, &steam)) return 1;
  // Nothing after this returns: the library's exit handlers would wait.
  if (steam.user == 0) _exit(kClosed);
  const bool done = together ? play_together(steam, person)
                             : change_group(steam, verb, count, change);
  if (done) {
    std::fputs("done\n", out);
    std::fflush(out);
    // Steam may still be reading what it was told.
    usleep(kSettle);
  }
  _exit(done ? 0 : kRefused);
}
