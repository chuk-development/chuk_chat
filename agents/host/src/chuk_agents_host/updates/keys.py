"""The public keys a host trusts for its own updates (CHAT-263).

Two keys, both must be real: the owner's signing key (on his PC, encrypted
with a passphrase) and the offline backup key (on a USB stick, used only to
sign a release that rotates the owner key). A release counts when either of
them signed it. docs/agents/HOST_UPDATES.md, "Keys".

The values below are PLACEHOLDERS until the owner runs
``scripts/chuk-release-keygen`` twice and pastes the two printed lines here.
While any placeholder is in place, the host refuses every update and says
so in its log. There is no environment variable and no file that adds a
key: a key reaches a host only inside a release signed by a key it already
trusts.
"""

from __future__ import annotations

import base64

from .release import ReleaseError

PLACEHOLDER_PREFIX = "PLACEHOLDER"

#: ``(name, base64 of the raw 32-byte Ed25519 public key)``.
PINNED_PUBLIC_KEYS: tuple[tuple[str, str], ...] = (
    ("owner", "PLACEHOLDER-run-scripts/chuk-release-keygen-owner"),
    ("backup", "PLACEHOLDER-run-scripts/chuk-release-keygen-backup"),
)


class PlaceholderKeysError(ReleaseError):
    """The pinned keys are not set yet: no update is possible."""


def decode_public_key(text: str) -> bytes:
    try:
        raw = base64.b64decode(text, validate=True)
    except Exception:  # noqa: BLE001
        raise ReleaseError("a pinned public key is not base64") from None
    if len(raw) != 32:
        raise ReleaseError("a pinned public key is not 32 bytes")
    return raw


def pinned_keys(entries: tuple[tuple[str, str], ...] = PINNED_PUBLIC_KEYS) -> list[bytes]:
    """The raw keys. Raises :class:`PlaceholderKeysError` while a placeholder
    is in place, and :class:`ReleaseError` for anything else that is not two
    distinct valid keys."""
    if any(value.startswith(PLACEHOLDER_PREFIX) for _name, value in entries):
        raise PlaceholderKeysError(
            "the release signing keys are placeholders (updates/keys.py): "
            "this host refuses every update until the owner pins his keys"
        )
    keys = [decode_public_key(value) for _name, value in entries]
    if len(keys) != 2 or len(set(keys)) != 2:
        raise ReleaseError("exactly two distinct pinned keys are needed")
    return keys
