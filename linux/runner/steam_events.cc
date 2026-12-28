#include "steam_events.h"

#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace {

struct CallbackMessage {
  int user;
  int callback;
  uint8_t* data;
  int size;
};

using CreatePipe = int (*)();
using ConnectUser = int (*)(int);
using GetCallback = bool (*)(int, CallbackMessage*);
using FreeCallback = void (*)(int);

// GameOverlayActivateRequested_t is not in the public SDK, so everything about
// it is checked before use. If Steam changes it, requests are ignored.
constexpr int kOverlayRequested = 1010001;
// Sent when Steam begins to shut down.
constexpr int kSteamClosing = 1040017;
constexpr int kDialogSize = 4096;
constexpr int kSteamIdOffset = 8192;
constexpr int kAppIdOffset = 8200;
constexpr int kMinimumSize = 8208;

void print_event(FILE* out, const CallbackMessage& message) {
  if (message.callback == kSteamClosing) {
    std::fputs("closing\n", out);
    return;
  }
  if (message.callback != kOverlayRequested || message.data == nullptr ||
      message.size < kMinimumSize) {
    return;
  }
  const char* dialog = reinterpret_cast<const char*>(message.data);
  const size_t length = strnlen(dialog, kDialogSize);
  if (length == kDialogSize) return;
  for (size_t i = 0; i < length; ++i) {
    const auto c = static_cast<unsigned char>(dialog[i]);
    if (c < 0x20 || c == 0x7f) return;
  }
  uint64_t id = 0;
  uint32_t appid = 0;
  std::memcpy(&id, message.data + kSteamIdOffset, sizeof(id));
  std::memcpy(&appid, message.data + kAppIdOffset, sizeof(appid));
  std::fprintf(out, "request %llu %u %s\n",
               static_cast<unsigned long long>(id), appid, dialog);
}

std::vector<pollfd> open_sockets() {
  std::vector<pollfd> found;
  DIR* dir = opendir("/proc/self/fd");
  if (dir == nullptr) return found;
  while (const dirent* entry = readdir(dir)) {
    const int fd = std::atoi(entry->d_name);
    struct stat info{};
    if (fd > 2 && fstat(fd, &info) == 0 && S_ISSOCK(info.st_mode)) {
      found.push_back({fd, POLLIN, 0});
    }
  }
  closedir(dir);
  return found;
}

bool disconnected(const std::vector<pollfd>& sockets) {
  for (const pollfd& socket : sockets) {
    if (socket.revents & (POLLHUP | POLLERR | POLLNVAL)) return true;
    char byte;
    if ((socket.revents & POLLIN) &&
        recv(socket.fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0) {
      return true;
    }
  }
  return false;
}

}  // namespace

int steam_events_run(const char* steam_root) {
  prctl(PR_SET_PDEATHSIG, SIGKILL);
  // Steam's library prints on its own; keep the real stdout for ourselves.
  FILE* out = fdopen(fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3), "w");
  const int null = open("/dev/null", O_RDWR | O_CLOEXEC);
  if (out == nullptr || null < 0) return 1;
  setvbuf(out, nullptr, _IOLBF, 0);
  for (const int fd : {STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO}) {
    dup2(null, fd);
  }
  // Connect as a plain client, never as the game.
  for (const char* name : {"SteamAppId", "SteamGameId", "SteamOverlayGameId"}) {
    unsetenv(name);
  }
  if (chdir("/") != 0) return 1;

  const std::string path =
      std::string(steam_root) + "/linux64/steamclient.so";
  void* library = dlopen(path.c_str(), RTLD_NOW);
  if (library == nullptr) return 1;
  const auto create =
      reinterpret_cast<CreatePipe>(dlsym(library, "Steam_CreateSteamPipe"));
  const auto connect = reinterpret_cast<ConnectUser>(
      dlsym(library, "Steam_ConnectToGlobalUser"));
  const auto get =
      reinterpret_cast<GetCallback>(dlsym(library, "Steam_BGetCallback"));
  const auto release =
      reinterpret_cast<FreeCallback>(dlsym(library, "Steam_FreeLastCallback"));
  if (!create || !connect || !get || !release) return 1;

  const int pipe = create();
  if (pipe == 0 || connect(pipe) == 0) _exit(2);
  const std::vector<pollfd> connected = open_sockets();
  if (connected.empty()) _exit(3);
  std::fputs("ready\n", out);

  int idle_wakes = 0;
  while (true) {
    CallbackMessage message{};
    bool received = false;
    while (get(pipe, &message)) {
      received = true;
      print_event(out, message);
      release(pipe);
    }
    std::vector<pollfd> sockets = connected;
    if (poll(sockets.data(), sockets.size(), -1) > 0 && disconnected(sockets)) {
      // Skip the library's exit handlers, Steam is already gone.
      _exit(0);
    }
    // Never spin, even if a future Steam leaves the socket readable.
    idle_wakes = received ? 0 : idle_wakes + 1;
    if (idle_wakes > 20) usleep(100000);
  }
}
