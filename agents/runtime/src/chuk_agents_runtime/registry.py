"""Self-registering tool registry (§7.2).

Each tool calls :func:`ToolRegistry.register` at import. ``dispatch`` bridges
async handlers, coerces stringy model args against the tool schema, and wraps
any failure in a bounded, sanitized error envelope so a misbehaving tool cannot
stack an unbounded error body across retries.
"""

from __future__ import annotations

import asyncio
import contextvars
import difflib
import inspect
import json
import re
import threading
from dataclasses import dataclass, field
from typing import Any, Awaitable, Callable

# A tool handler is any callable. Async handlers are bridged in ``dispatch``.
Handler = Callable[..., Any]
CheckFn = Callable[[], bool]

# Cap on the error body a single dispatch can emit. Keeps a flapping tool from
# stacking megabytes of traceback across retries.
ERROR_CAP = 2048

_CONTROL_CHARS = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")


#: The tool-name prefix the MCP client gives the browser server
#: (``chuk_agents_runtime.mcp_client.tool_name``). Named here too because a model that
#: has seen the name once keeps calling it, and a bare "unknown tool" tells it
#: nothing about what to do instead.
BROWSER_TOOL_PREFIX = "mcp__playwright__"

#: What the model gets when it reaches for the browser and the browser is not
#: there. It names the tool that IS there, so the turn recovers on its own
#: instead of failing the user's errand (bead cowork-3i5c).
BROWSER_UNAVAILABLE_HINT = (
    "the browser is not attached to this session. Use browser_task(task=...) "
    "for a page you must see rendered, or web_fetch / web_search for a page you "
    "only need to read."
)


#: The tool-search bridge of the old loop. A model that read an old session
#: may still reach for it.
OLD_BRIDGE_TOOLS = ("tool_search", "tool_describe", "tool_call")
OLD_BRIDGE_HINT = (
    "that tool was replaced. Use search_tools to find a hidden tool, then call "
    "it by its own name."
)


#: The native tool call id of the call being dispatched, set by the loop's
#: toolset around ``dispatch`` (``pai.tools.RegistryToolset.call_tool``). A
#: tool whose answer can arrive later names it (``ask_user``: a late answer
#: is routed back by this id). Empty outside a model call.
_CURRENT_CALL_ID: contextvars.ContextVar[str] = contextvars.ContextVar(
    "chuk_agents_current_call_id", default=""
)


def current_call_id() -> str:
    """The tool call id of the dispatch in progress, or ``""``."""
    return _CURRENT_CALL_ID.get()


def set_current_call_id(call_id: str) -> contextvars.Token:
    return _CURRENT_CALL_ID.set(call_id or "")


def reset_current_call_id(token: contextvars.Token) -> None:
    try:
        _CURRENT_CALL_ID.reset(token)
    except ValueError:  # another context made the token
        _CURRENT_CALL_ID.set("")


#: Set while a tool call runs inside the loop's toolset: the call's cancel
#: flag. A long tool may poll :func:`call_cancelled` and stop early after its
#: time ran out (research item 24, cooperative cancel). Unset elsewhere.
_CURRENT_CANCEL: contextvars.ContextVar[threading.Event | None] = contextvars.ContextVar(
    "chuk_agents_current_cancel", default=None
)


def call_cancelled() -> bool:
    """True when the tool call running in this context was given up (its
    time ran out, research item 24). A tool that loops may check it and
    return early; nothing forces it."""
    event = _CURRENT_CANCEL.get()
    return event is not None and event.is_set()


def set_current_cancel(event: threading.Event | None) -> contextvars.Token:
    return _CURRENT_CANCEL.set(event)


def reset_current_cancel(token: contextvars.Token) -> None:
    try:
        _CURRENT_CANCEL.reset(token)
    except ValueError:  # another context made the token
        _CURRENT_CANCEL.set(None)


# -- per-tool limits (research items 24 and 25) ----------------------------

#: The general time limit of one built-in tool call, in seconds. A call over
#: it becomes an error result; the run goes on.
DEFAULT_TOOL_TIMEOUT_S = 120.0
#: Overrides by tool name. ``None`` = no general limit: the tool has its own
#: (``run_command`` moves a long command to a background job; ``python``,
#: ``run_ffmpeg`` and ``terminal_wait`` take a timeout argument) or it waits
#: for a person or another agent on purpose.
TOOL_TIMEOUTS: dict[str, float | None] = {
    "run_command": None,
    "python": None,
    "run_ffmpeg": None,
    "run_ffprobe": None,
    "terminal_wait": None,
    "run_tool_script": None,
    "browser_task": None,
    "delegate_task": None,
    "subagent_control": None,
    "hand_off_tasks": None,
    "ask_agent": None,
    "ask_user": None,
    "call_user": None,
    "request_secrets": None,
    "request_takeover": None,
    "mcp_oauth_connect": None,
    "mail_wait": None,
    "read_document": 600.0,
    "send_file_to_user": 600.0,
    "send_file_to_agent": 600.0,
    "share_file": 600.0,
    "fetch_file": 600.0,
    "herenow_publish": 600.0,
}
#: Tools that only read, so two calls of one turn may run at the same time
#: (research item 25). Everything else (writes, shell, asks the user, sends)
#: is a barrier and runs alone, in call order. An MCP tool opts in with
#: ``readOnlyHint`` (``mcp_client``).
CONCURRENCY_SAFE_TOOLS = frozenset(
    {
        "read_file",
        "list_dir",
        "web_search",
        "web_fetch",
        "read_document",
        "memory_search",
        "memory_topic",
        "search_chats",
        "workspace_history",
        "get_goal",
        "job_status",
        "job_output",
        "read_tool_result",
    }
)
#: Prefix of tool names that come from an MCP server: their own client
#: bounds them, the general limit does not apply.
MCP_TOOL_PREFIX = "mcp__"

_DEFAULT: Any = object()


def unknown_tool_message(name: str) -> str:
    """The error body for a name no tool answers to."""
    if name.startswith(BROWSER_TOOL_PREFIX):
        return f"unknown tool: {name} — {BROWSER_UNAVAILABLE_HINT}"
    if name in OLD_BRIDGE_TOOLS:
        return f"unknown tool: {name} — {OLD_BRIDGE_HINT}"
    return f"unknown tool: {name}"


@dataclass
class ToolSpec:
    name: str
    schema: dict
    handler: Handler
    check_fn: CheckFn | None = None
    is_async: bool = False
    #: May this tool be hidden from the prompt behind the ``tool_search`` /
    #: ``tool_describe`` / ``tool_call`` bridge (§7.2)? Only MCP and plugin tools
    #: opt in. Every core tool leaves this at ``False`` and can therefore never
    #: be deferred — see :meth:`ToolRegistry.defer`.
    deferrable: bool = False
    #: May this tool run at the same time as other concurrency-safe calls of
    #: the same turn? Only read-only tools (research item 25).
    concurrency_safe: bool = False
    #: Seconds before a call is given up; ``None`` = no general limit,
    #: ``_DEFAULT`` = :data:`TOOL_TIMEOUTS` / :data:`DEFAULT_TOOL_TIMEOUT_S`.
    timeout_s: Any = _DEFAULT


@dataclass
class ToolRegistry:
    _tools: dict[str, ToolSpec] = field(default_factory=dict)
    #: Names currently hidden from the prompt. Deferral is a *prompt* state, not
    #: a dispatch state: a deferred tool stays fully callable through
    #: ``tool_call``, so the bridge needs no second dispatch path.
    _deferred: set[str] = field(default_factory=set)
    #: The ONE seam every dispatch result passes through before anyone sees it
    #: — the loop, the store, the journal, a subagent's parent. Installed by
    #: :func:`chuk_agents_runtime.secrets.register_secrets_tools` as the secret
    #: scrubber; ``None`` means results pass untouched. It sees the error
    #: envelope too, so an exception text cannot carry a value out.
    result_filter: Callable[[Any], Any] | None = None
    #: ``watch(name)`` is a context around each call (the topic memory looks
    #: whether the tool wrote into its files).
    watch: Callable[[str], Any] | None = None
    #: ``wrapper(name, result)`` runs after :attr:`result_filter` on a result
    #: the handler returned (never on an error envelope): the untrusted data
    #: block of :mod:`chuk_agents_runtime.untrusted` (CHAT-180). ``None``
    #: means results pass untouched.
    result_wrapper: Callable[[str, Any], Any] | None = None

    # -- registration -----------------------------------------------------

    def register(
        self,
        name: str,
        schema: dict,
        handler: Handler,
        check_fn: CheckFn | None = None,
        is_async: bool = False,
        deferrable: bool = False,
        concurrency_safe: bool | None = None,
        timeout_s: Any = _DEFAULT,
    ) -> None:
        if name in self._tools:
            raise ValueError(f"tool already registered: {name}")
        self._tools[name] = ToolSpec(
            name=name,
            schema=schema,
            handler=handler,
            check_fn=check_fn,
            is_async=is_async,
            deferrable=deferrable,
            concurrency_safe=(
                name in CONCURRENCY_SAFE_TOOLS if concurrency_safe is None else bool(concurrency_safe)
            ),
            timeout_s=timeout_s,
        )

    def has(self, name: str) -> bool:
        return name in self._tools

    def names(self) -> list[str]:
        return list(self._tools)

    def spec(self, name: str) -> ToolSpec:
        return self._tools[name]

    def available(self, name: str) -> bool:
        """Per-tool availability probe. A tool with no ``check_fn`` is always
        available. A probe that raises counts as unavailable."""
        spec = self._tools.get(name)
        if spec is None:
            return False
        if spec.check_fn is None:
            return True
        try:
            return bool(spec.check_fn())
        except Exception:
            return False

    def is_concurrency_safe(self, name: str) -> bool:
        """Whether calls of ``name`` may run beside other safe calls of the
        same turn. An unknown name is not."""
        spec = self._tools.get(name)
        return bool(spec is not None and spec.concurrency_safe)

    def timeout_for(self, name: str) -> float | None:
        """The general time limit of one call of ``name`` in seconds, or
        ``None`` for none (an MCP tool, a tool with its own limit, an
        unknown name)."""
        spec = self._tools.get(name)
        if spec is None:
            return None
        if spec.timeout_s is not _DEFAULT:
            value = spec.timeout_s
        elif name.startswith(MCP_TOOL_PREFIX):
            return None
        else:
            value = TOOL_TIMEOUTS.get(name, DEFAULT_TOOL_TIMEOUT_S)
        if value is None:
            return None
        try:
            value = float(value)
        except (TypeError, ValueError):
            return DEFAULT_TOOL_TIMEOUT_S
        return value if value > 0 else None

    def openai_tool(self, name: str) -> dict:
        """One registered tool as OpenAI function-tool JSON.

        Split out of :meth:`openai_tools` because two callers must agree on it to
        the byte: the wire, and the tool-search threshold (§7.2), which measures
        the surface in exactly the shape the model is billed for. A second
        renderer would make the measured saving a fiction.

        The registry schema's top-level ``description`` becomes
        ``function.description``; the rest becomes ``function.parameters``. A
        tool with no schema still gets ``{"type":"object","properties":{}}`` or
        providers reject the definition.
        """
        schema = dict(self._tools[name].schema or {})
        description = str(schema.pop("description", "") or "")
        if not schema.get("type"):
            schema = {"type": "object", "properties": {}}
        return {
            "type": "function",
            "function": {
                "name": name,
                "description": description,
                "parameters": schema,
            },
        }

    def openai_tools(self) -> list[dict]:
        """The registered tools as the ``tools`` array on a native chat request
        (§ native tool calls). Mirrors chuk_chat's
        ``ClientTool.toOpenAiFunction`` + ``nativeToolDefinitions`` filtering:

        - **Deferred** tools are omitted — they stay callable through the
          ``tool_call`` bridge, so declaring them natively would be redundant
          (chuk drops ``find_tools`` for the same reason).
        - **Unavailable** tools are omitted — the model must not be offered a tool
          it cannot call.
        """
        out: list[dict] = []
        for name in self._tools:
            if name in self._deferred:
                continue
            if not self.available(name):
                continue
            out.append(self.openai_tool(name))
        return out

    # -- progressive disclosure (§7.2) ------------------------------------

    def deferrable_names(self) -> list[str]:
        """Every registered tool that opted in to being hidden behind the
        bridge tools. Availability is not checked here — the caller measures the
        prompt surface, and an unavailable tool is not in the prompt anyway."""
        return [name for name, spec in self._tools.items() if spec.deferrable]

    def defer(self, name: str) -> None:
        """Hide one tool from the prompt.

        Refuses a tool that did not opt in. That refusal is the whole guarantee
        behind "core tools are never deferred": there is one door, and
        ``run_command`` never has the key.
        """
        spec = self._tools.get(name)
        if spec is None:
            raise KeyError(f"unknown tool: {name}")
        if not spec.deferrable:
            raise ValueError(f"tool is not deferrable: {name}")
        self._deferred.add(name)

    def undefer_all(self) -> None:
        self._deferred.clear()

    def is_deferred(self, name: str) -> bool:
        return name in self._deferred

    def deferred_names(self) -> list[str]:
        return sorted(self._deferred)

    # -- dispatch ---------------------------------------------------------

    def dispatch(self, name: str, args: dict | None = None, *, call_id: str | None = None) -> Any:
        """Execute a tool by name. Never raises for a tool failure — returns a
        bounded error envelope instead. ``call_id`` (the native tool call id)
        is readable by the handler through :func:`current_call_id`."""
        if self.watch is None:
            return self._dispatch_call(name, args, call_id)
        with self.watch(name):
            return self._dispatch_call(name, args, call_id)

    def _dispatch_call(self, name: str, args: dict | None, call_id: str | None) -> Any:
        if not call_id:
            return self._dispatch(name, args)
        token = set_current_call_id(call_id)
        try:
            return self._dispatch(name, args)
        finally:
            reset_current_call_id(token)

    def _dispatch(self, name: str, args: dict | None) -> Any:
        args = dict(args or {})
        spec = self._tools.get(name)
        if spec is None:
            return self._error(name, unknown_tool_message(name) + self._near_names(name))
        if not self.available(name):
            return self._error(name, f"tool unavailable: {name}")

        try:
            coerced = _coerce_args(args, spec.schema)
        except Exception as exc:  # coercion should not, but guard anyway
            return self._error(name, f"argument error: {exc}")
        problem = argument_problem(spec, coerced)
        if problem:
            return self._filtered(self._error(name, problem))

        try:
            if spec.is_async:
                result = _run_async(spec.handler(**coerced))
            else:
                result = spec.handler(**coerced)
        except Exception as exc:
            return self._filtered(self._error(name, f"{type(exc).__name__}: {exc}"))
        return self._wrapped(name, self._filtered(result))

    def _wrapped(self, name: str, result: Any) -> Any:
        """Run the result through :attr:`result_wrapper`. A wrapper that
        raises leaves the (already filtered) result as it is."""
        fn = self.result_wrapper
        if fn is None:
            return result
        try:
            return fn(name, result)
        except Exception:  # noqa: BLE001 — marking is best effort, never a failed call
            return result

    def _filtered(self, result: Any) -> Any:
        """Run the result through :attr:`result_filter`. A filter that raises
        must not turn a good result into a crash — but it must not let the
        unfiltered result out either, so the caller gets an error envelope."""
        fn = self.result_filter
        if fn is None:
            return result
        try:
            return fn(result)
        except Exception as exc:  # noqa: BLE001 — never leak the raw result
            return self._error("result_filter", f"{type(exc).__name__}: {exc}")

    def _near_names(self, name: str) -> str:
        """The available tools whose name is close to ``name``, as a hint."""
        near = difflib.get_close_matches(
            name, [n for n in self._tools if self.available(n)], n=3, cutoff=0.6
        )
        return f". Did you mean: {', '.join(near)}?" if near else ""

    # -- error envelope ---------------------------------------------------

    @staticmethod
    def _error(name: str, message: str) -> dict:
        clean = _CONTROL_CHARS.sub(" ", message)
        if len(clean) > ERROR_CAP:
            clean = clean[:ERROR_CAP] + "…[truncated]"
        return {"error": clean, "tool": name}


def _run_async(awaitable: Awaitable[Any]) -> Any:
    """Run an awaitable to completion from sync code, whether or not a loop is
    already running in this thread."""
    try:
        asyncio.get_running_loop()
    except RuntimeError:
        return asyncio.run(awaitable)
    # A loop is already running in this thread — run on a private loop.
    return asyncio.new_event_loop().run_until_complete(awaitable)


# -- argument check (CHAT-424) --------------------------------------------


def _describe_fields(schema: dict) -> str:
    """``path (string, required), limit (integer)``: what the tool takes."""
    required = set(schema.get("required") or [])
    out = []
    for key, prop in (schema.get("properties") or {}).items():
        kind = prop.get("type") if isinstance(prop, dict) else None
        notes = [kind] if isinstance(kind, str) else []
        if key in required:
            notes.append("required")
        out.append(f"{key} ({', '.join(notes)})" if notes else str(key))
    return ", ".join(out) or "none"


def argument_problem(spec: ToolSpec, args: dict) -> str | None:
    """What is wrong with ``args``, in words the model can act on, or None.

    A cheap model repairs a call at once when the error names the field, the
    valid values and the next step; a bare Python ``TypeError`` makes it guess
    (docs/research/deepseek-2026-12/18_live_tool_call_tests.md, 3.6).

    Missing and unknown fields are judged by the handler's signature, not by
    the schema: a call the handler can take is never refused here. An MCP
    server checks its own arguments.
    """
    if spec.name.startswith(MCP_TOOL_PREFIX):
        return None
    schema = spec.schema or {}
    props = schema.get("properties") or {}
    try:
        params = inspect.signature(spec.handler).parameters.values()
    except (TypeError, ValueError):
        params = None
    if params is not None:
        named = {p.name: p for p in params if p.kind in (p.POSITIONAL_OR_KEYWORD, p.KEYWORD_ONLY)}
        takes_any = any(p.kind is p.VAR_KEYWORD for p in params)
        missing = [n for n, p in named.items() if p.default is p.empty and n not in args]
        unknown = [] if takes_any else [k for k in args if k not in named]
        parts = []
        if missing:
            parts.append(f"missing required field: {', '.join(missing)}")
        if unknown:
            parts.append(f"unknown field: {', '.join(map(str, unknown))}")
        if parts:
            return (
                f"{'; '.join(parts)}. Fields of {spec.name}: {_describe_fields(schema)}. "
                "Nothing was done. Send the call again with the right fields."
            )
    for key, value in args.items():
        prop = props.get(key)
        allowed = prop.get("enum") if isinstance(prop, dict) else None
        if not isinstance(allowed, list) or not isinstance(value, str) or not value or value in allowed:
            continue
        return (
            f"{key} can not be {value[:80]!r}. Valid values: {', '.join(map(str, allowed))}. "
            "Nothing was done. Send the call again with one of them."
        )
    return None


# -- schema-driven arg coercion ------------------------------------------

_TRUE = {"true", "1", "yes", "on"}
_FALSE = {"false", "0", "no", "off"}


def _coerce_args(args: dict, schema: dict) -> dict:
    """Coerce stringy model args to their declared types. Models routinely send
    ``"42"`` where an integer is wanted and ``"true"`` for a boolean."""
    props = (schema or {}).get("properties", {})
    out: dict[str, Any] = {}
    for key, value in args.items():
        prop = props.get(key)
        if not isinstance(prop, dict):
            out[key] = value
            continue
        out[key] = _coerce_enum(_coerce_one(value, prop.get("type")), prop.get("enum"))
    return out


def _coerce_enum(value: Any, allowed: Any) -> Any:
    """``"Daily "`` is ``"daily"`` when exactly one valid value differs only
    in case and outer spaces."""
    if not isinstance(value, str) or not isinstance(allowed, list) or value in allowed:
        return value
    same = [a for a in allowed if isinstance(a, str) and a.lower() == value.strip().lower()]
    return same[0] if len(same) == 1 else value


def _coerce_one(value: Any, target: str | None) -> Any:
    if target is None or not isinstance(value, str):
        return value
    text = value.strip()
    if target in ("array", "object"):
        # Some hosts hand a nested value on as JSON text.
        try:
            parsed = json.loads(text)
        except ValueError:
            return value
        return parsed if isinstance(parsed, list if target == "array" else dict) else value
    try:
        if target == "integer":
            return int(text)
        if target == "number":
            return float(text)
        if target == "boolean":
            low = text.lower()
            if low in _TRUE:
                return True
            if low in _FALSE:
                return False
            return value
    except ValueError:
        return value
    return value
