# Always-on listening ("Ear")

Status: proposed, 2026-12-23. Nothing is built. Owner idea: the app listens all
day, finds what matters, and files it or does it. The user can mute it.

## Decision to make

Cut on the phone, stream only speech. Do not hold one cloud stream open for 24
hours. Reasons:

- A provider stream ends by itself: Fish after 3 hours, Soniox after 5 hours.
- Providers bill open time, silence included.
- A cut on the phone survives offline time. A stream does not.

| Option | List price per hour | 24 h, 30 days | 3 h speech per day, 30 days |
|---|---|---|---|
| Fish `transcribe-stream-2` | 0.26 USD (0.12 until 2026-12-31) | 187 USD | 23 USD |
| Soniox real-time | about 0.12 USD | 86 USD | 11 USD |
| Fish `transcribe-2-pro` (file) | 0.16 USD (0.06 until 2026-12-31) | 115 USD | 14 USD |

3 hours of speech per day is an assumption. Measure it in the pilot.

## Pipeline

1. **Record.** Android foreground service, type `microphone`, 16 kHz mono.
2. **Gate on the phone.** Voice activity detection, 2 s pre-roll. Then a speaker
   check against the enrolled voice of the user. Other voices and TV are dropped
   before upload.
3. **Spool.** Each speech segment gets an ID, a start time and a state. It is
   sealed on disk before it is sent. The phone deletes it only after the server
   confirms the text. Reuse `voice_spool_service.dart` and the outbox.
4. **Transcribe.** Live stream while the user speaks. If the link fails, send the
   segment again later, with its original time. The ID prevents duplicates.
5. **Sort.** A cheap model puts each finished passage in one class: command,
   task, date, fact, or nothing. It sees the last minutes and `NAMES.md`.
6. **File or do.** Facts go to topic memory (`docs/agents/TOPIC_MEMORY.md`,
   source kind `voice`). Tasks go to the task list. Commands go to the Sidekick.
7. **Show.** One day view: what was heard, what was done, undo on each line.

## Rules

- Only the voice of the user can start an action. A video that says "delete my
  mail" does nothing.
- Notes and tasks are saved at once. Anything that leaves the account (mail,
  message, order) or deletes data waits for one tap.
- The wake name gives an immediate answer. Without the name the Ear stays silent
  and only files.
- "Nothing" is the default class. A full inbox of junk ends the product.
- Audio is deleted after the text is confirmed.

## Mute

- Mute always has an end: 30 min, 2 h, until tomorrow, until I leave this place.
  Permanent mute is a separate choice.
- The service stays alive while muted, but the microphone is closed. Android
  does not let an app start a microphone service from the background.
- A dead man's check: no audio frames for some minutes, but not muted = notify.

## Provider

Start with Soniox, test Fish against it.

| | Soniox | Fish |
|---|---|---|
| Resume after a drop | yes, short window, no loss | no, open a new session |
| Retention | real-time: no storage (vendor statement) | zero retention only by agreement |
| EU processing | yes, on request | no regional host documented |

Fish stays the plan for the spoken conversation (`docs/VOICE_FISH_REALTIME.md`).
German accuracy in far-field speech is not tested for either one.

## Platforms

- Android first, then Linux.
- iOS later: after a phone call an app in the background often cannot start the
  microphone again. The user must open the app.
- Android does not let a microphone service start at boot. After a reboot the
  user must tap once.

## Risks

- German law, section 201 StGB: recording private speech of others without
  consent can be a crime. It is open if transcription without storage counts. The
  speaker check lowers the risk; it does not remove it. Get legal advice
  before the public launch.
- Google Play policy for all-day recording is not checked.
- Battery use is not measured.

## Market

Omi (MIT, open source, pendant and phone app, always on), Bee (Amazon),
Limitless (bought by Meta, sales stopped). Plaud records on a button press.
Read the Omi code before we build the segment logic.

## Own code to reuse

`plauder` (dictation, cleanup, vocabulary learning), the voice outbox,
topic memory, proactive agent (`docs/agents/PROACTIVE.md`). Missing: voice
activity gate, speaker check, microphone service, streaming relay, sorter.

## Steps

1. Benchmark: the same German everyday audio through Soniox, Fish, Whisper.
2. Pilot on the owner's phone for 7 days: record, gate, spool, transcribe, day
   view. No actions. Measure battery, speech hours, lost segments, cost.
3. Sorter plus memory and tasks. Measure junk and missed items against the
   pilot transcripts.
4. Commands with the wake name and the one-tap confirmation.
5. Product: opt-in, enrolment, price, legal text.

Go on after step 2 only if no segment is lost and battery use is acceptable.
