"""The words of episode 22, shared by make_assets.py (ciphertext) and episode.py (screen)."""
WS_NAME = "Tax"                                   # the workspace (custom avatar: work, teal)
WS_COLOR = "#14B8A6"                              # Workspace.kWorkspaceColors[7], set as avatarColor
MEMORY_OLD = "- Lives in Hamburg\n- Works as a designer"
MEMORY_NEW = "- Self-employed since 2024"
MEMORY = MEMORY_OLD + "\n" + MEMORY_NEW
PROMPT = "which costs can I deduct?"
ANSWER = [
    "You are self-employed since 2024, so costs you pay for your work count as business expenses.",
    "Typical ones: your laptop, software, a coworking desk, work travel and a share of your phone bill. "
    "Keep every receipt.",
]
