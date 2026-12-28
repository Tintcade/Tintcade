#include <gdk/gdkx.h>
#include <gtk/gtk.h>
#include <X11/Xatom.h>
#include <X11/XKBlib.h>
#include <X11/keysym.h>
#include <sqlite3.h>
#include <sys/stat.h>
#include <unistd.h>

#include <fstream>
#include <string>

struct ProfileFallback {
  const char* history = nullptr;
  Window game = None;
  Window steam = None;
  gint64 since = 0;
  gint64 deadline = 0;
  bool returning = false;
};

struct Overlay {
  GtkWindow* popup;
  Display* display;
  Window game = None;
  unsigned long appid;
  int key;
  unsigned int modifiers;
  Atom steam_id;
  Atom net_pid;
  bool held = false;
  ProfileFallback profile;
};

static unsigned long cardinal(Display* d, Window w, Atom property) {
  Atom type;
  int format;
  unsigned long count, remaining;
  unsigned char* bytes = nullptr;
  unsigned long value = 0;
  if (XGetWindowProperty(d, w, property, 0, 1, False, XA_CARDINAL, &type,
                         &format, &count, &remaining, &bytes) == Success &&
      format == 32 && count == 1) {
    value = *reinterpret_cast<unsigned long*>(bytes);
  }
  if (bytes) XFree(bytes);
  return value;
}

static bool steam_main_window(Display* display, Window w) {
  XClassHint hint{};
  if (!XGetClassHint(display, w, &hint)) return false;
  const bool steam = hint.res_class && !g_ascii_strcasecmp(hint.res_class, "steam");
  XFree(hint.res_name);
  XFree(hint.res_class);
  char* title = nullptr;
  if (!steam || !XFetchName(display, w, &title)) return false;
  const bool main = g_strcmp0(title, "Steam") == 0;
  XFree(title);
  return main;
}

static Window focused_game(Overlay* o, Window* steam) {
  Window w;
  int revert;
  XGetInputFocus(o->display, &w, &revert);
  while (w != None && w != PointerRoot && w != DefaultRootWindow(o->display)) {
    if (o->profile.history && (o->game || o->profile.game) &&
        w != o->game && steam_main_window(o->display, w)) {
      *steam = w;
      return None;
    }
    const auto id = cardinal(o->display, w, o->steam_id);
    if (id) return id == o->appid ? w : None;
    const auto pid = cardinal(o->display, w, o->net_pid);
    if (pid) {
      std::ifstream env("/proc/" + std::to_string(pid) + "/environ");
      const auto wanted = "SteamAppId=" + std::to_string(o->appid);
      std::string entry;
      while (std::getline(env, entry, '\0')) {
        if (entry == wanted) return w;
      }
    }
    Window root, parent, *children = nullptr;
    unsigned int count;
    if (!XQueryTree(o->display, w, &root, &parent, &children, &count)) break;
    if (children) XFree(children);
    w = parent;
  }
  return None;
}

static bool profile_opened(const ProfileFallback& profile) {
  constexpr gint64 epoch = 11644473600000000LL;
  struct stat before{};
  if (stat(profile.history, &before) || !S_ISREG(before.st_mode)) return false;
  const gint64 written = before.st_mtim.tv_sec * G_USEC_PER_SEC +
                         before.st_mtim.tv_nsec / 1000;
  if (written < profile.since - 500000 || g_get_real_time() - written < 200000) {
    return false;
  }
  constexpr char query[] =
      "SELECT 1 FROM visits v JOIN urls u ON v.url = u.id "
      "WHERE v.visit_time BETWEEN ?1 AND ?2 AND v.from_visit = 0 "
      "AND (v.transition & 255) = 1 "
      "AND rtrim(u.url, '/') LIKE 'https://steamcommunity.com/profiles/76561____________' "
      "AND substr(rtrim(u.url, '/'), -17) NOT GLOB '*[^0-9]*' LIMIT 1";
  sqlite3* db = nullptr;
  sqlite3_stmt* statement = nullptr;
  bool found = false;
  if (sqlite3_open_v2(profile.history, &db, SQLITE_OPEN_READONLY, "unix-none") == SQLITE_OK &&
      sqlite3_prepare_v2(db, query, -1, &statement, nullptr) == SQLITE_OK) {
    sqlite3_bind_int64(statement, 1, epoch + profile.since - 500000);
    sqlite3_bind_int64(statement, 2, epoch + profile.since + 4 * G_USEC_PER_SEC);
    found = sqlite3_step(statement) == SQLITE_ROW;
  }
  sqlite3_finalize(statement);
  sqlite3_close(db);
  struct stat after{};
  return found && !stat(profile.history, &after) && before.st_ino == after.st_ino &&
         before.st_mtim.tv_sec == after.st_mtim.tv_sec &&
         before.st_mtim.tv_nsec == after.st_mtim.tv_nsec;
}

static bool check_profile(Overlay* o, Window game, Window steam) {
  auto& profile = o->profile;
  const auto now = g_get_monotonic_time();
  if (steam && o->game) {
    profile.game = o->game;
    profile.steam = steam;
    profile.since = g_get_real_time();
    profile.deadline = now + 15 * G_USEC_PER_SEC;
    profile.returning = false;
  }
  if (!profile.game) return false;
  if (now >= profile.deadline || steam != profile.steam) {
    const bool show = profile.returning && game == profile.game && now < profile.deadline;
    profile.game = None;
    return show;
  }
  if (profile.returning || !profile_opened(profile)) return false;
  GdkWindow* target = gdk_x11_window_foreign_new_for_display(
      gdk_display_get_default(), profile.game);
  if (!target) {
    profile.game = None;
    return false;
  }
  profile.returning = true;
  profile.deadline = now + 2 * G_USEC_PER_SEC;
  if (!g_getenv("NIRI_SOCKET") ||
      !g_spawn_command_line_async("niri msg action focus-window-previous", nullptr)) {
    gdk_window_focus(target, GDK_CURRENT_TIME);
  }
  g_object_unref(target);
  return false;
}

static void position_popup(Overlay* o) {
  GdkDisplay* display = gdk_display_get_default();
  GdkWindow* game = gdk_x11_window_foreign_new_for_display(display, o->game);
  if (!game) return;
  int x, y, width, height;
  gdk_window_get_origin(game, &x, &y);
  gdk_window_get_geometry(game, nullptr, nullptr, &width, &height);
  gtk_window_move(o->popup, x, y);
  gtk_window_resize(o->popup, width, height);
  gdk_window_set_transient_for(gtk_widget_get_window(GTK_WIDGET(o->popup)), game);
  g_object_unref(game);
}

static gboolean refresh(gpointer data) {
  auto* o = static_cast<Overlay*>(data);
  GdkDisplay* display = gdk_display_get_default();
  gdk_x11_display_error_trap_push(display);
  Window steam = None;
  Window game = focused_game(o, &steam);
  const bool show_profile = o->profile.history && check_profile(o, game, steam);
  if (game != o->game) {
    gtk_widget_hide(GTK_WIDGET(o->popup));
    o->held = false;
    if (o->game) XUngrabKey(o->display, o->key, AnyModifier, o->game);
    o->game = game;
    if (game) {
      for (unsigned int locks : {0, LockMask, Mod2Mask, LockMask | Mod2Mask}) {
        XGrabKey(o->display, o->key, o->modifiers | locks, game,
                 False, GrabModeAsync, GrabModeAsync);
      }
    }
  }
  if (game && (show_profile || gtk_widget_get_visible(GTK_WIDGET(o->popup)))) {
    position_popup(o);
    if (show_profile) gtk_widget_show_all(GTK_WIDGET(o->popup));
  }
  gdk_x11_display_error_trap_pop_ignored(display);
  return G_SOURCE_CONTINUE;
}

static void show_overlay(Overlay* o) {
  refresh(o);
  if (!o->game || gtk_widget_get_visible(GTK_WIDGET(o->popup))) return;
  gdk_x11_display_error_trap_push(gdk_display_get_default());
  position_popup(o);
  gtk_widget_show_all(GTK_WIDGET(o->popup));
  gdk_x11_display_error_trap_pop_ignored(gdk_display_get_default());
}

static gboolean handle_request(GIOChannel*, GIOCondition condition, gpointer data) {
  unsigned char requests[64];
  if ((condition & (G_IO_HUP | G_IO_ERR)) ||
      read(STDIN_FILENO, requests, sizeof(requests)) <= 0) {
    gtk_main_quit();
    return G_SOURCE_REMOVE;
  }
  show_overlay(static_cast<Overlay*>(data));
  return G_SOURCE_CONTINUE;
}

static GdkFilterReturn shortcut(GdkXEvent* raw, GdkEvent*, gpointer data) {
  auto* o = static_cast<Overlay*>(data);
  auto* e = static_cast<XEvent*>(raw);
  if ((e->type != KeyPress && e->type != KeyRelease) ||
      e->xkey.window != o->game || e->xkey.keycode != unsigned(o->key))
    return GDK_FILTER_CONTINUE;
  if (e->type == KeyPress && !o->held) {
    GtkWidget* popup = GTK_WIDGET(o->popup);
    if (gtk_widget_get_visible(popup)) {
      gtk_widget_hide(popup);
    } else {
      show_overlay(o);
    }
  }
  o->held = e->type == KeyPress;
  return GDK_FILTER_REMOVE;
}

static gboolean dim(GtkWidget*, cairo_t* cr, gpointer) {
  cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_set_source_rgba(cr, 0, 0, 0, 0.65);
  cairo_paint(cr);
  cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
  return FALSE;
}

int main(int argc, char** argv) {
  if ((argc != 4 && argc != 5) || !gtk_init_check(&argc, &argv)) return 1;
  GdkDisplay* display = gdk_display_get_default();
  if (!GDK_IS_X11_DISPLAY(display)) return 1;
  auto* popup = GTK_WINDOW(gtk_window_new(GTK_WINDOW_POPUP));
  GtkWidget* widget = GTK_WIDGET(popup);
  GdkScreen* screen = gtk_widget_get_screen(widget);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (!visual) return 1;
  gtk_widget_set_visual(widget, visual);
  gtk_widget_set_app_paintable(widget, TRUE);
  gtk_window_set_title(popup, "Tintcade game overlay");
  gtk_window_set_accept_focus(popup, FALSE);
  g_signal_connect(widget, "draw", G_CALLBACK(dim), nullptr);
  GdkPixbuf* logo = gdk_pixbuf_new_from_file_at_scale(argv[2], 128, 128, TRUE, nullptr);
  if (!logo) return 1;
  gtk_container_add(GTK_CONTAINER(widget), gtk_image_new_from_pixbuf(logo));
  g_object_unref(logo);
  gtk_widget_realize(widget);

  Overlay o{};
  o.popup = popup;
  o.display = GDK_DISPLAY_XDISPLAY(display);
  o.appid = g_ascii_strtoull(argv[1], nullptr, 10);
  if (argc == 5 && o.appid == 730) o.profile.history = argv[4];
  guint key;
  GdkModifierType modifiers;
  gtk_accelerator_parse(argv[3], &key, &modifiers);
  o.key = XKeysymToKeycode(o.display, key);
  if (!o.appid || !o.key) return 1;
  o.modifiers = modifiers;
  o.steam_id = XInternAtom(o.display, "STEAM_GAME", False);
  o.net_pid = XInternAtom(o.display, "_NET_WM_PID", False);
  Bool supported;
  XkbSetDetectableAutoRepeat(o.display, True, &supported);
  gdk_window_add_filter(nullptr, shortcut, &o);
  g_timeout_add(200, refresh, &o);
  GIOChannel* input = g_io_channel_unix_new(STDIN_FILENO);
  g_io_add_watch(input, static_cast<GIOCondition>(G_IO_IN | G_IO_HUP | G_IO_ERR),
                 handle_request, &o);
  gtk_main();
  g_io_channel_unref(input);
  return 0;
}
