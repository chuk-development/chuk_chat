#include <stdlib.h>
#include <unistd.h>

#include "my_application.h"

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
void disable_nvidia_explicit_sync_on_wayland() {
  if (access("/proc/driver/nvidia/version", F_OK) != 0) return;
  setenv("__NV_DISABLE_EXPLICIT_SYNC", "1", /*overwrite=*/0);
}

}  // namespace

int main(int argc, char** argv) {
  disable_nvidia_explicit_sync_on_wayland();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
