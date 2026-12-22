#!/usr/bin/env python3
"""Generate the TLC configurations of DentryAtomic.tla: the green runs with
every protection on (fixed_*: the unconditional increment of the series,
cas_*: the cmpxchg loop of an earlier version of it), every mix of two,
three and four kinds of tasks (mix*), termination under weak fairness
(live_*) and for a lookup with priority (prio_*), a store buffer for
->d_flags (sb_*), one run per protection with it off (no_*), the width of
the count (limit, zone_*, small_*) and the witnesses that the interesting
cases are reached at all.

The layouts and the property names are the same as in
../../lockref-count/tla/."""
import pathlib

SPEC = "DentryAtomic"
FIXES = ["FIX_KILL_RECHECK", "FIX_FREEZE_DEAD", "FIX_UNLINK_DEAD", "FIX_LRU_FREEZE",
         "FIX_DELETE_FREEZE", "FIX_AFS_FREEZE", "FIX_GET_FROZEN", "FIX_SLOW_LOCK", "FIX_SLOW_DEAD",
         "FIX_DEAD_RESET", "FIX_PUT_FROZEN", "FIX_PUT_IDLE", "FIX_UNFREEZE_ATOMIC",
         "FIX_FREE_LIST", "FIX_LOOKUP_HASHED", "FIX_RETAIN_LRU", "FIX_WALK_SEQ",
         "FIX_KILL_BRIDGE", "FIX_VICTIM_RCU", "FIX_PUT_GUARD", "FIX_PUT_BRIDGE", "FIX_NORCU_CALLERS",
         "FIX_ILOCK_CALLERS", "FIX_DISCARD_CLEAN", "FIX_AFSMV_FREEZE", "FIX_NFS_FREEZE",
         "FIX_OVL_FREEZE", "FIX_CIFS_FREEZE", "FIX_FUSE_FREEZE"]
SAFETY = ["TypeOK", "ModelOK", "NoUAF", "NoRefOnDead", "KillOnce", "Ledger", "SoleUser",
          "PositiveStays", "WalkSees", "AliasGet", "FailUnhashed", "RetainAlive", "NotLost", "Reaped",
          "ListsEmpty",
          "DeadFreed",
          "FreedDead", "NoWarn", "FreezeHeld"]

# name: (kinds of the tasks, initial states); shared with ../../lockref-count/tla/gen-cfgs.py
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

# what only this model has (not shared): the other callers of d_lock_frozen()
# as tasks, the lookups that wait for their flag, a dput() for a reference
# that nobody holds, and scenes of five and six tasks
XLAYOUTS = {
    # afs_rename() of its target against a walk, and with another holder
    "afsmv":        (["walk", "afsmv"], ["cached"]),
    "afsmv_put":    (["put", "afsmv", "walk"], ["cached"]),
    # nfs_unlink() and nfs_rename() against a lookup that revalidates: one
    # that leaves RCU mode, one that comes through __d_lookup()
    "nfsul":        (["reval", "nfsul"], ["cached"]),
    "nfsul_look":   (["lreval", "nfsul"], ["cached"]),
    "nfsul_put":    (["put", "nfsul", "reval"], ["cached"]),
    "nfsmv":        (["reval", "nfsmv"], ["cached"]),
    # ovl_lookup_positive_unlocked() of a negative dentry against a walk,
    # and against another one of its kind
    "ovl":          (["ovl", "walk"], ["negative"]),
    "ovl_two":      (["ovl", "ovl", "walk"], ["negative"]),
    # __cifs_unlink() against the same lookups
    "cifs":         (["reval", "cifs"], ["cached"]),
    "cifs_look":    (["lreval", "cifs"], ["cached"]),
    "cifs_put":     (["put", "cifs", "reval"], ["cached"]),
    # fuse_dentry_tree_work() against the last dput(), against a walk,
    # against a holder and a walk whose get waits, against a kill, and
    # against the LRU walk, the other freezer that holds no reference
    "fuse_put":     (["put", "fuse"], ["fuse"]),
    "fuse_walk":    (["walk", "fuse"], ["fuse", "fusecold"]),
    "fuse_two":     (["put", "walk", "fuse"], ["fuse"]),
    "fuse_kill":    (["fuse", "collect", "walk"], ["fuse", "fusecold"]),
    "fuse_lru":     (["fuse", "shrink", "walk"], ["fusecold"]),
    # five: two freezers that hold no reference, a get that waits, two holders
    "five_freezers": (["shrink", "collect", "walk", "put", "put"], ["cached", "cold"]),
    # five: d_delete(), the LRU walk, a walk and two holders
    "five_delete":  (["del", "shrink", "walk", "put", "put"], ["cached"]),
    # five: fuse's work, the LRU walk, a walk and two holders
    "five_fuse":    (["fuse", "shrink", "walk", "put", "put"], ["fuse", "fusecold"]),
    # six: the first of the five with a second walk
    "six_freezers": (["shrink", "collect", "walk", "walk", "put", "put"], ["cached"]),
}
XALL = ["afsmv", "nfsul", "nfsmv", "ovl", "cifs", "fuse", "reval", "lreval"]
XSTARTS = STARTS + ["fuse", "fusecold"]
XMIXES = {
    # every mix of two of all kinds, and of three with one of the new kinds
    "mixc2":        (["any", "any"], XSTARTS, ALL + XALL),
    **{f"mixc3_{k}": ([k, "any", "any"], XSTARTS, ALL + XALL) for k in XALL},
    # five of four kinds
    "mix5":         (["any", "any", "any", "any", "any"], ["cached", "cold"], ["walk", "put", "shrink", "collect"]),
}
# four gets and a kill: with six bits the dead zone has room for three gets
# that find the count dead, as the real one has for 2^60
WIDE = {"five_gets": (["walk", "walk", "walk", "walk", "collect"], ["cold"])}
# a dput() for a reference that nobody holds (xput), or a second dput() of
# a holder (put2), and who it meets
IMB = {
    "xput_fuse":    (["xput", "fuse"], ["fuse"]),
    "put2_lru":     (["put2", "shrink"], ["cached"]),
    "xput_fuse_lookup": (["xput", "fuse", "lookup"], ["fuse"]),
    "xput_fuse_walk": (["xput", "fuse", "walk"], ["fuse"]),
    "xput_walk":    (["xput", "walk"], ["cached"]),
    "xput_lookup":  (["xput", "lookup"], ["cached"]),
    "xput_walk_kill": (["xput", "walk", "collect"], ["cached", "cold"]),
    "xput_lookup_kill": (["xput", "lookup", "collect"], ["cached"]),
    "xput_dead":    (["xput", "put"], ["nocache"]),
    "xput_put":     (["xput", "put"], ["cached"]),
    "xmix2":        (["xput", "any"], XSTARTS, ALL + XALL),
}

# name: (layout, constants that differ, invariants, properties, expectation, the invariant that fails)
CONFIGS = {}

def add(name, layout, over, invs, props=(), expect="pass"):
    kinds, inits, *pool = {**LAYOUTS, **OFF_LAYOUTS, **MIXES, **XLAYOUTS, **XMIXES, **IMB, **WIDE}[layout]
    CONFIGS[name] = (kinds, inits, pool[0] if pool else [], dict(over), list(invs), list(props), expect)

for l in LAYOUTS:
    add(f"fixed_{l}", l, {}, SAFETY)
    add(f"cas_{l}", l, {"GET": '"cas"'}, SAFETY)
for l in MIXES:
    add(l, l, {}, SAFETY)
    if l != "mix4":
        add(f"cas_{l}", l, {"GET": '"cas"'}, SAFETY)
for l in LIVE:
    add(f"live_{l}", l, {}, [], ["Terminates"])
# the lookup has priority over whoever kills the dentry: it wakes up at any
# time and from then on the others only run while it waits for a lock
PRIO = {"PRIO": '"T1"'}
for l in ("parallel_loop", "parallel_loop_lru"):
    add(f"prio_{l}", l, PRIO, [], ["Terminates"])
# the fully ordered get and put that the series had at first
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
CAS = {"GET": '"cas"'}

# lock_for_kill() without the freeze: a look at the count and a store, and
# the kill as a cmpxchg from zero, which sequential consistency can't tell
# from the freeze (../litmus/DREF-A1c is where that one fails)
no("no_kill_freeze_look", "walk_kill", {"KILL": '"look"'}, "NoRefOnDead")
no("no_kill_freeze_look_stash", "stash_kill", {"KILL": '"look"'}, "NoRefOnDead")
no("no_kill_freeze_look_cas", "walk_kill", {"KILL": '"look"', **CAS}, "NoRefOnDead")
# (with a fully ordered decrement in fast_dput(); with the release one and
# its smp_rmb() the cmpxchg loses a dentry without any store buffer,
# no_kill_freeze_cas_release)
no("no_kill_freeze_cas", "kill_race", {"KILL": '"cas"', **FULL}, None, "pass")
no("no_kill_freeze_cas_lru", "lru_two", {"KILL": '"cas"', **FULL}, None, "pass")
no("no_kill_freeze_cas_mix3", "mix3", {"KILL": '"cas"', **FULL}, None, "pass")
no("no_kill_freeze_cas_release", "walk_collect", {"KILL": '"cas"'}, "NotLost")
no("no_kill_freeze_look_release", "walk_collect", {"KILL": '"look"'}, "NotLost")
# with a store buffer for ->d_flags the cmpxchg and the look both lose a
# dentry: the last dput() still reads the flags that d_shrink_del() cleared
no("sb_no_kill_freeze_cas", "walk_collect", {"KILL": '"cas"', "SB": "TRUE", **FULL}, "NotLost")
no("sb_no_kill_freeze_look", "walk_collect", {"KILL": '"look"', "SB": "TRUE", **FULL}, "NotLost")
no("no_kill_freeze_cas_collect", "walk_collect", {"KILL": '"cas"', **FULL}, None, "pass")
no("no_kill_recheck", "alias_dance", OFF("FIX_KILL_RECHECK"), "NoRefOnDead")
no("no_kill_recheck_ialias", "ialias", OFF("FIX_KILL_RECHECK"), "NoRefOnDead")
no("no_kill_recheck_stash", "alias_stash", OFF("FIX_KILL_RECHECK"), "NoRefOnDead")
no("no_freeze_dead", "list_kill", OFF("FIX_FREEZE_DEAD"), "Ledger")
no("no_unlink_dead", "walk_kill", OFF("FIX_UNLINK_DEAD"), "Ledger")
no("no_lru_freeze", "lru", OFF("FIX_LRU_FREEZE"), "NotLost")
no("no_lru_freeze_walk", "lru_walk", OFF("FIX_LRU_FREEZE"), "NotLost")
no("no_delete_freeze", "delete", OFF("FIX_DELETE_FREEZE"), "SoleUser")
no("no_delete_freeze_positive", "delete", OFF("FIX_DELETE_FREEZE"), "PositiveStays")
no("no_delete_freeze_cas", "delete", {**OFF("FIX_DELETE_FREEZE"), **CAS}, "SoleUser")
no("no_afs_freeze", "afs", OFF("FIX_AFS_FREEZE"), "SoleUser")
no("no_afs_freeze_cas", "afs", {**OFF("FIX_AFS_FREEZE"), **CAS}, "SoleUser")
no("no_get_frozen", "delete", OFF("FIX_GET_FROZEN"), "SoleUser")
no("no_get_frozen_afs", "afs", OFF("FIX_GET_FROZEN"), "SoleUser")
no("no_get_frozen_cas", "delete", {**OFF("FIX_GET_FROZEN"), **CAS}, "SoleUser")
# the slowpath as it was before it took ->d_lock for a dead count
no("no_slow_lock", "parallel", OFF("FIX_SLOW_LOCK"), "FailUnhashed")
no("no_slow_lock_cas", "parallel", {**OFF("FIX_SLOW_LOCK"), **CAS}, "FailUnhashed")
no("no_slow_lock_walk", "walk_kill", OFF("FIX_SLOW_LOCK"), "FailUnhashed")
# with priority the lookup never ends: it goes around while the killer,
# which holds ->d_lock and has yet to unhash the dentry, doesn't get to run
add("no_slow_lock_prio", "parallel_loop", {**PRIO, **OFF("FIX_SLOW_LOCK")}, [], ["Terminates"], "violation")
add("no_slow_lock_prio_cas", "parallel_loop", {**PRIO, **OFF("FIX_SLOW_LOCK"), **CAS}, [], ["Terminates"],
    "violation")
# and that is all it breaks: everything else holds in every mix of three
add("no_slow_lock_mix3", "mix3", OFF("FIX_SLOW_LOCK"), [i for i in SAFETY if i != "FailUnhashed"])
no("no_slow_dead", "walk_kill", OFF("FIX_SLOW_DEAD"), "NoRefOnDead")
no("no_slow_dead_cas", "kill_race", {**OFF("FIX_SLOW_DEAD"), **CAS}, "NoRefOnDead")
# two increments get a dead count of five bits out of the dead ones: one
# task that comes too late twice does that if nothing puts the count back
add("small_parent_twice", "parent_twice", {"BITS": 5}, SAFETY)
no("no_dead_reset", "parent_twice", {**OFF("FIX_DEAD_RESET"), "BITS": 5}, "NoWarn")
no("no_put_frozen", "lru", OFF("FIX_PUT_FROZEN"), "NotLost")
# a put that is done whatever its decrement left in a frozen count: nobody
# looks at the dentry again after the last reference went, neither against
# dentry_lru_isolate() nor against a lock_for_kill() that found it busy
NEVER = {"PUT_WAIT": '"never"'}
no("no_put_wait", "lru", NEVER, "NotLost")
no("no_put_wait_kill", "walk_kill", NEVER, "NotLost")
# fast_dput_slowpath() as the first version of the series had it: every
# put that finds the count frozen goes for ->d_lock, also when references
# are left
WAIT = {"PUT_WAIT": '"always"'}
no("no_put_shortcut", "lru_two", WAIT, None, "pass")
no("no_put_shortcut_mix3", "mix3", WAIT, None, "pass")
no("no_put_idle", "kill_race", OFF("FIX_PUT_IDLE"), "RetainAlive")
no("no_put_idle_list", "list_kill", OFF("FIX_PUT_IDLE"), "RetainAlive")
no("no_unfreeze_kill_busy", "lru_walk", {"NO_UNFREEZE": '"kill_busy"'}, "FreezeHeld")
no("no_unfreeze_kill_dance", "alias_dance", {"NO_UNFREEZE": '"kill_dance"'}, "FreezeHeld")
no("no_unfreeze_lru", "lru", {"NO_UNFREEZE": '"lru"'}, "FreezeHeld")
no("no_unfreeze_delete", "delete", {"NO_UNFREEZE": '"delete"'}, "FreezeHeld")
no("no_unfreeze_delete_busy", "delete_hold", {"NO_UNFREEZE": '"delete_busy"'}, "FreezeHeld")
no("no_unfreeze_afs", "afs", {"NO_UNFREEZE": '"afs"'}, "FreezeHeld")
no("no_unfreeze_afs_busy", "afs_put", {"NO_UNFREEZE": '"afs_busy"'}, "FreezeHeld")
no("no_unfreeze_atomic", "delete_hold", OFF("FIX_UNFREEZE_ATOMIC"), "Ledger")
no("no_unfreeze_atomic_lru", "lru_two", OFF("FIX_UNFREEZE_ATOMIC"), "Ledger")
no("no_unfreeze_atomic_get", "delete", OFF("FIX_UNFREEZE_ATOMIC"), "Ledger")
no("no_norcu_alias_dlock", "norcu", {"NORCU_ALIAS": '"dlock"'}, "NoUAF")
no("no_norcu_alias_plain", "norcu", {"NORCU_ALIAS": '"plain"'}, "NoUAF")
# d_count_freeze() of a dentry that is freed without an RCU delay and that
# others hold.  Whoever drops a reference meanwhile leaves the one of
# d_delete()'s caller in the count and is done so nothing breaks.  With
# the put of the first version it goes for ->d_lock without a reference
no("no_norcu_callers", "norcu_delete", OFF("FIX_NORCU_CALLERS"), None, "pass")
no("no_put_shortcut_norcu", "norcu_delete", {**OFF("FIX_NORCU_CALLERS"), **WAIT}, "NoUAF")
# a freeze without ->i_lock doesn't stop a plain dget() under ->i_lock
no("no_ilock_callers", "ialias_afs", OFF("FIX_ILOCK_CALLERS"), "SoleUser")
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
# the decrement without the smp_rmb() of retain_dentry(): the look at
# ->d_flags comes before the decrement that reads the count after somebody
# took the dentry off its list
no("no_put_rmb", "lru", {"PUT_ORDER": '"none"'}, "NotLost")
no("no_put_rmb_list", "walk_collect", {"PUT_ORDER": '"none"'}, "NotLost")
# the relaxed get without the smp_rmb() of read_seqcount_retry(): the second
# look at ->d_seq comes before the get that reads the count after d_delete()
# or afs_unlink() acted as the only user
no("no_get_rmb", "delete", {"GET_ORDER": '"none"'}, "PositiveStays")
no("no_get_rmb_afs", "afs", {"GET_ORDER": '"none"'}, "WalkSees")
no("no_get_rmb_parallel", "parallel_del", {"GET_ORDER": '"none"'}, "PositiveStays")
no("no_get_rmb_cas", "delete", {"GET_ORDER": '"none"', **CAS}, "PositiveStays")
# an _acquire get in place of the smp_rmb(): the read of the increment is
# ordered, the plain second look of the slowpath isn't
no("no_get_rmb_acquire", "delete", {"GET_ORDER": '"acquire"'}, "PositiveStays")
no("no_put_guard", "walk_kill", OFF("FIX_PUT_GUARD"), "NoUAF")
no("no_put_bridge", "walk_kill", OFF("FIX_PUT_BRIDGE"), "NoUAF")

# d_make_discardable() as it was before it left a busy dentry alone: it
# always went on to finish_dput(), and lock_for_kill() froze the count to
# find out that somebody else holds a reference
no("no_discard_shortcut", "discard_put", {"DISCARD": '"always"'}, None, "pass")
no("no_discard_shortcut_mix3", "mix3", {"DISCARD": '"always"'}, None, "pass")
# a look at the count in place of what the decrement returned.  Behind the
# decrement it is as good: what it reads is the decrement or something
# later, and d_del_child() does the same for the parent.  In front of the
# decrement it isn't: the other reference goes in between and nobody looks
# at the dentry again
no("no_discard_result", "discard_put", {"DISCARD": '"look"'}, None, "pass")
no("no_discard_result_mix3", "mix3", {"DISCARD": '"look"'}, None, "pass")
no("no_discard_rmw", "discard_put", {"DISCARD": '"before"'}, "NotLost")
# a store to ->d_flags that the lockless retain_dentry() reads, in front of
# the decrement: the release decrement orders it before itself, and so do
# a fully ordered decrement and the freeze of the form before.  Nothing
# orders it before a relaxed decrement, so with a store buffer the last
# dput() of somebody else still reads the old flags
no("no_discard_clean", "discard_put", OFF("FIX_DISCARD_CLEAN"), None, "pass")
no("sb_no_discard_clean", "discard_put", {**OFF("FIX_DISCARD_CLEAN"), "SB": "TRUE"}, None, "pass")
no("sb_no_discard_clean_relaxed", "discard_put",
   {**OFF("FIX_DISCARD_CLEAN"), "SB": "TRUE", "DISCARD": '"relaxed"'}, "NotLost")
no("sb_no_discard_clean_full", "discard_put", {**OFF("FIX_DISCARD_CLEAN"), "SB": "TRUE", "DISCARD": '"full"'},
   None, "pass")
no("sb_no_discard_clean_always", "discard_put",
   {**OFF("FIX_DISCARD_CLEAN"), "SB": "TRUE", "DISCARD": '"always"'}, None, "pass")

# the width of the count: with 5 bits a frozen count of eight references
# reads as dead; with 4 bits three walks that come too late walk a dead
# count up to zero before the first of them stores D_COUNT_DEAD again
no("limit", "many", {"BITS": 5}, "NoRefOnDead")
no("zone_escape", "late", {"BITS": 4}, "Ledger")
no("zone_escape_cas", "late", {"BITS": 4, **CAS}, None, "pass")

# witnesses: every case the green runs claim to cover is reached
WITNESSES = {
    "witness_get_pending":    ("delete", "NoGetPending"),
    "witness_get_dead":       ("walk_kill", "NoGetDead"),
    "witness_get_unfrozen":   ("delete", "NoGetUnfrozen"),
    "witness_get_waited":     ("delete", "NoGetWaited"),
    "witness_norcu_refused":  ("norcu", "NoNorcuRefused"),
    "witness_put_frozen":     ("lru", "NoPutFrozen"),
    # a put that leaves a reference in a frozen count and is done, by who
    # froze the count
    "witness_put_left_kill":  ("late", "NoPutLeftKill"),
    "witness_put_left_lru":   ("lru_two", "NoPutLeftLru"),
    "witness_put_left_delete": ("delete_hold", "NoPutLeftDelete"),
    "witness_put_left_afs":   ("afs_put", "NoPutLeftAfs"),
    # ... and one that leaves nothing in it but an increment that waits;
    # that increment is the only reference once the count is unfrozen, and
    # its dput() puts the dentry back on the LRU or kills it
    "witness_put_pend_kill":  ("late", "NoPutPendKill"),
    "witness_put_pend_lru":   ("parallel_lru", "NoPutPendLru"),
    "witness_pend_ref":       ("parallel_lru", "NoPendRef"),
    "witness_pend_add":       ("parallel_lru", "NoPendAdd"),
    "witness_pend_kill":      ("late", "NoPendKill"),
    "witness_retain_lockless": ("lru", "NoRetainLockless"),
    "witness_retain_add":     ("retain", "NoRetainAdd"),
    "witness_dance":          ("alias_dance", "NoDance"),
    "witness_kill_refused":   ("lru_walk", "NoKillRefused"),
    "witness_recheck_busy":   ("alias_dance", "NoRecheckBusy"),
    "witness_kill":           ("walk_kill", "NoKill"),
    "witness_kill_pending":   ("walk_kill", "NoKillPending"),
    "witness_kill_listed":    ("list_kill", "NoKillListed"),
    "witness_free_by_owner":  ("list_kill", "NoFreeByOwner"),
    "witness_walk_ok":        ("delete", "NoWalkOk"),
    "witness_walk_retry":     ("delete", "NoWalkRetry"),
    "witness_delete_sole":    ("delete", "NoDeleteSole"),
    "witness_delete_busy":    ("delete", "NoDeleteBusy"),
    "witness_afs_sole":       ("afs", "NoAfsSole"),
    "witness_afs_busy":       ("afs", "NoAfsBusy"),
    "witness_lru_isolate":    ("lru", "NoLruIsolate"),
    "witness_lru_went_idle":  ("lru", "NoLruWentIdle"),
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
    "witness_ialias_frozen":  ("ialias", "NoIAliasFrozen"),
    "witness_freed":          ("walk_kill", "NoFreed"),
    "witness_discard_busy":   ("discard_put", "NoDiscardBusy"),
    "witness_discard_last":   ("discard_put", "NoDiscardLast"),
}
for name, (l, inv) in WITNESSES.items():
    add(name, l, {"TRACK_HIST": "TRUE"}, [inv], (), "violation")
# and what is never reached: the caller of d_delete() or afs_unlink() holds
# a reference so a put under their freeze always leaves one
NEVER_REACHED = {
    "witness_put_pend_delete": ("delete_lookup", "NoPutPendDelete"),
    "witness_put_pend_afs":   ("afs_put", "NoPutPendAfs"),
}
for name, (l, inv) in NEVER_REACHED.items():
    add(name, l, {"TRACK_HIST": "TRUE"}, [inv], (), "pass")

# ---- the other callers of d_lock_frozen() ----
SAFETYX = SAFETY + ["BlockHolds"]
for l in XLAYOUTS:
    add(f"fixed_{l}", l, {}, SAFETYX)
    if not l.startswith(("five_", "six_")):
        add(f"cas_{l}", l, {"GET": '"cas"'}, SAFETYX)
for l in ("afsmv", "nfsul", "nfsul_look", "nfsmv", "ovl", "cifs", "fuse_put", "fuse_walk", "fuse_kill"):
    add(f"live_{l}", l, {}, [], ["Terminates"])
for l in ("fuse_put", "fuse_two"):
    add(f"sb_{l}", l, {"SB": "TRUE"}, SAFETYX)
# a mix of five can have four walks.  Four gets that find the count dead
# take it out of the dead zone if the count has six bits (zone_escape_five:
# the dentry is freed with a count that doesn't say dead), so the mix of
# five has seven
for l in XMIXES:
    add(l, l, {"BITS": 7} if l == "mix5" else {}, SAFETYX)
no("zone_escape_five", "five_gets", {}, "FreedDead")
add("fixed_five_gets", "five_gets", {"BITS": 7}, SAFETYX)
# without the freeze.  afs_rename(), nfs_unlink(), nfs_rename() and
# ovl_lookup_positive_unlocked() look at the count and then change the
# dentry: a get that needs no lock lands in between.  __d_lookup() takes
# ->d_lock for its reference, so the lock alone is enough against it
no("no_afsmv_freeze", "afsmv", OFF("FIX_AFSMV_FREEZE"), "SoleUser")
no("no_nfs_freeze", "nfsul", OFF("FIX_NFS_FREEZE"), "BlockHolds")
no("no_nfs_freeze_rename", "nfsmv", OFF("FIX_NFS_FREEZE"), "BlockHolds")
add("no_nfs_freeze_look", "nfsul_look", OFF("FIX_NFS_FREEZE"), SAFETYX)
no("no_ovl_freeze", "ovl", OFF("FIX_OVL_FREEZE"), "SoleUser")
# __cifs_unlink() stores its flag first and looks at the count afterwards,
# and a lookup reads the flag after it took its reference.  As long as
# every step is seen by everybody at once that is enough without the freeze
# (../litmus/DREF-S2 is where it isn't).  What fails is the look in front
# of the store, with the freeze as well: the flag isn't set yet when the
# count is unfrozen
add("no_cifs_freeze", "cifs", OFF("FIX_CIFS_FREEZE"), SAFETYX)
add("no_cifs_freeze_look", "cifs_look", OFF("FIX_CIFS_FREEZE"), SAFETYX)
no("no_cifs_order", "cifs", {"CIFS_ORDER": '"look"'}, "BlockHolds")
# fuse_dentry_tree_work() stores its flag first as well, but who reads it is
# the last dput(), whose look at ->d_flags isn't ordered after the write of
# its decrement: it can come first as long as nothing else writes the count
# in between.  The freeze is such a write.  Without it the dput() keeps a
# dentry that the work has marked; with fully ordered puts it doesn't; and
# with the freeze the order of the store and the look doesn't matter,
# because a dput() that drops the last reference waits for ->d_lock
no("no_fuse_freeze", "fuse_put", OFF("FIX_FUSE_FREEZE"), "Reaped")
add("full_no_fuse_freeze", "fuse_put", {**FULL, **OFF("FIX_FUSE_FREEZE")}, SAFETYX)
add("no_fuse_order", "fuse_put", {"FUSE_ORDER": '"look"'}, SAFETYX)
no("no_fuse_freeze_order", "fuse_put", {"FUSE_ORDER": '"look"', **FULL, **OFF("FIX_FUSE_FREEZE")}, "Reaped")
# every d_unlock_frozen() of the six
for place, l in (("afsmv", "afsmv"), ("nfs", "nfsul"), ("nfs_busy", "nfsul_put"), ("ovl", "ovl"),
                 ("cifs", "cifs"), ("fuse", "fuse_put")):
    no(f"no_unfreeze_{place}", l, {"NO_UNFREEZE": f'"{place}"'}, "FreezeHeld")
XWITNESSES = {
    "witness_afsmv_sole":     ("afsmv", "NoAfsmvSole"),
    "witness_afsmv_busy":     ("afsmv", "NoAfsmvBusy"),
    "witness_nfs_sole":       ("nfsul", "NoNfsSole"),
    "witness_nfs_busy":       ("nfsul", "NoNfsBusy"),
    "witness_ovl_drop":       ("ovl", "NoOvlDrop"),
    "witness_ovl_busy":       ("ovl_two", "NoOvlBusy"),
    "witness_cifs_sole":      ("cifs", "NoCifsSole"),
    "witness_cifs_busy":      ("cifs", "NoCifsBusy"),
    "witness_fuse_move":      ("fuse_walk", "NoFuseMove"),
    "witness_fuse_busy":      ("fuse_put", "NoFuseBusy"),
    "witness_fuse_dead":      ("fuse_kill", "NoFuseDead"),
    "witness_reval_blocked":  ("nfsul", "NoRevalBlocked"),
}
for name, (l, inv) in XWITNESSES.items():
    add(name, l, {"TRACK_HIST": "TRUE"}, [inv], (), "violation")

# ---- a dput() for a reference that nobody holds ----
# What is asked of it.  IMBCOUNT: what an imbalanced dput() may not do to
# the count and to a task that holds the dentry.  IMBLISTS: an idle dentry is
# still on the LRU or was killed.  Ledger and NoWarn aren't asked: the
# count is off until the decrement is taken back, and a warning is what
# such a dput() gets
IMBCOUNT = ["TypeOK", "ModelOK", "NoUAF", "NoRefOnDead", "KillOnce", "FailUnhashed", "RetainAlive",
            "DeadFreed", "FreedDead", "FreezeHeld", "ImbWarned", "ImbRestored", "HeldCounted",
            "NoBalancedWarn"]
IMBLISTS = ["NotLost", "Reaped", "ListsEmpty"]
AT = lambda a: {"XPUT_AT": f'"{a}"'}
# the code as it is.  (a) the decrement first: the work, or the LRU walk,
# unfreezes a count of -1 and the late increment leaves it frozen at zero
# with nobody holding ->d_lock
no("imb_a_fuse", "xput_fuse", AT("idle"), "FreezeHeld")
no("imb_a_lru", "put2_lru", AT("idle"), "FreezeHeld")
# ... and when the increment comes in time the count is right at the end,
# but the work or the LRU walk has looked at it in between and taken an
# idle dentry for busy: the work leaves it to a last dput() that never
# comes, and the LRU walk takes it off the LRU and nothing puts it back
no("imb_a_fuse_busy", "xput_fuse", AT("idle"), "Reaped")
no("imb_a_lru_busy", "put2_lru", AT("idle"), "NotLost")
# (b) the freeze first: no warning, the count is MAX afterwards, and the
# dget_dlock() of the next __d_lookup() leaves it frozen at zero
no("imb_b_fuse", "xput_fuse", AT("frozen"), "ImbWarned")
no("imb_b_fuse_count", "xput_fuse", AT("frozen"), "ImbRestored")
no("imb_b_lookup", "xput_fuse_lookup", AT("frozen"), "FreezeHeld")
# (c) a get between the decrement and the increment that takes it back
# holds a dentry whose count is zero; with a kill next to it the dentry
# dies under that reference, also under the one of __d_lookup()
no("imb_c_walk", "xput_walk", AT("idle"), "HeldCounted")
no("imb_c_lookup", "xput_lookup", AT("idle"), "HeldCounted")
no("imb_c_kill", "xput_walk_kill", AT("idle"), "NoRefOnDead")
no("imb_c_lookup_kill", "xput_lookup_kill", AT("idle"), "NoRefOnDead")
# (d) the dput() of that get is taken for the imbalanced one, and the count
# ends one too high
no("imb_d_walk", "xput_walk", AT("idle"), "NoBalancedWarn")
no("imb_d_count", "xput_walk", AT("idle"), "ImbRestored")
# a dead count: warned about, taken back, nothing else
add("imb_dead", "xput_dead", AT("dead"), IMBCOUNT + IMBLISTS)
# what nothing can tell from a balanced dput(): it comes while another task
# holds a reference and takes that
no("imb_theft", "xput_put", {"THEFT": "TRUE"}, "HeldCounted")
# the test for a frozen count with something left in it first: nothing is
# warned about
no("imb_slow_order", "xput_fuse", {**AT("idle"), "SLOW_ORDER": '"left"'}, "ImbWarned")
# the decrement as a cmpxchg loop that leaves a count alone that shows no
# reference.  With the warning at once nothing of (a) to (d) is left, and
# the count is never off: Ledger is asked again ...
IMBALL = [i for i in SAFETYX if i != "NoWarn"] + ["ImbWarned", "ImbRestored", "HeldCounted", "NoBalancedWarn"]
COND = {"PUT_COND": '"warn"'}
CELLS = (("a_fuse", "xput_fuse", "idle"), ("a_lru", "put2_lru", "idle"), ("b_fuse", "xput_fuse", "frozen"),
         ("b_lookup", "xput_fuse_lookup", "frozen"), ("b_walk", "xput_fuse_walk", "frozen"),
         ("c_walk", "xput_walk", "idle"), ("c_lookup", "xput_lookup", "idle"), ("c_kill", "xput_walk_kill", "idle"),
         ("c_lookup_kill", "xput_lookup_kill", "idle"), ("dead", "xput_dead", "dead"), ("mix2", "xmix2", "any"))
for nm, l, at in CELLS:
    add(f"imb_cond_{nm}", l, {**AT(at), **COND}, [i for i in IMBALL if nm != "mix2" or i not in IMBLISTS])
# ... but for the dput() that takes a reference that another task holds
no("imb_cond_theft", "xput_put", {**COND, "THEFT": "TRUE"}, "HeldCounted")
# what the base does behind lockref_put_return(): the dput() that was
# refused takes ->d_lock and looks again.  Alone with a freezer it warns ...
LOCK = {"PUT_COND": '"lock"'}
for nm, l, at in CELLS[:3] + CELLS[9:10]:
    add(f"imb_lock_{nm}", l, {**AT(at), **LOCK}, IMBALL)
# ... but a reference that another task took between the refusal and the lock
# is in the count by then, and the dput() takes it without a word: the
# base's own window
no("imb_lock_c_walk", "xput_walk", {**AT("idle"), **LOCK}, "HeldCounted")
no("imb_lock_c_lookup", "xput_lookup", {**AT("idle"), **LOCK}, "HeldCounted")
no("imb_lock_c_kill", "xput_walk_kill", {**AT("idle"), **LOCK}, "NoRefOnDead")
no("imb_lock_d_walk", "xput_walk", {**AT("idle"), **LOCK}, "NoBalancedWarn")
add("imb_lock_d_count", "xput_walk", {**AT("idle"), **LOCK}, ["ImbRestored", "ImbWarned"])
# with balanced dput()s both are the plain decrement: the same states
for v in ("cond", "lock"):
    for l in ("mix2", "mix3"):
        add(f"{l}_{v}", l, COND if v == "cond" else LOCK, SAFETY)

DEFAULTS = {"Kinds": "{}", "BITS": 6, "BaseRefs": 0, "NEG_POLICY": "FALSE", "GET": '"xadd"',
            "KILL": '"freeze"', "NORCU_ALIAS": '"nonzero"', "NO_UNFREEZE": '"none"', "DISCARD": '"release"',
            **{f: "TRUE" for f in FIXES}, "GET_ORDER": '"rmb"', "PUT_ORDER": '"rmb"', "PUT_WAIT": '"last"',
            "SLOW_ORDER": '"warn"', "XPUT_AT": '"any"', "THEFT": "FALSE", "PUT_COND": '"off"',
            "CIFS_ORDER": '"store"', "FUSE_ORDER": '"store"',
            "PRIO": '"none"', "SB": "FALSE",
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
