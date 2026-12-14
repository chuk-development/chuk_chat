# Desktop overlay study

Run `/usr/bin/python3 tool/desktop_overlay/overlay.py` from the checkout.
This standalone prototype simulates listening and pointing. It has no
microphone, screen capture, network connection or control over other apps.

Click the blue symbol to start. Click again to advance manually. The square
stops the demo, the cross closes it, and right-click exits at any time.
The animated arrow uses [cursor.svg](cursor.svg) and ignores pointer input.

## Desktop requirements

- Linux needs Python 3, GTK 3, PyGObject, Cairo and an SVG pixbuf loader.
  Debian packages are `python3-gi-cairo gir1.2-gtk-3.0 librsvg2-common`.
- Wayland also needs `gir1.2-gtklayershell-0.1` and a compositor supporting
  wlr-layer-shell. The surface follows the compositor's chosen output.
- X11 uses the primary monitor's work area. Without compositing, a window
  shape masks the transparent edges. In a disposable, single-screen X11
  session run `bash tool/desktop_overlay/test_x11.sh` with xdotool installed.
  This smoke test moves the mouse and clicks the controls.
- Windows validation is pending. Run `python overlay.py` with a GTK 3
  PyGObject environment including Cairo and SVG support. Check placement,
  transparency, input pass-through, focus and mixed-DPI displays on Win32.
