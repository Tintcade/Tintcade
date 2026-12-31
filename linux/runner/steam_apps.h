#ifndef TINTCADE_STEAM_APPS_H_
#define TINTCADE_STEAM_APPS_H_

#include <map>
#include <string>

#include "steam_settings.h"

// What Steam's own library does with games: installing, updating, moving,
// checking, betas, DLC, cloud saves and limits. The running Steam does the work;
// this only tells it to.
//
// Its interfaces for that are not published. Every method is looked up by the
// name it mentions, the interface has to be of the expected class, and nothing
// is changed before Steam answered a question with something that makes sense.
// If an update of Steam changes them, there is just no answer.
class SteamApps {
 public:
  void start(void* library, int pipe, int user);

  // Answers "<verb> <arguments>" with JSON, or "null" when Steam does not know
  // it. Those that change something answer {"ok": bool, "result": number}.
  //   overview              the library folders, limits and what is downloading
  //   status <appid>...     how far each is, cheap enough to ask every second
  //   app <appid>           builds, size, betas, DLC and cloud saves
  //   install <appid> <folder>
  //   uninstall|update|validate|stop-validate|stop-move <appid>
  //   move <appid> <folder>
  //   beta <appid> <base64 name>, password <appid> <base64>
  //   auto-update <appid> <0: as set for all, 1: when launched, 2: first, 3: always>
  //   dlc|cloud <...> <0 or 1>, keep <appid> <1: this computer's saves>
  //   downloading <0 or 1>, limit <kbps>, hours <0 or 1> <from> <to>
  //   nickname <steam id> <base64>, library <base64 path>
  // and what steam_settings.h knows.
  std::string ask(const std::string& line);

 private:
  struct Interface {
    void* object = nullptr;
    std::map<std::string, int> methods;
  };

  template <typename Result, typename... Args>
  Result call_named(Interface* of, const char* name, Args... args);
  bool sane();

  Interface apps_, info_, cloud_, friends_;
  SteamSettings settings_;
  bool missing_ = false;
};

#endif  // TINTCADE_STEAM_APPS_H_
