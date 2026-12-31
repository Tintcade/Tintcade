#ifndef TINTCADE_STEAM_SETTINGS_H_
#define TINTCADE_STEAM_SETTINGS_H_

#include <map>
#include <string>

// Settings the running Steam keeps itself: from where it downloads, shaders, and
// which phones and televisions may play from this computer.
//
// As in steam_apps.h, there is just no answer when Steam changed.
class SteamSettings {
 public:
  void start(void* library, int pipe, int user);

  // Whether ask() is for "<verb> <arguments>".
  static bool knows(const std::string& line);

  // Answers with JSON, or "null":
  //   settings                    the region, shaders and paired devices
  //   region <cell>               from where to download
  //   shaders <0 or 1>            get them before a game starts
  //   shader-work <0 or 1>        and prepare them while nothing is played
  //   pair <4 digits>             lets the device in that shows them
  //   refuse                      does not
  //   unpair <device>, unpair-all
  //   stream-pin <digits or ->    what a device has to enter each time
  std::string ask(const std::string& line);

 private:
  struct Interface {
    void* object = nullptr;
    std::map<std::string, int> methods;
  };

  template <typename Result, typename... Args>
  Result call(Interface* of, const char* name, Args... args);

  Interface user_, utils_, shaders_, remote_;
  bool missing_ = false;
};

#endif  // TINTCADE_STEAM_SETTINGS_H_
