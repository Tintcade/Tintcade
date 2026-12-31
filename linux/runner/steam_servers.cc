// Lists the servers of a game, as Steam's own server browser does: through
// ISteamMatchmakingServers of the published Steamworks SDK. It is a program of
// its own, which is only there while somebody looks at such a list.
//
//   tintcade-servers <Steam folder> <internet|lan|favorites|history> <appid>
//                    <most> [<filter> <value>]...
//
// It connects as a plain client and never as a game. It writes a line for each
// server that answered and "done" at the end, and stops when its input closes.
#include <dlfcn.h>
#include <poll.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "steam_interfaces.h"

namespace {

struct CallbackMessage {
  int user;
  int callback;
  uint8_t* data;
  int size;
};

// MatchMakingKeyValuePair_t
struct Filter {
  char key[256];
  char value[256];
};

// gameserveritem_t
#pragma pack(push, 4)
struct Server {
  uint16_t port;
  uint16_t query_port;
  uint32_t ip;
  int ping;
  bool answered;
  bool skip;
  char folder[32];
  char map[32];
  char game[64];
  uint32_t app;
  int players;
  int most;
  int bots;
  bool password;
  bool secure;
  uint32_t last_played;
  int version;
  char name[64];
  char tags[128];
  uint64_t id;
};
#pragma pack(pop)
static_assert(sizeof(Server) == 372, "gameserveritem_t");

// ISteamMatchmakingServers002
enum Method {
  kInternet = 0,
  kLan = 1,
  kFavorites = 3,
  kHistory = 4,
  kRelease = 6,
  kDetails = 7,
  kCount = 11,
};

// Nothing is ever cut inside of a letter, or in two lines.
void print_text(const char* text, size_t most) {
  size_t length = strnlen(text, most);
  if (length == most) {
    while (length > 0 && (static_cast<uint8_t>(text[length - 1]) & 0xc0) == 0x80) {
      --length;
    }
    if (length > 0 && static_cast<uint8_t>(text[length - 1]) >= 0xc0) --length;
  }
  std::putchar('\t');
  for (size_t i = 0; i < length; ++i) {
    const auto letter = static_cast<uint8_t>(text[i]);
    std::putchar(letter < 0x20 || letter == 0x7f ? ' ' : letter);
  }
}

void* servers = nullptr;
int answered = 0;
int most = 0;
bool complete = false;

// ISteamMatchmakingServerListResponse
class Response {
 public:
  virtual void answer(void* request, int index) {
    const auto* server = steam_call<const Server*>(servers, kDetails, request, index);
    if (server == nullptr || !server->answered || answered >= most) return;
    ++answered;
    std::printf("server\t%u.%u.%u.%u\t%u\t%u\t%d\t%u\t%d\t%d\t%d\t%d\t%d",
                server->ip >> 24, server->ip >> 16 & 255, server->ip >> 8 & 255,
                server->ip & 255, server->port, server->query_port, server->ping,
                server->app, server->players, server->most, server->bots,
                server->password ? 1 : 0, server->secure ? 1 : 0);
    print_text(server->map, sizeof(server->map));
    print_text(server->name, sizeof(server->name));
    std::putchar('\n');
  }
  virtual void silent(void*, int) {}
  virtual void end(void*, int) { complete = true; }
};

}  // namespace

int main(int argc, char** argv) {
  if (argc < 5) return 1;
  const std::string kind = argv[2];
  const int method = kind == "internet"    ? kInternet
                     : kind == "lan"       ? kLan
                     : kind == "favorites" ? kFavorites
                     : kind == "history"   ? kHistory
                                           : -1;
  const auto app = static_cast<uint32_t>(std::strtoul(argv[3], nullptr, 10));
  most = std::atoi(argv[4]);
  if (method < 0 || most <= 0) return 1;
  std::vector<Filter> filters;
  for (int i = 5; i + 1 < argc; i += 2) {
    Filter filter{};
    std::snprintf(filter.key, sizeof(filter.key), "%s", argv[i]);
    std::snprintf(filter.value, sizeof(filter.value), "%s", argv[i + 1]);
    filters.push_back(filter);
  }
  for (const char* name : {"SteamAppId", "SteamGameId", "SteamOverlayGameId"}) {
    unsetenv(name);
  }
  if (chdir("/") != 0) return 1;
  const std::string path = std::string(argv[1]) + "/linux64/steamclient.so";
  void* library = dlopen(path.c_str(), RTLD_NOW);
  if (library == nullptr) return 1;
  const auto create = reinterpret_cast<int (*)()>(dlsym(library, "Steam_CreateSteamPipe"));
  const auto connect =
      reinterpret_cast<int (*)(int)>(dlsym(library, "Steam_ConnectToGlobalUser"));
  const auto get = reinterpret_cast<bool (*)(int, CallbackMessage*)>(
      dlsym(library, "Steam_BGetCallback"));
  const auto release =
      reinterpret_cast<void (*)(int)>(dlsym(library, "Steam_FreeLastCallback"));
  const auto interface = reinterpret_cast<void* (*)(const char*, int*)>(
      dlsym(library, "CreateInterface"));
  if (!create || !connect || !get || !release || !interface) return 1;
  const int pipe = create();
  const int user = pipe != 0 ? connect(pipe) : 0;
  void* client = user != 0 ? interface("SteamClient020", nullptr) : nullptr;
  // Without a running Steam. Its library is not to be left the usual way.
  if (client == nullptr) _exit(2);
  // GetISteamUtils and GetISteamMatchmakingServers
  void* utils = steam_call<void*>(client, 9, pipe, "SteamUtils010");
  servers = steam_call<void*>(client, 11, user, pipe, "SteamMatchMakingServers002");
  if (utils == nullptr || servers == nullptr) _exit(3);

  Response response;
  Filter* list = filters.data();
  void* request =
      method == kLan
          ? steam_call<void*>(servers, kLan, app, static_cast<void*>(&response))
          : steam_call<void*>(servers, method, app, &list,
                              static_cast<uint32_t>(filters.size()),
                              static_cast<void*>(&response));
  if (request == nullptr) _exit(3);

  constexpr int kStep = 20;
  constexpr int kLongest = 60 * 1000;
  // Steam says nothing at all about an empty list.
  constexpr int kEmpty = 6 * 1000;
  for (int time = 0; time < kLongest && !complete && answered < most; time += kStep) {
    if (time >= kEmpty && steam_call<int>(servers, kCount, request) == 0) break;
    steam_call<void>(utils, 14);  // RunFrame
    CallbackMessage message{};
    while (get(pipe, &message)) release(pipe);
    if (time % 200 == 0) std::fflush(stdout);
    pollfd input{STDIN_FILENO, POLLIN, 0};
    if (poll(&input, 1, kStep) > 0) {
      char rest[64];
      if (read(STDIN_FILENO, rest, sizeof(rest)) <= 0) _exit(0);
    }
  }
  std::puts("done");
  std::fflush(stdout);
  steam_call<void>(servers, kRelease, request);
  _exit(0);
}
