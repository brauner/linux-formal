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
         "FIX_ILOCK_CALLERS", "FIX_DISCARD_CLEAN"]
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

# name: (layout, constants that differ, invariants, properties, expectation, the invariant that fails)
CONFIGS = {}

def add(name, layout, over, invs, props=(), expect="pass"):
    kinds, inits, *pool = {**LAYOUTS, **OFF_LAYOUTS, **MIXES}[layout]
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

DEFAULTS = {"Kinds": "{}", "BITS": 6, "BaseRefs": 0, "NEG_POLICY": "FALSE", "GET": '"xadd"',
            "KILL": '"freeze"', "NORCU_ALIAS": '"nonzero"', "NO_UNFREEZE": '"none"', "DISCARD": '"release"',
            **{f: "TRUE" for f in FIXES}, "GET_ORDER": '"rmb"', "PUT_ORDER": '"rmb"', "PUT_WAIT": '"last"',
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
    for i in range(4):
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
