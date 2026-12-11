#!/usr/bin/env python3
"""Episode 17 assets: the real ciphertext of the chat the film shows.

The chat (prompt + the answer the film streams) goes through chukvid.cipher.seal_chat,
which is sealChatPayload: v3 payload JSON -> deflate frame -> AES-256-GCM -> envelope
{"v":"2","kv":1,"nonce","ciphertext","mac"}. The key is random and thrown away.
Three neighbour rows of the same user are real ciphertext of other short chats; only their
envelopes are shown, never their text.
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

others = []
for text, when in (("how do i ask for two days off next week", "2026-12-09 18:22:05+00"),
                   ("explain notice periods in plain english", "2026-12-07 21:40:13+00"),
                   ("a quick dinner with rice and spinach", "2026-12-03 19:05:51+00")):
    _, t = cipher.seal_chat([{"role": "user", "text": text}], key)
    others.append({"id": cipher.uid(), "payload": t, "updated_at": when})

out = {
    "user_id": cipher.uid(),
    "row_id": cipher.uid(),
    "updated_at": "2026-12-11 09:14:38+00",
    "envelope": env,
    "envelope_text": env_text,
    "others": others,
}
(HERE / "cipher.json").write_text(json.dumps(out, indent=1, ensure_ascii=False) + "\n")
print("ciphertext chars:", len(env["ciphertext"]), "envelope chars:", len(env_text))
