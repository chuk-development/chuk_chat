#!/usr/bin/python3
"""End-to-end test of the Linux tray menu, headless.

Starts the release bundle on its own Xvfb display and its own session D-Bus,
with a minimal StatusNotifierWatcher that reads the item's Menu path at the
moment of registration and never again. That is how dwl and other simple
wlroots bars behave, and it is the case that broke the right-click menu:
an item that registers before its menu is set announces "/NO_DBUSMENU".

Then it checks, through the real dbusmenu interface a tray host uses:
  1. Menu path at registration is the exported menu, not /NO_DBUSMENU
  2. the layout has the expected entries (New chat, Settings, Quit, ...)
  3. libdbusmenu-gtk3 (what dwl, xfce4-panel, waybar draw with) builds it
  4. "Hide window" unmaps the window, "Show window" maps it again
  5. "Quit" ends the process

    scripts/tray_menu_e2e.py [BUNDLE_DIR]      (default build/linux/x64/release/bundle)

Runs under a throwaway HOME, so it never touches the real login or data.
Exit code 0 = all checks passed.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SELF = os.path.abspath(__file__)


# --------------------------------------------------------------------------
# Part 1: the watcher, run inside the private bus (python3 SELF --watcher OUT)
# --------------------------------------------------------------------------
WATCHER_XML = """
<node>
  <interface name="org.kde.StatusNotifierWatcher">
    <method name="RegisterStatusNotifierItem"><arg type="s" direction="in"/></method>
    <method name="RegisterStatusNotifierHost"><arg type="s" direction="in"/></method>
    <property name="RegisteredStatusNotifierItems" type="as" access="read"/>
    <property name="IsStatusNotifierHostRegistered" type="b" access="read"/>
    <property name="ProtocolVersion" type="i" access="read"/>
    <signal name="StatusNotifierItemRegistered"><arg type="s"/></signal>
  </interface>
</node>
"""


def run_watcher(out_path):
    from gi.repository import Gio, GLib

    items = []
    node = Gio.DBusNodeInfo.new_for_xml(WATCHER_XML)

    def on_call(conn, sender, path, iface, method, params, inv):
        if method == "RegisterStatusNotifierItem":
            service = params.unpack()[0]
            bus_name, obj = (sender, service) if service.startswith("/") else (service, "/StatusNotifierItem")
            items.append(bus_name + obj)
            inv.return_value(None)
            # Read Menu once, right now, like dwl's createitem() does.
            reply = conn.call_sync(bus_name, obj, "org.freedesktop.DBus.Properties", "Get",
                                   GLib.Variant("(ss)", ("org.kde.StatusNotifierItem", "Menu")),
                                   GLib.VariantType("(v)"), Gio.DBusCallFlags.NONE, 2000, None)
            menu = reply.unpack()[0]
            with open(out_path, "w") as f:
                json.dump({"bus": bus_name, "obj": obj, "menu_at_register": menu}, f)
        else:
            inv.return_value(None)

    def on_get(conn, sender, path, iface, prop):
        return {
            "RegisteredStatusNotifierItems": GLib.Variant("as", items),
            "IsStatusNotifierHostRegistered": GLib.Variant("b", True),
            "ProtocolVersion": GLib.Variant("i", 0),
        }[prop]

    def on_bus(conn, name):
        conn.register_object("/StatusNotifierWatcher", node.interfaces[0], on_call, on_get, None)

    Gio.bus_own_name(Gio.BusType.SESSION, "org.kde.StatusNotifierWatcher",
                     Gio.BusNameOwnerFlags.NONE, on_bus, None, None)
    GLib.MainLoop().run()


# --------------------------------------------------------------------------
# Part 2: the checks, run inside the private bus (python3 SELF --checks ...)
# --------------------------------------------------------------------------
def busctl_json(*args):
    out = subprocess.run(["busctl", "--user", "--json=short", *args],
                         capture_output=True, text=True, timeout=10)
    if out.returncode != 0:
        raise RuntimeError(out.stderr.strip())
    return json.loads(out.stdout)


def layout(bus, menu_path):
    data = busctl_json("call", bus, menu_path, "com.canonical.dbusmenu",
                       "GetLayout", "iias", "0", "--", "-1", "0")["data"]
    rows = []
    for child in data[1][2]:
        item_id, props, _ = child["data"]
        rows.append({
            "id": item_id,
            "label": props.get("label", {}).get("data", ""),
            "separator": props.get("type", {}).get("data") == "separator",
            "enabled": props.get("enabled", {}).get("data", True),
        })
    return rows


def click(bus, menu_path, item_id):
    subprocess.run(["busctl", "--user", "call", bus, menu_path, "com.canonical.dbusmenu",
                    "Event", "isvu", str(item_id), "clicked", "s", "", "0"],
                   check=True, timeout=10)


def window_mapped(pid):
    ids = subprocess.run(["xdotool", "search", "--pid", str(pid)],
                         capture_output=True, text=True).stdout.split()
    for wid in ids:
        info = subprocess.run(["xwininfo", "-id", wid], capture_output=True, text=True).stdout
        if "IsViewable" in info and "Width: 1\n" not in info:
            return True
    return False


def wait_for(pred, timeout, step=0.25):
    end = time.time() + timeout
    while time.time() < end:
        if pred():
            return True
        time.sleep(step)
    return False


def run_checks(bundle, reg_path, home):
    failures = []

    def check(ok, what):
        print(("PASS " if ok else "FAIL ") + what, flush=True)
        if not ok:
            failures.append(what)

    env = dict(os.environ, HOME=home, XDG_DATA_HOME=f"{home}/.local/share",
               XDG_CONFIG_HOME=f"{home}/.config", XDG_CACHE_HOME=f"{home}/.cache",
               GDK_BACKEND="x11", CHUK_MULTI_INSTANCE="1")
    env.pop("WAYLAND_DISPLAY", None)
    log = open(os.path.join(home, "app.log"), "w")
    app = subprocess.Popen([os.path.join(bundle, "chuk_chat")], env=env,
                           stdout=log, stderr=subprocess.STDOUT)
    try:
        # The app starts the tray about 6 s after launch on Linux.
        registered = wait_for(lambda: os.path.exists(reg_path) and os.path.getsize(reg_path) > 0, 40)
        check(registered, "tray item registered with the watcher")
        if not registered:
            return failures
        reg = json.load(open(reg_path))
        bus, menu_path = reg["bus"], reg["menu_at_register"]
        check(menu_path not in ("/NO_DBUSMENU", "/"),
              f"Menu path at registration is exported ({menu_path})")
        if menu_path in ("/NO_DBUSMENU", "/"):
            return failures

        # The first build may be the pre-start menu; let the rebuild settle.
        time.sleep(1.5)
        rows = layout(bus, menu_path)
        labels = [r["label"] for r in rows if not r["separator"]]
        print("     menu:", " | ".join(labels), flush=True)
        for want in ("New chat", "Settings", "Quit Chuk Chat"):
            check(want in labels, f"menu has '{want}'")
        check(any(l in ("Hide window", "Show window") for l in labels), "menu has Show/Hide window")

        probe = subprocess.run([sys.executable, os.path.join(ROOT, "scripts", "tray_menu_e2e.py"),
                                "--gtk-probe", bus, menu_path],
                               capture_output=True, text=True, timeout=20)
        check(probe.returncode == 0, f"libdbusmenu-gtk3 builds the menu ({probe.stdout.strip()})")

        check(wait_for(lambda: window_mapped(app.pid), 15), "window is shown at start")

        def item(label):
            for r in layout(bus, menu_path):
                if r["label"] == label:
                    return r["id"]
            return None

        hide = item("Hide window")
        check(hide is not None, "'Hide window' present while the window is shown")
        if hide is not None:
            click(bus, menu_path, hide)
            check(wait_for(lambda: not window_mapped(app.pid), 5), "'Hide window' hides the window")
            found = []
            wait_for(lambda: found.append(item("Show window")) or found[-1] is not None, 5)
            show = found[-1] if found else None
            check(show is not None, "label switches to 'Show window'")
            if show is not None:
                click(bus, menu_path, show)
                check(wait_for(lambda: window_mapped(app.pid), 5), "'Show window' shows the window")

        quit_id = item("Quit Chuk Chat")
        if quit_id is not None:
            click(bus, menu_path, quit_id)
            try:
                app.wait(timeout=8)
                check(True, "'Quit' ends the app")
            except subprocess.TimeoutExpired:
                check(False, "'Quit' ends the app")
    finally:
        if app.poll() is None:
            app.kill()
            app.wait()
    return failures


def gtk_probe(bus, path):
    import gi
    gi.require_version("Gtk", "3.0")
    gi.require_version("DbusmenuGtk3", "0.4")
    from gi.repository import DbusmenuGtk3, GLib, Gtk
    menu = DbusmenuGtk3.Menu.new(bus, path)
    res = {"n": 0}

    def tick():
        kids = [c for c in menu.get_children() if c.get_visible()]
        if kids:
            res["n"] = len(kids)
            Gtk.main_quit()
            return False
        return True
    GLib.timeout_add(100, tick)
    GLib.timeout_add(5000, Gtk.main_quit)
    Gtk.main()
    print(f"{res['n']} entries")
    sys.exit(0 if res["n"] else 1)


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "--watcher":
        return run_watcher(sys.argv[2])
    if len(sys.argv) >= 4 and sys.argv[1] == "--gtk-probe":
        return gtk_probe(sys.argv[2], sys.argv[3])
    if len(sys.argv) >= 5 and sys.argv[1] == "--checks":
        bundle, reg, home = sys.argv[2:5]
        watcher = subprocess.Popen([sys.executable, SELF, "--watcher", reg])
        time.sleep(0.8)
        try:
            failures = run_checks(bundle, reg, home)
        finally:
            watcher.kill()
        print(f"\n{'ALL PASSED' if not failures else f'{len(failures)} FAILED'}")
        sys.exit(1 if failures else 0)

    bundle = os.path.abspath(sys.argv[1] if len(sys.argv) > 1
                             else os.path.join(ROOT, "build/linux/x64/release/bundle"))
    if not os.path.exists(os.path.join(bundle, "chuk_chat")):
        sys.exit(f"no bundle at {bundle}")
    os.makedirs(os.path.join(ROOT, "_scratch"), exist_ok=True)
    work = tempfile.mkdtemp(prefix="tray-e2e-", dir=os.path.join(ROOT, "_scratch"))
    home = os.path.join(work, "home")
    os.makedirs(home)
    reg = os.path.join(work, "registered.json")
    # xvfb-run gives a display, dbus-run-session a private session bus:
    # the test never shows up in the real panel.
    cmd = ["xvfb-run", "-a", "-s", "-screen 0 1440x900x24",
           "dbus-run-session", "--", sys.executable, SELF, "--checks", bundle, reg, home]
    rc = subprocess.call(cmd)
    if rc != 0:
        print(f"kept for inspection: {work} (app log: {home}/app.log)")
        sys.exit(rc)
    if os.environ.get("TRAY_E2E_KEEP") != "1":
        shutil.rmtree(work, ignore_errors=True)
    sys.exit(0)


if __name__ == "__main__":
    main()
