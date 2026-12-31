#ifndef TINTCADE_OVERLAY_PROGRAMS_H_
#define TINTCADE_OVERLAY_PROGRAMS_H_

#include <gdk/gdk.h>
#include <gio/gdesktopappinfo.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

// An installed program that has a window.
struct ProgramInfo {
  std::string id;  // Of its .desktop file.
  std::string name;
  std::string about;
};
std::vector<ProgramInfo> installed_programs();
// For a while Tintcade made shortcuts that started programs in a display of their
// own from everywhere. They are not to be there any longer.
void remove_shortcuts();
// Opens a page or a file with the program the user has for it.
bool open_outside(const char* uri);

// Without the codes for files. Empty when it cannot be run.
std::vector<std::string> program_command(GDesktopAppInfo* info);
GdkPixbuf* program_icon(const std::string& id, int size);

enum class ProgramState {
  off,
  opening,
  shown,
  hidden,  // It runs, but closed its window.
  failed,  // No window of it came up.
  elsewhere,  // It runs, but its window stayed where it is.
};

// Keeps windows of other programs inside the overlay. It is their window
// manager while they are in there, so the one of the desktop never sees them
// and the game stays the active window. Only X11 allows this, so programs that
// use Wayland get a display of their own (nest.h) whose windows can come in here.
// One that already runs on the desktop's stays there: nothing is ever started
// again, its window comes in front of the overlay instead.
class ProgramHost {
 public:
  static constexpr int kSlots = 4;

  // [changed] gets the slot whenever its state is another one, and when it
  // shows another window.
  ProgramHost(GdkWindow* overlay, std::function<void(int)> changed);
  // Hands every window over to the desktop.
  ~ProgramHost();

  // Starts a program, or fetches its window when it already runs. It never
  // starts a second one next to that.
  void open(int slot, const std::string& id);
  // Whether the window of a program is about to come in front of the overlay.
  bool waits() const;
  // Another window is in front of the game. Returns the slot whose program was
  // to come there, or -1.
  int left_game();
  // Asks it to close.
  void close(int slot);
  // Moves it to the desktop.
  void release(int slot);
  ProgramState state(int slot) const { return slots_[slot].state; }

  // Where a slot is inside the overlay, and which part of it nothing covers.
  void place(int slot, const GdkRectangle& rect, const cairo_region_t* visible);
  void hide(int slot);
  // The overlay itself is somewhere else now.
  void moved();

  // Gives it the keyboard.
  void focus(int slot, guint32 time);
  // Whether it can have the keys without the keyboard: see lend().
  bool can_borrow(int slot) const;
  // Some games minimize themselves once they lose the keyboard, so they keep
  // it. The overlay grabs the keys and passes them on to this program, or to
  // none with -1. Only tintcade-nest takes keys that way.
  void lend(int slot);
  // Takes an XIDeviceEvent. False when the key is for the overlay itself.
  bool pass_key(const void* event);
  // The slot on screen at a point of the overlay, or -1.
  int at(int x, int y) const;
  // Whether a window, such as a menu, belongs to one of the programs.
  bool owns(guint32 window) const;
  // Takes an XEvent. Returns the slot that was clicked, or -1.
  int handle(void* event);

 private:
  // Where a window was on the desktop, to put it back there.
  struct Home {
    GdkRectangle rect{};
    bool maximized = false;
  };
  struct Child {
    unsigned long window = 0;
    Home home;
    bool mapped = false;
    bool fills = true;
    bool from_desktop = false;  // It was there before it came in here.
    bool nested = false;  // It belongs to tintcade-nest.
    int width = 0, height = 0;
    // Counts the frames of programs that wait for each to be on screen.
    unsigned long counter = 0, alarm = 0;
    gint64 drawn = 0;  // A frame nobody has seen yet, or 0.
  };
  struct Slot {
    std::string id;
    std::string window_class;
    bool nested = false;  // Its windows come in here for sure.
    int session = 0;  // Everything it starts is in there as well.
    int process = 0;  // Of the window it had on the desktop.
    ProgramState state = ProgramState::off;
    unsigned long holder = 0;  // The window its own ones are in.
    std::vector<Child> children;  // The newest is on top.
    GdkRectangle rect{};
    bool on_screen = false;
    guint timer = 0;
  };
  struct Fetch {
    ProgramHost* host;
    int slot;
    unsigned long window;
    int tries;
    Home home;
  };

  void make_holder(int slot);
  void set_state(int slot, ProgramState state);
  void watch_root();
  int slot_of(unsigned long window, bool mapped) const;
  bool holds(unsigned long window) const;
  // By their name, or by the [processes] they belong to.
  unsigned long find_running(const Slot& slot, const std::vector<int>& processes) const;
  void wait_for_window(int slot, bool running);
  void launch(int slot, GDesktopAppInfo* info, bool running);
  void fetch(int slot, unsigned long window);
  Home home_of(unsigned long window) const;
  // [behind] the game, without a word about it.
  void go_home(const Child& child, bool behind);
  void settle();
  void take(int slot, unsigned long window, bool from_desktop, const Home& home);
  void show(int slot, unsigned long window);
  void arrange(int slot);
  void follow_frames(Child& child);
  void confirm_frame(Child& child);
  void let_go(Slot& slot, bool behind);
  void left(int slot, unsigned long window, bool gone);
  void lend_to(unsigned long window);

  GdkWindow* overlay_;
  GdkDisplay* gdk_;
  void* display_;
  unsigned long root_;
  std::function<void(int)> changed_;
  std::string mark_;
  int sync_events_ = -1;
  bool watching_ = false;
  std::vector<guint> fetches_;
  std::vector<unsigned long> settling_;
  guint settle_timer_ = 0;
  unsigned long borrower_ = 0;  // The window that gets the keys.
  Slot slots_[kSlots];
};

#endif  // TINTCADE_OVERLAY_PROGRAMS_H_
