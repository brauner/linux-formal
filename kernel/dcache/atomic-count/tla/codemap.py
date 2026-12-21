#!/usr/bin/env python3
"""codemap.py: which steps of the models have code that changed.

codemap.tsv maps every step and operator of DentryAtomic.tla to the C
functions it models: the file, the function, the part of it, its lines at
the commit the map was made at (people read those) and a hash of the
function (that decides).  The rows of model "atomic" are the series at its
tip, those of model "switch" what differs at the patch that switches to
the atomic count, where fast_dput() is under rcu_read_lock().  The rows of
model "cas" are no code of the series: dget_not_dead() as a cmpxchg loop
with its slowpath, as an earlier version of that patch had them.

    ./codemap.py [--repo DIR] [--model MODEL] TREE-OR-REF

takes the functions of the model's rows from a kernel tree (a directory)
or a git ref of --repo (default: the current directory), hashes them the
same way and prints, per function that changed, is gone or was renamed,
the steps that model it.  Exit status 1 if it printed any.

    ./codemap.py [--repo DIR] [--model MODEL] --from OLD TREE-OR-REF

does the same with the hashes at OLD in place of the map's: what changed
between two states.

    ./codemap.py [--repo DIR] [--model MODEL] --update REF

moves the model's rows to REF once every flagged step has been checked:
new hashes, and the lines moved with their function (look at the parts of
the functions that changed).

A function's hash is that of its text from the comment right above it to
its closing brace, a macro's from that comment to its last line, trailing
whitespace dropped.
"""
import argparse, hashlib, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
MAP = os.path.join(HERE, "codemap.tsv")
COLS = ["step", "model", "file", "function", "part", "lines", "hash"]

# A definition: the name at the start of a line (or after the return type)
# and an opening brace at column 0 a few lines below; kernel style.
DEF = re.compile(r"^(?:[A-Za-z_][\w \t\*]*?[\s\*])?([A-Za-z_]\w*)\s*\(")
SYSCALL = re.compile(r"^(?:COMPAT_)?SYSCALL_DEFINE\d\((\w+)")
DEFINE = re.compile(r"^#\s*define\s+(\w+)")


def functions(text):
    """[(name, first line, last line)] of the definitions and macros,
    1-based, the first line of a function being the return type's if it
    has a line of its own."""
    lines = text.split("\n")
    out = []
    i = 0
    while i < len(lines):
        l = lines[i]
        d = DEFINE.match(l)
        if d:
            k = i
            while lines[k].rstrip().endswith("\\") and k + 1 < len(lines):
                k += 1
            out.append((d.group(1), i + 1, k + 1))
            i = k + 1
            continue
        m = SYSCALL.match(l) or DEF.match(l)
        if m and not l.startswith((" ", "\t", "#", "}", "/", "*")) and not l.rstrip().endswith(";"):
            j = i
            brace = False
            while j < len(lines) and j < i + 16:
                if lines[j].startswith("{"):
                    brace = True
                    break
                if lines[j].rstrip().endswith(";") or (j > i and lines[j].startswith("}")):
                    break
                j += 1
            if brace:
                k = j + 1
                while k < len(lines) and not lines[k].startswith("}"):
                    k += 1
                start = i
                prev = lines[i - 1] if i else ""
                if prev.strip() and not prev.startswith((" ", "\t", "#", "}", "/", "*")) \
                   and not prev.rstrip().endswith((";", "}", "{", ")", "*/", ",")):
                    start = i - 1
                name = m.group(1)
                if SYSCALL.match(l):
                    name = "sys_" + name
                out.append((name, start + 1, k + 1))
                i = k + 1
                continue
        i += 1
    return out


def leading_comment(lines, start):
    """The first line (1-based) of the comment right above line start."""
    i = start - 2
    if i < 0 or not lines[i].rstrip().endswith("*/"):
        return start
    while i >= 0 and "/*" not in lines[i]:
        i -= 1
    return i + 1 if i >= 0 else start


def body_hash(lines, start, end):
    c = leading_comment(lines, start)
    text = "\n".join(l.rstrip() for l in lines[c - 1:end])
    return hashlib.sha256(text.encode()).hexdigest()[:16]


class Source:
    """Files of a tree (a directory) or of a git ref."""

    def __init__(self, repo, where):
        self.repo, self.where = repo, where
        self.tree = os.path.isdir(where)
        self.cache = {}
        if not self.tree:
            subprocess.run(["git", "-C", repo, "rev-parse", "--verify", "-q", where + "^{commit}"],
                           check=True, stdout=subprocess.DEVNULL)

    def lines(self, path):
        if path not in self.cache:
            if self.tree:
                f = os.path.join(self.where, path)
                text = open(f, errors="replace").read() if os.path.exists(f) else None
            else:
                p = subprocess.run(["git", "-C", self.repo, "show", "%s:%s" % (self.where, path)],
                                   capture_output=True, text=True, errors="replace")
                text = p.stdout if p.returncode == 0 else None
            self.cache[path] = None if text is None else (text.split("\n"), functions(text))
        return self.cache[path]

    def find(self, path, name):
        """(first line, last line, hash) of the function, or None."""
        got = self.lines(path)
        if got is None:
            return None
        lines, funcs = got
        for n, a, b in funcs:
            if n == name:
                return a, b, body_hash(lines, a, b)
        return None

    def renamed(self, path, h):
        got = self.lines(path)
        if got is None:
            return None
        lines, funcs = got
        for n, a, b in funcs:
            if body_hash(lines, a, b) == h:
                return n
        return None


def load():
    head, rows = [], []
    for l in open(MAP):
        l = l.rstrip("\n")
        if l.startswith("#"):
            head.append(l)
            continue
        f = l.split("\t")
        if f == COLS:
            continue
        rows.append(dict(zip(COLS, f)))
    refs = {}
    for h in head:
        m = re.match(r"#\s+(\w+):\s+(\S+)", h)
        if m:
            refs[m.group(1)] = m.group(2)
    return head, rows, refs


def save(head, rows):
    with open(MAP, "w") as f:
        for h in head:
            f.write(h + "\n")
        f.write("\t".join(COLS) + "\n")
        for r in rows:
            f.write("\t".join(r[c] for c in COLS) + "\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--repo", default=".", help="the kernel's git repository")
    head, rows, refs = load()
    ap.add_argument("--model", default=next(iter(refs)), choices=list(refs))
    ap.add_argument("--update", action="store_true", help="move the rows to the ref")
    ap.add_argument("--from", dest="old", help="compare with this ref, not with the map")
    ap.add_argument("where", help="a kernel tree or a git ref")
    a = ap.parse_args()
    src = Source(a.repo, a.where)
    mine = [r for r in rows if r["model"] == a.model and r["function"] != "-"]

    if a.update:
        if src.tree:
            sys.exit("--update takes a git ref")
        old = Source(a.repo, refs[a.model])
        for r in mine:
            now = src.find(r["file"], r["function"])
            if now is None:
                sys.exit("%s %s is gone at %s: fix its rows first" % (r["file"], r["function"], a.where))
            was = old.find(r["file"], r["function"])
            delta = now[0] - was[0] if was else 0
            x, y = (int(v) for v in r["lines"].split("-"))
            r["lines"] = "%d-%d" % (x + delta, y + delta)
            r["hash"] = now[2]
        sha = subprocess.run(["git", "-C", a.repo, "rev-parse", "--short=12", a.where],
                             check=True, capture_output=True, text=True).stdout.strip()
        head = [re.sub(r"^(#\s+%s:\s+)\S+.*$" % a.model, r"\g<1>%s" % sha, h) for h in head]
        save(head, rows)
        print("%s: %d rows at %s" % (a.model, len(mine), sha))
        return

    byfunc = {}
    for r in mine:
        byfunc.setdefault((r["file"], r["function"], r["hash"]), []).append(r["step"])
    if a.old:
        base = Source(a.repo, a.old)
        olds = {}
        for (path, name, h), steps in byfunc.items():
            was = base.find(path, name)
            olds.setdefault((path, name, was[2] if was else None), []).extend(steps)
        byfunc = olds
    flagged = 0
    for (path, name, h), steps in sorted(byfunc.items(), key=lambda x: (x[0][0], x[0][1])):
        now = src.find(path, name)
        steps = sorted(set(steps))
        paren = "" if name.isupper() else "()"
        if h is None and now is None:
            continue
        if h is None:
            what = "new since %s" % a.old
        elif now is None:
            other = src.renamed(path, h)
            what = "renamed to %s" % other if other else "gone"
        elif now[2] != h:
            what = "changed, now lines %d-%d" % (now[0], now[1])
        else:
            continue
        flagged += 1
        print("%s %s%s: %s" % (path, name, paren, what))
        print("    %s" % " ".join(steps))
    print("%s: %d functions of %d flagged against %s%s" % (a.model, flagged, len(byfunc), a.where,
          " since " + a.old if a.old else ""), file=sys.stderr)
    sys.exit(1 if flagged else 0)


if __name__ == "__main__":
    main()
