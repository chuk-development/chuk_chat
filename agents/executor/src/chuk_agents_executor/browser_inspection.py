"""One read-only pick in the live Chromium window of a sandbox.

The caller supplies fractions of the framebuffer. No page text, input values,
URLs, IDs or arbitrary scripts cross the inspector protocol in either direction.
"""

from __future__ import annotations

import json
from typing import Any

# browser-mcp.sh places Chromium at (0, 0), filling the work area. agents-vnc-up
# clips the framebuffer to that same area. Xvfb uses scale 1, so devicePixelRatio
# is the page zoom. The gap at the top includes the tabs and address bar.
_PICK = """() => {
  if (!['http:', 'https:'].includes(location.protocol) ||
      document.visibilityState !== 'visible') return null;
  const zoom = window.devicePixelRatio || 1;
  const border = Math.max(0, (outerWidth - innerWidth * zoom) / 2);
  const x = (X_FRACTION * outerWidth - border) / zoom;
  const y = (Y_FRACTION * outerHeight - (outerHeight - innerHeight * zoom - border)) / zoom;
  if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) return null;
  const target = document.elementFromPoint(x, y);
  const path = [];
  for (let node = target; node && node.parentElement; node = node.parentElement) {
    if (path.length >= 48) return null;
    const index = Array.prototype.indexOf.call(node.parentElement.children, node) + 1;
    if (index < 1) return null;
    path.unshift(index);
  }
  if (!path.length) return null;
  const selector = 'html' + path.map(i => ' > :nth-child(' + i + ')').join('');
  return document.querySelector(selector) === target ? {path, tag: target.localName} : null;
}"""

# A custom element name could contain anything. The position alone is exact.
_TAGS = frozenset(
    "a article aside body button canvas code div em footer form h1 h2 h3 h4 h5 h6 "
    "header i iframe img input label li main nav ol option p pre section select "
    "small span strong svg table td textarea th tr ul video".split()
)


def pick_function(x: Any, y: Any) -> str | None:
    """Only finite numbers in [0, 1) are allowed to enter the fixed script."""
    if not all(type(v) in (float, int) and 0 <= v < 1 for v in (x, y)):
        return None
    return _PICK.replace("X_FRACTION", str(x)).replace("Y_FRACTION", str(y))


def picked_selector(result: dict) -> str | None:
    """Rebuild a CSS selector from bounded indices, never page-supplied code."""
    if not result.get("ok"):
        return None
    data = result.get("content")
    if isinstance(data, str):
        # Playwright MCP follows its JSON result with a 'Ran Playwright' section.
        raw = data.split("### Result", 1)[-1].lstrip()
        try:
            data, _ = json.JSONDecoder().raw_decode(raw[:2048])
        except (ValueError, RecursionError):
            return None
    if not isinstance(data, dict):
        return None
    path = data.get("path")
    if not isinstance(path, list) or not 1 <= len(path) <= 48:
        return None
    if not all(type(i) is int and 1 <= i <= 1_000_000 for i in path):
        return None
    tag = data.get("tag")
    leaf = tag if isinstance(tag, str) and tag in _TAGS else ""
    steps = [f":nth-child({i})" for i in path]
    steps[-1] = leaf + steps[-1]
    return "html > " + " > ".join(steps)
