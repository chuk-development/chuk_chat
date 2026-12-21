"""Remove only the opening dialogue from the local reference mix.

Requires FFmpeg, NumPy, Torch and Demucs 4.0.1 with htdemucs weights.
Run from the repo root: python3 marketing/videos/reel-sidekick/audio.py
"""

import random
import subprocess as sp
from pathlib import Path

import numpy as np
import torch
from demucs.apply import apply_model
from demucs.pretrained import get_model


ROOT = Path(__file__).resolve().parents[3] / "_scratch" / "reel"
RATE = 44_100


def main():
    source = ROOT / "reference.mp4"
    raw = sp.check_output(
        [
            "ffmpeg",
            "-v",
            "error",
            "-i",
            str(source),
            "-map",
            "0:a:0",
            "-ac",
            "2",
            "-ar",
            str(RATE),
            "-f",
            "f32le",
            "-",
        ]
    )
    mix = np.frombuffer(raw, dtype="<f4").reshape(-1, 2).copy()
    random.seed(42)
    torch.set_num_threads(4)
    model = get_model("htdemucs")
    # Include context on both sides of the last line. No stretching, and no
    # changes to the stereo field of the instrumental after the intro.
    lead = torch.from_numpy(mix[: 9 * RATE].T.copy())
    mono = lead.mean(0)
    normalized = (lead - mono.mean()) / mono.std()
    with torch.inference_mode():
        estimates = apply_model(model, normalized[None], device="cpu", shifts=2)
    dialogue = estimates[0, model.sources.index("vocals")] * mono.std()
    seconds = np.arange(len(lead.T)) / RATE
    fade = 0.5 + 0.5 * np.cos(np.pi * np.clip((seconds - 6.61) / 0.19, 0, 1))
    mix[: len(fade)] -= dialogue.T.numpy() * fade[:, None]
    # The source HE-AAC track declares 40.354 s. Decoding its final packet
    # produces fewer samples than its duration. Keep the trailing pad only.
    sp.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-y",
            "-f",
            "f32le",
            "-ac",
            "2",
            "-ar",
            str(RATE),
            "-i",
            "-",
            "-af",
            "apad=whole_len=1779611",
            "-t",
            "40.354",
            "-c:a",
            "aac",
            "-b:a",
            "256k",
            "-movflags",
            "+faststart",
            str(ROOT / "clean.m4a"),
        ],
        input=mix.tobytes(),
        check=True,
    )


if __name__ == "__main__":
    main()
