#!/usr/bin/env python3
"""Episode 19 assets: the real ciphertext of the speech chat.

1. The chat the film shows (prompt + the streamed answer) -> sealChatPayload envelope
   {"v":"2",...} (v3 payload, deflate frame, AES-256-GCM, random key thrown away), via
   chukvid.cipher.seal_chat. That JSON is what encrypted_chats.encrypted_payload holds.
2. Three neighbour rows of the same user: real ciphertext of plausible chats; only the
   ciphertext is ever shown.
Run once:  python3 _work/make_assets.py   -> _work/cipher.json
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "_lib"))
sys.path.insert(0, str(HERE))
from chukvid import cipher  # noqa: E402
from story import ANSWER, PROMPT  # noqa: E402

key = cipher.new_key()
env, env_text = cipher.seal_chat([
    {"role": "user", "text": PROMPT},
    {"role": "assistant", "text": "\n\n".join(ANSWER)},
], key)

OTHERS = [
    ("which suit colour works for an outdoor wedding in june?", "2026-12-09 21:14:52+00"),
    ("how do i book a minibus for 14 people?", "2026-12-07 18:02:11+00"),
    ("ideas for a stag weekend that isn't too expensive", "2026-12-02 20:47:36+00"),
]
others = []
for text, ts in OTHERS:
    _, t = cipher.seal_chat([{"role": "user", "text": text}], key)
    others.append({"id": cipher.uid(), "payload": t, "updated_at": ts})

out = {
    "user_id": cipher.uid(),
    "row_id": cipher.uid(),
    "updated_at": "2026-12-11 22:41:07+00",
    "envelope": env,
    "envelope_text": env_text,
    "others": others,
}
(HERE / "cipher.json").write_text(json.dumps(out, indent=1))
print("envelope chars", len(env_text), "| ciphertext chars", len(env["ciphertext"]))
