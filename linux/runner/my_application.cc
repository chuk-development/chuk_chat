#include "my_application.h"

#include <errno.h>
#include <fcntl.h>
#include <flutter_linux/flutter_linux.h>
#include <glib/gstdio.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#include <sys/file.h>
#include <unistd.h>

#include "flutter/generated_plugin_registrant.h"
#include "renderer_info.h"
#include "webview_focus.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  // "dev.chuk.chat/renderer": which GPU path renders the view
  // (renderer_info.h).
  FlMethodChannel* renderer_channel;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

namespace {
int g_single_instance_lock_fd = -1;

// Let a second instance start on purpose. Without this, a development build
// started while the installed app sits in the tray dies before it draws
// anything: the lock is held, the process leaves at once, and `flutter run`
// reports only "The log reader stopped unexpectedly", which names neither
// the lock nor the app holding it.
bool multi_instance_allowed() {
  const gchar* value = g_getenv("CHUK_MULTI_INSTANCE");
  return value != nullptr && (g_strcmp0(value, "1") == 0 ||
                              g_strcmp0(value, "true") == 0);
}

bool acquire_single_instance_lock() {
  if (g_single_instance_lock_fd != -1) {
    return true;
  }

  const gchar* runtime_dir = g_get_user_runtime_dir();
  const gchar* fallback_dir = g_get_tmp_dir();
  const gchar* lock_dir =
      (runtime_dir != nullptr && runtime_dir[0] != '\0') ? runtime_dir : fallback_dir;

  g_autofree gchar* lock_path =
      g_build_filename(lock_dir, "chuk_chat_single_instance.lock", nullptr);

  // Audio helpers can outlive the window. Only the app owns the lock.
  const int fd = open(lock_path, O_RDWR | O_CREAT | O_CLOEXEC, 0666);
  if (fd == -1) {
    g_warning("Failed to open single-instance lock file: %s", lock_path);
    return false;
  }

  if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
    close(fd);
    return false;
  }

  g_single_instance_lock_fd = fd;
  return true;
}

void release_single_instance_lock() {
  if (g_single_instance_lock_fd == -1) {
    return;
  }

  flock(g_single_instance_lock_fd, LOCK_UN);
  close(g_single_instance_lock_fd);
  g_single_instance_lock_fd = -1;
}

// Builds before the switch to APPLICATION_ID "dev.chuk.chat" used the Flutter
// template id. path_provider names the support and cache directories after
// the application id, so the chat cache, settings and login would look lost.
// Move the old directory once, before the engine starts and any plugin opens
// a file in it. After that the old name is never read again.
constexpr char kLegacyApplicationId[] = "com.example.chuk_chat";

gchar* legacy_dir(const gchar* base_dir) {
  return g_build_filename(base_dir, kLegacyApplicationId, nullptr);
}

void move_legacy_dir(const gchar* base_dir) {
  g_autofree gchar* old_path = legacy_dir(base_dir);
  g_autofree gchar* new_path =
      g_build_filename(base_dir, APPLICATION_ID, nullptr);
  if (!g_file_test(old_path, G_FILE_TEST_IS_DIR)) {
    return;
  }
  // An empty new directory holds nothing to lose; clear it so the move can
  // run. A non-empty one means the move already happened: leave both alone.
  if (g_file_test(new_path, G_FILE_TEST_EXISTS) && g_rmdir(new_path) != 0) {
    return;
  }
  if (g_rename(old_path, new_path) != 0) {
    g_printerr("chuk_chat: could not move %s to %s: %s\n", old_path, new_path,
               g_strerror(errno));
  }
}

bool migration_pending() {
  g_autofree gchar* data = legacy_dir(g_get_user_data_dir());
  g_autofree gchar* cache = legacy_dir(g_get_user_cache_dir());
  return g_file_test(data, G_FILE_TEST_IS_DIR) ||
         g_file_test(cache, G_FILE_TEST_IS_DIR);
}

// Returns false if the move has to wait: a running instance may still have
// files open under the old name, and moving the directory under it would
// break its SQLite journal writes.
bool migrate_legacy_app_dirs() {
  if (!migration_pending()) {
    return true;
  }
  // Without CHUK_MULTI_INSTANCE the lock is already held here. With it, take
  // the lock only for the move, so a later normal launch is not blocked.
  const bool had_lock = g_single_instance_lock_fd != -1;
  if (!had_lock && !acquire_single_instance_lock()) {
    return false;
  }
  move_legacy_dir(g_get_user_data_dir());
  move_legacy_dir(g_get_user_cache_dir());
  if (!had_lock) {
    release_single_instance_lock();
  }
  return true;
}

// How the window frame looks, chosen to match the desktop it runs on.
enum class WindowFrame {
  kHeaderBar,   // GTK header bar: GNOME and other GTK-first desktops
  kDesktop,     // plain window, the desktop draws its own title bar (KDE, X11 WMs)
  kNone,        // no frame: tiling compositors manage and close windows
};

bool desktop_matches(const gchar* desktop, const char* const* names) {
  for (const char* const* name = names; *name != nullptr; ++name) {
    if (g_strrstr(desktop, *name) != nullptr) return true;
  }
  return false;
}

WindowFrame window_frame_for_desktop(GtkWindow* window) {
#ifdef GDK_WINDOWING_X11
  // On X11 the window manager draws the title bar; only GNOME Shell expects
  // the app to bring its own header bar.
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    return g_strcmp0(wm_name, "GNOME Shell") == 0 ? WindowFrame::kHeaderBar
                                                  : WindowFrame::kDesktop;
  }
#endif
  // Wayland: decide by the desktop name (XDG_CURRENT_DESKTOP may list several,
  // like "ubuntu:GNOME", so match substrings).
  const gchar* desktop = g_getenv("XDG_CURRENT_DESKTOP");
  if (desktop == nullptr) return WindowFrame::kHeaderBar;
  static const char* const kTiling[] = {"niri", "sway", "Hyprland", "river",
                                        "dwl", "qtile", nullptr};
  // These draw server-side title bars that GTK3 uses when the app has no
  // header bar, so the window gets the desktop's native frame (Breeze etc.).
  static const char* const kServerSide[] = {"KDE", "LXQt", "labwc", "COSMIC",
                                            "Wayfire", nullptr};
  if (desktop_matches(desktop, kTiling)) return WindowFrame::kNone;
  if (desktop_matches(desktop, kServerSide)) return WindowFrame::kDesktop;
  return WindowFrame::kHeaderBar;   // GNOME, Budgie, Pantheon, unknown
}
}  // namespace

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GList* existing_windows =
      gtk_application_get_windows(GTK_APPLICATION(application));
  if (existing_windows != nullptr) {
    GtkWindow* existing_window = GTK_WINDOW(existing_windows->data);
    // Keep activation behavior simple and stable: always surface existing
    // window. Hide/show toggling is handled in Dart via tray + window_manager.
    gtk_widget_show(GTK_WIDGET(existing_window));
    gtk_window_deiconify(existing_window);
    gtk_window_present(existing_window);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Match the desktop's own window style: a header bar on GNOME, the
  // desktop's native title bar on KDE and X11 window managers, and no frame
  // at all on tiling compositors.
  const WindowFrame frame = window_frame_for_desktop(window);
  if (frame == WindowFrame::kNone) {
    gtk_window_set_decorated(window, FALSE);
  }
  if (frame == WindowFrame::kHeaderBar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Chuk Chat");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  }
  // Always set the window title too: the app renames the window to the chat
  // in view (window_manager's setTitle), and a header bar follows it.
  gtk_window_set_title(window, "Chuk Chat");

  gtk_window_set_default_size(window, 1280, 720);
  // Show the shell window immediately so app launch feels responsive even if
  // the first Flutter frame takes a moment to render.
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000 for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Realize the view before plugin registration so rendering can start.
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  self->renderer_channel = renderer_info_register(view);
  renderer_info_log_after_first_frame(view);
  webview_focus_install(view);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
     g_warning("Failed to register: %s", error->message);
     *exit_status = 1;
     return TRUE;
  }

  // Secondary launches should always activate the existing process — unless
  // a second one was asked for.
  if (!multi_instance_allowed() && g_application_get_is_remote(application)) {
    g_application_activate(application);
    // This is the path a development build actually leaves by: the installed
    // app owns the name on the bus, so this process is the remote one and is
    // gone before the lock below is reached. Say so, or the exit is silent.
    g_printerr(
        "chuk_chat: another instance owns this application id, so this launch "
        "raised that window and is exiting. Quit the running app (check the "
        "system tray), or set CHUK_MULTI_INSTANCE=1 to run a second one.\n");
    *exit_status = 0;
    return TRUE;
  }

  // If D-Bus activation is unavailable, guard with a process lock so we
  // never spin up a second full app instance (and second tray icon).
  if (!multi_instance_allowed() && !acquire_single_instance_lock()) {
    // stderr, not g_warning: `flutter run` swallows the GLib log domain, and
    // a silent exit here is what sends the reader hunting for a build error
    // that is not there.
    g_printerr(
        "chuk_chat: another instance already holds the single-instance lock, "
        "so this one is exiting. Quit the running app (check the system "
        "tray), or set CHUK_MULTI_INSTANCE=1 to run a second one.\n");
    *exit_status = 0;
    return TRUE;
  }

  if (!migrate_legacy_app_dirs()) {
    // Starting now would create an empty dev.chuk.chat directory, and the
    // old data would never be moved.
    g_printerr(
        "chuk_chat: the app data still has to move to its new directory, but "
        "another instance is running. Quit it first, then start again.\n");
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.
  release_single_instance_lock();

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->renderer_channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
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

  // NON_UNIQUE keeps GTK from handing this launch to the instance already on
  // the bus, which it would do before the lock above is ever reached.
  const GApplicationFlags flags = multi_instance_allowed()
                                      ? G_APPLICATION_NON_UNIQUE
                                      : G_APPLICATION_DEFAULT_FLAGS;

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     "flags", flags,
                                     nullptr));
}
