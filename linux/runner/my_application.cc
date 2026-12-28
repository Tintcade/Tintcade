#include "my_application.h"

#include <malloc.h>
#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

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
  g_object_unref(request->call);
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
  request->call = FL_METHOD_CALL(g_object_ref(method_call));
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dialog), TRUE);
  g_signal_connect(dialog, "response", G_CALLBACK(pick_file_response),
                   request);
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(dialog));
}

static void platform_method_call(FlMethodChannel* channel,
                                 FlMethodCall* method_call,
                                 gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* name = fl_method_call_get_name(method_call);
  if (g_strcmp0(name, "pickFile") == 0) {
    handle_pick_file(self, method_call);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

// Returns memory that is no longer used, which glibc does not do for threads.
static gboolean release_memory(gpointer) {
#ifdef __GLIBC__
  malloc_trim(0);
#endif
  return G_SOURCE_REMOVE;
}

static gboolean on_window_state(GtkWidget*, GdkEventWindowState* event, gpointer) {
  if ((event->changed_mask & GDK_WINDOW_STATE_ICONIFIED) &&
      (event->new_window_state & GDK_WINDOW_STATE_ICONIFIED)) {
    // After the Flutter side has dropped its image caches.
    g_timeout_add_seconds(3, release_memory, nullptr);
  }
  return FALSE;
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

  g_signal_connect(window, "window-state-event", G_CALLBACK(on_window_state),
                   nullptr);
  // Once the library is loaded and the start animation is over.
  g_timeout_add_seconds(10, release_memory, nullptr);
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
