#!/usr/bin/env python3
"""check-quotes.py: are the lines that the tests quote still those lines.

A test that encodes kernel code quotes it in its header comment:

    Code (fs/dcache.c at <commit>):
       1165   count = atomic_long_dec_return_release(&dentry->__d_count);
    include/linux/dcache.h:
        550   if (likely(!atomic_long_add_negative_relaxed(1, &dentry->__d_count)))

The first line names a file and the commit, a file name on a line of its
own switches to another file at the same commit, and every quoted line
has its number in that file.

    ./check-quotes.py [--repo DIR] [TEST...]

reads the files at their commit from the kernel tree in DIR (default: the
current directory) and prints every quoted line that isn't the line with
that number there.  Exit status 1 if it printed any.
"""
import argparse, glob, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
CODE = re.compile(r"^ \* Code \((\S+) at (\w+)\):$")
FILE = re.compile(r"^ \* (\S+\.[ch]):$")
LINE = re.compile(r"^ \*\s+(\d+)   (\S.*)$")


def quotes(path):
    """[(file, commit, number, text)] of the header comment of a test"""
    text = open(path).read()
    head = text[text.index("(*"):text.index("*)")]
    cur = ref = None
    out = []
    for l in head.split("\n"):
        m = CODE.match(l)
        if m:
            cur, ref = m.groups()
            continue
        m = FILE.match(l)
        if m and ref:
            cur = m.group(1)
            continue
        m = LINE.match(l)
        if m:
            out.append((cur, ref, int(m.group(1)), m.group(2).strip()))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default=".")
    ap.add_argument("tests", nargs="*")
    args = ap.parse_args()
    tests = [t if t.endswith(".litmus") else t + ".litmus" for t in args.tests]
    tests = [os.path.join(HERE, os.path.basename(t)) for t in tests] or \
        sorted(glob.glob(os.path.join(HERE, "DREF-*.litmus")))
    files = {}
    n = with_quotes = bad = 0
    for t in tests:
        name = os.path.basename(t)[:-len(".litmus")]
        q = quotes(t)
        with_quotes += bool(q)
        for path, ref, num, want in q:
            n += 1
            if path is None:
                print("%s: line %d is quoted in front of its file" % (name, num))
                bad += 1
                continue
            if (ref, path) not in files:
                p = subprocess.run(["git", "-C", args.repo, "show", "%s:%s" % (ref, path)],
                                   capture_output=True, text=True, errors="replace")
                files[ref, path] = p.stdout.split("\n") if p.returncode == 0 else None
            lines = files[ref, path]
            if lines is None:
                print("%s: no %s at %s in %s" % (name, path, ref, args.repo))
                bad += 1
                continue
            got = lines[num - 1].strip() if num <= len(lines) else ""
            if got != want:
                where = [i + 1 for i, l in enumerate(lines) if l.strip() == want]
                print("%s: %s:%d at %s is not\n    %s\n  but\n    %s\n  (that line is at: %s)" % (
                    name, path, num, ref, want, got, ", ".join(map(str, where)) or "nowhere"))
                bad += 1
    print("quotes: %d lines in %d of %d tests, %d problems" % (n, with_quotes, len(tests), bad))
    return 1 if bad else 0


sys.exit(main())
