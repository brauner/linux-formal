#!/usr/bin/env python3
"""blame.py <model-dir> <cfg>...: for a violated Done_<task> (or another
temporal property), the pcs of every task over the loop of the lasso TLC
printed, so that one can see who waits for what for ever: a task at the
same pc in every state of the loop is stuck there."""
import os, re, sys


def lasso(log):
    text = open(log).read()
    states = []
    for mo in re.finditer(r"^State (\d+):.*?\n(.*?)(?=^State \d+:|^Back to state|\Z)", text,
                          re.S | re.M):
        pcm = re.search(r"^/\\ pc = (\[.*?\])\s*$", mo.group(2), re.M)
        if pcm:
            states.append((int(mo.group(1)), dict(re.findall(r'(\w+) \|-> "(\w+)"',
                                                             pcm.group(1)))))
    back = re.search(r"^Back to state (\d+)", text, re.M)
    stutter = re.search(r"^State \d+: Stuttering", text, re.M)
    if back:
        start = int(back.group(1))
        return [s for n, s in states if n >= start], "loop from state %d" % start
    if stutter and states:
        return [states[-1][1]], "stutters in the last state"
    return [], "no lasso"


if __name__ == "__main__":
    d = sys.argv[1]
    for cfg in sys.argv[2:]:
        loop, how = lasso(os.path.join(d, "logs", cfg + ".log"))
        if not loop:
            print("%s: %s" % (cfg, how))
            continue
        tasks = list(loop[0])
        parts = []
        for t in tasks:
            pcs = sorted({s[t] for s in loop})
            parts.append("%s %s" % (t, pcs[0] if len(pcs) == 1 else "{" + ",".join(pcs) + "}"))
        print("%s: %s: %s" % (cfg, how, "; ".join(parts)))
