# The owner's Agents hosts

The owner's account has two hosts. Both are paired and are peers (CHAT-177).

| Host | Where | Kind | Role for MCP sign-ins |
|------|-------|------|-----------------------|
| `cowork-host` | an LXC on the owner's home server, `ssh agents-host` | pc | follower: asks the keeper for tokens |
| Cloud box | the owner's cloud box | cloud | keeper: holds and renews all sign-ins |

## The LXC `agents-host` (since 2026-12-23, CHAT-428)

The host ran on the owner's desktop PC until 2026-12-23. It was moved into
its own LXC so that the PC is free.

- Debian 13, unprivileged, `nesting=1,keyctl=1`, 8 cores, 16 GB RAM, 80 GB
  root on an internal SSD. Starts at boot. Docker runs inside the LXC.
- User `user` (uid 1000, sudo without password, groups sudo and docker),
  linger on. The service is the systemd user unit `agents-manager`, docker
  mode, image `agents-browser:latest`.
- Code: `~/.local/share/chuk-agents/src`, a git checkout made by
  `scripts/agents-bootstrap.sh --no-connect --docker --no-runtime`. To move it
  to a new commit: `git -C ~/.local/share/chuk-agents/src pull`, rerun
  `scripts/install.sh --docker --no-runtime` from there if dependencies
  changed, then `systemctl --user restart agents-manager`.
- State: `~/.local/share/chuk-agents`, copied 1:1 from the PC (pairing,
  device key and agents included), so the app sees the same host.
- The images were copied from the PC with `docker save | ssh agents-host
  docker load`. To rebuild them there, run `scripts/install.sh --docker`.

On the PC the unit `agents-manager` is disabled and stopped. Never start it
again: two processes with the same device key fight over one relay seat.
The old state directory on the PC stays as a backup until it is removed by
hand.

## Checks

- `ssh agents-host '~/.local/bin/agents-host status'` and `... doctor`.
- `ssh agents-host 'journalctl --user -u agents-manager -f | grep "mcp "'`.
- After a code change restart the unit: `agents-host status` reads files,
  not the running process, so it cannot show stale code.
