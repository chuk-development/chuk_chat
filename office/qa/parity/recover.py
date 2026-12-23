"""Rebuild result rows from run logs for probes whose result file was lost (a run that
died early rewrites its files empty). Older logs first; a row already in a result
file always wins. Writes results/00-recovered.json. Usage: python3 recover.py run3.log [run4.log]"""
import glob
import json
import os
import re
import sys

S = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../../_scratch/office/qa/parity')
S = os.path.normpath(S)
have = set()
for f in glob.glob(os.path.join(S, 'results', '*.json')):
    if os.path.basename(f).startswith('00-'):
        continue
    for r in json.load(open(f)):
        have.add((r['id'], r['vp']))
rows = {}
pat = re.compile(r'^\s+\[(works|clumsy|broken|missing|n/a)\s*\] ([\w.]+)(@\d+x\d+)?: (.*)$')
for log in sys.argv[1:]:
    for line in open(os.path.join(S, log), encoding='utf8', errors='replace'):
        m = pat.match(line.rstrip('\n'))
        if not m:
            continue
        st, id_, vp, note = m.groups()
        vp = vp[1:] if vp else '1440x900'
        if (id_, vp) in have:
            continue
        shot = os.path.join(S, 'shots', id_.split('.')[0], f"{id_}{'' if vp == '1440x900' else '@' + vp}.png")
        rows[(id_, vp)] = {'id': id_, 'vp': vp, 'status': st, 'note': note + ' (note cut at 160 characters: recovered from the run log)' if len(note) >= 158 else note, 'shot': shot if os.path.exists(shot) else None, 'ms': 0}
json.dump(list(rows.values()), open(os.path.join(S, 'results', '00-recovered.json'), 'w'), indent=1)
print(len(rows), 'rows recovered;', len(have), 'rows in result files')
