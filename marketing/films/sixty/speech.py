"""Generate any missing takes in the working directory. Running this spends credits."""

import os
from pathlib import Path
import requests

takes = {
    "secret": "[quietly] Okay, so... I haven’t told anyone this yet.",
    "sixty": "[surprised] Sixty? [short pause] [smiling] I could do sixty.",
    "question": "[hesitant] Does this sound like an apology?",
    "there": "[softly] I'm sorry. [short pause] I should have been there.",
}

for name, text in takes.items():
    path = Path(name + ".mp3")
    if path.exists():
        continue
    response = requests.post(
        "https://api.elevenlabs.io/v1/text-to-speech/"
        + os.environ["ELEVENLABS_VOICE_ID"],
        params={"output_format": "mp3_44100_128"},
        headers={"xi-api-key": os.environ["ELEVENLABS_API_KEY"]},
        json={
            "text": text,
            "model_id": "eleven_v3",
            "voice_settings": {"stability": 0.5},
        },
        timeout=60,
    )
    if not response.ok or not response.headers.get("content-type", "").startswith(
        "audio/"
    ):
        raise RuntimeError(
            f"ElevenLabs could not create {name} (HTTP {response.status_code})"
        )
    path.write_bytes(response.content)
