#ifndef TINTCADE_STEAM_REMOTE_H_
#define TINTCADE_STEAM_REMOTE_H_

#include <cstdint>
#include <map>
#include <string>

// Remote Play: the user's other computers, and playing a game that runs on one
// of them. The running Steam finds them and shows the picture with its own
// streaming program; its browser has no part in that.
//
// As in steam_apps.h, there is just no answer when Steam changed.
class SteamRemote {
 public:
  void start(void* library, int pipe);

  // Whether ask() is for "<verb> <arguments>".
  static bool knows(const std::string& line);

  // Answers with JSON, or "null":
  //   remote <appid>              Remote Play and the computers, with how far
  //                               the game is there
  //   remote-play <0 or 1>        turns it on or off for this computer
  //   stream <computer> <appid>   {"handle": text}
  //   stream-state <handle> <computer> <appid>
  //   stop-stream <computer>
  std::string ask(const std::string& line);

  // What Steam tells everybody connected to it. Says how a start went.
  void heard(int callback, const uint8_t* data, int size);

 private:
  template <typename Result, typename... Args>
  Result call(const char* name, Args... args);
  bool sane();
  bool connected(uint64_t computer);

  void* object_ = nullptr;
  std::map<std::string, int> methods_;
  std::map<uint64_t, int> results_;
  bool missing_ = false;
};

#endif  // TINTCADE_STEAM_REMOTE_H_
