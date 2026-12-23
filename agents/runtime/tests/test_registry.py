from chuk_agents_runtime.registry import ERROR_CAP, ToolRegistry


def _int_schema():
    return {
        "type": "object",
        "properties": {
            "a": {"type": "integer"},
            "b": {"type": "number"},
            "flag": {"type": "boolean"},
            "name": {"type": "string"},
        },
    }


def test_dispatch_calls_handler():
    reg = ToolRegistry()
    reg.register("echo", {"type": "object", "properties": {}}, lambda **k: {"ok": True})
    assert reg.dispatch("echo", {}) == {"ok": True}


def test_arg_coercion_string_to_int_number_bool():
    seen = {}

    def handler(a, b, flag, name):
        seen.update(a=a, b=b, flag=flag, name=name)
        return "done"

    reg = ToolRegistry()
    reg.register("t", _int_schema(), handler)
    reg.dispatch("t", {"a": "42", "b": "3.5", "flag": "true", "name": "x"})

    assert seen["a"] == 42 and isinstance(seen["a"], int)
    assert seen["b"] == 3.5 and isinstance(seen["b"], float)
    assert seen["flag"] is True
    assert seen["name"] == "x"


def test_coercion_leaves_unparsable_untouched():
    got = {}
    reg = ToolRegistry()
    reg.register("t", _int_schema(), lambda a: got.setdefault("a", a) or "ok")
    reg.dispatch("t", {"a": "not-a-number"})
    assert got["a"] == "not-a-number"


def test_unknown_tool_returns_error_envelope():
    reg = ToolRegistry()
    out = reg.dispatch("nope", {})
    assert out["tool"] == "nope"
    assert "unknown tool" in out["error"]


def test_handler_exception_is_bounded_and_sanitized():
    def boom(**_):
        raise RuntimeError("x" * 5000 + "\x00\x07bad")

    reg = ToolRegistry()
    reg.register("boom", {"type": "object", "properties": {}}, boom)
    out = reg.dispatch("boom", {})
    assert out["tool"] == "boom"
    # bounded
    assert len(out["error"]) <= ERROR_CAP + len("…[truncated]")
    # sanitized — no raw control chars
    assert "\x00" not in out["error"] and "\x07" not in out["error"]


def test_async_handler_is_bridged():
    async def ahandler(x):
        return {"doubled": x * 2}

    reg = ToolRegistry()
    reg.register(
        "a",
        {"type": "object", "properties": {"x": {"type": "integer"}}},
        ahandler,
        is_async=True,
    )
    assert reg.dispatch("a", {"x": "21"}) == {"doubled": 42}


def test_check_fn_gates_availability():
    reg = ToolRegistry()
    reg.register(
        "gated",
        {"type": "object", "properties": {}},
        lambda **k: "ran",
        check_fn=lambda: False,
    )
    out = reg.dispatch("gated", {})
    assert "unavailable" in out["error"]


def test_check_fn_that_raises_is_unavailable():
    def probe():
        raise OSError("docker down")

    reg = ToolRegistry()
    reg.register("g", {"type": "object", "properties": {}}, lambda **k: "x", check_fn=probe)
    assert reg.available("g") is False


def test_double_register_rejected():
    reg = ToolRegistry()
    reg.register("dup", {}, lambda **k: 1)
    try:
        reg.register("dup", {}, lambda **k: 2)
    except ValueError:
        return
    raise AssertionError("expected ValueError on duplicate register")


def test_openai_tools_shape_and_filters():
    reg = ToolRegistry()
    reg.register(
        "write_file",
        {
            "type": "object",
            "description": "write a file",
            "properties": {"path": {"type": "string"}},
            "required": ["path"],
        },
        lambda **k: {"ok": True},
    )
    # a deferrable tool that gets deferred must be excluded from native tools
    reg.register(
        "mcp_thing",
        {"type": "object", "properties": {}},
        lambda **k: {"ok": True},
        deferrable=True,
    )
    reg.defer("mcp_thing")
    # an unavailable tool must be excluded too
    reg.register(
        "gated",
        {"type": "object", "properties": {}},
        lambda **k: {"ok": True},
        check_fn=lambda: False,
    )

    tools = reg.openai_tools()
    names = [t["function"]["name"] for t in tools]
    assert names == ["write_file"]  # deferred + unavailable filtered out
    fn = tools[0]["function"]
    assert tools[0]["type"] == "function"
    assert fn["description"] == "write a file"  # top-level description lifted out
    # parameters is the schema WITHOUT the description key
    assert "description" not in fn["parameters"]
    assert fn["parameters"]["required"] == ["path"]


def test_openai_tools_empty_schema_gets_object():
    reg = ToolRegistry()
    reg.register("noargs", {}, lambda **k: {"ok": True})
    tools = reg.openai_tools()
    assert tools[0]["function"]["parameters"] == {"type": "object", "properties": {}}


# -- argument check (CHAT-424): the error names the field and the next step ---


def _room_registry():
    calls = []

    def handler(room, seats=1, mode="once"):
        calls.append((room, seats, mode))
        return {"ok": True}

    reg = ToolRegistry()
    reg.register(
        "book_room",
        {
            "type": "object",
            "properties": {
                "room": {"type": "string"},
                "seats": {"type": "integer"},
                "mode": {"type": "string", "enum": ["once", "daily"]},
            },
            "required": ["room"],
        },
        handler,
    )
    return reg, calls


def test_a_missing_field_is_named_with_all_fields():
    reg, calls = _room_registry()
    error = reg.dispatch("book_room", {"seats": 2})["error"]
    assert "missing required field: room" in error
    assert "room (string, required), seats (integer), mode (string)" in error
    assert "TypeError" not in error and calls == []


def test_an_unknown_field_is_named():
    reg, calls = _room_registry()
    error = reg.dispatch("book_room", {"room": "A", "chairs": 2})["error"]
    assert "unknown field: chairs" in error and calls == []


def test_a_wrong_enum_value_lists_the_valid_ones():
    reg, calls = _room_registry()
    error = reg.dispatch("book_room", {"room": "A", "mode": "hourly"})["error"]
    assert "'hourly'" in error and "once, daily" in error and calls == []


def test_an_enum_value_in_other_case_is_repaired():
    reg, calls = _room_registry()
    assert reg.dispatch("book_room", {"room": "A", "mode": " Daily"}) == {"ok": True}
    assert calls == [("A", 1, "daily")]


def test_a_field_the_handler_does_not_need_is_not_asked_for():
    reg = ToolRegistry()
    schema = {"type": "object", "properties": {"why": {"type": "string"}}, "required": ["why"]}
    reg.register("t", schema, lambda why="": {"ok": True})
    assert reg.dispatch("t", {}) == {"ok": True}


def test_an_mcp_server_checks_its_own_arguments():
    reg = ToolRegistry()
    schema = {"type": "object", "properties": {"m": {"type": "string", "enum": ["a"]}}}
    reg.register("mcp__x__t", schema, lambda **k: k)
    assert reg.dispatch("mcp__x__t", {"m": "b"}) == {"m": "b"}


def test_a_list_sent_as_json_text_becomes_a_list():
    reg = ToolRegistry()
    schema = {"type": "object", "properties": {"ids": {"type": "array"}, "o": {"type": "object"}}}
    reg.register("t", schema, lambda ids, o: {"ids": ids, "o": o})
    assert reg.dispatch("t", {"ids": '["a", "b"]', "o": "plain"}) == {"ids": ["a", "b"], "o": "plain"}


def test_a_near_tool_name_is_offered():
    reg, _ = _room_registry()
    assert "Did you mean: book_room?" in reg.dispatch("book_rom", {})["error"]
