"""Independent account devices; no cloned identity and no shared replay guard."""

import base64
import json

import pytest
from chuk_agents_crypto import ApprovedDevices, AgentsFrameOpener, AgentsFrameSealer
from chuk_agents_crypto.device_keys import DeviceIdentity
from chuk_agents_crypto.frame import AgentsFrameRejected
from chuk_agents_host.controller_sessions import ControllerSessions, b64, mac, transcript
from chuk_agents_host.pairing_store import HostTrust
from chuk_agents_host.cloud_party import _OpenedFrames


def controller(host, device, identity=None):
    identity = identity or DeviceIdentity.generate()
    request = dict(
        type="controller_resume",
        channel="shared",
        device_id=device,
        public_key=identity.export_public_key_base64(),
        client_nonce=b64(bytes(range(32))),
    )
    challenge = host.challenge(request)
    signed = transcript(
        "shared",
        device,
        request["public_key"],
        request["client_nonce"],
        challenge["host_nonce"],
    )
    host.identity.public_key.verify(
        base64.b64decode(challenge["signature"]), b"cowork/controller/host/" + signed
    )
    proof = dict(
        connection=challenge["connection"],
        proof=b64(mac(host.trust.channel_key, "cowork/controller/approve/", signed)),
        signature=b64(identity.sign(b"cowork/controller/device/" + signed)),
    )
    ready = host.confirm(proof)
    key = mac(host.trust.channel_key, "cowork/controller/traffic/", signed)
    assert ready["proof"] == b64(mac(key, "cowork/controller/ready/", signed))
    approved = ApprovedDevices.empty()
    approved.approve("host", host.identity.public_key)
    return (
        identity,
        proof,
        AgentsFrameSealer(
            channel_key=key, key_version=1, device_id=device, signing_identity=identity
        ),
        AgentsFrameOpener(channel_key=key, key_version=1, approved_devices=approved),
    )


@pytest.fixture
def host():
    desktop = DeviceIdentity.generate()
    return ControllerSessions(
        HostTrust("shared", b"x" * 32, "desktop", desktop.public_key),
        DeviceIdentity.generate(),
        "host",
    )


def test_two_devices_reconnect_and_broadcast(host):
    desktop = controller(host, "desktop")
    phone = controller(host, "phone")
    assert desktop[0].public_key_bytes() != phone[0].public_key_bytes()
    assert host.open(desktop[2].seal(b'{"type":"agent_create"}'))
    assert host.open(phone[2].seal(b'{"type":"agent_list"}'))
    batch = host.seal(b'{"type":"agent_list","agents":[{"id":"new"}]}')
    assert batch.broadcast
    for item, client in zip(batch.frames, [desktop, phone]):
        assert (
            json.loads(client[3].open(base64.b64decode(item["frame"])))["agents"][0][
                "id"
            ]
            == "new"
        )
    # Research #117: the shared read position reaches every device too.
    assert host.seal(b'{"type":"thread_read_state","threads":[]}').broadcast
    assert not host.seal(b'{"type":"done"}').broadcast
    old = phone[2].seal(b'{"type":"stop"}')
    controller(host, "phone", phone[0])
    # A second connection of the phone leaves its first one usable, until the
    # relay says no controller is attached.
    assert host.open(old)
    host.forget_older()
    with pytest.raises(AgentsFrameRejected):
        host.open(phone[2].seal(b'{"type":"stop"}'))
    assert host.open(desktop[2].seal(b'{"type":"agent_list"}'))


def test_second_connection_of_one_device_does_not_end_the_first(host):
    """The app recovers its login through a second connection with its own
    device id and closes it at once. The main connection must keep working:
    on 2026-11-13 the host dropped every later message as deviceNotApproved."""
    identity = DeviceIdentity.generate()
    main = controller(host, "desktop", identity)
    recovery = controller(host, "desktop", identity)
    assert host.open(main[2].seal(b'{"type":"task"}'))
    _, opened_by = host.open_with_session(
        recovery[2].seal(b'{"type":"controller_close"}')
    )
    host.close("desktop", opened_by)
    assert host.open(main[2].seal(b'{"type":"task","n":2}'))
    frames = host.seal(b'{"type":"task_ack"}').frames
    assert len(frames) == 1
    assert json.loads(main[3].open(base64.b64decode(frames[0]["frame"])))
    assert not host.older


def test_a_device_keeps_at_most_two_replaced_sessions(host):
    identity = DeviceIdentity.generate()
    clients = [controller(host, "desktop", identity) for _ in range(4)]
    with pytest.raises(AgentsFrameRejected):
        host.open(clients[0][2].seal(b"{}"))
    for client in clients[1:]:
        assert host.open(client[2].seal(b"{}")) == b"{}"
    assert len(host.seal(b"{}").frames) == 3


def test_proof_and_frame_replays_rejected(host):
    client = controller(host, "phone")
    with pytest.raises(ValueError):
        host.confirm(client[1])
    frame = client[2].seal(b"{}")
    assert host.open(frame) == b"{}"
    with pytest.raises(AgentsFrameRejected):
        host.open(frame)


def test_unknown_device_cannot_send_frame(host):
    rogue = AgentsFrameSealer(
        channel_key=host.trust.channel_key,
        key_version=1,
        device_id="rogue",
        signing_identity=DeviceIdentity.generate(),
    )
    with pytest.raises(AgentsFrameRejected):
        host.open(rogue.seal(b"{}"))


def test_missing_recovery_capability_cannot_enroll(host):
    identity = DeviceIdentity.generate()
    request = dict(
        channel="shared",
        device_id="rogue",
        public_key=identity.export_public_key_base64(),
        client_nonce=b64(b"n" * 32),
    )
    challenge = host.challenge(request)
    with pytest.raises(ValueError):
        host.confirm(
            dict(
                connection=challenge["connection"],
                proof=b64(b"?" * 32),
                signature=b64(b"?" * 64),
            )
        )
    assert not host.sessions


def test_executor_tickets_are_one_use_and_bounded():
    opener = _OpenedFrames()
    raw = base64.b64decode(opener.put(b"private payload"))
    assert opener.open(raw) == b"private payload"
    with pytest.raises(AgentsFrameRejected):
        opener.open(raw)
    for _ in range(1024):
        opener.put(b"x")
    with pytest.raises(ValueError):
        opener.put(b"x")


def test_real_executor_broadcasts_new_agent_to_both_devices_under_one_second(tmp_path):
    import queue
    import time
    from chuk_agents_host import LocalHost
    from chuk_agents_host.cloud_party import CloudHostParty
    from chuk_agents_runtime import MockModelClient

    host = LocalHost(
        port=0,
        workspace_dir=str(tmp_path),
        model_factory_override=lambda: MockModelClient(["unused"]),
    )
    desktop_key = DeviceIdentity.generate()
    trust = HostTrust("shared", b"x" * 32, "desktop", desktop_key.public_key)
    party = CloudHostParty(
        transport=None,
        channel_id="shared",
        pairing_factory=lambda: None,
        device_id="host",
        device_identity=host._identity,
        key_version=1,
        build_task_server=host._build_task_server,
        trust_provider=lambda: trust,
        on_reprovision=host._on_reprovision,
    )
    host._party = party
    wire = queue.Queue()
    party._send = wire.put
    desktop = controller(party._sessions(), "desktop", desktop_key)
    phone = controller(party._sessions(), "phone")

    def send(client, payload):
        party._handle(
            dict(
                type="controller_frame",
                frame=b64(client[2].seal(json.dumps(payload).encode()).to_bytes()),
            )
        )

    try:
        send(
            desktop,
            dict(type="account_authentication", access_token="test", user_id="test"),
        )
        assert party.task_server is not None
        executor = party.task_server
        send(
            phone,
            dict(type="account_authentication", access_token="test", user_id="test"),
        )
        assert party.task_server is executor
        started = time.monotonic()
        send(
            desktop,
            dict(type="agent_create", agent_id="local:new", name="Shared agent"),
        )
        seen = set()
        clients = {
            party._sessions().sessions["desktop"].connection: ("desktop", desktop),
            party._sessions().sessions["phone"].connection: ("phone", phone),
        }
        while len(seen) < 2:
            envelope = wire.get(timeout=max(0.01, 1 - (time.monotonic() - started)))
            device, client = clients[envelope["connection"]]
            payload = json.loads(client[3].open(base64.b64decode(envelope["frame"])))
            if payload["type"] == "agent_list":
                assert any(a["agent_id"] == "local:new" for a in payload["agents"])
                seen.add(device)
        assert time.monotonic() - started < 1
    finally:
        host.stop()
