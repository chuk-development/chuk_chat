# Sidekicks that make sidekicks and change themselves (CHAT-303)

Sidekick, bot and agent are the same thing: an agent of the user's own,
with its own chat, workspace and persona. The wire details are in
`docs/WIRE_CONTRACT.md` ("Create sidekicks", "Agent appearance", "Agent
delete and self-naming").

## Create sidekicks

"Make me five bots" -> the agent calls `create_sidekicks` once with all five
(name, role, persona, optional first task). The user sees ONE card ("Create 5
sidekicks?", the list, "Yes, create all 5" / "Not now"). On yes the executor
registers each agent with the host like an app `agent_create` with a
template, pushes `agent_list` (the roster updates at once) and starts each
first task in the new agent's own thread.

- Tool: `agents/runtime/src/chuk_agents_runtime/sidekick_create.py`.
- Executor: `_SidekickCreator`, `_create_sidekicks` (`executor.py`).
- Card: `create_agents` branch in `lib/features/agents/approvals/agents_action_approval_card.dart`.

## Change itself, live

- Name: `rename_self`. "nenn dich X" is the user's agreement; the agent
  renames at once. The `agent_list` push renames it in every roster.
- Figure and picture: `set_appearance` (round figure or cube; a PNG/JPEG
  from its workspace as profile picture; or back to the figure). The host
  pushes `agent_appearance`; the app writes it into `AgentProfileStore`
  (`lib/features/agents/roster/agent_appearance.dart`).

## Voice mode

A spoken turn does NOT reach the agent's executor directly. The LiveKit
voice worker (`api_server/voice/`) answers with its own model and tool list
(`api_server/voice/tools.py`, `build_tools`). The agent's runtime tools
(`rename_self`, `set_appearance`, `create_sidekicks`) run only when the voice
model calls `delegate_task`: the app sends the task into the agent's thread
(`chat_voice_binding.dart`, `AgentsVoiceDelegate`) and the executor runs it
as a normal task, with all tools. So "make me five bots" or "be the round
one" in a call works when the voice model delegates it; the card then waits
in the chat. Direct reach would need the voice prompt (`call_config.py`,
agents mode) to name these requests as delegate work, or voice-side tools.
