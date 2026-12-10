"""The persistent shell channel (CHAT-238).

The loop is plain bash, so most of it is tested here against a LOCAL
``bash -c SERVER`` (no docker): framing, bytes, secrets, exit codes, signal
dispositions, process groups. ``test_docker_channel.py`` covers the wiring
into :class:`DockerEnvironment` against a real daemon.
"""

from __future__ import annotations

import os
import signal
import threading
import time

import pytest

from chuk_agents_sandbox.shell_channel import (
    SERVER,
    ChannelError,
    ChannelTimeout,
    ShellChannel,
    channel_enabled,
    decode_text,
)


@pytest.fixture()
def channel(tmp_path, monkeypatch):
    monkeypatch.setenv("TMPDIR", str(tmp_path))
    ch = ShellChannel(["bash", "-c", SERVER])
    ch.start()
    try:
        yield ch
    finally:
        ch.close()


def test_plain_command_and_exit_code(channel):
    assert channel.run("echo hi") == (0, b"hi\n", b"")
    assert channel.run("echo oops >&2; exit 7") == (7, b"", b"oops\n")


def test_bytes_survive_unchanged(channel):
    rc, out, err = channel.run(r"printf 'h\xc3\xa9\0x\r\n'; printf 'e\0' >&2")
    assert rc == 0
    assert out == b"h\xc3\xa9\x00x\r\n"
    assert err == b"e\x00"


def test_output_without_trailing_newline_and_trailing_blank_lines(channel):
    assert channel.run("printf x")[1] == b"x"
    assert channel.run(r"printf 'x\n\n\n'")[1] == b"x\n\n\n"


def test_large_output_and_large_script(channel):
    rc, out, _ = channel.run("head -c 3000000 /dev/zero | tr '\\0' y")
    assert rc == 0 and len(out) == 3_000_000 and set(out) == {ord("y")}
    # Over the 64 KiB pipe-read limit of the loop (read in blocks via a
    # file), under the kernel's 128 KiB cap on one argv string, which the
    # one-shot ``docker exec ... bash -c`` always had too.
    big = "x" * 100_000
    rc, out, _ = channel.run(f"v='{big}'; printf %s \"${{#v}}\"")
    assert (rc, out) == (0, b"100000")


def test_many_requests_in_a_row_keep_framing(channel):
    for i in range(50):
        assert channel.run(f"echo {i}; echo e{i} >&2") == (0, f"{i}\n".encode(), f"e{i}\n".encode())


def test_secrets_reach_one_command_only(channel):
    rc, out, _ = channel.run("echo \"[$TOKEN_X]\"", env={"TOKEN_X": "s3 cr\net"})
    assert (rc, out) == (0, b"[s3 cr\net]\n")
    # The next command, and the loop itself, do not have it.
    assert channel.run("echo \"[${TOKEN_X-unset}]\"")[1] == b"[unset]\n"


def test_stdin_is_empty(channel):
    assert channel.run("cat; echo done") == (0, b"done\n", b"")


def test_the_command_cannot_write_into_the_protocol(channel):
    # fd 3/4 are the loop's request/reply pipes; the command never has them.
    rc, _, err = channel.run("echo junk >&4")
    assert rc != 0 and b"Bad file descriptor" in err
    assert channel.run("echo ok") == (0, b"ok\n", b"")


def test_sigpipe_and_sigint_keep_their_defaults(channel):
    # A command that relies on SIGPIPE ends; one that is sent SIGINT dies of it.
    assert channel.run("yes | head -2") == (0, b"y\ny\n", b"")
    rc, _, _ = channel.run("kill -INT $$; sleep 2")
    assert rc == 128 + signal.SIGINT


def test_locale_of_the_command_is_untouched(tmp_path, monkeypatch):
    monkeypatch.setenv("TMPDIR", str(tmp_path))
    monkeypatch.setenv("LC_ALL", "C.UTF-8")
    ch = ShellChannel(["bash", "-c", SERVER])
    ch.start()
    try:
        assert ch.run('echo "$LC_ALL"')[1] == b"C.UTF-8\n"
        # Byte lengths are right for multibyte text in a UTF-8 locale.
        assert ch.run("printf 'äöü'")[1] == "äöü".encode()
    finally:
        ch.close()
    monkeypatch.delenv("LC_ALL")
    ch = ShellChannel(["bash", "-c", SERVER])
    ch.start()
    try:
        assert ch.run('echo "${LC_ALL-unset}"')[1] == b"unset\n"
    finally:
        ch.close()


def test_a_left_behind_background_process_does_not_hold_the_reply(channel):
    start = time.monotonic()
    rc, out, _ = channel.run("sleep 5 & echo started")
    assert (rc, out) == (0, b"started\n")
    assert time.monotonic() - start < 3


def test_timeout_then_kill_by_process_group_then_reply(channel):
    with pytest.raises(ChannelTimeout):
        channel.run("echo partial; sleep 30 & wait", timeout=0.5)
    pid = channel.child_pid
    assert pid and pid > 1
    # The whole group, including the backgrounded sleep, goes.
    os.killpg(pid, signal.SIGKILL)
    rc, out, _ = channel.run_reply(grace=5)
    assert rc == 128 + signal.SIGKILL and out == b"partial\n"
    with pytest.raises(ProcessLookupError):
        os.killpg(pid, 0)
    assert channel.run("echo again") == (0, b"again\n", b"")


def test_child_pid_is_known_while_the_command_runs(channel):
    seen: dict = {}

    def watch():
        for _ in range(100):
            if channel.child_pid:
                seen["pid"] = channel.child_pid
                os.killpg(channel.child_pid, signal.SIGTERM)
                return
            time.sleep(0.02)

    threading.Thread(target=watch, daemon=True).start()
    rc, _, _ = channel.run("sleep 20", timeout=10)
    assert seen.get("pid") and rc == 128 + signal.SIGTERM
    assert channel.child_pid is None


def test_a_dead_loop_is_a_channel_error(channel):
    os.kill(channel.pid, signal.SIGKILL)
    with pytest.raises(ChannelError):
        channel.run("echo hi", timeout=5)


def test_start_fails_cleanly_when_the_loop_cannot_run():
    ch = ShellChannel(["false"])
    with pytest.raises(ChannelError):
        ch.start()
    assert not ch.alive


def test_try_acquire_is_exclusive(channel):
    assert channel.try_acquire()
    try:
        assert not channel.try_acquire()
    finally:
        channel.release()


def test_decode_text_matches_text_mode_newlines():
    assert decode_text(b"a\r\nb\rc\n") == "a\nb\nc\n"
    assert decode_text(b"\xff") == "�"


def test_channel_switch(monkeypatch):
    monkeypatch.delenv("AGENTS_SANDBOX_CHANNEL", raising=False)
    assert channel_enabled()
    for value in ("0", "off", "false", "no"):
        monkeypatch.setenv("AGENTS_SANDBOX_CHANNEL", value)
        assert not channel_enabled()
