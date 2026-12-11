"""Episode 15 pieces: the library composer with several typed runs in one field.

composer_multi() is chukvid.ui.composer() (chat_ui_desktop.dart _buildSearchBar) with the
one typed span split into n runs ({pid}-q0 .. -q{n-1}), so the same field can be typed,
selected and cleared again and again. Nothing about the look changes.
Select all (Ctrl+A) shows Flutter's default selection colour: no textSelectionTheme in
lib/theme, so Material 3 uses colorScheme.primary at 40 % opacity (primary = accent #D97757).
"""
from chukvid import ui

CSS = """
.a-q { display: none; color: var(--fg); }
"""


def composer_multi(pid, width, left, top, n):
    html = ui.composer(pid, width, left, top=top)
    old = f'<span id="{pid}-typed" class="a-typed" style="display:none"></span>'
    assert old in html, "chukvid.ui.composer changed its typed span"
    runs = "".join(f'<span id="{pid}-q{i}" class="a-typed a-q"></span>' for i in range(n))
    return html.replace(old, runs)
