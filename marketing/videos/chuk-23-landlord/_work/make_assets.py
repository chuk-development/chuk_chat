#!/usr/bin/env python3
"""Episode 23 assets: the real ciphertext of the deposit chat (old turn + new reply).

The whole chat (the October turn and the new turn, exactly as the film shows them) goes through chukvid.cipher.seal_chat
= sealChatPayload (lib/services/encryption_service.dart): payload JSON v3 -> deflate frame ->
AES-256-GCM, envelope {"v":"2","kv":1,nonce,ciphertext,mac}. The key is random and thrown away.
Neighbour rows of the same user: real ciphertext of other, plausible chats.
Run once:  python3 _work/make_assets.py   -> _work/cipher.json
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "_lib"))
sys.path.insert(0, str(HERE))
from chukvid import cipher  # noqa: E402
from story import ANSWER, OLD_ANSWER, OLD_PROMPT, PROMPT  # noqa: E402

key = cipher.new_key()
env, text = cipher.seal_chat([{"role": "user", "text": OLD_PROMPT},
                              {"role": "assistant", "text": OLD_ANSWER},
                              {"role": "user", "text": PROMPT},
                              {"role": "assistant", "text": "\n\n".join(ANSWER)}], key)
others = []
for msgs, when in (
        ([{"role": "user", "text": "Quick dinner with lentils and spinach, 20 minutes?"},
          {"role": "assistant", "text": "Lentil and spinach curry: onion, garlic, red lentils, stock, spinach at the end."}],
         "2026-12-10 19:44:02+00"),
        ([{"role": "user", "text": "Rewrite this email to my team so it sounds less stiff."},
          {"role": "assistant", "text": "Hi all, a short update on the launch plan for next week."}],
         "2026-12-09 08:15:37+00"),
        ([{"role": "user", "text": "What is a good stretch for a stiff lower back?"},
          {"role": "assistant", "text": "Try a knee-to-chest stretch, 30 seconds per side, three rounds."}],
         "2026-12-07 22:31:50+00")):
    _, t = cipher.seal_chat(msgs, key)
    others.append({"id": cipher.uid(), "payload": t, "updated_at": when})

out = {
    "user_id": cipher.uid(),
    "row_id": cipher.uid(),
    "updated_at": "2026-12-11 09:41:07+00",
    "envelope": env,
    "envelope_text": text,
    "others": others,
}
(HERE / "cipher.json").write_text(json.dumps(out, indent=1))
print("envelope", len(text), "chars | ct", len(env["ciphertext"]), "chars")
