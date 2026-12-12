# "Yours": brand film from archive home movies

Rule: `marketing/PLAN.md` (sell the feeling, not the product).
Length 60 s. Music: `07-chasing-horizons-62s.wav` (quiet intro, build from
about 18 s, full from about 36 s, beat 0.49 s). Formats: 16:9 for X, 9:16 for
the Reel. The Reel also ships without music, so a trending sound can be added
in Instagram.

## Look (decided 2026-12-12)

Warm black and white for every shot. The public-domain sources span 1938 to
1963, mixed colour stocks and SD telecine (640x480); one warm monochrome grade
makes them one film, hides the softness and reads as premium. Grade, crop and
deinterlace are in `edit.json` (`grade`, `box`, `pre`).

## The idea

Real people from 70 to 90 years ago, living their normal life: a baby in a
pram, a grandfather who laughs, girls who grin into the lens, a father with
his daughter on his arm, a boy who walks off into the field. Nobody watched them but the
people they loved. The film says: that was always yours, keep it that way.
No app, no UI, no technology on screen. Only the logo at the end.

## Lines (large serif, one line at a time, lower third)

| Time | Line | Picture |
|---|---|---|
| 1.5-5 | You have a life. | quiet: a baby, a mother's face |
| 8-12 | Small moments. | laundry line, a toddler smiles, a kiss on the cheek |
| 15-19 | Big ones. | wedding, newborn, birthday cake |
| 22-27 | And the ones you tell no one. | a quiet face, someone alone at a window |
| 36-40 | (no text, the music opens) | fast joyful cuts on the beat: dancing, running, laughing |
| 44-48 | They were always yours. | a mother holds a child in the light |
| 50-54 | Keep it that way. | a child runs away across the lawn |
| 55-60 | end card: logo, "Chuk Chat / Private and Secure. Always.", chuk.chat | dark warm brown |

No technical claim is made, so no line needs `PRIVACY_CLAIMS.md`.

## Pipeline (runs on dps, CPU capped)

1. `dps_scan.sh` with `list.txt`: downloads the 640x480 proxies from
   archive.org, finds scene cuts, writes labelled contact sheets (id + time).
2. `dps_grid.sh <ids>`: contact sheets every 6 s, for reels where the scene
   detection finds few cuts (the 2020s HD scans).
3. `edit.json`: the shot list (archive id, HD file, start, length, crop
   centre for 9:16) and the lines.
4. `python3 dps_cut.py edit.json both`: cuts every shot straight from the HD
   file on archive.org (HTTP range, only the needed bytes), one warm film
   grade for all shots, text, end card, music. Output in `/root/yours/out/`.

Notes from the first build:
- SD telecine files are interlaced: `"pre": "bwdif=0,"` in `edit.json`, or
  every moving shot shows comb lines.
- Film grain eats bitrate: the final encode caps at 14 Mbit/s (about 100 MB
  per minute). Never pull these files over the home line; check with contact
  sheets and a small preview made on dps.
- archive.org reads can fail for a moment (DNS): `run()` retries 4 times.
- Run only one `dps_cut.py` per folder at a time. Two runs share `work/` and
  `cut.log` and break each other.

Trap: never run `pkill -f <word>` in an `ssh dps '...'` command when the
command itself contains that word. It kills its own SSH session (exit 255).
