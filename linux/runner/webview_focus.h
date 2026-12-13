#ifndef RUNNER_WEBVIEW_FOCUS_H_
#define RUNNER_WEBVIEW_FOCUS_H_

#include <flutter_linux/flutter_linux.h>

// An embedded WebKit view (webview_all_linux) takes GTK keyboard focus when
// the user clicks into a page. FlView does not take it back when the user
// then clicks Flutter UI, so every key kept going to the page (CHAT-296).
// Install once, after the view is in its window: a press on the Flutter
// surface gives GTK focus back to the view. A press inside a page never
// reaches the Flutter surface, so WebKit keeps focus there. After a successful
// element pick the composer explicitly takes focus back over the method channel.
void webview_focus_install(FlView* view);

#endif  // RUNNER_WEBVIEW_FOCUS_H_
