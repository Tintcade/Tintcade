#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#include <libsoup/soup.h>
#include <webkit2/webkit2.h>

#include <cstring>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* channel;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

struct PickFileRequest {
  FlMethodCall* call;
};

static void pick_file_response(GtkNativeDialog* dialog,
                               gint response,
                               gpointer user_data) {
  PickFileRequest* request = static_cast<PickFileRequest*>(user_data);
  gchar* path = nullptr;
  if (response == GTK_RESPONSE_ACCEPT) {
    path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
  }
  if (path != nullptr && path[0] != '\0') {
    fl_method_call_respond_success(request->call,
                                   fl_value_new_string(path), nullptr);
  } else {
    fl_method_call_respond_success(request->call, fl_value_new_null(),
                                   nullptr);
  }
  g_free(path);
  g_object_unref(dialog);
  g_free(request);
}

static void handle_pick_file(MyApplication* self, FlMethodCall* method_call) {
  FlValue* args = fl_method_call_get_args(method_call);
  const gchar* title = "Choose file";
  if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* value = fl_value_lookup_string(args, "title");
    if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
      title = fl_value_get_string(value);
    }
  }
  GtkFileChooserNative* dialog = gtk_file_chooser_native_new(
      title, self->window, GTK_FILE_CHOOSER_ACTION_OPEN, "_Open", "_Cancel");
  if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* extensions = fl_value_lookup_string(args, "extensions");
    if (extensions != nullptr &&
        fl_value_get_type(extensions) == FL_VALUE_TYPE_LIST &&
        fl_value_get_length(extensions) > 0) {
      GtkFileFilter* filter = gtk_file_filter_new();
      gtk_file_filter_set_name(filter, "Supported files");
      for (size_t i = 0; i < fl_value_get_length(extensions); i++) {
        FlValue* ext = fl_value_get_list_value(extensions, i);
        if (ext != nullptr &&
            fl_value_get_type(ext) == FL_VALUE_TYPE_STRING) {
          gchar* pattern =
              g_strdup_printf("*.%s", fl_value_get_string(ext));
          gtk_file_filter_add_pattern(filter, pattern);
          g_free(pattern);
        }
      }
      gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), filter);
    }
  }
  PickFileRequest* request = g_new0(PickFileRequest, 1);
  request->call = method_call;
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dialog), TRUE);
  g_signal_connect(dialog, "response", G_CALLBACK(pick_file_response),
                   request);
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(dialog));
}

struct SteamLoginRequest {
  FlMethodCall* call;
  GtkWindow* window;
  WebKitWebContext* context;
  WebKitCookieManager* manager;
  GCancellable* cancellable;
  guint poll_id;
  guint timeout_id;
  gboolean done;
  gboolean polling;
  gint refs;
};

static gboolean steam_cookie_has_token(const gchar* value) {
  if (value == nullptr) return FALSE;
  return strstr(value, "||") != nullptr ||
         strstr(value, "%7C%7C") != nullptr ||
         strstr(value, "%7c%7c") != nullptr;
}

static void steam_login_unref(SteamLoginRequest* req);

static void steam_login_free(SteamLoginRequest* req) {
  if (req->poll_id != 0) g_source_remove(req->poll_id);
  if (req->timeout_id != 0) g_source_remove(req->timeout_id);
  g_clear_object(&req->context);
  g_clear_object(&req->manager);
  g_clear_object(&req->cancellable);
  g_free(req);
}

static void steam_login_unref(SteamLoginRequest* req) {
  req->refs -= 1;
  if (req->refs <= 0) steam_login_free(req);
}

static void steam_login_finish(SteamLoginRequest* req,
                               const gchar* cookie,
                               const gchar* error_message) {
  if (req->done) return;
  req->done = TRUE;
  if (req->poll_id != 0) {
    g_source_remove(req->poll_id);
    req->poll_id = 0;
  }
  if (req->timeout_id != 0) {
    g_source_remove(req->timeout_id);
    req->timeout_id = 0;
  }
  if (req->cancellable != nullptr) g_cancellable_cancel(req->cancellable);
  if (error_message != nullptr) {
    fl_method_call_respond_error(req->call, "steam_login", error_message,
                                 nullptr, nullptr);
  } else {
    fl_method_call_respond_success(
        req->call,
        fl_value_new_string(cookie != nullptr ? cookie : ""), nullptr);
  }
  if (req->window != nullptr) {
    GtkWindow* window = req->window;
    req->window = nullptr;
    gtk_widget_destroy(GTK_WIDGET(window));
  }
}

static void free_soup_cookie(gpointer data) {
  soup_cookie_free(static_cast<SoupCookie*>(data));
}

static void steam_login_cookies_cb(GObject* source,
                                   GAsyncResult* result,
                                   gpointer user_data) {
  SteamLoginRequest* req = static_cast<SteamLoginRequest*>(user_data);
  req->polling = FALSE;
  GError* error = nullptr;
  GList* cookies = webkit_cookie_manager_get_cookies_finish(
      WEBKIT_COOKIE_MANAGER(source), result, &error);
  gchar* cookie_value = nullptr;
  if (error == nullptr && cookies != nullptr) {
    for (GList* item = cookies; item != nullptr; item = item->next) {
      SoupCookie* cookie = static_cast<SoupCookie*>(item->data);
      const gchar* name = soup_cookie_get_name(cookie);
      if (name != nullptr && g_strcmp0(name, "steamLoginSecure") == 0) {
        const gchar* value = soup_cookie_get_value(cookie);
        if (steam_cookie_has_token(value)) {
          cookie_value = g_strdup(value);
          break;
        }
      }
    }
    g_list_free_full(cookies, free_soup_cookie);
  }
  if (error != nullptr) g_error_free(error);
  if (cookie_value != nullptr && !req->done) {
    steam_login_finish(req, cookie_value, nullptr);
  }
  g_free(cookie_value);
  steam_login_unref(req);
}

static gboolean steam_login_poll(gpointer user_data) {
  SteamLoginRequest* req = static_cast<SteamLoginRequest*>(user_data);
  if (req->done) return G_SOURCE_REMOVE;
  if (!req->polling) {
    req->polling = TRUE;
    req->refs += 1;
    webkit_cookie_manager_get_cookies(req->manager,
                                      "https://steamcommunity.com/",
                                      req->cancellable,
                                      steam_login_cookies_cb, req);
  }
  return G_SOURCE_CONTINUE;
}

static gboolean steam_login_timeout(gpointer user_data) {
  SteamLoginRequest* req = static_cast<SteamLoginRequest*>(user_data);
  req->timeout_id = 0;
  if (!req->done) {
    steam_login_finish(req, nullptr, "Steam login timed out. Try again.");
  }
  return G_SOURCE_REMOVE;
}

static void steam_login_window_destroy(GtkWidget* widget, gpointer user_data) {
  (void)widget;
  SteamLoginRequest* req = static_cast<SteamLoginRequest*>(user_data);
  req->window = nullptr;
  if (!req->done) {
    req->done = TRUE;
    if (req->poll_id != 0) {
      g_source_remove(req->poll_id);
      req->poll_id = 0;
    }
    if (req->timeout_id != 0) {
      g_source_remove(req->timeout_id);
      req->timeout_id = 0;
    }
    if (req->cancellable != nullptr) g_cancellable_cancel(req->cancellable);
    fl_method_call_respond_error(req->call, "steam_login",
                                 "Steam login was cancelled.", nullptr,
                                 nullptr);
  }
  steam_login_unref(req);
}

static void handle_steam_login(MyApplication* self, FlMethodCall* method_call) {
  GtkWindow* login_window = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  gtk_window_set_title(login_window, "Log in to Steam");
  gtk_window_set_default_size(login_window, 600, 760);
  if (self->window != nullptr) {
    gtk_window_set_transient_for(login_window, self->window);
    gtk_window_set_modal(login_window, TRUE);
    gtk_window_set_destroy_with_parent(login_window, TRUE);
  }
  WebKitWebContext* context = webkit_web_context_new_ephemeral();
  WebKitWebView* web =
      WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(context));
  gtk_container_add(GTK_CONTAINER(login_window), GTK_WIDGET(web));

  SteamLoginRequest* req = g_new0(SteamLoginRequest, 1);
  req->call = method_call;
  req->window = login_window;
  req->context = WEBKIT_WEB_CONTEXT(g_object_ref(context));
  req->manager = WEBKIT_COOKIE_MANAGER(
      g_object_ref(webkit_web_context_get_cookie_manager(context)));
  req->cancellable = g_cancellable_new();
  req->refs = 1;
  g_signal_connect(login_window, "destroy",
                   G_CALLBACK(steam_login_window_destroy), req);
  req->poll_id = g_timeout_add(500, steam_login_poll, req);
  req->timeout_id = g_timeout_add_seconds(300, steam_login_timeout, req);
  gtk_widget_show_all(GTK_WIDGET(login_window));
  webkit_web_view_load_uri(web, "https://steamcommunity.com/my/");
}

static void platform_method_call(FlMethodChannel* channel,
                                 FlMethodCall* method_call,
                                 gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* name = fl_method_call_get_name(method_call);
  if (g_strcmp0(name, "pickFile") == 0) {
    handle_pick_file(self, method_call);
  } else if (g_strcmp0(name, "steamLogin") == 0) {
    handle_steam_login(self, method_call);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);
  gtk_window_set_title(window, "Tintcade");
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_position(window, GTK_WIN_POS_CENTER);
  GdkGeometry geometry = {};
  geometry.min_width = 1280;
  geometry.min_height = 720;
  geometry.max_width = 1280;
  geometry.max_height = 720;
  gtk_window_set_geometry_hints(
      window, nullptr, &geometry,
      static_cast<GdkWindowHints>(GDK_HINT_MIN_SIZE | GDK_HINT_MAX_SIZE));
  self->window = window;

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#16131b");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel =
      fl_method_channel_new(messenger, "tintcade/platform",
                            FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->channel, platform_method_call, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_object(&self->channel);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
