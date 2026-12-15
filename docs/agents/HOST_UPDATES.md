# Agents host: signed automatic updates (CHAT-263)

A host (cloud box or a user's PC) updates itself, but only to a release
that the owner signed on his PC. A push to `master`, a changed CI workflow
or a stolen GitHub token cannot reach a host: CI has no key.

Code: `agents/host/src/chuk_agents_host/updates/` (`release.py` format,
`keys.py` pinned keys, `source.py` GitHub shelf, `installer.py` A/B,
`service.py` the service in the host, `cli.py` `agents-host update`).
Tests: `agents/host/tests/test_host_updates.py`, api_server
`tests/test_cloud_box_host_release.py`.

## Release flow

1. Tag a commit on `master`: `git tag host-v1.2.0 <sha> && git push origin host-v1.2.0`.
   Versions are `MAJOR.MINOR.PATCH`, always higher than the last one.
2. CI (`.github/workflows/host-release.yml`) runs the update tests, builds
   `chuk-agents-host-1.2.0.tar.gz` (deterministic: sorted, mtime 0, modes
   644/755) and `manifest.json` (version, git sha, sha256, size, tree hash,
   min app version, capabilities) with `scripts/host_release.py`, and
   publishes them as a prerelease that is never "latest". Unsigned: no host
   takes it.
3. On the signing PC: `chuk-release sign 1.2.0 --repo ~/git/chuk_chat` (the
   INSTALLED copy, see "Signing PC"). It fetches the tag, downloads the two
   assets, checks that the manifest names this tag and its commit, that the
   tarball matches the manifest, and that the tree hash equals one rebuilt
   from the repo's own git objects. Then, against the last release signed
   on this PC (`~/.local/share/chuk-release/signed.json`): the version is
   higher, the commit descends from it (`git merge-base --is-ancestor`),
   `keys.py` is unchanged (else refused; `--rotate` only for a planned
   rotation), and `git log --stat` since then is shown with `!!!` on changes
   to the updater, any `uv.lock` or `pyproject.toml`, the build
   requirements, `install.sh`, `agents-bootstrap.sh`, the signer and the
   release workflow. A flagged change needs a typed `yes`. Only then the
   passphrase; it signs `SIGNING_CONTEXT + manifest` and uploads
   `manifest.json.sig`. The very first release needs `--first`; placeholder
   keys are refused.
4. Hosts see the signed release within 6 h (cloud boxes at once with the
   rollout below).

On a host, per check: list the shelf, take the highest `host-v*` release
with all three assets; verify the signature against a pinned key BEFORE the
manifest is parsed; refuse a version that is not strictly higher than the
running one or that failed twice; download the tarball (max 256 MB), check
sha256, size and tree hash; unpack only plain files under `agents/`,
`scripts/`, `tools/agents-extension-mcp/`; build the environment: `uv venv`,
the build backends from `agents/host/build-requirements.txt` with
`--require-hashes`, then `uv sync --frozen --inexact --no-build-isolation`
(wheels pinned by hash in the signed `uv.lock`, no unpinned build env). uv
gets a minimal environment (`UV_NO_CONFIG=1`, no index variables). Smoke
test `agents-host --help`. A release already on disk is checked against the
signed tree again before it is used.

**Version floor.** `update/state.json` keeps `max_installed`, raised when a
release commits (and at each start of a release). A host never installs at
or below `max(running, max_installed)`, so a bootstrap re-run, a
`fleet_patch --command host` or a broken `release.json` (all read as
0.0.0) cannot open the door to an old signed release with a known hole.

**Failure counts.** Only verified code that fails counts (did not start,
or failed the no-op health check): two counts and that version is never
tried again. A bad download or hash mismatch, a failed build and a relay
that does not come back after the restart are recorded but not counted, so
whoever controls the shelf or the relay cannot block a fix.
`agents-host update reset-failures` clears the counts.

GitHub requests go only over https to `api.github.com`, `github.com`,
`objects.githubusercontent.com`, `release-assets.githubusercontent.com`,
also on every redirect; the release list is capped at 2 MB. In ask mode an
"Install" is bound to the version the app showed; a newer one needs a new
OK.

## Install, health check, rollback

Layout in the state directory (`~/.local/share/chuk-agents`):
`releases/<version>/` (own `.venv`, `release.json(.sig)`, `.complete`),
`current -> releases/<v>`, `src -> current` (the launcher's old path),
`update/` (state.json, trial, previous, poke, lock). The first update moves
the bootstrap's `src/` to `releases/legacy-<time>/`.

- Only when no task is queued or running, two polls (60 s) in a row.
- The release is built next to the running one, then the host stops,
  `current` is switched atomically (symlink + rename) and the process exits
  with 75; systemd (`Restart=always`) starts the new release. Not under
  systemd (no `INVOCATION_ID`): the release waits, nothing switches.
- Trial: the new host waits for its relay connect (when paired), sends
  itself the no-op `agent_list` frame and checks that the executor runs.
  Healthy: commit, delete all but current and previous. Not healthy within
  180 s: `current` back to `update/previous`, restart, the version counts
  one failure (two = never again).
- A release that cannot even start: the launcher (`~/.local/bin/agents-host`)
  counts starts while `update/trial` exists and switches back by itself on
  the 4th. The host reports it at the next start.
- Result: `host_update_status` frame to the app, `update/state.json`
  `last_result`, `agents-host update status --json`, and the journal
  (`journalctl -u chuk-agents-host | grep update:` on a box,
  `journalctl --user -u agents-manager` on a PC).

## Policy and the app

- Cloud box (`AGENTS_HOST_KIND=cloud`): always automatic, no setting.
- User's PC: automatic when idle by default; `agents-host update policy ask`
  (or the app frame `{"type":"host_update","action":"policy","policy":"ask"}`)
  waits for "Install" in the app.
- A developer checkout (code not in `releases/` or the bootstrap's `src/`)
  never updates itself. `AGENTS_AUTO_UPDATE=0` turns it off too.
- `host_route` names the capability `host_update` and carries
  `host_release` (`version`, `git_sha`, `latest`, `update_available`,
  `policy`, `managed`, `state`). The app shows "Update for your computer
  available" on Settings > Computers (`lib/features/agents/hosts/agents_host_update_banner.dart`)
  when a newer signed release exists or the host is older than
  `kAgentsMinHostVersion`. Its button sends
  `{"type":"host_update","action":"install"}`, nothing else. The host takes
  only the action word from the frame: no version, URL, code or key.

## Cloud rollout (staged)

After signing `X.Y.Z`: `fleet_patch --command host-release --target-version X.Y.Z`
(api_server `ops/cloud_box/README.md`). One canary (an active box), then
the rest. Each box gets only `agents-host update poke` (or `update apply`
when no host runs) and pulls and verifies the release itself; the tool
waits until `update status --json` shows `X.Y.Z` committed. A rollback
stops the run. Boxes on code from before CHAT-263 need one
`fleet_patch --command host --host-ref <sha>` to a commit with this code.

## Signing PC

The signer never runs from a git checkout: agents and `git merge
origin/master` change the checkout, and a hostile push could otherwise run
code next to the key and the passphrase. `scripts/chuk-release` and
`chuk-release-keygen` run only as the installed copy in
`~/.local/opt/chuk-release/<id>/` (`current` link, commands in
`~/.local/bin/`), which loads nothing from the repo and checks its own
`SHA256SUMS` at every start. Their one dependency, `cryptography`, is
pinned with hashes in `chuk-release.lock` / `chuk-release-keygen.lock`
(`uv run --locked`, `exclude-newer`).

- First install: `scripts/chuk-release install` from the checkout. Read
  the shown files first. This is the one trust-on-first-use step.
- Update: `chuk-release self-update --from ~/git/chuk_chat`. The INSTALLED
  copy shows the diff and needs a typed `yes`. Read it all.
- A changed install (sums differ) refuses to run: delete
  `~/.local/opt/chuk-release` and install again after a review.
- Gold standard: an offline machine (or a live USB system) that holds the
  key, gets the repo by USB, runs `sign --no-upload`, and hands back only
  `manifest.json.sig`. Upload it with `gh release upload host-v<v> <file>`.

## Keys

Two Ed25519 keys, pinned in `updates/keys.py`. A release counts when
either signed it. While a placeholder is there, every host refuses every
update (log: `release signing keys are placeholders`).

- **Owner key**: `~/.config/chuk-release/owner-signing.key`, PKCS#8 PEM,
  encrypted with a passphrase (12+ characters, in the password manager,
  not on the PC). Never on GitHub, CI, dps or a box.
- **Backup key**: made straight onto a USB stick, kept offline (a second
  stick in another place is better). Used only when the owner key is lost
  or leaked.
- Optional hardware key: `--signer CMD` or `$CHUK_RELEASE_SIGNER`. The
  command gets the message on stdin and prints the base64 signature, for
  example a YubiKey 5 (firmware 5.7+, Ed25519 in PIV) behind a small
  wrapper. Its public key must be pinned like the others.

### One-time setup (owner)

0. `scripts/chuk-release install` (read the files it shows).
1. `chuk-release-keygen` (owner key, asks the passphrase twice; mode 600).
2. Mount the USB stick: `chuk-release-keygen --name backup --out /media/<stick>/chuk-release-backup.key`.
3. Paste both printed `("owner", "...")` / `("backup", "...")` lines into
   `PINNED_PUBLIC_KEYS` in `updates/keys.py`, commit, push.
4. Move hosts to that commit once (`fleet_patch --command host --host-ref
   <sha> --unsigned-migration` for boxes; a PC: run the install command
   again).
5. First release: `git tag host-v1.0.0 <sha> && git push origin host-v1.0.0`,
   wait for CI, `chuk-release sign 1.0.0 --first`. Check `keys.py` in the
   shown commit by hand: it becomes the baseline every later release is
   compared against.

### Rotation

Owner key lost or leaked: make a new owner key, put its public key and the
UNCHANGED backup key in `keys.py`, tag a release, sign it with the BACKUP
key (`chuk-release sign X.Y.Z --rotate --key /media/<stick>/chuk-release-backup.key`).
Hosts accept it (the backup is pinned) and from then on trust the new
owner key; the old one is gone from their code. Backup key lost: same, the
owner key signs a release that pins a new backup. Both lost: hosts cannot
be updated any more; re-run the install command everywhere.

## If GitHub is compromised

An attacker can delete releases, publish unsigned or wrongly signed ones,
or change CI. Hosts refuse all of it (signature, then hashes). An attacker
can replay an OLD signed release: refused, it is not newer. He can withhold
releases (freeze): hosts stay on their version. `chuk-release` rebuilds the
tree hash from the local checkout, so a changed CI build is noticed before
signing. Check `git log` of the tag yourself before you sign: the signature
says "the owner wants this code", nothing more.

## Paths that are NOT signed

- First install: `curl .../agents-bootstrap.sh | bash` takes the code (and
  so `keys.py`) from GitHub at a ref. That is trust on first use; from then
  on only signed releases.
- `fleet_patch --command host` (api_server) installs a commit unsigned. It
  is a one-time migration onto a commit with the updater and needs
  `--unsigned-migration`; afterwards only `--command host-release`.
- The ops SSH key on dps is root on every box and outside this model.
- Re-running the install command on a PC installs from GitHub again; the
  version floor in `update/state.json` survives it.

## Rollback

There is no downgrade. To undo a bad release `X.Y.Z`, tag the last good
commit again as `X.Y.(Z+1)` and sign it: a higher version with the old
code. On one host by hand: `agents-host update rollback`, then restart the
service (`sudo systemctl restart chuk-agents-host` on a box,
`systemctl --user restart agents-manager` on a PC).
