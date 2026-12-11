#!/usr/bin/env python3
"""Episode 18 assets: the real ciphertext of the chat the video shows.

The chat (prompt + answer, the same text episode.py puts on screen) is sealed exactly
like sealChatPayload: payload JSON v3 -> frame 0x00|codec 1 (raw deflate)|uint32 LE length
-> AES-256-GCM -> envelope {"v":"2","kv":1,"nonce","ciphertext","mac"}. The key is random
and thrown away. Neighbour rows of the same user are real ciphertext of plausible chats;
their text is never shown.
Run once:  python3 _work/make_assets.py   -> _work/cipher.json
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "_lib"))
from chukvid import cipher  # noqa: E402

sys.path.insert(0, str(HERE))
from story import ANSWER, PROMPT  # noqa: E402

key = cipher.new_key()
env, env_text = cipher.seal_chat(
    [{"role": "user", "text": PROMPT}, {"role": "assistant", "text": "\n\n".join(ANSWER)}], key)

others = []
for text, when in (("what is a fair rent for a 2-room flat in Leipzig?", "2026-12-10 21:47:12+00"),
                   ("explain APR vs interest rate like I'm five", "2026-12-09 18:03:55+00"),
                   ("cheap dinner ideas for a week, 2 people", "2026-12-07 12:30:41+00")):
    _, t = cipher.seal_chat([{"role": "user", "text": text}], key)
    others.append({"id": cipher.uid(), "payload": t, "updated_at": when})

out = {
    "user_id": cipher.uid(),
    "row_id": cipher.uid(),
    "updated_at": "2026-12-11 09:41:07+00",
    "envelope": env,
    "envelope_text": env_text,
    "others": others,
}
(HERE / "cipher.json").write_text(json.dumps(out, indent=1))
print("envelope", len(env_text), "chars | ct chars", len(env["ciphertext"]))
