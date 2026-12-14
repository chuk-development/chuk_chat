#!/usr/bin/env python3
"""Standalone desktop overlay study. No capture, audio or input injection."""

import math
from pathlib import Path
import time

import cairo
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Gdk, GdkPixbuf, GLib, Gtk, Pango, PangoCairo  # noqa: E402

display = Gdk.Display.get_default()
if not display:
    raise SystemExit("Open this demo in a desktop session.")
wayland = "Wayland" in type(display).__name__
if wayland:
    gi.require_version("GtkLayerShell", "0.1")
    from gi.repository import GtkLayerShell as Layer

    if not Layer.is_supported():
        raise SystemExit("This compositor does not support wlr-layer-shell.")


class Surface(Gtk.Window):
    def __init__(self, width, height):
        super().__init__(title="Chuk Overlay")
        self.set_decorated(False)
        self.set_resizable(False)
        self.set_size_request(width, height)
        self.set_accept_focus(False)
        self.set_skip_taskbar_hint(True)
        self.set_skip_pager_hint(True)
        self.set_app_paintable(True)
        visual = self.get_screen().get_rgba_visual()
        if visual:
            self.set_visual(visual)
        if wayland:
            Layer.init_for_window(self)
            Layer.set_namespace(self, "chuk-overlay")
            Layer.set_layer(self, Layer.Layer.OVERLAY)
            Layer.set_anchor(self, Layer.Edge.TOP, True)
            Layer.set_keyboard_mode(self, Layer.KeyboardMode.NONE)
        else:
            self.set_type_hint(Gdk.WindowTypeHint.NOTIFICATION)
            self.set_keep_above(True)
            self.stick()
        self.connect("draw", self.paint)

    def place(self, dx, dy):
        if wayland:
            if Layer.get_anchor(self, Layer.Edge.LEFT):
                monitor = Layer.get_monitor(self)
                x = (monitor.get_geometry().width - self.get_size_request().width) // 2
                Layer.set_margin(self, Layer.Edge.LEFT, x + dx)
            Layer.set_margin(self, Layer.Edge.TOP, dy)
        else:
            area = (
                display.get_primary_monitor() or display.get_monitor(0)
            ).get_workarea()
            self.move(
                area.x + (area.width - self.get_size_request().width) // 2 + dx,
                area.y + dy,
            )

    def paint(self, _, cr):
        cr.set_operator(cairo.OPERATOR_CLEAR)
        cr.paint()
        cr.set_operator(cairo.OPERATOR_OVER)
        self.render(cr)
        return True

    def shape(self, region, interactive):
        self.input_shape_combine_region(region if interactive else cairo.Region())
        if not self.get_screen().is_composited():
            self.shape_combine_region(region)


class Pointer(Surface):
    def __init__(self):
        super().__init__(36, 40)
        if wayland:
            Layer.set_anchor(self, Layer.Edge.LEFT, True)
        self.icon = GdkPixbuf.Pixbuf.new_from_file(
            str(Path(__file__).with_name("cursor.svg"))
        )
        self.realize()
        # A visual cursor must never intercept clicks, even on X11 without compositing.
        pixels = self.icon.get_pixels()
        region = cairo.Region()
        for y in range(40):
            for x in range(36):
                if pixels[y * self.icon.get_rowstride() + 4 * x + 3] > 128:
                    region.union(cairo.RectangleInt(x, y, 1, 1))
        self.shape(region, False)

    def render(self, cr):
        Gdk.cairo_set_source_pixbuf(cr, self.icon, 0, 0)
        cr.paint()


def pill(cr, x, y, width, height):
    r = height / 2
    cr.new_sub_path()
    cr.arc(x + width - r, y + r, r, -math.pi / 2, math.pi / 2)
    cr.arc(x + r, y + r, r, math.pi / 2, 1.5 * math.pi)
    cr.close_path()


class Assistant(Surface):
    labels = ("Bereit", "Höre zu …", "Zeige auf das Ziel", "Fertig")

    def __init__(self):
        super().__init__(260, 116)
        self.pointer = Pointer()
        self.place(0, 16)
        self.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)
        self.connect("button-press-event", self.click)
        self.connect("destroy", Gtk.main_quit)
        self.realize()
        self.timer = None
        self.change(0)

    def change(self, state):
        if state and self.timer is None:
            self.timer = GLib.timeout_add(33, self.tick)
        self.state = state
        self.start = time.monotonic()
        self.label = self.create_pango_layout(self.labels[state])
        self.label.set_font_description(Pango.FontDescription("Sans Medium 11"))
        self.width = self.label.get_pixel_size()[0] + 55
        self.left = (260 - self.width) // 2
        self.stop = self.left + self.width - 18
        region = cairo.Region()
        for cx, cy, radius, span in [
            (130, 36, 31, 0),
            (self.left + 18, 87, 18, self.width - 36),
        ]:
            for y in range(-radius, radius):
                dx = round(math.sqrt(radius**2 - (y + 0.5) ** 2))
                region.union(cairo.RectangleInt(cx - dx, cy + y, span + 2 * dx, 1))
        self.shape(region, True)
        if state == 2 and wayland:
            Layer.set_monitor(
                self.pointer, display.get_monitor_at_window(self.get_window())
            )
        if state != 2:
            self.pointer.hide()
        self.queue_draw()

    def click(self, _, event):
        if event.button == 3:
            self.destroy()
        elif event.button == 1:
            if math.hypot(event.x - self.stop, event.y - 87) <= 15:
                if self.state == 0:
                    self.destroy()
                else:
                    self.change(0)
            else:
                self.change(1 if self.state in (0, 3) else self.state + 1)
        return True

    def tick(self):
        t = time.monotonic() - self.start
        if self.state == 1 and t >= 2:
            self.change(2)
        elif self.state == 2:
            if t >= 4:
                self.change(3)
            else:
                p = (1 - math.cos(math.pi * min(t / 3, 1))) / 2
                self.pointer.place(
                    round(180 * math.sin(2 * math.pi * p)), round(140 + 240 * p)
                )
                self.pointer.show()
        elif self.state == 3 and t >= 2:
            self.change(0)
        if not self.state:
            self.timer = None
            return False
        if self.state in (1, 2):
            self.queue_draw()
        return True

    def render(self, cr):
        t = time.monotonic() - self.start if self.state in (1, 2) else 0
        cr.save()
        cr.translate(130, 36)
        cr.rotate(t * 0.6)
        for i in range(6):
            cr.rotate(math.pi / 3)
            gradient = cairo.RadialGradient(0, -20, 1, 0, -14, 16)
            gradient.add_color_stop_rgba(0, 0.94, 1, 1, 0.98)
            gradient.add_color_stop_rgba(0.55, 0.33, 0.85, 1, 0.88)
            gradient.add_color_stop_rgba(1, 0.08, 0.42, 0.94, 0.68)
            cr.set_source(gradient)
            cr.arc(0, -14, 14 + 2 * math.sin(5 * t + i), 0, math.tau)
            cr.fill()
        cr.restore()
        core = cairo.RadialGradient(132, 40, 1, 130, 36, 23)
        core.add_color_stop_rgba(0, 0.01, 0.22, 0.71, 1)
        core.add_color_stop_rgba(0.6, 0, 0.58, 0.92, 0.85)
        core.add_color_stop_rgba(1, 0.34, 0.94, 1, 0)
        cr.set_source(core)
        cr.arc(130, 36, 23, 0, math.tau)
        cr.fill()
        pill(cr, self.left, 69, self.width, 36)
        cr.set_source_rgba(0.96, 0.97, 0.99, 0.95)
        cr.fill_preserve()
        cr.set_source_rgba(0.09, 0.11, 0.16, 0.22)
        cr.set_line_width(1)
        cr.stroke()
        cr.set_source_rgb(0.06, 0.07, 0.09)
        cr.move_to(self.left + 14, 87 - self.label.get_pixel_size()[1] / 2)
        PangoCairo.show_layout(cr, self.label)
        cr.arc(self.stop, 87, 12, 0, math.tau)
        cr.fill()
        cr.set_source_rgb(1, 1, 1)
        if self.state:
            cr.rectangle(self.stop - 4, 83, 8, 8)
            cr.fill()
        else:
            for sign in (-1, 1):
                cr.move_to(self.stop - 4, 87 - sign * 4)
                cr.line_to(self.stop + 4, 87 + sign * 4)
            cr.set_line_width(2)
            cr.stroke()


if __name__ == "__main__":
    assistant = Assistant()
    assistant.show()
    Gtk.main()
