#!/usr/bin/env python3
"""Episode 15 assets: the real sealed chat row (encrypted_chats.encrypted_payload).

The sent chat (the question + the answer) is sealed exactly like sealChatPayload:
v3 payload JSON {"v":3,"messages":[ChatMessage.toJson ...]} (role, text), the frame
0x00 | codec 1 (raw deflate) | uint32 LE length | data, then AES-256-GCM, envelope
{"v":"2","kv":1,"nonce","ciphertext","mac"} (chukvid.cipher.seal_chat).
Neighbour rows are real sealed chats of fictional, plausible text.
The key is random and thrown away: nobody can open what the video shows.
Run once:  python3 _work/make_assets.py   -> _work/cipher.json
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "_lib"))
from chukvid import cipher  # noqa: E402

# the four questions that are typed and deleted (health, money, marriage, company)
DELETED = [
    "is this lump something to worry about",
    "how do I tell my wife about the debt",
    "can I leave my marriage and keep the house",
    "how do I fire my co-founder",
]
PROMPT = DELETED[0]          # the one that is sent at last
ANSWER = [
    "Most lumps are harmless: a swollen lymph node, a cyst or a fatty lump. "
    "Many go away on their own within two weeks.",
    "See a doctor soon if it is hard, does not move, keeps growing, "
    "or comes with fever or weight loss.",
]

key = cipher.new_key()
user = cipher.uid()
row_id = cipher.uid()
env, text = cipher.seal_chat([
    {"role": "user", "text": PROMPT},
    {"role": "assistant", "text": "\n\n".join(ANSWER)},
], key)

others = []
for q, a, when in (
        ("plan a 3-day trip to Lisbon in May", "Day 1: Alfama and the castle ...", "2026-12-10 19:22:51+00"),
        ("explain compound interest simply", "You earn interest on your interest ...", "2026-12-09 08:04:13+00"),
        ("rewrite this cover letter, warmer tone", "Dear Ms. Keller, ...", "2026-12-07 16:47:36+00")):
    e, t = cipher.seal_chat([{"role": "user", "text": q}, {"role": "assistant", "text": a}], key)
    others.append({"id": cipher.uid(), "payload": t, "updated_at": when})

out = {
    "user_id": user,
    "row_id": row_id,
    "updated_at": "2026-12-11 09:41:07+00",
    "envelope": env,
    "envelope_text": text,
    "others": others,
    "deleted": DELETED,
    "prompt": PROMPT,
    "answer": ANSWER,
}
(HERE / "cipher.json").write_text(json.dumps(out, indent=2, ensure_ascii=False) + "\n")
print("cipher.json:", len(env["ciphertext"]), "base64 chars of ciphertext")
