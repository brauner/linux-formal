#!/usr/bin/env python3
"""Print a TLC counterexample of PipeMain compactly.

Usage: ./show-trace.py logs/<cfg>.log

For each step: the task that moved and where it went, then the pipe:
the buffers in it out of max_usage, readers/writers, who holds the pipe
lock (lk) and who is queued on it (mq, FIFO only), who sleeps on rd_wait
and wr_wait (an exclusive waiter in angle brackets), and the wakeups a
task owes after its unlock.
"""
import re
import sys


class P:
    def __init__(self, s):
        self.s, self.i = s, 0

    def ws(self):
        while self.i < len(self.s) and self.s[self.i] in " \t\r\n":
            self.i += 1

    def peek(self, t):
        self.ws()
        return self.s.startswith(t, self.i)

    def eat(self, t):
        self.ws()
        if not self.s.startswith(t, self.i):
            raise ValueError("expected %r at %r" % (t, self.s[self.i:self.i + 40]))
        self.i += len(t)

    def value(self):
        self.ws()
        c = self.s[self.i]
        if c == '"':
            j = self.s.index('"', self.i + 1)
            v = self.s[self.i + 1:j]
            self.i = j + 1
            return v
        if self.s.startswith("<<", self.i):
            self.i += 2
            out = []
            while not self.peek(">>"):
                out.append(self.value())
                if self.peek(","):
                    self.eat(",")
            self.eat(">>")
            return tuple(out)
        if c == "{":
            self.i += 1
            out = []
            while not self.peek("}"):
                out.append(self.value())
                if self.peek(","):
                    self.eat(",")
            self.eat("}")
            return tuple(out)
        if c == "[":
            self.i += 1
            out = {}
            while not self.peek("]"):
                self.ws()
                m = re.match(r"[A-Za-z_][A-Za-z0-9_]*", self.s[self.i:])
                k = m.group(0)
                self.i += len(k)
                self.eat("|->")
                out[k] = self.value()
                if self.peek(","):
                    self.eat(",")
            self.eat("]")
            return out
        if c == "(":
            self.i += 1
            out = {}
            while not self.peek(")"):
                k = self.value()
                self.eat(":>")
                out[k] = self.value()
                if self.peek("@@"):
                    self.eat("@@")
            self.eat(")")
            return out
        m = re.match(r"-?[0-9]+", self.s[self.i:])
        if m:
            self.i += len(m.group(0))
            return int(m.group(0))
        for w, v in (("TRUE", True), ("FALSE", False)):
            if self.s.startswith(w, self.i):
                self.i += len(w)
                return v
        m = re.match(r"[A-Za-z_][A-Za-z0-9_]*", self.s[self.i:])
        if m:
            self.i += len(m.group(0))
            return m.group(0)
        raise ValueError("cannot parse at %r" % self.s[self.i:self.i + 40])


def parse_state(lines):
    txt = "\n".join(lines)
    out = {}
    parts = re.split(r"(?m)^/\\ (\w+) = ", txt)
    for k, v in zip(parts[1::2], parts[2::2]):
        out[k] = P(v.strip()).value()
    return out


def queue(q):
    ne = sorted(q["ne"])
    ex = list(q["ex"])
    s = " ".join(ne + ["<%s>" % t for t in ex])
    return s or "-"


def pipe(st):
    p, q = st["p"], st["q"]
    s = "pipe %d/%d r/w=%d/%d lk=%s" % (p["n"], p["maxu"], p["readers"], p["writers"],
                                        st["lk"])
    if st["mq"]:
        s += " mq=%s" % ",".join(st["mq"])
    s += " rd:%s wr:%s" % (queue(q["rd"]), queue(q["wr"]))
    return s


def main():
    log = open(sys.argv[1]).read().splitlines()
    states, cur, act = [], None, None
    for ln in log:
        m = re.match(r"^State (\d+): (?:<(\w+)[^>]*>|(.*))", ln)
        if m:
            if cur is not None:
                states.append((act, parse_state(cur)))
            act = m.group(2) or (m.group(3) or "").strip()
            cur = []
            continue
        if cur is not None:
            if ln.startswith("/\\") or ln.startswith("  ") or ln.startswith("\t"):
                cur.append(ln)
            elif ln.strip() == "":
                states.append((act, parse_state(cur)))
                cur = None
    if cur:
        states.append((act, parse_state(cur)))
    for m in re.finditer(r"(Invariant \w+ is violated|Temporal properties were violated|"
                         r"Deadlock reached|Back to state \d+)", "\n".join(log)):
        print("**", m.group(1))
    prev = None
    for n, (act, st) in enumerate(states, 1):
        notes = []
        if prev is not None:
            for t in sorted(st["pc"]):
                l, pl = st["L"][t], prev["L"][t]
                moved = (st["pc"][t] != prev["pc"][t] or l != pl
                         or st["tog"][t] != prev["tog"][t])
                if st["pc"][t] != prev["pc"][t]:
                    notes.append("%s %s->%s" % (t, prev["pc"][t], st["pc"][t]))
                elif moved:
                    notes.append("%s at %s" % (t, st["pc"][t]))
                if l["post"] != pl["post"] and l["post"]:
                    notes.append("%s owes %s" % (t, ",".join(sorted(l["post"]))))
                if l["err"] != pl["err"] and l["err"]:
                    notes.append("%s err=%s" % (t, l["err"]))
                if l["slp"] and not pl["slp"]:
                    notes.append("%s sleeps" % t)
                if pl["slp"] and not l["slp"] and st["pc"][t] == prev["pc"][t]:
                    notes.append("%s looks after its wakeup: nothing" % t)
                if pl["slp"] and not l["slp"] and st["pc"][t] != prev["pc"][t]:
                    notes.append("%s looks after its wakeup: room" % t)
            if st["mq"] != prev["mq"] and len(st["mq"]) > len(prev["mq"]):
                notes.append("%s queues on the lock" % st["mq"][-1])
            if st["lk"] != prev["lk"] and st["lk"] != "-" and prev["lk"] != "-":
                notes.append("lock handed from %s to %s" % (prev["lk"], st["lk"]))
        else:
            notes.append(" ".join("%s:%s" % (t, st["pc"][t]) for t in sorted(st["pc"])))
        print("%3d %-12s %s" % (n, act if n == 1 else "", pipe(st)))
        print("    " + "; ".join(notes))
        prev = st


if __name__ == "__main__":
    main()
