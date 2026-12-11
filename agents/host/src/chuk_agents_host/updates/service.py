"""The update service inside a running host (CHAT-263,
docs/agents/HOST_UPDATES.md).

A background thread that, every ``poll_interval`` seconds:

1. after a restart into a trial release: waits for the relay, runs the
   health probe (a no-op host frame + the executor), then commits the
   release or rolls back to the previous one and restarts;
2. every ``check_interval`` (or at once on ``update/poke``, the cloud
   rollout's nudge, or on the app's "install"): asks the release shelf for
   the newest release, verifies manifest and signature against the pinned
   keys, refuses anything not newer than the running version;
3. when the policy allows (``auto``, a cloud box, or the user pressed
   Install) and no task has run for two polls in a row: downloads the
   tarball, checks its hashes, unpacks and builds ``releases/<version>``,
   then asks the host to stop and restart; the ``current`` switch happens
   after the host stopped.

The app can only say ``status``, ``install``, ``check`` and ``policy``
(``auto`` / ``ask``). It never sends a version, a URL, code or a key.
"""

from __future__ import annotations

import json
import os
import random
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Sequence

from .installer import Installer, Running, UpdateBusy
from .keys import PlaceholderKeysError, pinned_keys
from .release import (
    MAX_MANIFEST_BYTES,
    MAX_SIGNATURE_BYTES,
    MAX_TARBALL_BYTES,
    Manifest,
    ReleaseError,
    Version,
    verify_release,
    verify_tarball,
)
from .source import Candidate, ReleaseSource

#: ``host_route.capabilities``: this host takes ``host_update`` frames.
UPDATE_CAPABILITY = "host_update"
#: The one app frame type (``action``: status | install | check | policy).
UPDATE_FRAME = "host_update"
#: The answer, also sent on its own when something changes.
STATUS_FRAME = "host_update_status"
#: The exit code that tells cmd_run "restart me" (systemd restarts on any).
RESTART_EXIT_CODE = 75

POLICIES = ("auto", "ask")
_ANY_NEXT = "next"
ACTIONS = ("status", "install", "check", "policy")
#: A version that failed this often is never tried again (a higher one is).
MAX_FAILURES = 2

CHECK_INTERVAL = 6 * 3600.0
POLL_INTERVAL = 60.0
HEALTH_TIMEOUT = 180.0


@dataclass
class _Pending:
    manifest: Manifest
    signature: bytes
    candidate: Candidate


class HostUpdateService:
    def __init__(
        self,
        *,
        running: Running,
        installer: Installer | None,
        source: ReleaseSource,
        is_idle: Callable[[], bool],
        relay_state: Callable[[], bool | None],
        health_probe: Callable[[], tuple[bool, str]],
        request_restart: Callable[[Callable[[], None] | None], None],
        can_restart: bool,
        cloud: bool = False,
        notify: Callable[[dict], None] | None = None,
        keys_provider: Callable[[], Sequence[bytes]] = pinned_keys,
        log: Callable[[str], None] = lambda _m: None,
        clock: Callable[[], float] = time.time,
        check_interval: float = CHECK_INTERVAL,
        poll_interval: float = POLL_INTERVAL,
        health_timeout: float = HEALTH_TIMEOUT,
        first_check_delay: float | None = None,
    ) -> None:
        self.running = running
        self.installer = installer
        self._source = source
        self._is_idle = is_idle
        self._relay_state = relay_state
        self._health_probe = health_probe
        self._request_restart = request_restart
        self._can_restart = can_restart
        self._cloud = cloud
        self._notify = notify
        self._keys_provider = keys_provider
        self._log = log
        self._clock = clock
        self._check_interval = check_interval
        self._poll_interval = poll_interval
        self._health_timeout = health_timeout
        self._lock = threading.RLock()
        self._wake = threading.Event()
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._state = "idle"
        self._detail = ""
        self._pending: _Pending | None = None
        #: The version the user approved ("Install"), or ANY_NEXT for "the
        #: one the next check finds" when none was shown yet.
        self._approved: str | None = None
        self._force_check = False
        self._idle_streak = 0
        self._probation_started: float | None = None
        self._relay_seen = False
        self._keys_warned = False
        delay = first_check_delay if first_check_delay is not None else random.uniform(120, 600)
        self._next_check = clock() + delay
        self._store = self._load_state()
        self._disabled_reason = self._why_disabled()
        if self._disabled_reason:
            self._state = "disabled"
            self._detail = self._disabled_reason

    # -- state file --------------------------------------------------------

    @property
    def _state_path(self) -> Path | None:
        if self.installer is None:
            return None
        return self.installer.layout.update_dir / "state.json"

    def _load_state(self) -> dict:
        path = self._state_path
        data: dict = {}
        if path is not None:
            try:
                loaded = json.loads(path.read_text(encoding="utf-8"))
                if isinstance(loaded, dict):
                    data = loaded
            except (OSError, ValueError):
                pass
        if data.get("policy") not in POLICIES:
            data["policy"] = "auto"
        if not isinstance(data.get("failures"), dict):
            data["failures"] = {}
        return data

    def _save_state(self) -> None:
        path = self._state_path
        if path is None:
            return
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_name(f".state.{os.getpid()}.tmp")
        tmp.write_text(json.dumps(self._store, indent=2, sort_keys=True), encoding="utf-8")
        os.replace(tmp, path)

    @property
    def policy(self) -> str:
        return "auto" if self._cloud else self._store.get("policy", "auto")

    def _why_disabled(self) -> str:
        if self.running.mode == "dev" or self.installer is None:
            return "developer checkout: updates are off"
        return ""

    # -- what the app sees ---------------------------------------------------

    def floor(self) -> Version:
        """Never install at or below this: the running version or the highest
        version this state directory ever committed, whichever is higher. A
        legacy swap, a reinstall or a broken release.json cannot lower it."""
        floor = self.running.version
        try:
            stored = Version.parse(self._store.get("max_installed", "0.0.0"))
        except ReleaseError:
            stored = floor
        return max(floor, stored)

    def _raise_floor(self, version: Version) -> None:
        with self._lock:
            if version > self.floor() or "max_installed" not in self._store:
                self._store["max_installed"] = str(max(version, self.floor()))
                self._save_state()

    def _latest_newer(self) -> str | None:
        latest = self._latest()
        try:
            return latest if latest and Version.parse(latest) > self.floor() else None
        except ReleaseError:
            return None

    def _latest(self) -> str | None:
        latest = self._store.get("latest")
        return latest if isinstance(latest, str) else None

    def route_info(self) -> dict:
        """The ``host_release`` object of ``host_route``."""
        with self._lock:
            latest = self._latest()
            available = False
            if latest:
                try:
                    available = Version.parse(latest) > self.floor()
                except ReleaseError:
                    available = False
            return {
                "version": str(self.running.version),
                "git_sha": self.running.git_sha,
                "latest": latest,
                "update_available": available and self._state != "disabled",
                "policy": self.policy,
                "managed": self._cloud,
                "state": self._state,
            }

    def status_frame(self) -> dict:
        with self._lock:
            info = self.route_info()
            result = self._store.get("last_result")
            return {
                "type": STATUS_FRAME,
                **info,
                "detail": self._detail,
                "last_result": result if isinstance(result, dict) else None,
            }

    def _set_state(self, state: str, detail: str = "") -> None:
        with self._lock:
            changed = (state, detail) != (self._state, self._detail)
            self._state, self._detail = state, detail
        if changed and self._notify is not None:
            try:
                self._notify(self.status_frame())
            except Exception as exc:  # noqa: BLE001 - a dead app link must not stop updates
                self._log(f"update: could not report the status: {type(exc).__name__}")

    def _record_result(self, ok: bool, to: str, detail: str, *, count: bool = True) -> None:
        with self._lock:
            self._store["last_result"] = {
                "ok": ok,
                "from": str(self.running.version),
                "to": to,
                "at": int(self._clock()),
                "detail": detail[:300],
            }
            if not ok and count:
                failures = self._store["failures"]
                failures[to] = int(failures.get(to, 0)) + 1
            self._save_state()

    # -- the app's frame -------------------------------------------------------

    def handle_frame(self, payload: dict) -> dict:
        action = payload.get("action") if isinstance(payload, dict) else None
        if action not in ACTIONS:
            frame = self.status_frame()
            frame["error"] = "unknown action"
            return frame
        if action == "policy":
            policy = payload.get("policy")
            if policy not in POLICIES:
                frame = self.status_frame()
                frame["error"] = "policy must be auto or ask"
                return frame
            if self._cloud:
                frame = self.status_frame()
                frame["error"] = "a cloud computer always updates by itself"
                return frame
            with self._lock:
                self._store["policy"] = policy
                self._save_state()
            self._log(f"update: policy is now {policy}")
        elif action == "install":
            # "Install the latest signed release": nothing else is taken
            # from the frame.
            with self._lock:
                # Bound to what the app showed: the latest verified version.
                # A different version found later needs a new OK.
                self._approved = self._latest_newer() or _ANY_NEXT
                self._force_check = True
            self._log(f"update: the app asked to install {self._approved}")
            self._wake.set()
        elif action == "check":
            with self._lock:
                self._force_check = True
            self._wake.set()
        return self.status_frame()

    def reset_failures(self) -> None:
        """``agents-host update reset-failures``: try every version again."""
        with self._lock:
            self._store["failures"] = {}
            self._save_state()

    def note_relay_connected(self) -> None:
        self._relay_seen = True
        if self._probation_started is not None:
            self._wake.set()

    # -- lifecycle ---------------------------------------------------------------

    def apply_now(self) -> str:
        """``agents-host update apply``: check and install at once, with no
        policy and no idle wait (the caller made sure nothing runs). Returns
        the final state."""
        if self._disabled_reason:
            return "disabled"
        self._check()
        if self._pending is not None:
            self._approved = str(self._pending.manifest.version)
            self._apply(self._pending)
        return self._state

    def start(self) -> None:
        if self._thread is not None or self._disabled_reason:
            return
        self._thread = threading.Thread(target=self._loop, name="agents-host-update", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        self._wake.set()

    def _loop(self) -> None:
        try:
            self.on_boot()
        except Exception as exc:  # noqa: BLE001 - the host must keep running
            self._log(f"update: boot check failed: {type(exc).__name__}: {exc}")
        while not self._stop.is_set():
            try:
                self.tick()
            except Exception as exc:  # noqa: BLE001
                self._log(f"update: {type(exc).__name__}: {exc}")
                self._set_state("failed", str(exc)[:200])
            self._wake.wait(self._poll_interval)
            self._wake.clear()

    # -- after a restart ---------------------------------------------------------

    def on_boot(self) -> None:
        """Before anything else: did the launcher give up on a release, and
        is this start the trial of a new one?"""
        installer = self.installer
        if installer is None or self._disabled_reason:
            return
        given_up = installer.take_guard_rollback()
        if given_up:
            self._log(f"update: release {given_up} did not start; back on {self.running.version}")
            self._record_result(False, given_up, "the new version did not start")
            self._set_state("rolled_back", f"{given_up} did not start")
        trial = installer.trial()
        if trial is None:
            if self.running.mode == "release":
                self._raise_floor(self.running.version)
            return
        if trial != str(self.running.version):
            # The trial is not us: a rollback already happened.
            installer.clear_trial()
            return
        self._probation_started = self._clock()
        self._set_state("checking_health", f"checking {trial}")
        self._log(f"update: started {trial} on trial; checking health")

    def _probation(self) -> None:
        installer = self.installer
        assert installer is not None and self._probation_started is not None
        version = str(self.running.version)
        expected = self._relay_state()
        relay_ok = expected is None or expected or self._relay_seen
        timed_out = self._clock() - self._probation_started >= self._health_timeout
        if not relay_ok and not timed_out:
            return  # wait for the relay
        ok, detail = (False, "the relay did not connect") if not relay_ok else self._probe()
        self._probation_started = None
        if ok:
            installer.commit()
            self._raise_floor(self.running.version)
            self._record_result(True, version, "updated")
            self._log(f"update: {version} is healthy; update done")
            self._set_state("up_to_date", f"updated to {version}")
            return
        self._log(f"update: {version} failed its health check ({detail}); rolling back")
        # Only a failure of the verified code itself counts. A relay that does
        # not come back may be the network or a hostile relay: tried again.
        self._record_result(False, version, detail, count=relay_ok)
        if installer.rollback():
            self._set_state("rolled_back", detail)
            self._request_restart(None)
        else:
            self._set_state("failed", f"{detail}; no previous release to go back to")

    def _probe(self) -> tuple[bool, str]:
        try:
            return self._health_probe()
        except Exception as exc:  # noqa: BLE001
            return False, f"health probe raised {type(exc).__name__}"

    # -- the poll ----------------------------------------------------------------

    def tick(self) -> None:
        if self._disabled_reason:
            return
        if self._probation_started is not None:
            self._probation()
            return
        if self._state in ("restarting",):
            return
        poke = self.installer.layout.update_dir / "poke" if self.installer else None
        if poke is not None and poke.exists():
            poke.unlink(missing_ok=True)
            self._log("update: nudged to check now")
            self._force_check = True
        now = self._clock()
        if self._force_check or now >= self._next_check:
            self._force_check = False
            self._next_check = now + self._check_interval + random.uniform(0, 600)
            self._check()
        if self._pending is not None:
            self._maybe_apply()

    def _keys(self) -> Sequence[bytes] | None:
        try:
            return self._keys_provider()
        except PlaceholderKeysError as exc:
            if not self._keys_warned:
                self._log(f"update: {exc}")
                self._keys_warned = True
            self._set_state("no_keys", "release keys are not pinned yet")
            return None

    def _check(self) -> None:
        keys = self._keys()
        if keys is None:
            return
        self._set_state("checking")
        candidates = self._source.candidates()
        failures = self._store["failures"]
        floor = self.floor()
        for cand in candidates:
            if not cand.version > floor:
                break
            if int(failures.get(str(cand.version), 0)) >= MAX_FAILURES:
                continue
            try:
                manifest_raw = self._source.fetch_small(cand.manifest_url, MAX_MANIFEST_BYTES)
                signature = self._source.fetch_small(cand.signature_url, MAX_SIGNATURE_BYTES)
                manifest = verify_release(
                    manifest_raw, signature, None, keys=keys, running=floor
                )
                if manifest.version != cand.version:
                    raise ReleaseError("manifest version differs from its tag")
            except ReleaseError as exc:
                self._log(f"update: release {cand.version} refused: {exc}")
                continue
            with self._lock:
                self._pending = _Pending(manifest, signature, cand)
                if self._approved == _ANY_NEXT:
                    self._approved = str(manifest.version)
                self._store["latest"] = str(manifest.version)
                self._store["last_check"] = int(self._clock())
                self._save_state()
            self._set_state("available", f"{manifest.version} is available")
            return
        with self._lock:
            self._pending = None
            self._store["last_check"] = int(self._clock())
            try:
                stale = Version.parse(self._latest() or "0.0.0") <= floor
            except ReleaseError:
                stale = True
            if stale:
                self._store["latest"] = str(self.running.version)
            self._save_state()
        self._set_state("up_to_date")

    def _maybe_apply(self) -> None:
        pending = self._pending
        assert pending is not None
        if self.policy == "ask" and self._approved != str(pending.manifest.version):
            self._set_state("available", f"{pending.manifest.version} waits for your OK")
            return
        if not self._is_idle():
            self._idle_streak = 0
            self._set_state("waiting_idle", "waiting until no task runs")
            return
        self._idle_streak += 1
        if self._idle_streak < 2:
            self._set_state("waiting_idle", "waiting until no task runs")
            return
        self._apply(pending)

    def _apply(self, pending: _Pending) -> None:
        installer = self.installer
        assert installer is not None
        version = pending.manifest.version
        try:
            with installer.lock():
                self._set_state("downloading", f"downloading {version}")
                dest = installer.layout.downloads / str(version)
                dest.mkdir(parents=True, exist_ok=True)
                tarball = dest / pending.manifest.tarball
                self._source.fetch_file(pending.candidate.tarball_url, tarball, MAX_TARBALL_BYTES)
                verify_tarball(pending.manifest, tarball)
                self._set_state("installing", f"installing {version}")
                installer.install(pending.manifest, pending.signature, tarball)
        except UpdateBusy:
            self._set_state("waiting_idle", "another update is running")
            return
        except ReleaseError as exc:
            self._log(f"update: {version} could not be installed: {exc}")
            # A file that does not match the signed manifest counts against
            # the version; a failed build (network, disk) is tried again.
            # Never counted: a bad download or a failed build is blamed on the
            # shelf or the network (anyone who can serve a broken tarball next
            # to a valid manifest could otherwise block a security fix).
            self._record_result(False, str(version), str(exc), count=False)
            self._pending = None
            self._set_state("failed", str(exc)[:200])
            return
        self._approved = None
        self._pending = None
        if not self._can_restart:
            # Not under systemd: nothing would start us again. The release
            # stays ready; the switch waits for `agents-host update apply`.
            self._set_state("ready", f"{version} is ready; restart the host service to use it")
            return
        if not self._is_idle():
            # A task came in while we built: wait for the next quiet moment.
            self._pending = pending
            self._idle_streak = 0
            self._set_state("waiting_idle", "waiting until no task runs")
            return
        self._log(f"update: restarting into {version}")
        self._set_state("restarting", f"restarting into {version}")

        def switch() -> None:
            installer.switch(version)

        self._request_restart(switch)


def build_update_service(
    *,
    is_idle: Callable[[], bool],
    relay_state: Callable[[], bool | None],
    health_probe: Callable[[], tuple[bool, str]],
    request_restart: Callable[[Callable[[], None] | None], None],
    notify: Callable[[dict], None] | None,
    log: Callable[[str], None],
    module_file: str | None = None,
    environ: dict | None = None,
) -> HostUpdateService:
    """The service for this process: where it runs from, whether systemd
    restarts it (``INVOCATION_ID``), whether it is a cloud box
    (``AGENTS_HOST_KIND=cloud``). ``AGENTS_AUTO_UPDATE=0`` switches it off."""
    from .installer import Installer, Layout, Running, detect_running, ensure_launcher_guard
    from .source import GitHubReleaseSource

    env = os.environ if environ is None else environ
    running = detect_running(module_file or __file__)
    if env.get("AGENTS_AUTO_UPDATE", "1") == "0":
        running = Running("dev", None, running.version, running.git_sha)
    installer = Installer(running.layout, log=log) if running.layout is not None else None
    if installer is not None and running.mode == "legacy":
        # An install.sh from before CHAT-263 wrote a launcher without the
        # start guard. Add it before the first switch needs it.
        ensure_launcher_guard(Path.home() / ".local" / "bin" / "agents-host", running.layout.root, log)
    return HostUpdateService(
        running=running,
        installer=installer,
        source=GitHubReleaseSource(),
        is_idle=is_idle,
        relay_state=relay_state,
        health_probe=health_probe,
        request_restart=request_restart,
        can_restart=bool(env.get("INVOCATION_ID")),
        cloud=env.get("AGENTS_HOST_KIND") == "cloud",
        notify=notify,
        log=log,
    )
