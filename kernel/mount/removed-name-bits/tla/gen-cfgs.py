#!/usr/bin/env python3
# TLC configurations for MountedBit.tla: every variant with and without
# vfs.fixes (CHECK_CANT) and FUSE revival (REVIVE), with the invariants
# expected to fail written into the first line before any run, and the
# three-task configurations in cfgs3/.
import itertools, os, sys

INVS = ["TypeOK", "Bounded", "EbusyRemoved", "NoStaleLive", "NoSpin", "NoReveal",
        "NoRevealUnhashed", "MountedExact", "NoEbusy", "UncCant", "NoNotifyEbusy"]

# family: MARK, KEEP, EBUSY, MUT, RCLEAR
FAMS = {
    "main":       ("mounted",   "never",         "retry",  "none",      False),
    "posted":     ("mounted",   "cant",          "retry",  "none",      False),
    "pavee":      ("mounted",   "cant_unlinked", "retry",  "none",      False),
    "enoentonly": ("mounted",   "cant",          "enoent", "none",      False),
    "fold":       ("mounted",   "cant_unlinked", "enoent", "none",      False),
    "uncov":      ("uncovered", "never",         "enoent", "none",      False),
    "uncovr":     ("uncovered", "never",         "retry",  "none",      False),
    "uncovclr":   ("uncovered", "never",         "enoent", "none",      True),
    "mut-nomanaged": ("uncovered", "never",      "enoent", "nomanaged", False),
    "mut-setfree":   ("uncovered", "never",      "enoent", "setfree",   False),
    "mut-setlate":   ("uncovered", "never",      "enoent", "setlate",   False),
    "mut-snapshot":  ("uncovered", "never",      "enoent", "snapshot",  False),
    "mut-noskip":    ("uncovered", "never",      "enoent", "noskip",    False),
    "mut-nodelclear": ("uncovered", "never",     "enoent", "nodelclear", False),
    "mut-rootedgo":  ("uncovered", "never",      "enoent", "rootedgo",  False),
}

def expected(fam, cc, rv):
    mark, keep, ebusy, mut, rclear = FAMS[fam]
    f = set()
    if mark == "mounted":
        if keep != "never":
            f.add("MountedExact")                 # the kept bit
        if keep == "never":
            f |= {"NoReveal", "NoRevealUnhashed"} # nothing traps the walk
        if rv:
            f.add("NoReveal")                     # the revived name is hashed
            if keep == "cant_unlinked":
                f.add("NoRevealUnhashed")         # freed while revived, unhashed again
        if not cc and keep == "cant":
            f |= {"NoStaleLive", "EbusyRemoved", "NoEbusy"}   # procfs
            if ebusy == "retry":
                f.add("Bounded")
        # a kept bit on a hashed name nothing is mounted on that
        # FUSE_NOTIFY_DELETE can reach: a revived name. The rmdir window
        # is closed to it by the parent's lock, NFS silly rename is not
        # FUSE.
        if keep != "never" and rv:
            f.add("NoNotifyEbusy")
        if not cc and keep == "cant_unlinked" and rv:
            f.add("NoEbusy")                      # the revived removed name
            if ebusy == "retry":
                f.add("Bounded")
    else:
        if rv:
            f.add("NoReveal")                     # pre-existing: revived and hashed
            if rclear:
                f.add("NoRevealUnhashed")
        if mut in ("nomanaged", "setfree", "setlate", "snapshot", "rootedgo"):
            f |= {"NoReveal", "NoRevealUnhashed"}
        if mut == "setfree" and not cc:
            f.add("UncCant")                      # an invalidated procfs pin
        if mut == "noskip":
            f.add("NoSpin")                       # root mounts stay on a removed name
            if not cc:
                f.add("UncCant")                  # a procfs pin gets detached and marked
                f.add("NoReveal")                 # ... and its dentry is hashed again
        if mut == "nodelclear":
            f.add("UncCant")                      # the negative dentry keeps it
    return f

def main(outdir, dentries, born, roots, procs, tag, fams=None):
    os.makedirs(outdir, exist_ok=True)
    for fam in (fams or FAMS):
        mark, keep, ebusy, mut, rclear = FAMS[fam]
        for cc, rv in itertools.product([True, False], [False, True]):
            name = f"{tag}_{fam}_{'nofixes' if cc else 'fixes'}_{'revive' if rv else 'norevive'}"
            fails = expected(fam, cc, rv)
            with open(f"{outdir}/{name}.cfg", "w") as f:
                f.write(f"\\* expected-fail: {' '.join(sorted(fails)) or '-'}\n")
                f.write("SPECIFICATION Spec\nCONSTANTS\n")
                f.write(f"  Dentries = {{{', '.join(dentries)}}}\n")
                f.write(f"  Procs = {{{', '.join(procs)}}}\n")
                f.write("  NoProc = NoProc\n")
                for x in dentries + procs:
                    f.write(f"  {x} = {x}\n")
                f.write(f"  Roots = {{{', '.join(roots)}}}\n")
                f.write(f"  Born = {{{', '.join(born)}}}\n")
                f.write(f"  CHECK_CANT = {'TRUE' if cc else 'FALSE'}\n")
                f.write(f"  REVIVE = {'TRUE' if rv else 'FALSE'}\n")
                f.write(f"  RCLEAR = {'TRUE' if rclear else 'FALSE'}\n")
                # the merged mark is checked with born dentries hashed again,
                # the earlier shapes without (an over-approximation there)
                f.write(f"  BORN_REHASH = {'TRUE' if mark == 'uncovered' else 'FALSE'}\n")
                f.write(f'  MARK = "{mark}"\n  KEEP = "{keep}"\n  EBUSY = "{ebusy}"\n  MUT = "{mut}"\n')
                f.write("CONSTRAINT Constraint\n")

def three(outdir):
    """gap_*: three tasks on one dentry, the known gap NoRevealRemoved must
    fail. ex3_*: the merged mark with three tasks on one dentry,
    exhaustive up to EX3_DEPTH steps (MC_ex3.tla). two_*: two tasks on one
    dentry with two mounts of each kind (MC_two.tla), exhaustive. sim3_*: three tasks on two dentries, simroot_*: two tasks
    on three dentries, one of them IS_ROOT(), for TLC -simulate (too big
    to exhaust); the merged mark against every proved property."""
    os.makedirs(outdir, exist_ok=True)
    proved = ["TypeOK", "Bounded", "EbusyRemoved", "NoStaleLive", "NoSpin", "NoRevealUnhashed",
              "MountedExact", "NoEbusy", "UncCant", "NoNotifyEbusy"]
    for kind, dentries, born, roots, procs, cc, rv in [(k, d, b, r, pr, cc, rv)
            for k, d, b, r, pr in (("gap", ["a"], [], [], ["p", "q", "r"]),
                                   ("ex3", ["a"], [], [], ["p", "q", "r"]),
                                   ("two", ["a"], [], [], ["p", "q"]),
                                   ("sim3", ["a", "b"], ["b"], [], ["p", "q", "r"]),
                                   ("simroot", ["a", "b", "c"], ["b"], ["c"], ["p", "q"]))
            for cc in (True, False) for rv in (False, True)]:
        if kind == "gap" and rv:
            continue
        name = f"{kind}_{'nofixes' if cc else 'fixes'}_{'revive' if rv else 'norevive'}"
        invs = ["NoRevealRemoved"] if kind == "gap" else proved + ([] if rv else ["NoReveal"])
        exp = "NoRevealRemoved" if kind == "gap" else "-"
        with open(f"{outdir}/{name}.cfg", "w") as f:
            f.write(f"\\* expected-fail: {exp}\n")
            f.write("SPECIFICATION Spec\nCONSTANTS\n")
            f.write(f"  Dentries = {{{', '.join(dentries)}}}\n  Procs = {{{', '.join(procs)}}}\n  NoProc = NoProc\n")
            for x in dentries + procs:
                f.write(f"  {x} = {x}\n")
            f.write(f"  Roots = {{{', '.join(roots)}}}\n  Born = {{{', '.join(born)}}}\n")
            f.write(f"  CHECK_CANT = {'TRUE' if cc else 'FALSE'}\n  REVIVE = {'TRUE' if rv else 'FALSE'}\n")
            f.write('  RCLEAR = FALSE\n  BORN_REHASH = TRUE\n  MARK = "uncovered"\n  KEEP = "never"\n')
            f.write('  EBUSY = "enoent"\n  MUT = "none"\n')
            # ex3_*: MC_ex3.tla, every behavior up to EX3_DEPTH steps
            # two_*: MC_two.tla, two mounts of each kind
            cons = {"ex3": "DepthConstraint", "two": "TwoConstraint"}.get(kind, "Constraint")
            f.write(f"CONSTRAINT {cons}\n")
            for i in invs:
                f.write(f"INVARIANT {i}\n")

if __name__ == "__main__":
    main("cfgs", ["a", "b"], ["b"], [], ["p", "q"], "small")
    # an IS_ROOT() dentry next to an ordinary one, for the merged mark
    main("cfgs", ["a", "b"], [], ["a"], ["p", "q"], "root", ["uncov", "uncovr", "uncovclr"])
    three("cfgs3")
