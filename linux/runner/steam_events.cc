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

#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "steam_apps.h"
#include "steam_interfaces.h"
#include "steam_remote.h"

std::string class_name(void* object) {
  const auto* type = (*static_cast<void***>(object))[-1];
  return type != nullptr ? static_cast<const char* const*>(type)[1] : "";
}

int method_named(void* object, const char* name) {
  constexpr size_t kMost = 600;
  constexpr size_t kLength = 512;
  void** table = *static_cast<void***>(object);
  Dl_info library{};
  Dl_info found{};
  if (dladdr(table[0], &library) == 0) return -1;
  const auto inside = [&](const void* address) {
    return dladdr(address, &found) != 0 && found.dli_fbase == library.dli_fbase;
  };
  std::vector<const uint8_t*> methods;
  while (methods.size() < kMost && inside(table[methods.size()])) {
    methods.push_back(static_cast<const uint8_t*>(table[methods.size()]));
  }
  std::vector<const uint8_t*> sorted = methods;
  std::sort(sorted.begin(), sorted.end());
  for (size_t i = 0; i < methods.size(); ++i) {
    const auto next = std::upper_bound(sorted.begin(), sorted.end(), methods[i]);
    const size_t length =
        next == sorted.end()
            ? kLength
            : std::min<size_t>(kLength, static_cast<size_t>(*next - methods[i]));
    for (size_t at = 0; at + 7 <= length; ++at) {
      const uint8_t* code = methods[i] + at;
      // lea <register>, [rip + offset]
      if ((code[0] & 0xfb) != 0x48 || code[1] != 0x8d || (code[2] & 0xc7) != 5) {
        continue;
      }
      int32_t offset = 0;
      std::memcpy(&offset, code + 3, sizeof(offset));
      const uint8_t* text = code + 7 + offset;
      if (inside(text) && std::strcmp(reinterpret_cast<const char*>(text), name) == 0) {
        return static_cast<int>(i);
      }
    }
  }
  return -1;
}

void* create_engine(void* library) {
  using CreateInterface = void* (*)(const char*, int*);
  const auto create =
      reinterpret_cast<CreateInterface>(dlsym(library, "CreateInterface"));
  void* engine =
      create != nullptr ? create("CLIENTENGINE_INTERFACE_VERSION005", nullptr) : nullptr;
  // It is not made for others and can change with any update of Steam.
  return engine != nullptr && class_name(engine) == "12CSteamClient" ? engine : nullptr;
}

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
// Blocked people, and those who were friends before.
constexpr int kIgnored = 0x200 | 0x400;
// How often changes are passed on.
constexpr gint64 kPeopleInterval = 5 * G_USEC_PER_SEC;
constexpr int kDialogSize = 4096;
constexpr int kSteamIdOffset = 8192;
constexpr int kAppIdOffset = 8200;
constexpr int kMinimumSize = 8208;

void put_number(std::string* out, uint64_t value) {
  for (; value > 0x7f; value >>= 7) out->push_back(static_cast<char>(value | 0x80));
  out->push_back(static_cast<char>(value));
}

void put_fixed(std::string* out, char tag, uint64_t value) {
  out->push_back(tag);
  out->append(reinterpret_cast<const char*>(&value), sizeof(value));
}

// Sends one of the messages Steam's own friends list sends, over the connection
// Steam has. Steam adds who it is from by itself. [app] is 0 or the game it is
// about.
bool send_message(void* library, int pipe, int user, uint64_t self, uint32_t type,
                  uint32_t app, const std::string& body) {
  constexpr int kGetSharedConnection = 69;
  void* engine = create_engine(library);
  if (engine == nullptr) return false;
  void* shared = steam_call<void*>(engine, kGetSharedConnection, user, pipe);
  if (shared == nullptr || class_name(shared) != "26IClientSharedConnectionMap") {
    return false;
  }
  std::string header;
  put_fixed(&header, 0x09, self);
  if (app != 0) {
    header.push_back(0x18);  // routing_appid
    put_number(&header, app);
  }
  type |= 0x80000000;
  const auto length = static_cast<uint32_t>(header.size());
  std::string message(reinterpret_cast<const char*>(&type), sizeof(type));
  message.append(reinterpret_cast<const char*>(&length), sizeof(length));
  message += header;
  message += body;
  const auto connection = steam_call<uint32_t>(shared, 0);  // AllocateSharedConnection
  if (connection == 0) return false;
  const bool sent = steam_call<bool>(shared, 2, connection,
                               static_cast<const void*>(message.data()),
                               static_cast<uint32_t>(message.size()));
  steam_call<void>(shared, 1, connection);  // ReleaseSharedConnection
  return sent;
}

// What Steam's own friends list sends when the user picks a status. Steam leaves
// that to its browser, so nothing happens without one unless it is sent from
// here, over the connection Steam has. Steam adds who it is from by itself.
bool send_status(void* library, int pipe, int user, uint64_t self, int state) {
  // CMsgClientChangeStatus: persona_state, persona_set_by_user and
  // need_persona_response.
  const char body[] = {0x08, static_cast<char>(state), 0x28, 1, 0x38, 1};
  return send_message(library, pipe, user, self, 716, 0,
                      std::string(body, sizeof(body)));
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
    friends_ = steam_call<void*>(client, 8, user, pipe, "SteamFriends018");
    lobbies_ = steam_call<void*>(client, 10, user, pipe, "SteamMatchMaking009");
    void* self = steam_call<void*>(client, 5, user, pipe, "SteamUser023");
    if (self != nullptr) self_ = steam_call<uint64_t>(self, 2);  // GetSteamID
    library_ = library;
    pipe_ = pipe;
    user_ = user;
    return friends_ != nullptr;
  }

  // SetListenForFriendsMessages
  bool listen() { return steam_call<bool>(friends_, 62, true); }

  // GetFriendMessage
  std::string read(uint64_t id, int number) {
    std::vector<char> text(8192);
    int type = 0;
    const int length =
        steam_call<int>(friends_, 64, id, number, static_cast<void*>(text.data()),
                  static_cast<int>(text.size()) - 1, &type);
    if (length <= 0 || type != kChatText) return "";
    return text.data();
  }

  uint64_t self() const { return self_; }

  // As friends see it, GetFriendPersonaState. GetPersonaState stays at what it
  // was when Steam started.
  int state() { return steam_call<int>(friends_, 5, self_); }

  // Later versions of the interface no longer have this, but Steam still serves
  // those that do.
  bool set_state(void* library, int pipe, int user, int state) {
    using CreateInterface = void* (*)(const char*, int*);
    const auto create =
        reinterpret_cast<CreateInterface>(dlsym(library, "CreateInterface"));
    void* client = create != nullptr ? create("SteamClient020", nullptr) : nullptr;
    void* old = client != nullptr
                    ? steam_call<void*>(client, 8, user, pipe, "SteamFriends002")
                    : nullptr;
    // GetPersonaState, to be sure that it is what it should be.
    if (old == nullptr ||
        steam_call<int>(old, 2) != steam_call<int>(friends_, 1)) {
      return false;
    }
    steam_call<void>(old, 3, state);  // SetPersonaState
    return true;
  }

  // Into the lobby the player is in, else with what the game itself offers to
  // friends who want to join. False when it has neither. [app] is the game being
  // played, which this need not be connected as.
  bool invite(uint64_t id, uint32_t app) {
    Played played;
    // GetFriendGamePlayed. Steam only knows it while the user is not offline.
    if (steam_call<bool>(friends_, 7, self_, static_cast<void*>(&played)) &&
        played.lobby != 0 && (played.game & 0xffffff) == app) {
      // InviteUserToLobby, which only a game may use.
      if (lobbies_ != nullptr && steam_call<bool>(lobbies_, 16, played.lobby, id)) {
        return true;
      }
      // CMsgClientMMSInviteToLobby
      std::string body = "\x08";
      put_number(&body, app);
      put_fixed(&body, 0x11, played.lobby);
      put_fixed(&body, 0x19, id);
      return send_message(library_, pipe_, user_, self_, 6621, app, body);
    }
    constexpr int kGetFriends = 13;
    void* engine = create_engine(library_);
    void* own = engine != nullptr ? steam_call<void*>(engine, kGetFriends, user_, pipe_)
                                  : nullptr;
    if (own == nullptr || class_name(own) != "17IClientFriendsMap") return false;
    const int presence = method_named(own, "GetFriendRichPresence");
    const int send = method_named(own, "InviteUserToGame");
    if (presence < 0 || send < 0) return false;
    const char* connect = steam_call<const char*>(own, presence, app, self_,
                                            static_cast<const char*>("connect"));
    if (connect == nullptr || *connect == '\0') return false;
    return steam_call<bool>(own, send, app, id, std::string(connect).c_str());
  }

  // ReplyToFriendMessage
  bool send(uint64_t id, const char* text) {
    return steam_call<bool>(friends_, 63, id, text);
  }

  // Everyone Steam knows about, as JSON:
  //   friends: id, name, nickname, state (EPersonaState), level and, in a game,
  //            app (0 when it is not on Steam), lobby and connect
  //   requests, sent, blocked: id, name
  //   recent: id, name, app, time; people met in games
  std::string people() {
    JsonBuilder* json = json_builder_new();
    json_builder_begin_object(json);
    number(json, "me", state());
    list(json, "friends", kFriends);
    list(json, "requests", kRequested);
    list(json, "sent", kSent);
    list(json, "blocked", kIgnored);
    json_builder_set_member_name(json, "recent");
    json_builder_begin_array(json);
    const int met = steam_call<int>(friends_, 48);  // GetCoplayFriendCount
    for (int i = 0; i < met && i < 50; ++i) {
      const auto id = steam_call<uint64_t>(friends_, 49, i);  // GetCoplayFriend
      json_builder_begin_object(json);
      person(json, id);
      number(json, "app", steam_call<uint32_t>(friends_, 51, id));  // GetFriendCoplayGame
      number(json, "time", steam_call<int>(friends_, 50, id));      // GetFriendCoplayTime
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
    steam_call<bool>(friends_, 36, id, true);
    text(json, "id", std::to_string(id).c_str());
    text(json, "name", steam_call<const char*>(friends_, 6, id));  // GetFriendPersonaName
  }

  void list(JsonBuilder* json, const char* name, int flag) {
    json_builder_set_member_name(json, name);
    json_builder_begin_array(json);
    const int count = steam_call<int>(friends_, 2, flag);  // GetFriendCount
    for (int i = 0; i < count; ++i) {
      const auto id = steam_call<uint64_t>(friends_, 3, i, flag);  // GetFriendByIndex
      json_builder_begin_object(json);
      person(json, id);
      if (flag == kFriends) {
        text(json, "nickname", steam_call<const char*>(friends_, 10, id));
        number(json, "state", steam_call<int>(friends_, 5, id));  // GetFriendPersonaState
        number(json, "level", steam_call<int>(friends_, 9, id));  // GetFriendSteamLevel
        Played played;
        if (steam_call<bool>(friends_, 7, id, static_cast<void*>(&played))) {
          // The next byte is 0 for a game on Steam.
          const bool other = ((played.game >> 24) & 0xff) != 0;
          number(json, "app", other ? 0 : played.game & 0xffffff);
          if (played.lobby != 0) {
            text(json, "lobby", std::to_string(played.lobby).c_str());
          }
          text(json, "connect",
               steam_call<const char*>(friends_, 43, id, static_cast<const char*>("connect")));
        }
      }
      json_builder_end_object(json);
    }
    json_builder_end_array(json);
  }

  void* library_ = nullptr;
  int pipe_ = 0;
  int user_ = 0;
  void* friends_ = nullptr;
  void* lobbies_ = nullptr;
  uint64_t self_ = 0;
};

// Reads "send" and "invite" lines. False once there are no more.
bool read_commands(int fd, std::string* buffer, FriendChat* chat, uint32_t app,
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
      std::fprintf(out, "sent %llu %d\n", number, app != 0 && chat->invite(id, app) ? 1 : 0);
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

int run(const char* steam_root, bool chat, const char* appid, uint32_t app) {
  FILE* out = nullptr;
  int input = -1;
  if (!take_streams(&out, &input)) return 1;
  Connection steam;
  // The game's own chat calls need its appid.
  if (!connect_steam(steam_root, chat ? appid : nullptr, input, &steam)) return 1;
  const auto [library, get, release, pipe, user, connected] = steam;
  std::fputs("ready\n", out);
  FriendChat friends;
  bool reading = false;
  const bool known = friends.start(library, pipe, user);
  if (known && app != 0) std::fputs("invites\n", out);
  if (chat && known) {
    std::fputs("chat\n", out);
    reading = appid != nullptr && friends.listen();
    if (reading) std::fputs("reading\n", out);
  } else if (!known || app == 0) {
    close(input);
    input = -1;
  }
  std::string commands;
  std::string people;
  bool changed = known;
  // Names arrive shortly after the first question.
  gint64 next = g_get_monotonic_time() + G_USEC_PER_SEC;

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
    if (commanded && !read_commands(input, &commands, &friends, app, out)) {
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
    "Community.DeleteCommentFromThread#1",
    "Community.GetCommentThread#1",
    "Community.PostCommentToThread#1",
    "Player.AddFriend#1",  // Also accepts a request.
    "Player.RemoveFriend#1",  // Also turns one down.
    "Player.IgnoreFriend#1",  // Blocks, or no longer.
    "Player.GetEmoticonList#1",
    // What a profile shows, and which lobby the user is in.
    "Player.GetPlayerLinkDetails#1",
    "Player.GetProfileItemsEquipped#1",
    "Player.GetProfileCustomization#1",
    "Player.GetFavoriteBadge#1",
    "Player.GetOwnedGames#1",
    "Player.GetTopAchievementsForGames#1",
    "Player.GetAchievementsProgress#1",
    "FriendMessages.GetRecentMessages#1",
    "FriendMessages.GetActiveMessageSessions#1",
    "FriendMessages.SendMessage#1",
    "ChatRoom.GetMyChatRoomGroups#1",
    "ChatRoom.GetChatRoomGroupState#1",
    "ChatRoom.GetMessageHistory#1",
    "ChatRoom.SendChatMessage#1",
    "ChatRoom.LeaveChatRoomGroup#1",
    "ChatRoom.CreateChatRoomGroup#1",
    "ChatRoom.RenameChatRoomGroup#1",
    "ChatRoom.InviteFriendToChatRoomGroup#1",
    "ChatRoom.CreateChatRoom#1",
    "ChatRoom.RenameChatRoom#1",
    "ChatRoom.DeleteChatRoom#1",
    // Favourite friends, categories and quick invite links.
    "FriendsList.GetFavorites#1",
    "FriendsList.SetFavorites#1",
    "FriendsList.GetCategories#1",
    "UserAccount.GetFriendInviteTokens#1",
    "UserAccount.CreateFriendInviteToken#1",
    "UserAccount.RevokeFriendInviteToken#1",
    "UserAccount.ViewFriendInviteToken#1",
    "UserAccount.RedeemFriendInviteToken#1",
    // The collections of Steam's library.
    "CloudConfigStore.Download#1",
    "CloudConfigStore.Upload#1",
    // A picture for a chat.
    "Cloud.BeginUGCUpload#1",
    "Cloud.CommitUGCUpload#1",
    "Cloud.GetFileDetails#1",
    // What Steam keeps for a game. Only the list is read.
    "Cloud.EnumerateUserFiles#1",
    "Wishlist.GetWishlist#1",
    "Wishlist.AddToWishlist#1",
    "Wishlist.RemoveFromWishlist#1",
    "PublishedFile.QueryFiles#1",
    "PublishedFile.GetDetails#1",
    "PublishedFile.GetUserFiles#1",
    "PublishedFile.AreFilesInSubscriptionList#1",
    "PublishedFile.Subscribe#1",
    "PublishedFile.Unsubscribe#1",
    "PublishedFile.Vote#1",
    "PublishedFile.GetUserVoteSummary#1",
    "PublishedFile.SetSubscriptionListFromCollection#1",
    "FamilyGroups.GetFamilyGroupForUser#1",
    "FamilyGroups.GetSharedLibraryApps#1",
    "Econ.GetInventoryItemsWithDescriptions#1",
    "UserReviews.CheckCanUserWriteReview#1",
    "UserReviews.GetIndividualRecommendations#1",
    "UserReviews.Update#1",
    "UserReviews.GetFriendsRecommendedApp#1",
    "Checkout.GetFriendOwnershipForGifting#1",
    "AccountCart.AddItemsToCart#1",
    "AccountCart.GetCart#1",
    "AccountCart.RemoveItemFromCart#1",
    "AccountCart.ModifyLineItem#1",  // Only what a gift says.
    // Keys, free games, and what the user follows, hides or keeps to themselves.
    "Store.RegisterCDKey#1",
    "Store.GetGamesFollowed#1",
    "StorePreferences.GetIgnoreList#1",
    "Checkout.AddFreeLicense#1",
    "AccountPrivateApps.GetPrivateAppList#1",
    "AccountPrivateApps.ToggleAppPrivacy#1",
    "SteamNotification.GetSteamNotifications#1",
    "SteamNotification.GetPreferences#1",
    "SteamNotification.SetPreferences#1",
    // Who plays a game, how achievements compare and what friends did.
    "Player.GetFriendsGameplayInfo#1",
    "Player.GetUserAchievements#1",
    "Player.GetGameAchievements#1",
    "UserNews.GetUserNews#1",
    // The look of the user's own profile, and their badges.
    "Player.GetProfileItemsOwned#1",
    "Player.GetProfileThemesAvailable#1",
    "Player.SetAvatarFrame#1",
    "Player.SetAnimatedAvatar#1",
    "Player.SetProfileBackground#1",
    "Player.SetMiniProfileBackground#1",
    "Player.SetProfileTheme#1",
    "Player.SetFavoriteBadge#1",
    "Player.GetGameBadgeLevels#1",
    "Quest.GetCommunityItemDefinitions#1",
    "Quest.GetCommunityInventory#1",
    "LoyaltyRewards.GetSummary#1",
    "LoyaltyRewards.QueryRewardItems#1",
    "LoyaltyRewards.RedeemPoints#1",
    // Awards for reviews, paid with points.
    "LoyaltyRewards.GetReactionConfig#1",
    "LoyaltyRewards.GetReactions#1",
    "LoyaltyRewards.AddReaction#1",
    // The family and its children.
    "FamilyGroups.GetPlaytimeSummary#1",
    "FamilyGroups.GetPurchaseRequests#1",
    "FamilyGroups.RespondToRequestedPurchase#1",
    "Parental.GetParentalSettings#1",
    "Parental.SetParentalSettings#1",
    "Parental.GetRequests#1",
    "Parental.ApprovePlaytime#1",
    "Parental.ApproveFeatureAccess#1",
    // Downloads on the user's other computers.
    "ClientComm.GetAllClientLogonInfo#1",
    "ClientComm.GetClientAppList#1",
    "ClientComm.InstallClientApp#1",
    "ClientComm.EnableOrDisableDownloads#1",
    "Playtest.GetUserStatus#1",
    "Playtest.RequestInvite#1",
    // The Steam Awards.
    "StoreSales.GetVoteDefinitions#1",
    "StoreSales.GetUserVotes#1",
    "StoreSales.SetVote#1",
    "UserAccount.GetClientWalletDetails#1",
};
// Steam answers nothing to these.
constexpr const char* kNotices[] = {
    "FriendMessages.AckMessage#1",  // A conversation was read.
    "ChatRoom.AckChatMessage#1",
    "SteamNotification.MarkNotificationsRead#1",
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
    messages_ = steam_call<void*>(client, 12, steam.user, steam.pipe,
                            "STEAMUNIFIEDMESSAGES_INTERFACE_VERSION001");
    apps_ = steam_call<void*>(client, 12, steam.user, steam.pipe,
                        "STEAMAPPS_INTERFACE_VERSION008");
    return messages_ != nullptr;
  }

  bool waiting() const { return !asked_.empty(); }

  // Which of the apps in "<appid> <appid>..." the user has, as {"apps": [...]}.
  std::string owned(const std::string& line) {
    if (apps_ == nullptr) return "null";
    std::string out;
    const char* at = line.c_str();
    while (*at != '\0') {
      gchar* end = nullptr;
      const auto app = static_cast<uint32_t>(g_ascii_strtoull(at, &end, 10));
      if (end == at) break;
      at = end;
      while (*at == ' ') ++at;
      // BIsSubscribedApp
      if (app != 0 && steam_call<bool>(apps_, 6, app)) {
        out += (out.empty() ? "" : ",") + std::to_string(app);
      }
    }
    return "{\"apps\":[" + out + "]}";
  }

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
        handle = steam_call<uint64_t>(messages_, 0, method,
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
        noticed = steam_call<bool>(messages_, 4, method, static_cast<const void*>(body),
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
      const bool done = steam_call<bool>(messages_, 1, asked.handle, &size, &result);
      if (!done && g_get_monotonic_time() < asked.until) {
        ++i;
        continue;
      }
      std::vector<guchar> body(size + 1);
      if (!done) result = 0;
      // GetMethodResponseData
      if (done && size > 0 &&
          !steam_call<bool>(messages_, 2, asked.handle, static_cast<void*>(body.data()),
                      size, false)) {
        result = 0;
      }
      steam_call<bool>(messages_, 3, asked.handle);  // ReleaseMethod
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
  void* apps_ = nullptr;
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
  FriendChat friends;
  const bool known = friends.start(steam.library, steam.pipe, steam.user);
  SteamApps apps;
  apps.start(steam.library, steam.pipe, steam.user);
  SteamRemote remote;
  remote.start(steam.library, steam.pipe);
  std::string lines;
  while (true) {
    CallbackMessage message{};
    while (steam.get(steam.pipe, &message)) {
      const bool closing = message.callback == kSteamClosing;
      remote.heard(message.callback, message.data, message.size);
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
      const std::string line = lines.substr(0, end);
      // "do <number> <verb> <arguments>"
      if (const size_t verb = line.find(' ', 3);
          line.compare(0, 3, "do ") == 0 && verb != std::string::npos) {
        const std::string wanted = line.substr(verb + 1);
        const std::string answer = wanted.compare(0, 6, "owned ") == 0
                                       ? service.owned(wanted.substr(6))
                                   : SteamRemote::knows(wanted) ? remote.ask(wanted)
                                   : wanted != "people" ? apps.ask(wanted)
                                   : known            ? friends.people()
                                                      : "null";
        std::fprintf(out, "did %s %s\n", line.substr(3, verb - 3).c_str(),
                     answer.c_str());
      } else {
        service.ask(line, out);
      }
      lines.erase(0, end + 1);
    }
  }
}

int steam_events_run(const char* steam_root, bool chat, const char* appid,
                     uint32_t playing) {
  return run(steam_root, chat, appid, playing);
}

int steam_state_run(const char* steam_root, int state) {
  FILE* out = nullptr;
  int input = -1;
  if (state < 0 || state > 7 || !take_streams(&out, &input)) return 1;
  Connection steam;
  if (!connect_steam(steam_root, nullptr, input, &steam)) return 1;
  FriendChat friends;
  if (!friends.start(steam.library, steam.pipe, steam.user) ||
      !friends.set_state(steam.library, steam.pipe, steam.user, state)) {
    _exit(4);
  }
  const auto wait = [&](int tenths) {
    for (int i = 0; i < tenths && friends.state() != state; ++i) usleep(100000);
    return friends.state() == state;
  };
  // Steam's browser takes care of it where it runs.
  if (!wait(10) &&
      send_status(steam.library, steam.pipe, steam.user, friends.self(), state)) {
    wait(40);
  }
  std::fprintf(out, "state %d\n", friends.state());
  std::fflush(out);
  _exit(0);
}
