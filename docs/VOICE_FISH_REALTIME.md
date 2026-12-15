# Voice mode on Fish Audio Realtime1-Mini (handover, 2026-12-15)

Owner decision 2026-12-15: **remove the whole LiveKit voice stack** (`api_server/voice/`,
`lib/features/voice/` LiveKit parts, the old `FEATURE_VOICE_MODE` placeholder) and replace it with
Fish Audio **Realtime1-Mini** through the Fish API. Live launch only after Fish grants
zero data retention (§5). A new UI is in progress at the same time. This file is the
handover for the agent that builds it: what the model is, what is tested, where the key
is, the target design, and what to research before it goes live.

The owner tested it in the browser demo: "extremely good, speaks German extremely
well". Open points from his test: it sometimes says things twice, and the voice
clone was not clearly good. See §6.

## 1. The model

| Item | Value |
|---|---|
| What | Full-duplex speech-to-speech voice agent. Audio in, audio out, no STT step. Tools supported. |
| Endpoint | `wss://api.fish.audio/v1/realtime?model=realtime-1-mini` |
| Auth | Header `Authorization: Bearer <FISH_API_KEY>`. A browser cannot set this header, so a server must relay. |
| Protocol | OpenAI Realtime API, GA event names. OpenAI SDKs work with `base_url=https://api.fish.audio/v1`, model `realtime-1-mini`. |
| Price | 1.20 USD per session hour, billed from `session.created` until close, silence included, rounded up to the second. |
| Benchmarks (vendor page, 2026-12-13) | Artificial Analysis S2S index 84.9 (#5 of 23), Big Bench Audio 99.7, tau-Voice 2.0 80.7, Cekura real calls 86.6 % (best tested), median response about 1.5 s. |
| Architecture | Thinker: 35B MoE, 3B active (from Qwen3.5-35B-A3B). Turn detector ATD every 320 ms. Hosted voice layer: Fish "Live 3" (closed). |
| Open weights | Thinker and ATD on Hugging Face, Fish Audio Community License v1.1 (free under 500k USD revenue, hosting it for others needs a license). Self-hosting needs an 80 GB GPU (BF16) and gives NOT the hosted quality (no Live 3, only a TTS cascade). Not an option for us now. |

Docs: <https://docs.fish.audio/api-reference/endpoint/websocket/realtime>.
Blog: <https://fish.audio/blog/fish-audio-realtime1-mini/>.

### Session settings that matter

- `audio.input.format` / `audio.output.format`: `{"type":"audio/pcm","rate":24000}` (8 to 48 kHz), or G.711 `audio/pcmu` / `audio/pcma`.
- `audio.output.voice`: a Fish voice ID (32 hex chars). Other values (`alloy`) are ignored, then the default voice "Reese" (US English) speaks. **Never use Reese for German.**
- `fish.language`: `"de"`. Without it, language is detected per sentence.
- `audio.input.turn_detection`: only `eagerness` (`auto|low|medium|high`), `create_response`, `interrupt_response` apply. `null` = manual turns.
- `audio.input.transcription`: `{"language":"de"}` gives caller transcripts (`transcribe-2-pro`). The agent does not need them.
- `reasoning.effort` (`none` to `xhigh`) or `fish.thinking`. Keep thinking on: it starts before the caller ends, so it adds little latency.
- `fish.include_reasoning: true` streams `response.reasoning_text.delta`. Off by default. Do not show it to users.
- `fish.audio_lead_ms` 0 to 500 (default 100): audio is sent at playback pace, this much early.
- `fish.no_backchannel`: backchannel styling is for English calls only.

### Behaviour

- Audio deltas arrive at playback pace in pieces up to 320 ms. Play them through a small jitter buffer (40 to 100 ms).
- On `input_audio_buffer.speech_started`, drop the buffered playback at once. The server cuts the history to what was heard. `conversation.item.truncate` has no effect.
- Tool calls: arguments come whole in one `response.function_call_arguments.done`. Send `function_call_output`; the agent continues by itself (no `response.create` needed). Results within 120 s, max 240 KiB per event.
- The model often says a filler ("Einen Moment, ich schaue kurz nach.") in its own response before the tool result. Do not add a filler of our own (`duplex.py` `with_filler` must stay off for this engine).
- Errors that close the call: `no_free_session` (all busy 10 s, not billed), `atd_unavailable`, `engine_failed`. Fall back to the pipeline engine.

## 2. Tested on 2026-12-15 (demo, real API)

- German: correct text for numbers, umlauts, long compounds ("Streichholzschächtelchen"). Owner: speaks German extremely well. Vendor: Thinker "evaluated on English calls only"; ATD evaluated on 10 languages incl. German (85 to 93 % end-of-turn F1).
- Reasoning text is **English**, also on German calls.
- Tool calling: correct tool and arguments (`bestellstatus {"bestellnummer":"47113"}`), filler, then answer after the result.
- Voice cloning: `POST https://api.fish.audio/model` (multipart, `type=tts`, `train_mode=fast`, `visibility=private`, `voices=<file>`, `enhance_audio_quality=true`). The clone is `state: trained` at once and works as `audio.output.voice`. `DELETE /model/{id}` removes it. Quality of the clone: owner not sure. Compare with a 30 to 60 s clean sample before we offer it.
- Own voices: `GET /model?self=true`. Library: `GET /model?language=de&sort_by=task_count`.
- API credit: `GET /wallet/self/api-credit` (`available_credit`). HTTP 402 `insufficient_balance` on connect = no API credit. Subscription credits do not count.
- Cost of all tests: about 0.03 USD.

Demo with all of this: `/home/user/git/fish-realtime-demo` (local repo, no remote).
`server.py` = relay + `/api/clone`, `/api/voices`, `/api/credit`; `static/index.html`
= mic worklet, playback, interruption, 13 mock tools, reasoning view, latency, cost.
Every call is logged to `_scratch/calls/*.jsonl` there.

## 3. Key

`FISH_API_KEY` is in `/home/user/git/chuk_chat/.env` and `/home/user/git/api_server/.env`
(set 2026-12-15 with `env-set`, never read the files). Owner key, team "My Team",
pay-as-you-go API credit.

**The key must never go into the Flutter app** (no `--dart-define`, no asset). The app talks
to our server or the LiveKit worker; only the server holds the key. Fish has no
ephemeral client tokens that we know of: research this (§5).

## 4. Target design (replaces LiveKit)

**Split of work.** Realtime1-Mini is the voice in front: the user talks to it live. It does
not do the real work. For anything bigger it calls a tool that hands a task to a
background model (the normal chat model or the Agents host), then speaks a short result.
This is the same idea as `delegate_task` in `docs/VOICE_CALL_LAYER.md`, but without LiveKit.

**No images.** Realtime1-Mini is audio-text only (Hugging Face: Audio-Text-to-Text). The
Realtime API has no image input (`input_image` is not in the client events). Camera or
image questions go through a tool to a vision model in the background; the result comes
back as text in the `function_call_output`.

**Data path.**

```
Flutter app (mic, AEC, playback)
   ⇅ WebSocket, app auth (Supabase JWT), PCM 24 kHz base64 in OpenAI Realtime events
api_server: /voice/realtime relay
   - holds FISH_API_KEY, sends session.update (prompt, tools, voice, fish.language=de)
   - runs server tools; delegate_task → background model → function_call_output
   - meters session seconds for credits; ends the call on no credit
   ⇅ wss://api.fish.audio/v1/realtime?model=realtime-1-mini
Fish Audio
```

Why a relay and not app → Fish direct: the key must stay on the server, Fish has no
documented short-lived client token, and billing plus tools must be server side.
The demo relay (`/home/user/git/fish-realtime-demo/server.py`, about 60 lines) is the
working pattern; the page `static/index.html` shows the client side (mic worklet,
jitter buffer, drop playback on `speech_started`, tool round trip).

**Tools for the voice agent (first set).**
- `delegate_task(task)`: hand work to the background model. Return at once with an id, or
  wait up to about 20 s; Fish allows 120 s per result. The model fills the gap itself.
- `task_result(id)`: read a finished task.
- `look_at_image()` / `look_at_screen()`: send the last camera frame or upload to a vision model, return a text description.
- `web_search(query)`, `weather`, `time`: quick answers without delegation.
- `end_call()`: hang up after the goodbye.

**Client (Flutter).** Record 24 kHz mono PCM with echo cancellation on (speakerphone!),
send 20 to 100 ms chunks. Play deltas through a 40 to 100 ms jitter buffer. On
`input_audio_buffer.speech_started` drop all buffered audio. Show the agent text from
`response.output_audio_transcript.delta` and user text from
`conversation.item.input_audio_transcription.completed`.

**What to remove.** `api_server/voice/` (LiveKit worker, Inworld STT/TTS, `inworld_s2s.py`,
`duplex.py` filler, `backchannel.py`), the LiveKit server in the Dokploy stack, `VOICE_TOKEN_URL`,
and the LiveKit client code in `lib/features/voice/`. Keep `VoiceCallAftercare` (call row + summary
at the end) and the delegates in `lib/features/chat/voice/` if the new UI still
needs them. Check `docs/VOICE_CALL_LAYER.md` before you delete.

## 5. Research before live

- **Zero data retention.** Only with an enterprise agreement (support@fish.audio, or "Contact Sales" in Developer → Billing). Without it, Fish keeps audio, transcripts, instructions and tool arguments in call records. chuk.chat promises privacy, so **no live launch without ZDR**. Ask for ZDR on all models (Realtime, TTS, ASR) and a DPA (GDPR).
- EU data residency: none found. Ask in the same mail.
- Concurrency: 1 open call = 1 slot. Pay-as-you-go 5, Starter (20 USD/month) 10, Growth (100) 15, Scale (500) 50. Plan for peak calls; handle `no_free_session` / HTTP 429.
- Terms: using the API inside chuk.chat is normal use. Check the API terms for resale and for user voice clones (consent, impersonation).
- Cost model: 1.20 USD/h vs the current pipeline cost per minute; set user credit price per minute.
- German quality with more voices; pick 2 to 3 German default voices. Test a cloned voice with a good sample.
- Repeated sentences (owner test): find the cause in the demo call logs. Suspects: echo (speaker into mic without headphones), our own filler instruction (removed from the demo prompt), a stalled reply that the server restarts.
- Mobile: echo cancellation on Android/iOS (LiveKit does it in the room; check with speakerphone).
- Latency from the EU (Fish servers not stated), and with the LiveKit hop.
- Ephemeral client tokens: not documented. Keep the server relay.

## 6. Pricing page (Developer → Billing, 2026-12-15)

| Plan | Price | Credit | Concurrent | API voice models |
|---|---|---|---|---|
| Pay as you go | 0 | top-up, never expires | 5 | 10 |
| Starter | 20 USD/month | 20 USD, valid 3 periods | 10 | 200 |
| Growth | 100 USD/month | 100 USD | 15 | 10,000 |
| Scale | 500 USD/month | 500 USD | 50 | unlimited |

No plan includes ZDR. Subscription credit is used before top-up credit.
