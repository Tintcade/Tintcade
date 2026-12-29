#include "steam_events.h"

#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <glib.h>
#include <json-glib/json-glib.h>
#include <poll.h>
#include <signal.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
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
// PersonaStateChange_t and FriendRichPresenceUpdate_t
constexpr int kPersonChanged = 304;
constexpr int kPresenceChanged = 336;
// LobbyInvite_t
constexpr int kLobbyInvite = 503;
// GameConnectedFriendChatMsg_t
constexpr int kFriendMessage = 343;
// k_EChatEntryTypeChatMsg; others are typing notices and the like.
constexpr int kChatText = 1;
// EFriendFlags
constexpr int kRequested = 0x02;
constexpr int kFriends = 0x04;
constexpr int kSent = 0x80;
// How often changes are passed on.
constexpr gint64 kPeopleInterval = 5 * G_USEC_PER_SEC;
constexpr int kDialogSize = 4096;
constexpr int kSteamIdOffset = 8192;
constexpr int kAppIdOffset = 8200;
constexpr int kMinimumSize = 8208;

// Steam's interfaces are C++ classes, whose methods keep their place within a
// version.
template <typename Result, typename... Args>
Result call(void* object, int method, Args... args) {
  using Method = Result (*)(void*, Args...);
  return (*static_cast<Method**>(object))[method](object, args...);
}

// ISteamFriends, for the user Steam is signed in as.
class FriendChat {
 public:
  bool start(void* library, int pipe, int user) {
    using CreateInterface = void* (*)(const char*, int*);
    const auto create =
        reinterpret_cast<CreateInterface>(dlsym(library, "CreateInterface"));
    void* client = create != nullptr ? create("SteamClient020", nullptr) : nullptr;
    if (client == nullptr) return false;
    friends_ = call<void*>(client, 8, user, pipe, "SteamFriends018");
    lobbies_ = call<void*>(client, 10, user, pipe, "SteamMatchMaking009");
    void* self = call<void*>(client, 5, user, pipe, "SteamUser023");
    if (self != nullptr) self_ = call<uint64_t>(self, 2);  // GetSteamID
    return friends_ != nullptr;
  }

  // SetListenForFriendsMessages
  bool listen() { return call<bool>(friends_, 62, true); }

  // GetFriendMessage
  std::string read(uint64_t id, int number) {
    std::vector<char> text(8192);
    int type = 0;
    const int length =
        call<int>(friends_, 64, id, number, static_cast<void*>(text.data()),
                  static_cast<int>(text.size()) - 1, &type);
    if (length <= 0 || type != kChatText) return "";
    return text.data();
  }

  uint64_t self() const { return self_; }

  // Into the lobby the player is in, else with what the game itself offers to
  // friends who want to join. False when the game has neither.
  bool invite(uint64_t id) {
    Played played;
    // GetFriendGamePlayed
    if (call<bool>(friends_, 7, self_, static_cast<void*>(&played)) &&
        played.lobby != 0 && lobbies_ != nullptr) {
      return call<bool>(lobbies_, 16, played.lobby, id);  // InviteUserToLobby
    }
    // GetFriendRichPresence
    const char* connect =
        call<const char*>(friends_, 43, self_, static_cast<const char*>("connect"));
    if (connect == nullptr || *connect == '\0') return false;
    return call<bool>(friends_, 47, id, connect);  // InviteUserToGame
  }

  // ReplyToFriendMessage
  bool send(uint64_t id, const char* text) {
    return call<bool>(friends_, 63, id, text);
  }

  // Everyone Steam knows about, as JSON:
  //   friends: id, name, nickname, state (EPersonaState), level and, in a game,
  //            app (0 when it is not on Steam), lobby and connect
  //   requests, sent: id, name
  //   recent: id, name, app, time; people met in games
  std::string people() {
    JsonBuilder* json = json_builder_new();
    json_builder_begin_object(json);
    list(json, "friends", kFriends);
    list(json, "requests", kRequested);
    list(json, "sent", kSent);
    json_builder_set_member_name(json, "recent");
    json_builder_begin_array(json);
    const int met = call<int>(friends_, 48);  // GetCoplayFriendCount
    for (int i = 0; i < met && i < 50; ++i) {
      const auto id = call<uint64_t>(friends_, 49, i);  // GetCoplayFriend
      json_builder_begin_object(json);
      person(json, id);
      number(json, "app", call<uint32_t>(friends_, 51, id));  // GetFriendCoplayGame
      number(json, "time", call<int>(friends_, 50, id));      // GetFriendCoplayTime
      json_builder_end_object(json);
    }
    json_builder_end_array(json);
    json_builder_end_object(json);
    JsonNode* root = json_builder_get_root(json);
    gchar* text = json_to_string(root, FALSE);
    const std::string out = text;
    g_free(text);
    json_node_unref(root);
    g_object_unref(json);
    return out;
  }

 private:
  struct Played {
    uint64_t game = 0;
    uint32_t address = 0;
    uint16_t port = 0, query_port = 0;
    uint64_t lobby = 0;
  };

  static void text(JsonBuilder* json, const char* key, const char* value) {
    if (value == nullptr || *value == '\0') return;
    json_builder_set_member_name(json, key);
    gchar* valid = g_utf8_make_valid(value, -1);
    json_builder_add_string_value(json, valid);
    g_free(valid);
  }

  static void number(JsonBuilder* json, const char* key, gint64 value) {
    json_builder_set_member_name(json, key);
    json_builder_add_int_value(json, value);
  }

  void person(JsonBuilder* json, uint64_t id) {
    // Asks Steam for names it does not have yet: RequestUserInformation
    call<bool>(friends_, 36, id, true);
    text(json, "id", std::to_string(id).c_str());
    text(json, "name", call<const char*>(friends_, 6, id));  // GetFriendPersonaName
  }

  void list(JsonBuilder* json, const char* name, int flag) {
    json_builder_set_member_name(json, name);
    json_builder_begin_array(json);
    const int count = call<int>(friends_, 2, flag);  // GetFriendCount
    for (int i = 0; i < count; ++i) {
      const auto id = call<uint64_t>(friends_, 3, i, flag);  // GetFriendByIndex
      json_builder_begin_object(json);
      person(json, id);
      if (flag == kFriends) {
        text(json, "nickname", call<const char*>(friends_, 10, id));
        number(json, "state", call<int>(friends_, 5, id));  // GetFriendPersonaState
        number(json, "level", call<int>(friends_, 9, id));  // GetFriendSteamLevel
        Played played;
        if (call<bool>(friends_, 7, id, static_cast<void*>(&played))) {
          // The next byte is 0 for a game on Steam.
          const bool other = ((played.game >> 24) & 0xff) != 0;
          number(json, "app", other ? 0 : played.game & 0xffffff);
          if (played.lobby != 0) {
            text(json, "lobby", std::to_string(played.lobby).c_str());
          }
          text(json, "connect",
               call<const char*>(friends_, 43, id, static_cast<const char*>("connect")));
        }
      }
      json_builder_end_object(json);
    }
    json_builder_end_array(json);
  }

  void* friends_ = nullptr;
  void* lobbies_ = nullptr;
  uint64_t self_ = 0;
};

// Reads "send" and "invite" lines. False once there are no more.
bool read_commands(int fd, std::string* buffer, FriendChat* chat, bool in_game,
                   FILE* out) {
  char bytes[4096];
  const ssize_t count = read(fd, bytes, sizeof(bytes));
  if (count <= 0) return count < 0 && errno == EINTR;
  buffer->append(bytes, count);
  size_t end;
  while ((end = buffer->find('\n')) != std::string::npos) {
    const std::string line = buffer->substr(0, end);
    buffer->erase(0, end + 1);
    unsigned long long number = 0, id = 0;
    int start = 0;
    if (std::sscanf(line.c_str(), "invite %llu %llu", &number, &id) == 2) {
      std::fprintf(out, "sent %llu %d\n", number, in_game && chat->invite(id) ? 1 : 0);
      continue;
    }
    if (std::sscanf(line.c_str(), "send %llu %llu %n", &number, &id, &start) != 2 ||
        start == 0) {
      continue;
    }
    gsize length = 0;
    guchar* text = g_base64_decode(line.c_str() + start, &length);
    const std::string message(reinterpret_cast<char*>(text), length);
    g_free(text);
    const bool sent = !message.empty() && chat->send(id, message.c_str());
    std::fprintf(out, "sent %llu %d\n", number, sent ? 1 : 0);
  }
  return true;
}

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

void print_text(FILE* out, uint64_t id, const std::string& text) {
  if (text.empty()) return;
  gchar* encoded =
      g_base64_encode(reinterpret_cast<const guchar*>(text.data()), text.size());
  std::fprintf(out, "message %llu %s\n", static_cast<unsigned long long>(id),
               encoded);
  g_free(encoded);
}

void print_message(FILE* out, const CallbackMessage& message, FriendChat* chat) {
  if (message.data == nullptr || message.size < 12) return;
  uint64_t id = 0;
  int number = 0;
  std::memcpy(&id, message.data, sizeof(id));
  std::memcpy(&number, message.data + sizeof(id), sizeof(number));
  if (id == chat->self()) return;
  print_text(out, id, chat->read(id, number));
}

// An invite, written the way it is in a conversation.
void print_invite(FILE* out, const CallbackMessage& message, const char* appid) {
  if (message.data == nullptr || message.size < 24) return;
  uint64_t values[3];  // Who, the lobby and the game.
  std::memcpy(values, message.data, sizeof(values));
  const uint64_t app = values[2] & 0xffffff;
  if (values[1] == 0) return;
  print_text(out, values[0],
             "[lobbyinvite appid=\"" + (app != 0 ? std::to_string(app) : appid) +
                 "\" lobbyid=\"" + std::to_string(values[1]) + "\"][/lobbyinvite]");
}

std::vector<pollfd> open_sockets(int except) {
  std::vector<pollfd> found;
  DIR* dir = opendir("/proc/self/fd");
  if (dir == nullptr) return found;
  while (const dirent* entry = readdir(dir)) {
    const int fd = std::atoi(entry->d_name);
    struct stat info{};
    if (fd > 2 && fd != except && fstat(fd, &info) == 0 && S_ISSOCK(info.st_mode)) {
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

// Keeps the real stdin and stdout for ourselves; Steam's library prints on its
// own.
bool take_streams(FILE** out, int* input) {
  prctl(PR_SET_PDEATHSIG, SIGKILL);
  *out = fdopen(fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3), "w");
  *input = fcntl(STDIN_FILENO, F_DUPFD_CLOEXEC, 3);
  const int null = open("/dev/null", O_RDWR | O_CLOEXEC);
  if (*out == nullptr || null < 0) return false;
  setvbuf(*out, nullptr, _IOLBF, 0);
  for (const int fd : {STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO}) {
    dup2(null, fd);
  }
  return true;
}

struct Connection {
  void* library = nullptr;
  GetCallback get = nullptr;
  FreeCallback release = nullptr;
  int pipe = 0;
  int user = 0;
  std::vector<pollfd> sockets;
};

// To the running Steam, as a plain client unless there is an [appid]. Does not
// return without one, apart from the ways that load nothing.
bool connect_steam(const char* steam_root, const char* appid, int input,
                   Connection* steam) {
  for (const char* name : {"SteamAppId", "SteamGameId", "SteamOverlayGameId"}) {
    unsetenv(name);
  }
  if (appid != nullptr) setenv("SteamAppId", appid, 1);
  if (chdir("/") != 0) return false;

  const std::string path =
      std::string(steam_root) + "/linux64/steamclient.so";
  void* library = dlopen(path.c_str(), RTLD_NOW);
  if (library == nullptr) return false;
  const auto create =
      reinterpret_cast<CreatePipe>(dlsym(library, "Steam_CreateSteamPipe"));
  const auto connect = reinterpret_cast<ConnectUser>(
      dlsym(library, "Steam_ConnectToGlobalUser"));
  steam->library = library;
  steam->get =
      reinterpret_cast<GetCallback>(dlsym(library, "Steam_BGetCallback"));
  steam->release =
      reinterpret_cast<FreeCallback>(dlsym(library, "Steam_FreeLastCallback"));
  if (!create || !connect || !steam->get || !steam->release) return false;

  steam->pipe = create();
  steam->user = steam->pipe != 0 ? connect(steam->pipe) : 0;
  if (steam->user == 0) _exit(2);
  steam->sockets = open_sockets(input);
  if (steam->sockets.empty()) _exit(3);
  return true;
}

int run(const char* steam_root, bool chat, const char* appid, bool once) {
  FILE* out = nullptr;
  int input = -1;
  if (!take_streams(&out, &input)) return 1;
  Connection steam;
  // The game's own chat calls need its appid.
  if (!connect_steam(steam_root, chat ? appid : nullptr, input, &steam)) return 1;
  const auto [library, get, release, pipe, user, connected] = steam;
  if (!once) std::fputs("ready\n", out);
  FriendChat friends;
  bool reading = false;
  const bool known = friends.start(library, pipe, user);
  if (once && !known) _exit(4);
  if (chat && known) {
    std::fputs("chat\n", out);
    reading = appid != nullptr && friends.listen();
    if (reading) std::fputs("reading\n", out);
  } else {
    close(input);
    input = -1;
  }
  std::string commands;
  std::string people;
  bool changed = known;
  // Names arrive shortly after the first question.
  gint64 next = g_get_monotonic_time() + (once ? 0 : G_USEC_PER_SEC);
  if (once) {
    friends.people();
    next += G_USEC_PER_SEC;
  }

  int idle_wakes = 0;
  while (true) {
    CallbackMessage message{};
    bool received = false;
    while (get(pipe, &message)) {
      received = true;
      print_event(out, message);
      if (reading && message.callback == kFriendMessage) {
        print_message(out, message, &friends);
      }
      if (reading && message.callback == kLobbyInvite) {
        print_invite(out, message, appid);
      }
      changed |= known && (message.callback == kPersonChanged ||
                           message.callback == kPresenceChanged);
      release(pipe);
    }
    int wait = -1;
    if (changed) {
      const gint64 now = g_get_monotonic_time();
      if (now >= next) {
        const std::string latest = friends.people();
        if (latest != people) std::fprintf(out, "friends %s\n", latest.c_str());
        if (once) _exit(0);
        people = latest;
        changed = false;
        next = now + kPeopleInterval;
      } else {
        wait = static_cast<int>((next - now) / 1000) + 1;
      }
    }
    std::vector<pollfd> sockets = connected;
    if (input >= 0) sockets.push_back({input, POLLIN, 0});
    const int ready = poll(sockets.data(), sockets.size(), wait);
    bool commanded = false;
    if (input >= 0) {
      commanded = ready > 0 && sockets.back().revents != 0;
      sockets.pop_back();
    }
    if (ready > 0 && disconnected(sockets)) {
      // Skip the library's exit handlers, Steam is already gone.
      _exit(0);
    }
    if (commanded && !read_commands(input, &commands, &friends, reading, out)) {
      // Steam takes this for the game, so never stay longer than needed.
      if (reading) _exit(0);
      close(input);
      input = -1;
    }
    // Never spin, even if a future Steam leaves the socket readable.
    idle_wakes = received ? 0 : idle_wakes + 1;
    if (idle_wakes > 20) usleep(100000);
  }
}

// What Tintcade may ask for. Steam answers these for the user it is signed in
// as, so nothing else gets through.
constexpr const char* kMethods[] = {
    "Player.AddFriend#1",  // Also accepts a request.
    "Player.RemoveFriend#1",  // Also turns one down.
    "Player.GetEmoticonList#1",
    "FriendMessages.GetRecentMessages#1",
    "FriendMessages.GetActiveMessageSessions#1",
    "FriendMessages.SendMessage#1",
    "Econ.GetInventoryItemsWithDescriptions#1",
    "UserAccount.GetClientWalletDetails#1",
};
// Steam answers nothing to these.
constexpr const char* kNotices[] = {
    "FriendMessages.AckMessage#1",  // A conversation was read.
};
constexpr gint64 kAnswerTime = 15 * G_USEC_PER_SEC;

// ISteamUnifiedMessages, which Valve published with the Steamworks SDK.
class Service {
 public:
  bool start(const Connection& steam) {
    using CreateInterface = void* (*)(const char*, int*);
    const auto create = reinterpret_cast<CreateInterface>(
        dlsym(steam.library, "CreateInterface"));
    void* client = create != nullptr ? create("SteamClient020", nullptr) : nullptr;
    if (client == nullptr) return false;
    // GetISteamGenericInterface
    messages_ = call<void*>(client, 12, steam.user, steam.pipe,
                            "STEAMUNIFIEDMESSAGES_INTERFACE_VERSION001");
    return messages_ != nullptr;
  }

  bool waiting() const { return !asked_.empty(); }

  // "call <number> <method> <base64>"
  void ask(const std::string& line, FILE* out) {
    gchar** parts = g_strsplit(line.c_str(), " ", 4);
    if (g_strv_length(parts) == 4 && std::strcmp(parts[0], "call") == 0) {
      uint64_t handle = 0;
      for (const char* method : kMethods) {
        if (std::strcmp(method, parts[2]) != 0) continue;
        gsize size = 0;
        guchar* body = g_base64_decode(parts[3], &size);
        // SendMethod
        handle = call<uint64_t>(messages_, 0, method,
                                static_cast<const void*>(body),
                                static_cast<uint32_t>(size), uint64_t{0});
        g_free(body);
      }
      bool noticed = false;
      for (const char* method : kNotices) {
        if (std::strcmp(method, parts[2]) != 0) continue;
        gsize size = 0;
        guchar* body = g_base64_decode(parts[3], &size);
        // SendNotification
        noticed = call<bool>(messages_, 4, method, static_cast<const void*>(body),
                             static_cast<uint32_t>(size));
        g_free(body);
      }
      if (noticed) {
        std::fprintf(out, "answer %s 1 \n", parts[1]);
      } else if (handle != 0) {
        asked_.push_back({parts[1], handle, g_get_monotonic_time() + kAnswerTime});
      } else {
        std::fprintf(out, "answer %s 0 \n", parts[1]);
      }
    }
    g_strfreev(parts);
  }

  void answer(FILE* out) {
    for (size_t i = 0; i < asked_.size();) {
      const Asked& asked = asked_[i];
      uint32_t size = 0;
      int result = 0;
      // GetMethodResponseInfo
      const bool done = call<bool>(messages_, 1, asked.handle, &size, &result);
      if (!done && g_get_monotonic_time() < asked.until) {
        ++i;
        continue;
      }
      std::vector<guchar> body(size + 1);
      if (!done) result = 0;
      // GetMethodResponseData
      if (done && size > 0 &&
          !call<bool>(messages_, 2, asked.handle, static_cast<void*>(body.data()),
                      size, false)) {
        result = 0;
      }
      call<bool>(messages_, 3, asked.handle);  // ReleaseMethod
      gchar* text = g_base64_encode(body.data(), done ? size : 0);
      std::fprintf(out, "answer %s %d %s\n", asked.number.c_str(), result, text);
      g_free(text);
      asked_.erase(asked_.begin() + i);
    }
  }

 private:
  struct Asked {
    std::string number;
    uint64_t handle;
    gint64 until;
  };

  void* messages_ = nullptr;
  std::vector<Asked> asked_;
};

}  // namespace

int steam_service_run(const char* steam_root) {
  FILE* out = nullptr;
  int input = -1;
  if (!take_streams(&out, &input)) return 1;
  Connection steam;
  if (!connect_steam(steam_root, nullptr, input, &steam)) return 1;
  Service service;
  if (!service.start(steam)) _exit(4);
  std::fputs("service\n", out);
  std::string lines;
  while (true) {
    CallbackMessage message{};
    while (steam.get(steam.pipe, &message)) {
      const bool closing = message.callback == kSteamClosing;
      steam.release(steam.pipe);
      if (closing) _exit(0);
    }
    service.answer(out);
    std::vector<pollfd> sockets = steam.sockets;
    sockets.push_back({input, POLLIN, 0});
    if (poll(sockets.data(), sockets.size(), service.waiting() ? 30 : -1) <= 0) {
      continue;
    }
    const bool asked = sockets.back().revents != 0;
    sockets.pop_back();
    if (disconnected(sockets)) _exit(0);
    if (!asked) {
      // Never spin on a socket that stays readable.
      usleep(10000);
      continue;
    }
    char buffer[4096];
    const ssize_t length = read(input, buffer, sizeof(buffer));
    if (length <= 0) _exit(0);
    lines.append(buffer, static_cast<size_t>(length));
    for (size_t end; (end = lines.find('\n')) != std::string::npos;) {
      service.ask(lines.substr(0, end), out);
      lines.erase(0, end + 1);
    }
  }
}

int steam_events_run(const char* steam_root, bool chat, const char* appid) {
  return run(steam_root, chat, appid, false);
}

int steam_friends_print(const char* steam_root) {
  return run(steam_root, false, nullptr, true);
}
