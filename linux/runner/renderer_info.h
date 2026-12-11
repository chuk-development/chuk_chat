#ifndef RUNNER_RENDERER_INFO_H_
#define RUNNER_RENDERER_INFO_H_

#include <flutter_linux/flutter_linux.h>

// Which GPU path the Flutter view renders through, for the debug panel.
//
// The app must render on the GPU. A wrong EGL vendor (for example a forced
// Mesa ICD on an NVIDIA machine) makes Mesa fall back to llvmpipe: every
// frame is then drawn on the CPU (~600 % CPU, laggy scrolling). This module
// detects that case at runtime.
//
// Method channel "dev.chuk.chat/renderer", method "rendererInfo", no
// arguments. The result is a map:
//   backend       "wayland" | "x11" | "unknown"  (GDK display backend)
//   eglVendor     EGL_VENDOR of the display Flutter renders to
//   glVendor      GL_VENDOR    (e.g. "NVIDIA Corporation", "Mesa")
//   glRenderer    GL_RENDERER  (e.g. "NVIDIA GeForce RTX 3060/PCIe/SSE2")
//   glVersion     GL_VERSION
//   software      true when frames are drawn on the CPU (llvmpipe, softpipe,
//                 swrast, SwiftShader, or FLUTTER_LINUX_RENDERER=software)
//   nvidiaExplicitSyncDisabled  true when __NV_DISABLE_EXPLICIT_SYNC=1 (main.cc
//                 sets it on NVIDIA machines, see the comment there)
//   error         set only when the query failed; the other GL keys are then
//                 empty strings
// The query runs once, on the first call, and the result is cached.

// Registers the channel on the view's engine. Keep the returned channel
// alive for the lifetime of the view.
FlMethodChannel* renderer_info_register(FlView* view);

// Debug builds only: prints the renderer once after the first frame and a
// warning if it is a software renderer. Does nothing in release builds.
void renderer_info_log_after_first_frame(FlView* view);

#endif  // RUNNER_RENDERER_INFO_H_
