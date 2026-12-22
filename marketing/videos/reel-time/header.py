"""The real GTK header bar the Linux app puts on its window (GNOME).

linux/runner/my_application.cc: gtk_header_bar_new, title "Chuk Chat",
show_close_button. Same widget, same calls, drawn off screen at any scale.
Run under Xvfb with GDK_SCALE set:  header.py <width> <out.png>
"""
import sys
import cairo
import gi
gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk

width, out = int(sys.argv[1]), sys.argv[2]
state = sys.argv[3] if len(sys.argv) > 3 else "idle"
s = Gtk.Settings.get_default()
s.set_property("gtk-application-prefer-dark-theme", True)
s.set_property("gtk-theme-name", "Adwaita")
s.set_property("gtk-icon-theme-name", "Adwaita")
s.set_property("gtk-font-name", "Cantarell 11")
s.set_property("gtk-decoration-layout", ":close")
w = Gtk.Window()
bar = Gtk.HeaderBar(title="Chuk Chat", show_close_button=True)
w.set_titlebar(bar)
w.set_title("Chuk Chat")
w.set_default_size(width, 200)
w.show_all()
def buttons(x):
    if isinstance(x, Gtk.Button):
        yield x
    if isinstance(x, Gtk.Container):
        kids = []
        x.forall(kids.append)
        for k in kids:
            yield from buttons(k)
F = Gtk.StateFlags
def shoot():
    if state != "idle" and not shoot.done:
        for b in buttons(bar):
            b.set_state_flags(F.PRELIGHT | (F.ACTIVE if state == "press" else F.NORMAL), False)
        shoot.done = True
        return True  # let the theme's transition finish
    k = w.get_scale_factor()
    a = bar.get_allocation()
    im = cairo.ImageSurface(cairo.FORMAT_ARGB32, a.width * k, a.height * k)
    im.set_device_scale(k, k)
    bar.draw(cairo.Context(im))
    im.write_to_png(out)
    def walk(x):
        if isinstance(x, Gtk.Button):
            b = x.get_allocation()
            print("BUTTON", b.x - a.x, b.y - a.y, b.width, b.height, "scale", k, "bar", a.width, a.height)
        if isinstance(x, Gtk.Container):
            x.forall(walk)
    walk(bar)
    Gtk.main_quit()
shoot.done = False
GLib.timeout_add(700, shoot)
Gtk.main()
