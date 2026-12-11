#!/usr/bin/env python3
"""Episode 25 assets: the real ciphertext of the chat the film shows.

The chat (prompt + answer, exactly as episode.py shows them) is sealed like sealChatPayload:
v3 payload JSON -> deflate frame -> AES-256-GCM envelope {"v":"2","kv":1,nonce,ciphertext,mac}.
The key is random and thrown away. Neighbour rows of the same user: real sealed chats of
plausible, fictional text; only their first characters are shown.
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
env, text = cipher.seal_chat([{"role": "user", "text": PROMPT},
                              {"role": "assistant", "text": "\n\n".join(ANSWER)}], key)
others = []
for t, when in (("Plan a two-day offsite for twelve people, budget 3,000.", "2026-12-11 08:52:10+00"),
                ("Rewrite this job ad so it sounds less stiff.", "2026-12-10 16:20:44+00"),
                ("Summarise the supplier contract, point out the notice period.", "2026-12-09 11:07:31+00")):
    _, ot = cipher.seal_chat([{"role": "user", "text": t}], key)
    others.append({"id": cipher.uid(), "payload": ot, "updated_at": when})

out = {"user_id": cipher.uid(), "row_id": cipher.uid(), "updated_at": "2026-12-11 09:14:03+00",
       "envelope": env, "envelope_text": text, "others": others}
(HERE / "cipher.json").write_text(json.dumps(out, indent=1))
print("envelope", len(text), "chars, ciphertext", len(env["ciphertext"]), "chars")
