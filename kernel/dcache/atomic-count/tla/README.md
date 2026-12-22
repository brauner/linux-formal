# The TLA+ model of the atomic count

`DentryAtomic.tla` is one dentry with its count in an atomic_long_t, the
code of fs/dcache.c, include/linux/dcache.h, fs/namei.c, fs/libfs.c,
fs/afs/dir.c, fs/ceph/mds_client.c, fs/nfs/dir.c, fs/overlayfs/namei.c,
fs/smb/client/inode.c, fs/smb/client/dir.c and fs/fuse/dir.c at
92389007fe2d that takes and drops references to it or freezes its
count, and up to six tasks that run it. `GET` picks
the shape of dget_not_dead(): `"xadd"` is the unconditional increment
that the series has (f8d7e3c77121) and the default, `"cas"` the cmpxchg
loop that an earlier version of that patch had. The series doesn't have
the loop anymore, and it is kept as a variant. Both are relaxed atomics.
The decrements of fast_dput() and d_make_discardable() are release
ones.

Note that 9939985545d4 and 92389007fe2d aren't part of the series as it
was sent and will be folded into it so their ids will change.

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
Five tasks can do four, and `mix5` and `fixed_five_gets` have seven bits
for that. The `limit`, `zone_*`, `small_*` and `no_dead_reset`
configurations have fewer bits and reach the limits, and
`zone_escape_five` reaches the one of six bits.

Everything between the two pairs of `shared` markers, the world and the
properties, is the same text as in
[`../../lockref-count/tla/DentryLockref.tla`](../../lockref-count/tla/DentryLockref.tla).
`../../check-shared.sh` checks that, and that the layouts of the two
`gen-cfgs.py` are the same. The tasks, their programs, the initial
states and the steps that aren't on the count are described in
[`../../lockref-count/tla/README.md`](../../lockref-count/tla/README.md).

Eight kinds of tasks are in this model only. `afsmv`, `nfsul`, `nfsmv`,
`ovl`, `cifs` and `fuse` are the six other callers of d_lock_frozen():
afs_rename(), nfs_unlink(), nfs_rename(),
ovl_lookup_positive_unlocked(), `__cifs_unlink()` and
fuse_dentry_tree_work(). `reval` and `lreval` are a walk and a
`__d_lookup()` whose `->d_revalidate()` waits for the flag that
nfs_unlink(), nfs_rename() and `__cifs_unlink()` block it with, and
that then use the dentry for an open. The initial states `fuse` and
`fusecold` have the dentry in the tree of fuse, on the LRU and off it.
`xput` and `put2`, a dput() by a task that holds no reference and a
holder that calls dput() twice, are in both models.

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
| `PutWarn` | fast_dput_slowpath(): the WARN_ON_ONCE() for a count below zero that isn't frozen, and the increment that gives it back. If the task held a reference its dput() was balanced and came behind one that wasn't |
| `XputSkip` | the dput() of `xput` and the second one of `put2` are `PutDec` like every other. They only come while the count is what `XPUT_AT` says, and this step is the task that never finds it so |
| `PutCondLock`, `PutCondLocked` | no code of the series: what follows a decrement that was refused, see `PUT_COND` |
| `PutFlags`, `PutHashed` | retain_dentry(dentry, false): READ_ONCE() of d_flags, then d_unhashed() and what the flags said |
| `PutLocked`, `PutIdle`, `Retain` | fast_dput_slowpath(): rcu_read_lock(), preempt_enable(), spin_lock(), rcu_read_unlock(); `!d_idle()`; retain_dentry(dentry, true), or on to the kill. d_idle() is `Idle`: no references and not dead, with the frozen bit left out |
| `Kill1`, `KillBusy` | lock_for_kill(): d_count_freeze_if_zero() is atomic_long_fetch_or() of `D_COUNT_FROZEN`; zero: spin_trylock() of i_lock; above zero: d_count_unfreeze() and the unlock; negative: dead already, nothing to unfreeze |
| `Kill3` to `Kill6` | the trylock failed: d_count_unfreeze(), rcu_read_lock(), d_lock dropped, both locks in order, the inode again, and d_count_freeze_if_zero() again |
| `KillDead`, `KillDetach` | dentry_kill(): d_mark_dead() stores `D_COUNT_DEAD`; then `->d_prune()`, d_lru_del(), `__d_drop()` and dentry_unlink_inode(), which turns the dentry negative with `__dentry_unlink_inode()`, drops the locks and has no unfreeze, all in the d_lock hold of `KillDead` |
| `Del2` to `Del5` | d_delete(): d_lock_frozen() is spin_lock() and d_count_freeze(); the only user: `__dentry_unlink_inode()` turns the dentry negative, else `__d_drop()`, both under the frozen count; then d_unlock_frozen(), which is d_count_unfreeze() and the unlock, in d_delete() itself for both, and the unlock of i_lock |
| `Afs1` to `Afs4` | afs_unlink(): d_lock_frozen(); more than one reference: d_unlock_frozen() and the silly rename; else `__d_drop()` and d_unlock_frozen() |
| `Amv1` to `Amv4` | afs_rename(): d_lock_frozen(); `__d_drop()` of the target whatever the count is; d_unlock_frozen(); more than the two references of the rename: the silly rename, later |
| `Nfs1` to `Nfs5` | nfs_unlink() and nfs_rename(): d_lock_frozen(); more references than the caller's own: d_unlock_frozen() and the silly rename; else block_revalidate() sets DCACHE_NFSFS_BLOCKED under the frozen count, d_unlock_frozen(), and unblock_revalidate() when the server is done |
| `Ovl1` to `Ovl5` | ovl_lookup_positive_unlocked(): d_flags_negative() and `d_count()` without the lock; d_lock_frozen(); the only user of a dentry that is still negative: `__d_drop()`; d_unlock_frozen() |
| `Cifs1` to `Cifs6` | `__cifs_unlink()`: DCACHE_PRIVATE under d_lock; d_lock_frozen() for the look at the count, more than one reference: the silly rename; d_unlock_frozen(); store_release_wake_up() when the server is done. `Cifs5` is the flag set behind the look (`CIFS_ORDER`) |
| `Fuse1` to `Fuse8` | fuse_dentry_tree_work(): the lock of the tree, the node out of it, d_lock_frozen(), DCACHE_OP_DELETE, `__move_to_shrink_list()` with its d_idle(), d_unlock_frozen(), the lock of the tree dropped, and shrink_dentry_list() for what was moved |
| `KillRelease`, `KillBucket` | `->d_release()` of a fuse dentry between the two d_lock holds of dentry_kill(): fuse_dentry_release() looks at the node without the lock of the tree, and fuse_dentry_tree_del_node() takes it |
| `RevalWait`, `RevalUse` | `__nfs_lookup_revalidate()` and cifs_d_revalidate() behind the get of `reval` and `lreval`: wait_var_event() until the flag is clear, and the dentry is used until the dput() |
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
| `NO_UNFREEZE` | `"none"` | the d_count_unfreeze() that is missing: `"kill_busy"`, `"kill_dance"`, `"lru"`, `"delete"`, `"delete_busy"`, `"afs"`, `"afs_busy"`, `"afsmv"`, `"nfs"`, `"nfs_busy"`, `"ovl"`, `"cifs"`, `"fuse"`: `FreezeHeld` |
| `FIX_AFSMV_FREEZE` | afs_rename() freezes | spin_lock(): `SoleUser` |
| `FIX_NFS_FREEZE` | nfs_unlink() and nfs_rename() freeze | `BlockHolds` against a walk, nothing against `__d_lookup()` alone |
| `FIX_OVL_FREEZE` | ovl_lookup_positive_unlocked() freezes | `SoleUser` |
| `FIX_CIFS_FREEZE` | `__cifs_unlink()` freezes | nothing breaks: under sequential consistency a look behind the store of the flag sees every reference that the flag doesn't stop |
| `CIFS_ORDER` | `"store"`: DCACHE_PRIVATE is set before the count is looked at | `"look"`: after it: `BlockHolds` |
| `FIX_FUSE_FREEZE` | fuse_dentry_tree_work() freezes | `Reaped`: the last dput() looks at d_flags ahead of its decrement, see `PUT_ORDER`. With `"full"` it passes |
| `FUSE_ORDER` | `"store"`: DCACHE_OP_DELETE before `__move_to_shrink_list()` | `"look"`: the other way around: passes with the freeze |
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

What a dput() for a reference that nobody holds finds, the order of
the two tests that it meets in fast_dput_slowpath(), and the decrement
of the base, which is no code of the series:

| Constant | As the series has it | Else |
|---|---|---|
| `XPUT_AT` | | the count that such a dput() finds: `"idle"` (zero), `"frozen"` (frozen at zero), `"dead"`, or `"any"` of those |
| `THEFT` | | it also comes while another task holds a reference |
| `SLOW_ORDER` | `"warn"`: fast_dput_slowpath() tests for a count below zero that isn't frozen first | `"left"`: for a frozen count with something left in it first, which is true for every count but one that is frozen at zero: `ImbWarned` |
| `PUT_COND` | `"off"`: the decrement whatever the count is | a cmpxchg loop that leaves a count alone that shows no reference: zero, frozen at zero, dead or below zero. `"warn"`: WARN_ON_ONCE() at once. `"lock"`: what the base does behind lockref_put_return(): d_lock, the warning if the count is still zero or dead, and else the decrement with the lock held |

The count is one too low from the decrement of such a dput() until it
is put back, whether the warning comes before the increment or after
it. In the model that time has no length: other tasks take any number
of steps in it.

## Properties

The properties are in [`../../README.md`](../../README.md). `FreezeHeld`
is the one the base doesn't have. `BlockHolds` is for the tasks that
revalidate: nobody who waits for DCACHE_PRIVATE or DCACHE_NFSFS_BLOCKED
uses the dentry while an unlink or a rename acts as its only user.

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
always leaves the reference of their caller. For the six other callers:
afs_rename(), nfs_unlink() and `__cifs_unlink()` go on as the only user
and find the dentry busy (`NoAfsmvSole`, `NoAfsmvBusy`, `NoNfsSole`,
`NoNfsBusy`, `NoCifsSole`, `NoCifsBusy`), ovl_lookup_positive_unlocked()
unhashes and finds the dentry busy (`NoOvlDrop`, `NoOvlBusy`),
fuse_dentry_tree_work() moves the dentry, finds it busy and finds it
dead (`NoFuseMove`, `NoFuseBusy`, `NoFuseDead`), and a task waits in
`->d_revalidate()` (`NoRevalBlocked`).

## Configurations

`gen-cfgs.py` writes them, 389 in all.

| Configurations | What they are |
|---|---|
| `fixed_<layout>`, `cas_<layout>` | every protection on, one per layout and shape of the get, all safety properties |
| `mix2`, `mix3`, `mix3_norcu`, `mix4`, `cas_mix2`, `cas_mix3`, `cas_mix3_norcu` | every mix of kinds, see [`../../README.md`](../../README.md) |
| `mixc2`, `mixc3_<kind>`, `mix5` | every mix of two of all twenty-six kinds, of three with one of the eight that are in this model only, and of five of walk, put, shrink and collect |
| `fixed_five_*`, `fixed_six_freezers` | scenes of five and six tasks |
| `imb_*`, `mix2_cond`, `mix3_cond`, `mix2_lock`, `mix3_lock` | a dput() for a reference that nobody holds: the code as it is, and with the decrement as a cmpxchg loop |
| `live_<layout>` | `Terminates` under weak fairness |
| `prio_parallel_loop`, `prio_parallel_loop_lru` | `Terminates` with the lookup of `__d_alloc_parallel()` as the task with priority |
| `sb_<layout>`, `sb_mix2`, `sb_mix3` | with the store buffer |
| `full_<layout>`, `full_mix2`, `full_mix3` | with the fully ordered get and put |
| `no_<protection>`, `sb_no_kill_freeze_*`, `sb_no_discard_clean*` | one protection off, or done another way; the second line of the `.cfg` names the property that must fail. Sixteen of them are expected to pass, see Results |
| `limit`, `zone_escape`, `zone_escape_cas`, `small_parent_twice`, `zone_escape_five` | the count with five and four bits, and with six for five tasks |
| `witness_*` | the witnesses. Two of them are cases that must not be reached |

## The code map

`codemap.tsv` names the C code behind every step of `DentryAtomic.tla`
and behind the operators the steps share: the file, the function, the
part of it that the step does and its lines. The rows of model `atomic`
are the series at 92389007fe2d. The rows of model `switch` are what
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
| `fixed_*` (56), `cas_*` (54) | pass | 40 to 103k | all properties hold in every layout with both shapes of the get |
| `mix2`, `mix3`, `mix4`, `mix3_norcu`, `cas_mix2`, `cas_mix3`, `cas_mix3_norcu` | pass | 130k, 11.8M, 14.4M, 14k, 126k, 10.9M, 14k | and in every mix of two and three of the eighteen kinds from six initial states, of four of six kinds, and of three of the kinds that may touch a DCACHE_NORCU dentry |
| `mixc2`, `mixc3_*` (8) | pass | 422k to 8.4M | with the six other callers of d_lock_frozen() and the two lookups that revalidate as well: in every mix of two of all twenty-six kinds from eight initial states, and of three with one of the eight |
| `mix5` | pass | 51.4M | in every mix of five of walk, put, shrink and collect, with a count of seven bits |
| `fixed_five_freezers`, `fixed_five_fuse`, `fixed_five_delete`, `fixed_six_freezers` | pass | 253k, 517k, 172k, 3.4M | and in scenes of five and six tasks: the LRU walk next to a d_walk() that kills, to fuse's work or to d_delete(), with one or two walks and two holders |
| `live_*` (26) | pass | 97 to 12k | every task gets through |
| `prio_*` (2) | pass | 200 to 2684 | a lookup that has priority over the killer gets through: it waits for d_lock, fails once and finds the hash without the dentry |
| `sb_*` (12) | pass | 97 to 12.0M | the freezes and unfreezes are fully ordered, so a put either sees the frozen count or the flags that were stored before the unfreeze |
| `full_*` (8) | pass | 208 to 8.8M | the same with the fully ordered get and put: the relaxed get and the release put with their smp_rmb() lose nothing against them |
| `no_afsmv_freeze`, `no_ovl_freeze` | `SoleUser` | | afs_rename() and ovl_lookup_positive_unlocked() with spin_lock() in place of the freeze: they count their own references with d_lock held, a walk takes one, and they take the dentry off the hash as its only user |
| `no_nfs_freeze`, `no_nfs_freeze_rename` | `BlockHolds` | | nfs_unlink() and nfs_rename() the same way: a walk takes its reference behind their look at the count, its check of d_seq passes and its `->d_revalidate()` finds no flag yet. They set the flag and go to the server while the walk uses the dentry for an open |
| `no_nfs_freeze_look` | pass | 130 | against `__d_lookup()` alone d_lock is enough |
| `no_cifs_freeze`, `no_cifs_freeze_look` | pass | 171, 134 | `__cifs_unlink()` with spin_lock() in place of the freeze: nothing breaks. The flag is set before the look, and under sequential consistency the look sees every reference that the flag doesn't stop |
| `no_cifs_order` | `BlockHolds` | | the flag behind the look, with the freeze in place: the walk comes behind the unfreeze and ahead of the flag |
| `no_fuse_freeze` | `Reaped` | | fuse_dentry_tree_work() with spin_lock(): the last dput() looks at d_flags ahead of its decrement, the work sets DCACHE_OP_DELETE and finds the dentry busy, and the decrement returns zero with flags that say there is nothing to do. The dentry stays, hashed and idle, with nobody left to reap it |
| `no_fuse_freeze_order` | `Reaped` | | the same with the look at the count ahead of the flag: the dput() needs no early look then |
| `full_no_fuse_freeze`, `no_fuse_order` | pass | 223, 236 | with a fully ordered put the look of the dput() comes behind its decrement and the work needs no freeze under sequential consistency; and with the freeze the look can come before the flag |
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
| `no_unfreeze_*` (13) | `FreezeHeld` | | a count left frozen when d_lock is dropped |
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
| `zone_escape_five` | `FreedDead` | | six bits and five tasks: a d_walk() kills the dentry, four walks add to the dead count and the fourth takes it out of the dead ones. The dentry is freed with a count that doesn't say dead. The real count has room for 2^60 such gets |
| `fixed_five_gets` | pass | 3.0M | the same with seven bits |
| `imb_a_fuse`, `imb_a_lru` | `FreezeHeld` | | a dput() for a reference that nobody holds, ahead of a freeze: the count is -1, the freeze of fuse's work or of the LRU walk changes nothing about it, the unfreeze clears its sign bit, which leaves the largest count there is, and the increment that takes the decrement back makes that frozen at zero with nobody holding d_lock |
| `imb_a_fuse_busy`, `imb_a_lru_busy` | `Reaped`, `NotLost` | | the same dput() with its increment in time: the count is right at the end, but the work or the LRU walk has looked at it in between and taken an idle dentry for busy. The work leaves it to a last dput() that never comes, and the LRU walk takes it off the LRU and nothing puts it back |
| `imb_b_fuse`, `imb_b_fuse_count` | `ImbWarned`, `ImbRestored` | | the same dput() behind the freeze: it takes a count that is frozen at zero to the largest count there is, fast_dput() sees a count above zero and is done, nothing is warned about and the count stays |
| `imb_b_lookup` | `FreezeHeld` | | and the dget_dlock() of the next `__d_lookup()` makes it frozen at zero |
| `imb_c_walk`, `imb_c_lookup`, `imb_c_kill`, `imb_c_lookup_kill` | `HeldCounted`, `NoRefOnDead` | | a walk or a `__d_lookup()` between the decrement and the increment that takes it back holds a dentry whose count is zero, and a d_walk() kills the dentry under that reference |
| `imb_d_walk`, `imb_d_count` | `NoBalancedWarn`, `ImbRestored` | | the dput() of that reference takes the count to -1 as well: it is warned about like the one that nobody held a reference for, both put their decrement back and the count ends at one |
| `imb_dead` | pass | 106 | for a dead count the dput() is warned about, puts its decrement back, and nothing else happens |
| `imb_theft` | `HeldCounted` | | such a dput() while another task holds a reference takes that reference, and nothing can tell it from a balanced one |
| `imb_slow_order` | `ImbWarned` | | fast_dput_slowpath() with the test for a frozen count that has something left in it first: that is true for -1 as well and nothing is warned about |
| `imb_cond_*` (11) | pass | 52 to 12k | `PUT_COND` `"warn"`: the decrement leaves a count alone that shows no reference and the dput() warns. Every property holds, `Ledger` too, next to a freezer, a walk, a `__d_lookup()`, a kill, for a dead count and in the mix of the dput() with one task of any kind |
| `imb_cond_theft` | `HeldCounted` | | but for the dput() that comes while another task holds a reference |
| `imb_lock_a_fuse`, `imb_lock_a_lru`, `imb_lock_b_fuse`, `imb_lock_dead` | pass | 153, 429, 138, 112 | `PUT_COND` `"lock"`, what the base does: the dput() that was refused takes d_lock, finds the count still zero or dead, and warns |
| `imb_lock_c_walk`, `imb_lock_c_lookup`, `imb_lock_c_kill`, `imb_lock_d_walk` | `HeldCounted`, `NoRefOnDead`, `NoBalancedWarn` | | a reference that was taken between the refusal and the lock is in the count by then, and the dput() takes it without a word: the base's own window |
| `imb_lock_d_count` | pass | 114 | the count is right at the end there, and a warning was given |
| `mix2_cond`, `mix3_cond`, `mix2_lock`, `mix3_lock` | pass | 130k, 11.8M, 130k, 11.8M | with balanced dput()s both are the plain decrement: the states of `mix2` and `mix3` |
| `witness_*` (59) | violated | | every case is reached |
| `witness_put_pend_delete`, `witness_put_pend_afs` | pass | 19k, 5666 | never reached: under the freeze of d_delete() and of afs_unlink() a put always leaves a reference in the count |
