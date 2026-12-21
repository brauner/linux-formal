#!/usr/bin/env python3
"""Print the error trace of a TLC log compactly, one line per state:

    ./show-trace.py logs/<config>.log

    step  action  task   what changed  |  tasks  [bad]

A dentry is shown when it changed: its count (n, with F for frozen, or
DEAD), who holds its ->d_lock, parent/list of children it is on, name,
hash state, ->d_seq, the LRU state, R (DCACHE_REFERENCED), the inode and K
(DCACHE_DENTRY_KILLED), and its memory once it was freed, with the tasks
the grace period waits for.  A task is <label>(<references>) with *
inside a read-side section.  The first lines say what was violated and
what each task runs; the first state shows every dentry."""
import re, sys


def parse(s):
    """a TLC value as Python: records and functions as dict, sets and
    sequences as list, strings, numbers and booleans as str"""
    pos = 0

    def ws():
        nonlocal pos
        while pos < len(s) and s[pos] in " \n\t":
            pos += 1

    def val():
        nonlocal pos
        ws()
        if s.startswith("[", pos):
            pos += 1
            d = {}
            while True:
                ws()
                if s.startswith("]", pos):
                    pos += 1
                    return d
                m = re.compile(r"(\w+) \|-> ").match(s, pos)
                pos = m.end()
                d[m.group(1)] = val()
                ws()
                if s.startswith(",", pos):
                    pos += 1
        for a, b in (("{", "}"), ("<<", ">>")):
            if s.startswith(a, pos):
                pos += len(a)
                l = []
                while True:
                    ws()
                    if s.startswith(b, pos):
                        pos += len(b)
                        return l
                    l.append(val())
                    ws()
                    if s.startswith(",", pos):
                        pos += 1
        m = re.compile(r'"[^"]*"|-?\w+').match(s, pos)
        pos = m.end()
        return m.group(0).strip('"')

    return val()


def states(text):
    out = []
    cur = None
    var = None
    for line in text.split("\n"):
        m = re.match(r"^State (\d+): <?([\w ]+?)(?: line .*)?>?\s*$", line)
        if m:
            cur = (int(m.group(1)), m.group(2).split()[0], {})
            out.append(cur)
            var = None
            continue
        if cur is None:
            continue
        m = re.match(r"^/\\ (\w+) = (.*)$", line)
        if m:
            var = m.group(1)
            cur[2][var] = m.group(2)
        elif line.strip() == "" or line.startswith(("Error:", "Back to state", "Stuttering", "Finished")):
            var = None
            if line.strip():
                cur = None
        elif var:
            cur[2][var] += " " + line.strip()
    return [(n, a, {k: parse(v) for k, v in vs.items()}) for n, a, vs in out]


def dent(x, v):
    c, d, m = v["cnt"][x], v["de"][x], v["mem"][x]
    cnt = "DEAD" if c["dead"] == "TRUE" else c["n"] + ("F" if c["fz"] == "TRUE" else "")
    lock = v["dlock"][x]
    lru = d["lru"] + (":" + d["shr"] if d["lru"] == "shrink" else "")
    s = "%s[%s%s %s/%s %s %s seq=%s %s%s %s%s" % (
        x, cnt, "" if lock == "none" else " L=" + lock, d["par"], d["sib"].replace("none", "-"),
        d["name"], {"yes": "hashed", "off": "off", "no": "unhashed"}[d["hash"]], d["seq"],
        lru.replace("none", "-"), " R" if d["refd"] == "TRUE" else "", d["ino"].replace("none", "neg"),
        " K" if d["killed"] == "TRUE" else "")
    if m["st"] != "live":
        s += " freed{%s}" % ",".join(m["gpw"])
    return s + "]"


def show(path):
    text = open(path, errors="replace").read()
    for line in text.split("\n"):
        if line.startswith("Error:") and "behavior" not in line:
            print(line[len("Error: "):])
    sts = states(text)
    if not sts:
        return
    own0 = sts[0][2]["own"]
    active = [t for t in sorted(own0) if own0[t]["kind"] != "none"]
    print("tasks: " + ", ".join("%s %s" % (t, own0[t]["kind"]) for t in active))
    prev = None
    for n, act, v in sts:
        who = ""
        if prev is not None:
            moved = [t for t in active if v["pc"][t] != prev["pc"][t] or v["reg"][t] != prev["reg"][t]
                     or v["own"][t] != prev["own"][t]]
            who = moved[0] if moved else ""
        ds = [x for x in sorted(v["de"]) if prev is None or any(v[k][x] != prev[k][x] for k in ("cnt", "de", "mem", "dlock"))]
        tasks = []
        for t in active:
            o = v["own"][t]
            refs = "".join(x * int(k) for x, k in sorted(o["refs"].items()))
            tasks.append("%s=%s(%s)%s" % (t, v["pc"][t], refs, "*" if o["rd"] != "0" else ""))
        glob = "".join(" %s=%s" % (k, v[k]) for k in ("ilock", "rl") if v[k] != "none")
        bad = "" if not v["bad"] else "  bad={%s}" % ",".join(v["bad"])
        print("%3d %-10s %-2s %s%s | %s%s" % (n, act, who, " ".join(dent(x, v) for x in ds), glob, " ".join(tasks), bad))
        prev = v
    for line in text.split("\n"):
        if line.startswith(("Back to state", "Stuttering")):
            print(line)


if __name__ == "__main__":
    show(sys.argv[1])
