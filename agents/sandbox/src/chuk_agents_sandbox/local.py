"""LocalEnvironment: run commands in a subprocess on the host itself."""

from __future__ import annotations

import logging
import os
import shutil
import signal
import subprocess
import tempfile
import threading
import time

from collections.abc import Mapping, Sequence

from . import bwrap as _bwrap
from .base import DEFAULT_MAX_OUTPUT_CHARS, BaseEnvironment, PolicyProvider
from .bwrap_keeper import BwrapKeeper, FifoChannel
from .child_env import child_env
from .policy import SandboxPolicy
from .result import ProcessResult
from .shell_channel import ChannelError, ChannelTimeout, channel_enabled, decode_text

logger = logging.getLogger("agents.sandbox.local")

#: SIGTERM first, then SIGKILL after this many seconds (research item 36).
KILL_GRACE_S = 3.0

#: After the bwrap keeper failed to start: one-shot commands for this long.
KEEPER_RETRY_S = 60.0

#: The answer when ``bwrap`` was asked for and cannot run (CHAT-290): the
#: command is refused, never run without the fence.
FENCE_MISSING = (
    "this computer cannot fence commands: AGENTS_LOCAL_ISOLATION=bwrap is set, "
    "but bubblewrap is missing or cannot create namespaces here. The command "
    "did not run. Install bubblewrap (and allow it user namespaces), or set "
    "AGENTS_LOCAL_ISOLATION=auto to run commands without the fence."
)


class LocalEnvironment(BaseEnvironment):
    """A ``BaseEnvironment`` backed by ``bash -c`` on the local machine.

    A private workspace directory and snapshot file are created under a temp
    root and removed on :meth:`cleanup`.

    Of the agent permissions (docs/WIRE_CONTRACT.md, "Agent permissions") only
    ``secrets_env`` can be enforced here: a host process has the host's sudo,
    network and file access, and no flag of ours takes them away. The docker
    backend enforces the rest. With ``isolation="bwrap"`` (see
    :mod:`.bwrap`) ``network`` and ``workspace_mount`` hold too.

    A command never inherits the host's environment as a whole (bead B9): it
    gets the allowlist of :func:`.child_env.child_env`, plus the secrets the
    user granted for it. ``sandbox_fallback`` marks an environment the host
    picked because ``--sandbox auto`` found no docker (bead B10).

    Under bwrap (CHAT-290) a command never sees the host's state: the home
    directory, the state home and the config are hidden (see :mod:`.bwrap`).
    ``home_dir`` is the agent's own persistent home, mounted writable at
    ``$HOME`` (default: a directory in this environment's temp root, gone
    with it). All commands run in ONE long-lived bwrap
    (:mod:`.bwrap_keeper`), so background jobs and the tmux terminal outlive
    the call that started them. ``bwrap`` asked for and not usable: every
    command is refused (:data:`FENCE_MISSING`), never run bare.
    """

    def __init__(
        self,
        *,
        workdir: str | None = None,
        max_output_chars: int = DEFAULT_MAX_OUTPUT_CHARS,
        policy: SandboxPolicy | None = None,
        policy_provider: PolicyProvider | None = None,
        isolation: str | None = None,
        sandbox_fallback: bool = False,
        home_dir: str | None = None,
        hidden_paths: Sequence[str] | None = None,
    ) -> None:
        self._root = tempfile.mkdtemp(prefix="agents-local-")
        self._sandbox_fallback = bool(sandbox_fallback)
        self._isolation = _bwrap.resolve_isolation(isolation)
        self._bwrap = _bwrap.bwrap_binary() if _bwrap.wants_bwrap(self._isolation) else None
        # ``bwrap`` asked for by name and not usable: refuse, never run bare
        # (CHAT-290). ``auto`` keeps the old fallback.
        self._fence_missing = self._bwrap is None and self._isolation == _bwrap.ISOLATION_BWRAP
        self._private_tmp = os.path.join(self._root, "tmp")
        self._home = os.path.abspath(os.environ.get("HOME") or os.path.expanduser("~"))
        self._agent_home: str | None = None
        self._hidden = list(hidden_paths) if hidden_paths is not None else None
        if self._bwrap:
            os.makedirs(self._private_tmp, mode=0o700, exist_ok=True)
            agent_home = home_dir or os.path.join(self._root, "home")
            os.makedirs(agent_home, mode=0o700, exist_ok=True)
            self._agent_home = os.path.abspath(agent_home)
        self._owns_workdir = workdir is None
        work = workdir if workdir is not None else os.path.join(self._root, "workspace")
        os.makedirs(work, exist_ok=True)
        self._workspace = work
        # The agent's own tmux server (bead B9): with the default socket a
        # ``terminal`` session would join the USER's tmux server and inherit
        # its environment (every token the user exported in that shell).
        # Keyed on the workspace, so a host restart finds its sessions again.
        # Under bwrap it is the private /tmp: the host's temp directory is
        # not visible there (the cloud box keeps it under the hidden home).
        self._tmux_dir = "/tmp" if self._bwrap else _tmux_dir_for(work)
        # The long-lived bwrap (CHAT-290) and the channels in flight.
        self._keeper: BwrapKeeper | None = None
        self._keeper_lock = threading.Lock()
        self._keeper_retry_at = 0.0
        self._keeper_off = not channel_enabled()
        self._inflight: dict[FifoChannel, bool] = {}
        snapshot = os.path.join(self._root, "session.snap")
        # The process this environment is blocked on, so ``cancel`` (§7.1) can
        # kill it from the thread that pressed Stop.
        self._proc: subprocess.Popen | None = None
        self._proc_lock = threading.Lock()
        super().__init__(
            snapshot_path=snapshot,
            initial_cwd=work,
            max_output_chars=max_output_chars,
            policy=policy,
            policy_provider=policy_provider,
        )

    @property
    def workspace(self) -> str:
        """The directory this environment works in.

        Named like :attr:`DockerEnvironment.workspace` on purpose: a caller that
        asks an environment where its files live must not have to know which
        backend it is holding.
        """
        return self._workspace

    @property
    def sandbox_fallback(self) -> bool:
        """True when this environment stands in for a docker box that the
        host could not start (``--sandbox auto`` without a daemon)."""
        return self._sandbox_fallback

    @property
    def isolated(self) -> bool:
        """True when commands run inside bwrap."""
        return self._bwrap is not None

    @property
    def kind(self) -> str:
        """``local-bwrap`` or ``local``: the key of
        :func:`~.policy.enforced_permissions`."""
        return "local-bwrap" if self._bwrap else "local"

    @property
    def agent_home(self) -> str | None:
        """The host directory mounted as the agent's ``$HOME`` under bwrap."""
        return self._agent_home

    def _child_env(self, extra: Mapping[str, str] | None) -> dict[str, str]:
        fixed = {"TMUX_TMPDIR": self._tmux_dir}
        if self._bwrap:
            # The host's TMPDIR may be hidden (the cloud box: ~/.tmp); the
            # private /tmp is the agent's. Installs go to the agent's home.
            fixed["TMPDIR"] = "/tmp"
            fixed["HOME"] = self._home
            base = child_env(None)
            fixed.update(_bwrap.agent_home_env(self._home, base.get("PATH")))
        return child_env(extra, extra=fixed)

    def _bwrap_argv(self, argv: list[str], policy: SandboxPolicy) -> list[str]:
        assert self._bwrap is not None
        return _bwrap.wrap_argv(
            argv,
            binary=self._bwrap,
            workspace=self._workspace,
            session_dir=self._root,
            private_tmp=self._private_tmp,
            read_only_workspace=policy.read_only_workspace,
            network=policy.network,
            hidden=self._hidden,
            home=self._home,
            agent_home=self._agent_home,
        )

    def _argv(
        self, cmd: str, *, login: bool, policy: SandboxPolicy | None = None
    ) -> list[str]:
        argv = ["bash"]
        if login:
            argv.append("-l")
        argv += ["-c", cmd]
        if self._bwrap is None:
            return argv
        # ``policy`` is the widened policy of one escalated call, passed down
        # for that call only (security review C1); everyone else gets the
        # environment's own policy.
        return self._bwrap_argv(argv, policy or self.effective_policy)

    # ------------------------------------------------------------------ #
    # The long-lived bwrap (CHAT-290)
    # ------------------------------------------------------------------ #
    @staticmethod
    def _keeper_key(policy: SandboxPolicy) -> tuple[bool, bool]:
        return (bool(policy.network), bool(policy.read_only_workspace))

    def _ensure_keeper(self) -> BwrapKeeper | None:
        """The keeper for the environment's own policy, started when there is
        none. ``None``: run one-shot (no bwrap, channel off, start failed)."""
        if self._bwrap is None or self._keeper_off or not self._root:
            return None
        policy = self.effective_policy
        key = self._keeper_key(policy)
        with self._keeper_lock:
            keeper = self._keeper
            if keeper is not None and keeper.alive and keeper.key == key:
                return keeper
            if keeper is not None:
                if keeper.alive and keeper.busy:
                    # A command of the old policy still runs in it.
                    return None
                # Another policy (or a dead keeper): a new namespace. The
                # base class changes a policy only between runs.
                keeper.close()
                self._keeper = None
            if time.monotonic() < self._keeper_retry_at:
                return None
            prefix = self._bwrap_argv([], policy)  # ends with "--"
            keeper = BwrapKeeper(
                prefix,
                env=self._child_env(None),
                fifo_dir=os.path.join(self._root, "ch"),
                setup=_bwrap.AGENT_HOME_SETUP,
                key=key,
            )
            try:
                keeper.start()
            except ChannelError as exc:
                logger.warning(
                    "bwrap keeper did not start (%s); commands run one bwrap each, "
                    "background jobs end with their call", exc,
                )
                self._keeper_retry_at = time.monotonic() + KEEPER_RETRY_S
                return None
            self._keeper = keeper
            return keeper

    def _run_in_keeper(
        self,
        cmd: str,
        *,
        login: bool,
        timeout: int,
        env: Mapping[str, str] | None,
    ) -> ProcessResult | None:
        """Run one command in the keeper's namespace. ``None``: the caller
        runs it one-shot (no keeper, or every channel busy)."""
        keeper = self._ensure_keeper()
        if keeper is None:
            return None
        channel = keeper.acquire()
        if channel is None:
            return None
        with self._proc_lock:
            self._inflight[channel] = False
        try:
            try:
                rc, out, err = channel.run(cmd, login=login, timeout=timeout, env=env)
            except ChannelTimeout:
                keeper.kill_group(channel.child_pid)
                try:
                    _, out, err = channel.run_reply(grace=KILL_GRACE_S + 10.0)
                except (ChannelError, ChannelTimeout):
                    keeper.drop(channel)
                    out, err = b"", b""
                return ProcessResult(decode_text(out), decode_text(err), -9, timed_out=True)
            except ChannelError as exc:
                keeper.drop(channel)
                with self._proc_lock:
                    cancelled = self._inflight.get(channel, False)
                if cancelled:
                    return ProcessResult("", "", -9)
                return ProcessResult("", f"sandbox channel failed: {exc}", 255)
            with self._proc_lock:
                cancelled = self._inflight.get(channel, False)
            return ProcessResult(decode_text(out), decode_text(err), -9 if cancelled else rc)
        finally:
            with self._proc_lock:
                self._inflight.pop(channel, None)
            channel.release()

    def init_session(self) -> None:
        """Seed the snapshot from a login shell, minus every credential the
        profile exported (bead B9)."""
        if self._session_initialized:
            return
        import shlex

        from .child_env import SCRUB_SNIPPET

        snap = shlex.quote(self._snapshot_path)
        seed = (
            f"{SCRUB_SNIPPET}; {{ declare -px; declare -f; alias; }} > {snap} 2>/dev/null; true"
        )
        self._run_bash(seed, login=True, timeout=60)
        self._session_initialized = True

    def _run_bash(
        self,
        cmd: str,
        *,
        login: bool = False,
        timeout: int = 120,
        stdin: str | None = None,
        env: Mapping[str, str] | None = None,
        policy: SandboxPolicy | None = None,
    ) -> ProcessResult:
        if self._fence_missing:
            reason = _bwrap.probe_error()
            detail = f"\nbwrap said: {reason}" if reason else ""
            return ProcessResult("", FENCE_MISSING + detail, 126)
        # The environment's own policy runs in the long-lived bwrap; an
        # escalated call (``policy`` given) gets a one-shot bwrap with the
        # widened limits, which end with it.
        if policy is None and stdin is None:
            fast = self._run_in_keeper(cmd, login=login, timeout=timeout, env=env)
            if fast is not None:
                return fast
        argv = self._argv(cmd, login=login, policy=policy)
        # start_new_session puts the child in its own process group so a timeout
        # can kill the whole tree, not just the top bash.
        proc = subprocess.Popen(
            argv,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            stdin=subprocess.PIPE,
            text=True,
            start_new_session=True,
            # An allowlist of the host environment, plus the per-command
            # extras (secrets) for THIS child and nowhere else (bead B9).
            env=self._child_env(env),
        )
        with self._proc_lock:
            self._proc = proc
        try:
            out, err = proc.communicate(input=stdin, timeout=timeout)
            return ProcessResult(out, err, proc.returncode)
        except subprocess.TimeoutExpired:
            self._kill_group(proc)
            out, err = proc.communicate()
            return ProcessResult(out, err, -9, timed_out=True)
        finally:
            with self._proc_lock:
                if self._proc is proc:
                    self._proc = None

    def cancel(self) -> None:
        """Kill the process group of the command in flight (§7.1).

        The group, not the process: ``start_new_session`` put the command in its
        own process group precisely so a stop reaches the whole tree it spawned,
        the way the timeout path does. ``communicate`` in :meth:`_run_bash` then
        returns whatever the command had already written, with exit code -9.
        """
        with self._proc_lock:
            proc = self._proc
            channels = list(self._inflight)
            for channel in channels:
                self._inflight[channel] = True
        keeper = self._keeper
        for channel in channels:
            # A pid of the keeper's namespace: the keeper signals its group.
            if keeper is not None:
                keeper.kill_group(channel.child_pid)
        if proc is not None and proc.poll() is None:
            # Off the caller's thread: the grace period must not hold up Stop.
            threading.Thread(
                target=self._kill_group, args=(proc,), name="agents-local-kill", daemon=True
            ).start()

    @staticmethod
    def _kill_group(proc: subprocess.Popen, grace: float | None = None) -> None:
        """SIGTERM the process group, SIGKILL it after ``grace`` seconds
        (default :data:`KILL_GRACE_S`). A program gets the chance to clean up
        (a temp file, a lock, a child server); one that ignores TERM still
        dies. The group, not the process: ``start_new_session`` made the
        command the leader of its own group."""
        wait = KILL_GRACE_S if grace is None else grace
        pgid = proc.pid  # start_new_session: the group id is the leader's pid
        try:
            os.killpg(pgid, signal.SIGTERM)
        except (ProcessLookupError, PermissionError):
            proc.kill()
            return
        try:
            proc.wait(timeout=wait)
        except subprocess.TimeoutExpired:
            pass
        # Whatever is left of the group (a child that ignored TERM) dies now.
        try:
            os.killpg(pgid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
        if proc.poll() is None:
            proc.kill()

    def cleanup(self) -> None:
        with self._keeper_lock:
            keeper, self._keeper = self._keeper, None
        if keeper is not None:
            # Ends the namespace and every job in it, like removing the box.
            keeper.close()
        if self._root and os.path.isdir(self._root):
            shutil.rmtree(self._root, ignore_errors=True)
        self._root = ""


def _tmux_dir_for(workspace: str) -> str:
    """A private ``TMUX_TMPDIR`` per workspace: ``<tmp>/agents-tmux-<uid>-<digest>``,
    mode 0700. tmux puts its ``tmux-<uid>/default`` socket below it."""
    import hashlib

    digest = hashlib.sha256(os.path.abspath(workspace).encode()).hexdigest()[:12]
    uid = getattr(os, "getuid", lambda: 0)()
    path = os.path.join(tempfile.gettempdir(), f"agents-tmux-{uid}-{digest}")
    os.makedirs(path, mode=0o700, exist_ok=True)
    return path
