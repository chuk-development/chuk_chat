#!/usr/bin/env python3
"""End-to-end test of the macOS tray (status bar) icon's right-click menu.

macOS counterpart of scripts/tray_menu_e2e.py (Linux). It starts the release
app (built with --dart-define=FEATURE_SYSTEM_TRAY=true), finds its status
item through Accessibility (System Events: menu bar 2 of the app process),
and right-clicks it with real CGEvents (right mouse down + up at the item's
centre). nativeapi's button sends its action on right mouse up
(tray_icon_macos.mm), sees NSEventTypeRightMouseUp, and runs the app's real
path: right-click callback -> OpenContextMenu -> statusItem.menu +
performClick. An AXPress would look like a left click, so it is not used.

Checks (same list as the Linux test):
  1. the right click opens the menu
  2. the menu has New chat, Settings, Quit Chuk Chat and Show/Hide window
  3. "Hide window" hides the main window (no on-screen window of the pid)
  4. "Show window" shows it again
  5. "Quit Chuk Chat" ends the process

Needs Accessibility (TCC) for the process that runs osascript: reading the
menu bar and posting mouse events both need it. Without it the test fails
with a message that names TCC, never a silent pass.

    scripts/tray_menu_e2e_macos.py ["build/macos/Build/Products/Release/Chuk Chat.app"] [OUT_DIR]

Runs the app with a throwaway HOME (HOME + CFFIXED_USER_HOME), so it never
touches a real login. Exit code 0 = all checks passed, 1 = a check failed,
2 = environment problem (no app, no Accessibility).
"""
import os
import shutil
import plistlib
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_APP = os.path.join(ROOT, "build/macos/Build/Products/Release/Chuk Chat.app")


class AXError(RuntimeError):
    pass


def osa(script, lang="AppleScript", timeout=20):
    args = ["osascript"]
    if lang != "AppleScript":
        args += ["-l", lang]
    out = subprocess.run(args + ["-e", script], capture_output=True, text=True, timeout=timeout)
    if out.returncode != 0:
        raise AXError(out.stderr.strip())
    return out.stdout.strip()


def jxa(script, timeout=20):
    return osa(script, lang="JavaScript", timeout=timeout)


def ax_trusted():
    return jxa("ObjC.import('ApplicationServices'); $.AXIsProcessTrusted() ? 'true' : 'false'") == "true"


def item_ref(pid):
    return f'menu bar item 1 of menu bar 2 of (first application process whose unix id is {pid})'


def status_item_frame(pid):
    """(x, y, w, h) of the app's status item in global top-left coordinates."""
    out = osa(f'tell application "System Events" to get {{position, size}} of {item_ref(pid)}')
    x, y, w, h = [float(v) for v in out.replace(" ", "").split(",")]
    return x, y, w, h


def menu_items(pid):
    """Names of the open menu's items, or None when no menu is open."""
    script = (f'tell application "System Events" to get name of menu items of menu 1 of {item_ref(pid)}')
    try:
        out = osa(script, timeout=8)
    except (AXError, subprocess.TimeoutExpired):
        return None
    names = [n.strip() for n in out.split(",")]
    names = [n for n in names if n and n != "missing value"]
    return names or None


def click_menu_item(pid, label):
    # AXPress on the item. A slow reply is not a failure: the checks that
    # follow look at the effect (window state, process exit) instead. On a
    # slow runner System Events loses "menu bar 2" for a moment (-1719), so
    # an index error is retried.
    for attempt in range(3):
        try:
            osa(f'tell application "System Events" to click menu item "{label}" of menu 1 of {item_ref(pid)}',
                timeout=15)
            return
        except subprocess.TimeoutExpired as e:
            print(f"     (click '{label}': {e})", flush=True)
            return
        except AXError as e:
            print(f"     (click '{label}', try {attempt + 1}: {e})", flush=True)
            time.sleep(1)


def close_menu(pid):
    try:
        osa('tell application "System Events" to key code 53')  # Escape
    except (AXError, subprocess.TimeoutExpired):
        pass


def right_click(x, y):
    """A real right click: mouse moved, right down, right up, posted to the HID tap."""
    jxa(f"""
ObjC.import('CoreGraphics');
var p = {{x: {x}, y: {y}}};
function post(type) {{
  var e = $.CGEventCreateMouseEvent(null, type, p, 1);  // kCGMouseButtonRight
  $.CGEventSetIntegerValueField(e, 1, 1);               // kCGMouseEventClickState
  $.CGEventPost(0, e);                                  // kCGHIDEventTap
}}
post(5); delay(0.15);   // kCGEventMouseMoved
post(3); delay(0.08);   // kCGEventRightMouseDown
post(4);                // kCGEventRightMouseUp
'ok'
""")


def window_on_screen(pid):
    """True when the pid has a normal (layer 0) window on screen, bigger than 1x1."""
    out = jxa(f"""
ObjC.import('CoreGraphics');
var list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1, 0)));
var hit = (list || []).filter(function (w) {{
  return w.kCGWindowOwnerPID === {pid} && w.kCGWindowLayer === 0 &&
         w.kCGWindowBounds && w.kCGWindowBounds.Width > 1 && w.kCGWindowBounds.Height > 1;
}});
hit.length > 0 ? 'true' : 'false'
""")
    return out == "true"


def wait_for(pred, timeout, step=0.25):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        try:
            if pred():
                return True
        except (AXError, subprocess.TimeoutExpired):
            pass
        time.sleep(step)
    return False


def screenshot(out_dir, name):
    path = os.path.join(out_dir, f"{name}.png")
    # Screen Recording can block on a system prompt. A diagnostic capture
    # must never stall the menu interaction waiting for that prompt.
    try:
        rc = subprocess.run(["screencapture", "-x", path], capture_output=True,
                            text=True, timeout=8)
    except subprocess.TimeoutExpired:
        print(f"     (screenshot timed out: {name})", flush=True)
        return
    if rc.returncode == 0 and os.path.exists(path):
        print(f"     screenshot: {path}", flush=True)
    else:
        print(f"     (screenshot failed: {rc.stderr.strip()} - needs Screen Recording)", flush=True)


def click_and_read_menu(pid, frame, timeout):
    x, y, w, h = frame
    try:
        right_click(x + w / 2, y + h / 2)
    except (AXError, subprocess.TimeoutExpired) as e:
        # osascript may have posted mouse-up before its reply timed out.
        # Check the result before another click toggles the menu closed.
        print(f"     (checking menu after right click error: {e})", flush=True)
    names = None

    def read():
        nonlocal names
        names = menu_items(pid)
        return bool(names)

    return names if wait_for(read, timeout) else None


def main():
    app_path = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_APP)
    out_dir = os.path.abspath(sys.argv[2] if len(sys.argv) > 2
                              else os.path.join(ROOT, "_scratch", "tray-e2e-macos"))
    os.makedirs(out_dir, exist_ok=True)
    info = os.path.join(app_path, "Contents", "Info.plist")
    if not os.path.exists(info):
        sys.exit(f"no app at {app_path}")
    with open(info, "rb") as f:
        exe_name = plistlib.load(f)["CFBundleExecutable"]
    exe = os.path.join(app_path, "Contents", "MacOS", exe_name)

    # Accessibility first: without it every later step fails in a confusing way.
    try:
        trusted = ax_trusted()
    except AXError as e:
        trusted = False
        print(f"     AXIsProcessTrusted failed: {e}")
    if not trusted:
        print("FAIL Accessibility (TCC) is not granted to the process that runs osascript.\n"
              "     The runner blocks reading the menu bar and posting mouse events, so the\n"
              "     tray menu cannot be tested here. Grant kTCCServiceAccessibility (and\n"
              "     AppleEvents to System Events) for this runner, then run again.", flush=True)
        sys.exit(2)
    print("PASS Accessibility (TCC) granted", flush=True)

    failures = []

    def check(ok, what):
        print(("PASS " if ok else "FAIL ") + what, flush=True)
        if not ok:
            failures.append(what)

    home = tempfile.mkdtemp(prefix="tray-e2e-home-")
    env = dict(os.environ)
    if os.environ.get("TRAY_E2E_REAL_HOME") != "1":
        env.update(HOME=home, CFFIXED_USER_HOME=home)
    log = open(os.path.join(out_dir, "app.log"), "w")
    app = subprocess.Popen([exe], env=env, stdout=log, stderr=subprocess.STDOUT)
    pid = app.pid
    print(f"     app pid {pid}", flush=True)

    def open_menu(timeout=5):
        # System Events can lose the process for a moment while a window is
        # ordered out; retry, and say whether the app is still alive.
        frame = None
        for _ in range(8):
            if app.poll() is not None:
                print(f"     (app exited with code {app.returncode})", flush=True)
                return None
            try:
                frame = status_item_frame(pid)
                break
            except (AXError, subprocess.TimeoutExpired) as e:
                print(f"     (status item lookup failed, app alive: {e})", flush=True)
                time.sleep(1)
        if frame is None:
            return None
        return click_and_read_menu(pid, frame, timeout)

    def use(label, shot=None):
        # Up to three opens: the menu or its item list can be missing for a
        # moment on a slow runner, which is the harness, not the app.
        names = None
        for _ in range(3):
            if app.poll() is not None:
                break
            # A late AX reply on the preceding attempt can leave the menu open.
            names = menu_items(pid) or open_menu(timeout=15)
            if names is not None and label in names:
                break
            if names is not None:
                close_menu(pid)
            time.sleep(1)
        if names is None:
            return None
        if shot:
            screenshot(out_dir, shot)
        if label not in names:
            close_menu(pid)
            return False
        click_menu_item(pid, label)
        wait_for(lambda: menu_items(pid) is None, 3)
        return True

    try:
        # The app starts the tray about 1.2 s after its first frame.
        have_item = wait_for(lambda: status_item_frame(pid) is not None, 90, step=1)
        check(have_item, "status item is in the menu bar (menu bar 2 of the app)")
        if not have_item:
            return failures
        x, y, w, h = status_item_frame(pid)
        print(f"     status item at {x:.0f},{y:.0f} size {w:.0f}x{h:.0f}", flush=True)

        check(wait_for(lambda: window_on_screen(pid), 30), "window is shown at start")

        # First open: retry while the menu is still being built.
        names = None
        end = time.monotonic() + 30
        while names is None and time.monotonic() < end:
            names = open_menu()
            if names is None:
                time.sleep(1)
        check(names is not None,
              "right click opens the tray menu"
              + ("" if names is not None else " (if events are dropped, TCC may block CGEventPost)"))
        if names is None:
            screenshot(out_dir, "0_no_menu")
            return failures
        screenshot(out_dir, "1_menu_open")
        print("     menu:", " | ".join(names), flush=True)
        with open(os.path.join(out_dir, "menu_items.txt"), "w") as f:
            f.write("\n".join(names) + "\n")
        for want in ("New chat", "Settings", "Quit Chuk Chat"):
            check(want in names, f"menu has '{want}'")
        check(any(n in ("Hide window", "Show window") for n in names), "menu has Show/Hide window")

        check("Hide window" in names, "'Hide window' present while the window is shown")
        if "Hide window" in names:
            click_menu_item(pid, "Hide window")
            check(wait_for(lambda: not window_on_screen(pid), 5), "'Hide window' hides the window")
            shown = use("Show window", shot="2_menu_window_hidden")
            check(shown is True, "label switches to 'Show window'")
            if shown:
                check(wait_for(lambda: window_on_screen(pid), 5), "'Show window' shows the window")
        else:
            close_menu(pid)

        quit_ok = use("Quit Chuk Chat")
        check(quit_ok is True, "'Quit Chuk Chat' present")
        if quit_ok:
            try:
                app.wait(timeout=10)
                check(True, "'Quit' ends the app")
            except subprocess.TimeoutExpired:
                check(False, "'Quit' ends the app")
    finally:
        if app.poll() is None:
            app.kill()
            app.wait()
        log.close()
        # A crash leaves an .ips report; keep it next to the screenshots.
        reports = os.path.expanduser("~/Library/Logs/DiagnosticReports")
        if os.path.isdir(reports):
            for name in os.listdir(reports):
                if "chuk" in name.lower():
                    shutil.copy(os.path.join(reports, name), out_dir)
                    print(f"     crash report: {name}", flush=True)
    return failures


if __name__ == "__main__":
    fails = main()
    print(f"\n{'ALL PASSED' if not fails else f'{len(fails)} FAILED'}")
    sys.exit(1 if fails else 0)
