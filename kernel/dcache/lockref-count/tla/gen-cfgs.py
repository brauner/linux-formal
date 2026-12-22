#!/usr/bin/env python3
"""Generate the TLC configurations of DentryLockref.tla: the green runs with
every protection on (fixed_*), every mix of two, three and four kinds of
tasks (mix*), termination under weak fairness (live_*) and for a lookup
with priority (prio_*), a store buffer for ->d_flags (sb_*), one run per
protection with it off (no_*), the count that wraps (wrap_*) and the
witnesses that the interesting cases are reached at all.

The layouts and the property names are the same as in
../../atomic-count/tla/."""
import pathlib

SPEC = "DentryLockref"
FIXES = ["FIX_LOCKREF", "FIX_KILL_RECHECK", "FIX_FREE_LIST", "FIX_LOOKUP_HASHED",
         "FIX_RETAIN_LRU", "FIX_WALK_SEQ", "FIX_KILL_BRIDGE", "FIX_VICTIM_RCU", "FIX_PUT_GUARD", "FIX_NORCU_CALLERS",
         "FIX_ILOCK_CALLERS"]
SAFETY = ["TypeOK", "ModelOK", "NoUAF", "NoRefOnDead", "KillOnce", "Ledger", "SoleUser",
          "PositiveStays", "WalkSees", "AliasGet", "FailUnhashed", "RetainAlive", "NotLost", "Reaped",
          "ListsEmpty",
          "DeadFreed",
          "FreedDead", "NoWarn"]

# name: (kinds of the tasks, initial states); shared with ../../atomic-count/tla/gen-cfgs.py
LAYOUTS = {
    # a path walk against the last dput() and a d_walk() that kills
    "walk_kill":   (["walk", "put", "collect"], ["cached"]),
    # a stashed dentry is reused while its last reference goes
    "stash_kill":  (["stash", "put"], ["anon"]),
    # the alias list holds ->i_lock while the last dput() wants to kill
    "alias_dance": (["alias", "put", "walk"], ["nocache"]),
    "alias_stash": (["alias", "put", "stash"], ["anon"]),
    # d_delete() against a walk, and against a holder that clones
    "delete":      (["walk", "del"], ["cached"]),
    "delete_hold": (["hold", "del"], ["cached"]),
    "delete_lookup": (["walk", "del", "lookup"], ["cached"]),
    # afs_unlink() against a walk
    "afs":         (["walk", "afs"], ["cached"]),
    "afs_put":     (["put", "afs", "walk"], ["cached"]),
    # the LRU walk against the last dput(), a walk, two holders
    "lru":         (["put", "shrink"], ["cached"]),
    "lru_walk":    (["walk", "shrink"], ["cached"]),
    "lru_two":     (["put", "put", "shrink"], ["cached"]),
    # everybody who kills at once
    "kill_race":   (["walk", "shrink", "put", "collect"], ["cold"]),
    # killed while it sits on somebody's shrink list
    "list_kill":   (["walk", "put", "collect"], ["nocache"]),
    # select_collect2() finds it on another shrink list or dying
    "victim":      (["collect", "collect", "put"], ["nocache"]),
    # __d_lookup() against a kill and against d_drop()
    "lookup_kill": (["lookup", "put", "collect"], ["cached"]),
    "lookup_drop": (["lookup", "drop"], ["cached"]),
    # two holders, not on the LRU
    "retain":      (["put", "put"], ["nolru"]),
    # freed without an RCU delay: the alias list against the last dput()
    "norcu":       (["put", "alias"], ["norcu"]),
    "norcu_hold":  (["hold", "alias", "alias"], ["norcu"]),
    # the parent of a last child, dget_parent()
    "parent":      (["parent", "lput", "put"], ["cached"]),
    "prune":       (["prune", "put", "walk"], ["cached"]),
    "discard":     (["discard", "walk", "shrink"], ["cold"]),
    # d_make_discardable() of a dentry that somebody else holds, as in an
    # unlink under vfs_unlink(), which has a reference of its own
    "discard_put": (["discard", "put"], ["nolru", "cached"]),
    # after d_drop(): simple_recursive_removal(), devpts_pty_kill()
    "discard_drop": (["discard", "drop"], ["nolru", "nocache"]),
    # in front of d_delete(): simple_unlink() and what vfs_unlink() does next
    "discard_delete": (["discard", "del", "walk"], ["nocache"]),
    "aliash":      (["aliash", "del", "put"], ["cached"]),
    "negative":    (["walk", "lookup", "shrink"], ["negative"]),
    # a holder with eight references and the LRU walk
    "many":        (["hold7", "shrink"], ["cached"]),
    # three walks that come too late
    "late":        (["walk", "walk", "walk", "put"], ["nocache"]),
    # __d_alloc_parallel() finds the dentry in the hash while it is killed,
    # and while d_delete() turns it negative
    "parallel":    (["parallel", "put"], ["nocache"]),
    "parallel_lru": (["parallel", "shrink", "put"], ["cold"]),
    "parallel_del": (["parallel", "del"], ["cached"]),
    # a plain dget() under ->i_lock of an idle alias while the dentry is killed
    "ialias":      (["ialias", "put", "collect"], ["nocache"]),
    # a walk takes the dentry off somebody's shrink list
    "walk_collect": (["walk", "collect"], ["cached"]),
    # two dget_parent() of one task that both come too late
    "parent_twice": (["parent2", "put"], ["nocache"]),
    # __d_alloc_parallel() looks until it has the dentry or finds none,
    # while the dentry is killed
    "parallel_loop": (["ploop", "put"], ["nocache"]),
    "parallel_loop_lru": (["ploop", "shrink", "put"], ["cold"]),
}
# layouts that only exist with a switch off
OFF_LAYOUTS = {
    # d_delete() of a DCACHE_NORCU dentry that others hold
    "norcu_delete": (["del", "put", "put"], ["norcu"]),
    # afs_unlink() where a plain dget() under ->i_lock finds the dentry
    "ialias_afs":   (["ialias", "afs"], ["cached"]),
}
ALL = ["walk", "lookup", "hold", "put", "del", "afs", "drop", "shrink", "collect",
       "alias", "aliash", "prune", "stash", "parent", "lput", "discard", "parallel", "ialias"]
CORE = ["walk", "put", "del", "shrink", "collect", "alias"]
NORCU = ["hold", "put", "alias", "aliash", "prune"]
STARTS = ["cached", "cold", "nolru", "negative", "nocache", "anon"]
MIXES = {
    "mix2":       (["any", "any"], STARTS, ALL),
    "mix3":       (["any", "any", "any"], STARTS, ALL),
    "mix3_norcu": (["any", "any", "any"], ["norcu"], NORCU),
    "mix4":       (["any", "any", "any", "any"], ["cached", "cold", "nocache"], CORE),
}
LIVE = ["walk_kill", "stash_kill", "alias_dance", "delete", "afs", "lru", "lru_walk",
        "list_kill", "victim", "lookup_drop", "norcu", "parent", "discard", "parallel", "ialias",
        "parallel_loop", "discard_put"]
SBL = ["walk_collect", "lru", "lru_two", "walk_kill", "list_kill", "prune", "kill_race", "discard_put"]

# name: (layout, constants that differ, invariants, properties, expectation, the invariant that fails)
# a dput() for a reference that nobody holds (xput), and who it meets (not
# shared: ../../atomic-count/tla/gen-cfgs.py has its own, with the freezers)
IMB = {
    "xput_lru":     (["xput", "shrink"], ["cached", "cold"]),
    "xput_walk":    (["xput", "walk"], ["cached"]),
    "xput_lookup":  (["xput", "lookup"], ["cached"]),
    "xput_walk_kill": (["xput", "walk", "collect"], ["cached", "cold"]),
    "xput_dead":    (["xput", "put"], ["nocache"]),
    "xput_put":     (["xput", "put"], ["cached"]),
    "put2_lru":     (["put2", "shrink"], ["cached"]),
}
CONFIGS = {}

def add(name, layout, over, invs, props=(), expect="pass"):
    kinds, inits, *pool = {**LAYOUTS, **OFF_LAYOUTS, **MIXES, **IMB}[layout]
    CONFIGS[name] = (kinds, inits, pool[0] if pool else [], dict(over), list(invs), list(props), expect)

for l in LAYOUTS:
    add(f"fixed_{l}", l, {}, SAFETY)
for l in MIXES:
    add(l, l, {}, SAFETY)
for l in LIVE:
    add(f"live_{l}", l, {}, [], ["Terminates"])
# the lookup has priority over whoever kills the dentry: it wakes up at any
# time and from then on the others only run while it waits for a lock
PRIO = {"PRIO": '"T1"'}
for l in ("parallel_loop", "parallel_loop_lru"):
    add(f"prio_{l}", l, PRIO, [], ["Terminates"])
# a fully ordered get and put, which the lockref never had
FULL = {"GET_ORDER": '"full"', "PUT_ORDER": '"full"'}
for l in ("lru", "lru_two", "walk_collect", "kill_race", "delete", "afs", "mix2", "mix3"):
    add(f"full_{l}", l, FULL, SAFETY)
for l in SBL:
    add(f"sb_{l}", l, {"SB": "TRUE"}, SAFETY)
for l in ("mix2", "mix3"):
    add(f"sb_{l}", l, {"SB": "TRUE"}, SAFETY)
add("fixed_pinned", "kill_race", {"BaseRefs": 1}, SAFETY)
add("fixed_negpolicy", "delete_lookup", {"NEG_POLICY": "TRUE"}, SAFETY)

def no(name, layout, over, inv, expect="violation"):
    add(name, layout, over, [inv] if expect == "violation" else SAFETY, (), expect)

OFF = lambda f: {f: "FALSE"}

# the count taken and dropped without a look at ->d_lock: what the four
# places lose that look at the count and then act on it
no("no_lockref_kill", "walk_kill", OFF("FIX_LOCKREF"), "NoRefOnDead")
no("no_lockref_kill_stash", "stash_kill", OFF("FIX_LOCKREF"), "NoRefOnDead")
no("no_lockref_delete", "delete", OFF("FIX_LOCKREF"), "SoleUser")
no("no_lockref_delete_positive", "delete", OFF("FIX_LOCKREF"), "PositiveStays")
no("no_lockref_afs", "afs", OFF("FIX_LOCKREF"), "SoleUser")
no("no_lockref_lru", "lru", OFF("FIX_LOCKREF"), "NotLost")
no("no_lockref_lru_walk", "lru_walk", OFF("FIX_LOCKREF"), "NotLost")
no("no_kill_recheck", "alias_dance", OFF("FIX_KILL_RECHECK"), "NoRefOnDead")
no("no_kill_recheck_ialias", "ialias", OFF("FIX_KILL_RECHECK"), "NoRefOnDead")
no("no_kill_recheck_stash", "alias_stash", OFF("FIX_KILL_RECHECK"), "NoRefOnDead")
no("no_norcu_alias", "norcu", {"NORCU_ALIAS": '"plain"'}, "NoUAF")
# d_delete() of a DCACHE_NORCU dentry that others hold: nothing here minds,
# whoever drops a reference keeps it until it has ->d_lock
no("no_norcu_callers", "norcu_delete", OFF("FIX_NORCU_CALLERS"), None, "pass")
# afs_unlink() where a plain dget() under ->i_lock finds the dentry:
# lockref_get() waits for ->d_lock
no("no_ilock_callers", "ialias_afs", OFF("FIX_ILOCK_CALLERS"), None, "pass")
no("no_free_list", "list_kill", OFF("FIX_FREE_LIST"), "NoUAF")
no("no_free_list_warn", "list_kill", OFF("FIX_FREE_LIST"), "NoWarn")
no("no_lookup_hashed", "lookup_kill", OFF("FIX_LOOKUP_HASHED"), "NoRefOnDead")
no("no_lookup_hashed_drop", "lookup_drop", OFF("FIX_LOOKUP_HASHED"), "NoRefOnDead")
no("no_retain_lru", "retain", OFF("FIX_RETAIN_LRU"), "NotLost")
no("no_walk_seq", "delete", OFF("FIX_WALK_SEQ"), "PositiveStays")
# the two places that keep a dentry they have no reference to across a
# change of locks
no("no_kill_bridge", "alias_dance", OFF("FIX_KILL_BRIDGE"), "NoUAF")
no("no_victim_rcu", "victim", OFF("FIX_VICTIM_RCU"), "NoUAF")
# the relaxed decrement without the smp_rmb() of retain_dentry(): the look
# at ->d_flags comes before the decrement that reads the count after
# somebody took the dentry off its list
no("no_put_rmb", "lru", {"PUT_ORDER": '"none"'}, "NotLost")
no("no_put_rmb_list", "walk_collect", {"PUT_ORDER": '"none"'}, "NotLost")
# the relaxed get without the smp_rmb() of read_seqcount_retry(): the second
# look at ->d_seq comes before the get that reads the count after d_delete()
# or afs_unlink() acted as the only user
no("no_get_rmb", "delete", {"GET_ORDER": '"none"'}, "PositiveStays")
no("no_get_rmb_afs", "afs", {"GET_ORDER": '"none"'}, "WalkSees")
no("no_get_rmb_parallel", "parallel_del", {"GET_ORDER": '"none"'}, "PositiveStays")
no("no_put_guard", "walk_kill", OFF("FIX_PUT_GUARD"), "NoUAF")

# the count wraps: with 3 bits the fourth reference makes it negative, the
# sixth makes it the dead value and the eighth brings it back to zero, where
# the LRU walk kills the dentry with all eight held
no("wrap_count", "many", {"BITS": 3}, "Ledger")
no("wrap_dead", "many", {"BITS": 3}, "NoRefOnDead")
no("wrap_kill", "many", {"BITS": 3}, "KillOnce")

# witnesses: every case the green runs claim to cover is reached
WITNESSES = {
    "witness_get_dead":       ("walk_kill", "NoGetDead"),
    "witness_norcu_refused":  ("norcu", "NoNorcuRefused"),
    "witness_put_locked":     ("lru", "NoPutLocked"),
    "witness_retain_lockless": ("lru", "NoRetainLockless"),
    "witness_retain_add":     ("retain", "NoRetainAdd"),
    "witness_dance":          ("alias_dance", "NoDance"),
    "witness_kill_refused":   ("lru_walk", "NoKillRefused"),
    "witness_recheck_busy":   ("alias_dance", "NoRecheckBusy"),
    "witness_kill":           ("walk_kill", "NoKill"),
    "witness_kill_listed":    ("list_kill", "NoKillListed"),
    "witness_free_by_owner":  ("list_kill", "NoFreeByOwner"),
    "witness_walk_ok":        ("delete", "NoWalkOk"),
    "witness_walk_retry":     ("delete", "NoWalkRetry"),
    "witness_delete_sole":    ("delete", "NoDeleteSole"),
    "witness_delete_busy":    ("delete", "NoDeleteBusy"),
    "witness_afs_sole":       ("afs", "NoAfsSole"),
    "witness_afs_busy":       ("afs", "NoAfsBusy"),
    "witness_lru_isolate":    ("lru", "NoLruIsolate"),
    "witness_lru_rotate":     ("lru_walk", "NoLruRotate"),
    "witness_lru_move":       ("lru_walk", "NoLruMove"),
    "witness_collect_move":   ("walk_kill", "NoCollectMove"),
    "witness_collect_victim": ("victim", "NoCollectVictim"),
    "witness_wait_dying":     ("victim", "NoWaitDying"),
    "witness_prune_move":     ("prune", "NoPruneMove"),
    "witness_parallel_again": ("parallel_del", "NoParallelAgain"),
    "witness_hash_fail":      ("parallel", "NoHashFail"),
    "witness_put_early":      ("lru", "NoPutEarly"),
    "witness_get_early":      ("delete", "NoGetEarly"),
    "witness_ialias_idle":    ("ialias", "NoIAliasIdle"),
    "witness_freed":          ("walk_kill", "NoFreed"),
}
for name, (l, inv) in WITNESSES.items():
    add(name, l, {"TRACK_HIST": "TRUE"}, [inv], (), "violation")

# ---- a dput() for a reference that nobody holds ----
# lockref_put_return() refuses a count that isn't above zero, and
# fast_dput() then takes ->d_lock, warns and leaves the count alone.  So
# the count is never off.  What is left is the time between the cmpxchg
# that was refused and the lock: a reference that another task takes then is
# dropped without a warning, as if the dput() had been his
IMBCOUNT = ["TypeOK", "ModelOK", "NoUAF", "NoRefOnDead", "KillOnce", "FailUnhashed", "RetainAlive",
            "DeadFreed", "FreedDead", "ImbWarned", "ImbRestored", "HeldCounted", "NoBalancedWarn"]
IMBLISTS = ["NotLost", "Reaped", "ListsEmpty"]
AT = lambda a: {"XPUT_AT": f'"{a}"'}
add("imb_lru", "xput_lru", AT("idle"), IMBCOUNT + IMBLISTS)
add("imb_lru_twice", "put2_lru", AT("idle"), IMBCOUNT + IMBLISTS)
add("imb_dead", "xput_dead", AT("dead"), IMBCOUNT + IMBLISTS)
no("imb_c_walk", "xput_walk", AT("idle"), "HeldCounted")
no("imb_c_lookup", "xput_lookup", AT("idle"), "HeldCounted")
no("imb_c_kill", "xput_walk_kill", AT("idle"), "NoRefOnDead")
no("imb_d_walk", "xput_walk", AT("idle"), "NoBalancedWarn")
add("imb_d_count", "xput_walk", AT("idle"), ["ImbRestored", "ImbWarned"])
no("imb_theft", "xput_put", {"THEFT": "TRUE"}, "HeldCounted")

DEFAULTS = {"Kinds": "{}", "BITS": 6, "BaseRefs": 0, "NEG_POLICY": "FALSE",
            "NORCU_ALIAS": '"locked"', **{f: "TRUE" for f in FIXES}, "GET_ORDER": '"rmb"', "PUT_ORDER": '"rmb"',
            "XPUT_AT": '"any"', "THEFT": "FALSE", "PRIO": '"none"', "SB": "FALSE",
            "TRACK_HIST": "FALSE"}

def tla_set(xs):
    return "{" + ", ".join('"%s"' % x for x in xs) + "}"

here = pathlib.Path(__file__).resolve().parent
for old in here.glob("*.cfg"):
    old.unlink()
for name, (kinds, inits, pool, over, invs, props, expect) in CONFIGS.items():
    c = dict(DEFAULTS)
    c["Kinds"] = tla_set(pool)
    c.update(over)
    lines = [f"\\* generated by gen-cfgs.py: {SPEC}, expected: {expect}"]
    if expect == "violation":
        lines.append(f"\\* violated: {(invs or props)[0]}")
    spec = "PrioSpec" if c["PRIO"] != '"none"' else "FairSpec" if props else "Spec"
    lines += [f"SPECIFICATION {spec}", "CONSTANTS"]
    for i in range(6):
        lines.append(f'  K{i + 1} = "{kinds[i] if i < len(kinds) else "none"}"')
    lines.append(f"  START = {tla_set(inits)}")
    for k, v in c.items():
        lines.append(f"  {k} = {v}")
    if invs:
        lines.append("INVARIANTS")
        lines += [f"  {i}" for i in invs]
    if props:
        lines.append("PROPERTIES")
        lines += [f"  {p}" for p in props]
    (here / f"{name}.cfg").write_text("\n".join(lines) + "\n")
print(f"{len(CONFIGS)} configurations written")
