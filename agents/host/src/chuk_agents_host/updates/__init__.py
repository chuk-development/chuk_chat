"""Signed automatic updates of the Agents host (CHAT-263).

docs/agents/HOST_UPDATES.md is the runbook. The parts:

- :mod:`.release` — the release format: manifest, signature, file hashes,
  the deterministic tarball. Standard library plus ``cryptography`` only, so
  the owner's scripts load it by path without the host package.
- :mod:`.keys` — the two pinned public keys (owner + offline backup).
- :mod:`.source` — where releases come from (GitHub Release assets).
- :mod:`.installer` — the A/B layout: ``releases/<version>/``, the atomic
  ``current`` symlink, trial, commit and rollback.
- :mod:`.service` — the background service in the host: check, idle gate,
  switch, restart, health check after the restart, report.

Nothing in here imports the host itself.
"""
