# Import from other assistants: export paths and file formats

Status: research, 2026-12-11. This file tells a parser what each assistant exports.
Vendors do not publish a schema for most exports. Many field names come from community parsers.
"Not confirmed" means that no primary source or real sample was found.
Always parse with tolerance: ignore unknown keys, accept missing keys, and accept new `content_type` values.

## Overview

| Assistant | Official path | Delivery | Conversations file | Memory / instructions in export |
|---|---|---|---|---|
| ChatGPT | Settings > Data controls > Export data > Export > Confirm export (also privacy.openai.com) | Email or SMS link, valid 24 h, wait up to 7 days | `conversations.json` or `conversations-NNN.json` (ZIP) | Custom instructions: yes, inside conversations. Saved memories: not confirmed |
| Claude | Settings > Privacy > Export data (web or Desktop only) | Email link, valid 24 h, maybe one use. Large accounts get a manifest with several batch ZIPs | `conversations.json` (ZIP) | Memory: yes, `memories.json` (third-party source). Projects: `projects.json` |
| Grok | accounts.x.ai/data > Download account data, or grok.com Settings > Data controls | Download link, wait not confirmed | `prod-grok-backend.json` (often in a ZIP) | Not confirmed |
| Gemini | takeout.google.com > My Activity > Gemini Apps (chats); "Gemini" box (Gems) | Email link, valid 7 days, mostly same day | `Takeout/My Activity/Gemini Apps/MyActivity.json` (or `.html`) | Gems: yes ("Gemini" box). Saved info: not confirmed |
| Meta AI | Accounts Center > Your information and permissions > Download your information (not confirmed) | HTML or JSON | Not confirmed | Not confirmed |
| Perplexity | Settings > Account > Export my data (only some accounts), else GDPR email | Email link, up to 30 days | Not confirmed | Not confirmed |
| Mistral Le Chat | admin.mistral.ai/account/export > Export | Direct download | Not confirmed | Not confirmed |
| DeepSeek | Settings > Data > Export data (not confirmed) | Not confirmed | `conversations.json` (not confirmed) | Not confirmed |
| Microsoft Copilot | account.microsoft.com/privacy > Privacy > Empower your productivity > Copilot > Copilot apps > Export all activity history | Direct CSV download | One CSV file | No |
| Character.AI | Profile settings > Account > Manage Account & Data > Export Data (third-party source) | Link, wait 3-4 weeks, link valid 7 days (not confirmed) | Not confirmed | Not confirmed |
| Pi (Inflection) | No self-serve export found. GDPR request only | - | - | - |
| Dot (New Computer) | Service closed on 2025-10-05. Export was "Request your data" in settings | - | - | - |

## ChatGPT (OpenAI)

Path (web): profile menu > Settings > Data controls > Export data > Export > Confirm export.
iOS and Android have the same menu. Business and Enterprise workspaces have no self-serve export.
The link comes by email or SMS. It expires 24 h after you receive it. The export can take up to 7 days.

Archive layout (seen in 2026 exports, not a fixed list):

- `conversations.json`, or split files `conversations-000.json`, `conversations-001.json` ... in large exports.
  One source names them `conversations-0.json`. Match the glob `conversations*.json`.
- `export_manifest.json`: `{"export_files":[{"path","size_bytes"}]}`.
- `user.json`: `id`, `email`, `phone_number`, `birth_year`, `chatgpt_plus_user`.
- `user_settings.json`, `message_feedback.json` (`id`, `conversation_id`, `user_id`, `rating` = `thumbs_up|thumbs_down`, `create_time` ISO string).
- `shared_conversations.json` (shared-link id, `conversation_id`, `title`, anonymity flag).
- `index.html` (new export viewer) or `chat.html` (older exports).
- Assets: `file-<id>-<name>.<ext>`, `file_<hex>-<name>.<ext>`, `<conversation-uuid>/image/`, `dalle-generations/`, `user-<id>/`.

Conversation object (one array element):

- `id`, `conversation_id`, `title` (string), `create_time`, `update_time` (epoch seconds, float).
- `current_node` (node id of the active leaf), `default_model_slug`, `is_archived`, `is_starred`,
  `gizmo_id` (custom GPT id or null), `memory_scope` (e.g. `"global_enabled"`), `is_do_not_remember`.
- `mapping`: object `{node_id: {id, message, parent, children[]}}`. The root node has `parent: null` and `message: null`.
  The root id can be `"client-created-root"`.

Message object (`mapping[id].message`):

- `id`, `author.role` = `system | user | assistant | tool`, `author.name` (tool name or null).
- `create_time` (epoch float or null), `update_time`, `status` (e.g. `finished_successfully`), `end_turn`.
- `weight` (1.0 visible, 0.0 hidden), `recipient` (`"all"` or a tool name), `channel` (null, `commentary`, `final`).
- `metadata`: `model_slug`, `attachments[]` (`id`, `name`, `size`, `width`, `height`),
  `is_visually_hidden_from_conversation` (true = skip in UI).
- `content.content_type` and its fields:
  - `text`: `parts` = list of strings.
  - `multimodal_text`: `parts` = strings or objects `{content_type:"image_asset_pointer", asset_pointer:"file-service://file-<id>" | "sediment://file_<hex>", width, height, size_bytes}`.
  - `code`: `language`, `text`. `execution_output`: `text`. `system_error`: `name`, `text`.
  - `thoughts`: `thoughts[] {content, summary, finished}`. `reasoning_recap`: UI placeholder.
  - `tether_quote`, `sonic_webpage`, `tether_browsing_display`, `computer_output`: tool output.
  - `user_editable_context`: `user_profile`, `user_instructions` (strings). This is the custom instructions.

To build the visible chat: start at `current_node`, follow `parent` to the root, reverse the list.
Then drop nodes with `message == null`, `weight == 0`, `is_visually_hidden_from_conversation == true`, or role `system`/`tool`.

Memory: a third-party guide says custom instructions and memory entries are in the export. Not confirmed for memory.
Custom instructions are confirmed as `user_editable_context` messages in a real sample.
No `memories.json` and no `user_system_messages.json` file was confirmed.

Minimal fixture:

```json
[{"id":"c1","title":"Hello","create_time":1748818512.68,"update_time":1748818524.46,
  "current_node":"n2","default_model_slug":"auto",
  "mapping":{
   "client-created-root":{"id":"client-created-root","message":null,"parent":null,"children":["n1"]},
   "n1":{"id":"n1","parent":"client-created-root","children":["n2"],"message":{"id":"n1",
     "author":{"role":"user","name":null,"metadata":{}},"create_time":1748818512.27,
     "content":{"content_type":"text","parts":["Hi"]},"status":"finished_successfully",
     "weight":1.0,"metadata":{},"recipient":"all","channel":null}},
   "n2":{"id":"n2","parent":"n1","children":[],"message":{"id":"n2",
     "author":{"role":"assistant","name":null,"metadata":{}},"create_time":1748818520.1,
     "content":{"content_type":"text","parts":["Hello!"]},"status":"finished_successfully",
     "end_turn":true,"weight":1.0,"metadata":{"model_slug":"gpt-4o"},"recipient":"all","channel":null}}}}]
```

## Claude (Anthropic)

Path: Settings > Privacy > Export data. Web and Claude Desktop only, not iOS or Android.
Team and Enterprise members can export only when an owner allows it.
The email link expires after 24 h and can work only once.
Large accounts get a manifest file. It lists `export_url` links (under "conversations") to several batch ZIPs.
Unzip each batch into its own folder, because the parts can overwrite each other.
Uploaded file bytes are not in the export. Artifacts are links only.

Archive layout (community sources, not listed by Anthropic):

- `conversations.json`: one JSON array of conversations.
- `users.json`: account data. `projects.json`: projects. `memories.json`: memory (in the first batch ZIP).

Conversation object:

- `uuid`, `name` (can be empty), `summary`, `created_at`, `updated_at` (ISO 8601 strings), `account.uuid`.
- `chat_messages[]`: `uuid`, `text` (flat text), `content[]` (blocks), `sender` = `human | assistant`,
  `created_at`, `updated_at`, `attachments[]`, `files[]`.
- Content block `type`: `text` (`text`), `thinking` (`thinking`), `tool_use` (`id`, `name`, `input`),
  `tool_result` (`name`, `content`; no `tool_use_id` in the export).
- A `human` message with only `tool_result` blocks is tool output, not a user turn.
- Messages are linear. There is no branch tree in the export.

`projects.json` (from a third-party test fixture): each project has `uuid`, `name`, `prompt_template` (project instructions),
`docs[]` with `uuid`, `filename`, `content`, `created_at`.

`memories.json` (third-party source): new accounts store memory as Markdown files with paths such as `/profile.md` and `/preferences.md`.
Older accounts have a summary text (`conversations_memory`) and per-project memories (`project_memories`). Exact keys: not confirmed.
One third-party guide says memory and projects are not in the export. Treat both files as optional.

```json
[{"uuid":"c1","name":"Hello","summary":"","created_at":"2026-01-15T10:30:00.000Z",
  "updated_at":"2026-01-15T10:31:00.000Z","account":{"uuid":"a1"},
  "chat_messages":[
   {"uuid":"m1","text":"Hi","sender":"human","created_at":"2026-01-15T10:30:00.000Z",
    "content":[{"type":"text","text":"Hi"}],"attachments":[],"files":[]},
   {"uuid":"m2","text":"Hello!","sender":"assistant","created_at":"2026-01-15T10:30:05.000Z",
    "content":[{"type":"thinking","thinking":"..."},{"type":"text","text":"Hello!"}],
    "attachments":[],"files":[]}]}]
```

## Grok (xAI)

Path: accounts.x.ai/data > Download account data. A guide also names grok.com Settings > Data controls > Export account data.
Grok chats inside X can be in the separate X archive instead. Link validity and wait time: not confirmed.
Sources disagree on a single JSON file or a ZIP. The file name is `prod-grok-backend.json`.

Shape (community sources, not confirmed by xAI):

```json
{"conversations":[
  {"conversation":{"id":"...","title":"Sample Chat",
                   "create_time":{"$date":{"$numberLong":"1712000000000"}}},
   "responses":[
     {"response":{"sender":"human","message":"Hello",
                  "create_time":{"$date":{"$numberLong":"1712000001000"}}}},
     {"response":{"sender":"assistant","message":"Hi!",
                  "create_time":{"$date":{"$numberLong":"1712000010000"}}}}]}]}
```

- Timestamps are MongoDB extended JSON: `{"$date":{"$numberLong":"<epoch ms as string>"}}`.
  Also accept `{"$date":"<ISO string>"}` and plain numbers (not confirmed).
- `sender` values differ between sources: `human`/`assistant` or `user`/`grok`. Compare case-insensitively and accept all four.

## Gemini (Google)

Chats: takeout.google.com > Deselect all > My Activity > All activity data included > Deselect all > Gemini Apps.
Gems: check the box "Gemini". Format: JSON or HTML (choose JSON). Archive: .zip or .tgz.
The link is valid for 7 days. Most users get it the same day. Large archives are split.

File: `Takeout/My Activity/Gemini Apps/MyActivity.json` (folder name is localized, e.g. German `Meine Aktivitäten`). Attachments sit next to it.

The file is one flat array. Each element is one prompt and its answer. There is no conversation id, no thread order and no chat title.

- `header` (e.g. `"Gemini Apps"`), `title` (`"Prompted <prompt text>"`, localized prefix, e.g. German `"Eingegebener Prompt: "`).
- `time` (ISO 8601 string, ms, `Z`), `products[]`, `activityControls[]`.
- `safeHtmlItem[] {html}`: the answer as escaped HTML.
- `subtitles`, `details`, `titleUrl`, `imageFile`, `audioFiles[]`, `attachedFiles[]`: optional.

```json
[{"header":"Gemini Apps","title":"Prompted Why does TCP need a three-way handshake?",
  "time":"2025-06-07T14:52:31.927Z","products":["Gemini Apps"],
  "activityControls":["Gemini Apps Activity"],
  "safeHtmlItem":[{"html":"<p>Short answer: reliability &amp; ...</p>"}]}]
```

Strip the localized "Prompted" prefix with a per-language list. Group turns into chats only by time gaps (a guess).
Saved info (Gemini memory) in Takeout: not confirmed. Gems file name and format: not confirmed.

Gemini can also import from others (since 2026-03): Settings > Import memory to Gemini (gemini.google.com/import).
It accepts ChatGPT and Claude export ZIPs, max 5 GB, max 5 ZIPs per day. Not in the EEA, Switzerland or the UK.

## Others (short)

- Meta AI: Meta help says you can request Meta AI app, meta.ai and glasses data as HTML or JSON. The help page did not load. Path and schema: not confirmed.
  The Meta AI chat in WhatsApp has a per-chat "Export chat" (plain text).
- Perplexity: a self-serve "Export my data" exists only for some accounts. Otherwise use a GDPR request by email (30 days).
  A third-party guide lists `account.json`, `conversations/`, `search_history.json`. Not confirmed.
- Mistral Le Chat: the help article names admin.mistral.ai/account/export with one "Export" button. File format: not confirmed.
- DeepSeek: no official help page found. From memory of real exports (not confirmed): `conversations.json` is an array with
  `id`, `title`, `inserted_at`, `updated_at` (ISO), `mapping {id: {id, parent, children, message}}`,
  `message.fragments[] {type: REQUEST | RESPONSE | THINK | SEARCH, content}`, `message.model`, `message.files`. Also `user.json`.
  Get a real sample before you ship a parser.
- Microsoft Copilot: privacy dashboard, see the table. One CSV file with typed prompts and answers. Column names: not confirmed.
- Character.AI: the export is account-wide and slow (weeks). Format: not confirmed.
- Pi (Inflection): no official export found. Use a GDPR request to the privacy contact.
- Dot (New Computer): closed on 2025-10-05. No export is possible now.

## Prompt approach

The user can paste a prompt into the old assistant and paste the answer into our app. This works for every assistant, also without a file export.

Anthropic (Claude import flow, Settings > Your Claude > Start import), short extract:

> "I'm moving to another service and need to export my data. List every memory you have stored about me, as well as any context you've learned about me from past conversations. Output everything in a single code block so I can easily copy it. Format each entry as: [date saved, if available] - memory content. ... Do not summarize, group, or omit any entries. After the code block, confirm whether that is the complete set or if any remain."

The full prompt also lists the categories: response instructions, personal details, projects and goals, tools and languages, preferences and corrections, other context.
To export from Claude, Anthropic suggests: "Write out your memories of me verbatim, exactly as they appear in your memory."

Google (Gemini, Import memory), short extract:

> "You are helping me import context from one AI assistant to another. Your job is to go through our past conversations and sum up what you know about me. ... refer to the individual you have learned about as 'the user' ..."

Its categories: Demographics, Interests and Preferences, Relationships, Dated Events/Projects/Plans, Instructions. Each entry has "Evidence" with a quote and a date.

OpenAI: no official import prompt found. OpenAI says custom instructions and memories do not move when you transfer exported conversations between accounts.

Recommendation: show one prompt in our import screen, based on the Anthropic text, and parse the code block line by line (`[date] - content`).

## Sources

- OpenAI export: https://help.openai.com/en/articles/7260999-how-do-i-export-my-chatgpt-history-and-data
- OpenAI transfer between accounts: https://help.openai.com/articles/9106926
- ChatGPT format (community): https://difegam.github.io/chatgpt-to-markdown/explanation/export-format and https://difegam.github.io/chatgpt-to-markdown/reference/data-models/
- ChatGPT and Claude format (community): https://tomzxcode.github.io/llm-conversations-viewer/docs/formats
- ChatGPT real sample with `user_editable_context`: https://github.com/adamkwhite/claude-memory-mcp/blob/07d70bfac7653339c92e532f3682c51905f29988/scripts/sanitized_chatgpt.json
- ChatGPT file list (third party): https://takeoutday.org/guides/export-chatgpt-conversations
- Claude export: https://support.claude.com/en/articles/9450526-export-your-claude-data
- Claude memory import and prompt: https://support.claude.com/en/articles/12123587-import-and-export-your-memory-from-other-ai-providers
- Claude parser (content block types): https://docs.rs/pond-db/0.3.2/src/pond/adapter/claude_ai_export.rs.html
- Claude `memories.json`, batch ZIPs: https://www.memoryplugin.com/tools/claude-memory-export
- Claude `projects.json` fixture: https://glama.ai/mcp/servers/@basicmachines-co/basic-memory/blob/c7d97decd6ae8470740b9bd501eb537677edd7c6/tests/cli/test_import_claude_projects.py
- Claude "no memory in export" (third party, conflicting): https://takeoutday.org/services/claude
- Grok shape and `$date`: https://ai-chat-importer.com/blog/how-to-export-grok-conversations
- Grok parser: https://pypi.org/project/grok-export-viewer/
- Grok path: https://chatexportguide-web.pages.dev/guides/grok
- Gemini Takeout: https://support.google.com/gemini/answer/16920332
- Gemini import: https://support.google.com/gemini/answer/16868299
- Gemini import prompt: https://9to5google.com/2026/03/26/gemini-import/
- Gemini MyActivity sample: https://krausality-com-spa.pages.dev/blog/export-gemini-chats
- My Activity fields: https://developers.google.com/data-portability/schema-reference/my_activity
- Meta AI: https://www.meta.com/help/artificial-intelligence/1314808549771571/
- Perplexity (third party): https://takeoutday.org/guides/export-perplexity-history
- Mistral: https://help.mistral.ai/en/articles/347623-how-do-i-export-my-data-from-le-chat
- Copilot: https://support.microsoft.com/en-us/privacy/manage-your-copilot-activity-history-in-the-privacy-dashboard
- Dot shutdown: https://techcrunch.com/2025/09/05/personalized-ai-companion-app-dot-is-shutting-down
- Character.AI (third party): https://www.roborhythms.com/how-to-export-character-ai-chats/

## What the app does (CHAT-267)

Entry: a Sidekick's settings > Import & export
(`lib/features/assistant/transfer/sidekick_transfer_page.dart`).

Import from a file:

1. The user picks the assistant and the ZIP or JSON file.
2. A background isolate reads the file (`export_reader_io.dart`). It reads
   the ZIP's central directory and inflates each wanted entry as a stream
   into a JSON element reader (`json_array_stream.dart`). Memory need is
   the size of the largest single chat, not of the file.
3. The file decides the format (`detectElementSource`), not the user's
   pick. Supported: ChatGPT, Claude (with `memories.json` and
   `projects.json`), Grok, Gemini Takeout, DeepSeek, our own export.
4. Kept: the custom instructions, the export's memory, the user's own
   messages (newest first, at most 400,000 characters), and, only when the
   user turns it on, the chats as Markdown (at most 50 MB, 300 KB a chat).
5. With no memory in the export, the app offers the distil step: the
   Sidekick's own model reads the user's own messages (never the answers)
   and lists facts. At most 120,000 characters (about 30,000 tokens), in
   chunks of 20,000. The screen says the model and that it costs tokens.
   It goes through the hosted route (api.chuk.chat) with no chat id.
6. The review shows every line. The user edits the profile and the
   instructions, removes notes, can drop the archive. Limits are shown.
7. Save sends `memory_import` (docs/WIRE_CONTRACT.md, "Sidekick import and
   export"). The raw file never leaves the device.

Import with a prompt: the prompt asks for `KIND | DATE | TEXT` lines in one
code block (`memory_prompt.dart`). The parser also reads Anthropic's
`[date] - content` form, tags, bullets and plain lines.

## Our own export

"Export <Sidekick>" writes a ZIP: `sidekick.json` (format
`chuk-sidekick-export`, version 1, documented in
`lib/features/assistant/transfer/sidekick_export_format.dart`),
`load_prompt.txt` (paste into another assistant), `README.txt`, and
`chats/NNN-<title>.md` when the user includes the chats. The import reads
this ZIP back, so memory can move from one Sidekick to another.
