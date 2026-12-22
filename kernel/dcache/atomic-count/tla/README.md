# The TLA+ model of the atomic count

`DentryAtomic.tla` is one dentry with its count in an atomic_long_t, the
code of fs/dcache.c, include/linux/dcache.h, fs/namei.c, fs/libfs.c,
fs/afs/dir.c and fs/ceph/mds_client.c at 9939985545d4 that takes and
drops references to it, and up to four tasks that run it. `GET` picks
the shape of dget_not_dead(): `"xadd"` is the unconditional increment
that the series has (f8d7e3c77121) and the default, `"cas"` the cmpxchg
loop that an earlier version of that patch had. The series doesn't have
the loop anymore, and it is kept as a variant. Both are relaxed atomics.
The decrements of fast_dput() and d_make_discardable() are release
ones.

Note that 9939985545d4 isn't part of the series as it was sent and will
be folded into the patch that switches to the atomic count so its id
will change.

A step is one access to something that another task can see, or a
stretch under d_lock that nobody can look into. Every atomic operation
on the count is a step of its own, also under d_lock, because the count
changes under whoever holds the lock. What the decrement leaves open is
a step as well: the look of retain_dentry() at d_flags may come before
the decrement, see `PUT_ORDER`. The release orders what comes before the
decrement and not what comes after it, so that step is the same for a
relaxed and a release decrement.

The count is scaled from 64 bits to `BITS` bits with the layout of
include/linux/dcache.h. With `BITS = 6`, the default: `FROZEN`
(`D_COUNT_FROZEN`, the sign bit) is -32, the frozen counts are -32 to
-17, the dead ones -16 to -9 with `DEAD` (`D_COUNT_DEAD`) at -12, and -8
to -1 is what a count shows after a reference was dropped that nobody
held. That is room for 15 references and for three gets at once that
come too late for a dead dentry, which is all that four tasks can do.
The `limit`, `zone_*`, `small_*` and `no_dead_reset` configurations have
fewer bits and reach the limits.

Everything between the two pairs of `shared` markers, the world and the
properties, is the same text as in
[`../../lockref-count/tla/DentryLockref.tla`](../../lockref-count/tla/DentryLockref.tla).
`../../check-shared.sh` checks that, and that the layouts of the two
`gen-cfgs.py` are the same. The tasks, their programs, the initial
states and the steps that aren't on the count are described in
[`../../lockref-count/tla/README.md`](../../lockref-count/tla/README.md).

## The steps on the count

| Steps | Kernel |
|---|---|
| `Get` | dget_not_dead(): atomic_long_add_negative_relaxed(1), a result that isn't negative is the reference; with `"cas"` the loop around atomic_long_try_cmpxchg_relaxed(), which only adds to a count that isn't negative |
| `GetPeek`, `GetPeekS` | the second read of d_seq of a lookup taken first: the smp_rmb() of read_seqcount_retry() orders it after the read half of the get and not after its write half. The look stands in for the read of `Walk2` and `Par2` if nothing wrote the count before the get and the get needed no slowpath (`pk`). `GetPeekS` is the look ahead of the second look of the slowpath, which only `GET_ORDER` `"acquire"` and `"none"` have |
| `GetSlow` | dget_not_dead_slowpath() in front of spin_lock(), `"xadd"` only: a count that isn't negative anymore was unfrozen in the meantime and the increment is the reference |
| `GetLock`, `GetLocked` | spin_lock(); the count with the lock held and the VFS_WARN_ON_ONCE() for a frozen one. `"xadd"`: a dead count is put back to `D_COUNT_DEAD`, a count below zero gets the increment taken back, and the get fails for both. `"cas"`: dget_dlock() for a count that isn't negative |
| `GetOut` | rcu_read_unlock() of a lookup that got no reference |
| `GetNorcu` | dget_alias_ilocked() for DCACHE_NORCU: the cmpxchg loop that only takes a count above zero |
| `Dget`, `IAlias2`, `Lookup3`, `AliasH3` | dget() and dget_dlock(): atomic_long_inc() |
| `PutDec` | fast_dput(): preempt_disable(), atomic_long_dec_return_release(); negative: frozen, or below zero; above zero: done; zero: the last reference. A frozen count is fast_dput_slowpath()'s, which is `PutFrozen`: with no reference left in the count the put was the last one and goes for d_lock, with one left it doesn't look at the dentry again and is done. An increment of dget_not_dead() that waits for d_lock is in the count and counts as one |
| `PutPeek`, `PutDecQ` | the same with the look of retain_dentry() at d_flags taken first: the smp_rmb() orders that look after the read half of the decrement and not after its write half. The look stands in for `PutFlags` if nothing wrote the count before the decrement (`pk`), else `PutFlags` looks again |
| `PutWarn` | fast_dput_slowpath(): the WARN_ON_ONCE() for a count below zero that isn't frozen, and the increment that gives it back |
| `PutFlags`, `PutHashed` | retain_dentry(dentry, false): READ_ONCE() of d_flags, then d_unhashed() and what the flags said |
| `PutLocked`, `PutIdle`, `Retain` | fast_dput_slowpath(): rcu_read_lock(), preempt_enable(), spin_lock(), rcu_read_unlock(); `!d_idle()`; retain_dentry(dentry, true), or on to the kill. d_idle() is `Idle`: no references and not dead, with the frozen bit left out |
| `Kill1`, `KillBusy` | lock_for_kill(): d_count_freeze_if_zero() is atomic_long_fetch_or() of `D_COUNT_FROZEN`; zero: spin_trylock() of i_lock; above zero: d_count_unfreeze() and the unlock; negative: dead already, nothing to unfreeze |
| `Kill3` to `Kill6` | the trylock failed: d_count_unfreeze(), rcu_read_lock(), d_lock dropped, both locks in order, the inode again, and d_count_freeze_if_zero() again |
| `KillDead`, `KillDetach` | dentry_kill(): d_mark_dead() stores `D_COUNT_DEAD`; then `->d_prune()`, d_lru_del(), `__d_drop()` and dentry_unlink_inode(), which turns the dentry negative with `__dentry_unlink_inode()`, drops the locks and has no unfreeze, all in the d_lock hold of `KillDead` |
| `Del2` to `Del5` | d_delete(): d_lock_frozen() is spin_lock() and d_count_freeze(); the only user: `__dentry_unlink_inode()` turns the dentry negative, else `__d_drop()`, both under the frozen count; then d_unlock_frozen(), which is d_count_unfreeze() and the unlock, in d_delete() itself for both, and the unlock of i_lock |
| `Afs1` to `Afs4` | afs_unlink(): d_lock_frozen(); more than one reference: d_unlock_frozen() and the silly rename; else `__d_drop()` and d_unlock_frozen() |
| `Lru2` to `Lru5` | dentry_lru_isolate(): `d_count()`, d_count_freeze(), d_lru_isolate() if the frozen count isn't zero, d_count_unfreeze() |
| `Col2`, `ColMove`, `Col4`, `ColVictim` | select_collect() and select_collect2(): `!d_count()`, and then d_idle() in `__move_to_shrink_list()`, a second look at a count that d_lock doesn't keep still |
| `Col6`, `Prune3` | d_dead() of the victim in shrink_dcache_tree(); d_idle() in the `__move_to_shrink_list()` of d_prune_aliases() |
| `Lput1`, `Lput3` | atomic_long_dec() under d_lock in d_del_child(); `!d_idle(parent)` |
| `Discard1` to `Discard3` | d_make_discardable(): spin_lock(); atomic_long_dec_return_release(); a result that isn't zero is somebody else's reference and the lock is dropped, zero goes on to finish_dput() |
| `Free` | dentry_free(): the warning for a dentry that isn't dead |

`own[t].pend` is an increment of a task that sits on a frozen count and
isn't a reference yet. `Ledger` counts it.

## Switches

| Constant | On | Off |
|---|---|---|
| `GET` | `"xadd"`: the unconditional increment | `"cas"`: the cmpxchg loop |
| `KILL` | `"freeze"`: lock_for_kill() freezes | `"look"`: it reads the count and d_mark_dead() stores: `NoRefOnDead`, `NotLost`. `"cas"`: it reads the count and the kill is cmpxchg(0, `D_COUNT_DEAD`): `NotLost`, with a fully ordered decrement only with `SB` |
| `FIX_KILL_RECHECK` | lock_for_kill() freezes again after it dropped d_lock for i_lock | `NoRefOnDead` |
| `FIX_LRU_FREEZE` | dentry_lru_isolate() freezes before it takes a busy dentry off the LRU | `NotLost` |
| `FIX_DELETE_FREEZE` | d_delete() freezes | `SoleUser`, `PositiveStays` |
| `FIX_AFS_FREEZE` | afs_unlink() freezes | `SoleUser` |
| `FIX_GET_FROZEN` | dget_not_dead() waits for d_lock when the count is frozen | it takes what it added as a reference: `SoleUser` |
| `FIX_PUT_FROZEN` | fast_dput() goes by the frozen bit when its decrement returns a frozen count | it goes by the number in it, also when that is zero: `NotLost` |
| `PUT_WAIT` | `"last"`: fast_dput_slowpath() takes d_lock for a frozen count only if no reference is left in it. With one left it is done | `"always"`: it takes d_lock for every frozen count, as the first version of the series had it: passes as well, but then d_delete() of a DCACHE_NORCU dentry that others hold is a use-after-free (`NoUAF`). `"never"`: it is done for every frozen count: `NotLost` |
| `GET_ORDER` | `"rmb"`: the relaxed get and the smp_rmb() of read_seqcount_retry(): the second read of d_seq may come before the get while nothing writes the count in between | `"full"`: a fully ordered get, the read comes after it: passes as well. `"none"`: relaxed and no smp_rmb(), the read may come first whatever happens in between: `PositiveStays`, `WalkSees`. `"acquire"`: no smp_rmb() and an `_acquire` get, which is `"rmb"` for a get that needs no slowpath; the second look of the slowpath is a plain read and the read of d_seq may come before it: `PositiveStays` |
| `PUT_ORDER` | `"rmb"`: atomic_long_dec_return_release() and the smp_rmb() of retain_dentry(): the look at d_flags may come before the decrement while nothing writes the count in between | `"full"`: atomic_long_dec_return(), the look comes after it, as the series had it at first: passes as well. `"none"`: no smp_rmb(), the look may come before the decrement whatever happens in between: `NotLost` |
| `NO_UNFREEZE` | `"none"` | the d_count_unfreeze() that is missing: `"kill_busy"`, `"kill_dance"`, `"lru"`, `"delete"`, `"delete_busy"`, `"afs"`, `"afs_busy"`: `FreezeHeld` |
| `FIX_UNFREEZE_ATOMIC` | d_count_unfreeze() clears the bit | it stores the count that the freeze returned: `Ledger` |
| `FIX_FREEZE_DEAD` | d_count_freeze_if_zero() leaves a count alone that was negative already | it unfreezes a dead count: `Ledger` |
| `FIX_UNLINK_DEAD` | the kill has no unfreeze: dentry_unlink_inode() is the kill's alone, and d_delete() unfreezes by itself | the kill unfreezes, which is what the series would have if d_delete()'s unfreeze was in `__dentry_unlink_inode()`, the half that the two share: an unfreeze of a dead count, `Ledger`. The switch has its name from an earlier form of the series, where that unfreeze was in dentry_unlink_inode() behind a test for a dead count |
| `FIX_SLOW_LOCK` | dget_not_dead_slowpath() takes d_lock before it says that a count is dead | it says so from a read without the lock, as the series had it at first: `FailUnhashed`, and `Terminates` with `PRIO` |
| `FIX_SLOW_DEAD` | dget_not_dead_slowpath() fails for a dead count | `NoRefOnDead` |
| `FIX_DEAD_RESET` | dget_not_dead_slowpath() stores `D_COUNT_DEAD` again | `NoWarn` (five bits) |
| `FIX_PUT_IDLE` | fast_dput_slowpath() tests d_idle() | `!d_count()`, which is true for a dead dentry: `RetainAlive` |
| `NORCU_ALIAS` | `"nonzero"`: the cmpxchg loop from a count above zero | `"dlock"`: d_lock, a look at the count and dget_dlock(), the base's way; `"plain"`: dget_not_dead(): `NoUAF` |
| `FIX_NORCU_CALLERS` | nobody calls d_delete() or afs_unlink() for a DCACHE_NORCU dentry | d_delete() is called for one that others hold: nothing breaks, because a put under its freeze leaves the reference of d_delete()'s caller in the count and is done. With `PUT_WAIT` `"always"` it is a use-after-free |
| `FIX_ILOCK_CALLERS` | afs_unlink() never meets the plain dget() under i_lock | `SoleUser` |
| `DISCARD` | `"release"`: d_make_discardable() drops its reference with atomic_long_dec_return_release() and leaves the dentry alone when the result isn't zero: somebody else holds it and their last dput() takes care of it. The decrement empties the store buffer | `"relaxed"`: atomic_long_dec_return_relaxed(), as it was before, which doesn't. `"full"`: atomic_long_dec_return(). `"always"`: atomic_long_dec() and finish_dput() whatever is left, as it was before that, with lock_for_kill() freezing the count to find the other reference. `"look"`: atomic_long_dec() and a look at the count in place of the result, which is as good. `"before"`: the look in front of the decrement: `NotLost` |
| `FIX_DISCARD_CLEAN` | d_make_discardable() stores nothing in front of its decrement that the lockless retain_dentry() reads | it takes the dentry off the LRU there. Nothing breaks, also with `SB`: the release decrement orders the store. With a relaxed one and `SB` the last dput() of somebody else reads the old flags: `NotLost` |
| `FIX_PUT_GUARD` | fast_dput() has preemption disabled from the decrement on | `NoUAF` |
| `FIX_PUT_BRIDGE` | fast_dput_slowpath() takes rcu_read_lock() before preempt_enable() | `NoUAF` |
| `FIX_KILL_BRIDGE`, `FIX_VICTIM_RCU`, `FIX_FREE_LIST`, `FIX_LOOKUP_HASHED`, `FIX_RETAIN_LRU`, `FIX_WALK_SEQ` | as in the base | as in the base |
| `NEG_POLICY`, `BITS`, `BaseRefs`, `PRIO`, `TRACK_HIST` | as in the base | |
| `SB` | the stores to DCACHE_LRU_LIST and DCACHE_REFERENCED of whoever holds d_lock reach memory when the lock is dropped, at its next read-modify-write that orders them (`Flushing`: the freezes, the unfreezes, a cmpxchg that goes through, the release decrement of d_make_discardable()) or earlier (`Flush`); the lockless retain_dentry() reads memory | every store is seen at once |

## Properties

The properties are in [`../../README.md`](../../README.md). `FreezeHeld`
is the one the base doesn't have.

The witnesses are those of the base, without `NoPutLocked`, and: a get
adds to a frozen count (`NoGetPending`), finds it unfrozen without the
lock (`NoGetUnfrozen`) and waits for d_lock (`NoGetWaited`); a put sees
a frozen count (`NoPutFrozen`), leaves a reference in it and is done
(`NoPutLeftKill`, `NoPutLeftLru`, `NoPutLeftDelete`, `NoPutLeftAfs`, by
who froze the count), or leaves nothing in it but an increment that
waits (`NoPutPendKill`, `NoPutPendLru`); that increment is the only
reference once the count is unfrozen (`NoPendRef`), and its dput() puts
the dentry back on the LRU (`NoPendAdd`) or kills it (`NoPendKill`); a
dentry is killed with an increment sitting on its frozen count
(`NoKillPending`); dentry_lru_isolate() freezes a count that went idle
(`NoLruWentIdle`); the plain dget() under i_lock adds to a frozen count
(`NoIAliasFrozen`); and d_make_discardable() leaves a dentry to somebody
else and drops the last reference itself (`NoDiscardBusy`,
`NoDiscardLast`). `NoPutPendDelete` and `NoPutPendAfs` are the two that
have to hold: a put under the freeze of d_delete() or afs_unlink()
always leaves the reference of their caller.

## Configurations

`gen-cfgs.py` writes them, 259 in all.

| Configurations | What they are |
|---|---|
| `fixed_<layout>`, `cas_<layout>` | every protection on, one per layout and shape of the get, all safety properties |
| `mix2`, `mix3`, `mix3_norcu`, `mix4`, `cas_mix2`, `cas_mix3`, `cas_mix3_norcu` | every mix of kinds, see [`../../README.md`](../../README.md) |
| `live_<layout>` | `Terminates` under weak fairness |
| `prio_parallel_loop`, `prio_parallel_loop_lru` | `Terminates` with the lookup of `__d_alloc_parallel()` as the task with priority |
| `sb_<layout>`, `sb_mix2`, `sb_mix3` | with the store buffer |
| `full_<layout>`, `full_mix2`, `full_mix3` | with the fully ordered get and put |
| `no_<protection>`, `sb_no_kill_freeze_*`, `sb_no_discard_clean*` | one protection off, or done another way; the second line of the `.cfg` names the property that must fail. Sixteen of them are expected to pass, see Results |
| `limit`, `zone_escape`, `zone_escape_cas`, `small_parent_twice` | the count with five and four bits |
| `witness_*` | the witnesses. Two of them are cases that must not be reached |

## The code map

`codemap.tsv` names the C code behind every step of `DentryAtomic.tla`
and behind the operators the steps share: the file, the function, the
part of it that the step does and its lines. The rows of model `atomic`
are the series at 9939985545d4. The rows of model `switch` are what
differs at f8d7e3c77121, the patch that switches to the atomic count:
fast_dput() under rcu_read_lock(), which the last patch replaces. The
rows of model `cas` are no code of the series: dget_not_dead() as a
cmpxchg loop with its slowpath, as an earlier version of that patch had
them. That version is 1f924564b62b on the branch work.dentry.atomic.r10
of the tree the series is developed in, and those rows can be checked
as long as it is around. The slowpath is dget_not_dead_slow() in those
rows, which is what it was called then. Every row has a hash of the
whole function,
from the comment right above it to its closing brace. The lines are for
people, the hash decides. A step that no kernel code does has `-`: the
program of a task, the store buffer, the wakeup of the task with
priority, the slowpath as it was before it took d_lock for a dead count,
and the plain dget() under i_lock that ceph's d_find_primary() had
before the series.

Run it on every new state of the series:

    ./codemap.py --repo <kernel tree> <new state>
    ./codemap.py --repo <kernel tree> --model switch <the switch to the atomic count>

It prints every function that changed, is gone or was renamed, with the
steps that model it, and exits with 1 then. Check those steps against
their code and change the model or the map where it has to. Then
`--update <new state>` moves the rows there.

## Running

As in [`../../lockref-count/tla/README.md`](../../lockref-count/tla/README.md).
Everything but the mixes of three and four ends within seconds. Those
have 8 to 14 million states each and take three to four minutes with 8
workers.

In a trace of `traces/` a task has `+` while an increment of it sits on
a frozen count.

## Results

See `RESULTS.txt`. Every configuration comes out as expected. For a
configuration that passes "states" is the number of distinct states. For
one that fails it is what TLC had found when it stopped, which differs
from run to run, and the table leaves it out. With more than one worker
TLC doesn't always stop at the same violation either: a trace in
`traces/` is one way the configuration fails, and where the table tells
a story it is the one of that trace. `../../check-readme.py` compares
the table with `RESULTS.txt`.

| Configurations | Result | States | Meaning |
|---|---|---|---|
| `fixed_*` (40), `cas_*` (38) | pass | 40 to 103k | all properties hold in every layout with both shapes of the get |
| `mix2`, `mix3`, `mix4`, `mix3_norcu`, `cas_mix2`, `cas_mix3`, `cas_mix3_norcu` | pass | 130k, 11.8M, 14.4M, 14k, 126k, 10.9M, 14k | and in every mix of two and three of the eighteen kinds from six initial states, of four of six kinds, and of three of the kinds that may touch a DCACHE_NORCU dentry |
| `live_*` (17) | pass | 97 to 6332 | every task gets through |
| `prio_*` (2) | pass | 200 to 2684 | a lookup that has priority over the killer gets through: it waits for d_lock, fails once and finds the hash without the dentry |
| `sb_*` (10) | pass | 97 to 12.0M | the freezes and unfreezes are fully ordered, so a put either sees the frozen count or the flags that were stored before the unfreeze |
| `full_*` (8) | pass | 208 to 8.8M | the same with the fully ordered get and put: the relaxed get and the release put with their smp_rmb() lose nothing against them |
| `no_get_rmb`, `no_get_rmb_parallel`, `no_get_rmb_cas` | `PositiveStays` | | the relaxed get, increment or cmpxchg, without the smp_rmb() of read_seqcount_retry(): the lookup reads d_seq a second time, d_delete() freezes, turns the dentry negative and unfreezes, and the get takes its reference from the unfrozen count |
| `no_get_rmb_afs` | `WalkSees` | | the same with afs_unlink(), which unhashes |
| `no_get_rmb_acquire` | `PositiveStays` | | an `_acquire` get in place of the smp_rmb(): the increment lands on the frozen count, the lookup reads d_seq, d_delete() turns the dentry negative and unfreezes, and the plain second look finds the count unfrozen |
| `no_put_rmb`, `no_put_rmb_list` | `NotLost` | | the decrement without the smp_rmb(): the put looks at d_flags, dentry_lru_isolate() or shrink_dentry_list() freezes, takes the dentry off its list and unfreezes, and the decrement returns zero |
| `no_kill_freeze_look*` (3) | `NoRefOnDead` | | a get between the look and the store of `D_COUNT_DEAD` has a reference to a dead dentry |
| `no_kill_freeze_cas`, `_lru`, `_collect`, `_mix3` | pass | 39k, 772, 217, 8.4M | with a fully ordered decrement and under sequential consistency a kill by cmpxchg from zero breaks nothing |
| `no_kill_freeze_cas_release`, `no_kill_freeze_look_release` | `NotLost` | | with the release decrement and its smp_rmb() it does: the walk's dput() looks at d_flags, shrink_dentry_list() clears DCACHE_LRU_LIST and looks at the count, which the walk still holds, and the decrement returns zero; the dentry ends idle on no list |
| `sb_no_kill_freeze_cas`, `sb_no_kill_freeze_look` | `NotLost` | | and with the fully ordered one once the store to d_flags sits in a store buffer |
| `no_kill_recheck*` (3) | `NoRefOnDead` | | a reference taken while lock_for_kill() waited for i_lock, by the alias list, the stash and the plain dget() under i_lock |
| `no_lru_freeze*` (2) | `NotLost` | | the last dput() reads d_flags before d_lru_isolate() and drops the count to zero after the look of dentry_lru_isolate(): the dentry ends idle on no list |
| `no_delete_freeze*` (3), `no_afs_freeze*` (2) | `SoleUser`, `PositiveStays` | | a get after d_delete() or afs_unlink() counted one reference |
| `no_get_frozen*` (3) | `SoleUser` | | the same with the freeze in place and a get that doesn't wait |
| `no_put_frozen` | `NotLost` | | a put that goes by the number in a frozen count drops the last reference and finds the dentry on the LRU, while dentry_lru_isolate(), which froze the count at one, takes it off |
| `no_put_wait`, `no_put_wait_kill` | `NotLost` | | a put that is done for every frozen count, also for one that it took to zero. dentry_lru_isolate() freezes the count at one and takes the dentry off the LRU, or lock_for_kill() finds the dentry busy after shrink_dentry_list() took it off its list. The put that drops that reference doesn't look at the dentry, and it ends idle on no list |
| `no_put_shortcut`, `_mix3` | pass | 1098, 12.5M | fast_dput_slowpath() as the first version of the series had it, with d_lock for every frozen count: all properties hold, in a layout with two holders and the LRU walk and in every mix of three |
| `no_unfreeze_*` (7) | `FreezeHeld` | | a count left frozen when d_lock is dropped |
| `no_unfreeze_atomic*` (3) | `Ledger` | | a get or a put while the count is frozen is lost when the unfreeze stores the old count |
| `no_freeze_dead`, `no_unlink_dead` | `Ledger` | | an unfreeze of a dead count clears its sign bit: a dead dentry with a count of references. The second is a kill that unfreezes, which the series doesn't have. d_unlock_frozen() leaves a dead count alone for the same reason, and no task of the model gets there |
| `no_slow_lock`, `_cas`, `_walk` | `FailUnhashed` | | the get reads a dead count while the killer still holds d_lock and the dentry is in the hash |
| `no_slow_lock_prio`, `_cas` | `Terminates` | | and a lookup with priority over the killer finds the dentry again forever |
| `no_slow_lock_mix3` | pass | 11.7M | nothing else breaks without the lock for a dead count |
| `no_slow_dead`, `_cas` | `NoRefOnDead` | | the slowpath takes a dead count for a reference |
| `no_dead_reset` | `NoWarn` | | five bits: the second of two gets that come too late, one after the other, takes the count out of the dead ones, and dentry_free() warns |
| `small_parent_twice` | pass | 507 | the same with the store: each get puts the count back |
| `no_put_idle`, `no_put_idle_list` | `RetainAlive` | | the locked part of dput() asks retain_dentry() about a dentry that somebody else killed |
| `no_norcu_alias_dlock`, `no_norcu_alias_plain` | `NoUAF` | | an idle DCACHE_NORCU dentry gets a reference from the alias list, also with d_lock held: the last dput() dropped the count to zero between the look and the increment. It is killed and freed at once under the second put |
| `no_norcu_callers` | pass | 400 | d_delete() freezes the count of a DCACHE_NORCU dentry that two others hold. A put in the meantime leaves the reference of d_delete()'s caller in the frozen count and is done. Nobody takes that count to zero so nobody goes for d_lock and only the last dput() looks at the dentry |
| `no_put_shortcut_norcu` | `NoUAF` | | the same with a put that goes for d_lock whatever its decrement left: one of the two drops its reference, sees the frozen count and goes for d_lock. The count is unfrozen and the other references are dropped, the last one without d_lock. The put that went for d_lock finds the dentry idle, kills it and frees it at once, while the last put still looks at d_flags |
| `no_ilock_callers` | `SoleUser` | | afs_unlink() freezes and counts one; the plain dget() under i_lock adds to the frozen count; afs_unlink() unhashes |
| `no_discard_shortcut`, `_mix3` | pass | 143, 11.9M | d_make_discardable() as it was before, with atomic_long_dec() and finish_dput() whatever is left: lock_for_kill() freezes the count and finds the other reference. All properties hold, in the layout and in every mix of three, as they do with the form that goes by its decrement |
| `no_discard_result`, `_mix3` | pass | 134, 11.9M | a look at the count in place of what the decrement returned, behind the decrement: as good, the look reads that decrement or something later, as it does in d_del_child() |
| `no_discard_rmw` | `NotLost` | | the look in front of the decrement: the other reference is dropped in between, the decrement takes the count to zero and nobody looks at the dentry again |
| `no_discard_clean` | pass | 68 | d_make_discardable() takes the dentry off the LRU in front of its decrement: under sequential consistency the last dput() of the other holder sees that and puts it back |
| `sb_no_discard_clean`, `sb_no_discard_clean_full`, `sb_no_discard_clean_always` | pass | 72, 72, 120 | and with a store buffer: the release decrement orders the store in front of it, and so do a fully ordered one and the freeze of the form before |
| `sb_no_discard_clean_relaxed` | `NotLost` | | a relaxed decrement doesn't: the store is still in the buffer when the decrement is seen, the last dput() reads the old flags and has nothing to do |
| `no_put_guard`, `no_put_bridge` | `NoUAF` | | the dentry is killed and freed between the decrement and the look at d_flags, or between preempt_enable() and spin_lock() |
| `no_kill_bridge`, `no_victim_rcu`, `no_free_list*` (2), `no_lookup_hashed*` (2), `no_retain_lru`, `no_walk_seq` | `NoUAF`, `NoWarn`, `NoRefOnDead`, `NotLost`, `PositiveStays` | | as in the base |
| `limit` | `NoRefOnDead` | | five bits: a count that is frozen with eight references reads as dead |
| `zone_escape` | `Ledger` | | four bits: one get that comes too late takes the count out of the dead ones before it puts it back |
| `zone_escape_cas` | pass | 72k | the cmpxchg loop adds nothing to a dead count |
| `witness_*` (47) | violated | | every case is reached |
| `witness_put_pend_delete`, `witness_put_pend_afs` | pass | 19k, 5666 | never reached: under the freeze of d_delete() and of afs_unlink() a put always leaves a reference in the count |
