"""Topic files: Markdown in, the same Markdown out.

A file is a list of blocks. A bullet at the left margin is a fact; every other
line is text of the user that we do not understand. Both keep their bytes. Only
a bullet that changes is written again.
"""

from __future__ import annotations

import os
import re
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path, PurePosixPath

from ..memory_files import _write_atomic
from .text import one_line
from .types import USER, Row, TopicMemoryError

INDEX_NAME = "INDEX.md"
_ID = r"[0-9A-Za-z]{4,32}"
_META = re.compile(
    rf"[ \t]*<!--[ \t]*f:(?P<id>{_ID})(?P<rest>(?:[ \t]+[^\s<>]+)*)[ \t]*-->"
)
_BULLET = re.compile(r"^(?P<mark>[-*+][ \t]+)(?=\S)")
_FENCE = re.compile(r"^ {0,3}(```+|~~~+)")
_HEADING = re.compile(r"^(#{1,6})[ \t]+(.*?)[ \t]*#*[ \t]*$")
_RULE = re.compile(r"^(?:[-*+][ \t]*){3,}$")
#: A line that never continues the bullet above it.
_OWN_LINE = re.compile(r"^(?:[-*+][ \t]|#{1,6}[ \t]|```|~~~|[>|<]|\d+[.)][ \t]|---|===)")
_DAY = re.compile(r"^\d{4}-\d{2}-\d{2}$")


@dataclass
class Bullet:
    raw: str
    mark: str
    text: str
    history: bool
    id: str = ""
    date: str = ""
    source: str = ""
    until: str = ""
    by: str = ""
    conflict: str = ""
    #: Words of the comment that this version does not know. They stay.
    extra: tuple[str, ...] = ()

    @classmethod
    def parse(cls, raw: str, history: bool) -> "Bullet":
        mark = _BULLET.match(raw).group("mark")  # type: ignore[union-attr]
        body = raw[len(mark) :]
        match = _META.search(body)
        text = body if match is None else body[: match.start()] + body[match.end() :]
        out = cls(raw, mark, _clean(text), history)
        if match is None:
            return out
        out.id = match.group("id")
        extra: list[str] = []
        for word in match.group("rest").split():
            key, _, value = word.partition(":")
            if _DAY.match(word) and not out.date:
                out.date = word
            elif key == "s" and value:
                out.source = value
            elif key in ("until", "by", "conflict") and value:
                setattr(out, key, value)
            else:
                extra.append(word)
        out.extra = tuple(extra)
        return out

    def row(self, path: str) -> Row:
        return Row(
            id=self.id, path=path, text=self.text, date=self.date, source=self.source or USER,
            history=self.history, until=self.until, by=self.by, conflict=self.conflict,
        )

    def matches(self, row: Row) -> bool:
        return self.row(row.path) == row.but(entity="", attribute="", at="")

    def set(self, row: Row) -> None:
        """Take the values of ``row``. The user's own line layout stays when
        only the comment changes."""
        meta = _comment(row, self.extra)
        ending = self.raw[len(self.raw.rstrip("\r\n")) :]
        if row.text == self.text:
            old = _META.search(self.raw)
            if old:
                self.raw = self.raw[: old.start()] + " " + meta + self.raw[old.end() :]
            else:
                self.raw = self.raw.rstrip() + " " + meta + ending
        else:
            self.raw = f"{self.mark}{one_line(row.text)} {meta}{ending}"
        fresh = Bullet.parse(self.raw, row.history)
        self.__dict__.update(fresh.__dict__)


def _clean(text: str) -> str:
    """What the index holds of a line: one line, valid UTF-8."""
    return " ".join(text.split()).encode("utf-8", "replace").decode("utf-8")


def _comment(row: Row, extra: tuple[str, ...] = ()) -> str:
    words = [f"f:{row.id}"]
    if row.date:
        words.append(row.date)
    words.append(f"s:{row.source or USER}")
    for key, value in (("until", row.until), ("by", row.by), ("conflict", row.conflict)):
        if value:
            words.append(f"{key}:{value}")
    return "<!-- " + " ".join([*words, *extra]) + " -->"


class Document:
    """One parsed topic file."""

    def __init__(self, raw: str) -> None:
        self.blocks: list[str | Bullet] = []
        self.title = ""
        self.summary = ""
        self.newline = "\r\n" if "\r\n" in raw else "\n"
        self._parse(raw)

    def _parse(self, raw: str) -> None:
        lines = re.findall(r"[^\n]*\n|[^\n]+$", raw)
        history = False
        fence = ""
        i = 0
        if lines and lines[0].removeprefix("\ufeff").rstrip() == "---":
            # YAML front matter: its lists are not facts.
            end = next((n for n, x in enumerate(lines[1:], 1) if x.rstrip() == "---"), 0)
            self.blocks += lines[: end + 1]
            i = end + 1
        while i < len(lines):
            line = lines[i]
            i += 1
            plain = line.rstrip("\r\n").removeprefix("\ufeff")
            mark = _FENCE.match(plain)
            if fence:
                if mark and mark.group(1).startswith(fence):
                    fence = ""
                self.blocks.append(line)
                continue
            if mark:
                fence = mark.group(1)
                self.blocks.append(line)
                continue
            heading = _HEADING.match(plain)
            if heading:
                level, name = len(heading.group(1)), heading.group(2).strip()
                if level == 1 and not self.title:
                    self.title = name
                if level <= 2:
                    history = level == 2 and name.casefold() == "history"
            elif plain.startswith(">") and not self.summary and not self.bullets():
                self.summary = plain[1:].strip()
            if not _BULLET.match(line) or _RULE.match(plain):
                self.blocks.append(line)
                continue
            # The lines right below belong to the bullet, as in Markdown.
            while i < len(lines) and lines[i].strip() and not _OWN_LINE.match(lines[i]):
                line += lines[i]
                i += 1
            self.blocks.append(Bullet.parse(line, history))

    def render(self) -> str:
        return "".join(b if isinstance(b, str) else b.raw for b in self.blocks)

    def bullets(self) -> list[Bullet]:
        return [b for b in self.blocks if isinstance(b, Bullet)]

    def find(self, fact_id: str) -> Bullet | None:
        return next((b for b in self.bullets() if b.id == fact_id), None)

    def remove(self, fact_id: str) -> None:
        self.blocks = [b for b in self.blocks if isinstance(b, str) or b.id != fact_id]

    def put(self, row: Row, *, after: str = "") -> None:
        """Write ``row``: change its line, or add one. A line that changes
        between current and History moves there."""
        old = self.find(row.id)
        if old is not None and old.history == row.history:
            if not old.matches(row):
                old.set(row)
            return
        new = old or Bullet(self.newline, "- ", "", row.history)
        if old is not None:
            self.remove(row.id)
        new.set(row)
        if not new.raw.endswith("\n"):
            new.raw += self.newline
        at = self._slot(row.history, after)
        if at and not _text(self.blocks[at - 1]).endswith("\n"):
            self._append_newline(at - 1)
        self.blocks.insert(at, new)
        follower = self.blocks[at + 1] if at + 1 < len(self.blocks) else None
        if isinstance(follower, str) and follower.strip():
            self.blocks.insert(at + 1, self.newline)

    def _append_newline(self, at: int) -> None:
        block = self.blocks[at]
        if isinstance(block, str):
            self.blocks[at] = block + self.newline
        else:
            block.raw += self.newline

    def _slot(self, history: bool, after: str) -> int:
        """The index for a new bullet of this part of the file."""
        last = None
        for i, block in enumerate(self.blocks):
            if isinstance(block, Bullet) and block.history == history:
                last = i + 1
                if after and block.id == after:
                    return last
        if last is not None:
            return last
        heading = self._history_heading()
        if history:
            if heading is None:
                self._blank_end()
                self.blocks += [f"## History{self.newline}", self.newline]
                return len(self.blocks)
            return self._past_blank(heading + 1)
        if heading is not None:
            # Current facts stand above History, with one empty line between.
            if heading and _text(self.blocks[heading - 1]).strip():
                self.blocks.insert(heading, self.newline)
                heading += 1
            self.blocks.insert(heading, self.newline)
            return heading
        self._blank_end()
        return len(self.blocks)

    def _history_heading(self) -> int | None:
        for i, block in enumerate(self.blocks):
            if isinstance(block, str):
                match = _HEADING.match(block.rstrip("\r\n"))
                if match and len(match.group(1)) == 2 and match.group(2).casefold() == "history":
                    return i
        return None

    def _past_blank(self, at: int) -> int:
        if at < len(self.blocks) and not _text(self.blocks[at]).strip():
            return at + 1
        self.blocks.insert(at, self.newline)
        return at + 1

    def _blank_end(self) -> None:
        if not self.blocks:
            return
        if not _text(self.blocks[-1]).endswith("\n"):
            self._append_newline(len(self.blocks) - 1)
        if _text(self.blocks[-1]).strip():
            self.blocks.append(self.newline)

    def only_skeleton(self) -> bool:
        """No fact and no text besides title, summary and ``## History``."""
        if self.bullets():
            return False
        left = [b.strip().removeprefix("\ufeff") for b in self.blocks if isinstance(b, str) and b.strip()]
        known = {"## history", f"# {self.title}".casefold(), f"> {self.summary}".casefold()}
        return all(line.casefold() in known for line in left)

    def has_foreign_text(self) -> bool:
        """Text of the user that a merge of two topics would lose."""
        copy = Document("")
        copy.title, copy.summary = self.title, self.summary
        copy.blocks = [b for b in self.blocks if isinstance(b, str)]
        return not copy.only_skeleton()


def _text(block: str | Bullet) -> str:
    return block if isinstance(block, str) else block.raw


def new_document(title: str, summary: str) -> Document:
    head = f"# {one_line(title)}\n"
    if summary.strip():
        head += f"\n> {one_line(summary)}\n"
    return Document(head)


# -- paths -------------------------------------------------------------------


class TopicFiles:
    """The files below ``memory/topics/``. No path leaves that folder."""

    def __init__(self, root: Path) -> None:
        self.root = root

    def clean(self, path: str) -> str:
        """The checked relative path of a topic. ``.md`` may be left out."""
        raw = str(path or "").strip()
        pure = PurePosixPath(raw)
        parts = pure.parts
        if (
            not parts
            or pure.is_absolute()
            or "\\" in raw
            or any(ord(c) < 32 for c in raw)
            or any(p in ("..", ".") or p.startswith(".") for p in raw.split("/"))
        ):
            raise TopicMemoryError(f"not a topic path: {path!r}")
        if pure.suffix != ".md":
            pure = pure.with_name(pure.name + ".md")
        if pure.name.casefold() == INDEX_NAME.casefold():
            raise TopicMemoryError(f"{INDEX_NAME} is generated, not a topic")
        if any(len(p.encode()) > 200 for p in pure.parts):
            raise TopicMemoryError("the topic path is too long")
        return pure.as_posix()

    def absolute(self, path: str) -> Path:
        """Where ``path`` lies on the disk. A link out of the folder, or a
        file that is a link, is refused."""
        full = self.root / self.clean(path)
        root = self.root.resolve()
        if full.is_symlink() or not full.parent.resolve().is_relative_to(root):
            raise TopicMemoryError(f"the topic path leaves the memory folder: {path!r}")
        return full

    def read(self, path: str) -> str | None:
        """The text, byte for byte, or ``None`` when there is no file."""
        try:
            return self.absolute(path).read_bytes().decode("utf-8", "surrogateescape")
        except (FileNotFoundError, NotADirectoryError):
            return None

    def write(self, path: str, text: str) -> None:
        target = self.absolute(path)
        if any(0xDC80 <= ord(c) <= 0xDCFF for c in text):
            # Bytes that are not UTF-8. The shared writer cannot keep them.
            tmp = target.with_name(f".{target.name}.{os.getpid()}.tmp")
            tmp.write_bytes(text.encode("utf-8", "surrogateescape"))
            os.replace(tmp, target)
            return
        _write_atomic(target, text)

    def delete(self, path: str) -> None:
        target = self.absolute(path)
        target.unlink(missing_ok=True)
        folder = target.parent
        while folder != self.root:
            try:
                folder.rmdir()
            except OSError:
                return
            folder = folder.parent

    def scan(self) -> Iterator[tuple[str, os.stat_result]]:
        """Every topic file with its stat. Links and dot files are left out."""
        stack = [self.root]
        while stack:
            folder = stack.pop()
            try:
                entries = sorted(os.scandir(folder), key=lambda e: e.name)
            except FileNotFoundError:
                continue
            for entry in entries:
                if entry.name.startswith(".") or entry.is_symlink():
                    continue
                if entry.is_dir():
                    stack.append(Path(entry.path))
                elif entry.name.endswith(".md") and entry.name.casefold() != "index.md":
                    yield Path(entry.path).relative_to(self.root).as_posix(), entry.stat()


def slug(text: str, limit: int = 48) -> str:
    """A file name part. Letters of every script stay."""
    clean = re.sub(r"[\W_]+", "-", one_line(text).casefold()).strip("-")
    return clean[:limit].strip("-")


def model_path(raw: str) -> str:
    """A path that a model proposed, made safe: ``folder/topic.md``."""
    parts = [slug(p) for p in str(raw or "").replace("\\", "/").removesuffix(".md").split("/")]
    parts = [p for p in parts if p]
    if not parts:
        return ""
    if len(parts) == 1:
        parts.insert(0, "general")
    folder, name = parts[0], "-".join(parts[1:])[:80].strip("-")
    if name == "index":
        name = "overview"
    return f"{folder}/{name}.md"
