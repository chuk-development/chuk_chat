# Assistant surface

Chuk Chat can take the Android assistant role. Swiping up from a bottom
corner opens a translucent surface. It listens for a question, shows the
transcript and writes the answer. Device tools can use screen context when
the user grants access.

Ported from the `assistend` prototype (`/home/user/git/assistend`). Groq and
LiveKit did not come with it — speech and model both run through the API proxy
the chat already uses.

## Where it lives

| Layer | Files |
|---|---|
| Overlay UI | `lib/features/assistant/assistant_overlay.dart` |
| Result cards | `lib/features/assistant/assistant_cards.dart`, `lib/features/assistant/assistant_result.dart` |
| Turn loop | `lib/features/assistant/assistant_session.dart` |
| Account handoff | `lib/features/assistant/assistant_account.dart` |
| Endpointed mic | `lib/features/assistant/assistant_microphone.dart` |
| Tools | `lib/features/assistant/assistant_tools.dart` |
| Model pin + prefs | `lib/features/assistant/assistant_config.dart` |
| Native channel wrappers | `lib/features/assistant/assistant_bridge.dart` |
| Settings page | `lib/features/settings/screens/assistant_settings_page.dart` |
| Kotlin | `android/app/src/main/kotlin/dev/chuk/chat/assist/` |

Kotlin classes: `AssistantHostActivity` (the `chuk/assistant` MethodChannel —
`MainActivity` extends it), `AssistOverlayActivity` (the `ASSIST` intent,
transparent, own task affinity), `AssistAccessibilityService` (screen text,
scrolling, taps, screenshots), `AssistNotificationListenerService`,
`AssistantAudio`, `PendingAudio`, `AssistantRuntime`.

## One turn

1. With permission, the assist activity starts Android AudioRecord in
   `onStart`. `PendingAudio` holds up to ten seconds of 16 kHz mono PCM16 in
   memory until Flutter subscribes to `chuk/assistant/audio`. The in-app
   preview starts on subscription. Both stop on cancellation or activity
   stop. The listening indicator waits for the first frame.
2. The overlay engine skips chat startup. It asks the launcher engine for a
   usable access token over `chuk/assistant/account`. When the launcher is
   absent it initializes Supabase itself and restores a stashed session
   through the same recovery procedure as AuthGate. A network failure leaves
   the stash intact. Both transcription and multiplex authentication use
   this account source.
3. At the end of speech the microphone closes. The session holds one WAV
   while the account loads, then sends it to `POST /v1/ai/transcribe-audio`
   with the selected language. A transient failure offers an explicit
   retry with that recording. Closing the surface discards the buffer.
   The transcript appears as soon as the recognizer returns it.
4. `WebSocketChatService.sendStreamingChat` runs the turn over the shared
   `/v2/ws` multiplex socket with `tools: assistantToolSchemas`.
5. Native `tool_calls` come back as `ChatStreamEvent.toolCalls`. Each call runs
   against `AssistantBridge` or the server proxy; the results go into the
   history as `role: "assistant"` + `tool_calls` followed by one `role: "tool"`
   message per result, and the next pass sends an **empty** message — the tool
   results are the model's input, not a synthetic user turn. Same shape the
   chat tool loop uses (`tool_call_handler.dart`).
6. The answer appears in writing. The microphone reopens for follow-ups.
   Pause releases the recorder and discards any unfinished utterance.

## The model is pinned, and reasoning cannot be turned off

`kAssistantModelId = 'z-ai/glm-5.3-flash'`, `fireworks/serverless`,
`kAssistantReasoningEffort = 'low'`.

`low` is **not** a preference, it is the floor. GLM 5.3 is a thinking-only
model. Verified live against both routes on 2026-09-12:

- OpenRouter, `reasoning: {effort: "none"}` →
  `400 Reasoning is mandatory for this endpoint and cannot be disabled.`
  Model-level `reasoning: {mandatory: true, supported_efforts: [max, high, low],
  default_effort: max}`.
- Fireworks direct, `reasoning_effort: "none"` →
  `400 GLM-5.3 is a thinking-only model; disabling thinking
  (reasoning_effort='none') is not supported.` `chat_template_kwargs:
  {thinking: false}` fails with the same error.

The API server already drops a `none` for models flagged
`reasoning_mandatory` (`api_server/chat/reasoning.py`, pinned by
`tests/test_reasoning_mandatory.py`), so sending one would not disable
anything — it would silently fall back to the provider default `max`, which is
slower. `assistant_tools_test.dart` asserts the constant stays off `none`.

To get reasoning genuinely off, the model has to change. Tool-capable
alternatives with `reasoning_mandatory: false` and a `none` level:
`deepseek/deepseek-v4-flash-0731`, `deepseek/deepseek-v4-pro-0813`,
`moonshotai/kimi-k3`, `qwen/qwen3.6-27b`. It is a one-line change in
`assistant_config.dart`.

## Endpointing

`AssistantMicrophone` measures RMS in each frame. Its threshold is the
larger of 0.006 and 3.2 times the estimated noise floor. It keeps 320 ms of
pre-roll, requires 180 ms of voiced frames, ends after 560 ms of silence and
caps the utterance at 30 s. The meter listens separately from the panel so
it can repaint without rebuilding the answer.

`test/features/assistant/assistant_session_test.dart` feeds PCM through the session,
checks the multipart upload, and simulates transcription and model replies.
`PendingAudioTest` covers the native queue. These tests do not measure
hardware latency or exercise Android's permission dialog.

## Tools

`assistantTools` is deliberately **not** the chat registry. The surface is
latency-critical and every schema is paid for in every spoken turn, so
artifacts, GitHub and the rest stay out (a test pins this).

Device: `read_screen`, `find_on_screen`, `look_at_screen`, `tap_text`,
`system_action`, `open_app`, `open_maps`, `list_apps`, `find_contact`,
`call_contact`, `send_sms`, `set_timer`, `set_alarm`, `clock_action`,
`media_control`, `now_playing`, `volume`, `get_location`,
`recent_notifications`, `get_time`.

Server, through the proxy: `web_search` (`/v1/tools/brave/search`),
`search_places` and `search_restaurants` (Brave Local, via
`searchPlacesWithMap` / `searchRestaurantsWithMap` in `map_tools.dart`),
`weather`.

`look_at_screen` takes an accessibility screenshot and sends it to the same
model as a `data:image/jpeg;base64,…` image — GLM 5.3 Flash is multimodal, so
there is no second vision model.

**Navigation goes through `open_maps`**, which fires a `geo:` intent with no
package, so the user's own maps app handles it. `open_app` with a guessed name
like "Google Maps" opens whatever the fuzzy match finds, and many devices have
no Google Maps at all.

A tool returns an `AssistantToolOutcome`: the JSON the model reads, plus an
optional `AssistantCard` the surface draws. Cards are built from the data the
tool already holds — waiting for the model to copy an address or a rating into
a tag costs a round trip and gets it wrong often enough to matter.

## Adding a device capability

Three edits, in this order:

1. a wrapper in `lib/features/assistant/assistant_bridge.dart`,
2. a handler branch in `AssistantHostActivity.kt`,
3. an `AssistantTool` entry in `lib/features/assistant/assistant_tools.dart`.

## Traps

- The gesture uses a separate Flutter engine. `AssistantOverlayApp` matches
  only `/assistant-overlay` and mounts a single route. Closing the last route
  finishes the activity. Keep `noHistory` off so Android can return a
  permission result. The activity explicitly finishes on stop.
- The route name is in two places that have to agree:
  `assistantOverlayRouteName` in `assistant_overlay.dart` and
  `getInitialRoute()` in `AssistOverlayActivity.kt`.
- Screenshots go to a model, so `AssistAccessibilityService` scales the long
  edge to 1280 px and encodes JPEG. Full-resolution PNG is too large.
- Nothing in `lib/features/assistant/` may carry its own palette. Every colour comes off
  `Theme.of(context).colorScheme`, which Chuk Chat derives from the user's
  accent, background and contrast.

## Permissions

The settings page (`Settings → AI & Chat → Assistent`) sets the assistant role
and shows the state of each permission. All of them are granted in a system
screen, so the page re-reads them on `AppLifecycleState.resumed`.

| What | Needed for |
|---|---|
| Assistant role | The home gesture opening Chuk Chat at all |
| Accessibility service | Screen text, screenshots, tapping in other apps |
| Notification access | Recent notifications, media transport control |
| Contacts | `call_contact`, `send_sms` |
| Location | Places nearby, navigation |
| Microphone | Everything |

The onboarding tour points at the settings tile as its last step
(`_Step.pointerSettingsAssistant`), and skips straight to the finale on every
platform that is not Android.
