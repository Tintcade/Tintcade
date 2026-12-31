#include "overlay_programs.h"

#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/shape.h>
#include <X11/extensions/XInput2.h>
#include <X11/extensions/sync.h>
#include <gdk/gdkx.h>
#include <gtk/gtk.h>
#ifdef HAVE_XRES
#include <X11/extensions/XRes.h>
#endif
#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cstring>
#include <fstream>
#include <set>

namespace {

constexpr char kMark[] = "TINTCADE_OVERLAY_PROGRAM";
constexpr int kOpenSeconds = 25;  // Some programs update themselves first.
constexpr int kRaiseSeconds = 6;

// What only the game and the overlay need.
constexpr const char* kGameVariables[] = {"SteamAppId", "SteamGameId",
                                          "STEAM_COMPAT_APP_ID",
                                          "TINTCADE_GAME_ID", "LD_PRELOAD"};

// Windows of other programs can be gone at any moment.
struct Trap {
  explicit Trap(GdkDisplay* display) : display(display) {
    gdk_x11_display_error_trap_push(display);
  }
  ~Trap() { gdk_x11_display_error_trap_pop_ignored(display); }
  GdkDisplay* display;
};

Display* x(void* display) { return static_cast<Display*>(display); }

Atom atom(Display* display, const char* name) {
  return gdk_x11_get_xatom_by_name_for_display(
      gdk_x11_lookup_xdisplay(display), name);
}

std::vector<unsigned long> property(Display* display, Window window,
                                    const char* name, Atom type) {
  std::vector<unsigned long> out;
  Atom actual = None;
  int format = 0;
  unsigned long count = 0, left = 0;
  unsigned char* bytes = nullptr;
  if (XGetWindowProperty(display, window, atom(display, name), 0, 1024, False, type,
                         &actual, &format, &count, &left, &bytes) == Success &&
      actual == type && format == 32) {
    const auto* values = reinterpret_cast<unsigned long*>(bytes);
    out.assign(values, values + count);
  }
  if (bytes != nullptr) XFree(bytes);
  return out;
}

void set_atoms(Display* display, Window window, const char* name,
               std::vector<unsigned long> atoms) {
  XChangeProperty(display, window, atom(display, name), XA_ATOM, 32,
                  PropModeReplace, reinterpret_cast<unsigned char*>(atoms.data()),
                  static_cast<int>(atoms.size()));
}

pid_t window_pid(Display* display, Window window) {
#ifdef HAVE_XRES
  // Known from the start, and right for programs in a sandbox.
  XResClientIdSpec spec{window, XRES_CLIENT_ID_PID_MASK};
  long count = 0;
  XResClientIdValue* values = nullptr;
  if (XResQueryClientIds(display, 1, &spec, &count, &values) == Success) {
    pid_t pid = -1;
    for (long i = 0; i < count && pid <= 0; ++i) pid = XResGetClientPid(&values[i]);
    XResClientIdsDestroy(count, values);
    if (pid > 0) return pid;
  }
#endif
  const auto pid = property(display, window, "_NET_WM_PID", XA_CARDINAL);
  return pid.empty() ? 0 : static_cast<pid_t>(pid[0]);
}

std::string process_mark(pid_t pid) {
  std::ifstream env("/proc/" + std::to_string(pid) + "/environ", std::ios::binary);
  const std::string wanted = std::string(kMark) + "=";
  std::string entry;
  while (std::getline(env, entry, '\0')) {
    if (entry.compare(0, wanted.size(), wanted) == 0) {
      return entry.substr(wanted.size());
    }
  }
  return "";
}

pid_t parent_of(pid_t pid) {
  std::ifstream stat("/proc/" + std::to_string(pid) + "/stat");
  std::string line;
  if (!std::getline(stat, line)) return 0;
  const size_t close = line.rfind(')');
  int parent = 0;
  if (close == std::string::npos ||
      std::sscanf(line.c_str() + close + 1, " %*c %d", &parent) != 1) {
    return 0;
  }
  return parent;
}

// A process that ended can stay listed until its parent looks.
bool is_alive(pid_t pid) {
  std::ifstream stat("/proc/" + std::to_string(pid) + "/stat");
  std::string line;
  if (!std::getline(stat, line)) return false;
  const size_t close = line.rfind(')');
  return close != std::string::npos && line.compare(close, 3, ") Z") != 0;
}

// The program a window of tintcade-nest belongs to.
std::string nested_program(Display* display, Window window) {
  Atom actual = None;
  int format = 0;
  unsigned long count = 0, left = 0;
  unsigned char* bytes = nullptr;
  std::string out;
  if (XGetWindowProperty(display, window, atom(display, "_TINTCADE_PROGRAM"), 0, 256,
                         False, AnyPropertyType, &actual, &format, &count, &left,
                         &bytes) == Success &&
      format == 8 && bytes != nullptr) {
    out.assign(reinterpret_cast<char*>(bytes), count);
  }
  if (bytes != nullptr) XFree(bytes);
  return out;
}

std::string lower(const std::string& text) {
  gchar* folded = g_ascii_strdown(text.c_str(), -1);
  std::string out = folded;
  g_free(folded);
  return out;
}

std::string class_of(Display* display, Window window) {
  XClassHint hint{};
  if (!XGetClassHint(display, window, &hint)) return "";
  std::string out = hint.res_class != nullptr ? hint.res_class : "";
  if (hint.res_name != nullptr) XFree(hint.res_name);
  if (hint.res_class != nullptr) XFree(hint.res_class);
  return lower(out);
}

// In a shortcut of ours: the file it stands in for.
constexpr char kOriginal[] = "X-Tintcade-Original";

// Never the shortcut Tintcade made for it, but what that stands in for.
GDesktopAppInfo* find_program(const std::string& id) {
  GDesktopAppInfo* info = g_desktop_app_info_new(id.c_str());
  if (info == nullptr) return nullptr;
  gchar* original = g_desktop_app_info_get_string(info, kOriginal);
  if (original != nullptr) {
    g_object_unref(info);
    info = g_desktop_app_info_new_from_filename(original);
    g_free(original);
  }
  return info;
}

// What its windows are called. Few programs say so, most use their own name.
std::string expected_class(GDesktopAppInfo* info, const std::string& id) {
  const char* named = g_desktop_app_info_get_startup_wm_class(info);
  if (named != nullptr && *named != '\0') return lower(named);
  std::string name = id.substr(0, id.rfind(".desktop"));
  return lower(name);
}

bool same_class(const std::string& window, const std::string& wanted) {
  if (window.empty() || wanted.empty()) return false;
  if (window == wanted) return true;
  // org.gnome.Example, example-launcher.
  const size_t dot = wanted.rfind('.');
  if (dot != std::string::npos && window == wanted.substr(dot + 1)) return true;
  return wanted == window + "-launcher";
}

std::string first_line(const std::string& path) {
  std::ifstream file(path, std::ios::binary);
  std::string line;
  std::getline(file, line);
  return line;
}

// Whether a process was started as the program [id]. The desktop gives each one
// it starts a group with its name: app-gnome-<id>-<number>.scope
bool in_group_of(const std::string& process, const std::string& id) {
  const std::string group = first_line(process + "/cgroup");
  const size_t slash = group.rfind('/');
  if (slash == std::string::npos) return false;
  std::string unit = lower(group.substr(slash + 1));
  if (unit.compare(0, 4, "app-") != 0) return false;
  for (size_t at; (at = unit.find("\\x2d")) != std::string::npos;) {
    unit.replace(at, 4, "-");
  }
  const std::string name = "-" + lower(id.substr(0, id.rfind(".desktop")));
  const size_t found = unit.find(name);
  if (found == std::string::npos) return false;
  const char after = unit.c_str()[found + name.size()];
  return after == '-' || after == '@' || after == '.';
}

// The processes a program runs as, without those they started themselves.
std::vector<int> running_as(const std::string& id, const std::string& window_class,
                            const std::vector<std::string>& command) {
  // Any program can be run by one of these.
  static const std::set<std::string> kRunners = {
      "flatpak", "env", "sh", "bash", "python", "python3", "java", "electron",
      "node", "perl", "ruby", "wine", "snap", "gtk-launch", "gjs"};
  std::set<std::string> names = {window_class};
  if (!command.empty()) {
    gchar* name = g_path_get_basename(command[0].c_str());
    names.insert(lower(name));
    g_free(name);
  }
  std::set<int> found;
  DIR* processes = opendir("/proc");
  if (processes == nullptr) return {};
  while (const dirent* entry = readdir(processes)) {
    const int pid = std::atoi(entry->d_name);
    const std::string process = std::string("/proc/") + entry->d_name;
    struct stat about {};
    if (pid <= 1 || pid == getpid() || stat(process.c_str(), &about) != 0 ||
        about.st_uid != getuid()) {
      continue;
    }
    // The kernel only keeps this much of a name.
    const std::string name = lower(first_line(process + "/comm"));
    const bool named = std::any_of(
        names.begin(), names.end(), [&](const std::string& wanted) {
          return !wanted.empty() && kRunners.count(wanted) == 0 &&
                 name == wanted.substr(0, 15);
        });
    if ((named || in_group_of(process, id)) && is_alive(pid)) found.insert(pid);
  }
  closedir(processes);
  std::vector<int> out;
  for (const int pid : found) {
    if (found.count(parent_of(pid)) == 0) out.push_back(pid);
  }
  return out;
}

// The display for programs that use Wayland, or nothing where it cannot run.
const std::string& nest_path() {
  static const std::string path = [] {
    if (g_getenv("WAYLAND_DISPLAY") == nullptr) return std::string();
    gchar* self = g_file_read_link("/proc/self/exe", nullptr);
    if (self == nullptr) return std::string();
    gchar* folder = g_path_get_dirname(self);
    gchar* file = g_build_filename(folder, "tintcade-nest", nullptr);
    // A library can be missing.
    const char* command[] = {file, "--check", nullptr};
    int status = -1;
    const bool works =
        g_file_test(file, G_FILE_TEST_IS_EXECUTABLE) &&
        g_spawn_sync(nullptr, const_cast<char**>(command), nullptr,
                     static_cast<GSpawnFlags>(G_SPAWN_STDOUT_TO_DEV_NULL |
                                              G_SPAWN_STDERR_TO_DEV_NULL),
                     nullptr, nullptr, nullptr, nullptr, &status, nullptr) &&
        status == 0;
    const std::string out = works ? file : "";
    g_free(file);
    g_free(folder);
    g_free(self);
    return out;
  }();
  return path;
}

// The tintcade-nest a program runs in, or 0.
int nest_of(const std::string& id) {
  DIR* processes = opendir("/proc");
  if (processes == nullptr) return 0;
  int found = 0;
  while (const dirent* entry = readdir(processes)) {
    const int pid = std::atoi(entry->d_name);
    const std::string process = std::string("/proc/") + entry->d_name;
    if (pid <= 1 || first_line(process + "/comm") != "tintcade-nest") continue;
    std::ifstream command(process + "/cmdline", std::ios::binary);
    std::string word;
    for (int i = 0; i < 3 && std::getline(command, word, '\0'); ++i) {
      if (i == 2 && word == id && is_alive(pid)) found = pid;
    }
  }
  closedir(processes);
  return found;
}

// The same program, inside of tintcade-nest.
GDesktopAppInfo* nested(GDesktopAppInfo* info, const std::string& id) {
  const char* file = g_desktop_app_info_get_filename(info);
  if (nest_path().empty() || file == nullptr) return nullptr;
  GKeyFile* keys = g_key_file_new();
  GDesktopAppInfo* out = nullptr;
  if (g_key_file_load_from_file(keys, file, G_KEY_FILE_KEEP_TRANSLATIONS, nullptr)) {
    gchar* line = g_key_file_get_string(keys, G_KEY_FILE_DESKTOP_GROUP,
                                        G_KEY_FILE_DESKTOP_KEY_EXEC, nullptr);
    if (line != nullptr) {
      gchar* nest = g_shell_quote(nest_path().c_str());
      gchar* name = g_shell_quote(id.c_str());
      // A % has a meaning in there.
      std::string start = std::string(nest) + " --id " + name + " -- ";
      for (size_t at = 0; (at = start.find('%', at)) != std::string::npos; at += 2) {
        start.insert(at, 1, '%');
      }
      g_key_file_set_string(keys, G_KEY_FILE_DESKTOP_GROUP, G_KEY_FILE_DESKTOP_KEY_EXEC,
                            (start + line).c_str());
      g_free(name);
      g_free(nest);
      g_free(line);
      out = g_desktop_app_info_new_from_keyfile(keys);
    }
  }
  g_key_file_free(keys);
  return out;
}

bool made_by_us(const std::string& path) {
  GKeyFile* keys = g_key_file_new();
  const bool ours =
      g_key_file_load_from_file(keys, path.c_str(), G_KEY_FILE_NONE, nullptr) &&
      g_key_file_has_key(keys, G_KEY_FILE_DESKTOP_GROUP, kOriginal, nullptr);
  g_key_file_free(keys);
  return ours;
}

}  // namespace

bool open_outside(const char* uri) {
  gchar* scheme = g_uri_parse_scheme(uri);
  if (scheme == nullptr) return false;
  GAppInfo* app = nullptr;
  if (std::strcmp(scheme, "file") == 0) {
    GFile* file = g_file_new_for_uri(uri);
    app = g_file_query_default_handler(file, nullptr, nullptr);
    g_object_unref(file);
  } else {
    app = g_app_info_get_default_for_uri_scheme(scheme);
  }
  g_free(scheme);
  if (app == nullptr) return false;
  bool opened = false;
  if (G_IS_DESKTOP_APP_INFO(app)) {
    GAppLaunchContext* context = g_app_launch_context_new();
    // Only the overlay needs these, and the program is not the game.
    g_app_launch_context_unsetenv(context, "GDK_BACKEND");
    for (const char* name : kGameVariables) g_app_launch_context_unsetenv(context, name);
    GList uris{const_cast<char*>(uri), nullptr, nullptr};
    const int nowhere = ::open("/dev/null", O_RDWR | O_CLOEXEC);
    opened = g_desktop_app_info_launch_uris_as_manager_with_fds(
        G_DESKTOP_APP_INFO(app), &uris, context, G_SPAWN_SEARCH_PATH, nullptr, nullptr,
        nullptr, nullptr, -1, nowhere, nowhere, nullptr);
    if (nowhere >= 0) ::close(nowhere);
    g_object_unref(context);
  }
  g_object_unref(app);
  return opened;
}

void remove_shortcuts() {
  const std::string folder = std::string(g_get_user_data_dir()) + "/applications";
  GDir* files = g_dir_open(folder.c_str(), 0, nullptr);
  if (files == nullptr) return;
  while (const gchar* name = g_dir_read_name(files)) {
    const std::string path = folder + "/" + name;
    if (g_str_has_suffix(name, ".desktop") && made_by_us(path)) unlink(path.c_str());
  }
  g_dir_close(files);
}

std::vector<ProgramInfo> installed_programs() {
  std::vector<ProgramInfo> out;
  GList* all = g_app_info_get_all();
  for (GList* item = all; item != nullptr; item = item->next) {
    auto* app = G_APP_INFO(item->data);
    const char* id = g_app_info_get_id(app);
    if (id == nullptr || !g_app_info_should_show(app) || !G_IS_DESKTOP_APP_INFO(app)) {
      continue;
    }
    auto* info = G_DESKTOP_APP_INFO(app);
    if (g_desktop_app_info_get_boolean(info, "Terminal")) continue;
    const std::string name = lower(id);
    // The overlay belongs to one of them and does the work of the other.
    if (name == "steam.desktop" || name.find("tintcade") != std::string::npos) continue;
    const char* about = g_desktop_app_info_get_generic_name(info);
    if (about == nullptr) about = g_app_info_get_description(app);
    out.push_back({id, g_app_info_get_display_name(app), about != nullptr ? about : ""});
  }
  g_list_free_full(all, g_object_unref);
  std::sort(out.begin(), out.end(), [](const ProgramInfo& a, const ProgramInfo& b) {
    return g_utf8_collate(a.name.c_str(), b.name.c_str()) < 0;
  });
  return out;
}

std::vector<std::string> program_command(GDesktopAppInfo* info) {
  std::vector<std::string> out;
  gchar* line = g_desktop_app_info_get_string(info, "Exec");
  int count = 0;
  gchar** words = nullptr;
  if (line != nullptr && g_shell_parse_argv(line, &count, &words, nullptr)) {
    for (int i = 0; i < count; ++i) {
      std::string word;
      bool code = false;
      for (const char* at = words[i]; *at != '\0'; ++at) {
        if (*at != '%' || at[1] == '\0') {
          word += *at;
          continue;
        }
        ++at;
        if (*at == '%') {
          word += '%';
        } else if (*at == 'c') {
          word += g_app_info_get_name(G_APP_INFO(info));
        } else {
          code = true;
        }
      }
      // Flatpak marks where a file would go.
      if ((code && word.empty()) || word == "@@" || word == "@@u") continue;
      out.push_back(word);
    }
  }
  g_strfreev(words);
  g_free(line);
  return out;
}

GdkPixbuf* program_icon(const std::string& id, int size) {
  GDesktopAppInfo* info = find_program(id);
  if (info == nullptr) return nullptr;
  GIcon* icon = g_app_info_get_icon(G_APP_INFO(info));
  GtkIconInfo* found =
      icon != nullptr ? gtk_icon_theme_lookup_by_gicon(gtk_icon_theme_get_default(),
                                                       icon, size,
                                                       GTK_ICON_LOOKUP_FORCE_SIZE)
                      : nullptr;
  GdkPixbuf* pixbuf = found != nullptr ? gtk_icon_info_load_icon(found, nullptr) : nullptr;
  if (found != nullptr) g_object_unref(found);
  g_object_unref(info);
  return pixbuf;
}

ProgramHost::ProgramHost(GdkWindow* overlay, std::function<void(int)> changed)
    : overlay_(overlay),
      gdk_(gdk_window_get_display(overlay)),
      display_(GDK_DISPLAY_XDISPLAY(gdk_)),
      root_(DefaultRootWindow(GDK_DISPLAY_XDISPLAY(gdk_))),
      changed_(std::move(changed)),
      mark_(std::to_string(getpid()) + ".") {
  int events = 0, errors = 0, major = 0, minor = 0;
  if (XSyncQueryExtension(x(display_), &events, &errors) &&
      XSyncInitialize(x(display_), &major, &minor)) {
    sync_events_ = events;
  }
}

ProgramHost::~ProgramHost() {
  for (const guint timer : fetches_) g_source_remove(timer);
  changed_ = nullptr;
  for (Slot& slot : slots_) {
    if (slot.timer != 0) g_source_remove(slot.timer);
    let_go(slot, false);
    if (slot.holder != None) XDestroyWindow(x(display_), slot.holder);
  }
  if (settle_timer_ != 0) g_source_remove(settle_timer_);
  settle();
  XSync(x(display_), False);
}

void ProgramHost::set_state(int slot, ProgramState state) {
  Slot& s = slots_[slot];
  if (state != ProgramState::opening && s.timer != 0) {
    g_source_remove(s.timer);
    s.timer = 0;
  }
  if (s.state == ProgramState::opening && state != ProgramState::opening && s.nested) {
    XDeleteProperty(x(display_), root_, atom(x(display_), "_TINTCADE_OPENS"));
  }
  s.state = state;
  watch_root();
  if (changed_) changed_(slot);
}

// New windows only matter while there is a program they could belong to.
void ProgramHost::watch_root() {
  const bool wanted = std::any_of(
      std::begin(slots_), std::end(slots_), [](const Slot& slot) {
        return slot.state != ProgramState::off && slot.state != ProgramState::failed;
      });
  if (wanted == watching_) return;
  watching_ = wanted;
  GdkWindow* root =
      gdk_screen_get_root_window(gdk_display_get_default_screen(gdk_));
  const int events = gdk_window_get_events(root);
  gdk_window_set_events(root, static_cast<GdkEventMask>(
                                  wanted ? events | GDK_SUBSTRUCTURE_MASK
                                         : events & ~GDK_SUBSTRUCTURE_MASK));
}

void ProgramHost::make_holder(int slot) {
  Slot& s = slots_[slot];
  if (s.holder != None) return;
  // Not a GdkWindow, which would get in the way of its shape and events.
  Display* display = x(display_);
  const int screen = DefaultScreen(display);
  XSetWindowAttributes wanted{};
  wanted.background_pixel = 0x211f26;
  wanted.border_pixel = 0;
  wanted.colormap = DefaultColormap(display, screen);
  wanted.event_mask = SubstructureRedirectMask | SubstructureNotifyMask;
  s.holder = XCreateWindow(display, GDK_WINDOW_XID(overlay_), 0, 0, 1, 1, 0,
                           DefaultDepth(display, screen), InputOutput,
                           DefaultVisual(display, screen),
                           CWBackPixel | CWBorderPixel | CWColormap | CWEventMask,
                           &wanted);
  // The first click into a program is still ours, to give it the keyboard.
  XGrabButton(display, AnyButton, AnyModifier, s.holder, False, ButtonPressMask,
              GrabModeSync, GrabModeAsync, None, None);
}

bool ProgramHost::holds(unsigned long window) const {
  for (const Slot& slot : slots_) {
    for (const Child& child : slot.children) {
      if (child.window == window) return true;
    }
  }
  return false;
}

// Windows are told apart by the session of their process, or a mark in its
// environment if it left that. A program that ran before has neither; its new
// window is known by its name.
int ProgramHost::slot_of(unsigned long window, bool mapped) const {
  pid_t pid = window_pid(x(display_), window);
  if (pid == getpid()) return -1;
  const pid_t session = pid > 1 ? getsid(pid) : 0;
  for (int i = 0; i < kSlots; ++i) {
    if (slots_[i].state == ProgramState::off) continue;
    if ((session > 1 && slots_[i].session == session) ||
        (pid > 1 && slots_[i].process == pid)) {
      return i;
    }
  }
  for (int depth = 0; pid > 1 && depth < 8; ++depth, pid = parent_of(pid)) {
    const std::string mark = process_mark(pid);
    if (mark.empty()) continue;
    if (mark.compare(0, mark_.size(), mark_) != 0) break;
    const int slot = std::atoi(mark.c_str() + mark_.size());
    if (slot >= 0 && slot < kSlots && slots_[slot].state != ProgramState::off) {
      return slot;
    }
    break;
  }
  if (!mapped) return -1;
  const std::string program = nested_program(x(display_), window);
  for (int i = 0; i < kSlots && !program.empty(); ++i) {
    if (slots_[i].state != ProgramState::off && slots_[i].id == program) return i;
  }
  const std::string name = class_of(x(display_), window);
  for (int i = 0; i < kSlots; ++i) {
    if (slots_[i].state == ProgramState::opening &&
        same_class(name, slots_[i].window_class)) {
      return i;
    }
  }
  return -1;
}

bool ProgramHost::owns(guint32 window) const {
  Trap trap(gdk_);
  return holds(window) || slot_of(window, false) >= 0;
}

unsigned long ProgramHost::find_running(const Slot& slot,
                                        const std::vector<int>& processes) const {
  Display* display = x(display_);
  const auto belongs = [&](Window window) {
    return !holds(window) &&
           (nested_program(display, window) == slot.id ||
            same_class(class_of(display, window), slot.window_class) ||
            std::find(processes.begin(), processes.end(),
                      window_pid(display, window)) != processes.end());
  };
  for (const Window window : property(display, root_, "_NET_CLIENT_LIST", XA_WINDOW)) {
    if (belongs(window)) return window;
  }
  // One that a program hid instead of closing it, for example into the tray.
  Window root = None, parent = None, *children = nullptr, hidden = None;
  unsigned int count = 0;
  if (!XQueryTree(display, root_, &root, &parent, &children, &count)) return None;
  for (unsigned int i = 0; i < count && hidden == None; ++i) {
    XWindowAttributes now{};
    // Programs also have small windows that are never shown.
    if (belongs(children[i]) &&
        XGetWindowAttributes(display, children[i], &now) && !now.override_redirect &&
        now.width >= 200 && now.height >= 150 &&
        !property(display, children[i], "WM_PROTOCOLS", XA_ATOM).empty()) {
      hidden = children[i];
    }
  }
  if (children != nullptr) XFree(children);
  return hidden;
}

void ProgramHost::open(int slot, const std::string& id) {
  Slot& s = slots_[slot];
  if (s.state == ProgramState::opening || s.state == ProgramState::shown) return;
  GDesktopAppInfo* info = find_program(id);
  s.id = id;
  s.nested = false;
  s.session = s.process = 0;
  s.window_class = info != nullptr ? expected_class(info, id) : "";
  const std::vector<std::string> command =
      info != nullptr ? program_command(info) : std::vector<std::string>();
  if (command.empty()) {
    if (info != nullptr) g_object_unref(info);
    set_state(slot, ProgramState::failed);
    return;
  }
  make_holder(slot);
  const std::vector<int> processes = running_as(id, s.window_class, command);
  {
    Trap trap(gdk_);
    if (const Window running = find_running(s, processes)) {
      g_object_unref(info);
      wait_for_window(slot, false);
      fetch(slot, running);
      return;
    }
  }
  g_object_unref(info);
  // One that closed its window, but still has a display of its own.
  s.process = nest_of(id);
  s.nested = s.process != 0 || (processes.empty() && !nest_path().empty());
  set_state(slot, ProgramState::opening);
  struct Launch {
    ProgramHost* host;
    int slot;
    std::string id;
    bool running;
  };
  // What is to be behind its window has to be there first.
  s.timer = g_timeout_add_full(
      G_PRIORITY_DEFAULT, s.nested ? 0 : 120,
      [](gpointer data) -> gboolean {
        const auto* launch = static_cast<Launch*>(data);
        launch->host->slots_[launch->slot].timer = 0;
        GDesktopAppInfo* info = find_program(launch->id);
        if (info == nullptr) {
          launch->host->set_state(launch->slot, ProgramState::failed);
          return G_SOURCE_REMOVE;
        }
        launch->host->launch(launch->slot, info, launch->running);
        g_object_unref(info);
        return G_SOURCE_REMOVE;
      },
      new Launch{this, slot, id, !processes.empty()},
      [](gpointer data) { delete static_cast<Launch*>(data); });
}

bool ProgramHost::waits() const {
  return std::any_of(std::begin(slots_), std::end(slots_), [](const Slot& slot) {
    return slot.state == ProgramState::opening && slot.children.empty() && !slot.nested;
  });
}

// Starts it the way its icon does, so it opens as it always does. One that is
// open answers that by showing its window, which the desktop only puts in front
// of the game with the id of a click.
void ProgramHost::launch(int slot, GDesktopAppInfo* info, bool running) {
  wait_for_window(slot, running);
  Slot& s = slots_[slot];
  GDesktopAppInfo* inside = s.nested && s.process == 0 ? nested(info, s.id) : nullptr;
  if (inside == nullptr && s.process == 0) s.nested = false;
  GAppLaunchContext* context = nullptr;
  gchar* id = nullptr;
  if (s.nested) {
    // The desktop would take the keyboard from the game to wait for a window.
    context = g_app_launch_context_new();
    for (const char* name : {"DESKTOP_STARTUP_ID", "XDG_ACTIVATION_TOKEN"}) {
      g_app_launch_context_unsetenv(context, name);
    }
    if (s.process != 0) {
      g_app_launch_context_setenv(context, "WAYLAND_DISPLAY",
                                  ("tintcade-" + std::to_string(s.process)).c_str());
      XChangeProperty(x(display_), root_, atom(x(display_), "_TINTCADE_OPENS"),
                      atom(x(display_), "UTF8_STRING"), 8, PropModeReplace,
                      reinterpret_cast<const unsigned char*>(s.id.data()),
                      static_cast<int>(s.id.size()));
    }
  } else {
    GdkAppLaunchContext* click = gdk_display_get_app_launch_context(gdk_);
    context = G_APP_LAUNCH_CONTEXT(click);
    gdk_app_launch_context_set_timestamp(click, gdk_x11_get_server_time(overlay_));
    id = g_app_launch_context_get_startup_notify_id(context, G_APP_INFO(info), nullptr);
    if (id != nullptr) {
      g_app_launch_context_setenv(context, "DESKTOP_STARTUP_ID", id);
      g_app_launch_context_setenv(context, "XDG_ACTIVATION_TOKEN", id);
    }
  }
  g_app_launch_context_setenv(context, kMark, (mark_ + std::to_string(slot)).c_str());
  // This one is only for the overlay.
  g_app_launch_context_unsetenv(context, "GDK_BACKEND");
  // It is not the game.
  for (const char* name : kGameVariables) g_app_launch_context_unsetenv(context, name);
  // It must not write between our messages to Tintcade. It also outlives us, and
  // some programs fail once nobody reads what they write.
  const int nowhere = ::open("/dev/null", O_RDWR | O_CLOEXEC);
  const bool started = g_desktop_app_info_launch_uris_as_manager_with_fds(
      inside != nullptr ? inside : info, nullptr, context, G_SPAWN_SEARCH_PATH,
      [](gpointer) {
        setsid();
        signal(SIGPIPE, SIG_DFL);
      },
      nullptr,
      [](GDesktopAppInfo*, GPid pid, gpointer session) {
        *static_cast<int*>(session) = pid;
      },
      &slots_[slot].session, -1, nowhere, nowhere, nullptr);
  if (nowhere >= 0) ::close(nowhere);
  if (inside != nullptr) g_object_unref(inside);
  if (!started && id != nullptr) g_app_launch_context_launch_failed(context, id);
  g_free(id);
  g_object_unref(context);
  if (!started) set_state(slot, ProgramState::failed);
}

int ProgramHost::left_game() {
  for (int i = 0; i < kSlots; ++i) {
    if (slots_[i].state != ProgramState::opening || !slots_[i].children.empty()) continue;
    set_state(i, ProgramState::off);
    return i;
  }
  return -1;
}

// Gives up when no window comes.
void ProgramHost::wait_for_window(int slot, bool running) {
  Slot& s = slots_[slot];
  if (s.timer != 0) g_source_remove(s.timer);
  s.timer = 0;
  set_state(slot, ProgramState::opening);
  struct Wait {
    ProgramHost* host;
    int slot;
    ProgramState then;
  };
  s.timer = g_timeout_add_seconds_full(
      G_PRIORITY_DEFAULT, running ? kRaiseSeconds : kOpenSeconds,
      [](gpointer data) -> gboolean {
        auto* wait = static_cast<Wait*>(data);
        wait->host->slots_[wait->slot].timer = 0;
        wait->host->set_state(wait->slot, wait->then);
        return G_SOURCE_REMOVE;
      },
      new Wait{this, slot, running ? ProgramState::elsewhere : ProgramState::failed}, [](gpointer data) { delete static_cast<Wait*>(data); });
}

// Takes a window from the desktop's window manager, which first has to let go
// of it.
void ProgramHost::fetch(int slot, unsigned long window) {
  Display* display = x(display_);
  auto* fetch = new Fetch{this, slot, window, 0, home_of(window)};
  XWithdrawWindow(display, window, DefaultScreen(display));
  const guint timer = g_timeout_add_full(
      G_PRIORITY_DEFAULT, 15,
      [](gpointer data) -> gboolean {
        auto* fetch = static_cast<Fetch*>(data);
        ProgramHost* host = fetch->host;
        Display* display = x(host->display_);
        Trap trap(host->gdk_);
        XWindowAttributes now{};
        Window root = None, parent = None, *children = nullptr;
        unsigned int count = 0;
        const bool there =
            XGetWindowAttributes(display, fetch->window, &now) &&
            XQueryTree(display, fetch->window, &root, &parent, &children, &count);
        if (children != nullptr) XFree(children);
        const auto state = property(display, fetch->window, "WM_STATE",
                                    atom(display, "WM_STATE"));
        const bool free = there && parent == host->root_ &&
                          now.map_state == IsUnmapped &&
                          (state.empty() || state[0] == WithdrawnState);
        if (there && !free && ++fetch->tries < 60) return G_SOURCE_CONTINUE;
        const guint id = g_source_get_id(g_main_current_source());
        auto& all = host->fetches_;
        all.erase(std::remove(all.begin(), all.end(), id), all.end());
        if (there && !host->holds(fetch->window)) {
          host->take(fetch->slot, fetch->window, true, fetch->home);
          Slot& s = host->slots_[fetch->slot];
          if (s.state == ProgramState::off) {
            // The user changed their mind in the meantime.
            s.children.back().mapped = true;
            host->let_go(s, true);
          } else {
            host->show(fetch->slot, fetch->window);
          }
        }
        return G_SOURCE_REMOVE;
      },
      fetch, [](gpointer data) { delete static_cast<Fetch*>(data); });
  fetches_.push_back(timer);
}

ProgramHost::Home ProgramHost::home_of(unsigned long window) const {
  Display* display = x(display_);
  Home home;
  XWindowAttributes now{};
  int left = 0, top = 0;
  Window under = None;
  if (!XGetWindowAttributes(display, window, &now) || now.map_state != IsViewable ||
      !XTranslateCoordinates(display, window, root_, 0, 0, &left, &top, &under)) {
    return home;
  }
  // The desktop puts its title bar there, not the window itself.
  const auto edges = property(display, window, "_NET_FRAME_EXTENTS", XA_CARDINAL);
  if (edges.size() == 4) {
    left -= static_cast<int>(edges[0]);
    top -= static_cast<int>(edges[2]);
  }
  home.rect = {left, top, now.width, now.height};
  // A shadow it draws itself is gone while it is in here, and comes back on top
  // of the size it is given.
  const auto shadow = property(display, window, "_GTK_FRAME_EXTENTS", XA_CARDINAL);
  if (shadow.size() == 4) {
    const int wide = static_cast<int>(shadow[0] + shadow[1]);
    const int high = static_cast<int>(shadow[2] + shadow[3]);
    if (wide < now.width && high < now.height) {
      home.rect.x += static_cast<int>(shadow[0]);
      home.rect.y += static_cast<int>(shadow[2]);
      home.rect.width -= wide;
      home.rect.height -= high;
    }
  }
  const auto states = property(display, window, "_NET_WM_STATE", XA_ATOM);
  home.maximized = std::find(states.begin(), states.end(),
                             atom(display, "_NET_WM_STATE_MAXIMIZED_VERT")) !=
                   states.end();
  return home;
}

// Makes a window look the way it did before it came in here.
void ProgramHost::go_home(const Child& child, bool behind) {
  Display* display = x(display_);
  XSetWindowBorderWidth(display, child.window, 0);
  std::vector<unsigned long> states;
  if (child.home.maximized) {
    states = {atom(display, "_NET_WM_STATE_MAXIMIZED_VERT"),
              atom(display, "_NET_WM_STATE_MAXIMIZED_HORZ")};
  }
  // The desktop tells about windows that come up behind another one, over the
  // game. It does not about those that are missing in its taskbar.
  if (behind && child.mapped) {
    states.push_back(atom(display, "_NET_WM_STATE_SKIP_TASKBAR"));
    settling_.push_back(child.window);
    if (settle_timer_ != 0) g_source_remove(settle_timer_);
    settle_timer_ = g_timeout_add(
        600,
        [](gpointer data) -> gboolean {
          auto* host = static_cast<ProgramHost*>(data);
          host->settle_timer_ = 0;
          host->settle();
          return G_SOURCE_REMOVE;
        },
        this);
  }
  set_atoms(display, child.window, "_NET_WM_STATE", states);
  if (child.home.rect.width > 0) {
    const GdkRectangle& to = child.home.rect;
    XMoveResizeWindow(display, child.window, to.x, to.y, to.width, to.height);
    // Otherwise the desktop picks a place of its own.
    XSizeHints hints{};
    long given = 0;
    if (!XGetWMNormalHints(display, child.window, &hints, &given)) hints.flags = 0;
    hints.flags |= USPosition;
    hints.x = to.x;
    hints.y = to.y;
    XSetWMNormalHints(display, child.window, &hints);
  }
  if (!behind) return;
  const auto keeper =
      property(display, child.window, "_NET_WM_USER_TIME_WINDOW", XA_WINDOW);
  const unsigned long never = 0;
  XChangeProperty(display, keeper.empty() ? child.window : keeper[0],
                  atom(display, "_NET_WM_USER_TIME"), XA_CARDINAL, 32,
                  PropModeReplace, reinterpret_cast<const unsigned char*>(&never), 1);
}

// Windows that went to the desktop are there now, and can be in its taskbar.
void ProgramHost::settle() {
  Trap trap(gdk_);
  Display* display = x(display_);
  for (const Window window : settling_) {
    XEvent event{};
    event.xclient.type = ClientMessage;
    event.xclient.window = window;
    event.xclient.message_type = atom(display, "_NET_WM_STATE");
    event.xclient.format = 32;
    event.xclient.data.l[0] = 0;  // Remove
    event.xclient.data.l[1] =
        static_cast<long>(atom(display, "_NET_WM_STATE_DEMANDS_ATTENTION"));
    event.xclient.data.l[2] =
        static_cast<long>(atom(display, "_NET_WM_STATE_SKIP_TASKBAR"));
    event.xclient.data.l[3] = 1;
    XSendEvent(display, root_, False, SubstructureRedirectMask | SubstructureNotifyMask,
               &event);
  }
  settling_.clear();
  XFlush(display);
}

void ProgramHost::take(int slot, unsigned long window, bool from_desktop,
                       const Home& home) {
  Slot& s = slots_[slot];
  Display* display = x(display_);
  // Should the overlay crash, the window goes back by itself.
  XAddToSaveSet(display, window);
  XReparentWindow(display, window, s.holder, 0, 0);
  Child child;
  child.window = window;
  child.from_desktop = from_desktop;
  child.home = home;
  if (from_desktop) s.process = window_pid(display, window);
  s.children.push_back(child);
  XFlush(display);
}

void ProgramHost::show(int slot, unsigned long window) {
  Slot& s = slots_[slot];
  const auto found =
      std::find_if(s.children.begin(), s.children.end(),
                   [&](const Child& child) { return child.window == window; });
  if (found == s.children.end()) return;
  Child child = *found;
  s.children.erase(found);
  Display* display = x(display_);
  // Not known yet when the window was made.
  child.nested = !nested_program(display, window).empty();
  Window owner = None;
  const auto types =
      property(display, window, "_NET_WM_WINDOW_TYPE", XA_ATOM);
  // Without another window there is nothing a dialog could be in front of.
  const bool alone = std::none_of(s.children.begin(), s.children.end(),
                                  [](const Child& other) { return other.mapped; });
  child.fills =
      alone || (!XGetTransientForHint(display, window, &owner) &&
                std::find(types.begin(), types.end(),
                          atom(display, "_NET_WM_WINDOW_TYPE_DIALOG")) == types.end());
  XWindowAttributes now{};
  if (XGetWindowAttributes(display, window, &now)) {
    child.width = now.width;
    child.height = now.height;
  }
  XSizeHints hints{};
  long given = 0;
  if (XGetWMNormalHints(display, window, &hints, &given) &&
      (hints.flags & PMinSize) != 0) {
    child.width = std::max(child.width, hints.min_width);
    child.height = std::max(child.height, hints.min_height);
  }
  child.mapped = true;
  s.children.push_back(child);
  // A maximized window draws no shadow and no round corners around itself.
  std::vector<unsigned long> states = {atom(display, "_NET_WM_STATE_FOCUSED")};
  if (child.fills) {
    states.push_back(atom(display, "_NET_WM_STATE_MAXIMIZED_VERT"));
    states.push_back(atom(display, "_NET_WM_STATE_MAXIMIZED_HORZ"));
  }
  set_atoms(display, window, "_NET_WM_STATE", states);
  unsigned long state[] = {NormalState, None};
  const Atom name = atom(display, "WM_STATE");
  XChangeProperty(display, window, name, name, 32, PropModeReplace,
                  reinterpret_cast<unsigned char*>(state), 2);
  // Dialogs draw no edge without a window manager.
  XSetWindowBorderWidth(display, window, child.fills ? 0 : 1);
  XSetWindowBorder(display, window, 0xff938f99);
  follow_frames(s.children.back());
  arrange(slot);
  XMapRaised(display, window);
  XFlush(display);
  set_state(slot, ProgramState::shown);
}

// Many programs draw the next frame only after the window manager said that the
// last one is on screen (_NET_WM_FRAME_DRAWN).
void ProgramHost::follow_frames(Child& child) {
  if (sync_events_ < 0 || child.alarm != None) return;
  Display* display = x(display_);
  const auto counters =
      property(display, child.window, "_NET_WM_SYNC_REQUEST_COUNTER", XA_CARDINAL);
  if (counters.size() < 2) return;
  child.counter = counters[1];
  XSyncValue now;
  if (!XSyncQueryCounter(display, child.counter, &now)) return;
  XSyncAlarmAttributes wanted{};
  wanted.trigger.counter = child.counter;
  wanted.trigger.value_type = XSyncRelative;
  wanted.trigger.test_type = XSyncPositiveComparison;
  XSyncIntToValue(&wanted.trigger.wait_value, 1);
  XSyncIntToValue(&wanted.delta, 1);
  wanted.events = True;
  child.alarm = XSyncCreateAlarm(
      display,
      XSyncCACounter | XSyncCAValueType | XSyncCAValue | XSyncCATestType |
          XSyncCADelta | XSyncCAEvents,
      &wanted);
  child.drawn = (static_cast<gint64>(XSyncValueHigh32(now)) << 32) |
                XSyncValueLow32(now);
  confirm_frame(child);
}

// An odd number means that it is still drawing.
void ProgramHost::confirm_frame(Child& child) {
  if (child.drawn <= 0 || child.drawn % 2 != 0) return;
  Display* display = x(display_);
  const auto low = [](gint64 value) { return static_cast<long>(value & 0xffffffff); };
  const auto high = [](gint64 value) { return static_cast<long>(value >> 32); };
  const gint64 time = g_get_monotonic_time();
  XEvent event{};
  event.xclient.type = ClientMessage;
  event.xclient.window = child.window;
  event.xclient.format = 32;
  event.xclient.message_type = atom(display, "_NET_WM_FRAME_DRAWN");
  event.xclient.data.l[0] = low(child.drawn);
  event.xclient.data.l[1] = high(child.drawn);
  event.xclient.data.l[2] = low(time);
  event.xclient.data.l[3] = high(time);
  XSendEvent(display, child.window, False, NoEventMask, &event);
  event.xclient.message_type = atom(display, "_NET_WM_FRAME_TIMINGS");
  event.xclient.data.l[2] = 0;
  event.xclient.data.l[3] = 16667;
  event.xclient.data.l[4] = 0;
  XSendEvent(display, child.window, False, NoEventMask, &event);
  XFlush(display);
  child.drawn = 0;
}

// Sizes the windows of a program, and tells it where on the screen they are.
void ProgramHost::arrange(int slot) {
  Slot& s = slots_[slot];
  if (s.rect.width < 2 || s.holder == None) return;
  Display* display = x(display_);
  int left = 0, top = 0;
  Window under = None;
  XTranslateCoordinates(display, s.holder, root_, 0, 0, &left, &top, &under);
  for (const Child& child : s.children) {
    if (!child.mapped) continue;
    GdkRectangle to{0, 0, s.rect.width, s.rect.height};
    if (!child.fills) {
      to.width = std::clamp(child.width, 1, s.rect.width);
      to.height = std::clamp(child.height, 1, s.rect.height);
      to.x = (s.rect.width - to.width) / 2;
      to.y = (s.rect.height - to.height) / 2;
    }
    XMoveResizeWindow(display, child.window, to.x, to.y, to.width, to.height);
    XEvent event{};
    event.xconfigure.type = ConfigureNotify;
    event.xconfigure.display = display;
    event.xconfigure.event = event.xconfigure.window = child.window;
    event.xconfigure.x = left + to.x;
    event.xconfigure.y = top + to.y;
    event.xconfigure.width = to.width;
    event.xconfigure.height = to.height;
    XSendEvent(display, child.window, False, StructureNotifyMask, &event);
  }
  XFlush(display);
}

void ProgramHost::place(int slot, const GdkRectangle& rect,
                        const cairo_region_t* visible) {
  Slot& s = slots_[slot];
  if (s.holder == None) return;
  Trap trap(gdk_);
  if (!gdk_rectangle_equal(&rect, &s.rect)) {
    s.rect = rect;
    XMoveResizeWindow(x(display_), s.holder, rect.x, rect.y, rect.width, rect.height);
    arrange(slot);
  }
  cairo_region_t* shape = cairo_region_copy(visible);
  cairo_region_intersect_rectangle(shape, &rect);
  cairo_region_translate(shape, -rect.x, -rect.y);
  std::vector<XRectangle> parts;
  for (int i = 0; i < cairo_region_num_rectangles(shape); ++i) {
    GdkRectangle part;
    cairo_region_get_rectangle(shape, i, &part);
    parts.push_back({static_cast<short>(part.x), static_cast<short>(part.y),
                     static_cast<unsigned short>(part.width),
                     static_cast<unsigned short>(part.height)});
  }
  XShapeCombineRectangles(x(display_), s.holder, ShapeBounding, 0, 0, parts.data(),
                          static_cast<int>(parts.size()), ShapeSet, Unsorted);
  cairo_region_destroy(shape);
  if (!s.on_screen) {
    s.on_screen = true;
    XMapRaised(x(display_), s.holder);
  }
  // What it drew while nobody looked.
  for (Child& child : s.children) confirm_frame(child);
}

void ProgramHost::hide(int slot) {
  Slot& s = slots_[slot];
  if (!s.on_screen) return;
  s.on_screen = false;
  for (const Child& child : s.children) {
    if (child.window == borrower_) lend_to(None);
  }
  // X would leave the keyboard with nobody.
  Trap trap(gdk_);
  Display* display = x(display_);
  Window focus = None;
  int revert = 0;
  XGetInputFocus(display, &focus, &revert);
  while (focus != None && focus != PointerRoot && focus != root_) {
    if (focus == s.holder) {
      XSetInputFocus(display, GDK_WINDOW_XID(overlay_), RevertToParent, CurrentTime);
      break;
    }
    Window root = None, parent = None, *children = nullptr;
    unsigned int count = 0;
    if (!XQueryTree(display, focus, &root, &parent, &children, &count)) break;
    if (children != nullptr) XFree(children);
    focus = parent;
  }
  XUnmapWindow(x(display_), s.holder);
}

void ProgramHost::moved() {
  Trap trap(gdk_);
  for (int i = 0; i < kSlots; ++i) {
    if (!slots_[i].children.empty()) arrange(i);
  }
}

int ProgramHost::at(int px, int py) const {
  for (int i = 0; i < kSlots; ++i) {
    const GdkRectangle& rect = slots_[i].rect;
    if (slots_[i].on_screen && px >= rect.x && py >= rect.y &&
        px < rect.x + rect.width && py < rect.y + rect.height) {
      return i;
    }
  }
  return -1;
}

void ProgramHost::focus(int slot, guint32 time) {
  const Slot& s = slots_[slot];
  const auto top = std::find_if(s.children.rbegin(), s.children.rend(),
                                [](const Child& child) { return child.mapped; });
  if (top == s.children.rend()) return;
  Trap trap(gdk_);
  Display* display = x(display_);
  // The desktop's window manager still watches a window it had before, and would
  // take the keyboard from everything here when that gets it. Around it instead,
  // the keys go to whatever is under the pointer.
  if (top->from_desktop) {
    XSetInputFocus(display, s.holder, RevertToParent, time);
    XFlush(display);
    return;
  }
  // Some programs hand the keyboard on to the right part themselves.
  XWMHints* hints = XGetWMHints(display, top->window);
  const bool wants =
      hints == nullptr || (hints->flags & InputHint) == 0 || hints->input;
  if (hints != nullptr) XFree(hints);
  if (wants) XSetInputFocus(display, top->window, RevertToParent, time);
  const auto protocols = property(display, top->window, "WM_PROTOCOLS", XA_ATOM);
  const Atom take = atom(display, "WM_TAKE_FOCUS");
  if (std::find(protocols.begin(), protocols.end(), take) != protocols.end()) {
    XEvent event{};
    event.xclient.type = ClientMessage;
    event.xclient.window = top->window;
    event.xclient.message_type = atom(display, "WM_PROTOCOLS");
    event.xclient.format = 32;
    event.xclient.data.l[0] = static_cast<long>(take);
    event.xclient.data.l[1] = static_cast<long>(time);
    XSendEvent(display, top->window, False, NoEventMask, &event);
  }
  XFlush(display);
}

bool ProgramHost::can_borrow(int slot) const {
  const auto& children = slots_[slot].children;
  return !children.empty() &&
         std::all_of(children.begin(), children.end(), [](const Child& child) {
           return child.nested || !child.mapped;
         });
}

void ProgramHost::lend(int slot) {
  Window window = None;
  if (slot >= 0) {
    for (const Child& child : slots_[slot].children) {
      if (child.mapped) window = child.window;
    }
  }
  lend_to(window);
}

void ProgramHost::lend_to(unsigned long window) {
  if (window == borrower_) return;
  Trap trap(gdk_);
  Display* display = x(display_);
  const auto tell = [display](Window window, int type) {
    if (window == None) return;
    XEvent event{};
    event.xfocus.type = type;
    event.xfocus.window = window;
    event.xfocus.mode = NotifyNormal;
    event.xfocus.detail = NotifyNonlinear;
    XSendEvent(display, window, False, NoEventMask, &event);
  };
  tell(borrower_, FocusOut);
  tell(window, FocusIn);
  borrower_ = window;
  XFlush(display);
}

bool ProgramHost::pass_key(const void* data) {
  if (borrower_ == None) return false;
  const auto* key = static_cast<const XIDeviceEvent*>(data);
  if ((key->flags & XIKeyRepeat) != 0) return true;
  Trap trap(gdk_);
  Display* display = x(display_);
  XEvent event{};
  event.xkey.type = key->evtype == XI_KeyPress ? KeyPress : KeyRelease;
  event.xkey.window = borrower_;
  event.xkey.root = root_;
  event.xkey.time = key->time;
  event.xkey.state = static_cast<unsigned int>(key->mods.effective);
  event.xkey.keycode = static_cast<unsigned int>(key->detail);
  event.xkey.same_screen = True;
  XSendEvent(display, borrower_, False, NoEventMask, &event);
  XFlush(display);
  return true;
}

void ProgramHost::close(int slot) {
  Trap trap(gdk_);
  Display* display = x(display_);
  for (const Child& child : slots_[slot].children) {
    if (!child.mapped) continue;
    XEvent event{};
    event.xclient.type = ClientMessage;
    event.xclient.window = child.window;
    event.xclient.message_type = atom(display, "WM_PROTOCOLS");
    event.xclient.format = 32;
    event.xclient.data.l[0] = static_cast<long>(atom(display, "WM_DELETE_WINDOW"));
    XSendEvent(display, child.window, False, NoEventMask, &event);
  }
  XFlush(display);
}

void ProgramHost::let_go(Slot& slot, bool behind) {
  Trap trap(gdk_);
  Display* display = x(display_);
  for (const Child& child : slot.children) {
    if (child.window == borrower_) lend_to(None);
    if (child.mapped) XUnmapWindow(display, child.window);
    XDeleteProperty(display, child.window, atom(display, "_NET_WM_STATE"));
    XDeleteProperty(display, child.window, atom(display, "WM_STATE"));
    XReparentWindow(display, child.window, root_, slot.rect.x, slot.rect.y);
    go_home(child, behind);
    XRemoveFromSaveSet(display, child.window);
    if (child.alarm != None) XSyncDestroyAlarm(display, child.alarm);
    if (child.mapped) XMapWindow(display, child.window);
  }
  slot.children.clear();
  XSync(display, False);
}

void ProgramHost::release(int slot) {
  let_go(slots_[slot], true);
  hide(slot);
  if (slots_[slot].state != ProgramState::off) set_state(slot, ProgramState::off);
}

// A window closed, or is [gone] for good.
void ProgramHost::left(int slot, unsigned long window, bool gone) {
  Slot& s = slots_[slot];
  const auto found =
      std::find_if(s.children.begin(), s.children.end(),
                   [&](const Child& child) { return child.window == window; });
  if (found == s.children.end()) return;
  if (gone && found->alarm != None) {
    Trap trap(gdk_);
    XSyncDestroyAlarm(x(display_), found->alarm);
  }
  const bool counted = found->mapped;
  found->mapped = false;
  if (window == borrower_) lend_to(None);
  if (gone) s.children.erase(found);
  const bool any = std::any_of(s.children.begin(), s.children.end(),
                               [](const Child& child) { return child.mapped; });
  if (any) {
    if (counted && changed_) changed_(slot);
  } else if (s.state == ProgramState::shown || s.state == ProgramState::hidden) {
    // Toolkits keep small windows of their own that never show up.
    const ProgramState next =
        s.children.empty() ? ProgramState::off : ProgramState::hidden;
    if (next != s.state) set_state(slot, next);
  }
}

int ProgramHost::handle(void* data) {
  auto* event = static_cast<XEvent*>(data);
  const auto holder = [this](Window window) {
    for (int i = 0; i < kSlots; ++i) {
      if (slots_[i].holder != None && slots_[i].holder == window) return i;
    }
    return -1;
  };
  Display* display = x(display_);
  if (sync_events_ >= 0 && event->type == sync_events_ + XSyncAlarmNotify) {
    const auto* alarm = reinterpret_cast<XSyncAlarmNotifyEvent*>(event);
    for (Slot& slot : slots_) {
      for (Child& child : slot.children) {
        if (child.alarm == None || child.alarm != alarm->alarm) continue;
        child.drawn =
            (static_cast<gint64>(XSyncValueHigh32(alarm->counter_value)) << 32) |
            XSyncValueLow32(alarm->counter_value);
        if (slot.on_screen) {
          Trap trap(gdk_);
          confirm_frame(child);
        }
        return -1;
      }
    }
    return -1;
  }
  switch (event->type) {
    case CreateNotify: {
      const XCreateWindowEvent& made = event->xcreatewindow;
      if (!watching_ || made.parent != root_ || made.override_redirect) return -1;
      Trap trap(gdk_);
      const int slot = slot_of(made.window, false);
      XWindowAttributes now{};
      if (slot >= 0 && XGetWindowAttributes(display, made.window, &now) &&
          now.c_class == InputOutput && now.map_state == IsUnmapped) {
        take(slot, made.window, false, Home());
      }
      return -1;
    }
    case MapNotify:
    case ReparentNotify: {
      const bool map = event->type == MapNotify;
      const Window window = map ? event->xmap.window : event->xreparent.window;
      const Window seen = map ? event->xmap.event : event->xreparent.event;
      if (!map && holder(seen) >= 0) {
        const int slot = holder(seen);
        if (event->xreparent.parent != slots_[slot].holder) left(slot, window, true);
        return -1;
      }
      // It was faster than us and is already on the desktop.
      if (!watching_ || seen != root_ || holds(window) ||
          (map ? event->xmap.override_redirect : event->xreparent.override_redirect)) {
        return -1;
      }
      if (!map && (event->xreparent.parent == root_ ||
                   holder(event->xreparent.parent) >= 0)) {
        return -1;
      }
      Trap trap(gdk_);
      const int slot = slot_of(window, true);
      if (slot >= 0) fetch(slot, window);
      return -1;
    }
    case MapRequest: {
      const int slot = holder(event->xmaprequest.parent);
      if (slot < 0) return -1;
      Trap trap(gdk_);
      show(slot, event->xmaprequest.window);
      return -1;
    }
    case ConfigureRequest: {
      const XConfigureRequestEvent& wanted = event->xconfigurerequest;
      const int slot = holder(wanted.parent);
      if (slot < 0) return -1;
      Trap trap(gdk_);
      for (Child& child : slots_[slot].children) {
        if (child.window != wanted.window) continue;
        if ((wanted.value_mask & CWWidth) != 0) child.width = wanted.width;
        if ((wanted.value_mask & CWHeight) != 0) child.height = wanted.height;
        if (!child.mapped) {
          XResizeWindow(display, child.window, std::max(1, child.width),
                        std::max(1, child.height));
        }
      }
      arrange(slot);
      return -1;
    }
    case UnmapNotify: {
      const int slot = holder(event->xunmap.event);
      if (slot >= 0) left(slot, event->xunmap.window, false);
      return -1;
    }
    case DestroyNotify: {
      const int slot = holder(event->xdestroywindow.event);
      if (slot >= 0) left(slot, event->xdestroywindow.window, true);
      return -1;
    }
    case ButtonPress: {
      const int slot = holder(event->xbutton.window);
      if (slot < 0) return -1;
      // The program gets the click as well.
      XAllowEvents(display, ReplayPointer, event->xbutton.time);
      XFlush(display);
      return event->xbutton.button <= Button3 ? slot : -1;
    }
    default:
      return -1;
  }
}
