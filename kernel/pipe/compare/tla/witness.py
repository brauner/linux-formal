#!/usr/bin/env python3
"""witness.py <model-dir> <layout> <tag> "<outcome>": write the module
MC_<layout>X<tag>.tla (MC_<layout> plus the invariant NotOutcome, which
the outcome breaks, written as outcomes.py prints it) and the configuration
<layout>X<tag>_wit.cfg.  Run it with check.sh: a violation is the trace
to the outcome, a pass shows that the model can't reach it."""
import os, re, sys


def tla_rec(word):
    mo = re.match(r"(\w+)=(-?\d+)(?:\{(.*)\})?$", word)
    c, r, d = mo.group(1), mo.group(2), mo.group(3)
    units = []
    for u in (d.split() if d else []):
        t, n = u.split(".")
        units.append('<<"%s", %s>>' % (t, n))
    return '[c |-> "%s", r |-> %s, d |-> <<%s>>]' % (c, r, ", ".join(units))


def predicate(outcome):
    conj = []
    for part in outcome.split(" | "):
        t, rest = part.split(": ", 1)
        flags = []
        mo = re.search(r"\[(.*)\]", rest)
        if mo:
            flags = mo.group(1).split()
            rest = rest[:mo.start()] + rest[mo.end():]
        words = re.findall(r"\S+?\{[^}]*\}|\S+", rest)
        end = words.pop()
        recs = [tla_rec(w) for w in words]
        conj.append('obs["%s"] = [s |-> <<%s>>, f |-> {%s}]' % (
            t, ", ".join(recs), ", ".join('"%s"' % f for f in flags)))
        conj.append('pc["%s"] %s "done"' % (t, "=" if end == "done" else "#"))
        if end != "done":
            conj.append('~CanStep("%s")' % t)
    return "NotOutcome == ~(" + "\n    /\\ ".join(conj) + ")"


def write(d, lay, tag, outcome):
    name = "%sX%s" % (lay, tag)
    with open(os.path.join(d, "MC_%s.tla" % name), "w") as f:
        f.write("---- MODULE MC_%s ----\nEXTENDS MC_%s\n%s\n====\n" % (name, lay, predicate(outcome)))
    cfg = open(os.path.join(d, "%s_obs.cfg" % lay)).read()
    cfg = re.sub(r"^INVARIANTS .*$", "INVARIANTS TypeOK NotOutcome", cfg, flags=re.M)
    cfg = cfg.replace("expected: ", "expected: witness of an outcome; was: ", 1)
    with open(os.path.join(d, "%s_wit.cfg" % name), "w") as f:
        f.write(cfg)
    return name + "_wit"


if __name__ == "__main__":
    d, lay, tag, outcome = sys.argv[1:5]
    print(write(d, lay, tag, outcome))
    sys.exit(0)
    name = "%sX%s" % (lay, tag)
    with open(os.path.join(d, "MC_%s.tla" % name), "w") as f:
        f.write("---- MODULE MC_%s ----\nEXTENDS MC_%s\n%s\n====\n" % (name, lay, predicate(outcome)))
    cfg = open(os.path.join(d, "%s_obs.cfg" % lay)).read()
    cfg = re.sub(r"^INVARIANTS .*$", "INVARIANTS TypeOK NotOutcome", cfg, flags=re.M)
    cfg = cfg.replace("expected: ", "expected: witness of an outcome; was: ", 1)
    with open(os.path.join(d, "%s_wit.cfg" % name), "w") as f:
        f.write(cfg)
    print(name + "_wit")
