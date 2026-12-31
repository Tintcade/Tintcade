#ifndef TINTCADE_NEST_H_
#define TINTCADE_NEST_H_

// A Wayland display for one program, whose windows are ordinary X11 windows. The
// overlay can take those in and hand them back while the program runs, which no
// Wayland desktop allows with its own. It draws nothing itself: the pictures of
// the program go to the X server as they are, so there is no second graphics
// context to pay for.

#include <pixman.h>
#include <wayland-server-core.h>
#include <wayland-server-protocol.h>
#include <xcb/render.h>
#include <xcb/xcb.h>

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>

struct Box {
  int x = 0, y = 0, w = 0, h = 0;
  bool empty() const { return w <= 0 || h <= 0; }
  bool has(double px, double py) const {
    return px >= x && py >= y && px < x + w && py < y + h;
  }
  void add(const Box& other);
  bool operator==(const Box& o) const {
    return x == o.x && y == o.y && w == o.w && h == o.h;
  }
};

class Region {
 public:
  Region() { pixman_region32_init(&region_); }
  Region(const Region& other) : Region() { *this = other; }
  ~Region() { pixman_region32_fini(&region_); }
  Region& operator=(const Region& other) {
    pixman_region32_copy(&region_, const_cast<pixman_region32_t*>(&other.region_));
    return *this;
  }
  void add(const Box& b) {
    pixman_region32_union_rect(&region_, &region_, b.x, b.y, b.w, b.h);
  }
  void cut(const Box& b);
  bool has(int x, int y) const {
    return pixman_region32_contains_point(const_cast<pixman_region32_t*>(&region_), x,
                                          y, nullptr);
  }
  bool covers(const Box& b) const;
  std::vector<Box> boxes() const;

 private:
  pixman_region32_t region_;
};

// A picture in the X server.
struct Pixmap {
  xcb_pixmap_t pixmap = XCB_NONE;
  xcb_render_picture_t picture = XCB_NONE;
  int width = 0, height = 0;
  bool opaque = false;
  bool scaled = false;
  ~Pixmap();
};

// A wl_buffer. It goes back to the program once nothing locks it.
// When the graphics card is done with something.
struct Timeline {
  explicit Timeline(uint32_t handle) : handle(handle) {}
  ~Timeline();
  uint32_t handle;
};
struct SyncPoint {
  std::shared_ptr<Timeline> timeline;
  uint64_t value = 0;
  void wait() const;
  void signal() const;
};

struct Buffer {
  wl_resource* resource = nullptr;
  wl_listener destroyed{};
  std::shared_ptr<Pixmap> image;  // Of one in graphics memory.
  int locks = 0;
  std::vector<SyncPoint> releases;  // To signal when it is free again.
  static Buffer* of(wl_resource* resource);
  void lock() { ++locks; }
  void unlock();
};

struct Surface;
struct XdgSurface;
struct Toplevel;
struct Popup;

// An X11 window with a surface and all that is in it.
struct View {
  xcb_window_t window = XCB_NONE;
  Surface* root = nullptr;
  XdgSurface* xdg = nullptr;  // None for a picture that is dragged.
  xcb_render_picture_t picture = XCB_NONE;
  std::unique_ptr<Pixmap> back;  // Only while there are several surfaces.
  int width = 0, height = 0;
  bool shaped = false;  // Clicks go through parts of it.
  std::vector<Box> shape, solid;
  Box damage;
  bool waiting = false;  // For the last frame to be on screen.
  uint32_t frame = 0, event_id = 0;
  uint64_t last_shown = 0;  // The frame of the screen it was on.
  // Nobody can see it, so the program only draws once a second.
  bool asleep = false;
  xcb_get_window_attributes_cookie_t looked{};
  wl_event_source* nap = nullptr;
  std::vector<Buffer*> retired;
  std::vector<wl_resource*> callbacks;

  View(Surface* root, XdgSurface* xdg, int x, int y, int width, int height, bool menu);
  ~View();
  void resized(int width, int height);
  // Which parts take clicks, and which hide what is behind.
  void outline(bool nothing = false);
  void damaged(const Box& box);
  void schedule();
  void paint();
  void finished();
  void wake();
};

struct SurfaceState {
  bool attached = false;  // [buffer] is a new one, or none.
  Buffer* buffer = nullptr;
  bool damaged = false;
  Box damage;         // Of the surface.
  Box buffer_damage;  // Of the buffer.
  int scale = 1;
  bool cropped = false;
  double src[4] = {0, 0, 0, 0};
  int dst_width = 0, dst_height = 0;
  Region opaque, input;
  bool input_everywhere = true;
  std::vector<wl_resource*> callbacks;
};

enum class Role { none, toplevel, popup, sub, cursor, drag };

struct Surface {
  wl_resource* resource = nullptr;
  Role role = Role::none;
  SurfaceState pending, cached, current;
  bool has_cached = false;
  std::shared_ptr<Pixmap> image;
  Buffer* held = nullptr;
  int width = 0, height = 0;

  XdgSurface* xdg = nullptr;
  View* view = nullptr;  // Of the surface at the root.
  wl_resource* viewport = nullptr;
  wl_resource* fractional = nullptr;
  wl_resource* sync_points = nullptr;
  SyncPoint acquire, release;  // For the next commit.

  // As a subsurface.
  wl_resource* sub = nullptr;
  Surface* parent = nullptr;
  int x = 0, y = 0, next_x = 0, next_y = 0;
  bool sync = true;
  // In the order they are drawn, with the surface itself among them.
  std::vector<Surface*> stack, next_stack;

  explicit Surface(wl_resource* resource);
  ~Surface();
  bool synced() const;
  Surface* top();
  void commit();
  bool take_sync_points();
  void apply(SurfaceState& state);
  void unmap_tree();
  bool mapped() const { return image != nullptr; }
  bool takes(double px, double py) const;
};

struct XdgSurface {
  wl_resource* resource = nullptr;
  Surface* surface = nullptr;
  Toplevel* toplevel = nullptr;
  Popup* popup = nullptr;
  std::vector<Popup*> popups;
  bool has_geometry = false;
  Box geometry, next_geometry;
  bool initial = false;  // It was told its first size.
  uint32_t sent = 0, acked = 0;

  Box visible() const;
  void configure();
  void committed();
  void unmap();
};

struct Toplevel {
  wl_resource* resource = nullptr;
  wl_resource* decoration = nullptr;
  XdgSurface* xdg = nullptr;
  Toplevel* parent = nullptr;
  std::unique_ptr<View> view;
  std::string title, app_id;
  int min_width = 0, min_height = 0, max_width = 0, max_height = 0;
  int next_min_width = 0, next_min_height = 0, next_max_width = 0, next_max_height = 0;
  bool maximized = false, fullscreen = false, focused = false;
  bool told_focused = false;
  bool wants_configure = false;
  // The desktop shows a new size once it is drawn, which this tells it.
  uint32_t counter = 0;
  int32_t size_high = 0;
  uint32_t size_low = 0;
  bool resizing = false;
  bool late = false;  // Its picture still has the size before.
  uint32_t resize_sent = 0;  // The program was told of it with this, or 0.
  bool shown = false;
  wl_event_source* soon = nullptr;
  wl_event_source* unseen = nullptr;  // While it waits for the overlay.
  int asked_width = 0, asked_height = 0;  // Of the X11 window, in its pixels.
  int wished_width = 0, wished_height = 0;  // By the program.
  Box extents;  // x, y, w, h are left, top, right and bottom.

  void map();
  void drawn();
  void show();
  ~Toplevel();
  void send_size();
  // After all that happened to the window by now.
  void send_soon();
  void read_states();
  void write_hints();
  void write_extents();
  void write_title();
  void ask_state(bool on, const char* first, const char* second);
};

struct Positioner {
  int width = 0, height = 0;
  Box anchor_rect;
  uint32_t anchor = 0, gravity = 0, constraint = 0;
  int offset_x = 0, offset_y = 0;
  Box place(const Box& room) const;
};

struct Popup {
  wl_resource* resource = nullptr;
  XdgSurface* xdg = nullptr;
  XdgSurface* parent = nullptr;
  std::unique_ptr<View> view;
  Positioner positioner;
  Box place;  // From the geometry of the parent.
  bool grabs = false;
  void find_place();
  void origin(int* x, int* y) const;
  void dismiss();
};

// Something to copy or drag, of a program in here.
struct Source {
  wl_resource* resource = nullptr;
  std::vector<std::string> types;
  uint32_t actions = 0;
  bool primary = false;
  void send(const std::string& type, int fd) const;
  void cancel() const;
};

struct Nest {
  wl_display* display = nullptr;
  wl_event_loop* loop = nullptr;
  xcb_connection_t* x = nullptr;
  xcb_screen_t* screen = nullptr;
  xcb_visualid_t visual = 0;  // With transparency.
  xcb_colormap_t colormap = 0;
  xcb_render_pictformat_t argb = 0, rgb = 0;
  uint8_t present_opcode = 0, xkb_event = 0, xfixes_event = 0;
  double scale = 1;
  xcb_timestamp_t time = XCB_CURRENT_TIME;
  std::string id;  // The .desktop file of the program.
  std::map<xcb_window_t, View*> views;

  xcb_atom_t atom(const std::string& name);
  std::string atom_name(xcb_atom_t atom);
  uint32_t serial() { return wl_display_next_serial(display); }
  int px(double logical) const;
};
extern Nest nest;

uint32_t now_ms();
template <typename T>
T* from(wl_resource* resource) {
  return static_cast<T*>(wl_resource_get_user_data(resource));
}
inline void destroy_resource(wl_client*, wl_resource* resource) {
  wl_resource_destroy(resource);
}
std::vector<uint32_t> x_property(xcb_window_t window, const std::string& name);
void x_message(xcb_window_t window, const std::string& type,
               const std::vector<uint32_t>& data);
void set_x_property(xcb_window_t window, const std::string& name, xcb_atom_t type,
                    const std::vector<uint32_t>& values);

void init_surfaces();
void init_buffers();
void init_sync(int fd);  // Keeps it, or closes it.
void init_shell();
void init_seat();
void init_clipboard();
// The pixmap of what a program drew into shared memory.
std::shared_ptr<Pixmap> upload(wl_shm_buffer* buffer, std::shared_ptr<Pixmap> last,
                               const Box& damage);

// The surface at a point of a view, and where in it that is.
Surface* surface_at(View* view, double x, double y, double* sx, double* sy);
bool handle_shell(const xcb_generic_event_t* event);
bool handle_seat(xcb_generic_event_t* event);
bool handle_clipboard(xcb_generic_event_t* event);
void seat_forget(Surface* surface);
void seat_forget_view(View* view);
void seat_popups_changed();
void seat_cursor_changed(Surface* surface);
// The desktop moves the window now, so no button is down any more.
void seat_hand_over();
bool seat_pressed();
void seat_pointer(double* x, double* y);
wl_client* seat_client();  // Has the keyboard.
Popup* top_grab();

void clipboard_focus(wl_client* client);
bool dragging();
void drag_motion(View* view, double x, double y, uint32_t time);
void drag_drop();
void drag_forget(Surface* surface);

#endif  // TINTCADE_NEST_H_
