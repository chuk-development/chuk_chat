"""One long-lived bwrap per local environment (CHAT-290).

A one-shot bwrap (``--unshare-pid --die-with-parent``) ends every process a
command leaves behind when the command ends: a background job
(``run_command(background=true)``), an adopted foreground job, the tmux
server of the ``terminal`` tools. In the docker box they live as long as the
container. This module gives the local backend the same lifetime:

* :class:`BwrapKeeper` starts ONE bwrap per environment that runs a small
  bash loop (:data:`KEEPER`). Its PID, IPC and mount namespaces stay while
  the keeper lives, so whatever a command starts in the background keeps
  running after the command returned, and ``kill -0 <pid>`` of a later
  command finds it (one PID namespace for every command).
* Commands do not run in the keeper itself. On request the keeper starts a
  shell channel loop (:data:`.shell_channel.SERVER`, the CHAT-238 loop of
  the docker backend) inside the namespace, wired to two FIFOs in the
  session directory. :class:`FifoChannel` is the host end. There may be
  several (parallel calls), all in the same namespace.
* A stop or a timeout asks the keeper to signal the command's process group
  (``K <pgid>``): the host cannot signal a pid of another PID namespace.

The keeper ends with the environment (``cleanup``), with a changed policy
(another network or workspace mount needs another bwrap) and with the host
process (``--die-with-parent``). Then every job of the namespace ends too: a
host restart ends native background jobs, unlike a docker box.
"""

from __future__ import annotations

import logging
import os
import secrets
import select
import subprocess
import threading
import time
from collections.abc import Mapping, Sequence

from .shell_channel import SERVER, ChannelError, ChannelTimeout, ShellChannel

logger = logging.getLogger("agents.sandbox.bwrap")

READY = b"__AGENTS_KEEPER_READY__"

#: The most channel loops one keeper runs at a time. A call beyond that
#: runs one-shot (its background processes then end with it).
MAX_CHANNELS = 8

#: Seconds between SIGTERM and SIGKILL of a stopped command's group.
KILL_GRACE_S = 3

# The keeper. ``bash -c KEEPER agents-keeper <server> <fifo dir> <setup>``.
# fd 3 = requests from the host, fd 4 = the ready line. Requests, one line:
#   S <id>     start a channel loop on <dir>/<id>.in and <dir>/<id>.out
#   K <pgid>   SIGTERM the process group, SIGKILL it a few seconds later
KEEPER = r"""
exec 3<&0 4>&1 </dev/null >/dev/null
__k_srv=$1; __k_dir=$2
if [ -n "$3" ]; then ( exec 3<&- 4>&-; bash -c "$3" ) </dev/null >/dev/null 2>&1; fi
printf '__AGENTS_KEEPER_READY__\n' >&4
exec 4>&-
while IFS=' ' read -r __k_op __k_arg <&3; do
  case "$__k_op" in
  S)
    case "$__k_arg" in ''|*[!A-Za-z0-9]*) continue;; esac
    ( exec 3<&-; exec bash -c "$__k_srv" < "$__k_dir/$__k_arg.in" > "$__k_dir/$__k_arg.out" ) &
    ;;
  K)
    case "$__k_arg" in ''|*[!0-9]*) continue;; esac
    kill -TERM -- "-$__k_arg" 2>/dev/null
    ( exec 3<&-; sleep __GRACE__; kill -KILL -- "-$__k_arg" 2>/dev/null ) </dev/null >/dev/null 2>&1 &
    ;;
  esac
done
""".replace("__GRACE__", str(KILL_GRACE_S))


class _FifoProc:
    """The two FIFO ends of one channel, shaped like the ``Popen`` that
    :class:`ShellChannel` expects (``stdin``, ``stdout``, ``poll``, ``kill``,
    ``wait``)."""

    def __init__(self, in_fd: int, out_fd: int, keeper: "BwrapKeeper") -> None:
        self.stdin = os.fdopen(in_fd, "wb", buffering=0)
        self.stdout = os.fdopen(out_fd, "rb", buffering=0)
        self.pid: int | None = None
        self._keeper = keeper
        self._closed = False

    def poll(self) -> int | None:
        if self._closed or not self._keeper.alive:
            return 1
        return None

    def kill(self) -> None:
        self._closed = True
        for stream in (self.stdin, self.stdout):
            try:
                stream.close()
            except OSError:
                pass

    def wait(self, timeout: float | None = None) -> int:
        del timeout
        return 0


class FifoChannel(ShellChannel):
    """A :class:`ShellChannel` whose loop runs inside the keeper's namespace.
    Same protocol, same reply; only the transport is two FIFOs."""

    def __init__(self, keeper: "BwrapKeeper", *, start_timeout: float = 15.0) -> None:
        super().__init__([], start_timeout=start_timeout)
        self._keeper = keeper
        self.channel_id = "c" + secrets.token_hex(8)

    def start(self) -> None:
        base = os.path.join(self._keeper.fifo_dir, self.channel_id)
        in_path, out_path = base + ".in", base + ".out"
        in_fd = out_fd = -1
        try:
            os.mkfifo(in_path, 0o600)
            os.mkfifo(out_path, 0o600)
            # O_RDWR: never blocks, and the loop's ``< in`` open completes at
            # once. The loop then blocks on ``> out`` until this reader opens.
            in_fd = os.open(in_path, os.O_RDWR | os.O_CLOEXEC)
            out_fd = os.open(out_path, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
            self._keeper.send(f"S {self.channel_id}")
            self._proc = _FifoProc(in_fd, out_fd, self._keeper)  # type: ignore[assignment]
            in_fd = out_fd = -1
            line = self._read_line(time.monotonic() + self._start_timeout)
        except Exception as exc:  # noqa: BLE001 — anything here means "no channel"
            for fd in (in_fd, out_fd):
                if fd >= 0:
                    os.close(fd)
            self.close()
            raise ChannelError(f"the bwrap channel did not start: {exc}") from exc
        finally:
            # Both ends are open (or it failed): the names go, so no command
            # can open another channel's pipe.
            for path in (in_path, out_path):
                try:
                    os.unlink(path)
                except OSError:
                    pass
        if line + b"\n" != b"__AGENTS_CH_READY__\n":
            self.close()
            raise ChannelError("the bwrap channel did not start")

    def abort(self) -> None:  # pragma: no cover - the keeper's K is used instead
        pgid = self.child_pid
        if pgid:
            self._keeper.kill_group(pgid)


class BwrapKeeper:
    """The long-lived bwrap of one environment and its channel loops."""

    def __init__(
        self,
        argv_prefix: Sequence[str],
        *,
        env: Mapping[str, str],
        fifo_dir: str,
        setup: str = "",
        key: object = None,
        start_timeout: float = 30.0,
    ) -> None:
        #: ``wrap_argv(...)`` up to and including ``--``.
        self._argv_prefix = list(argv_prefix)
        self._env = dict(env)
        self.fifo_dir = fifo_dir
        self._setup = setup
        #: What the namespace was built for (network, workspace mount).
        self.key = key
        self._start_timeout = start_timeout
        self._proc: subprocess.Popen | None = None
        self._send_lock = threading.Lock()
        self._pool_lock = threading.Lock()
        self._channels: list[FifoChannel] = []

    # -- lifecycle ---------------------------------------------------------
    def start(self) -> None:
        os.makedirs(self.fifo_dir, mode=0o700, exist_ok=True)
        os.chmod(self.fifo_dir, 0o700)
        argv = [*self._argv_prefix, "bash", "-c", KEEPER, "agents-keeper",
                SERVER, self.fifo_dir, self._setup]
        try:
            proc = subprocess.Popen(
                argv,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                bufsize=0,
                env=self._env,
                start_new_session=True,
            )
            self._proc = proc
            fd = proc.stdout.fileno()  # type: ignore[union-attr]
            deadline = time.monotonic() + self._start_timeout
            buf = b""
            while b"\n" not in buf:
                left = deadline - time.monotonic()
                if left <= 0:
                    raise ChannelTimeout()
                ready, _, _ = select.select([fd], [], [], left)
                if not ready:
                    raise ChannelTimeout()
                chunk = os.read(fd, 4096)
                if not chunk:
                    raise ChannelError("the keeper ended")
                buf += chunk
            if buf.split(b"\n", 1)[0] != READY:
                raise ChannelError("unexpected keeper output")
        except Exception as exc:  # noqa: BLE001 — anything here means "no keeper"
            self.close()
            raise ChannelError(f"the bwrap keeper did not start: {exc}") from exc

    @property
    def alive(self) -> bool:
        proc = self._proc
        return proc is not None and proc.poll() is None

    @property
    def pid(self) -> int | None:
        return self._proc.pid if self._proc is not None else None

    def close(self) -> None:
        """End the keeper and with it the namespace and every process in it."""
        with self._pool_lock:
            channels, self._channels = self._channels, []
        for channel in channels:
            channel.close()
        proc, self._proc = self._proc, None
        if proc is None:
            return
        try:
            stdin = getattr(proc, "stdin", None)
            if stdin is not None:
                stdin.close()
        except OSError:
            pass
        try:
            if proc.poll() is None:
                proc.kill()
            proc.wait(timeout=5)
        except (subprocess.TimeoutExpired, OSError, AttributeError):
            pass
        stdout = getattr(proc, "stdout", None)
        if stdout is not None:
            try:
                stdout.close()
            except OSError:
                pass

    # -- requests ----------------------------------------------------------
    def send(self, line: str) -> None:
        proc = self._proc
        if proc is None or proc.stdin is None or proc.poll() is not None:
            raise ChannelError("the bwrap keeper is not running")
        with self._send_lock:
            try:
                proc.stdin.write((line + "\n").encode())
            except (BrokenPipeError, OSError, ValueError) as exc:
                raise ChannelError(str(exc)) from exc

    def kill_group(self, pgid: int | None) -> bool:
        """SIGTERM the process group ``pgid`` of the namespace, SIGKILL it
        after :data:`KILL_GRACE_S`. False when the keeper is gone."""
        if not pgid or pgid <= 1:
            return False
        try:
            self.send(f"K {int(pgid)}")
        except ChannelError:
            return False
        return True

    def acquire(self) -> FifoChannel | None:
        """A free channel loop, held for the caller (``release`` it), or
        ``None`` when the keeper is gone or all :data:`MAX_CHANNELS` are busy."""
        if not self.alive:
            return None
        with self._pool_lock:
            self._channels = [c for c in self._channels if c.alive]
            for channel in self._channels:
                if channel.try_acquire():
                    return channel
            if len(self._channels) >= MAX_CHANNELS:
                return None
            channel = FifoChannel(self)
            self._channels.append(channel)
            channel.try_acquire()
        try:
            channel.start()
        except ChannelError as exc:
            logger.info("bwrap channel did not start: %s", exc)
            self.drop(channel)
            channel.release()
            return None
        return channel

    def drop(self, channel: FifoChannel) -> None:
        channel.close()
        with self._pool_lock:
            if channel in self._channels:
                self._channels.remove(channel)

    @property
    def busy(self) -> bool:
        """True while a channel runs a command."""
        with self._pool_lock:
            channels = list(self._channels)
        for channel in channels:
            if channel.try_acquire():
                channel.release()
            else:
                return True
        return False
