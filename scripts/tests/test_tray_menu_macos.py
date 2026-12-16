"""Regression cases for slow macOS UI automation, runnable on any host."""
import subprocess
import unittest
from unittest.mock import patch

from scripts import tray_menu_e2e_macos as tray


class TrayMenuTest(unittest.TestCase):
    def test_capture_is_bounded_and_optional(self):
        with patch.object(tray.subprocess, "run",
                          side_effect=subprocess.TimeoutExpired("screencapture", 8)) as run:
            tray.screenshot("/tmp", "menu")
        self.assertEqual(run.call_args.kwargs["timeout"], 8)

    def test_late_click_reply_does_not_close_an_open_menu(self):
        with patch.object(tray, "right_click",
                          side_effect=subprocess.TimeoutExpired("osascript", 20)) as click, \
                patch.object(tray, "menu_items", side_effect=[None, ["Quit Chuk Chat"]]), \
                patch.object(tray.time, "sleep"):
            names = tray.click_and_read_menu(7, (10, 0, 36, 24), 1)
        self.assertEqual(names, ["Quit Chuk Chat"])
        click.assert_called_once_with(28, 12)

    def test_missing_menu_is_still_a_failure(self):
        with patch.object(tray, "right_click", side_effect=tray.AXError("no event")), \
                patch.object(tray, "menu_items", return_value=None), \
                patch.object(tray.time, "monotonic", side_effect=[0, 0, 2]), \
                patch.object(tray.time, "sleep"):
            self.assertIsNone(tray.click_and_read_menu(7, (10, 0, 36, 24), 1))
