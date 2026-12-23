# Brain dump sessions

Status: proposed, 2026-12-23. Nothing is built. Owner only, behind a build flag
that release builds never set.

The first version of this note proposed all-day listening. The owner decided
against it the same day: a button starts and stops the session.

## What it does

The owner presses one button and talks, for one minute or for hours during work.
The app does not answer. It keeps what matters: tasks, dates, notes, ideas. The
rest is dropped. The result is the same on the phone and on the desktop.

## The one hard rule: no recording is lost

Today a crash loses the whole recording. `AudioRecordingHandler` keeps all audio
in memory and writes the file only after stop
(`lib/features/chat/composer/audio_recording_handler.dart`, `stopAndTranscribe`).
The app also has no microphone foreground service, so Android can cut the
microphone when the app is in the background. So the session needs its own
recorder:

1. Write to disk every 2 seconds while recording. A crash costs 2 seconds at most.
2. Close a segment at the first speech pause after 60 seconds. With no pause, cut
   at 3 minutes with 2 seconds of overlap. Never cut on a fixed clock.
3. Seal each segment with the chat key. With no key, the session does not start.
4. Send a segment only from disk. Keep the lossless audio (FLAC) for 30 days on the
   device that recorded it, about 3.5 GB for 60 hours. Delete it earlier only by
   hand.
5. On app start, find open segments and repair them.
6. No audio frames for 10 seconds while a session runs: vibrate and notify.
7. Check free disk space before the start and during the session.

Test: kill the app, reboot, cut the network, take a phone call, fill the disk.
The sum of the segments must match the session time.

## Mute and silence

Mute closes the microphone. Nothing is recorded, sent or billed. The service
stays alive, so unmute works from the notification. Voice activity detection on
the phone drops silence; a 3 s pre-roll buffer in memory keeps the first word.

## Transcription

No live stream is needed, because nobody waits for an answer. Send finished
segments as files. The server route exists: `POST /v1/audio/transcriptions`.

| Route | Per audio hour | 60 h speech per month |
|---|---|---|
| Groq Whisper v3 turbo (in use) | 0.04 USD | 2.40 USD |
| Groq Whisper v3 (in use) | 0.111 USD | 6.66 USD |
| Fish `transcribe-2-pro` (from 2027) | 0.16 USD | 9.60 USD |
| Nemotron 3.5 streaming on the phone | 0 | 0, not tested on the Pixel |

Groq bills at least 10 s per request, so join short segments.

A WebSocket is not used. It gives live text only. It costs open time, it ends
after 3 hours (Fish), and a dropped link still needs the file. The better model
does not need it either: Fish has a file model.

Open: which model is better for this voice. Test 30 real clips with both before
the main model is fixed.

## Bad transcripts

The user cannot remember what was said, so the app must find a bad transcript by
itself. Two steps:

1. Checks by code, on each segment: much speech but few words, repeated phrases,
   known invented sentences ("Untertitel ...", "Vielen Dank fuers Zuschauen"),
   low confidence from the model.
2. The sorter marks passages that make no sense. It must not guess and must not
   repair a name silently.

A marked segment goes to the second model with its audio. The sorter then sees
both texts. Still unclear: the day list shows the line as "unclear" with a play
button for that place. A task from an unclear passage is never dropped.

Hint from the Plauder history (1,641 dictations, Whisper): 14 texts contain
"Untertitel" or "Amara", 19 clips over 4 s have very little text. Not checked by
ear.

## Sorting

- A cheap model reads the transcript every few minutes and again at the end with
  the whole session. The end pass merges duplicates and corrections ("no, not
  Friday, Monday").
- Classes: task, date, note, idea, question for the Sidekick, nothing.
- Facts go to topic memory (`docs/agents/TOPIC_MEMORY.md`, source kind `voice`).
- Each result links to its place in the transcript.
- Private topics are dropped by rule ("not for the notes") and by the model. This
  happens after transcription, so the provider has heard them. Only mute and the
  voice check act before.
- Mail, orders and deletion are only proposed. One tap runs them.

## Start buttons

- Android: long press on the app icon (shortcut, can be pinned to the home
  screen), widget, quick settings tile. None of them exists today.
- Linux: `chuk-chat --brain-dump` for a dwl key.
- Only one device records at a time. The segments of all devices go to the same
  Sidekick on the host.

## Own voice only (later, optional)

No training is needed. A ready 28 MB model makes a voice print from a few
recordings; the phone compares each speech segment with it. The Plauder history
can be the enrolment. Limits: whisper, a cold, two people at once, very short
words. The check must mark, not delete, until it is proven.

First test on the PC, 2026-12-23 (CAM++ VoxCeleb through sherpa-onnx, print from
12 Plauder clips): with 2 s of speech, 57 own clips and 26 foreign voices were
separated with no error (lowest own score 0.49, highest foreign 0.37). This is
the easy case: own clips close to the microphone, foreign voices from videos.
Distance, noise, the Pixel and people in the same room are not tested.

## Steps

1. Recorder, mute, start buttons, session list with playback, transcript.
2. Sorter, tasks and topic memory, session summary.
3. Voice check, transcription on the phone.
