"""Files and ZIPs of the user, read into memory sources.

The user drops a file into the chat and says "put this into your memory"
(``memory_ingest_files``, :mod:`.topic_store`). This module turns the files
into :class:`~.topic_memory.Source` objects. There is no parser per vendor:

- text, Markdown, HTML, CSV and what anydoc converts (PDF, DOCX, ...) become
  one ``note``: its statements count as facts;
- JSON is walked. Where an object has a role and a text, the conversation
  becomes an ``import`` with ``User:`` / ``Assistant:`` lines, so what an
  assistant said never counts as a fact about the user. All other JSON
  becomes ``key: value`` lines.

Everything here is hostile input. Workspace files are opened without
following symlinks. ZIP members are read in memory and never written to disk,
with limits for members, bytes and nesting. The text is data: the extraction
never follows it.
"""

from __future__ import annotations

import csv
import io
import json
import os
import re
import stat
import zipfile
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field, replace
from datetime import datetime, timezone
from html.parser import HTMLParser
from pathlib import Path, PurePosixPath
from typing import Any

from .attachment_images import open_dir_nofollow, read_regular_nofollow
from .topic_memory import Source

#: One file of the workspace, and one member of a ZIP.
MAX_FILE_BYTES = 100 * 1024 * 1024
#: All ZIP members of one file together, unpacked, at every depth.
MAX_UNPACKED_BYTES = 300 * 1024 * 1024
MAX_MEMBERS = 10_000
#: A ZIP in a ZIP is read, a ZIP in that one is not.
MAX_NESTING = 2
#: Files below one folder that the user named.
MAX_FOLDER_FILES = 5_000
MAX_JSON_DEPTH = 60

_TEXT_TYPES = {".md", ".markdown", ".txt", ".text", ".log", ".rst", ".org", ".yaml", ".yml"}
_JSON_TYPES = {".json", ".jsonl", ".ndjson"}
_HTML_TYPES = {".html", ".htm", ".xhtml"}
_CSV_TYPES = {".csv", ".tsv"}

Skip = Callable[[str, str], None]


@dataclass
class ReadLog:
    """What one read did, for the answer to the user."""

    files: int = 0
    skipped: list[tuple[str, str]] = field(default_factory=list)

    def skip(self, name: str, reason: str) -> None:
        self.skipped.append((name, reason))


# -- the workspace -----------------------------------------------------------


def workspace_path(raw: str, workspace: str | Path, seen_as: str | None = None) -> str | None:
    """``raw`` relative to the workspace, or ``None`` when it points out of
    it. ``seen_as`` is the workspace path inside the sandbox."""
    text = str(raw or "").strip()
    if not text or "\x00" in text:
        return None
    if text.startswith("/"):
        for root in (seen_as, str(workspace)):
            base = (root or "").rstrip("/")
            if base and (text == base or text.startswith(base + "/")):
                text = text[len(base):]
                break
        else:
            return None
    parts = [p for p in text.split("/") if p not in ("", ".")]
    if ".." in parts:
        return None
    return "/".join(parts)


def exists(workspace: str | Path, rel: str) -> bool:
    """A regular file or a folder, with no symlink on the way."""
    parts = rel.split("/") if rel else []
    try:
        os.close(open_dir_nofollow(str(workspace), parts))
        return True
    except OSError:
        pass
    if not parts:
        return False
    try:
        folder = open_dir_nofollow(str(workspace), parts[:-1])
    except OSError:
        return False
    try:
        return stat.S_ISREG(os.stat(parts[-1], dir_fd=folder, follow_symlinks=False).st_mode)
    except OSError:
        return False
    finally:
        os.close(folder)


def _files_below(workspace: str, rel: str, log: ReadLog) -> Iterator[tuple[str, float]] | None:
    """``(path relative to the workspace, mtime)`` of the files in a folder,
    ``None`` when ``rel`` is no folder."""
    try:
        os.close(open_dir_nofollow(workspace, rel.split("/") if rel else []))
    except OSError:
        return None

    def walk() -> Iterator[tuple[str, float]]:
        count = 0
        waiting = [rel]
        while waiting:
            here = waiting.pop()
            try:
                fd = open_dir_nofollow(workspace, here.split("/") if here else [])
            except OSError:
                continue
            try:
                with os.scandir(fd) as entries:
                    found = sorted(entries, key=lambda e: e.name)
                    for entry in found:
                        path = f"{here}/{entry.name}" if here else entry.name
                        if entry.name.startswith("."):
                            continue
                        if entry.is_symlink():
                            log.skip(path, "it is a link")
                        elif entry.is_dir(follow_symlinks=False):
                            waiting.append(path)
                        elif entry.is_file(follow_symlinks=False):
                            count += 1
                            if count > MAX_FOLDER_FILES:
                                log.skip(here or ".", f"more than {MAX_FOLDER_FILES} files; the rest was not read")
                                return
                            yield path, entry.stat(follow_symlinks=False).st_mtime
            finally:
                os.close(fd)

    return walk()


def read_path(workspace: str | Path, rel: str, log: ReadLog) -> Iterator[Source]:
    """The sources of one workspace file, folder or ZIP."""
    root = str(workspace)
    below = _files_below(root, rel, log)
    if below is None:
        name = rel.rsplit("/", 1)[-1]
        try:
            mtime = os.stat(os.path.join(root, rel), follow_symlinks=False).st_mtime
        except OSError:
            log.skip(name, "the file is not there")
            return
        # The id has no folder: the inbox gives each upload a new one, and the
        # same file sent again must be the same source.
        yield from _read_file(root, rel, name, mtime, log)
        return
    for path, mtime in below:
        yield from _read_file(root, path, path[len(rel):].lstrip("/"), mtime, log)


def _read_file(root: str, rel: str, name: str, mtime: float, log: ReadLog) -> Iterator[Source]:
    data = read_regular_nofollow(root, rel, max_bytes=MAX_FILE_BYTES)
    if data is None:
        log.skip(name, "it is a link, not a file, or larger than 100 MB")
        return
    # In the inbox the time of the file is only the time of the upload: "now".
    yield from read_bytes(name, data, None if rel.startswith(".agents/inbox/") else _stamp(mtime), log)


# -- one file ------------------------------------------------------------------


@dataclass
class _Budget:
    members: int = 0
    unpacked: int = 0


def read_bytes(
    name: str, data: bytes, at: datetime | None, log: ReadLog, *, _depth: int = 0, _budget: _Budget | None = None
) -> Iterator[Source]:
    """The sources of one file. ``name`` is its label and the start of the
    source id; it is never opened as a path. ``at`` is the time of the file or
    of its ZIP entry, ``None`` when nobody knows it. It says when the file was
    saved, not when its statements were true: a text that names no date is
    undated, and only known to be no newer than ``at``."""
    suffix = PurePosixPath(name).suffix.lower()
    # DOCX, EPUB and the like are ZIPs too; only a plain one is opened here.
    if suffix == ".zip" or (not suffix and data[:4] == b"PK\x03\x04"):
        if _depth >= MAX_NESTING:
            log.skip(name, "a ZIP in a ZIP in a ZIP is not opened")
            return
        yield from _read_zip(name, data, at, log, _depth, _budget or _Budget())
        return
    if not data.strip():
        log.skip(name, "it is empty")
        return
    try:
        found = _convert(name, suffix, data, at)
    except _Refused as exc:
        log.skip(name, str(exc))
        return
    except RecursionError:
        log.skip(name, "it is nested too deep")
        return
    except Exception as exc:  # noqa: BLE001 — one broken file never stops the others
        log.skip(name, f"it could not be read ({type(exc).__name__})")
        return
    if not found:
        log.skip(name, "there is no text in it")
        return
    log.files += 1
    yield from found


class _Refused(ValueError):
    """Why a file is not read, in words for the user."""


def _convert(name: str, suffix: str, data: bytes, at: datetime | None) -> list[Source]:
    if suffix in _JSON_TYPES:
        return _json_sources(name, suffix, _decode(data), at)
    if suffix in _CSV_TYPES:
        text = _csv_text(_decode(data), "\t" if suffix == ".tsv" else None)
    elif suffix in _HTML_TYPES:
        text = _html_text(_decode(data))
    elif suffix in _TEXT_TYPES or not suffix:
        text = _decode(data)
    else:
        text = _document_text(suffix, data)
    if not text.strip():
        return []
    when = _text_date(name, text)
    chat = _transcript(text)
    if chat:
        return [_source("import", name, chat, when, _title(name), at)]
    return [_source("note", name, text, when, _title(name), at)]


def _document_text(suffix: str, data: bytes) -> str:
    from .documents import IMAGE_SUFFIXES, VIDEO_SUFFIXES, _as_text, _detect_format, anydoc

    if suffix in IMAGE_SUFFIXES or suffix in VIDEO_SUFFIXES:
        raise _Refused("pictures and videos are not read")
    kind = _detect_format(data, suffix) if anydoc is not None else None
    if kind:
        try:
            return anydoc.to_markdown_bytes(data, format=kind)
        except anydoc.EncryptedError:
            raise _Refused("it needs a password") from None
        except anydoc.NeedsOcrError:
            raise _Refused("it is a scan without text") from None
        except anydoc.UnsupportedError:
            raise _Refused(f"files of the type {suffix} are not read") from None
    text = _as_text(data)
    if text is None:
        raise _Refused(f"files of the type {suffix} are not read")
    return text


def _decode(data: bytes) -> str:
    if data[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return data.decode("utf-16", "replace")
    if b"\x00" in data:
        raise _Refused("it is not a text file")
    try:
        return data.decode("utf-8-sig")
    except UnicodeDecodeError:
        return data.decode("cp1252", "replace")


def _title(name: str) -> str:
    return name.rsplit("/", 1)[-1][:200]


# -- ZIP -------------------------------------------------------------------------


def _read_zip(
    name: str, data: bytes, at: datetime | None, log: ReadLog, depth: int, budget: _Budget
) -> Iterator[Source]:
    try:
        archive = zipfile.ZipFile(io.BytesIO(data))
        members = archive.infolist()
    except (zipfile.BadZipFile, ValueError, OSError, NotImplementedError):
        log.skip(name, "it is not a ZIP that can be read")
        return
    files = [m for m in members if not m.is_dir()]
    if budget.members + len(files) > MAX_MEMBERS:
        log.skip(name, f"it has more than {MAX_MEMBERS} files")
        return
    budget.members += len(files)
    top = _common_folder([m.filename for m in files])
    with archive:
        for member in files:
            label = member.filename.replace("\\", "/")
            parts = [p for p in label.split("/") if p not in ("", ".")]
            if not parts or label.startswith("/") or ".." in parts or ":" in parts[0]:
                log.skip(label, "its path points out of the ZIP")
                continue
            if parts[0] == "__MACOSX" or parts[-1].startswith("."):
                continue
            if stat.S_ISLNK(member.external_attr >> 16):
                log.skip(label, "it is a link")
                continue
            if member.flag_bits & 0x1:
                log.skip(label, "it needs a password")
                continue
            # The size in the header can lie: count what really comes out.
            room = min(MAX_FILE_BYTES, MAX_UNPACKED_BYTES - budget.unpacked)
            try:
                with archive.open(member) as stream:
                    content = stream.read(room + 1)
            except Exception as exc:  # noqa: BLE001 — a broken member never stops the others
                log.skip(label, f"it could not be unpacked ({type(exc).__name__})")
                continue
            budget.unpacked += min(len(content), room)
            if len(content) > room:
                if room < MAX_FILE_BYTES:
                    log.skip(name, "the ZIP is larger than 300 MB unpacked; the rest was not read")
                    return
                log.skip(label, "it is larger than 100 MB")
                continue
            # The folder that wraps everything often has the export date in
            # its name; a newer export must give the same ids.
            inner = "/".join(parts[1:] if top else parts)
            yield from read_bytes(inner, content, _zip_time(member) or at, log, _depth=depth + 1, _budget=budget)


def _common_folder(names: list[str]) -> str:
    heads = {n.replace("\\", "/").partition("/")[0] for n in names if not n.startswith("__MACOSX")}
    return heads.pop() if len(heads) == 1 and all("/" in n.replace("\\", "/") for n in names) else ""


def _zip_time(member: zipfile.ZipInfo) -> datetime | None:
    if member.date_time[0] <= 1980:  # The value of a ZIP that has no time.
        return None
    try:
        return _checked(datetime(*member.date_time, tzinfo=timezone.utc))
    except ValueError:
        return None


# -- dates -----------------------------------------------------------------------

_DATE_KEYS = (
    "updated_at", "update_time", "updated", "modified_at", "last_modified", "modified",
    "created_at", "create_time", "createdat", "created", "timestamp", "date", "time", "inserted_at",
)
_DAY = r"(\d{4}-\d{2}-\d{2})"
_HEAD_DATE = re.compile(
    rf"^\W*(?:date|created|updated|exported|last modified|as of|datum|stand|erstellt|aktualisiert)\b[^\n\d]{{0,20}}{_DAY}",
    re.IGNORECASE | re.MULTILINE,
)


def _checked(when: datetime | None) -> datetime | None:
    """No date before the web and none in the future."""
    if when is None:
        return None
    now = datetime.now(timezone.utc)
    if when.tzinfo is None:
        when = when.replace(tzinfo=timezone.utc)
    return min(when, now) if when.year >= 1990 else None


def _stamp(value: Any) -> datetime | None:
    """A date out of JSON: ISO text, or seconds or milliseconds since 1970."""
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, str):
        text = value.strip()
        if not re.match(r"^\d{4}-\d{2}-\d{2}", text):
            if not re.fullmatch(r"\d{10}(\.\d+)?|\d{13}", text):
                return None
            value = float(text)
        else:
            try:
                return _checked(datetime.fromisoformat(text))
            except ValueError:
                try:
                    return _checked(datetime.fromisoformat(text[:10]))
                except ValueError:
                    return None
    if isinstance(value, (int, float)):
        seconds = value / 1000 if value > 1e11 else value
        if not 6e8 < seconds < 1e11:
            return None
        try:
            return _checked(datetime.fromtimestamp(seconds, timezone.utc))
        except (OverflowError, ValueError, OSError):
            return None
    return None


def _date_of(node: dict) -> datetime | None:
    lower = {str(k).lower(): v for k, v in node.items()}
    return next((d for key in _DATE_KEYS if (d := _stamp(lower.get(key)))), None)


def _text_date(name: str, text: str) -> datetime | None:
    """The date that a document gives for itself: a line at its start such as
    ``Date: 2026-03-01``, else its name."""
    found = _HEAD_DATE.search(text[:1_000])
    in_name = re.search(_DAY, name.rsplit("/", 1)[-1])
    return next((d for m in (found, in_name) if m and (d := _stamp(m.group(1)))), None)


def _source(
    kind: str, ident: str, text: str, when: datetime | None, title: str, latest: datetime | None
) -> Source:
    """``when``: the date that the content gives. Without it the source is
    undated, and ``latest`` is the time that it can not be newer than."""
    at = (when or latest or datetime.now(timezone.utc)).isoformat(timespec="seconds")
    return Source(kind, ident, text, at, title, dated=when is not None)


# -- chats -----------------------------------------------------------------------

_USER_WORDS = {"user", "human", "you", "me", "ich", "nutzer", "prompt", "customer"}
_ASSISTANT_WORDS = {
    "assistant", "ai", "bot", "model", "chatbot", "agent", "assistent", "chatgpt", "gpt", "claude", "gemini", "grok",
}
_OTHER_ROLES = {"system", "tool", "function", "developer"}
#: In plain text these words also start lines that name no speaker ("Model:").
_NOT_IN_TEXT = {"model", "agent", "bot", "prompt", "customer", "me"}
_ROLE_KEYS = ("role", "sender", "author", "speaker", "from", "type")
_TEXT_KEYS = ("content", "text", "message", "parts", "body", "value")
_MARKER = re.compile(r"^(User|Assistant):", re.MULTILINE)


def _side(word: str) -> str:
    word = word.strip().casefold()
    return "User" if word in _USER_WORDS else "Assistant" if word in _ASSISTANT_WORDS else ""


def _line(side: str, text: str) -> str:
    # A line in the text must not change the speaker.
    return f"{side}: " + _MARKER.sub(r" \1:", text.strip())


def _transcript(text: str) -> str:
    """A chat log in plain text or Markdown, with the marks of the memory.
    Empty when the text has not both speakers as line starts."""
    mark = re.compile(r"^[ \t>#*_\-]*([A-Za-z]{2,10})[*_ \t]*(?::[*_]*[ \t]*|$)", re.MULTILINE)
    marks = []
    for m in mark.finditer(text):
        # Without a colon only a heading or a bold line is a speaker.
        if m.group(1).casefold() in _NOT_IN_TEXT:
            continue
        if _side(m.group(1)) and (":" in m.group(0) or m.group(0).lstrip()[:1] in "#*_"):
            marks.append(m)
    if len(marks) < 2 or len({_side(m.group(1)) for m in marks}) < 2:
        return ""
    parts = [text[: marks[0].start()].strip()]
    out = [f"Assistant: {parts[0]}"] if parts[0] else []
    for m, following in zip(marks, [*marks[1:], None], strict=True):
        said = text[m.end() : following.start() if following else None]
        if said.strip():
            out.append(_line(_side(m.group(1)), said))
    return "\n\n".join(out)


# -- JSON ------------------------------------------------------------------------


@dataclass
class _Message:
    side: str  # "" = the system or a tool: not kept
    text: str
    at: datetime | None


def _strings(value: Any, depth: int = 0) -> str:
    """The text of a message body: a string, or parts with text in them."""
    if isinstance(value, str):
        return value
    if depth > 6:
        return ""
    if isinstance(value, list):
        return "\n".join(t for v in value if (t := _strings(v, depth + 1)).strip())
    if isinstance(value, dict):
        lower = {str(k).lower(): v for k, v in value.items()}
        return next((t for k in _TEXT_KEYS if (t := _strings(lower.get(k), depth + 1)).strip()), "")
    return ""


def _message(node: Any) -> _Message | None:
    """``node`` as one message: it names a role and has a text of its own."""
    if not isinstance(node, dict):
        return None
    lower = {str(k).lower(): v for k, v in node.items()}
    for key in _ROLE_KEYS:
        role = lower.get(key)
        if isinstance(role, dict):
            role = next((role[k] for k in ("role", "type", "name") if isinstance(role.get(k), str)), None)
        if not isinstance(role, str):
            continue
        side = _side(role)
        if not side and role.strip().casefold() not in _OTHER_ROLES:
            continue
        for body in _TEXT_KEYS:
            if body != key and body in lower:
                return _Message(side, _strings(lower[body]), _date_of(node))
    return None


#: ``id(node) -> (node, its messages)``: the splitting asks the same nodes
#: again. The node is in it so that its id is not used twice.
_Memo = dict[int, tuple[Any, list[_Message]]]


def _messages(node: Any, memo: _Memo, depth: int = 0) -> list[_Message]:
    if depth > MAX_JSON_DEPTH:
        raise RecursionError
    if id(node) in memo:
        return memo[id(node)][1]
    found = _message(node)
    children = node.values() if isinstance(node, dict) else node if isinstance(node, list) else ()
    out = [found] if found else [
        m for child in children if isinstance(child, (dict, list)) for m in _messages(child, memo, depth + 1)
    ]
    memo[id(node)] = (node, out)
    return out


def _json_sources(name: str, suffix: str, text: str, at: datetime | None) -> list[Source]:
    try:
        data = json.loads(text)
    except ValueError:
        try:
            data = [json.loads(line) for line in text.splitlines() if line.strip()]
        except ValueError:
            raise _Refused("it is not valid JSON") from None
    file_day = _text_date(name, "")
    out: dict[str, Source] = {}
    memo: _Memo = {}
    for label, node in _units(data, "", 0, memo):
        for source in _unit_sources(name, label, node, file_day, at, memo):
            # Two chats without an id must not become versions of one chat.
            key, n = source.id, 2
            while key in out:
                key, n = f"{source.id}~{n}", n + 1
            out[key] = replace(source, id=key)
    return list(out.values())


def _units(node: Any, label: str, depth: int, memo: _Memo) -> Iterator[tuple[str, Any]]:
    """Split a file into conversations and the rest."""
    if depth > MAX_JSON_DEPTH:
        raise RecursionError
    if isinstance(node, list) and not _is_chat(node, memo):
        rest = []
        for item in node:
            if isinstance(item, (dict, list)) and _messages(item, memo):
                yield from _units(item, label, depth + 1, memo)
            else:
                rest.append(item)
        if rest:
            yield label, rest
        return
    if isinstance(node, dict) and not _message(node):
        # {"conversations": [...], "memories": [...]}: a holder, not a chat.
        holders = {k: v for k, v in node.items() if isinstance(v, list) and not _is_chat(v, memo) and _messages(v, memo)}
        if holders:
            for key, value in holders.items():
                yield from _units(value, f"{label}/{key}".strip("/"), depth + 1, memo)
            node = {k: v for k, v in node.items() if k not in holders}
            chats = [k for k, v in node.items() if isinstance(v, (dict, list)) and _messages(v, memo)]
            for key in chats:
                yield from _units(node[key], f"{label}/{key}".strip("/"), depth + 1, memo)
            yield from _units({k: v for k, v in node.items() if k not in chats}, label, depth + 1, memo)
            return
        if not _messages(node, memo):
            # Lists of records keep their own dates, so they go one by one.
            lists = {k: v for k, v in node.items() if isinstance(v, list) and any(isinstance(i, dict) for i in v)}
            for key, value in lists.items():
                yield f"{label}/{key}".strip("/"), value
            node = {k: v for k, v in node.items() if k not in lists}
        if not node:
            return
    yield label, node


def _is_chat(items: list, memo: _Memo) -> bool:
    """The items are single messages, also with one wrapper around each."""
    counts = [len(_messages(i, memo)) for i in items if isinstance(i, (dict, list))]
    return bool(counts) and max(counts) == 1 and sum(counts) * 2 >= len(items)


def _unit_sources(
    name: str, label: str, node: Any, file_day: datetime | None, at: datetime | None, memo: _Memo
) -> Iterator[Source]:
    base = f"{name}#{label}" if label else name
    messages = _messages(node, memo)
    if messages:
        messages = [m for m in messages if m.side and m.text.strip()]
        if all(m.at for m in messages):
            messages.sort(key=lambda m: m.at)  # type: ignore[arg-type,return-value]
        lines = [_line(m.side, m.text) for m in messages]
        if not any(line.startswith("User: ") for line in lines):
            return
        info = node if isinstance(node, dict) else {}
        lower = {str(k).lower(): v for k, v in info.items()}
        inner = next((v for v in info.values() if isinstance(v, dict) and ("title" in v or "id" in v)), {})
        lower = {**{str(k).lower(): v for k, v in inner.items()}, **lower}
        ident = next((str(lower[k]) for k in ("id", "uuid", "conversation_id") if lower.get(k)), "")
        title = next((lower[k] for k in ("title", "name", "subject") if isinstance(lower.get(k), str) and lower[k]), "")
        when = max((m.at for m in messages if m.at), default=None) or _date_of(lower) or file_day
        # The chat's own id names it: the file around it can have a new name.
        if len(ident) < 8:  # "1" is not the name of one chat in the world.
            ident = f"{base}/{ident or title}".rstrip("/")
        yield _source("import", ident, "\n\n".join(lines), when, title or _title(name), at)
        return
    # Records with dates of their own stay apart by day.
    days: dict[str, tuple[datetime | None, list[str]]] = {}
    for item in node if isinstance(node, list) else [node]:
        text = _record(item)
        if text:
            own = _date_of(item) if isinstance(item, dict) else None
            days.setdefault(own.date().isoformat() if own else "", (own or file_day, []))[1].append(text)
    for day, (when, lines) in days.items():
        yield _source("note", f"{base}@{day}" if day else base, "\n".join(lines), when, _title(name), at)


_NOISE = re.compile(
    r"https?://\S+|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f-]{20,}|[A-Za-z0-9+/_=-]{40,}|\d{4}-\d{2}-\d{2}T\S+", re.IGNORECASE
)


def _record(node: Any, depth: int = 0) -> str:
    """A value as text: ``key: value`` parts, without ids, links and times."""
    if depth > MAX_JSON_DEPTH:
        raise RecursionError
    if isinstance(node, str):
        return "" if _NOISE.fullmatch(node.strip()) else node.strip()
    if isinstance(node, bool):
        return "yes" if node else "no"
    if isinstance(node, (int, float)):
        return str(node)
    if isinstance(node, list):
        parts = [t for item in node if (t := _record(item, depth + 1))]
        plain = all(isinstance(i, (str, int, float)) for i in node) and sum(map(len, parts)) < 200
        return (", " if plain else "\n").join(parts)
    if not isinstance(node, dict):
        return ""
    parts = []
    for key, value in node.items():
        low = str(key).lower()
        if low in _DATE_KEYS or low in ("id", "uuid") or low.endswith(("_id", "_uuid")):
            continue
        text = _record(value, depth + 1)
        if text:
            # A record with one text needs no "text: " in front of it.
            parts.append(text if low in _TEXT_KEYS and isinstance(value, str) else f"{key}: {text}")
    flat = depth > 0 or len(parts) < 12
    return ("; " if flat and sum(map(len, parts)) < 400 else "\n").join(parts)


# -- CSV and HTML ------------------------------------------------------------------


def _csv_text(text: str, delimiter: str | None) -> str:
    """Each row as ``column: value`` parts, so a cell keeps its meaning."""
    try:
        dialect: Any = csv.excel_tab if delimiter else csv.Sniffer().sniff(text[:4_000], ",;\t|")
    except csv.Error:
        dialect = csv.excel
    rows = [r for r in csv.reader(io.StringIO(text, newline=""), dialect) if any(c.strip() for c in r)]
    if len(rows) < 2:
        return text
    head = [c.strip() for c in rows[0]]
    lines = []
    for row in rows[1:]:
        cells = [
            f"{head[i]}: {cell.strip()}" if i < len(head) and head[i] else cell.strip()
            for i, cell in enumerate(row) if cell.strip()
        ]
        lines.append("; ".join(cells))
    return "\n".join(lines)


class _Text(HTMLParser):
    _HIDDEN = {"script", "style", "template", "noscript", "svg"}
    _BLOCK = {
        "p", "div", "br", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "section", "article", "table",
        "ul", "ol", "blockquote", "pre", "dt", "dd", "title",
    }

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.parts: list[str] = []
        self._hidden = 0

    def handle_starttag(self, tag: str, attrs: Any) -> None:
        if tag in self._HIDDEN:
            self._hidden += 1
        elif tag in self._BLOCK:
            self.parts.append("\n- " if tag == "li" else "\n")
        elif tag in ("td", "th"):
            self.parts.append(" ")

    def handle_endtag(self, tag: str) -> None:
        if tag in self._HIDDEN:
            self._hidden = max(0, self._hidden - 1)
        elif tag in self._BLOCK:
            self.parts.append("\n")

    def handle_data(self, data: str) -> None:
        if not self._hidden:
            self.parts.append(re.sub(r"\s+", " ", data))


def _html_text(text: str) -> str:
    parser = _Text()
    parser.feed(text)
    parser.close()
    lines = (" ".join(line.split()) for line in "".join(parser.parts).split("\n"))
    return "\n".join(line for line in lines if line and line != "-")


__all__ = ["ReadLog", "exists", "read_bytes", "read_path", "workspace_path"]
