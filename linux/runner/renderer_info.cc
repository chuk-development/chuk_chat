#include "renderer_info.h"

#include <epoxy/egl.h>
#include <epoxy/gl.h>
#include <gdk/gdk.h>
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <cstring>

namespace {

constexpr char kChannelName[] = "dev.chuk.chat/renderer";

struct RendererInfo {
  const char* backend = "unknown";
  gchar* egl_vendor = nullptr;
  gchar* gl_vendor = nullptr;
  gchar* gl_renderer = nullptr;
  gchar* gl_version = nullptr;
  gboolean software = FALSE;
  gchar* error = nullptr;
};

RendererInfo* g_info = nullptr;

gchar* dup_or_empty(const char* value) {
  return g_strdup(value != nullptr ? value : "");
}

// GL_RENDERER strings of the CPU rasterizers that EGL may hand out instead
// of a GPU driver.
gboolean is_software_renderer(const char* renderer) {
  if (renderer == nullptr) return FALSE;
  g_autofree gchar* lower = g_ascii_strdown(renderer, -1);
  static const char* const kSoftware[] = {"llvmpipe", "softpipe", "swrast",
                                          "swiftshader", "software rasterizer",
                                          nullptr};
  for (const char* const* name = kSoftware; *name != nullptr; ++name) {
    if (strstr(lower, *name) != nullptr) return TRUE;
  }
  return FALSE;
}

// Fills the EGL/GL strings of @info. Must run on a thread with no current
// context; leaves none current.
void query_gl(EGLDisplay display, RendererInfo* info) {
  if (eglInitialize(display, nullptr, nullptr) != EGL_TRUE) {
    info->error = g_strdup_printf("eglInitialize failed (0x%x)", eglGetError());
    return;
  }
  info->egl_vendor = dup_or_empty(eglQueryString(display, EGL_VENDOR));
  if (eglBindAPI(EGL_OPENGL_ES_API) != EGL_TRUE) {
    info->error = g_strdup_printf("eglBindAPI failed (0x%x)", eglGetError());
    return;
  }

  const EGLint config_attributes[] = {
      EGL_RED_SIZE,        8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8,
      EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT, EGL_NONE};
  EGLConfig config = nullptr;
  EGLint num_config = 0;
  if (eglChooseConfig(display, config_attributes, &config, 1, &num_config) !=
          EGL_TRUE ||
      num_config < 1) {
    info->error = g_strdup_printf("no EGL config (0x%x)", eglGetError());
    return;
  }
  const EGLint context_attributes[] = {EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE};
  EGLContext context =
      eglCreateContext(display, config, EGL_NO_CONTEXT, context_attributes);
  if (context == EGL_NO_CONTEXT) {
    info->error = g_strdup_printf("no EGL context (0x%x)", eglGetError());
    return;
  }

  // Surfaceless first (what Flutter itself does); a 1x1 pbuffer for drivers
  // without EGL_KHR_surfaceless_context.
  EGLSurface surface = EGL_NO_SURFACE;
  gboolean current = eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE,
                                    context) == EGL_TRUE;
  if (!current) {
    const EGLint pbuffer_attributes[] = {EGL_WIDTH, 1, EGL_HEIGHT, 1,
                                         EGL_NONE};
    surface = eglCreatePbufferSurface(display, config, pbuffer_attributes);
    current = surface != EGL_NO_SURFACE &&
              eglMakeCurrent(display, surface, surface, context) == EGL_TRUE;
  }
  if (current) {
    info->gl_vendor =
        dup_or_empty(reinterpret_cast<const char*>(glGetString(GL_VENDOR)));
    info->gl_renderer =
        dup_or_empty(reinterpret_cast<const char*>(glGetString(GL_RENDERER)));
    info->gl_version =
        dup_or_empty(reinterpret_cast<const char*>(glGetString(GL_VERSION)));
    eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  } else {
    info->error = g_strdup_printf("eglMakeCurrent failed (0x%x)", eglGetError());
  }
  if (surface != EGL_NO_SURFACE) eglDestroySurface(display, surface);
  eglDestroyContext(display, context);
  eglReleaseThread();
}

// Opens the same EGL display Flutter renders to (same platform, same native
// display, so glvnd picks the same vendor), makes a throwaway surfaceless
// context current and reads the GL strings. Never calls eglTerminate: the
// display handle is shared with the engine, and EGL does not count
// eglInitialize calls, so terminating it would tear down Flutter's contexts.
RendererInfo* query() {
  RendererInfo* info = new RendererInfo();

  GdkDisplay* gdk_display = gdk_display_get_default();
  EGLDisplay display = EGL_NO_DISPLAY;
#ifdef GDK_WINDOWING_WAYLAND
  if (GDK_IS_WAYLAND_DISPLAY(gdk_display)) {
    info->backend = "wayland";
    display = eglGetPlatformDisplayEXT(
        EGL_PLATFORM_WAYLAND_EXT,
        gdk_wayland_display_get_wl_display(gdk_display), nullptr);
  }
#endif
#ifdef GDK_WINDOWING_X11
  if (GDK_IS_X11_DISPLAY(gdk_display)) {
    info->backend = "x11";
    display = eglGetPlatformDisplayEXT(
        EGL_PLATFORM_X11_EXT, gdk_x11_display_get_xdisplay(gdk_display),
        nullptr);
  }
#endif

  const gchar* flutter_renderer = g_getenv("FLUTTER_LINUX_RENDERER");
  const gboolean flutter_software = g_strcmp0(flutter_renderer, "software") == 0;

  // The GL query runs on its own short thread: no context is current there,
  // so nothing of GTK's (GDK may hold a GLX context on X11, and glvnd refuses
  // an EGL context on a thread with a current GLX one) or Flutter's is
  // touched.
  if (display == EGL_NO_DISPLAY) {
    info->error = g_strdup("no EGL display");
  } else {
    struct Job {
      EGLDisplay display;
      RendererInfo* info;
    } job{display, info};
    GThread* thread = g_thread_new(
        "renderer-info",
        [](gpointer data) -> gpointer {
          Job* job = static_cast<Job*>(data);
          query_gl(job->display, job->info);
          return nullptr;
        },
        &job);
    g_thread_join(thread);
  }

  if (info->egl_vendor == nullptr) info->egl_vendor = g_strdup("");
  if (info->gl_vendor == nullptr) info->gl_vendor = g_strdup("");
  if (info->gl_renderer == nullptr) info->gl_renderer = g_strdup("");
  if (info->gl_version == nullptr) info->gl_version = g_strdup("");
  info->software =
      flutter_software || is_software_renderer(info->gl_renderer);
  return info;
}

RendererInfo* get_info() {
  if (g_info == nullptr) g_info = query();
  return g_info;
}

FlValue* info_to_value(const RendererInfo* info) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "backend", fl_value_new_string(info->backend));
  fl_value_set_string_take(map, "eglVendor",
                           fl_value_new_string(info->egl_vendor));
  fl_value_set_string_take(map, "glVendor",
                           fl_value_new_string(info->gl_vendor));
  fl_value_set_string_take(map, "glRenderer",
                           fl_value_new_string(info->gl_renderer));
  fl_value_set_string_take(map, "glVersion",
                           fl_value_new_string(info->gl_version));
  fl_value_set_string_take(map, "software", fl_value_new_bool(info->software));
  fl_value_set_string_take(
      map, "nvidiaExplicitSyncDisabled",
      fl_value_new_bool(g_strcmp0(g_getenv("__NV_DISABLE_EXPLICIT_SYNC"),
                                  "1") == 0));
  if (info->error != nullptr) {
    fl_value_set_string_take(map, "error", fl_value_new_string(info->error));
  }
  return map;
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                    gpointer user_data) {
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(fl_method_call_get_name(method_call), "rendererInfo") == 0) {
    g_autoptr(FlValue) result = info_to_value(get_info());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

#ifndef NDEBUG
gboolean log_idle_cb(gpointer user_data) {
  const RendererInfo* info = get_info();
  g_printerr("chuk_chat: renderer %s, EGL %s, GL %s / %s%s%s\n",
             info->backend, info->egl_vendor, info->gl_vendor,
             info->gl_renderer, info->error != nullptr ? ", error: " : "",
             info->error != nullptr ? info->error : "");
  if (info->software) {
    g_printerr(
        "chuk_chat: WARNING: software rendering (frames are drawn on the "
        "CPU). Check __EGL_VENDOR_LIBRARY_FILENAMES, LIBGL_ALWAYS_SOFTWARE "
        "and FLUTTER_LINUX_RENDERER in the launch environment.\n");
  }
  return G_SOURCE_REMOVE;
}

void first_frame_cb(FlView* view, gpointer user_data) {
  // After the first frame, from the main loop, so the query never delays it.
  g_idle_add(log_idle_cb, nullptr);
}
#endif

}  // namespace

FlMethodChannel* renderer_info_register(FlView* view) {
  FlBinaryMessenger* messenger =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel =
      fl_method_channel_new(messenger, kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr,
                                            nullptr);
  return channel;
}

void renderer_info_log_after_first_frame(FlView* view) {
#ifndef NDEBUG
  g_signal_connect(view, "first-frame", G_CALLBACK(first_frame_cb), nullptr);
#endif
}
