#!/usr/bin/env python3
"""Generate the TLC configurations of DentryTree.tla.  Every scenario is
written twice, lr_* with the count in a lockref and at_* with the atomic
count of the series: the green runs with every protection on, termination
under weak fairness (*_live_*), one run per protection with it off
(*_no_*), and the witnesses that the interesting cases are reached at all
(*_witness_*)."""
import pathlib

SPEC = "DentryTree"
FIXES = ["FIX_CHILD_REF", "FIX_CHILD_PUT", "FIX_KILL_UP", "FIX_MOVE_PIN", "FIX_MOVE_SEQ",
         "FIX_MOVE_LOCKS", "FIX_WALK_SEQ", "FIX_PARENT_SEQ", "FIX_PARENT_RECHECK", "FIX_SPLICE_REF",
         "FIX_PAR_DEAD", "FIX_PAR_RECHECK"]
SAFETY = ["NoUAF", "NoRefOnDead", "KillOnce", "Ledger", "ParentAlive", "Attached", "MoveHeld", "FreezeHeld",
          "WalkRight", "ParentRight", "AliasGet", "NoWarn", "Unique", "NotLost", "Reaped",
          "ListsEmpty", "DeadFreed", "FreedDead", "Balanced"]
DEFAULTS = {"KILL": '"freeze"', "LOOK_PARENT": '"after"', "PUT_WAIT": '"last"', "TRACK_HIST": "FALSE"}

# name: (kinds of the tasks, layouts, COLD, NOLRU, PIN)
SCENES = {
    # rename across two directories against the path walk of the old and of the new name
    "move_walk": (["mv", "wpa", "wqb"], ["cross", "crossdc", "neg"], "", "", ""),
    "move_into": (["mv", "ipa", "iqb"], ["cross", "neg"], "", "", ""),
    # ... against a walk and the last other holder of the old directory
    "move_walk_put": (["mv", "wpa", "pp"], ["cross", "crossdc"], "", "", ""),
    "move_walk_putq": (["mv", "wqb", "pq"], ["cross", "neg"], "", "", ""),
    # ... against dget_parent() of the dentry that moves and of the target
    "move_parent": (["mv", "ga", "gb"], ["cross", "crossdc"], "", "", ""),
    "move_parent_put": (["mv", "ga", "pp"], ["cross", "crossdc"], "", "", ""),
    # ... against __d_lookup() of both names
    "move_look": (["mv", "lpa", "lqb"], ["cross", "neg"], "", "", ""),
    # ... against the LRU walk on the directories and on the two dentries
    "move_lru_dirs": (["mv", "rp", "rq"], ["cross", "crossdc"], "PQ", "", ""),
    "move_lru": (["mv", "ra", "rb"], ["cross", "neg"], "AB", "", ""),
    # ... against holders of the two dentries that drop them
    "move_put": (["mv", "pa", "pb"], ["cross", "crossdc"], "", "", ""),
    # the target after the rename: the mover or another holder drops the last
    # reference to it, and to a dentry that moved and isn't kept, and the
    # directory that loses its last child that way is handed up
    "move_kill": (["mv", "pb", "wqb"], ["killa", "killap"], "", "", ""),
    "move_kill_put": (["mv", "pb", "pq"], ["killa"], "", "Q", ""),
    "move_kill_lru": (["mv", "pb", "rq"], ["killa"], "Q", "", ""),
    # ... against d_invalidate() of the dentry that moves and of the target
    "move_inval": (["mv", "va", "vb"], ["cross"], "", "", ""),
    "move_inval_walk": (["mv", "va", "wqb"], ["cross", "neg"], "", "", ""),
    # rename inside one directory
    "same_walk": (["mvs", "wpa", "wpb"], ["same"], "", "", ""),
    "same_parent": (["mvs", "ga", "gb"], ["same"], "", "", ""),
    "same_look_put": (["mvs", "lpb", "pp"], ["same"], "", "", ""),
    # the exchange
    "xchg_walk": (["xc", "wpa", "wqb"], ["cross", "crossdc"], "", "", ""),
    "xchg_parent": (["xc", "ga", "gb"], ["cross"], "", "", ""),
    "xchg_put": (["xc", "pp", "pq"], ["cross", "crossdc"], "", "", ""),
    "xchg_lru": (["xc", "rp", "rq"], ["cross"], "PQ", "", ""),
    # the exchange and the exchange back
    "xchg2_walk": (["xc2", "wpa", "wqb"], ["cross"], "", "", ""),
    "xchg2_parent": (["xc2", "ga", "gb"], ["cross"], "", "", ""),
    # d_splice_alias() of an alias that is attached somewhere else
    "splice_walk": (["sp", "wpa", "wqb"], ["spl", "spldc"], "", "", ""),
    "splice_into": (["sp", "ipa", "iqb"], ["spl"], "", "", ""),
    "splice_parent": (["sp", "ga", "pp"], ["spl", "spldc"], "", "", ""),
    "splice_look": (["sp", "lpa", "lqb"], ["spl"], "", "", ""),
    "splice_put": (["sp", "pa", "pp"], ["spl", "spldc"], "", "", ""),
    # ... against the LRU walk that kills the alias, or the old directory
    "splice_lru": (["sp", "ra", "wpa"], ["spl", "spldc"], "A", "", ""),
    "splice_lru_dir": (["sp", "rp", "rq"], ["spl"], "PQ", "", ""),
    # ... in the directory of the lookup, of a root, and without an alias
    "splice_same": (["sps", "wpa", "wpb"], ["splsame"], "", "", ""),
    "splice_root": (["sp", "pa", "wqb"], ["splroot"], "", "", ""),
    "splice_root_parent": (["sp", "pa", "lqb"], ["splroot"], "", "", ""),
    "splice_none": (["sp", "wqb", "lqb"], ["splnone"], "", "", ""),
    "splice_inval": (["sp", "va", "wpa"], ["spl"], "", "", ""),
    # the dentry of the lookup is in the in-lookup hash and a second lookup of
    # the name waits for it: the alias is moved there, or the dentry is
    # hashed, or the trylocks fail
    "inl_wait": (["sp", "aqb", "wpa"], ["inl", "inlnone"], "", "", ""),
    "inl_look": (["sp", "aqb", "lqb"], ["inl", "inlnone"], "", "", ""),
    "inl_root": (["sp", "aqb", "pa"], ["inlroot"], "", "", ""),
    "inl_same": (["sps", "apb", "wpa"], ["inlsame"], "", "", ""),
    "inl_lru": (["sp", "aqb", "ra"], ["inl"], "A", "", ""),
    "inl_two": (["sp", "aqb", "aqb"], ["inl", "inlnone"], "", "", ""),
    # the last dput() of a dentry that isn't kept: dentry_kill() up to the
    # directory, against a walk, a holder of the directory and the LRU walk
    "kill_walk": (["pa", "wpa", "pp"], ["killa", "killap"], "", "", ""),
    "kill_walk_nolru": (["pa", "wpa", "pp"], ["killa", "killap"], "", "P", ""),
    "kill_into": (["pa", "ipa", "ga"], ["killa", "killap"], "", "", ""),
    "kill_lru": (["pa", "rp", "wpa"], ["killa", "killap"], "P", "", ""),
    "kill_parent": (["pa", "ga", "pp"], ["killa", "killap"], "", "P", ""),
    "kill_look": (["pa", "lpa", "rp"], ["killa", "killap"], "P", "", ""),
    # A is a directory with a child C: a walk that stands in A, dget_parent()
    # of C, and the last dput() of C going up through A, while A moves
    "dir_move_walk": (["mv", "wac", "gc"], ["crossc"], "", "", ""),
    "dir_move_into": (["mv", "iac", "lac"], ["crossc"], "", "", ""),
    "dir_move_put": (["mv", "pc", "wac"], ["crossc", "killc"], "", "", ""),
    "dir_move_lru": (["mv", "rc", "ga"], ["crossc"], "C", "", ""),
    "dir_xchg_walk": (["xc", "wac", "gc"], ["crossc"], "", "", ""),
    "dir_splice_walk": (["sp", "wac", "gc"], ["splc"], "", "", ""),
    "dir_splice_put": (["sp", "pc", "iac"], ["splc"], "", "", ""),
    "dir_splice_lru": (["sp", "rc", "wqb"], ["splc"], "C", "", ""),
    "dir_splice_root": (["sp", "pc", "wac"], ["splrootc"], "", "", ""),
    "dir_kill": (["pc", "wac", "pa"], ["killc"], "", "", ""),
    "dir_kill_parent": (["pc", "gc", "wpa"], ["killc"], "", "", ""),
    # four tasks
    "move4_walk": (["mv", "wpa", "wqb", "pp"], ["cross", "crossdc"], "", "", ""),
    "move4_parent": (["mv", "ga", "wqb", "rp"], ["cross", "crossdc"], "P", "", ""),
    "move4_lru": (["mv", "ra", "rp", "wpa"], ["cross", "crossdc"], "AP", "", ""),
    "xchg4": (["xc", "wpa", "gb", "pq"], ["cross"], "", "", ""),
    "splice4": (["sp", "ra", "wpa", "pp"], ["spl", "spldc"], "A", "", ""),
    "splice4_parent": (["sp", "ga", "wqb", "rp"], ["spl", "spldc"], "P", "", ""),
    "kill4": (["pa", "wpa", "pp", "rp"], ["killa", "killap"], "P", "", ""),
    "move4_kill": (["mv", "pb", "wqb", "pq"], ["killa", "killap"], "", "Q", ""),
    "move4_put": (["mv", "pa", "pb", "wqb"], ["cross", "crossdc"], "", "", ""),
    "move4_inval": (["mv", "va", "vb", "wqb"], ["cross"], "", "", ""),
    "inl4": (["sp", "aqb", "wqb", "ra"], ["inl", "inlnone"], "A", "", ""),
    "inl4_two": (["sp", "aqb", "aqb", "wpa"], ["inl"], "", "", ""),
    "dir4_move": (["mv", "wac", "gc", "pc"], ["crossc", "killc"], "", "", ""),
    "dir4_splice": (["sp", "wac", "gc", "pp"], ["splc"], "", "", ""),
    "move4_mix": (["mv", "wpa", "ga", "lqb"], ["cross", "neg"], "", "", ""),
    "move4_dirs": (["mv", "pp", "pq", "wpa"], ["cross", "crossdc"], "", "PQ", ""),
    "xchg4_twice": (["xc2", "ga", "gb", "wpa"], ["cross"], "", "", ""),
    "splice4_put": (["sp", "pa", "pp", "wqb"], ["spl", "spldc"], "", "", ""),
    "splice4_inl": (["sp", "aqb", "ga", "rp"], ["inl"], "P", "", ""),
    "kill4_parent": (["pa", "ga", "wpa", "rp"], ["killa", "killap"], "P", "", ""),
    "dir4_kill": (["pc", "wac", "pa", "rp"], ["killc"], "P", "", ""),
    # five tasks: a kill that goes up while the LRU walk has the parent and
    # a walk and a lookup come for the child; the last dput() of C going up
    # through A while A moves, with a walk that stands in A, dget_parent()
    # of C and the LRU walk on C; the rename with the LRU walks of the
    # dentry and of its directory, a walk and a holder of the directory
    "kill5": (["pa", "wpa", "ipa", "pp", "rp"], ["killa", "killap"], "P", "", ""),
    "dir5_move": (["mv", "wac", "gc", "pc", "rc"], ["crossc", "killc"], "C", "", ""),
    "move5_lru": (["mv", "ra", "rp", "wpa", "pp"], ["cross"], "AP", "", ""),
    # six: the first with __d_lookup() of the child by another holder of the
    # parent
    "kill6": (["pa", "wpa", "ipa", "pp", "rp", "lpa"], ["killa"], "P", "", ""),
}
LIVE = ["move_walk", "move_parent", "move_lru", "move_kill", "move_inval", "xchg_put", "splice_walk",
        "splice_lru", "splice_root", "inl_wait", "inl_lru", "inl_two", "kill_walk", "kill_lru", "dir_move_walk",
        "dir_splice_put", "dir_kill"]

configs = {}


def add(name, scene, over=None, invs=None, props=(), expect="pass", counts=("lockref", "atomic"), first=None):
    kinds, lays, cold, nolru, pin = scene
    for c in counts:
        consts = dict(DEFAULTS)
        consts["COUNT"] = '"%s"' % c
        for i in range(6):
            consts["K%d" % (i + 1)] = '"%s"' % (kinds[i] if i < len(kinds) else "none")
        consts["START"] = tla_set(lays)
        consts["COLD"] = tla_set(cold)
        consts["NOLRU"] = tla_set(nolru)
        consts["PIN"] = tla_set(pin)
        for f in FIXES:
            consts[f] = "TRUE"
        ex = expect
        for k, v in (over or {}).items():
            if k == "expect":
                # {count: expectation} where the two differ
                ex = v[c]
            else:
                consts[k] = v
        n = ("lr_" if c == "lockref" else "at_") + name
        assert n not in configs, n
        il = list(invs if invs is not None else SAFETY)
        want = first or (il or list(props))[0]
        configs[n] = (consts, il, list(props), ex, want)


def tla_set(xs):
    return "{" + ", ".join('"%s"' % x for x in xs) + "}"


def S(kinds, lays, cold="", nolru="", pin=""):
    return (kinds, lays, cold, nolru, pin)


for name, scene in SCENES.items():
    add("fixed_" + name, scene)
for name in LIVE:
    add("live_" + name, SCENES[name], invs=[], props=["Terminates"])

# ---- one protection off ----
OFF = "FALSE"
# a parent holds no reference for its children: the LRU walk kills a
# directory that has a child
add("no_child_ref", S(["rp", "wpa"], ["cross"], "P"), {"FIX_CHILD_REF": OFF}, ["ParentAlive"], expect="violation")
# d_del_child() keeps the reference when the last child goes
add("no_child_put", S(["mv"], ["cross"]), {"FIX_CHILD_PUT": OFF}, ["Ledger"], expect="violation")
add("no_child_put_kill", S(["pa"], ["killa"]), {"FIX_CHILD_PUT": OFF}, ["Ledger"], expect="violation")
# dentry_kill() doesn't hand the parent that it left idle to its caller
add("no_kill_up", S(["pa"], ["killa"], "", "P"), {"FIX_KILL_UP": OFF}, ["NotLost"], expect="violation")
add("no_kill_up_dc", S(["pa"], ["killap"]), {"FIX_KILL_UP": OFF}, ["Reaped"], expect="violation")
# d_splice_alias() doesn't hold the old parent: the warning of __d_move(),
# and with the old parent off the LRU nobody puts it back
add("no_move_pin", S(["sp"], ["spl"]), {"FIX_MOVE_PIN": OFF}, ["NoWarn"], expect="violation")
add("no_move_pin_lost", S(["sp"], ["spl"], "", "P"), {"FIX_MOVE_PIN": OFF}, ["NotLost"], expect="violation")
add("no_move_pin_held", S(["sp"], ["spl"]), {"FIX_MOVE_PIN": OFF}, ["MoveHeld"], expect="violation")
# __d_move() doesn't write ->d_seq
add("no_move_seq_walk", S(["mv", "wpa"], ["cross"]), {"FIX_MOVE_SEQ": OFF}, ["WalkRight"], expect="violation")
add("no_move_seq_parent", S(["mv", "ga"], ["cross"]), {"FIX_MOVE_SEQ": OFF}, ["ParentRight"], expect="violation")
add("no_move_seq_xchg", S(["xc", "wqb"], ["cross"]), {"FIX_MOVE_SEQ": OFF}, ["WalkRight"], expect="violation")
# __d_move() doesn't hold ->d_lock of the parents
add("no_move_locks", S(["mv", "ga"], ["cross"]), {"FIX_MOVE_LOCKS": OFF}, ["ParentRight"], expect="violation")
# the path walk doesn't check ->d_seq of the child
add("no_walk_seq", S(["mv", "wpa"], ["cross"]), {"FIX_WALK_SEQ": OFF}, ["WalkRight"], expect="violation")
add("no_walk_seq_into", S(["mv", "ipa"], ["cross"]), {"FIX_WALK_SEQ": OFF}, ["WalkRight"], expect="violation")
add("no_walk_seq_splice", S(["sp", "wpa"], ["spl"]), {"FIX_WALK_SEQ": OFF}, ["WalkRight"], expect="violation")
# dget_parent() doesn't check ->d_seq, or doesn't look again under the lock
add("no_parent_seq", S(["mv", "ga"], ["cross"]), {"FIX_PARENT_SEQ": OFF}, ["ParentRight"], expect="violation")
add("no_parent_seq_splice", S(["sp", "ga"], ["spl"]), {"FIX_PARENT_SEQ": OFF}, ["ParentRight"], expect="violation")
# after one rename only the atomic count needs that: with the lockref the
# first half can't drop its reference before __d_move() is done with the
# old parent.  After two renames both need it
add("no_parent_recheck", S(["mv", "ga"], ["cross"]),
    {"FIX_PARENT_RECHECK": OFF, "expect": {"lockref": "pass", "atomic": "violation"}}, ["ParentRight"])
add("no_parent_recheck_dead", S(["mv", "ga"], ["crossdc"]),
    {"FIX_PARENT_RECHECK": OFF, "expect": {"lockref": "pass", "atomic": "violation"}}, ["NoRefOnDead"])
add("no_parent_recheck_twice", S(["xc2", "ga"], ["cross"]), {"FIX_PARENT_RECHECK": OFF}, ["ParentRight"],
    expect="violation")
add("no_walk_seq_par", S(["mv", "aqb"], ["cross"]), {"FIX_WALK_SEQ": OFF}, ["WalkRight"], expect="violation")
# __d_alloc_parallel() takes a dentry from the in-lookup hash without
# d_dead(), or returns it without a second look
add("no_par_dead", S(["sp", "aqb"], ["inl"]), {"FIX_PAR_DEAD": OFF}, ["NoRefOnDead"], expect="violation")
add("no_par_recheck", S(["sp", "aqb"], ["inl"]), {"FIX_PAR_RECHECK": OFF}, ["WalkRight"], expect="violation")
# d_splice_alias() takes no reference to the alias: the LRU walk kills it
add("no_splice_ref", S(["sp", "ra"], ["spl"], "A"), {"FIX_SPLICE_REF": OFF}, ["NoUAF"], expect="violation")
add("no_splice_ref_parent", S(["sp", "ra"], ["spl"], "A"), {"FIX_SPLICE_REF": OFF}, ["NoRefOnDead"],
    expect="violation")
# lock_for_kill() looks at the atomic count and doesn't freeze it: the
# lockref never did more, under the lock
add("no_kill_freeze", S(["pa", "wpa"], ["killa"]), {"KILL": '"look"'}, ["NoRefOnDead"], expect="violation",
    counts=("atomic",))
# ... for a parent that dentry_kill() handed up: the last dput() of C kills C
# and goes on to A, and only A can be found by the walk
add("no_kill_freeze_up", S(["pc", "wpa"], ["killc"]), {"KILL": '"look"'}, ["NoRefOnDead"],
    expect="violation", counts=("atomic",))
# dentry_kill() looks at the count of the parent in front of d_del_child()
add("no_parent_look", S(["pa", "pp"], ["killa"], "", "P"),
    {"LOOK_PARENT": '"before"', "expect": {"lockref": "pass", "atomic": "violation"}}, ["NotLost"])
add("no_parent_look_dc", S(["pa", "pp", "wpa"], ["killap"]),
    {"LOOK_PARENT": '"before"', "expect": {"lockref": "pass", "atomic": "violation"}}, ["Reaped"])
# a put that is done whatever its decrement left in a frozen count: the
# last dput() of A finds A not worth keeping and goes to kill it, a walk
# takes A in between, lock_for_kill() finds it busy, and the walk's dput()
# drops the last reference under the frozen count.  Nobody looks at A again
add("no_put_wait", S(["pa", "ipa"], ["killa"]), {"PUT_WAIT": '"never"'}, ["Reaped"], expect="violation",
    counts=("atomic",))
# fast_dput_slowpath() as the first version of the series had it: every
# put that finds the count frozen goes for ->d_lock, also when references
# are left
add("no_put_shortcut", SCENES["kill_lru"], {"PUT_WAIT": '"always"'}, counts=("atomic",))
add("no_put_shortcut4", SCENES["kill4"], {"PUT_WAIT": '"always"'}, counts=("atomic",))

# ---- witnesses ----
def wit(name, scene, w, counts=("lockref", "atomic"), base="violation"):
    add("witness_" + name, scene, {"TRACK_HIST": "TRUE", "expect": {"lockref": base, "atomic": "violation"}},
        ["No" + w], counts=counts)


# with the lockref no get and no put goes through while __d_move() holds
# ->d_lock of the dentry, with the atomic count they do; and the second half
# of dget_parent() only finds a stale parent after one rename with the atomic
# count
NEVER = "pass"
wit("get_mid_dir", S(["mv", "wpa"], ["cross"]), "GetMidDir", base=NEVER)
wit("get_mid_none", S(["mv", "wpa"], ["cross"]), "GetMidNone", base=NEVER)
wit("get_mid_child", S(["mv", "wpa"], ["cross"]), "GetMidChild", base=NEVER)
wit("get_mid_into", S(["mv", "ipa"], ["cross"]), "GetMidChild", base=NEVER)
wit("get_mid_parent", S(["mv", "ga"], ["cross"]), "GetMidParent", base=NEVER)
wit("get_mid_par", S(["mv", "aqb"], ["cross"]), "GetMidPar", base=NEVER)
wit("get_mid_splice", S(["sp", "wpa"], ["spl"]), "GetMidChild", base=NEVER)
wit("put_mid", S(["mv", "pp"], ["cross"]), "PutMid", base=NEVER)
wit("put_mid_moved", S(["mv", "pa"], ["cross"]), "PutMid", base=NEVER)
wit("parent_stale", S(["mv", "ga"], ["cross"]), "ParentStale", base=NEVER)
wit("parent_stale_twice", S(["xc2", "ga"], ["cross"]), "ParentStale")


wit("walk_ok", S(["mv", "wpa"], ["cross"]), "WalkOk")
wit("walk_retry", S(["mv", "wpa"], ["cross"]), "WalkRetry")
wit("walk_dead", S(["pa", "wpa"], ["killa"]), "WalkDead")
wit("parent_fast", S(["mv", "ga"], ["cross"]), "ParentFast")
wit("parent_retry", S(["mv", "ga"], ["cross"]), "ParentRetry")
wit("parent_slow", S(["mv", "ga"], ["cross"]), "ParentSlow")
wit("look_found", S(["mv", "lqb"], ["neg"]), "LookFound")
wit("moved", S(["mv"], ["cross"]), "Moved")
wit("moved_last", S(["mv"], ["cross"]), "MovedLast")
wit("xchg_dip", S(["xc"], ["cross"]), "XchgDip")
wit("killed_b", S(["mv"], ["cross"]), "KilledB")
wit("killed_p", S(["mv"], ["crossdc"]), "KilledP")
wit("spliced", S(["sp"], ["spl"]), "Spliced")
wit("splice_stale", S(["sp"], ["spl"]), "SpliceStale")
wit("splice_root", S(["sp", "pa"], ["splroot"]), "Spliced")
wit("splice_killed_p", S(["sp"], ["spldc"]), "KilledP")
wit("added", S(["sp"], ["splnone"]), "Added")
wit("added_after_kill", S(["sp", "ra"], ["spl"], "A"), "Added")
wit("last_child", S(["pa"], ["killa"]), "LastChild")
wit("parent_idle", S(["pa"], ["killa"]), "ParentIdle")
wit("parent_kept", S(["pa"], ["killa"]), "ParentKept")
wit("parent_killed", S(["pa"], ["killap"]), "KilledP")
wit("kill_refused", S(["pa", "wpa"], ["killa"]), "KillRefused", counts=("atomic",))
wit("kill_refused_dance", S(["sp", "ra"], ["spl"], "A"), "KillRefused")
wit("put_busy", S(["pa", "wpa"], ["killa"]), "PutBusy")
wit("retain_lockless", S(["mv"], ["cross"]), "RetainLockless")
wit("target_up", S(["mv", "pb"], ["killa"]), "ParentIdle")
wit("target_other", S(["mv", "pb"], ["cross"]), "KilledB")
wit("par_found", S(["sp", "aqb"], ["inl"]), "ParFound")
wit("par_waited", S(["sp", "aqb"], ["inlnone"]), "ParWaited")
wit("par_mismatch", S(["sp", "aqb"], ["inl"]), "ParMismatch")
wit("par_retry", S(["mv", "aqb"], ["cross"]), "ParRetry")
wit("par_none", S(["sp", "aqb"], ["splnone"]), "ParNone")
wit("invalidated", S(["mv", "va"], ["cross"]), "Invalidated")
wit("dir_killed_up", S(["pc", "pa"], ["killc"]), "KilledP")
wit("dir_walk_ok", S(["mv", "wac"], ["crossc"]), "WalkOk")
wit("lru_isolated", S(["rp", "pp"], ["cross"], "P"), "LruIsolated", counts=("atomic",))
wit("get_frozen", S(["rp", "wpa"], ["cross"], "P"), "GetFrozen", counts=("atomic",))
wit("get_waited", S(["rp", "wpa"], ["cross"], "P"), "GetWaited", counts=("atomic",))
wit("get_unfrozen", S(["rp", "wpa"], ["cross"], "P"), "GetUnfrozen", counts=("atomic",))
wit("get_dead", S(["pa", "wpa"], ["killa"]), "GetDead", counts=("atomic",))
wit("put_frozen", S(["rp", "pp"], ["cross"], "P"), "PutFrozen", counts=("atomic",))
# a put that leaves a frozen count above zero and is done: with the
# reference in it that P holds for its child, or that another walk holds;
# and with nothing in it but the increment of a walk that waits.  That
# increment is the only reference once the count is unfrozen, and the
# walk's dput() puts the dentry back on the LRU
wit("put_left_lru", S(["rp", "pp"], ["cross"], "P"), "PutLeftLru", counts=("atomic",))
wit("put_left_kill", S(["pa", "wpa", "ipa"], ["killa"]), "PutLeftKill", counts=("atomic",))
wit("put_pend_lru", S(["ra", "pa", "ipa"], ["cross"], "A"), "PutPendLru", counts=("atomic",))
wit("put_pend_kill", S(["pa", "wpa", "ipa"], ["killa"]), "PutPendKill", counts=("atomic",))
wit("pend_ref", S(["ra", "pa", "ipa"], ["cross"], "A"), "PendRef", counts=("atomic",))
wit("pend_add", S(["ra", "pa", "ipa"], ["cross"], "A"), "PendAdd", counts=("atomic",))


def write(name, consts, invs, props, expect, want):
    lines = [f"\\* generated by gen-cfgs.py: {SPEC}, expected: {expect}"]
    if expect == "violation":
        lines.append(f"\\* violated: {want}")
    lines += [f"SPECIFICATION {'FairSpec' if props else 'Spec'}", "CONSTANTS"]
    order = (["COUNT", "K1", "K2", "K3", "K4", "K5", "K6", "START", "COLD", "NOLRU", "PIN", "KILL", "LOOK_PARENT",
              "PUT_WAIT"]
             + FIXES + ["TRACK_HIST"])
    for k in order:
        lines.append(f"  {k} = {consts[k]}")
    if invs:
        lines.append("INVARIANTS")
        lines += [f"  {i}" for i in invs]
    if props:
        lines.append("PROPERTIES")
        lines += [f"  {p}" for p in props]
    pathlib.Path(name + ".cfg").write_text("\n".join(lines) + "\n")


here = pathlib.Path(__file__).resolve().parent
import os
os.chdir(here)
for old in here.glob("*.cfg"):
    old.unlink()
for name, (consts, invs, props, expect, want) in sorted(configs.items()):
    write(name, consts, invs, props, expect, want)
print(len(configs), "configurations written")
