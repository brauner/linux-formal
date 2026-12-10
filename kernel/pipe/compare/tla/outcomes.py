#!/usr/bin/env python3
"""outcomes.py <model-dir> [layout...]: the outcomes of every <layout>_obs
run in <model-dir>/logs, one per line, sorted.

The model prints <<"OUTCOME", obs, pcs>> with PrintT in every state in which
no task can take a step (Report).  An outcome is, per task, the calls that
returned to userspace with their result and data, and the reports of
epoll_wait(), poll() and SIGIO, then "done" or "BLOCKED" (a task that is
still in a call: it waits for good).  A call is written <call>=<count>,
with the units it got or wrote as <task>.<n>; in brackets the set of the
errors calls returned (<call>!<error>) and of the reports (<how>:<what>)."""
import os, re, sys


def parse(s, i=0):
    """A TLC value at s[i:] -> (value, end)."""
    while s[i] == " ":
        i += 1
    if s.startswith("<<", i):
        i += 2
        out = []
        while True:
            while s[i] in " ,":
                i += 1
            if s.startswith(">>", i):
                return tuple(out), i + 2
            v, i = parse(s, i)
            out.append(v)
    if s[i] == "[":
        i += 1
        out = {}
        while True:
            while s[i] in " ,":
                i += 1
            if s[i] == "]":
                return out, i + 1
            m = re.compile(r"([A-Za-z_0-9]+) \|-> ").match(s, i)
            v, i = parse(s, m.end())
            out[m.group(1)] = v
    if s[i] == "{":
        i += 1
        out = []
        while True:
            while s[i] in " ,":
                i += 1
            if s[i] == "}":
                return frozenset(out), i + 1
            v, i = parse(s, i)
            out.append(v)
    if s[i] == '"':
        j = s.index('"', i + 1)
        return s[i + 1:j], j + 1
    m = re.compile(r"-?\d+|TRUE|FALSE").match(s, i)
    return m.group(0), m.end()


def values(text):
    text = re.sub(r"\s+", " ", text)
    for m in re.finditer(r'<< ?"OUTCOME"', text):
        v, _ = parse(text, m.start())
        yield v


def call(c):
    head = "%s=%s" % (c["c"], c["r"])
    if c["d"]:
        head += "{%s}" % " ".join("%s.%s" % u for u in c["d"])
    return head


def compact(v):
    _, obs, pcs = v
    out = []
    for t in sorted(obs):           # TLC prints the tasks in any order
        words = [call(c) for c in obs[t]["s"]]
        if obs[t]["f"]:
            words.append("[%s]" % " ".join(sorted(obs[t]["f"])))
        words.append("done" if pcs[t] == "done" else "BLOCKED")
        out.append("%s: %s" % (t, " ".join(words)))
    return " | ".join(out)


def outcomes(d, layout):
    log = os.path.join(d, "logs", layout + "_obs.log")
    if not os.path.exists(log):
        return None
    text = open(log).read()
    if "Model checking completed" not in text and "Finished in" not in text:
        return None
    try:
        return sorted(set(compact(v) for v in values(text)))
    except (TypeError, KeyError):
        return None             # printed by an older model: run it again


if __name__ == "__main__":
    d = sys.argv[1]
    lays = sys.argv[2:] or sorted(f[:-8] for f in os.listdir(os.path.join(d, "logs"))
                                  if f.endswith("_obs.log"))
    for lay in lays:
        o = outcomes(d, lay)
        print("== %s: %s" % (lay, "not run or not finished" if o is None else "%d outcomes" % len(o)))
        for x in o or []:
            print("  " + x)
