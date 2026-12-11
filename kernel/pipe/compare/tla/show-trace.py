#!/usr/bin/env python3
"""Print a TLC counterexample of Pipe compactly.

Usage: ./show-trace.py logs/<cfg>.log

For each step: the action, the task that moved and where it went, the
ring from the tail to the head (a buffer is its units, w1.3 is the third
unit task w1 made, "x" without Track; a buffer that takes merges ends in
"+"), max_usage, what is reserved and claimed, the marks (cw: a claim
turned someone away, nsp/nas: room_nospace/room_async, rw: room_waiters,
rsvw: a resize waits for a reservation), who sleeps on rd_wait and
wr_wait (an exclusive waiter in angle brackets), and the event and SIGIO
flags that are set.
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


def unit(u):
    if isinstance(u, tuple):
        return "%s.%s" % u
    return str(u)


def ring(p):
    bufs = []
    for b in p["ring"]:
        bufs.append(" ".join(unit(u) for u in b["d"]) + ("+" if b["m"] and b["sp"] > 0 else ""))
    return "[" + " | ".join(bufs) + "]" if bufs else "[]"


def queue(q):
    ne = sorted(q["ne"])
    ex = list(q["ex"])
    s = " ".join(ne + ["<%s>" % t for t in ex])
    return s or "-"


def pipe(p, q):
    marks = []
    if p["cw"]:
        marks.append("cw")
    if p["nsp"]:
        marks.append("nsp")
    if p["nas"]:
        marks.append("nas")
    if p["rw"]:
        marks.append("rw=%d" % p["rw"])
    if p["rsvw"]:
        marks.append("rsvw")
    s = "%s max=%d" % (ring(p), p["maxu"])
    if p["rsv"]:
        s += " rsv=%d" % p["rsv"]
    if p["clm"]:
        s += " clm=%d:%s" % (p["clm"], p["cown"])
    # the turn at a claimed tail (CLAIM_TURN): whose it is, kept for it
    if p.get("cnext", "-") != "-":
        s += " turn=%s%s" % (p["cnext"], "(kept)" if p.get("ho") else "")
    if marks:
        s += " " + ",".join(marks)
    s += " r/w=%d/%d" % (p["readers"], p["writers"])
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
                if st["pc"][t] != prev["pc"][t]:
                    notes.append("%s %s->%s" % (t, prev["pc"][t], st["pc"][t]))
                l, pl = st["L"][t], prev["L"][t]
                if l["err"] != pl["err"] and l["err"]:
                    notes.append("%s err=%s" % (t, l["err"]))
                if l["post"] != pl["post"] and l["post"]:
                    notes.append("%s owes %s" % (t, ",".join(sorted(l["post"]))))
                if l["kill"] and not pl["kill"]:
                    notes.append("%s KILLED" % t)
            for t in sorted(st["ev"]):
                if st["ev"][t] and not prev["ev"][t]:
                    notes.append("event:%s" % t)
                if st["sg"][t] and not prev["sg"][t]:
                    notes.append("SIGIO:%s" % t)
            new = set(st["h"]["bad"]) - set(prev["h"]["bad"])
            if new:
                notes.append("BAD %s" % ",".join(sorted(new)))
        else:
            notes.append(" ".join("%s:%s" % (t, st["pc"][t]) for t in sorted(st["pc"])))
        print("%3d %-11s %s" % (n, act or "", pipe(st["p"], st["q"])))
        if notes:
            print("    " + "; ".join(notes))
        prev = st


if __name__ == "__main__":
    main()
