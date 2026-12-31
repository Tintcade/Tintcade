#include "open_files.h"

#include <string>

namespace {

struct Request {
  FlMethodCall* call = nullptr;
  GdkAppLaunchContext* context = nullptr;
  std::string uri;
};

void finish(Request* request, const GError* error) {
  g_autoptr(FlValue) text =
      error != nullptr ? fl_value_new_string(error->message) : nullptr;
  fl_method_call_respond_success(request->call, text, nullptr);
  g_object_unref(request->call);
  g_object_unref(request->context);
  delete request;
}

void on_opened(GObject*, GAsyncResult* result, gpointer data) {
  g_autoptr(GError) error = nullptr;
  g_app_info_launch_default_for_uri_finish(result, &error);
  finish(static_cast<Request*>(data), error);
}

void open_uri(Request* request) {
  g_app_info_launch_default_for_uri_async(request->uri.c_str(),
                                          G_APP_LAUNCH_CONTEXT(request->context),
                                          nullptr, on_opened, request);
}

void on_shown(GObject* source, GAsyncResult* result, gpointer data) {
  auto* request = static_cast<Request*>(data);
  g_autoptr(GVariant) answer =
      g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, nullptr);
  if (answer != nullptr) return finish(request, nullptr);
  // No file manager that can point at a file: then at least its folder.
  g_autoptr(GFile) file = g_file_new_for_uri(request->uri.c_str());
  g_autoptr(GFile) folder = g_file_get_parent(file);
  if (folder != nullptr) {
    g_autofree gchar* uri = g_file_get_uri(folder);
    request->uri = uri;
  }
  open_uri(request);
}

}  // namespace

void open_files(GtkWindow* window, FlMethodCall* call) {
  FlValue* arguments = fl_method_call_get_args(call);
  FlValue* uri = nullptr;
  FlValue* select = nullptr;
  if (arguments != nullptr && fl_value_get_type(arguments) == FL_VALUE_TYPE_MAP) {
    uri = fl_value_lookup_string(arguments, "uri");
    select = fl_value_lookup_string(arguments, "select");
  }
  if (uri == nullptr || fl_value_get_type(uri) != FL_VALUE_TYPE_STRING) {
    fl_method_call_respond_error(call, "arguments", "There is no address.", nullptr,
                                 nullptr);
    return;
  }
  GdkDisplay* display = window != nullptr
                            ? gtk_widget_get_display(GTK_WIDGET(window))
                            : gdk_display_get_default();
  auto* request = new Request();
  request->call = FL_METHOD_CALL(g_object_ref(call));
  request->context = gdk_display_get_app_launch_context(display);
  request->uri = fl_value_get_string(uri);
  g_autoptr(GDBusConnection) bus = nullptr;
  if (select != nullptr && fl_value_get_type(select) == FL_VALUE_TYPE_BOOL &&
      fl_value_get_bool(select)) {
    bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  }
  if (bus == nullptr) return open_uri(request);
  g_autoptr(GAppInfo) manager =
      g_app_info_get_default_for_type("inode/directory", FALSE);
  g_autofree gchar* token =
      manager == nullptr ? nullptr
                         : g_app_launch_context_get_startup_notify_id(
                               G_APP_LAUNCH_CONTEXT(request->context), manager,
                               nullptr);
  const gchar* const uris[] = {request->uri.c_str(), nullptr};
  g_dbus_connection_call(bus, "org.freedesktop.FileManager1",
                         "/org/freedesktop/FileManager1",
                         "org.freedesktop.FileManager1", "ShowItems",
                         g_variant_new("(^ass)", uris, token != nullptr ? token : ""),
                         nullptr, G_DBUS_CALL_FLAGS_NONE, 6000, nullptr, on_shown,
                         request);
}
