#!/usr/bin/env python3
"""diff.py <model-dir-a> <model-dir-b> [layout...]: per layout, the outcomes
only one of the two models has (outcomes.py), and the Done_<task> and
NoLostWakeup verdicts that differ (summarize.sh's logs/summary.txt).
Every difference has to be classified in classify.md; the ones that are
not are marked NEW."""
import os, re, sys
from outcomes import outcomes


def verdicts(d):
    out = {}
    p = os.path.join(d, "logs", "summary.txt")
    if os.path.exists(p):
        for l in open(p):
            f = l.split()
            if len(f) >= 3 and f[0] != "config":
                out[f[0]] = f[2]
    return out


def classified():
    p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "classify.md")
    keys = set()
    if os.path.exists(p):
        for l in open(p):
            m = re.match(r"^\| `([^`]+)` \|", l)
            if m:
                keys.add(m.group(1))
    return keys


def main():
    a, b = sys.argv[1], sys.argv[2]
    va, vb = verdicts(a), verdicts(b)
    known = classified()
    names = sorted(set(va) | set(vb))
    lays = sys.argv[3:] or sorted({n.split("_")[0] for n in names}
                                  | {f[:-8] for d in (a, b) if os.path.isdir(os.path.join(d, "logs"))
                                     for f in os.listdir(os.path.join(d, "logs"))
                                     if f.endswith("_obs.log")})
    na, nb = os.path.basename(a.rstrip("/")), os.path.basename(b.rstrip("/"))
    for lay in lays:
        lines = []
        oa, ob = outcomes(a, lay), outcomes(b, lay)
        if oa is not None and ob is not None:
            for x in sorted(set(oa) - set(ob)):
                lines.append("only %s: %s" % (na, x))
            for x in sorted(set(ob) - set(oa)):
                lines.append("only %s: %s" % (nb, x))
        for n in names:
            if n.split("_")[0] != lay or n.endswith("_obs"):
                continue
            final = ("pass", "violation", "deadlock")
            if n in va and n in vb and va[n] in final and vb[n] in final and va[n] != vb[n]:
                lines.append("%s: %s %s, %s %s" % (n, na, va[n], nb, vb[n]))
        if lines:
            key = "%s:%s-%s" % (lay, na, nb)
            print("== %s%s" % (lay, "" if key in known else "  NEW"))
            for l in lines:
                print("  " + l)


if __name__ == "__main__":
    main()
