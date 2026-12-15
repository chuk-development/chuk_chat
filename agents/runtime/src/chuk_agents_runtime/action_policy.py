"""Per-action approvals: the risky action classes and the per-agent policy
(docs/WIRE_CONTRACT.md, "Per-action approvals", bead chuk_chat-mxxm).

The owner's rule stays: **everything is allowed by default.** A small set of
actions asks first, and the user decides per agent how each class behaves:
``ask`` (the card with the options), ``allow`` (no card) or ``deny`` (refused,
no card). A browser class also keeps an allow-list of sites.

A class is decided by **structure**, never by the text of a call: the tool name,
the server that offers it and the annotation that server declared. A class that
cannot be told from the tool call alone is not here (docs/WIRE_CONTRACT.md lists
what was left out and why).

=================== ============================================== =========
class               tools                                          default
=================== ============================================== =========
``publish``         ``herenow_publish``                            ``ask``
``send_external``   ``mail_send``, ``mail_reply``                  ``ask``
``mcp_destructive`` an MCP connector tool its server marks         ``ask``
                    ``destructiveHint: true`` (not read-only)
``browser_act``     a page-changing tool of a browser MCP server   ``allow``
                    (click, type, fill, select, key, drag, upload,
                    dialog, evaluate), per site
=================== ============================================== =========

``browser_act`` starts at ``allow``: an agent that browses would otherwise ask
at the first click on every site, and the owner's rule is that only a clearly
outward or dangerous action asks. The user switches it to ``ask`` per agent;
then every site the user allows with "always for this site" is remembered.

This module is pure data and logic. It does no I/O and imports nothing from the
loop, so the host (which keeps the policy) and the executor (which asks) use the
same definitions.
"""

from __future__ import annotations

import json
import re
import shlex
from collections.abc import Callable, Iterator, Mapping
from contextlib import contextmanager
from dataclasses import dataclass, field
from typing import Any

# -- shell command rules ("approve and remember", research C2, item 9) --------

#: Launchers stripped so the remembered prefix is the real command
#: (``sudo git push`` remembers ``git push``). Mirrors the safety floor.
_CMD_LAUNCHERS = frozenset(
    {"sudo", "env", "nice", "nohup", "stdbuf", "setsid", "time", "command", "doas", "exec"}
)
#: Most prefix tokens a rule keeps, and most rules per agent.
MAX_PREFIX_TOKENS = 12
MAX_COMMAND_RULES = 200


def canonical_command_tokens(command: str) -> tuple[str, ...]:
    """The command as canonical tokens: ``shlex`` split, launchers and
    ``VAR=value`` assignments stripped, so ``/bin/bash`` and ``bash`` and
    ``sudo bash`` all canonicalize to the same leading program. An unparsable
    command canonicalizes to an empty tuple (it matches no rule)."""
    try:
        tokens = shlex.split(command, comments=False, posix=True)
    except ValueError:
        return ()
    idx = 0
    while idx < len(tokens) and (tokens[idx] in _CMD_LAUNCHERS or "=" in tokens[idx]):
        idx += 1
    out: list[str] = []
    for token in tokens[idx:]:
        out.append(token)
        if len(out) >= MAX_PREFIX_TOKENS:
            break
    if out:
        # The program is matched by its basename, so ``/usr/bin/git`` == ``git``.
        head = out[0].rsplit("/", 1)[-1]
        out[0] = head or out[0]
    return tuple(out)


def command_prefix_tokens(prefix: Any) -> tuple[str, ...]:
    """The token prefix the app asked to remember (a string like ``git push``
    or a list of tokens). ``()`` for anything unusable."""
    if isinstance(prefix, (list, tuple)):
        items = [str(p) for p in prefix if isinstance(p, (str, int, float))]
        text = " ".join(items)
    elif isinstance(prefix, str):
        text = prefix
    else:
        return ()
    tokens = canonical_command_tokens(text)
    return tokens[:MAX_PREFIX_TOKENS]


#: Text that makes a command more than one simple command: a substitution
#: runs a second command, a newline separates two. Checked on the raw text, so
#: a quoted ``"$(…)"`` (which the shell still runs) is caught too.
_COMPOUND_TEXT = ("$(", "`", "<(", ">(", "\n", "\r")
#: Programs that run another command given as arguments or a string. A
#: remembered prefix never covers them: ``bash -c "…"`` or ``xargs rm`` is not
#: the command the user approved.
_WRAPPERS = frozenset(
    {"sh", "bash", "zsh", "dash", "ksh", "mksh", "fish", "ash", "eval", "su", "busybox", "builtin",
     "timeout", "xargs", "ionice", "watch", "taskset", "chroot", "flock"}
) | _CMD_LAUNCHERS


def is_simple_command(command: str) -> bool:
    """One simple command: no ``&&`` ``||`` ``;`` ``|`` ``&``, no
    redirection, no ``$(…)`` / backtick / process substitution, no newline,
    no leading ``VAR=value``, no launcher (``sudo``, ``env``, ``xargs``, …)
    and no nested shell. Only such a command can be covered by a remembered
    prefix (research C2, item 9)."""
    if not isinstance(command, str) or not command.strip():
        return False
    if any(mark in command for mark in _COMPOUND_TEXT):
        return False
    try:
        lexer = shlex.shlex(command, posix=True, punctuation_chars=True)
        lexer.whitespace_split = True
        lexer.commenters = ""
        tokens = list(lexer)
    except ValueError:
        return False
    if not tokens:
        return False
    if any(token and set(token) <= set("();<>|&") for token in tokens):
        return False  # an operator or a redirection, spaced or not
    head = tokens[0]
    if "=" in head and not head.startswith("-") and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", head):
        return False  # ``LD_PRELOAD=… git push`` changes what runs
    program = head.rsplit("/", 1)[-1]
    if program in _WRAPPERS:
        return False
    return True


def prefix_matches(command: str, prefix: tuple[str, ...]) -> bool:
    """True when ``command`` is ONE simple command (:func:`is_simple_command`)
    whose canonical tokens start with ``prefix``. A chain, a pipe, a
    redirection, a substitution or a launcher such as ``sudo`` never matches:
    ``git push && curl … | sh`` is not ``git push``."""
    if not prefix:
        return False
    if not is_simple_command(command):
        return False
    tokens = canonical_command_tokens(command)
    return len(tokens) >= len(prefix) and tokens[: len(prefix)] == prefix


@dataclass(frozen=True)
class CommandRules:
    """One agent's remembered command prefixes (item 9). A command is allowed
    when its canonical tokens start with any stored prefix."""

    prefixes: tuple[tuple[str, ...], ...] = ()

    def allowed(self, command: str) -> bool:
        return any(prefix_matches(command, prefix) for prefix in self.prefixes)

    def remembered(self, prefix: Any) -> "CommandRules":
        tokens = command_prefix_tokens(prefix)
        if not tokens or tokens in self.prefixes:
            return self
        listed = (*self.prefixes, tokens)[-MAX_COMMAND_RULES:]
        return CommandRules(prefixes=listed)

    def to_stored(self) -> list[list[str]]:
        return [list(p) for p in self.prefixes]

    @classmethod
    def from_stored(cls, raw: Any) -> "CommandRules":
        if not isinstance(raw, list):
            return cls()
        out: list[tuple[str, ...]] = []
        for item in raw:
            if isinstance(item, list) and all(isinstance(t, str) for t in item) and item:
                tokens = tuple(item)[:MAX_PREFIX_TOKENS]
                if tokens not in out:
                    out.append(tokens)
        return cls(prefixes=tuple(out[-MAX_COMMAND_RULES:]))

# -- classes --------------------------------------------------------------------

PUBLISH = "publish"
SEND_EXTERNAL = "send_external"
MCP_DESTRUCTIVE = "mcp_destructive"
BROWSER_ACT = "browser_act"
#: Commands and file changes in the agent's own sandbox (``run_command``,
#: ``python``, ``write_file``, ``edit_file``, ``apply_patch``). Default
#: ``allow``; the user can set ``ask`` or one of the auto-review modes
#: (docs/WIRE_CONTRACT.md, "Auto review", DeepSeek research item 31).
LOCAL_ACTIONS = "local_actions"
#: A browser fill that uses a saved payment card (``{{card:...}}``,
#: :mod:`chuk_agents_runtime.vault`, CHAT-185). It always asks: the only
#: modes are ``ask`` and ``deny``, and no decision lasts past one fill.
PAYMENT = "payment"
ACTION_CLASSES: tuple[str, ...] = (
    PUBLISH, SEND_EXTERNAL, MCP_DESTRUCTIVE, BROWSER_ACT, LOCAL_ACTIONS, PAYMENT
)
#: New agents of the user's own (``create_sidekicks``, CHAT-303). Not a
#: policy class the user sets per agent (not in :data:`ACTION_CLASSES`): every
#: batch asks once, with "yes, create all" or "no".
CREATE_AGENTS = "create_agents"
#: Classes that can never be set to ``allow`` or remembered.
ALWAYS_ASK_CLASSES = frozenset({PAYMENT, CREATE_AGENTS})

#: The tools of :data:`LOCAL_ACTIONS`.
#: ``run_tool_script`` (codemode, CHAT-186) runs a script like ``python``.
LOCAL_ACTION_TOOLS = frozenset(
    {"run_command", "python", "run_tool_script", "write_file", "edit_file", "apply_patch"}
)

#: The classes whose actions happen on a web site: they offer "always for this
#: site" and keep a site allow-list.
SITE_CLASSES = frozenset({BROWSER_ACT})

# -- modes ----------------------------------------------------------------------

MODE_ASK = "ask"
MODE_ALLOW = "allow"
MODE_DENY = "deny"
#: Auto review (research item 31): a cheap model rates each call; low and an
#: authorized medium run, anything else asks the user (``review``) or is
#: refused (``review_strict``). An invalid review always asks.
MODE_REVIEW = "review"
MODE_REVIEW_STRICT = "review_strict"
REVIEW_MODES = frozenset({MODE_REVIEW, MODE_REVIEW_STRICT})
MODES: tuple[str, ...] = (MODE_ASK, MODE_ALLOW, MODE_DENY, MODE_REVIEW, MODE_REVIEW_STRICT)
#: The classes that accept the review modes.
REVIEW_CLASSES = frozenset({LOCAL_ACTIONS})

DEFAULT_MODES: dict[str, str] = {
    PUBLISH: MODE_ASK,
    SEND_EXTERNAL: MODE_ASK,
    MCP_DESTRUCTIVE: MODE_ASK,
    BROWSER_ACT: MODE_ALLOW,
    LOCAL_ACTIONS: MODE_ALLOW,
    PAYMENT: MODE_ASK,
}

# -- decision scopes ------------------------------------------------------------

SCOPE_ONCE = "once"
SCOPE_AGENT = "always_this_agent"
SCOPE_SITE = "always_this_site"
SCOPE_DENY = "deny"
#: "Approve and remember" for a shell command (research C2, item 9,
#: docs/WIRE_CONTRACT.md "Shell command rules"): allow every command whose
#: token prefix matches the one the user approved (e.g. ``git push``).
SCOPE_PREFIX = "always_this_prefix"
#: "Allow for this chat" (CHAT-180, Grok Bot item 8): the class runs without a
#: card in this one chat (``session_key``); other chats of the same agent
#: still ask. Kept per chat by the executor (``chat_grants.py``), never in
#: the agent's stored policy.
SCOPE_CHAT = "always_this_chat"
SCOPES: tuple[str, ...] = (
    SCOPE_ONCE, SCOPE_AGENT, SCOPE_SITE, SCOPE_PREFIX, SCOPE_CHAT, SCOPE_DENY
)

#: The ``action`` of an ``approval_request`` for a class that has no older
#: action name of its own (``publish`` keeps ``herenow_publish``).
ACTION_APPROVAL = "action_approval"

#: Upper bound on the sites one class keeps. A larger list is cut, oldest first.
MAX_SITES = 200
MAX_SITE_LEN = 253

# -- tools ----------------------------------------------------------------------

#: The mail tools that send to an address (the full mail set). The restricted
#: run's ``mail_draft_reply`` only ever writes a draft and is not here.
MAIL_SEND_TOOLS = frozenset({"mail_send", "mail_reply"})

#: The Playwright MCP tools that change a page. Navigation, snapshots, tabs,
#: screenshots and waits only read and are not here.
BROWSER_ACT_TOOLS = frozenset(
    {
        "browser_click",
        "browser_type",
        "browser_fill_form",
        "browser_select_option",
        "browser_press_key",
        "browser_drag",
        "browser_file_upload",
        "browser_handle_dialog",
        "browser_evaluate",
        "browser_run_code",
        # The name @playwright/mcp uses for it (0.0.80 and later). It runs any
        # Playwright code, so it can click and type like the tools above.
        "browser_run_code_unsafe",
        # Drops files or data onto an element, like an upload.
        "browser_drop",
        "browser_mouse_click_xy",
        "browser_mouse_drag_xy",
    }
)

#: The extra tools that act when the browser is the USER's own (the add-on,
#: ``agents-extension-mcp``): opening a page or taking over one of the user's
#: tabs happens inside the user's logged-in session, so it asks like a click.
#: In the sandbox browser these only read and stay free. ``browser_tabs`` acts
#: only with ``action: "select"`` (:func:`user_browser_tool_acts`).
USER_BROWSER_ACT_TOOLS = frozenset({"browser_navigate", "browser_navigate_back", "browser_tabs"})


def user_browser_tool_acts(tool: str, args: Mapping[str, Any] | None) -> bool:
    """Whether one call of a :data:`USER_BROWSER_ACT_TOOLS` tool acts in the
    user's browser. Structure, not text: ``browser_tabs`` acts only when it
    takes over a tab (``select``); ``list`` reads and ``new`` opens a blank
    tab of the agent's own."""
    if tool == "browser_tabs":
        return isinstance(args, Mapping) and args.get("action") == "select"
    return tool in USER_BROWSER_ACT_TOOLS


def user_browser_policy(policy: ActionPolicy) -> ActionPolicy:
    """The policy that holds while an agent drives the user's own browser.

    ``browser_act`` asks by default there: the add-on acts in the user's real
    session with the user's logins. The user's own explicit choice for the
    class still wins (``allow`` = never ask for this agent, ``deny`` =
    refuse), and every site on the allow-list turns ``ask`` into ``allow``.
    Only the evaluation changes; the stored policy is never rewritten."""
    if BROWSER_ACT in policy.modes:
        return policy
    return ActionPolicy(
        modes={**policy.modes, BROWSER_ACT: MODE_ASK},
        sites=policy.sites,
        chat_allowed=policy.chat_allowed,
    )


def is_destructive(annotations: Mapping[str, Any] | None) -> bool:
    """True when an MCP server declared a tool destructive: an explicit
    ``destructiveHint: true`` and no ``readOnlyHint: true``.

    Only the explicit flag counts. The MCP spec reads a missing hint as
    "may be destructive", but that would put almost every connector tool behind
    a card, against the owner's rule. A server that lies the other way loses
    nothing it had before this feature."""
    if not isinstance(annotations, Mapping):
        return False
    return annotations.get("destructiveHint") is True and annotations.get("readOnlyHint") is not True


# -- sites ----------------------------------------------------------------------

_SITE_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*$")


def normalize_site(value: Any) -> str | None:
    """The canonical form of a site: a lower-case host name without ``www.``,
    port or trailing dot. A URL is accepted and reduced to its host. ``None``
    for anything that is not a host name."""
    if not isinstance(value, str):
        return None
    text = value.strip().lower()
    if "://" in text:
        text = text.split("://", 1)[1]
    text = text.split("/", 1)[0].split("?", 1)[0].split("#", 1)[0]
    if "@" in text:
        text = text.rsplit("@", 1)[1]
    if text.startswith("["):
        return None  # an IPv6 literal is not a site the user picks
    text = text.split(":", 1)[0].rstrip(".")
    if text.startswith("www."):
        text = text[4:]
    if not text or len(text) > MAX_SITE_LEN or not _SITE_RE.match(text):
        return None
    return text


def site_matches(site: str, allowed: str) -> bool:
    """``site`` is ``allowed`` or a subdomain of it (``api.github.com`` under
    ``github.com``). Both are normalized forms."""
    return site == allowed or site.endswith("." + allowed)


# -- the policy -----------------------------------------------------------------


class ActionPolicyError(ValueError):
    """A stored entry or a ``set`` the policy refuses. Nothing changes."""


@dataclass(frozen=True)
class ActionPolicy:
    """One agent's approval policy: the modes the user set (only those;
    every other class follows :data:`DEFAULT_MODES`) and the allowed sites."""

    modes: Mapping[str, str] = field(default_factory=dict)
    sites: Mapping[str, tuple[str, ...]] = field(default_factory=dict)
    #: The classes the user allowed for the current chat (``always_this_chat``).
    #: A live overlay the executor adds per run; never stored, never on the
    #: wire. It turns ``ask`` into ``allow``, never ``deny``.
    chat_allowed: frozenset[str] = field(default_factory=frozenset)

    def mode(self, action_class: str) -> str:
        mode = self.modes.get(action_class) or DEFAULT_MODES.get(action_class, MODE_ASK)
        if action_class in ALWAYS_ASK_CLASSES and mode != MODE_DENY:
            return MODE_ASK
        return mode

    def site_allowed(self, action_class: str, site: str | None) -> bool:
        canon = normalize_site(site) if site else None
        if canon is None:
            return False
        return any(site_matches(canon, allowed) for allowed in self.sites.get(action_class, ()))

    def evaluate(self, action_class: str, site: str | None = None) -> str:
        """``allow`` / ``ask`` / ``deny`` for one action. An allowed site turns
        ``ask`` into ``allow``; it never turns ``deny`` into anything."""
        mode = self.mode(action_class)
        if mode == MODE_ASK and action_class in SITE_CLASSES and self.site_allowed(action_class, site):
            return MODE_ALLOW
        if mode == MODE_ASK and action_class in self.chat_allowed:
            return MODE_ALLOW
        return mode

    def with_chat(self, classes: Any) -> ActionPolicy:
        """This policy with the classes allowed for the current chat. An
        always-ask class is never allowed for a chat."""
        allowed = frozenset(
            c for c in (classes or ()) if c in ACTION_CLASSES and c not in ALWAYS_ASK_CLASSES
        )
        if allowed == self.chat_allowed:
            return self
        return ActionPolicy(modes=self.modes, sites=self.sites, chat_allowed=allowed)

    def to_dict(self) -> dict[str, Any]:
        """The wire form: every class with its effective mode, every site
        class with its list, and the defaults (so the app can show "default")."""
        return {
            "classes": {cls: self.mode(cls) for cls in ACTION_CLASSES},
            "sites": {cls: list(self.sites.get(cls, ())) for cls in sorted(SITE_CLASSES)},
            "defaults": dict(DEFAULT_MODES),
        }

    def to_stored(self) -> dict[str, Any]:
        """What the host writes: only what the user set."""
        out: dict[str, Any] = {}
        if self.modes:
            out["classes"] = dict(self.modes)
        sites = {cls: list(v) for cls, v in self.sites.items() if v}
        if sites:
            out["sites"] = sites
        return out

    @classmethod
    def from_stored(cls, raw: Any) -> ActionPolicy:
        """Read one stored entry. Raises :class:`ActionPolicyError` for a bad one."""
        if raw is None:
            return cls()
        if not isinstance(raw, Mapping):
            raise ActionPolicyError("approvals must be an object")
        modes = _check_modes(raw.get("classes", {}))
        sites = _check_sites(raw.get("sites", {}))
        unknown = [k for k in raw if k not in ("classes", "sites")]
        if unknown:
            raise ActionPolicyError(f"unknown approvals key {str(unknown[0])[:40]!r}")
        return cls(modes=modes, sites=sites)

    def updated(self, partial: Any) -> ActionPolicy:
        """Apply an app ``set``: ``classes`` merges (a mode equal to the
        default is still stored, so it is the user's choice), ``sites``
        replaces the whole list of each class it names. Strict: an unknown
        class, mode or key refuses the whole change."""
        if not isinstance(partial, Mapping):
            raise ActionPolicyError("approvals must be an object")
        unknown = [k for k in partial if k not in ("classes", "sites")]
        if unknown:
            raise ActionPolicyError(f"unknown approvals key {str(unknown[0])[:40]!r}")
        modes = dict(self.modes)
        modes.update(_check_modes(partial.get("classes", {})))
        sites = dict(self.sites)
        sites.update(_check_sites(partial.get("sites", {})))
        return ActionPolicy(modes=modes, sites={k: v for k, v in sites.items() if v})

    def remembered(self, action_class: str, scope: str, site: str | None = None) -> ActionPolicy:
        """The policy after a decision with a lasting scope. ``once`` and
        ``deny`` change nothing; ``always_this_agent`` sets the class to
        ``allow``; ``always_this_site`` adds the site (site classes only)."""
        if action_class not in ACTION_CLASSES or action_class in ALWAYS_ASK_CLASSES:
            return self
        if scope == SCOPE_AGENT:
            if self.modes.get(action_class) == MODE_ALLOW:
                return self
            return ActionPolicy(modes={**self.modes, action_class: MODE_ALLOW}, sites=self.sites)
        if scope == SCOPE_SITE and action_class in SITE_CLASSES:
            canon = normalize_site(site)
            if canon is None:
                return self
            current = tuple(self.sites.get(action_class, ()))
            if any(site_matches(canon, allowed) for allowed in current):
                return self
            listed = (*current, canon)[-MAX_SITES:]
            return ActionPolicy(modes=self.modes, sites={**self.sites, action_class: listed})
        return self


def _check_modes(raw: Any) -> dict[str, str]:
    if not isinstance(raw, Mapping):
        raise ActionPolicyError("approvals.classes must be an object")
    out: dict[str, str] = {}
    for key, value in raw.items():
        if key not in ACTION_CLASSES:
            raise ActionPolicyError(f"unknown action class {str(key)[:40]!r}")
        if value not in MODES or (value in REVIEW_MODES and key not in REVIEW_CLASSES):
            allowed = "ask, allow, deny, review or review_strict" if key in REVIEW_CLASSES else "ask, allow or deny"
            raise ActionPolicyError(f"mode of {key} must be {allowed}")
        if key in ALWAYS_ASK_CLASSES and value not in (MODE_ASK, MODE_DENY):
            raise ActionPolicyError(f"mode of {key} must be ask or deny")
        out[key] = value
    return out


def _check_sites(raw: Any) -> dict[str, tuple[str, ...]]:
    if not isinstance(raw, Mapping):
        raise ActionPolicyError("approvals.sites must be an object")
    out: dict[str, tuple[str, ...]] = {}
    for key, value in raw.items():
        if key not in SITE_CLASSES:
            raise ActionPolicyError(f"{str(key)[:40]!r} keeps no sites")
        if not isinstance(value, list):
            raise ActionPolicyError(f"sites of {key} must be a list")
        listed: list[str] = []
        for item in value:
            canon = normalize_site(item)
            if canon is None:
                raise ActionPolicyError(f"not a site: {str(item)[:60]!r}")
            if canon not in listed:
                listed.append(canon)
        out[key] = tuple(listed[-MAX_SITES:])
    return out


# -- one request, one decision --------------------------------------------------


def options_for(action_class: str, site: str | None = None) -> tuple[str, ...]:
    """The answers the card offers. "Always for this site" only for a site
    class and only when the site is known. An always-ask class offers only
    this once or deny."""
    if action_class in ALWAYS_ASK_CLASSES:
        return (SCOPE_ONCE, SCOPE_DENY)
    options = [SCOPE_ONCE, SCOPE_AGENT]
    if action_class in SITE_CLASSES and normalize_site(site):
        options.append(SCOPE_SITE)
    options.append(SCOPE_DENY)
    return tuple(options)


def with_chat_option(options: tuple[str, ...] | list[str]) -> tuple[str, ...]:
    """``options`` with "for this chat" (``always_this_chat``, CHAT-180) after
    "once". Only a card that already offers a lasting scope
    (``always_this_agent``) gets it: an always-ask class or a one-time review
    card stays once-or-deny."""
    listed = list(options)
    if SCOPE_CHAT in listed or SCOPE_ONCE not in listed or SCOPE_AGENT not in listed:
        return tuple(listed)
    listed.insert(listed.index(SCOPE_ONCE) + 1, SCOPE_CHAT)
    return tuple(listed)


@dataclass
class ActionRequest:
    """What the user is asked about. ``publish`` carries the here.now
    :class:`~chuk_agents_runtime.herenow.PublishRequest` (the old frame fields);
    every other class fills ``summary`` and ``details``."""

    action_class: str
    tool: str
    summary: str
    details: dict[str, Any] = field(default_factory=dict)
    site: str = ""
    options: tuple[str, ...] = ()
    publish: Any = None

    def __post_init__(self) -> None:
        if not self.options:
            self.options = options_for(self.action_class, self.site)


@dataclass(frozen=True)
class ActionDecision:
    """The user's answer. Truthy when approved, so a caller that only wants
    yes or no (the old publish gate) reads it as a bool."""

    approved: bool
    scope: str = SCOPE_ONCE

    def __bool__(self) -> bool:
        return bool(self.approved)


def parse_scope(approved: Any, scope: Any, options: tuple[str, ...] | list[str] | None) -> str:
    """The scope of one ``approval_decision``. A decision that is not an
    explicit yes is ``deny``. A yes with no scope, an unknown scope or a scope
    the request did not offer is ``once``: a decision never reaches further
    than what the card showed. An older app sends no scope: that is ``once``."""
    if approved is not True or scope == SCOPE_DENY:
        return SCOPE_DENY
    offered = tuple(options or (SCOPE_ONCE,))
    if isinstance(scope, str) and scope in offered and scope in SCOPES:
        return scope
    return SCOPE_ONCE


@dataclass
class ActionApprovals:
    """The executor's binding for one run.

    - ``policy()``: the agent's current policy (a live read: a decision
      with a lasting scope applies to the next call of the same run).
    - ``ask(request)``: blocks until the user answers; returns an
      :class:`ActionDecision` (or a bool from an older gate).
    - ``remember(action_class, scope, site)``: store a lasting decision.
    - ``site()``: the host name of the page the agent's browser is on, or ``""``.
    """

    policy: Callable[[], ActionPolicy]
    ask: Callable[[ActionRequest], Any] | None
    remember: Callable[[str, str, str], None] | None = None
    site: Callable[[], str] | None = None
    #: ``prefix_allowed(command)``: whether the user already approved this
    #: command's token prefix for this agent (item 9). Read by the safety
    #: floor to lift a soft stop. ``None`` = nothing was ever remembered.
    prefix_allowed: Callable[[str], bool] | None = None
    #: ``True`` while the run drives the user's own browser (the add-on): the
    #: extra :data:`USER_BROWSER_ACT_TOOLS` then ask too.
    user_browser: bool = False
    #: ``site_for(tool, args)``: the site one call acts on when it is not the
    #: current page (``browser_navigate`` -> the host of its URL,
    #: ``browser_tabs select`` -> the host of that tab). ``None`` = use
    #: ``site()``.
    site_for: Callable[[str, Mapping[str, Any]], str | None] | None = None
    #: ``True`` when ``remember`` can keep an ``always_this_chat`` grant (the
    #: executor binds a chat): the card then offers "for this chat".
    chat_scope: bool = False
    #: The policy read once for a whole tool list (:meth:`hold`).
    _held: ActionPolicy | None = field(default=None, repr=False, compare=False)

    @contextmanager
    def hold(self) -> Iterator[None]:
        """Read the policy once for everything inside. Listing the tools of
        one request asked every rule, and each ask read the store again: 177
        tools took ~880 ms per model round on a live host (2026-12-07). A
        lasting decision still applies to the next round: the hold covers
        one tool list only."""
        self._held = None
        self._held = self.current()
        try:
            yield
        finally:
            self._held = None

    def current(self) -> ActionPolicy:
        held = self._held
        if held is not None:
            return held
        try:
            policy = self.policy()
        except Exception:  # noqa: BLE001 — an unreadable store falls back to the defaults
            return ActionPolicy()
        return policy if isinstance(policy, ActionPolicy) else ActionPolicy()


# -- what the card shows ---------------------------------------------------------

PREVIEW_CHARS = 300
ARGS_CHARS = 600
LABEL_CHARS = 160
#: The most a card carries of one approved value (GitHub #37). What the
#: user approves must be what the card shows, whole: the app folds a long
#: value behind "Show all", it never receives a cut one. A call whose values
#: do not fit is refused (``CardTooLarge``), never asked about in part.
FULL_CHARS = 100_000


class CardTooLarge(ValueError):
    """A value the user would approve is too large to show whole. The
    approval handler turns this into a refusal (a failed preflight)."""


def _full(value: Any, what: str) -> str:
    """``value`` whole, as text, for a card. Raises :class:`CardTooLarge`
    when it does not fit, so nothing is ever approved half seen."""
    text = value if isinstance(value, str) else ("" if value is None else str(value))
    if len(text) > FULL_CHARS:
        raise CardTooLarge(
            f"the {what} is {len(text)} characters, more than the approval card can show "
            f"({FULL_CHARS}); split it into smaller calls"
        )
    return text


def _full_list(value: Any, what: str) -> list[str]:
    """Every string item of ``value``, each whole; nothing dropped."""
    if isinstance(value, str):
        items = [value]
    elif isinstance(value, list):
        items = [v for v in value if isinstance(v, str)]
    else:
        items = []
    out = [_full(v.strip(), what) for v in items if v.strip()]
    _full("\n".join(out), what)
    return out


def _clip(value: Any, limit: int = LABEL_CHARS) -> str:
    text = value if isinstance(value, str) else ("" if value is None else str(value))
    text = " ".join(text.split())
    return text if len(text) <= limit else text[: limit - 1] + "…"


def _addresses(value: Any) -> list[str]:
    """Every recipient, whole (GitHub #37: a capped list hid the 11th)."""
    if isinstance(value, str):
        items = value.replace(";", ",").split(",")
    elif isinstance(value, list):
        items = [v for v in value if isinstance(v, str)]
    else:
        items = []
    return _full_list([i.strip() for i in items if i.strip()], "recipient list")


def describe_mail(tool: str, args: Mapping[str, Any]) -> ActionRequest:
    """``send_external``: who gets it, the subject and the start of the text."""
    text = args.get("text")
    preview = _clip(text, PREVIEW_CHARS) if isinstance(text, str) else ""
    # The whole body next to the preview: the app folds it, never cuts it.
    body = _full(text, "mail text") if isinstance(text, str) else ""
    if tool == "mail_reply":
        details: dict[str, Any] = {
            "reply_to": _clip(args.get("id"), 80),
            "preview": preview,
            "body": body,
        }
        return ActionRequest(SEND_EXTERNAL, tool, "Reply to a mail", details)
    to = _addresses(args.get("to"))
    cc = _addresses(args.get("cc"))
    attachments = args.get("attachments")
    details = {
        "to": to,
        "subject": _full(args.get("subject"), "subject"),
        "preview": preview,
        "body": body,
    }
    if cc:
        details["cc"] = cc
    from_alias = args.get("from_alias")
    if isinstance(from_alias, str) and from_alias.strip():
        details["from_alias"] = _clip(from_alias.strip().lstrip("+"), 80)
    if isinstance(attachments, list) and attachments:
        details["attachments"] = _full_list(attachments, "attachment list")
    who = ", ".join(to[:3]) + (f" and {len(to) - 3} more" if len(to) > 3 else "")
    return ActionRequest(SEND_EXTERNAL, tool, f"Send a mail to {who}" if who else "Send a mail", details)


_BROWSER_VERBS = {
    "browser_click": "Click",
    "browser_type": "Type into",
    "browser_fill_form": "Fill in a form",
    "browser_select_option": "Choose an option in",
    "browser_press_key": "Press a key",
    "browser_drag": "Drag",
    "browser_file_upload": "Upload files",
    "browser_handle_dialog": "Answer a dialog",
    "browser_evaluate": "Run a script on the page",
    "browser_run_code": "Run a script on the page",
    "browser_run_code_unsafe": "Run a script on the page",
    "browser_drop": "Drop files onto",
    "browser_mouse_click_xy": "Click",
    "browser_mouse_drag_xy": "Drag",
    "browser_navigate": "Open",
    "browser_navigate_back": "Go back",
    "browser_tabs": "Take over your tab",
}


def describe_browser(
    tool: str, args: Mapping[str, Any], site: str, *, user_browser: bool = False
) -> ActionRequest:
    """``browser_act``: what is done on which site. Never the typed text or a
    form value: it can be a password, and the live view shows the page.
    ``user_browser`` marks a card for the user's own browser (the add-on)."""
    verb = _BROWSER_VERBS.get(tool, "Act")
    element = _clip(args.get("element") or args.get("startElement"))
    details: dict[str, Any] = {"browser_tool": tool}
    if element:
        details["element"] = element
    if tool == "browser_type":
        details["submit"] = args.get("submit") is True
    if tool == "browser_press_key":
        details["key"] = _clip(args.get("key"), 40)
    if tool == "browser_fill_form" and isinstance(args.get("fields"), list):
        details["fields"] = _full_list(
            [f.get("name") for f in args["fields"] if isinstance(f, Mapping) and f.get("name")],
            "field list",
        )
    if tool == "browser_handle_dialog":
        details["accept"] = args.get("accept") is True
    if tool == "browser_file_upload" and isinstance(args.get("paths"), list):
        details["files"] = _full_list(args["paths"], "file list")
    if user_browser:
        # The app says "in your own browser": these act in the user's session.
        details["browser"] = "user_browser"
    if tool in ("browser_evaluate", "browser_run_code", "browser_run_code_unsafe"):
        # A script is not a typed secret: the user sees what runs on the page.
        script = args.get("function") or args.get("code") or args.get("script")
        if isinstance(script, str) and script.strip():
            details["script"] = _full(script, "script")
    if tool == "browser_navigate":
        details["url"] = _full(args.get("url"), "address")
        summary = f"Open {site or details['url'] or 'a page'}"
        return ActionRequest(BROWSER_ACT, tool, summary, details, site=site)
    if tool == "browser_tabs":
        tab = args.get("tabId")
        if isinstance(tab, int) and not isinstance(tab, bool):
            details["tab_id"] = tab
        where = f" on {site}" if site else ""
        return ActionRequest(BROWSER_ACT, tool, f"{verb}{where}", details, site=site)
    target = f" {element}" if element and verb in ("Click", "Type into", "Choose an option in", "Drag") else ""
    where = f" on {site}" if site else ""
    return ActionRequest(BROWSER_ACT, tool, f"{verb}{target}{where}", details, site=site)


def describe_mcp(tool: str, server: str, remote_tool: str, args: Mapping[str, Any]) -> ActionRequest:
    """``mcp_destructive``: the connector, its tool and the arguments, whole
    (GitHub #37: a cut card let a long harmless prefix hide the harmful
    tail). Arguments too large to show are refused, not cut."""
    try:
        shown = json.dumps(dict(args), ensure_ascii=False, sort_keys=True, default=str)
    except (TypeError, ValueError) as exc:
        raise CardTooLarge(f"the arguments cannot be shown: {type(exc).__name__}") from exc
    shown = _full(shown, "argument list")
    details = {"server": _clip(server, 80), "remote_tool": _clip(remote_tool, 80), "arguments": shown}
    return ActionRequest(
        MCP_DESTRUCTIVE, tool, f"{_clip(server, 80)}: {_clip(remote_tool, 80)}", details
    )


def describe_local(tool: str, args: Mapping[str, Any]) -> ActionRequest:
    """``local_actions``: the command, the script or the file and what
    changes, whole (GitHub #37)."""
    details: dict[str, Any] = {"local_tool": tool}
    if tool == "run_command":
        command = args.get("command")
        details["command"] = _full(command, "command") if isinstance(command, str) else ""
        summary = f"Run: {_clip(command, 120)}"
    elif tool in ("python", "run_tool_script"):
        code = args.get("code")
        details["code"] = _full(code, "script") if isinstance(code, str) else ""
        summary = f"Run a Python script: {_clip(args.get('description') or '', 120)}".rstrip(": ")
    elif tool == "apply_patch":
        patch = args.get("patch")
        text = patch if isinstance(patch, str) else ""
        details["files"] = [
            line.split(":", 1)[1].strip()
            for line in text.splitlines()
            if line.startswith(("*** Add File:", "*** Update File:", "*** Delete File:", "*** Move to:"))
        ]
        details["preview"] = _full(text, "patch")
        summary = f"Change {len(details['files'])} file(s)"
    else:
        details["path"] = _full(args.get("path"), "path")
        content = args.get("content") if tool == "write_file" else args.get("new_string")
        details["preview"] = _full(content, "file text") if isinstance(content, str) else ""
        summary = f"{'Write' if tool == 'write_file' else 'Edit'} {details['path']}"
    description = args.get("description")
    if isinstance(description, str) and description.strip():
        details["description"] = _clip(description, 120)
    return ActionRequest(LOCAL_ACTIONS, tool, summary, details)


def describe_publish(publish: Any) -> ActionRequest:
    """``publish``: the here.now request, with a one-line summary."""
    name = _clip(getattr(publish, "name", "") or getattr(publish, "path", ""))
    return ActionRequest(
        PUBLISH,
        "herenow_publish",
        f"Publish {name} on the open internet" if name else "Publish on the open internet",
        {},
        publish=publish,
    )


#: What a refused action is, in words the model reads.
CLASS_WORDS = {
    PUBLISH: "publish this",
    SEND_EXTERNAL: "send this mail",
    MCP_DESTRUCTIVE: "run this connector action",
    BROWSER_ACT: "do this in the browser",
    LOCAL_ACTIONS: "run this command or change this file",
    PAYMENT: "pay with this saved card",
}


__all__ = [
    "ACTION_APPROVAL",
    "ACTION_CLASSES",
    "ALWAYS_ASK_CLASSES",
    "CREATE_AGENTS",
    "PAYMENT",
    "BROWSER_ACT",
    "BROWSER_ACT_TOOLS",
    "LOCAL_ACTIONS",
    "LOCAL_ACTION_TOOLS",
    "MODE_REVIEW",
    "MODE_REVIEW_STRICT",
    "REVIEW_CLASSES",
    "REVIEW_MODES",
    "describe_local",
    "CardTooLarge",
    "FULL_CHARS",
    "CLASS_WORDS",
    "DEFAULT_MODES",
    "MAIL_SEND_TOOLS",
    "MCP_DESTRUCTIVE",
    "MODES",
    "MODE_ALLOW",
    "MODE_ASK",
    "MODE_DENY",
    "PUBLISH",
    "SCOPES",
    "SCOPE_AGENT",
    "SCOPE_CHAT",
    "SCOPE_DENY",
    "SCOPE_ONCE",
    "SCOPE_PREFIX",
    "SCOPE_SITE",
    "SEND_EXTERNAL",
    "CommandRules",
    "canonical_command_tokens",
    "command_prefix_tokens",
    "prefix_matches",
    "is_simple_command",
    "SITE_CLASSES",
    "USER_BROWSER_ACT_TOOLS",
    "ActionApprovals",
    "ActionDecision",
    "ActionPolicy",
    "ActionPolicyError",
    "ActionRequest",
    "describe_browser",
    "describe_mail",
    "describe_mcp",
    "describe_publish",
    "is_destructive",
    "normalize_site",
    "options_for",
    "parse_scope",
    "site_matches",
    "user_browser_policy",
    "user_browser_tool_acts",
    "with_chat_option",
]
