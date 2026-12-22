"""Edits of the user in the topic files go into the index.

Also the way back after a lost index: every line is then unknown and is read
from its comment."""

from __future__ import annotations

import os

from .files import Bullet, Document
from .store import Edit, Store, _json
from .text import digest, new_id, now
from .types import USER, Row


def changed_files(store: Store) -> tuple[dict[str, os.stat_result], set[str]]:
    """``(new or changed files, files that are gone)``, from the stat only."""
    known = {p: (m, s) for p, m, s in store.index.all("SELECT path, mtime, size FROM topics")}
    changed: dict[str, os.stat_result] = {}
    for path, stat in store.files.scan():
        if known.pop(path, None) != (stat.st_mtime_ns, stat.st_size):
            changed[path] = stat
    return changed, set(known)


def sync(store: Store) -> int:
    """Read the changed files, locked. Returns the number of changed facts."""
    store.recover()
    store.sources.register_files()
    changed, gone = changed_files(store)
    if not changed and not gone:
        return 0
    docs: dict[str, tuple[str, Document]] = {}
    for path in changed:
        raw = store.files.read(path)
        if raw is None:
            continue
        known = store.index.one("SELECT hash FROM topics WHERE path=?", (path,))
        if known and known[0] == digest(raw):
            store.index.run(
                "UPDATE topics SET mtime=?, size=? WHERE path=?",
                (changed[path].st_mtime_ns, changed[path].st_size, path),
            )
            continue
        docs[path] = (raw, Document(raw))
    if not docs and not gone:
        return 0
    return _Sync(store, docs, gone).run()


class _Sync:
    def __init__(self, store: Store, docs: dict[str, tuple[str, Document]], gone: set[str]) -> None:
        self.store = store
        self.docs = docs
        self.gone = gone
        #: A new index reads old lines; that is no change by the user.
        self.fresh = store.index.one("SELECT 1 FROM facts LIMIT 1") is None
        self.taken: set[str] = set()
        self.edits: list[tuple[str, Edit]] = []
        self.quotes: list[tuple[str, str, str, str]] = []
        self.count = 0
        self.settled: list[str] = []

    def run(self) -> int:
        store = self.store
        for path, (_, doc) in self.docs.items():
            for bullet in doc.bullets():
                if bullet.text:
                    self._line(path, bullet)
        self._lost()
        # The files first: ids without index rows are read again next time.
        for path, (raw, doc) in self.docs.items():
            text = doc.render()
            if text != raw:
                if store.files.read(path) != raw:
                    # Saved again in this moment; the next sync takes it.
                    continue
                store.files.write(path, text)
            store.note_file(path, text, doc)
        with store.index.write():
            for op, edit in self.edits:
                if edit.after:
                    store.index.put(edit.after)
                elif edit.before:
                    store.index.remove(edit.before.id)
                if op:
                    self._note(op, edit)
            for path in self.gone:
                store.index.run("DELETE FROM topics WHERE path=?", (path,))
            for item in self.quotes:
                store.add_evidence(*item)
        for fact_id in self.settled:
            rest = store.unlink(fact_id, gone=store.index.get(fact_id) is None)
            if rest:
                store.commit("edit", USER, rest)
        return self.count

    def _note(self, op: str, edit: Edit) -> None:
        self.store.index.run(
            "INSERT INTO journal(id, at, op, source, rows, extra, state) VALUES(?, ?, ?, ?, ?, '{}', 'done')",
            (new_id(), now(), op, USER, _json([edit.pack()])),
        )

    def _elsewhere(self, path: str, bullet: Bullet, row: Row | None) -> bool:
        """The same id is also on another line: this one is a copy."""
        if bullet.id in self.taken:
            return True
        if row is None or row.path == path or row.path in self.gone:
            return False
        other = self.docs.get(row.path)
        return other is None or other[1].find(row.id) is not None

    def _line(self, path: str, bullet: Bullet) -> None:
        today = now()[:10]
        old = self.store.index.get(bullet.id) if bullet.id else None
        if bullet.id and self._elsewhere(path, bullet, old):
            bullet.id, old = "", None
            bullet.source, bullet.date, bullet.until, bullet.by, bullet.conflict = USER, today, "", "", ""
        op = ""
        if not bullet.id:
            bullet.source, bullet.date = USER, bullet.date or today
            row = bullet.row(path).but(id=new_id())
            op = "new"
        elif old is None:
            row = bullet.row(path)
            if row.source != USER:
                quote = self.store.sources.quote_for(row.source, row.text)
                self.quotes.append((row.id, row.source, quote, row.date))
        else:
            row = bullet.row(path).but(entity=old.entity, attribute=old.attribute, at=old.at)
            if row.text != old.text:
                # Who changes a line has also settled its conflict.
                row = row.but(source=USER, conflict="")
                if row.date == old.date and not row.history:
                    row = row.but(date=today)
                op = "edit"
                self.settled.append(row.id)
            elif row != old:
                op = "move" if row.path != old.path else "edit"
        if row.history and not row.until:
            row = row.but(until=today)
        elif not row.history and (row.until or row.by):
            # The user took the line back out of History.
            row = row.but(until="", by="")
        if not bullet.matches(row):
            bullet.set(row)
        self.taken.add(row.id)
        if row != old:
            self.edits.append(("" if self.fresh else op, Edit(old, row)))
            self.count += 1

    def _lost(self) -> None:
        """Lines that the user deleted."""
        paths = [*self.docs, *self.gone]
        for start in range(0, len(paths), 500):
            part = paths[start : start + 500]
            marks = ", ".join("?" * len(part))
            for row in self.store.index.rows(f"path IN ({marks})", part):
                if row.id not in self.taken:
                    self.edits.append(("delete", Edit(row, None)))
                    self.count += 1
                    self.settled.append(row.id)
