#include <stdlib.h>
#include <unistd.h>

#include "my_application.h"

#ifdef CHUK_OPTIONAL_WEBVIEW
#include <dlfcn.h>
#include <webview_all_linux/webview_all_linux_plugin.h>

using WebViewRegistrar = decltype(&webview_all_linux_plugin_register_with_registrar);
static WebViewRegistrar register_webview = nullptr;

// Called by Flutter's generated plugin registrant, once for each engine.
void webview_all_linux_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  if (register_webview) register_webview(registrar);
}

static void load_optional_webview() {
  // Only load the plugin next to this executable. GTK type registrations
  // keep callbacks into its code alive for the lifetime of the process.
  void* plugin = dlopen("$ORIGIN/lib/libwebview_all_linux_plugin.so",
                        RTLD_NOW | RTLD_LOCAL);
  if (plugin) {
    register_webview = reinterpret_cast<WebViewRegistrar>(
        dlsym(plugin, "webview_all_linux_plugin_register_with_registrar"));
  }
  if (!register_webview) {
    setenv("CHUK_ARTIFACT_WEBVIEW", "browser", 1);
  }
}
#endif

namespace {

// NVIDIA proprietary driver + native Wayland: Flutter (3.50) presents every
// frame from the raster thread through its own wl_egl_window on a
// synchronized wl_subsurface (eglSwapInterval 0). When the compositor stops
// showing the window (another tag/workspace on dwl and other wlroots
// compositors), the parent surface no longer commits, the subsurface buffers
// are never released, and NVIDIA's explicit-sync path (linux-drm-syncobj-v1)
// waits in the kernel for a release point that never comes: the raster thread
// blocks in drm_syncobj_array_wait_timeout and the whole app freezes (seen
// 2026-12-11 on driver 610.57.04). Implicit sync does not wait on a syncobj,
// so turn explicit sync off for this process. Rendering stays on the GPU.
//
// Narrow on purpose: only when the NVIDIA kernel module is loaded, and never
// over a value the user set. The variable is read only by NVIDIA's EGL/Wayland
// code, so it changes nothing on Mesa (AMD, Intel) or under X11. It has to be
// set before GTK opens the display and before any EGL call, hence here.
void configure_nvidia_rendering() {
  if (access("/proc/driver/nvidia/version", F_OK) != 0) return;
  setenv("__NV_DISABLE_EXPLICIT_SYNC", "1", /*overwrite=*/0);
#ifdef CHUK_OPTIONAL_WEBVIEW
  // WebKit can fail to allocate a GBM buffer on these drivers, leaving
  // an otherwise interactive preview blank. Keep Flutter's GPU renderer
  // unchanged and respect an explicit choice in the launch environment.
  setenv("WEBKIT_DISABLE_DMABUF_RENDERER", "1", /*overwrite=*/0);
#endif
}

}  // namespace

int main(int argc, char** argv) {
  configure_nvidia_rendering();
#ifdef CHUK_OPTIONAL_WEBVIEW
  load_optional_webview();
#endif
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
