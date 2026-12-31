#ifndef TINTCADE_STEAM_INTERFACES_H_
#define TINTCADE_STEAM_INTERFACES_H_

#include <string>

// Steam's interfaces are C++ classes, whose methods keep their place within a
// version.
template <typename Result, typename... Args>
Result steam_call(void* object, int method, Args... args) {
  using Method = Result (*)(void*, Args...);
  return (*static_cast<Method**>(object))[method](object, args...);
}

// Of a C++ object, as the compiler mangles it.
std::string class_name(void* object);

// Where the method called [name] is in the class of [object], or -1. The methods
// of Steam's own interfaces move with its updates, but each mentions its name.
int method_named(void* object, const char* name);

// IClientEngine, or null when it is not what it should be.
void* create_engine(void* library);

#endif  // TINTCADE_STEAM_INTERFACES_H_
