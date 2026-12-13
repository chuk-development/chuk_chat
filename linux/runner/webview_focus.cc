#include "webview_focus.h"

#include <gtk/gtk.h>

namespace {

// webview_all_linux moves Flutter's input widget into a GtkOverlay and
// records it on the FlView under this key.
constexpr const gchar* kFlutterInputWidgetKey =
    "webview_all_linux_flutter_input_widget";

gboolean inside_webkit(GtkWidget* widget, GtkWidget* view) {
  for (GtkWidget* node = widget; node != nullptr && node != view;
       node = gtk_widget_get_parent(node)) {
    if (g_str_has_prefix(G_OBJECT_TYPE_NAME(node), "WebKit")) return TRUE;
  }
  return FALSE;
}

// A Dart FocusNode moves the caret, but GTK would still send the user's next
// keystrokes to the page. Only take focus from an embedded WebKit widget.
void return_from_webkit(GtkWidget* view) {
  GtkWidget* window = gtk_widget_get_toplevel(view);
  if (GTK_IS_WINDOW(window) &&
      inside_webkit(gtk_window_get_focus(GTK_WINDOW(window)), view)) {
    gtk_widget_grab_focus(view);
  }
}

void on_focus_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  if (g_strcmp0(fl_method_call_get_name(call), "focusComposer") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  return_from_webkit(GTK_WIDGET(data));
  fl_method_call_respond_success(call, nullptr, nullptr);
}

// WebKit gets the first chance to handle keys in the page.
gboolean on_view_key_press(GtkWidget* view, GdkEventKey* event, gpointer) {
  if ((event->state & gtk_accelerator_get_default_mod_mask()) !=
      GDK_CONTROL_MASK) {
    return FALSE;
  }
  const guint key = gdk_keyval_to_lower(event->keyval);
  if (key != GDK_KEY_n && key != GDK_KEY_k) return FALSE;
  return_from_webkit(view);
  return FALSE;  // Let Flutter dispatch the shortcut once.
}

// True only for the widget that receives Flutter's own pointer input. A
// press WebKit leaves unhandled also bubbles to its GtkLayout and the
// overlay; those must not take focus away from the page.
gboolean is_flutter_surface(GtkWidget* widget, GtkWidget* view) {
  gpointer input = g_object_get_data(G_OBJECT(view), kFlutterInputWidgetKey);
  if (input != nullptr) return widget == GTK_WIDGET(input);
  // Without the plugin's overlay: Flutter's event box inside the view.
  return widget != view && GTK_IS_EVENT_BOX(widget) &&
         gtk_widget_is_ancestor(widget, view) && !inside_webkit(widget, view);
}

gboolean press_hook(GSignalInvocationHint*, guint count, const GValue* values,
                    gpointer data) {
  if (count == 0) return TRUE;
  GObject* instance = G_OBJECT(g_value_get_object(&values[0]));
  if (instance == nullptr || !GTK_IS_WIDGET(instance)) return TRUE;
  GtkWidget* view = GTK_WIDGET(data);
  GtkWidget* widget = GTK_WIDGET(instance);
  if (!is_flutter_surface(widget, view)) return TRUE;
  GtkWidget* toplevel = gtk_widget_get_toplevel(view);
  if (!GTK_IS_WINDOW(toplevel)) return TRUE;
  if (gtk_window_get_focus(GTK_WINDOW(toplevel)) != view) {
    gtk_widget_grab_focus(view);
  }
  return TRUE;  // Keep the hook for the next press.
}

struct Hook {
  guint signal;
  gulong id;
  FlMethodChannel* channel;
};

void remove_hook(GtkWidget*, gpointer data) {
  Hook* hook = static_cast<Hook*>(data);
  if (hook->id != 0) g_signal_remove_emission_hook(hook->signal, hook->id);
  hook->id = 0;
  fl_method_channel_set_method_call_handler(hook->channel, nullptr, nullptr,
                                            nullptr);
  g_clear_object(&hook->channel);
}

}  // namespace

void webview_focus_install(FlView* view) {
  g_signal_connect(view, "key-press-event", G_CALLBACK(on_view_key_press),
                   nullptr);
  const guint signal = g_signal_lookup("button-press-event", GTK_TYPE_WIDGET);
  if (signal == 0) return;
  Hook* hook = g_new0(Hook, 1);
  hook->signal = signal;
  hook->id = g_signal_add_emission_hook(signal, 0, press_hook, view, nullptr);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  hook->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.chuk.chat/webview_focus", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(hook->channel, on_focus_call, view,
                                            nullptr);
  // The hook holds the view without a reference. Drop it with the view.
  g_signal_connect_data(view, "destroy", G_CALLBACK(remove_hook), hook,
                        reinterpret_cast<GClosureNotify>(+[](gpointer data,
                                                             GClosure*) {
                          g_free(data);
                        }),
                        G_CONNECT_DEFAULT);
}
