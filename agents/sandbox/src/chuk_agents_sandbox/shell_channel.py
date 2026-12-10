"""A persistent exec channel into one sandbox container (CHAT-238).

Every command used to be its own ``docker exec`` (a CLI process plus a new
exec session in the daemon, ~70 ms) after two ``docker ps`` lookups (~40 ms).
This module keeps ONE ``docker exec -i`` open per environment. Inside it a
small bash loop (:data:`SERVER`) reads one request at a time from stdin and
runs it exactly as the one-shot path did: ``bash -c <script>`` as a fresh
child process, with the same user, the same fixed environment, stdin from
``/dev/null``. Only the transport changes, not what runs:

* **No state lives in the loop.** Each command is still a new ``bash -c``
  child; shell state travels through the snapshot file as before. The loop
  keeps no variables of a command (it unsets them after each one).
* **Secrets** (the per-command ``env``) travel over the pipe, are exported in
  a subshell that ``exec``s the command, and are unset in the loop at once.
  They never appear on a command line, in a file or in the snapshot.
* **The command line is the same.** The child is ``bash -c <script>``, so the
  ``pkill -f <snapshot>`` of a stop or a timeout finds it as before. The loop
  itself never carries the snapshot path on its command line.
* **Output** goes to two files in the container's ``/tmp`` (mode 0600) and is
  sent back length-prefixed, so a command that leaves a background process
  behind cannot hold the reply open.

Wire format, client -> loop (all lengths in bytes)::

    <login 0|1> <n_env> <script_len>\\n
    n_env x ( <name>\\n<value_len>\\n<value bytes> )
    <script bytes>

loop -> client::

    __AGENTS_CH_PID__ <pid>\\n           (the command's process group)
    __AGENTS_CH__ <rc> <stdout_len> <stderr_len>\\n<stdout bytes><stderr bytes>

The script comes last, so ``head -c`` may read it in blocks: nothing else
is in the pipe until the reply has gone out.
"""

from __future__ import annotations

import os
import select
import subprocess
import threading
import time
from collections.abc import Mapping, Sequence

#: First line the loop prints once it is ready, and the reply prefix.
READY = b"__AGENTS_CH_READY__\n"
REPLY = b"__AGENTS_CH__ "
PID_LINE = b"__AGENTS_CH_PID__ "

#: ``AGENTS_SANDBOX_CHANNEL=0`` turns the channel off (one ``docker exec``
#: per command, as before).
CHANNEL_ENV_VAR = "AGENTS_SANDBOX_CHANNEL"

# The loop. Runs as ``bash -c SERVER`` inside the container. Protocol fds:
# 3 = requests, 4 = replies; 0/1 point at /dev/null so nothing a command does
# can write into the protocol. ``LC_ALL=C`` (not exported) makes ``read -N``
# count bytes; the child gets the original LC_ALL back.
SERVER = r"""
exec 3<&0 4>&1 </dev/null >/dev/null
__ch_lcset=${LC_ALL+1}; __ch_lc=$LC_ALL
export -n LC_ALL 2>/dev/null; LC_ALL=C
__ch_dir=${TMPDIR:-/tmp}
__ch_o="$__ch_dir/.agents-ch-$$.out"; __ch_e="$__ch_dir/.agents-ch-$$.err"; __ch_s="$__ch_dir/.agents-ch-$$.cmd"
( umask 077; : > "$__ch_o"; : > "$__ch_e"; : > "$__ch_s" ) || exit 90
trap 'rm -f "$__ch_o" "$__ch_e" "$__ch_s"' EXIT
trap '' PIPE
printf '__AGENTS_CH_READY__\n' >&4
while IFS=' ' read -r __ch_login __ch_n __ch_len <&3; do
  __ch_names=(); __ch_vals=(); __ch_i=0
  while [ "$__ch_i" -lt "$__ch_n" ]; do
    IFS= read -r __ch_k <&3 || exit 91
    IFS= read -r __ch_vl <&3 || exit 91
    __ch_v=
    if [ "$__ch_vl" -gt 0 ]; then IFS= read -r -N "$__ch_vl" __ch_v <&3 || exit 91; fi
    __ch_names+=("$__ch_k"); __ch_vals+=("$__ch_v")
    __ch_i=$((__ch_i+1))
  done
  unset -v __ch_v
  # Small scripts straight off the pipe (no helper process); a big one in
  # blocks through a file, since ``read -N`` reads a pipe byte by byte.
  __ch_script=
  if [ "$__ch_len" -gt 65536 ]; then
    head -c "$__ch_len" <&3 > "$__ch_s" || exit 92
    IFS= read -r -d '' __ch_script < "$__ch_s"
    : > "$__ch_s"
  elif [ "$__ch_len" -gt 0 ]; then
    IFS= read -r -N "$__ch_len" __ch_script <&3 || exit 92
  fi
  # ``set -m``: the command runs as the leader of its own process group, so
  # a stop or a timeout can signal the whole tree it started (the client
  # learns the pid from the PID line), and it does not get SIGINT/SIGQUIT
  # ignored the way a background job without job control would.
  set -m
  (
    trap - PIPE
    if [ -n "$__ch_lcset" ]; then export LC_ALL="$__ch_lc"; else unset LC_ALL; fi
    __ch_i=0
    while [ "$__ch_i" -lt "${#__ch_names[@]}" ]; do
      export "${__ch_names[$__ch_i]}=${__ch_vals[$__ch_i]}"
      __ch_i=$((__ch_i+1))
    done
    unset -v __ch_names __ch_vals __ch_i
    exec 3<&- 4>&-
    if [ "$__ch_login" = 1 ]; then
      exec bash -l -c "$__ch_script" </dev/null >"$__ch_o" 2>"$__ch_e"
    else
      exec bash -c "$__ch_script" </dev/null >"$__ch_o" 2>"$__ch_e"
    fi
  ) &
  __ch_pid=$!
  set +m
  printf '__AGENTS_CH_PID__ %s\n' "$__ch_pid" >&4
  wait "$__ch_pid"
  __ch_rc=$?
  unset -v __ch_pid
  unset -v __ch_names __ch_vals __ch_script
  # Text output under 1 MiB is sent from the shell itself (``read`` from a
  # regular file is buffered; in the C locale ${#v} is the byte count).
  # ``-n`` stops at the NUL delimiter or at the limit with status 0; only EOF
  # (status 1) means the whole file is in the variable. A NUL byte or a
  # bigger file goes the general way: ``stat`` for the sizes, ``cat`` for
  # the bytes.
  __ch_out=; __ch_err=; __ch_fast=1
  if [ -s "$__ch_o" ]; then
    IFS= read -r -d '' -n 1048576 __ch_out < "$__ch_o" && __ch_fast=
  fi
  if [ -n "$__ch_fast" ] && [ -s "$__ch_e" ]; then
    IFS= read -r -d '' -n 1048576 __ch_err < "$__ch_e" && __ch_fast=
  fi
  if [ -n "$__ch_fast" ]; then
    printf '__AGENTS_CH__ %s %s %s\n%s%s' "$__ch_rc" "${#__ch_out}" "${#__ch_err}" "$__ch_out" "$__ch_err" >&4
  else
    __ch_sz=$(stat -c '%s %s' "$__ch_o" "$__ch_e" 2>/dev/null) || __ch_sz="0
0"
    __ch_os=${__ch_sz%%[!0-9]*}; __ch_es=${__ch_sz##*[!0-9]}
    printf '__AGENTS_CH__ %s %s %s\n' "$__ch_rc" "$__ch_os" "$__ch_es" >&4
    if [ "$__ch_os" -gt 0 ] || [ "$__ch_es" -gt 0 ]; then cat "$__ch_o" "$__ch_e" >&4; fi
  fi
  unset -v __ch_out __ch_err
  : > "$__ch_o"; : > "$__ch_e"
done
"""


def channel_enabled() -> bool:
    """False when ``AGENTS_SANDBOX_CHANNEL`` is ``0``/``off``/``false``/``no``."""
    value = os.environ.get(CHANNEL_ENV_VAR, "").strip().lower()
    return value not in ("0", "off", "false", "no")


class ChannelError(RuntimeError):
    """The channel broke (the loop or the exec client died). The command may
    or may not have run; the caller treats it like a failed exec."""


class ChannelTimeout(RuntimeError):
    """The reply did not come within the timeout."""


class ShellChannel:
    """One long-lived exec client and the loop inside it.

    Not thread-safe by itself: one request at a time. :meth:`try_acquire`
    tells a second caller that the channel is busy, so it takes the one-shot
    path instead of waiting (a parallel job, a probe)."""

    def __init__(self, argv: Sequence[str], *, start_timeout: float = 15.0) -> None:
        self._argv = list(argv)
        #: The in-container pid (= process group) of the command in flight,
        #: ``None`` between commands.
        self.child_pid: int | None = None
        self._busy = threading.Lock()
        self._proc: subprocess.Popen | None = None
        self._buf = b""
        self._start_timeout = start_timeout

    # -- lifecycle ---------------------------------------------------------
    def start(self) -> None:
        """Start the exec client and wait for the loop's ready line. Any
        failure is a :class:`ChannelError`; the caller then runs one-shot."""
        try:
            self._proc = subprocess.Popen(
                self._argv,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                bufsize=0,
            )
            line = self._read_line(time.monotonic() + self._start_timeout)
        except Exception as exc:  # noqa: BLE001 — anything here means "no channel"
            self.close()
            raise ChannelError(f"the shell channel did not start: {exc}") from exc
        if line + b"\n" != READY:
            self.close()
            raise ChannelError("the shell channel did not start")

    @property
    def alive(self) -> bool:
        proc = self._proc
        return proc is not None and proc.poll() is None

    @property
    def pid(self) -> int | None:
        return self._proc.pid if self._proc is not None else None

    def close(self) -> None:
        """Kill the exec client. The loop inside sees EOF and ends."""
        proc, self._proc = self._proc, None
        self._buf = b""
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

    def abort(self) -> None:
        """Kill the exec client from another thread. The thread blocked in
        :meth:`run` sees the pipe close (:class:`ChannelError`) and cleans
        up; nothing else is touched here."""
        proc = self._proc
        if proc is not None:
            try:
                proc.kill()
            except (OSError, AttributeError):
                pass

    def try_acquire(self) -> bool:
        return self._busy.acquire(blocking=False)

    def release(self) -> None:
        self._busy.release()

    # -- one request -------------------------------------------------------
    def run(
        self,
        script: str,
        *,
        login: bool = False,
        timeout: float = 120.0,
        env: Mapping[str, str] | None = None,
    ) -> tuple[int, bytes, bytes]:
        """Run ``script`` as ``bash -c``; return ``(rc, stdout, stderr)``.

        Raises :class:`ChannelTimeout` past ``timeout`` and
        :class:`ChannelError` when the channel died. After either the channel
        is unusable and the caller closes it."""
        proc = self._proc
        if proc is None or proc.poll() is not None or proc.stdin is None:
            raise ChannelError("the shell channel is not running")
        body = script.encode("utf-8", "surrogateescape")
        parts = [f"{1 if login else 0} {len(env or {})} {len(body)}\n".encode()]
        for name, value in (env or {}).items():
            raw = str(value).encode("utf-8", "surrogateescape")
            parts.append(f"{name}\n{len(raw)}\n".encode() + raw)
        parts.append(body)
        deadline = time.monotonic() + max(0.001, float(timeout))
        self.child_pid = None
        payload = memoryview(b"".join(parts))
        try:
            while payload:
                written = proc.stdin.write(payload)
                payload = payload[written or 0 :]
        except (BrokenPipeError, OSError) as exc:
            raise ChannelError(str(exc)) from exc
        return self._reply(deadline)

    def run_reply(self, *, grace: float) -> tuple[int, bytes, bytes]:
        """After a :class:`ChannelTimeout`: wait up to ``grace`` seconds more
        for the reply of the request in flight (the caller killed the
        command, so the loop answers with what it wrote so far)."""
        return self._reply(time.monotonic() + grace)

    def _reply(self, deadline: float) -> tuple[int, bytes, bytes]:
        header = self._read_line(deadline)
        if header.startswith(PID_LINE):
            try:
                self.child_pid = int(header[len(PID_LINE):].decode().strip())
            except ValueError as exc:
                raise ChannelError("malformed pid line from the shell channel") from exc
            header = self._read_line(deadline)
        self.child_pid = None
        if not header.startswith(REPLY):
            raise ChannelError("unexpected reply from the shell channel")
        try:
            rc_s, out_s, err_s = header[len(REPLY):].decode().split()
            rc, out_n, err_n = int(rc_s), int(out_s), int(err_s)
        except ValueError as exc:
            raise ChannelError("malformed reply from the shell channel") from exc
        data = self._read_exact(out_n + err_n, deadline)
        return rc, data[:out_n], data[out_n:]

    # -- reading -----------------------------------------------------------
    def _fill(self, deadline: float) -> None:
        proc = self._proc
        if proc is None or proc.stdout is None:
            raise ChannelError("the shell channel is not running")
        fd = proc.stdout.fileno()
        left = deadline - time.monotonic()
        if left <= 0:
            raise ChannelTimeout()
        ready, _, _ = select.select([fd], [], [], left)
        if not ready:
            raise ChannelTimeout()
        chunk = os.read(fd, 1 << 16)
        if not chunk:
            raise ChannelError("the shell channel closed")
        self._buf += chunk

    def _read_line(self, deadline: float) -> bytes:
        while b"\n" not in self._buf:
            self._fill(deadline)
        line, _, self._buf = self._buf.partition(b"\n")
        return line

    def _read_exact(self, n: int, deadline: float) -> bytes:
        while len(self._buf) < n:
            self._fill(deadline)
        data, self._buf = self._buf[:n], self._buf[n:]
        return data


def decode_text(data: bytes) -> str:
    """Bytes as the one-shot path's ``text=True`` gave them: UTF-8 with
    universal newlines (``\\r\\n`` and ``\\r`` become ``\\n``)."""
    text = data.decode("utf-8", "replace")
    if "\r" in text:
        text = text.replace("\r\n", "\n").replace("\r", "\n")
    return text
