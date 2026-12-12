"""Chat tools: a normal chat uses this computer (docs/agents/BOX_FOR_CHATS.md).

A normal chat keeps its model call on the hosted API. When the model calls a
``computer_*`` tool, the app sends one sealed ``chat_tool`` frame to this
host, and this module answers with one terminal ``chat_tool_result``
(docs/WIRE_CONTRACT.md, "Chat tools"). There is no agent loop, no model and
no credit spend on the host for these calls.

Environment model (hybrid, BOX_FOR_CHATS.md §2.3):

* one folder per chat, ``<root>/<h>/`` with ``h`` = SHA-256 of the chat id
  (no raw id on disk, no path tricks); inside: ``in/`` (the user's
  attachments), ``out/`` (files for the user) and free space;
* the shared tools (apt, ``~/venv``, uv tools, Node) are read-only;
* every command runs under bubblewrap: ``/`` read-only, the whole home
  directory hidden by a tmpfs, only the tool folders bound back read-only,
  and only the chat folder writable. So a chat command never sees the
  vault, ``secrets.enc``, the account token, agent memory or another
  chat's folder;
* no bubblewrap, no command: a host where bwrap cannot run answers
  ``run`` / ``typst`` with an error, never runs the command bare;
* 2 GiB per chat folder, 120 s per command (600 s max), output to the
  model cut at 16 KB;
* folders not used for 30 days are deleted (:meth:`ChatWorkspaces.sweep`),
  and ``forget`` deletes one at once (the user deleted the chat).

The reads and writes of ``read_file`` / ``write_file`` / ``edit_file`` / ``get_files``
run in the host process, not in bwrap. So every path is checked: it must
resolve (symlinks followed) inside the chat folder, and a file with more
than one hard link is refused.
"""

from __future__ import annotations

import base64
import hashlib
import io
import logging
import os
import re
import secrets
import shutil
import signal
import stat
import subprocess
import threading
import time
import zipfile
from contextlib import suppress
from pathlib import Path
from typing import Callable

from chuk_agents_runtime.attachment_images import open_dir_nofollow, read_regular_nofollow

logger = logging.getLogger("agents.host.chat_tools")

#: The app's frame and the host's terminal answer.
CHAT_TOOL_FRAME = "chat_tool"
CHAT_TOOL_RESULT = "chat_tool_result"

#: Named in ``host_route.capabilities``: this host takes ``chat_tool``.
CAPABILITY = "chat_tools"
#: Named when bubblewrap runs here, so a chat command is fenced. The app
#: offers a self-hosted PC only when it sees this one.
CAPABILITY_SANDBOXED = "chat_tools_sandboxed"
#: ``typst`` is on the PATH.
CAPABILITY_TYPST = "typst"
#: ``pandoc`` can read Typst (Typst -> docx).
CAPABILITY_PANDOC_TYPST = "pandoc_typst"

TOOLS = ("capabilities", "run", "write_file", "edit_file", "read_file", "get_files",
         "put_file", "typst", "forget")

QUOTA_BYTES = 2 * 1024 * 1024 * 1024
IDLE_DAYS = 30
DEFAULT_TIMEOUT_S = 120
MAX_TIMEOUT_S = 600
#: Output to the model, per stream.
OUTPUT_LIMIT = 16 * 1024
#: ``read_file`` text, at most.
READ_LIMIT = 64 * 1024
#: Bytes back to the app in one answer (mirrors the 8 MiB file limit of the
#: ``file`` event, protocol.MAX_FILE_BYTES).
MAX_SEND_BYTES = 8 * 1024 * 1024
#: Exact edits must check the entire file for a second occurrence.
MAX_EDIT_BYTES = 8 * 1024 * 1024
#: One ``put_file`` chunk, at most (raw bytes). The app sends 256 KiB.
MAX_PUT_CHUNK = 512 * 1024
#: Typst source, like the server endpoint.
MAX_TYPST_SOURCE = 256 * 1024
TYPST_TIMEOUT_S = 60
#: How often the sweeper looks for idle folders.
SWEEP_EVERY_S = 6 * 3600

STAMP = ".last_used"
_TYPST_FORMATS = {"pdf": "application/pdf", "svg": "image/svg+xml",
                  "png": "image/png", "docx": (
                      "application/vnd.openxmlformats-officedocument."
                      "wordprocessingml.document")}
_HIDDEN = {STAMP, ".tmp", ".pkgs", ".cache"}

#: Tool folders under ``$HOME`` that a chat command may read (and run). They
#: are bound back read-only over the tmpfs that hides the home directory.
#: Everything else in the home directory (config, vault, workspaces, the
#: agents' data) stays hidden.
HOME_TOOL_DIRS = (
    "venv",
    ".local/bin",
    ".local/apt",
    ".local/lib",
    ".local/share/uv",
    ".local/share/pipx",
    ".nvm",
    ".npm-global",
    ".cargo/bin",
    ".rustup",
    ".deno",
    ".bun",
    ".fonts",
    ".local/share/fonts",
    ".local/share/typst",
)

_MIME_BY_EXT = {
    ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg",
    ".gif": "image/gif", ".webp": "image/webp", ".svg": "image/svg+xml",
    ".pdf": "application/pdf", ".zip": "application/zip",
    ".txt": "text/plain", ".md": "text/markdown", ".csv": "text/csv",
    ".json": "application/json", ".html": "text/html", ".htm": "text/html",
    ".typ": "text/plain", ".py": "text/x-python",
    ".docx": _TYPST_FORMATS["docx"],
    ".xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    ".mp3": "audio/mpeg", ".wav": "audio/wav", ".mp4": "video/mp4",
}


class ChatToolError(Exception):
    """A call that cannot run; the message goes to the model as it is."""


def chat_hash(chat_id: str) -> str:
    """The folder name of one chat: SHA-256 of its id, 32 hex characters."""
    return hashlib.sha256(chat_id.encode("utf-8")).hexdigest()[:32]


def mime_for(name: str) -> str:
    return _MIME_BY_EXT.get(os.path.splitext(name)[1].lower(), "application/octet-stream")


def _cut(text: str, limit: int = OUTPUT_LIMIT) -> str:
    if len(text) <= limit:
        return text
    head = text[: limit // 2]
    tail = text[-limit // 2:]
    return f"{head}\n[... {len(text) - limit} characters cut ...]\n{tail}"


def default_root() -> Path:
    """``$AGENTS_CHATS_DIR``, else ``~/chats`` on the cloud box (its home is
    the agent's own filesystem) and ``$XDG_DATA_HOME/chuk-agents-chats`` on a
    PC, so a PC never gets a new folder in the user's home."""
    explicit = os.environ.get("AGENTS_CHATS_DIR", "").strip()
    if explicit:
        return Path(explicit).expanduser()
    if os.environ.get("AGENTS_HOST_KIND", "").strip() == "cloud":
        return Path.home() / "chats"
    data = os.environ.get("XDG_DATA_HOME", "").strip() or str(Path.home() / ".local/share")
    return Path(data) / "chuk-agents-chats"


class ChatWorkspaces:
    """The chat folders of this host and the ``chat_tool`` handler."""

    def __init__(
        self,
        root: Path | str | None = None,
        *,
        quota_bytes: int = QUOTA_BYTES,
        idle_days: int = IDLE_DAYS,
        clock: Callable[[], float] = time.time,
        sandbox_check: Callable[[], bool] | None = None,
        home: Path | str | None = None,
        bwrap_binary: str | None = None,
        tool_probe: Callable[[], set[str]] | None = None,
    ) -> None:
        self._root = Path(root) if root is not None else default_root()
        self._quota = quota_bytes
        self._idle_s = idle_days * 86400
        self._clock = clock
        self._sandbox_check = sandbox_check
        self._home = Path(home) if home is not None else Path.home()
        self._bwrap = bwrap_binary
        self._tool_probe = tool_probe
        self._tools: set[str] | None = None
        self._lock = threading.Lock()
        self._sweeper: threading.Thread | None = None
        self._stop = threading.Event()

    # -- capabilities -----------------------------------------------------
    @property
    def root(self) -> Path:
        return self._root

    def sandboxed(self) -> bool:
        """Whether chat commands can run under bubblewrap here."""
        if self._sandbox_check is not None:
            try:
                return bool(self._sandbox_check())
            except Exception:  # noqa: BLE001 — a probe never breaks a call
                return False
        try:
            from chuk_agents_sandbox.bwrap import bwrap_usable

            return bwrap_usable()
        except Exception:  # noqa: BLE001
            return False

    def _probe_tools(self) -> set[str]:
        if self._tools is not None:
            return self._tools
        if self._tool_probe is not None:
            found = set(self._tool_probe())
        else:
            found = set()
            if shutil.which("typst"):
                found.add(CAPABILITY_TYPST)
            pandoc = shutil.which("pandoc")
            if pandoc:
                try:
                    done = subprocess.run([pandoc, "--list-input-formats"],
                                          capture_output=True, text=True, timeout=10, check=False)
                    if "typst" in done.stdout.split():
                        found.add(CAPABILITY_PANDOC_TYPST)
                except (OSError, subprocess.TimeoutExpired):
                    pass
        self._tools = found
        return found

    def capabilities(self) -> list[str]:
        """What to name in ``host_route.capabilities``."""
        out = [CAPABILITY]
        if self.sandboxed():
            out.append(CAPABILITY_SANDBOXED)
        out.extend(sorted(self._probe_tools()))
        return out

    def warm_up(self) -> None:
        """Run the slow probes (bwrap, pandoc) on a thread, so the first
        ``host_route`` does not wait for them."""
        threading.Thread(target=self.capabilities, name="chat-tools-probe", daemon=True).start()

    # -- sweeper ----------------------------------------------------------
    def start_sweeper(self, every_s: float = SWEEP_EVERY_S) -> None:
        """Delete idle folders now and then every ``every_s`` seconds."""
        if self._sweeper is not None:
            return

        def loop() -> None:
            while not self._stop.is_set():
                try:
                    removed = self.sweep()
                    if removed:
                        logger.info("chat tools: removed %d idle chat folders", removed)
                except Exception as exc:  # noqa: BLE001 — the sweeper never dies
                    logger.warning("chat tools: sweep failed: %s", type(exc).__name__)
                self._stop.wait(every_s)

        self._sweeper = threading.Thread(target=loop, name="chat-tools-sweep", daemon=True)
        self._sweeper.start()

    def stop(self) -> None:
        self._stop.set()

    def sweep(self) -> int:
        """Delete every chat folder not used for ``idle_days``. Returns the count."""
        if not self._root.is_dir():
            return 0
        now = self._clock()
        removed = 0
        for entry in self._root.iterdir():
            if not entry.is_dir() or entry.is_symlink() or not re.fullmatch(r"[0-9a-f]{32}", entry.name):
                continue
            stamp = entry / STAMP
            try:
                used = stamp.stat().st_mtime if stamp.exists() else entry.stat().st_mtime
            except OSError:
                continue
            if now - used > self._idle_s:
                shutil.rmtree(entry, ignore_errors=True)
                removed += 1
        return removed

    # -- frame ------------------------------------------------------------
    def handle(self, payload: dict) -> dict:
        """Answer one ``chat_tool`` frame with one ``chat_tool_result``.

        Never raises: every failure is an ``ok: false`` answer with an
        ``error`` the model can read.
        """
        call_id = payload.get("call_id") if isinstance(payload, dict) else None
        base = {"type": CHAT_TOOL_RESULT, "call_id": call_id if isinstance(call_id, str) else ""}
        try:
            body = self._dispatch(payload if isinstance(payload, dict) else {})
        except ChatToolError as exc:
            return {**base, "ok": False, "error": str(exc)}
        except Exception as exc:  # noqa: BLE001 — never a dead frame loop
            logger.warning("chat tool failed: %s", type(exc).__name__)
            return {**base, "ok": False, "error": f"the computer failed: {type(exc).__name__}"}
        return {**base, "ok": True, **body}

    def _dispatch(self, payload: dict) -> dict:
        tool = payload.get("tool")
        args = payload.get("args") if isinstance(payload.get("args"), dict) else {}
        if tool == "capabilities":
            return {"capabilities": self.capabilities()}
        if tool not in TOOLS:
            raise ChatToolError(f"unknown chat tool {tool!r}")
        chat_id = payload.get("chat_id")
        if not isinstance(chat_id, str) or not chat_id.strip():
            raise ChatToolError("chat_id is required")
        if tool == "forget":
            return {"forgotten": self.forget(chat_id)}
        folder, fresh = self._open(chat_id)
        if tool == "run":
            body = self._run(folder, args)
        elif tool in ("write_file", "edit_file"):
            # Serialize read-modify-write with other model writes. A concurrent
            # command is checked again just before the atomic replacement.
            with self._lock:
                body = (self._edit_file(folder, args) if tool == "edit_file"
                        else self._write_file(folder, args))
        elif tool == "read_file":
            body = self._read_file(folder, args)
        elif tool == "get_files":
            body = self._get_files(folder, args)
        elif tool == "put_file":
            body = self._put_file(folder, args)
        else:
            body = self._typst(folder, args)
        if fresh:
            # First call, or the folder went (30-day cleanup, new box): the
            # app copies the chat's attachments again and tells the model.
            body["folder_was_new"] = True
        return body

    # -- folders ----------------------------------------------------------
    def folder_for(self, chat_id: str) -> Path:
        return self._root / chat_hash(chat_id)

    def _open(self, chat_id: str) -> tuple[Path, bool]:
        """The chat folder, made when missing. ``fresh`` is True when it was
        made now (first call, or after the 30-day cleanup)."""
        folder = self.folder_for(chat_id)
        with self._lock:
            fresh = not folder.is_dir()
            for sub in ("", "in", "out", ".tmp"):
                (folder / sub).mkdir(parents=True, exist_ok=True, mode=0o700)
            (folder / STAMP).touch()
        return folder, fresh

    def forget(self, chat_id: str) -> bool:
        folder = self.folder_for(chat_id)
        if not folder.is_dir():
            return False
        shutil.rmtree(folder, ignore_errors=True)
        return True

    def usage(self, folder: Path) -> int:
        total = 0
        for dirpath, _dirs, files in os.walk(folder):
            for name in files:
                try:
                    st = os.lstat(os.path.join(dirpath, name))
                except OSError:
                    continue
                total += st.st_size
        return total

    def _check_quota(self, folder: Path) -> None:
        used = self.usage(folder)
        if used >= self._quota:
            raise ChatToolError(
                f"the chat folder is full ({used // (1024 * 1024)} MiB of "
                f"{self._quota // (1024 * 1024)} MiB). Delete files first "
                "(for example: rm -rf .pkgs .cache, or old files in out/)."
            )

    def _resolve(self, folder: Path, rel: object, *, must_exist: bool = False) -> Path:
        """A path the model named, inside the chat folder or an error."""
        if not isinstance(rel, str) or not rel.strip():
            raise ChatToolError("path is required")
        text = rel.strip()
        if "\x00" in text:
            raise ChatToolError("bad path")
        candidate = Path(text)
        if candidate.is_absolute():
            # The model sees the folder as its working directory; an absolute
            # path that points inside it is fine, anything else is not.
            try:
                candidate = candidate.relative_to(folder)
            except ValueError:
                raise ChatToolError("the path must be inside the chat folder") from None
        real_root = os.path.realpath(folder)
        real = os.path.realpath(folder / candidate)
        if real != real_root and not real.startswith(real_root + os.sep):
            raise ChatToolError("the path must be inside the chat folder")
        path = Path(real)
        if must_exist and not path.exists():
            raise ChatToolError(f"no such file: {text}")
        return path

    def _out_listing(self, folder: Path, since: float | None = None) -> list[dict]:
        out = folder / "out"
        rows: list[dict] = []
        if not out.is_dir():
            return rows
        for dirpath, _dirs, files in os.walk(out):
            for name in sorted(files):
                full = os.path.join(dirpath, name)
                try:
                    st = os.lstat(full)
                except OSError:
                    continue
                if since is not None and st.st_mtime < since:
                    continue
                rows.append({"path": os.path.relpath(full, folder), "size": st.st_size})
        rows.sort(key=lambda r: r["path"])
        return rows[:50]

    # -- run --------------------------------------------------------------
    def _bwrap_binary(self) -> str | None:
        return self._bwrap or shutil.which("bwrap")

    def _env(self, folder: Path) -> dict[str, str]:
        """The command's whole environment: no token, no key, nothing the
        host process holds beyond the tool paths."""
        path = os.environ.get("PATH") or "/usr/local/bin:/usr/bin:/bin"
        env = {
            "PATH": path,
            "HOME": str(folder),
            "LANG": "C.UTF-8",
            "LC_ALL": "C.UTF-8",
            "TMPDIR": "/tmp",
            "TERM": "dumb",
            # ``pip install --target .pkgs`` and the imports find it.
            "PYTHONPATH": str(folder / ".pkgs"),
            "PIP_DISABLE_PIP_VERSION_CHECK": "1",
            "XDG_CACHE_HOME": str(folder / ".cache"),
            "TYPST_PACKAGE_CACHE_PATH": str(folder / ".cache" / "typst"),
            "MPLBACKEND": "Agg",
        }
        ld = os.environ.get("LD_LIBRARY_PATH")
        if ld:
            env["LD_LIBRARY_PATH"] = ld
        return env

    def sandbox_argv(self, folder: Path, argv: list[str]) -> list[str]:
        """``argv`` inside bubblewrap, fenced to the chat folder."""
        binary = self._bwrap_binary()
        if not binary:
            raise ChatToolError("this computer cannot fence commands (bubblewrap is missing)")
        home = str(self._home)
        out = [binary, "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc"]
        # /tmp first: the chat's own ``.tmp``. Later mounts may live below
        # /tmp (a PC with its data dir there, the tests), so they go on top.
        out += ["--bind", str(folder / ".tmp"), "/tmp"]
        # The whole home directory goes dark: config, vault, workspaces,
        # agent memory, other chats.
        if os.path.isdir(home):
            out += ["--tmpfs", home]
        for rel in HOME_TOOL_DIRS:
            src = os.path.join(home, rel)
            if os.path.isdir(src) and not os.path.islink(src):
                out += ["--ro-bind", src, src]
        # The host's runtime dir (sockets) and its private /tmp go dark too.
        runtime = os.environ.get("XDG_RUNTIME_DIR")
        if runtime and os.path.isdir(runtime):
            out += ["--tmpfs", runtime]
        out += ["--bind", str(folder), str(folder)]
        out += ["--unshare-pid", "--unshare-ipc", "--die-with-parent", "--new-session",
                "--chdir", str(folder)]
        return [*out, "--", *argv]

    def _exec(self, folder: Path, argv: list[str], timeout_s: float) -> tuple[int, str, str, bool]:
        """Run ``argv`` fenced; returns exit code, stdout, stderr, timed_out."""
        if not self.sandboxed():
            raise ChatToolError(
                "this computer cannot fence commands (bubblewrap does not run here), "
                "so chat commands are off"
            )
        full = self.sandbox_argv(folder, argv)
        quota = self._quota

        def limits() -> None:
            try:
                import resource

                resource.setrlimit(resource.RLIMIT_FSIZE, (quota, quota))
            except (ImportError, ValueError, OSError):
                pass

        proc = subprocess.Popen(
            full, cwd=str(folder), env=self._env(folder),
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            start_new_session=True, preexec_fn=limits,
        )
        timed_out = False
        try:
            stdout, stderr = proc.communicate(timeout=timeout_s)
        except subprocess.TimeoutExpired:
            timed_out = True
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except OSError:
                proc.kill()
            stdout, stderr = proc.communicate()
        return (proc.returncode if proc.returncode is not None else -1,
                stdout.decode("utf-8", "replace"), stderr.decode("utf-8", "replace"), timed_out)

    def _run(self, folder: Path, args: dict) -> dict:
        command = args.get("command")
        if not isinstance(command, str) or not command.strip():
            raise ChatToolError("command is required")
        try:
            timeout = float(args.get("timeout_s") or DEFAULT_TIMEOUT_S)
        except (TypeError, ValueError):
            timeout = DEFAULT_TIMEOUT_S
        timeout = max(1.0, min(timeout, MAX_TIMEOUT_S))
        self._check_quota(folder)
        started = time.time() - 1
        code, stdout, stderr, timed_out = self._exec(folder, ["bash", "-c", command], timeout)
        result: dict = {
            "exit_code": code,
            "stdout": _cut(stdout),
            "stderr": _cut(stderr),
            "out_files": self._out_listing(folder, since=started),
        }
        if timed_out:
            result["timed_out"] = True
            result["stderr"] = _cut(stderr + f"\n[stopped after {int(timeout)} s]")
        used = self.usage(folder)
        if used > self._quota:
            result["quota_exceeded"] = True
            result["stderr"] = _cut(
                result["stderr"] + f"\n[the chat folder is over its {self._quota // (1024 * 1024)} MiB "
                "limit; delete files before the next command]"
            )
        return result

    # -- files ------------------------------------------------------------
    def _write_file(self, folder: Path, args: dict) -> dict:
        if "old_str" in args or "new_str" in args:
            raise ChatToolError("send targeted edits with edit_file, without content or data")
        path = self._resolve(folder, args.get("path"))
        if "content" in args and isinstance(args.get("content"), str):
            data = args["content"].encode("utf-8")
        elif isinstance(args.get("data"), str):
            try:
                data = base64.b64decode(args["data"], validate=True)
            except (ValueError, TypeError):
                raise ChatToolError("data is not base64") from None
        else:
            raise ChatToolError("content is required")
        self._check_quota(folder)
        if self.usage(folder) + len(data) > self._quota:
            raise ChatToolError("the file does not fit into the chat folder (2 GiB limit)")
        if path.is_dir():
            raise ChatToolError("the path is a folder")
        _safe_write(path, data, folder)
        return {"path": os.path.relpath(path, folder), "size": len(data)}

    def _edit_file(self, folder: Path, args: dict) -> dict:
        old, new = args.get("old_str"), args.get("new_str")
        if "content" in args or "data" in args:
            raise ChatToolError("an edit cannot include content or data")
        if not isinstance(old, str) or not old or not isinstance(new, str):
            raise ChatToolError("an edit needs a non-empty old_str and a string new_str")
        path = self._resolve(folder, args.get("path"), must_exist=True)
        before = self._readable(path)
        if before.st_size > MAX_EDIT_BYTES:
            raise ChatToolError("the file is too large to edit (8 MiB limit)")
        rel = path.relative_to(folder.resolve()).as_posix()
        raw = read_regular_nofollow(str(folder), rel, max_bytes=MAX_EDIT_BYTES)
        if raw is None:
            raise ChatToolError("the file could not be read safely; read it again before editing")
        # Decode bytes directly: normalizing CRLF would change unrelated lines.
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            raise ChatToolError("only UTF-8 text files can be edited") from None
        if "\x00" in text or "\x00" in new:
            raise ChatToolError("only UTF-8 text without NUL bytes can be edited")
        start = text.find(old)
        if start < 0:
            raise ChatToolError("old_str was not found; read the file and copy the exact text")
        # Include overlapping occurrences (e.g. "aa" in "aaa").
        if text.find(old, start + 1) >= 0:
            raise ChatToolError("old_str occurs more than once; include more surrounding text")
        data = (text[:start] + new + text[start + len(old):]).encode("utf-8")
        if len(data) > MAX_EDIT_BYTES:
            raise ChatToolError("the edited file is too large (8 MiB limit)")
        if self.usage(folder) - before.st_size + len(data) > self._quota:
            raise ChatToolError("the edited file does not fit into the chat folder quota")
        _safe_write(path, data, folder, expected=before)
        return {"path": rel, "size": len(data)}

    def _put_file(self, folder: Path, args: dict) -> dict:
        """One chunk of a user attachment into ``in/`` (BOX_FOR_CHATS.md
        item 7). ``offset`` 0 starts the file anew."""
        name = args.get("name")
        if not isinstance(name, str) or not name.strip():
            raise ChatToolError("name is required")
        safe = re.sub(r"[^A-Za-z0-9._ -]+", "_", os.path.basename(name.strip())).strip(" .") or "file"
        path = self._resolve(folder, f"in/{safe}")
        try:
            data = base64.b64decode(args.get("data") or "", validate=True)
        except (ValueError, TypeError):
            raise ChatToolError("data is not base64") from None
        if len(data) > MAX_PUT_CHUNK:
            raise ChatToolError("chunk too large")
        try:
            offset = int(args.get("offset") or 0)
        except (TypeError, ValueError):
            raise ChatToolError("bad offset") from None
        if offset < 0:
            raise ChatToolError("bad offset")
        if offset == 0:
            self._check_quota(folder)
            _safe_write(path, data, folder)
        else:
            if not path.is_file() or path.stat().st_size != offset:
                raise ChatToolError("chunk out of order")
            if path.is_symlink() or path.stat().st_nlink > 1:
                raise ChatToolError("refused: the file is a link")
            with open(path, "ab") as fh:
                fh.write(data)
        return {"path": os.path.relpath(path, folder), "size": path.stat().st_size}

    def _readable(self, path: Path) -> os.stat_result:
        st = os.stat(path)
        if not os.path.isfile(path):
            raise ChatToolError("not a file")
        if st.st_nlink > 1:
            raise ChatToolError("refused: the file has more than one hard link")
        return st

    def _read_file(self, folder: Path, args: dict) -> dict:
        path = self._resolve(folder, args.get("path"), must_exist=True)
        if path.is_dir():
            names = sorted(p.name + ("/" if p.is_dir() else "") for p in path.iterdir()
                           if p.name not in _HIDDEN)
            return {"path": os.path.relpath(path, folder), "listing": names[:500]}
        st = self._readable(path)
        with open(path, "rb") as fh:
            raw = fh.read(READ_LIMIT + 1)
        try:
            text = raw[:READ_LIMIT].decode("utf-8")
        except UnicodeDecodeError:
            raise ChatToolError(
                "the file is not text; send it with computer_send_files instead"
            ) from None
        result = {"path": os.path.relpath(path, folder), "size": st.st_size, "content": text}
        if st.st_size > READ_LIMIT:
            result["truncated"] = True
        return result

    def _get_files(self, folder: Path, args: dict) -> dict:
        paths = args.get("paths")
        if isinstance(paths, str):
            paths = [paths]
        if not isinstance(paths, list) or not paths:
            raise ChatToolError("paths is required")
        files: list[tuple[str, Path]] = []
        for rel in paths[:100]:
            path = self._resolve(folder, rel, must_exist=True)
            if path.is_dir():
                for dirpath, _dirs, names in os.walk(path):
                    for name in sorted(names):
                        full = Path(dirpath) / name
                        files.append((os.path.relpath(full, path.parent), full))
            else:
                files.append((path.name, path))
        if not files:
            raise ChatToolError("no files found")
        zip_name = args.get("zip_name")
        as_zip = len(files) > 1 or (isinstance(zip_name, str) and zip_name.strip())
        if as_zip:
            name = (zip_name.strip() if isinstance(zip_name, str) and zip_name.strip() else "files.zip")
            name = re.sub(r"[^A-Za-z0-9._ -]+", "_", os.path.basename(name)) or "files.zip"
            if not name.lower().endswith(".zip"):
                name += ".zip"
            buf = io.BytesIO()
            total = 0
            with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zf:
                for arc, full in files:
                    st = self._readable(full)
                    total += st.st_size
                    if total > 4 * MAX_SEND_BYTES:
                        raise ChatToolError("the files are too large to send (8 MiB limit)")
                    zf.write(full, arc)
            data = buf.getvalue()
            if len(data) > MAX_SEND_BYTES:
                raise ChatToolError("the ZIP is too large to send (8 MiB limit)")
            return {"files": [_file_row(name, "application/zip", data)]}
        _arc, full = files[0]
        st = self._readable(full)
        if st.st_size > MAX_SEND_BYTES:
            raise ChatToolError("the file is too large to send (8 MiB limit)")
        data = full.read_bytes()
        return {"files": [_file_row(full.name, mime_for(full.name), data)]}

    # -- typst ------------------------------------------------------------
    def _typst(self, folder: Path, args: dict) -> dict:
        source = args.get("source")
        if not isinstance(source, str) or not source.strip():
            raise ChatToolError("source is required")
        if len(source.encode("utf-8")) > MAX_TYPST_SOURCE:
            raise ChatToolError("the Typst source is too large (256 KB limit)")
        fmt = str(args.get("format") or "pdf").lower()
        if fmt not in _TYPST_FORMATS:
            raise ChatToolError(f"unknown format {fmt!r}")
        tools = self._probe_tools()
        if CAPABILITY_TYPST not in tools:
            raise ChatToolError("typst is not installed on this computer")
        if fmt == "docx" and CAPABILITY_PANDOC_TYPST not in tools:
            raise ChatToolError("pandoc with a Typst reader is not installed on this computer")
        self._check_quota(folder)
        stem = re.sub(r"[^A-Za-z0-9._-]+", "_", str(args.get("filename") or "document")).strip("._") or "document"
        stem = os.path.splitext(stem)[0][:80] or "document"
        src = folder / f"{stem}.typ"
        _safe_write(src, source.encode("utf-8"), folder)
        out_rel = f"out/{stem}.{fmt}"
        if fmt == "png":
            out_rel = f"out/{stem}-{{p}}.png"
        if fmt == "docx":
            argv = ["pandoc", "-f", "typst", "-t", "docx", "-o", out_rel, src.name]
        else:
            argv = ["typst", "compile", "--root", str(folder), "--format", fmt, src.name, out_rel]
        code, stdout, stderr, timed_out = self._exec(folder, argv, TYPST_TIMEOUT_S)
        if timed_out:
            raise ChatToolError(f"typst stopped after {TYPST_TIMEOUT_S} s")
        if code != 0:
            raise ChatToolError(_cut((stderr or stdout or "compile failed").strip(), 8000))
        if fmt == "png":
            pages = sorted((folder / "out").glob(f"{stem}-*.png"))
            if not pages:
                raise ChatToolError("typst made no page")
            target = pages[0]
        else:
            target = folder / out_rel
        st = self._readable(target)
        if st.st_size > MAX_SEND_BYTES:
            raise ChatToolError("the document is too large to send (8 MiB limit)")
        data = target.read_bytes()
        result: dict = {
            "files": [_file_row(target.name, _TYPST_FORMATS[fmt], data)],
            "path": os.path.relpath(target, folder),
        }
        if stderr.strip():
            result["warnings"] = _cut(stderr.strip(), 4000)
        if fmt == "pdf":
            layout = pdf_layout(data)
            if layout:
                result["layout"] = layout
        return result


def _replacement_mode(parent: int, name: str, expected: os.stat_result | None) -> int | None:
    """Keep normal permissions on a writable file. An edit must still be current."""
    try:
        current = os.stat(name, dir_fd=parent, follow_symlinks=False)
    except FileNotFoundError:
        current = None
    if expected is not None and (
        current is None or not os.path.samestat(current, expected)
        or current.st_ctime_ns != expected.st_ctime_ns
        or current.st_mtime_ns != expected.st_mtime_ns
        or current.st_size != expected.st_size
    ):
        raise ChatToolError("the file changed; read it again before editing")
    if current is None:
        return None
    if not stat.S_ISREG(current.st_mode):
        raise ChatToolError("not a regular file")
    if current.st_nlink > 1:
        raise ChatToolError("refused: the file has more than one hard link")
    if not os.access(name, os.W_OK, dir_fd=parent, follow_symlinks=False):
        raise ChatToolError("the file is read-only")
    return current.st_mode & 0o777


def _safe_write(
    path: Path, data: bytes, folder: Path, *, expected: os.stat_result | None = None,
) -> None:
    """Replace a complete file in its own directory, never truncate a link."""
    root = folder.resolve()
    try:
        parts = path.parent.resolve().relative_to(root).parts
    except ValueError:
        raise ChatToolError("the path must be inside the chat folder") from None
    parent = open_dir_nofollow(str(root), parts, create=expected is None)
    try:
        tmp = f".chuk-write-{secrets.token_hex(12)}"
        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW
        fd = os.open(tmp, flags, 0o600, dir_fd=parent)
        try:
            with os.fdopen(fd, "wb") as fh:
                fh.write(data)
                fh.flush()
                mode = _replacement_mode(parent, path.name, expected)
                if mode is not None:
                    os.fchmod(fd, mode)
            os.replace(tmp, path.name, src_dir_fd=parent, dst_dir_fd=parent)
        except BaseException:
            with suppress(FileNotFoundError):
                os.unlink(tmp, dir_fd=parent)
            raise
    finally:
        os.close(parent)


def _file_row(name: str, mime: str, data: bytes) -> dict:
    return {"name": name, "mime_type": mime, "size": len(data),
            "data": base64.b64encode(data).decode("ascii")}


def pdf_layout(data: bytes) -> dict | None:
    """Page count and the fill of the last page, like the server's check.
    ``None`` when pypdfium2 is not installed here."""
    try:
        import pypdfium2 as pdfium  # type: ignore[import-not-found]
    except ImportError:
        return None
    try:
        pdf = pdfium.PdfDocument(data)
        pages = len(pdf)
        if pages == 0:
            return {"pages": 0}
        page = pdf[pages - 1]
        height = page.get_height()
        text = page.get_textpage()
        lowest = None
        for i in range(text.count_rects()):
            _l, bottom, _r, _t = text.get_rect(i)
            lowest = bottom if lowest is None else min(lowest, bottom)
        fill = 0.0 if lowest is None or not height else round(max(0.0, min(1.0, (height - lowest) / height)), 2)
        return {"pages": pages, "last_page_fill": fill}
    except Exception:  # noqa: BLE001 — a layout hint never fails the compile
        return None
