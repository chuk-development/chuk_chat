"""DockerEnvironment: one container per agent, reused across turns (§6).

Lifecycle rules, all of them driven by labels (see :mod:`.lifecycle`):

* **Reuse.** On the first command the backend looks for a container labelled
  with this ``(agent_id, task_id)``. A running one is reused as-is, a stopped
  one is started again. So the agent keeps its installed packages between
  turns, and a restarted Manager finds the same box.
* **Replace, don't corrupt.** A found container whose workspace mount or image
  no longer matches what the caller asked for is removed and rebuilt. Reusing
  it would silently give the agent the wrong files.
* **Teardown.** ``task_id == "default"`` is the agent's own session container:
  :meth:`cleanup` leaves it running so the next turn reuses it, and the orphan
  reaper is what eventually collects it. Any other ``task_id`` is task-scoped
  (a subagent, a one-off job) and :meth:`cleanup` force-removes it.
  :meth:`remove` always removes, whatever the task id.

Workspace bind mount
--------------------
``workdir`` is a **host** directory (the agent's git-versioned workspace). It is
bound to ``/workspace`` inside the container, which is also the initial cwd, so
host-side tools (the GPU ffmpeg passthrough of §9) and the agent operate on the
same bytes. ``AGENTS_UID``/``AGENTS_GID`` are passed in so the base image's
entrypoint can align its ``agents`` user with the host owner — without that,
every file the agent creates would land on the host owned by the wrong uid.

The session snapshot deliberately lives in ``/tmp``, **not** in the workspace:
the workspace is a git repo the user sees, and a churning dump of shell state
has no business being in it.
"""

from __future__ import annotations

import hashlib
import os
import secrets
import shlex
import shutil
import subprocess
import tempfile
import threading
import time
import uuid
from collections.abc import Mapping

from .base import DEFAULT_MAX_OUTPUT_CHARS, BaseEnvironment, PolicyProvider
from .lifecycle import (
    DEFAULT_TASK_ID,
    LABEL_ESCALATION,
    LABEL_IMAGE,
    LABEL_WORKSPACE,
    SESSION_LABEL,
    CliResult,
    ContainerInfo,
    DockerCli,
    DockerUnavailableError,
    build_labels,
    default_cli,
    docker_available,
    find_agent_container,
    label_args,
    remove_container,
)
from .child_env import FIXED
from .policy import (
    DEFAULT_CONTAINER_KEY,
    DEFAULT_POLICY,
    LABEL_POLICY,
    SandboxPolicy,
    hardening_run_args,
    widened_policy,
)
from .result import ProcessResult
from .shell_channel import (
    SERVER as _CHANNEL_SERVER,
    ChannelError,
    ChannelTimeout,
    ShellChannel,
    channel_enabled,
    decode_text,
)

#: SIGTERM first, then SIGKILL after this many seconds: the same grace as the
#: local backend (a stop of a command that runs over the shell channel).
KILL_GRACE_S = 3.0
#: After the shell channel failed to start, commands run one-shot (one
#: ``docker exec`` each) for this many seconds before the next try.
CHANNEL_RETRY_S = 60.0

#: The image ``install.sh`` builds (``sandbox/docker/Dockerfile``).
BASE_IMAGE = "agents-base:latest"
#: The image ``sandbox/docker/Dockerfile.browser`` builds: base + Chromium +
#: Xvfb + x11vnc + the Playwright MCP launcher. The watchable browser (§9.1)
#: exists in this image and in no other.
BROWSER_IMAGE = "agents-browser:latest"
#: Environment override, so a host can point every sandbox at its own build.
IMAGE_ENV_VAR = "AGENTS_SANDBOX_IMAGE"
#: Kept for backwards compatibility with callers importing ``DEFAULT_IMAGE``.
DEFAULT_IMAGE = BASE_IMAGE

#: The launcher the browser image installs. Its presence IS the capability:
#: a tag that says "browser" proves nothing, and a tag that does not say it can
#: still carry the launcher (bead cowork-3i5c).
BROWSER_MCP_PATH = "/usr/local/bin/agents-browser-mcp"

#: Unprivileged user with passwordless sudo in the base image. Used only when the
#: image actually has it (probed once per container).
DEFAULT_USER = "agents"

#: Bind-mount target and default cwd inside the container.
CONTAINER_WORKSPACE = "/workspace"

__all__ = [
    "BASE_IMAGE",
    "BROWSER_IMAGE",
    "BROWSER_MCP_PATH",
    "CONTAINER_WORKSPACE",
    "DEFAULT_IMAGE",
    "DEFAULT_USER",
    "DockerEnvironment",
    "DockerUnavailableError",
    "IMAGE_ENV_VAR",
    "SESSION_LABEL",
    "default_image",
    "docker_available",
    "browser_revision",
    "host_gpu_run_args",
    "image_has_browser",
    "image_present",
    "resolve_image",
]


def resolve_image(image: str | None = None) -> str:
    """Explicit image > ``AGENTS_SANDBOX_IMAGE`` > the built base image."""
    if image:
        return image
    return os.environ.get(IMAGE_ENV_VAR) or BASE_IMAGE


def image_present(image: str, cli: DockerCli | None = None) -> bool:
    """True when that image is on this machine."""
    cli = cli or default_cli()
    return cli.run("image", "inspect", image, timeout=20).ok


#: ``image -> has the browser launcher``. A probe starts a container, so it runs
#: once per image per process.
_BROWSER_PROBE: dict[str, bool] = {}


def image_has_browser(image: str, cli: DockerCli | None = None) -> bool:
    """True when that image carries :data:`BROWSER_MCP_PATH`.

    The answer is the file, not the tag. An image is probed once and the answer
    is kept, because the probe costs a container start.
    """
    cached = _BROWSER_PROBE.get(image)
    if cached is not None:
        return cached
    cli = cli or default_cli()
    probe = cli.run(
        "run", "--rm", "--entrypoint", "test", image, "-x", BROWSER_MCP_PATH,
        timeout=60,
    )
    _BROWSER_PROBE[image] = probe.ok
    return probe.ok


def forget_image_probes() -> None:
    """Drop the cached browser probes (a rebuilt image, and tests)."""
    _BROWSER_PROBE.clear()


#: ``AGENTS_SANDBOX_GPU=0`` keeps the GPU out of every browser box.
GPU_ENV_VAR = "AGENTS_SANDBOX_GPU"
#: The device node the NVIDIA driver creates on a host with an NVIDIA GPU.
NVIDIA_CTL = "/dev/nvidiactl"
#: Only the ``graphics`` capability: Vulkan and GL for the box browser, no
#: CUDA, no nvidia-smi. Less driver surface in the sandbox.
NVIDIA_GPU_ARGS = ("--gpus", "all,capabilities=graphics")


#: Image label with the revision of the browser box (launcher, VNC script,
#: what the container needs). ``Dockerfile.browser`` sets it; bump it there
#: whenever a box made from an older image must be made again.
LABEL_BROWSER_REVISION = "dev.chuk.agents.browser-revision"
#: Container label: the browser revision and the GPU decision the box was
#: created with (see :meth:`DockerEnvironment.box_key`).
LABEL_BOX = "cowork.box"
#: The GPU part of :data:`LABEL_BOX` when the GPU could not be attached and
#: the box was made without it. It counts as ``gpu=1`` when the key is
#: compared, so a host whose GPU does not attach does not make the box again
#: on every session.
GPU_FAILED = "gpu=failed"
#: The programs of an idle box (``docker top -eo pid,args``) besides the
#: container's own ``sleep infinity``: the display and live-view servers.
#: They hold no work of their own. Anything else is work in progress.
IDLE_PROGRAMS = ("Xvfb", "x11vnc")


def _idle_process(args: str) -> bool:
    if args == "sleep infinity":
        return True
    program = args.split(" ", 1)[0].rsplit("/", 1)[-1]
    return program in IDLE_PROGRAMS


#: What a container without :data:`LABEL_BOX` counts as: no browser
#: revision, no GPU. So a base-image box from before the label is kept.
DEFAULT_BOX_KEY = "browser=0;gpu=0"


def browser_revision(image: str, cli: DockerCli) -> str:
    """The image's :data:`LABEL_BROWSER_REVISION`, ``"0"`` when it has none.

    Read from the image config, so no container is started.
    """
    result = cli.run(
        "image", "inspect", "-f",
        f"{{{{index .Config.Labels {_go_label_key(LABEL_BROWSER_REVISION)}}}}}",
        image, timeout=20,
    )
    value = result.stdout.strip() if result.ok else ""
    return value if value.isdigit() else "0"


def host_gpu_run_args(image: str, cli: DockerCli) -> tuple[str, ...]:
    """``docker run`` arguments that give a browser box the host's GPU.

    With no GPU the box browser draws WebGL with SwiftShader, and
    ``UNMASKED_RENDERER_WEBGL`` then says "SwiftShader": the strongest bot
    tell left (see ``docker/browser-mcp.sh``). With the NVIDIA GPU in the
    container, Chrome reports the real card. Empty when the host has no
    NVIDIA GPU, when the daemon has no NVIDIA runtime, when the image is not
    a browser image (no :data:`LABEL_BROWSER_REVISION`; a GPU there buys
    nothing), or when ``AGENTS_SANDBOX_GPU`` is ``0``. No answer is cached:
    the checks are cheap, they run once per environment, and a cached answer
    would outlive a daemon restart or a newly installed toolkit.
    """
    if os.environ.get(GPU_ENV_VAR, "").strip().lower() in ("0", "off", "false", "no"):
        return ()
    if not os.path.exists(NVIDIA_CTL):
        return ()
    info = cli.run("info", "--format", "{{json .Runtimes}}", timeout=20)
    if not (info.ok and "nvidia" in info.stdout) or browser_revision(image, cli) == "0":
        return ()
    return NVIDIA_GPU_ARGS


def default_image(cli: DockerCli | None = None) -> str:
    """The image a host should run when the user named none.

    ``AGENTS_SANDBOX_IMAGE`` still wins. Otherwise the browser image is taken
    when it is built on this machine: it is the base image plus the watchable
    browser, so preferring it costs disk and gains the one capability the user
    asks for by name. Falls back to the base image.
    """
    override = os.environ.get(IMAGE_ENV_VAR)
    if override:
        return override
    if image_present(BROWSER_IMAGE, cli):
        return BROWSER_IMAGE
    return BASE_IMAGE


def host_timezone() -> str | None:
    """The box's IANA time zone (``Europe/Berlin``), or None if unknown.

    The box browser must use the same time zone as the user's IP. A browser
    on UTC behind a German IP is a bot signal (see ``docker/browser-mcp.sh``).
    ``AGENTS_BROWSER_TIMEZONE`` wins: a server (a VPS) often runs in UTC
    while its user lives elsewhere. Otherwise the host's own zone.
    """
    value = os.environ.get(TIMEZONE_ENV_VAR, "").strip().lstrip(":")
    if value and _valid_zone(value):
        return value
    value = os.environ.get("TZ", "").lstrip(":")
    if not value:
        try:
            with open("/etc/timezone", encoding="utf-8") as handle:
                value = handle.read().strip()
        except OSError:
            value = ""
    if not value:
        try:
            target = os.readlink("/etc/localtime")
        except OSError:
            target = ""
        if "zoneinfo/" in target:
            value = target.split("zoneinfo/", 1)[1]
    return value if _valid_zone(value) else None


def _valid_zone(value: str) -> bool:
    if not value or value.startswith("/") or ".." in value:
        return False
    return all(c.isalnum() or c in "/_+-" for c in value)


#: Time zone of the box, above the host's own (see :func:`host_timezone`).
TIMEZONE_ENV_VAR = "AGENTS_BROWSER_TIMEZONE"
#: Language of the box, above the host's ``LANG``; the same name goes into
#: the container (see :func:`host_browser_locale`).
LOCALE_ENV_VAR = "AGENTS_BROWSER_LOCALE"


def host_browser_locale() -> str:
    """The box browser's locale: ``AGENTS_BROWSER_LOCALE`` if set, else the
    host's language (``en_US.UTF-8`` -> ``en-US``)."""
    override = os.environ.get(LOCALE_ENV_VAR, "").strip().replace("_", "-")
    if override and all(c.isalnum() or c == "-" for c in override):
        return override
    for name in ("LC_ALL", "LC_MESSAGES", "LANG"):
        value = os.environ.get(name, "")
        if value:
            break
    tag = value.split(".", 1)[0].split("@", 1)[0].replace("_", "-")
    if tag in ("", "C", "POSIX") or not all(c.isalnum() or c == "-" for c in tag):
        return "en-US"
    return tag


def _slug(text: str, limit: int = 24) -> str:
    """Container-name-safe fragment of ``text``."""
    kept = [c if (c.isalnum() or c in "-_.") else "-" for c in text]
    out = "".join(kept).strip("-.") or "x"
    return out[:limit]


def _fingerprint(text: str, length: int = 8) -> str:
    """A short, stable digest of the FULL text.

    :func:`_slug` is lossy twice over: it folds every unusual character to ``-``
    and it cuts at ``limit``. Two different agent ids can therefore produce the
    same slug (``my agent`` and ``my/agent``; two ids that share a long prefix),
    and two agents that share a container name are exactly the collision this
    package must not have. The digest is appended to the name so the name is
    unique per agent id, not per slug.
    """
    return hashlib.sha256(text.encode("utf-8")).hexdigest()[:length]


class DockerEnvironment(BaseEnvironment):
    """A ``BaseEnvironment`` backed by ``docker exec`` into one agent container."""

    def __init__(
        self,
        *,
        image: str | None = None,
        agent_id: str = "default",
        task_id: str = DEFAULT_TASK_ID,
        session_id: str | None = None,
        workdir: str | None = None,
        initial_cwd: str | None = None,
        user: str | None = None,
        snapshot_path: str | None = None,
        max_output_chars: int = DEFAULT_MAX_OUTPUT_CHARS,
        extra_run_args: tuple[str, ...] = (),
        cli: DockerCli | None = None,
        owner: str | None = None,
        legacy_workspace_roots: tuple[str, ...] = (),
        policy: SandboxPolicy | None = None,
        policy_provider: PolicyProvider | None = None,
    ) -> None:
        self._image = resolve_image(image)
        self._agent_id = agent_id
        self._task_id = task_id or DEFAULT_TASK_ID
        # How long to keep retrying `docker start` while a container is still
        # mid-shutdown. Short: this is a transition, not a wait for work.
        self._start_grace_s = 10.0
        self._session_id = session_id or uuid.uuid4().hex[:12]
        self._workspace = os.path.abspath(os.path.expanduser(workdir)) if workdir else None
        self._user: str | None = user
        self._user_resolved = user is not None
        self._extra_run_args = tuple(extra_run_args)
        self._cli = cli or DockerCli()
        # The host that owns this container (``cowork.owner``). Only that
        # host's orphan reaper may remove it (bead chuk_chat-6mg).
        self._owner = owner or None
        # Workspace roots that attribute a container from before the owner
        # label to this owner (see ``owned_by``). Used only with an owner.
        self._legacy_roots = tuple(legacy_workspace_roots)
        # Browser revision + GPU decision, worked out once (see box_key).
        self._box: tuple[str, tuple[str, ...]] | None = None
        self._container: str | None = None
        self._reused = False
        # The exec client this environment is blocked on, so ``cancel`` (§7.1)
        # can kill it from the thread that pressed Stop.
        self._proc: subprocess.Popen | None = None
        self._proc_lock = threading.Lock()
        # Escalation boxes in flight (name -> docker run client), so a Stop, a
        # timeout or a cleanup can ``docker kill`` + ``docker rm -f`` them
        # (security review H4): killing only the client leaves the box running.
        self._escalations: dict[str, subprocess.Popen] = {}
        # Escalation boxes a Stop / cleanup already killed (names).
        self._cancelled: set[str] = set()
        # CHAT-238: one persistent ``docker exec -i`` per environment (see
        # :mod:`.shell_channel`). ``_channel_key`` is the container key the
        # channel's box was validated for; a changed policy re-validates.
        self._channel: ShellChannel | None = None
        self._channel_key: str | None = None
        self._channel_off = not channel_enabled()
        #: After a failed channel start: one-shot until this monotonic time.
        self._channel_retry_at = 0.0
        #: The token of the one-shot exec in flight (see ``_run_bash``).
        self._exec_token: str | None = None
        self._channel_inflight: ShellChannel | None = None
        self._channel_cancelled = False
        self._channel_open_lock = threading.Lock()

        cwd = initial_cwd or CONTAINER_WORKSPACE
        # The snapshot lives in the container's /tmp, never in the mounted
        # workspace (which is a git repo the user reads).
        snap = snapshot_path or f"/tmp/.agents-session-{self._session_id}.snap"
        super().__init__(
            snapshot_path=snap,
            initial_cwd=cwd,
            max_output_chars=max_output_chars,
            policy=policy,
            policy_provider=policy_provider,
        )

    # ------------------------------------------------------------------ #
    # Identity
    # ------------------------------------------------------------------ #
    @property
    def prompt_workspace(self) -> str | None:
        """The workspace path as the agent sees it: the mount point inside the
        container, not the host directory. The system prompt names this one;
        naming the host path (2026-12-05) made the agent `cd` into a directory
        that does not exist in the box and lose a round per attempt."""
        return CONTAINER_WORKSPACE if self._workspace else None

    @property
    def session_id(self) -> str:
        return self._session_id

    @property
    def agent_id(self) -> str:
        return self._agent_id

    @property
    def task_id(self) -> str:
        return self._task_id

    @property
    def image(self) -> str:
        return self._image

    @property
    def workspace(self) -> str | None:
        """The host directory bound into the container, if any."""
        return self._workspace

    @property
    def container_name(self) -> str:
        """Deterministic name, so the agent's box is recognisable in ``docker ps``.

        The *default* task keeps a stable name across sessions (it is the same
        box being reused); task-scoped containers carry the session id because
        several may exist for one agent at once.

        The name always ends in a digest of the whole agent id, so two agents
        can never land on one name (see :func:`_fingerprint`). Reuse is still
        decided by the labels, never by the name.
        """
        base = f"agents-{_slug(self._agent_id)}-{_fingerprint(self._agent_id)}"
        if self._task_id == DEFAULT_TASK_ID:
            return base
        return f"{base}-{_slug(self._task_id, 16)}-{self._session_id}"

    @property
    def container_id(self) -> str | None:
        """The container backing this environment, or ``None`` before first use."""
        return self._container

    @property
    def reused_container(self) -> bool:
        """True when the current container existed before this environment did."""
        return self._reused

    @property
    def is_task_scoped(self) -> bool:
        """True when ``cleanup()`` tears the container down (``task_id != default``)."""
        return self._task_id != DEFAULT_TASK_ID

    def labels(self) -> dict[str, str]:
        labels = build_labels(
            agent_id=self._agent_id,
            task_id=self._task_id,
            session_id=self._session_id,
            workspace=self._workspace,
            image=self._image,
            owner=self._owner,
        )
        # The permissions the container was created with (docs/WIRE_CONTRACT.md,
        # "Agent permissions"): the third half of the reuse guard.
        labels[LABEL_POLICY] = self.effective_policy.container_key()
        labels[LABEL_BOX] = self.box_key()
        return labels

    def _box_setup(self) -> tuple[str, tuple[str, ...]]:
        if self._box is None:
            revision = browser_revision(self._image, self._cli)
            gpu = host_gpu_run_args(self._image, self._cli) if revision != "0" else ()
            self._box = (f"browser={revision};gpu={int(bool(gpu))}", gpu)
        return self._box

    def box_key(self) -> str:
        """What the box is made with beyond image tag, workspace and policy:
        the image's browser revision and the GPU decision.

        A box from an older browser image keeps its old launcher (the
        scripts live in the container, not on the host), and a box made
        before the GPU passthrough has no GPU. Neither gets better by
        itself, so a box whose key differs is made again: on the first use
        of an environment, and only when nothing runs in it (see
        :meth:`_replace_stale`).
        """
        return self._box_setup()[0]

    def _replace_stale(self, existing: ContainerInfo) -> bool:
        """True when ``existing`` has an old box key and may be replaced now.

        Only an IDLE box is replaced. A box counts as idle when both hold:

        * no ``docker exec`` runs in it (``ExecIDs`` lists only running
          execs, measured): no command of another thread, no browser MCP
          server, no VNC bridge;
        * ``docker top`` lists no process but the idle ones
          (:data:`IDLE_PROGRAMS`): a watcher, a background job or a tmux
          server that a finished exec left behind keeps the box.

        A busy box is kept; the next new session tries again. A box that
        cannot be inspected is kept too.
        """
        labelled = (existing.labels.get(LABEL_BOX) or DEFAULT_BOX_KEY).replace(
            GPU_FAILED, "gpu=1"
        )
        if labelled == self.box_key():
            return False
        if not existing.running:
            return True
        target = existing.id or existing.name
        execs = self._cli.run("inspect", "-f", "{{len .ExecIDs}}", target, timeout=30)
        if not (execs.ok and execs.stdout.strip() == "0"):
            return False
        # `docker top` needs a PID column (measured: "Couldn't find PID
        # field" without one); the command line follows it.
        top = self._cli.run("top", target, "-eo", "pid,args", timeout=30)
        if not top.ok:
            return False
        processes = [
            parts[1].strip()
            for parts in (line.strip().split(None, 1) for line in top.stdout.splitlines()[1:])
            if len(parts) == 2
        ]
        return bool(processes) and all(_idle_process(p) for p in processes)

    # ------------------------------------------------------------------ #
    # Container lifecycle
    # ------------------------------------------------------------------ #
    def _ensure_container(self) -> str:
        # A cached ID is not proof of a live container: another host process
        # or a rebuild may have removed/replaced it since the previous command.
        # Resolve by ownership labels again before handing an ID to docker exec.
        if not self._cli.available():
            raise DockerUnavailableError(
                f"{self._cli.binary} CLI or daemon is unavailable"
            )

        existing = self._find_own_container()
        if existing is not None and not self._matches(existing):
            # Wrong workspace or wrong image: reusing it would hand the agent
            # someone else's files. Replace it.
            remove_container(existing.id or existing.name, cli=self._cli)
            existing = None
        if (
            existing is not None
            and existing.id != self._container
            and self._replace_stale(existing)
        ):
            # First use of this environment (or a new session after
            # cleanup), and the box is idle: never in the middle of a task.
            remove_container(existing.id or existing.name, cli=self._cli)
            existing = None
        if existing is not None and not existing.running:
            if not self._start_existing(existing):
                remove_container(existing.id or existing.name, cli=self._cli)
                existing = None
        if existing is not None:
            if existing.id == self._container:
                return self._container
            self._container = existing.id
            self._reused = True
            # Adopt the existing box's session id so the reaper's "live session"
            # bookkeeping keeps matching the label that is actually on it.
            adopted = existing.session_id
            if adopted:
                self._session_id = adopted
            self._resolve_user()
            return self._container

        self._container = self._create()
        self._reused = False
        self._resolve_user()
        return self._container

    def _find_own_container(self) -> ContainerInfo | None:
        """This agent's labelled container, scoped to :attr:`_owner` when set.

        A container of another host never reaches ``_matches``,
        ``_start_existing`` or ``remove_container`` (bead: find_agent_container
        matched by agent id machine-wide).
        """
        return find_agent_container(
            agent_id=self._agent_id,
            task_id=self._task_id,
            cli=self._cli,
            owner=self._owner,
            legacy_workspace_roots=self._legacy_roots,
        )

    def _start_existing(self, existing: ContainerInfo) -> bool:
        """Start a stopped container back up, tolerating a transitional state.

        ``docker stop`` returns as soon as the signal is delivered, so a
        container can still be mid-shutdown when we look. ``start`` then fails
        with "container is restarting"/"removal in progress", and the caller
        used to replace the box — silently discarding the agent's filesystem
        (an installed package, a checked-out repo, /tmp state) and handing back
        an empty one. Retry briefly instead; only a container that will not come
        back after that is genuinely broken.
        """
        deadline = time.monotonic() + self._start_grace_s
        attempt = 0
        while True:
            result = self._cli.run("start", existing.id, timeout=60)
            if result.ok:
                return True
            stderr = result.stderr.lower()
            if "no such container" in stderr:
                return False  # gone for good; a fresh one is the right answer
            if time.monotonic() >= deadline:
                return False
            attempt += 1
            time.sleep(min(0.1 * attempt, 0.5))

    def _matches(self, container: ContainerInfo) -> bool:
        """False when a found container's mount, image or permissions no
        longer fit."""
        labelled_workspace = container.labels.get(LABEL_WORKSPACE)
        if (labelled_workspace or None) != (self._workspace or None):
            return False
        # Permissions fixed at creation (sudo, network, workspace mode). A
        # container from before the label ran with every permission, so it
        # matches the default policy and is kept, not rebuilt.
        labelled_policy = container.labels.get(LABEL_POLICY) or DEFAULT_CONTAINER_KEY
        if labelled_policy != self.effective_policy.container_key():
            return False
        labelled_image = container.labels.get(LABEL_IMAGE)
        # Containers from before the image label existed are given the benefit of
        # the doubt; a mismatch is only a mismatch when we know both sides.
        return labelled_image is None or labelled_image == self._image

    def _create(self) -> str:
        policy = self.effective_policy
        argv = ["--name", self.container_name, "--workdir", self._cwd]
        if self._workspace is not None:
            os.makedirs(self._workspace, exist_ok=True)
            # ``workspace_mount: ro`` (docs/WIRE_CONTRACT.md, "Agent
            # permissions"): the agent reads its files and cannot change them.
            mode = ":ro" if policy.read_only_workspace else ""
            argv += ["-v", f"{self._workspace}:{CONTAINER_WORKSPACE}{mode}"]
            # The transcript folder is the host's record of the thread
            # (cowork-b5): mounted read-only over the workspace mount, so a
            # `run_command` inside the container cannot delete or rewrite it.
            transcript = os.path.join(self._workspace, "transcript")
            if os.path.isdir(transcript):
                argv += ["-v", f"{transcript}:{CONTAINER_WORKSPACE}/transcript:ro"]
            uid = getattr(os, "getuid", lambda: None)()
            gid = getattr(os, "getgid", lambda: None)()
            if uid is not None and gid is not None:
                # The base image's entrypoint aligns its `agents` user with these,
                # so files the agent writes land on the host owned by the user.
                argv += ["-e", f"AGENTS_UID={uid}", "-e", f"AGENTS_GID={gid}"]
        # The host's time zone and language, for the box browser (it must
        # agree with the user's IP) and for `date` in a command.
        timezone = host_timezone()
        if timezone:
            argv += ["-e", f"TZ={timezone}"]
        argv += ["-e", f"AGENTS_BROWSER_LOCALE={host_browser_locale()}"]
        # No sudo -> no-new-privileges; no network -> ``--network none``. The
        # default policy adds nothing, so a default box is created as before.
        argv += list(policy.docker_run_args())
        argv += list(hardening_run_args(policy))
        tail = [*self._extra_run_args, self._image, "sleep", "infinity"]
        gpu = list(self._box_setup()[1])

        result, name = self._run_create(["run", "-d", *label_args(self.labels()), *argv, *gpu, *tail])
        stderr = result.stderr.lower()
        gpu_error = any(word in stderr for word in ("gpu", "nvidia", "device driver"))
        if not result.ok and gpu and gpu_error and "already in use" not in stderr:
            # The GPU could not be attached (a broken toolkit, a driver
            # mismatch). A box without it still works; only WebGL is software.
            # `docker run` may have CREATED the container before the start
            # failed: remove it, or it blocks the name and stays behind.
            remove_container(name, cli=self._cli)
            key = self.box_key().replace("gpu=1", GPU_FAILED)
            self._box = (key, ())
            result, _ = self._run_create(["run", "-d", *label_args(self.labels()), *argv, *tail])
        if not result.ok:
            raise DockerUnavailableError(
                f"could not start container: {result.stderr.strip()}"
            )
        return result.stdout.strip()

    def _run_create(self, argv: list[str]) -> tuple[CliResult, str]:
        """``docker run``; returns the result and the container name used."""
        result = self._cli.run(*argv, timeout=180)
        if not result.ok and "already in use" in result.stderr.lower():
            # A name clash with a container we do not manage (or a racing peer):
            # take a unique name rather than steal or fail.
            argv[argv.index("--name") + 1] = f"{self.container_name}-{self._session_id}"
            result = self._cli.run(*argv, timeout=180)
        return result, argv[argv.index("--name") + 1]

    def _resolve_user(self) -> None:
        """Pick the exec user once: the requested one, else the image's ``agents``.

        Probing beats configuring: our base image ships the unprivileged
        passwordless-sudo user, a plain ``debian:*`` image does not, and the same
        code has to work with both.
        """
        if self._user_resolved:
            return
        self._user_resolved = True
        probe = self._cli.run(
            "exec", str(self._container), "id", "-u", DEFAULT_USER, timeout=30
        )
        if probe.ok:
            self._user = DEFAULT_USER
            return
        # No agent user in this image (a plain ``debian:*`` in development). With a
        # workspace mounted, running as root would litter the host with
        # root-owned files, so fall back to the host uid/gid. There is no sudo and
        # no passwd entry for it — which is exactly why the base image exists.
        uid = getattr(os, "getuid", lambda: None)()
        gid = getattr(os, "getgid", lambda: None)()
        if self._workspace is not None and uid is not None and gid is not None:
            self._user = f"{uid}:{gid}"
        else:
            self._user = None

    # ------------------------------------------------------------------ #
    # Command execution
    # ------------------------------------------------------------------ #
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
        # ``policy`` is accepted for the base contract and not used: the
        # container's limits are fixed at creation, so a widened call goes
        # through :meth:`run_escalated` (a separate, temporary box) instead.
        del policy
        if (
            stdin is None
            and not self._channel_off
            and time.monotonic() >= self._channel_retry_at
        ):
            fast = self._run_on_channel(cmd, login=login, timeout=timeout, env=env)
            if fast is not None:
                return fast
        container = self._ensure_container()
        argv = [self._cli.binary, "exec", "-i"]
        if self._user:
            argv += ["-u", self._user]
        # Per-command extras (the user's secrets): ``-e NAME`` with NO value
        # makes the docker client read the value from ITS OWN environment, so
        # the value never appears on a command line (`ps`, shell history, a
        # log of argv) and never touches the image or the container config.
        # The value rides in ``env=`` on the Popen below.
        for name in env or ():
            argv += ["-e", name]
        # Plain text for a model, not a terminal (bead B9). Not secret, so
        # these may ride on the command line.
        for name, value in FIXED.items():
            if name not in (env or {}):
                argv += ["-e", f"{name}={value}"]
        argv += [container, "bash"]
        if login:
            argv.append("-l")
        # A token of THIS exec on its command line (CHAT-238): a stop or a
        # timeout kills the processes that carry it, i.e. this command and
        # the shells it forked, not every shell that ever sourced the
        # snapshot (an adopted foreground job of an earlier command is a
        # forked subshell of ITS envelope and carries that one's token).
        token = f"__AGENTS_EXEC_{secrets.token_hex(8)}__"
        argv += ["-c", f": {token}\n{cmd}"]
        try:
            proc = subprocess.Popen(
                argv,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                stdin=subprocess.PIPE,
                text=True,
                env={**os.environ, **env} if env else None,
            )
        except OSError as exc:  # CLI vanished mid-session
            raise DockerUnavailableError(str(exc)) from exc
        with self._proc_lock:
            self._proc = proc
            self._exec_token = token
        try:
            out, err = proc.communicate(input=stdin, timeout=timeout)
            return ProcessResult(out, err, proc.returncode)
        except subprocess.TimeoutExpired:
            # Kill the exec client, then the in-container process tree it spawned:
            # killing only the client would leave the command running forever in a
            # container we deliberately keep alive for reuse.
            proc.kill()
            out, err = proc.communicate()
            self._kill_in_container(token)
            return ProcessResult(out, err, -9, timed_out=True)
        finally:
            with self._proc_lock:
                if self._proc is proc:
                    self._proc = None
                    self._exec_token = None

    # ------------------------------------------------------------------ #
    # Persistent exec channel (CHAT-238)
    # ------------------------------------------------------------------ #
    def _channel_argv(self, container: str) -> list[str]:
        """The one-shot exec argv, minus the per-command environment, running
        the channel loop instead of one command."""
        argv = [self._cli.binary, "exec", "-i"]
        if self._user:
            argv += ["-u", self._user]
        for name, value in FIXED.items():
            argv += ["-e", f"{name}={value}"]
        return [*argv, container, "bash", "-c", _CHANNEL_SERVER]

    def _open_channel(self) -> ShellChannel | None:
        """A live channel into a validated box, or ``None`` (then the one-shot
        path runs). Validation is the full one-shot lookup: labels, image,
        workspace, policy. It runs when there is no live channel or the
        policy key changed, so a box replaced or removed by someone else is
        never written to: its exec client ends with it and the next command
        validates again."""
        key = self.effective_policy.container_key()
        channel = self._channel
        if (
            channel is not None
            and channel.alive
            and self._channel_key == key
            and self._container is not None
        ):
            return channel
        self._close_channel()
        container = self._ensure_container()
        channel = ShellChannel(self._channel_argv(container))
        try:
            channel.start()
        except (ChannelError, ChannelTimeout, OSError):
            channel.close()
            # One-shot for a while (an image whose bash cannot run the loop,
            # a daemon hiccup), then try again.
            self._channel_retry_at = time.monotonic() + CHANNEL_RETRY_S
            return None
        self._channel = channel
        self._channel_key = key
        return channel

    def _close_channel(self) -> None:
        channel, self._channel = self._channel, None
        self._channel_key = None
        if channel is not None:
            channel.close()

    def _run_on_channel(
        self,
        cmd: str,
        *,
        login: bool,
        timeout: int,
        env: Mapping[str, str] | None,
    ) -> ProcessResult | None:
        """Run one command over the channel. ``None``: the caller takes the
        one-shot path (no channel, or another thread is using it)."""
        with self._channel_open_lock:
            channel = self._open_channel()
        if channel is None or not channel.try_acquire():
            return None
        with self._proc_lock:
            self._channel_inflight = channel
            self._channel_cancelled = False
        try:
            try:
                rc, out, err = channel.run(cmd, login=login, timeout=timeout, env=env)
            except ChannelTimeout:
                # As the one-shot path: kill the tree inside the box. The loop
                # then answers with what the command wrote so far.
                self._kill_channel_child(channel.child_pid)
                try:
                    _, out, err = channel.run_reply(grace=10.0)
                except (ChannelError, ChannelTimeout):
                    self._drop_channel(channel)
                    out, err = b"", b""
                return ProcessResult(decode_text(out), decode_text(err), -9, timed_out=True)
            except ChannelError as exc:
                self._drop_channel(channel)
                with self._proc_lock:
                    cancelled = self._channel_cancelled
                if cancelled:
                    return ProcessResult("", "", -9)
                return ProcessResult("", f"sandbox channel failed: {exc}", 255)
            with self._proc_lock:
                cancelled = self._channel_cancelled
            # A Stop kills the command like the one-shot path's killed exec
            # client did: exit code -9.
            return ProcessResult(decode_text(out), decode_text(err), -9 if cancelled else rc)
        finally:
            with self._proc_lock:
                self._channel_inflight = None
            channel.release()

    def _drop_channel(self, channel: ShellChannel) -> None:
        channel.close()
        if self._channel is channel:
            self._channel = None
            self._channel_key = None

    def end_run(self) -> None:
        """The run is over. When no run holds the box any more the channel is
        closed: each task starts with a freshly validated box and a fresh
        loop, and an idle agent holds no exec client."""
        super().end_run()
        if self.leases == 0:
            channel = self._channel
            if channel is not None and channel.try_acquire():
                try:
                    self._close_channel()
                finally:
                    channel.release()

    @property
    def kind(self) -> str:
        return "docker"

    def escalation_argv(
        self,
        cmd: str,
        grant: "tuple[str, ...] | list[str]",
        env_names: "tuple[str, ...] | list[str]" = (),
        *,
        name: str | None = None,
        cidfile: str | None = None,
    ) -> list[str]:
        """``docker run`` argv for one escalated call (docs/WIRE_CONTRACT.md,
        "Sandbox escalation"): a temporary box from the same image, with the
        same workspace bind and the WIDENED policy, removed when the command
        ends (``--rm``). The agent's own box keeps its limits; nothing of the
        grant outlives this one call. The command runs as the agent user
        (``runuser``) in the current directory. The command text rides in the
        ``AGENTS_ESCALATED_CMD`` environment variable (value from the client's
        own environment), never on the command line.

        ``name`` / ``cidfile`` give the box a handle, so a timeout, a Stop or a
        cleanup can ``docker kill`` and ``docker rm -f`` it; the session label
        lets the orphan reaper find a box a killed host left behind."""
        policy = widened_policy(self._policy or DEFAULT_POLICY, tuple(grant))
        argv = [self._cli.binary, "run", "--rm", "-i"]
        if name:
            argv += ["--name", name]
        if cidfile:
            argv += ["--cidfile", cidfile]
        argv += ["--label", f"{LABEL_ESCALATION}=1"]
        argv += ["--label", f"cowork.agent={self._agent_id}"]
        argv += ["--label", f"cowork.session={self._session_id}"]
        if self._owner:
            argv += ["--label", f"cowork.owner={self._owner}"]
        argv += ["--workdir", self._cwd]
        if self._workspace is not None:
            mode = ":ro" if policy.read_only_workspace else ""
            argv += ["-v", f"{self._workspace}:{CONTAINER_WORKSPACE}{mode}"]
            transcript = os.path.join(self._workspace, "transcript")
            if os.path.isdir(transcript):
                argv += ["-v", f"{transcript}:{CONTAINER_WORKSPACE}/transcript:ro"]
            uid = getattr(os, "getuid", lambda: None)()
            gid = getattr(os, "getgid", lambda: None)()
            if uid is not None and gid is not None:
                argv += ["-e", f"AGENTS_UID={uid}", "-e", f"AGENTS_GID={gid}"]
        timezone = host_timezone()
        if timezone:
            argv += ["-e", f"TZ={timezone}"]
        argv += list(policy.docker_run_args())
        argv += list(hardening_run_args(policy))
        for name in env_names:
            argv += ["-e", name]
        for name, value in FIXED.items():
            if name not in env_names:
                argv += ["-e", f"{name}={value}"]
        argv += ["-e", "AGENTS_ESCALATED_CMD"]
        user = self._user if self._user_resolved else DEFAULT_USER
        if user == DEFAULT_USER:
            inner = 'exec runuser -u "${AGENTS_USER:-agents}" -- bash -c "$AGENTS_ESCALATED_CMD"'
        else:
            inner = 'exec bash -c "$AGENTS_ESCALATED_CMD"'
            if user:
                argv += ["--user", user]
        argv += [*self._extra_run_args, self._image, "bash", "-c", inner]
        return argv

    def run_escalated(
        self,
        cmd: str,
        *,
        grant: "tuple[str, ...] | list[str]",
        timeout: int = 120,
        env: Mapping[str, str] | None = None,
    ) -> ProcessResult:
        """One approved command in a temporary wider box (see
        :meth:`escalation_argv`). The persistent shell state of the agent's
        own box (exports, aliases) is not carried over: the call starts from a
        login-less ``bash`` in the current directory."""
        allowed = self.effective_policy.secrets_env
        extra = {k: v for k, v in (env or {}).items() if allowed and k.isidentifier()}
        name = f"cowork-esc-{_slug(self._agent_id, 16)}-{uuid.uuid4().hex[:12]}"
        cid_dir = tempfile.mkdtemp(prefix="agents-esc-")
        cidfile = os.path.join(cid_dir, "cid")  # docker refuses an existing file
        argv = self.escalation_argv(cmd, grant, tuple(extra), name=name, cidfile=cidfile)
        child_env = {**os.environ, **extra, "AGENTS_ESCALATED_CMD": cmd}
        clean = False
        try:
            try:
                proc = subprocess.Popen(
                    argv,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    stdin=subprocess.PIPE,
                    text=True,
                    env=child_env,
                )
            except OSError as exc:
                raise DockerUnavailableError(str(exc)) from exc
            with self._proc_lock:
                self._escalations[name] = proc
            try:
                out, err = proc.communicate(timeout=timeout)
                result = ProcessResult(out, err, proc.returncode)
                # A Stop kills the client; the box may still be alive then.
                with self._proc_lock:
                    clean = name not in self._cancelled
            except subprocess.TimeoutExpired:
                proc.kill()
                out, err = proc.communicate()
                result = ProcessResult(out, err, -9, timed_out=True)
            finally:
                with self._proc_lock:
                    self._escalations.pop(name, None)
                    self._cancelled.discard(name)
        finally:
            # Always end the box: ``--rm`` covers a normal exit, but a killed
            # client (timeout, Stop) leaves it running with the widened policy.
            self._end_escalation_box(name, _read_cid(cidfile), kill=not clean)
            shutil.rmtree(cid_dir, ignore_errors=True)
        stdout, out_trunc = self._bound(result.stdout)
        stderr, err_trunc = self._bound(result.stderr)
        return ProcessResult(
            stdout=stdout,
            stderr=stderr,
            exit_code=result.exit_code,
            stdout_truncated=out_trunc,
            stderr_truncated=err_trunc,
            timed_out=result.timed_out,
        )

    def cancel(self) -> None:
        """Kill the ``docker exec`` in flight and the tree it left inside (§7.1).

        Same two-step as the timeout path, for the same reason: the container is
        kept alive for reuse, so killing only the exec client would leave the
        command running in it forever with nobody reading its output.

        An escalation box in flight is killed and removed as well: it runs with
        the widened policy, so it must not outlive the Stop.
        """
        self._kill_escalations()
        with self._proc_lock:
            proc = self._proc
            inflight = self._channel_inflight
            if inflight is not None:
                self._channel_cancelled = True
        if inflight is not None:
            # The channel stays up: the tree inside the box dies, the loop
            # reports it and the blocked run returns with exit code -9. Off
            # the caller's thread: the TERM grace must not hold up Stop.
            threading.Thread(
                target=self._stop_channel_command,
                args=(inflight,),
                name="agents-docker-kill",
                daemon=True,
            ).start()
        if proc is None or proc.poll() is not None:
            return
        with self._proc_lock:
            token = self._exec_token
        proc.kill()
        self._kill_in_container(token)

    def _kill_escalations(self) -> None:
        """``docker kill`` + ``docker rm -f`` every escalation box in flight."""
        with self._proc_lock:
            running = dict(self._escalations)
            self._cancelled.update(running)
        for name, proc in running.items():
            self._end_escalation_box(name, None, kill=True)
            if proc.poll() is None:
                proc.kill()

    def _end_escalation_box(self, name: str, cid: str | None, *, kill: bool) -> None:
        """Best effort: stop and remove one escalation box. Idempotent."""
        target = cid or name
        try:
            if kill:
                self._cli.run("kill", target, timeout=30)
            remove_container(target, cli=self._cli)
        except Exception:  # noqa: BLE001 — teardown must not raise over the result
            pass

    def _stop_channel_command(self, channel: ShellChannel) -> None:
        """A Stop of the command in flight on ``channel``: kill its process
        group; if the run is still blocked after that (a process the box user
        may not signal), end the exec client, as the one-shot path's Stop
        did, so the run returns at once."""
        self._kill_channel_child(channel.child_pid)
        deadline = time.monotonic() + 2.0
        while time.monotonic() < deadline:
            with self._proc_lock:
                if self._channel_inflight is not channel:
                    return
            time.sleep(0.02)
        channel.abort()

    def _kill_channel_child(self, pid: int | None) -> None:
        """Stop the command the channel runs now: TERM to its process group
        (the shell's traps run, a foreground job is stopped with it), KILL
        after :data:`KILL_GRACE_S`. ``kill`` is a bash builtin, so this works
        in an image without ``pkill``. Without a pid it falls back to the
        one-shot path's ``pkill``."""
        if self._container is None:
            return
        if not pid or pid <= 1:
            self._kill_in_container()
            return
        tries = max(1, int(KILL_GRACE_S * 10))
        # As the channel's user: it owns the command's processes. Root in a
        # box with sudo off has no CAP_KILL and may not signal them.
        user = ["-u", self._user] if self._user else []
        self._cli.run(
            "exec",
            *user,
            self._container,
            "bash",
            "-c",
            f"kill -TERM -- -{pid} 2>/dev/null; __i=0; "
            f"while kill -0 -- -{pid} 2>/dev/null && [ $__i -lt {tries} ]; do sleep 0.1; __i=$((__i+1)); done; "
            f"kill -KILL -- -{pid} 2>/dev/null; true",
            timeout=30,
        )

    def _kill_in_container(self, token: str | None = None) -> None:
        """Best-effort kill of the bash tree a timed-out exec left behind:
        the processes with that exec's ``token`` on their command line, or
        (no token) every shell of this session's snapshot."""
        if self._container is None:
            return
        snap = shlex.quote(token or self._snapshot_path)
        self._cli.run(
            "exec",
            self._container,
            "bash",
            "-c",
            f"pkill -9 -f {snap} 2>/dev/null; true",
            timeout=30,
        )

    # ------------------------------------------------------------------ #
    # Teardown
    # ------------------------------------------------------------------ #
    def cleanup(self) -> None:
        """Session close: remove a task-scoped container, keep the default one.

        The default container is the agent's box; keeping it is the whole point of
        label-keyed reuse. The orphan reaper collects it when no session owns it.
        """
        self._kill_escalations()
        self._close_channel()
        if self._container is None:
            return
        if self.is_task_scoped:
            self.remove()
            return
        self._container = None

    def remove(self) -> bool:
        """Force-remove the container regardless of task id. Idempotent."""
        self._close_channel()
        target = self._container
        if target is None:
            # Nothing started in this process, but a labelled box may still exist.
            found = self._find_own_container()
            if found is None:
                return False
            target = found.id or found.name
        removed = remove_container(target, cli=self._cli)
        self._container = None
        return removed

    def container_label(self, key: str) -> str | None:
        """Read one label off the live container (used by tests and diagnostics)."""
        if self._container is None:
            return None
        result = self._cli.run(
            "inspect",
            "-f",
            f"{{{{index .Config.Labels {_go_label_key(key)}}}}}",
            self._container,
            timeout=30,
        )
        if not result.ok:
            return None
        value = result.stdout.strip()
        return None if value in ("", "<no value>") else value


def _read_cid(path: str) -> str | None:
    """The container id docker wrote to ``--cidfile``, if any."""
    try:
        with open(path, encoding="utf-8") as fh:
            value = fh.read().strip()
    except OSError:
        return None
    return value or None


def _go_label_key(key: str) -> str:
    """Quote a label name for a Go template index expression."""
    return '"' + key.replace('"', '\\"') + '"'
