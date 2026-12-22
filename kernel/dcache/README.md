# The dcache

Models of fs/dcache.c.

| Model | What it models | Status |
|---|---|---|
| [`lockref-count/`](lockref-count/) | the reference count of a dentry as it is: an int in a lockref next to d_lock, with the RCU path walk, `__d_lookup()`, `__d_alloc_parallel()`, dput() and retain_dentry(), the kill, the LRU walk and the shrink lists, d_delete(), afs_unlink(), the alias list, a stashed dentry and DCACHE_NORCU; and the count that wraps | mainline, at 64d0b2eb8742 |
| [`atomic-count/`](atomic-count/) | the same with the count as an atomic_long_t next to d_lock and a bit that freezes it, the ten functions that freeze it, a dput() for a reference that nobody holds, and the ordering its lockless users need | proposed |
| [`tree/`](tree/) | both counts in a tree of dentries: d_move(), d_exchange() and d_splice_alias() next to the RCU path walk, dget_parent(), `__d_lookup()`, `__d_alloc_parallel()` with the in-lookup hash, d_invalidate(), dput() with dentry_kill() going up through the parents, and the LRU walk; the reference a parent holds for its children | proposed (the atomic count), mainline at 64d0b2eb8742 (the lockref) |

## Properties shared by the models

`lockref-count/` and `atomic-count/` are written over the same world:
one dentry with its hash state, inode and alias list, d_lock and i_lock,
the LRU and the shrink lists with their d_flags bits, d_seq, the stashed
pointer and its memory, and up to six tasks. They run the same layouts
and give their properties the same names. Everything in the two
specifications that isn't a step on the count is the same text, which
`./check-shared.sh` checks. `./check-readme.py` compares the tables of
the READMEs with what ran. `tree/` is one module for both counts, so
there the same holds by construction.

| Property | Means | lockref-count | atomic-count |
|---|---|---|---|
| `NoUAF` | nobody touches the memory of the dentry after it was freed, unless it was freed by call_rcu() while they were inside a read-side section; a DCACHE_NORCU dentry is freed at once | holds | holds |
| `NoRefOnDead` | nobody holds a reference to a dead dentry, and none is given out | holds | holds |
| `KillOnce` | a dentry is marked dead only while nobody holds a reference, only once, a positive one only with i_lock held, and it is freed once | holds | holds |
| `Ledger` | the count is the number of references | holds while the count isn't dead | holds while the count isn't dead, also while it is frozen; an increment that waits on a frozen count is in the count before it is a reference |
| `SoleUser` | d_delete() and afs_unlink() act as the only user only while nobody else holds a reference | holds, by d_lock | holds, by the freeze |
| `PositiveStays` | a reference that was validated on a positive dentry (d_seq, or d_lock or i_lock at the time) keeps the dentry positive | holds | holds |
| `WalkSees` | a lookup whose check of d_seq passes has seen every d_delete() and afs_unlink() that acted as the only user since it found the dentry | holds | holds |
| `AliasGet` | i_lock keeps an alias alive: taking it off the alias list only fails for DCACHE_NORCU | holds | holds, also against a freeze |
| `FailUnhashed` | whoever found the dentry in the hash and gets no reference finds it off the hash: a lookup that tries again doesn't find the same dentry again | holds: the get that fails saw d_lock free | holds: the get that fails took d_lock |
| `RetainAlive` | retain_dentry() isn't asked about a dead dentry: `->d_delete()` doesn't see one that `->d_release()` was called for | holds | holds |
| `NotLost` | when everything is quiet an idle dentry is on the LRU | holds | holds, also with the stores to d_flags going through a store buffer |
| `Reaped` | when everything is quiet an idle dentry is hashed and worth keeping: one that isn't was killed | holds | holds |
| `ListsEmpty` | no shrink list keeps a dentry | holds | holds |
| `DeadFreed`, `FreedDead` | a dead dentry gets freed, and only a dead one that is off every list | hold | hold |
| `NoWarn` | none of the warnings on the way fires | holds | holds |
| `FreezeHeld` | a count is only frozen by whoever holds d_lock and unfrozen before the lock is dropped | (no freeze) | holds |
| deadlock | in every layout all tasks end | none | none |
| `Terminates` | every task gets through under weak fairness of every task; and a lookup that has priority over whoever kills the dentry gets through as well | holds | holds |

The count is an int in the base and wraps: with it scaled to 3 bits the
eighth reference brings it back to zero and the LRU walk kills a dentry
with eight references held (`wrap_kill` in `lockref-count/tla/`). The
series has 62 bits for the references on 64-bit and 30 on 32-bit, and
the same layout passes there (`fixed_many` in `atomic-count/tla/`).
`atomic-count/` says what happens at its limits.

What each protection is in the two models, and what TLC finds without it
(the configurations are `no_<name>` in both `tla/` directories):

| Protection | lockref-count | atomic-count |
|---|---|---|
| the count holds still under d_lock | `FIX_LOCKREF`: the cmpxchg of lib/lockref.c only goes through while d_lock is free. Off: `NoRefOnDead` (the kill), `SoleUser` and `PositiveStays` (d_delete(), afs_unlink()), `NotLost` (the LRU walk) | (it doesn't; the four places below freeze) |
| lock_for_kill() | (by d_lock) | `KILL`: d_count_freeze_if_zero(). A look at the count and a store: `NoRefOnDead`. A cmpxchg from zero to dead after a look: `NotLost` against the release decrement of dput() and its smp_rmb() (`no_kill_freeze_cas_release`), and against a fully ordered one once the stores to d_flags go through a store buffer (`sb_no_kill_freeze_cas`) |
| dentry_lru_isolate() | (by d_lock) | `FIX_LRU_FREEZE`: `NotLost` |
| d_delete() | (by d_lock) | `FIX_DELETE_FREEZE`: `SoleUser`, `PositiveStays` |
| afs_unlink() | (by d_lock) | `FIX_AFS_FREEZE`: `SoleUser` |
| afs_rename() takes its target off the hash and has to know who else holds it | (by d_lock; no task of this model) | `FIX_AFSMV_FREEZE`: `SoleUser` |
| nfs_unlink() and nfs_rename() block revalidation as the only user | (by d_lock; no task of this model) | `FIX_NFS_FREEZE`: an open gets through the block: `BlockHolds`. Against `__d_lookup()` alone d_lock is enough |
| ovl_lookup_positive_unlocked() unhashes a negative dentry as its only user | (by d_lock; no task of this model) | `FIX_OVL_FREEZE`: `SoleUser` |
| `__cifs_unlink()` blocks opens and has to know who else holds the dentry | (by d_lock; no task of this model) | `FIX_CIFS_FREEZE`: nothing breaks without it under sequential consistency, see `DREF-S2` in `atomic-count/litmus/` for why it is there. `CIFS_ORDER`: the flag has to be set before the look: `BlockHolds` |
| fuse_dentry_tree_work() sets DCACHE_OP_DELETE for the last dput() of a dentry that is in use | (by d_lock; no task of this model) | `FIX_FUSE_FREEZE`: the last dput() looks at d_flags ahead of its decrement and misses the flag: `Reaped`. `FUSE_ORDER`: with the freeze the look can come before the flag as well |
| a get that isn't a clone respects the freeze | | `FIX_GET_FROZEN`: `SoleUser` |
| a put respects the freeze | | `FIX_PUT_FROZEN`: `NotLost` |
| a put that takes a frozen count to zero waits for d_lock | | `PUT_WAIT`: one that is done for every frozen count: `NotLost`. With a reference left in the count it is done and nothing breaks, and nothing does when it waits for every frozen count, as the first version of the series had it |
| the check of d_seq is ordered after the read of the relaxed get | `GET_ORDER`: the smp_rmb() of read_seqcount_retry() after lockref_get_not_dead(). Without it: `PositiveStays`, `WalkSees` | `GET_ORDER`: the same smp_rmb() after dget_not_dead(). Without it: `PositiveStays`, `WalkSees`. An `_acquire` get in its place: `PositiveStays`, through the plain second look of the slowpath |
| the look of dput() at d_flags is ordered after the read of its decrement | `PUT_ORDER`: the smp_rmb() of retain_dentry() after lockref_put_return(). Without it: `NotLost` | `PUT_ORDER`: the same smp_rmb() after atomic_long_dec_return_release(). Without it: `NotLost` |
| every unfreeze | | `NO_UNFREEZE`, one configuration per place: `FreezeHeld` |
| the unfreeze clears a bit and stores nothing else | | `FIX_UNFREEZE_ATOMIC`: `Ledger` |
| a dead count is never unfrozen | | `FIX_FREEZE_DEAD`, `FIX_UNLINK_DEAD`: `Ledger` |
| the slowpath of the get fails for a dead count | | `FIX_SLOW_DEAD`: `NoRefOnDead` |
| the get only says "dead" once the dentry is off the hash | (lockref_get_not_dead() only fails on a count it read with d_lock free) | `FIX_SLOW_LOCK`: the slowpath takes d_lock for a dead count. Off: `FailUnhashed`, and a lookup with priority never ends (`no_slow_lock_prio`) |
| latecomers don't get a dead count out of the dead ones | (dead is one value and nothing is added to it) | `FIX_DEAD_RESET`: `NoWarn` |
| the locked part of dput() leaves a dead dentry alone | (a dead count isn't zero) | `FIX_PUT_IDLE`: d_idle(), not !d_count(): `RetainAlive` |
| the count again after lock_for_kill() dropped d_lock for i_lock | `FIX_KILL_RECHECK`: `NoRefOnDead` | `FIX_KILL_RECHECK`: `NoRefOnDead` |
| a DCACHE_NORCU dentry is only taken off the alias list from a count above zero | `NORCU_ALIAS`: `NoUAF` | `NORCU_ALIAS`: `NoUAF`, also when it is done the base's way with d_lock |
| nobody unlinks a DCACHE_NORCU dentry | `FIX_NORCU_CALLERS`: nothing breaks without it | `FIX_NORCU_CALLERS`: nothing breaks without it. A put under the freeze of d_delete() leaves a reference in the count and doesn't touch the dentry again. While every put that saw a frozen count went for d_lock it was a use-after-free (`no_put_shortcut_norcu` in `atomic-count/tla/`) |
| afs_unlink() never meets a plain dget() under i_lock | `FIX_ILOCK_CALLERS`: nothing breaks without it, lockref_get() waits for d_lock | `FIX_ILOCK_CALLERS`: a freeze without i_lock doesn't stop that dget(): `SoleUser`. The series takes the one such dget() out of the tree |
| dentry_kill() leaves a dentry on a shrink list to the owner of the list | `FIX_FREE_LIST`: `NoUAF`, `NoWarn` | the same |
| `__d_lookup()` checks d_unhashed() under d_lock | `FIX_LOOKUP_HASHED`: `NoRefOnDead` | the same |
| the lockless retain_dentry() looks at DCACHE_LRU_LIST | `FIX_RETAIN_LRU`: `NotLost` | the same |
| the walk checks d_seq after it took its reference | `FIX_WALK_SEQ`: `PositiveStays` | the same |
| lock_for_kill() and select_collect2() keep a dentry they have no reference to across a change of locks | `FIX_KILL_BRIDGE`, `FIX_VICTIM_RCU` (rcu_read_lock()): `NoUAF` | the same |
| d_make_discardable() leaves a dentry alone that somebody else holds | (it always goes on to finish_dput(), and lock_for_kill() looks at the count under d_lock) | `DISCARD`: it goes by what its release decrement returns and doesn't freeze. A look at the count in place of the result is as good behind the decrement, and in front of it: `NotLost`. The form before, with the freeze, passes as well |
| d_make_discardable() stores nothing in front of its decrement that the lockless retain_dentry() reads | (the count holds still under d_lock) | `FIX_DISCARD_CLEAN`: off, it takes the dentry off the LRU there. Nothing breaks, also with `SB`: the release decrement orders the store. With a relaxed decrement (`DISCARD`) and `SB` the last dput() of somebody else reads the old flags: `NotLost` |
| fast_dput() is a read-side section from the decrement on | `FIX_PUT_GUARD` (rcu_read_lock()): `NoUAF` | `FIX_PUT_GUARD` (a region with preemption disabled), `FIX_PUT_BRIDGE` (rcu_read_lock() before preempt_enable()): `NoUAF` |
| nobody calls dput() for a reference that isn't held | `XPUT_AT`, `THEFT`: lockref_put_return() refuses and the dput() warns with d_lock held, unless a reference was taken in between, which it then takes: `HeldCounted`, `NoRefOnDead`, `NoBalancedWarn` | `XPUT_AT`, `THEFT`: the decrement is taken back, and until then the count is one too low: `FreezeHeld`, `ImbWarned`, `ImbRestored`, `HeldCounted`, `NoRefOnDead`, `NoBalancedWarn`, and a freezer that looks at it then takes an idle dentry for busy: `Reaped`, `NotLost`. `SLOW_ORDER`: with the two tests of fast_dput_slowpath() the other way around it isn't warned about for a count below zero either |
| the decrement of dput() leaves a count alone that shows no reference | (lockref_put_return() does, and fast_dput() looks again with d_lock held) | `PUT_COND`: no code of the series. As a cmpxchg loop that warns at once it leaves nothing of the row above but the dput() that takes a reference of another task. With the second look of the base its window is back. See the section below |

The layouts (in both specifications; a task is one of the kinds of
`Program`):

| Layout | Tasks |
|---|---|
| `walk_kill` | an RCU path walk, the last dput() and a d_walk() that collects and kills |
| `stash_kill` | stashed_dentry_get() next to the last dput() of the stashed dentry |
| `alias_dance`, `alias_stash` | the alias list holds i_lock while the last dput() wants to kill, next to a walk or the stash |
| `ialias` | a plain dget() under i_lock of an alias that may be idle, as ceph's d_find_primary() does it at 64d0b2eb8742, next to the last dput() and a d_walk() |
| `delete`, `delete_hold`, `delete_lookup` | d_delete() next to a walk, a holder that clones, a walk and `__d_lookup()` |
| `afs`, `afs_put` | afs_unlink() next to a walk, and with a second holder |
| `lru`, `lru_walk`, `lru_two` | the LRU walk next to the last dput(), a walk, two holders |
| `kill_race` | a walk, the LRU walk, the last dput() and d_walk() at once |
| `list_kill`, `walk_collect` | a dentry is killed while it sits on somebody's shrink list; a walk takes it off one |
| `victim` | select_collect2() finds the dentry on another shrink list or dying |
| `lookup_kill`, `lookup_drop` | `__d_lookup()` next to a kill, and next to d_drop() |
| `parallel`, `parallel_lru`, `parallel_del` | the lookup of `__d_alloc_parallel()` in the hash and its retry, next to a kill by the last dput(), by the LRU walk, and next to d_delete() |
| `parallel_loop`, `parallel_loop_lru` | the same lookup going around until it has the dentry or finds none |
| `retain` | two holders of a dentry that isn't on the LRU |
| `norcu`, `norcu_hold` | a DCACHE_NORCU dentry: the alias list next to the last dput() |
| `parent`, `parent_twice` | dget_parent(), the last child going and a holder; two dget_parent() of one task that both come too late |
| `prune`, `discard`, `aliash`, `negative` | d_prune_aliases(), d_make_discardable(), d_find_alias(), a negative dentry |
| `discard_put`, `discard_drop`, `discard_delete` | d_make_discardable() of a dentry that somebody else holds: next to their last dput(), after their d_drop(), and in front of their d_delete() with a walk coming for it |
| `many` | a holder with eight references and the LRU walk |
| `late` | three walks that come too late for a dentry that is killed |
| `mix2`, `mix3`, `mix4` | every mix of two and three of the eighteen kinds of tasks from six initial states, and every mix of four of the six that matter most, in one run each |
| `mix3_norcu` | every mix of three of the kinds that may touch a DCACHE_NORCU dentry |

`atomic-count/` has eight kinds of tasks that the base doesn't have, the
six other callers of d_lock_frozen() and two lookups that revalidate,
and these layouts for them:

| Layout | Tasks |
|---|---|
| `afsmv`, `afsmv_put` | afs_rename() of its target next to a walk, and with another holder |
| `nfsul`, `nfsul_look`, `nfsul_put`, `nfsmv` | nfs_unlink() and nfs_rename() next to a lookup that revalidates: one that leaves RCU mode, one that comes through `__d_lookup()`, and with another holder |
| `ovl`, `ovl_two` | ovl_lookup_positive_unlocked() of a negative dentry next to a walk, and two of them |
| `cifs`, `cifs_look`, `cifs_put` | `__cifs_unlink()` next to the same lookups |
| `fuse_put`, `fuse_walk`, `fuse_two`, `fuse_kill`, `fuse_lru` | fuse_dentry_tree_work() next to the last dput(), a walk, a holder and a walk, a d_walk() that kills, and the LRU walk |
| `five_freezers`, `five_delete`, `five_fuse`, `six_freezers` | five and six tasks: the LRU walk, a d_walk(), one or two walks and two holders; d_delete() or fuse's work in place of the d_walk() |
| `mixc2`, `mixc3_<kind>` | every mix of two of all twenty-six kinds from eight initial states, and of three with one of the eight |
| `mix5` | every mix of five of walk, put, shrink and collect |

Three things can be laid over a layout in both models: `SB` lets the
stores to d_flags of whoever holds d_lock sit in a store buffer until
the lock is dropped or the holder does a read-modify-write that orders
them, a fully ordered or a release one (the `sb_*` configurations),
`PRIO` gives one task priority over the others, so that they only run
while it sleeps or waits for a lock (the `prio_*` configurations), and
fairness (`live_*`).

In both models a reference is taken with a relaxed read-modify-write.
It is dropped with a relaxed one in the base and with a release one in
the series, which orders what comes before it and not what comes after.
What is read next sits behind an smp_rmb(): d_seq after a get, d_flags
after a put. That read isn't ordered after the write of the get or the
put, and the models let it come first as long as nothing else writes the
word in between (`GET_ORDER`, `PUT_ORDER`).

## A dput() for a reference that nobody holds

Both models have a task that calls dput() without holding a reference
(`xput`), and a holder that calls it twice (`put2`). These properties
are asked of the configurations that have one (`imb_*` in both `tla/`
directories):

| Property | Means | lockref-count | atomic-count |
|---|---|---|---|
| `ImbWarned` | such a dput() that finds no reference in the count is warned about | holds: by that dput(), or by the dput() of the reference it took | fails if the count is frozen at zero: the decrement wraps it around to the largest count and fast_dput() sees a count above zero |
| `ImbRestored` | when everything is quiet the count is the number of references again | holds | fails: the count stays wrapped, or it ends frozen at zero or one too high |
| `HeldCounted` | until then every task that holds a reference is in the count | fails for a reference that was taken between lockref_put_return() and spin_lock() | fails for a reference that was taken between the decrement and the increment that puts it back |
| `NoBalancedWarn` | and no dput() of a reference that is held is warned about | fails for the dput() of that reference | fails for the dput() of that reference |
| `FreezeHeld` | (above) | (no freeze) | fails: an unfreeze clears the sign bit of -1, and the increment makes the count frozen at zero |
| `Reaped`, `NotLost` | (above) | hold | fail: fuse's work and the LRU walk look at the count while it is -1 and take an idle dentry for busy |

In the base the count is never wrong by itself. lockref_put_return()
refuses a count of zero, and fast_dput() then takes d_lock and warns if
the count is still zero or dead. A reference that was taken in between
is in the count by then, and the dput() takes it. With the atomic count
the decrement is done before anybody looks, so the count is one too low
until it is put back, and a freeze, an unfreeze, a get or a kill in
that time each make something else of it.

`atomic-count/` has the decrement of the base as a switch (`PUT_COND`),
which is no code of the series: a cmpxchg loop that leaves a count
alone that shows no reference. If it warns at once nothing of the table
is left. Every property holds next to a freezer, a walk, a
`__d_lookup()` and a kill, for a dead count, and in the mix of the
dput() with one task of any kind (`imb_cond_*`). What stays is the
dput() that comes while another task holds a reference, which nothing
can tell from a balanced one (`imb_cond_theft`). With the second look
of the base under d_lock its window is back (`imb_lock_*`).

## What the models cover

Every function of fs/dcache.c and include/linux/dcache.h at 92389007fe2d
that reads or changes the count of a dentry, that calls one of the
helpers of the count, or that the series changes, with the steps that
stand for it in each model. The steps are from the three `codemap.tsv`,
where each has its lines and a hash of its function. "new" and "changed"
are against 998ad22a8d41, where the patches for the count start.
d_add_ci() and `__d_obtain_alias()` only take and drop references of
their own with dget() and dput(). Note that 9939985545d4 and
92389007fe2d aren't part of the series as it was sent and will be folded
into it so their ids will change.

**The count**

| Function | Series | lockref-count | atomic-count | tree | Not modelled, because |
|---|---|---|---|---|---|
| `D_COUNT_FROZEN` | new |  | `FROZEN` |  |  |
| `D_COUNT_DEAD_MIN` | new |  | `DeadLo` |  |  |
| `D_COUNT_DEAD` | new |  | `DEAD` |  |  |
| `D_COUNT_DEAD_MAX` | new |  | `DeadHi` |  |  |
| `__d_count_frozen()` | new |  | `IsFrozen` |  |  |
| `__d_count_dead()` | new |  | `IsDead` |  |  |
| d_count() | changed | `Refs` | `Refs`, `Lru2`, `Col2` | `Cnt` |  |
| d_dead() | new |  | `IsDead` |  |  |
| d_idle() | new |  | `Idle` | `Idle` |  |
| d_count_freeze() | new |  | `Or`, `Del3` |  |  |
| d_count_unfreeze() | new |  | `AndNot`, `Unfreeze`, `Del5` |  |  |
| d_lock_frozen() | new |  | `Del2`, `Del3`, `Afs1` +11 |  |  |
| d_unlock_frozen() | new |  | `Del5`, `Afs4`, `Amv4` +4 |  |  |
| d_count_freeze_if_zero() | new |  | `Kill1`, `KillBusy`, `Kill6` | `Kill1`, `Kill1u` |  |
| d_mark_dead() | new |  | `KillDead` | `Kill3` |  |
| `__d_init()` | changed | `Init` | `Init` | `Init` |  |

**Taking a reference**

| Function | Series | lockref-count | atomic-count | tree | Not modelled, because |
|---|---|---|---|---|---|
| dget() | changed | `Dget`, `IAlias2` | `Dget` | `Splice4` |  |
| dget_dlock() | changed | `AliasH3` | `Lookup3` |  |  |
| dget_not_dead() | new |  | `Get` | `Get` |  |
| dget_not_dead_slowpath() | new |  | `GetSlow`, `GetLock`, `GetLocked` +1 | `GetSlow`, `GetLock`, `GetLocked` |  |
| dget_alias_ilocked() | changed | `Get`, `GetNorcu`, `Alias1` | `Get`, `GetNorcu`, `Alias1` | `Splice1` |  |
| dget_parent() | changed | `Get`, `GetOut`, `Stash2` +1 | `Get`, `GetOut`, `Stash2` +1 | `Parent0`, `Parent1`, `Parent3` +5 |  |
| `__d_find_dir_alias()` | changed |  |  | `Splice1`, `SpliceFail` |  |
| `__d_find_any_alias()` |  | `Alias1` | `Alias1` |  |  |
| d_find_any_alias() |  | `Alias1`, `Alias3`, `Alias4` | `Alias1`, `Alias3`, `Alias4` |  |  |
| `__d_find_alias()` |  | `AliasH2`, `AliasH3` | `AliasH2`, `AliasH3` |  |  |
| d_find_alias() |  | `AliasH1` | `AliasH1` |  |  |
| `__d_lookup_rcu()` |  | `Walk1`, `Par1` | `Walk1`, `Par1` | `Walk1`, `Walk2`, `Walk3` +3 |  |
| `__d_lookup()` | changed | `Lookup1`, `Lookup2`, `Lookup3` | `Lookup1`, `Lookup2`, `Lookup3` | `Look1`, `Look2`, `Look3` |  |
| `__d_alloc_parallel()` | changed | `Get`, `GetOut`, `Par1` +2 | `Get`, `GetOut`, `Par1` +2 | `Par1`, `Par3`, `ParRetry` +5 |  |
| d_wait_lookup() |  |  |  | `Par8` |  |
| `__d_lookup_unhash()` |  |  |  | `Add2` |  |
| `__d_lookup_unhash_wake()` |  |  |  | `LookupDone` |  |
| d_make_persistent() |  |  |  |  | dget_dlock() by a holder with d_lock held: the reference that d_make_discardable() drops. A holder that takes a second reference is in the models as `hold` |

**Dropping one, and the kill**

| Function | Series | lockref-count | atomic-count | tree | Not modelled, because |
|---|---|---|---|---|---|
| dput() | changed | `PutDec` | `PutDec` |  |  |
| fast_dput() | changed | `PutDec`, `PutWait`, `PutUnder` +5 | `PutDec`, `PutHashed`, `PutDecQ` | `PutDec`, `PutLook`, `PutLock` +1 |  |
| fast_dput_slowpath() | new |  | `PutWarn`, `PutFrozen`, `PutLocked` +2 | `PutDec`, `PutLock`, `PutLocked` |  |
| retain_dentry() |  | `PutFlags`, `PutHashed`, `Retain` +1 | `PutFlags`, `PutHashed`, `Retain` +1 | `Keep`, `Retained`, `PutLook` |  |
| finish_dput() |  | `Retain`, `Lput3` | `Retain`, `Lput3` | `KillUp` |  |
| lock_for_kill() | changed | `Kill1`, `Kill3`, `Kill4` +2 | `Kill1`, `KillBusy`, `Kill3` +3 | `Kill1`, `Kill2`, `Kill2a` +1 |  |
| dentry_kill() | changed | `Kill1`, `KillDead`, `KillDetach` +4 | `Kill1`, `KillDead`, `KillDetach` +4 | `Kill3`, `Kill4`, `Kill5` +3 |  |
| dentry_unlist() |  | `KillUnlist`, `Lput1` | `KillUnlist`, `Lput1` | `Kill7` |  |
| dentry_unlink_inode() | changed | `KillDetach`, `Del4`, `Del5` | `KillDetach` | `Kill4` |  |
| `__dentry_unlink_inode()` | new |  | `KillDetach`, `Del4` | `Kill4` |  |
| dentry_iput() | new |  |  |  | ->d_iput() or iput() of the inode behind the unlocks: the models end where the dentry is negative and the locks are dropped |
| dentry_free() | changed | `Free` | `Free` | `Kill7` |  |
| `__d_free()` |  | `Gone` | `Gone` |  |  |
| d_make_discardable() | changed | `Discard1` | `Discard1`, `Discard2`, `Discard3` |  |  |
| dput_to_list() |  |  |  |  | fast_dput() and `__move_to_shrink_list()` are modelled; the two in a row for a private list, and the secondary root, aren't |
| d_add_waiter() |  | `Col6` | `Col6` |  |  |
| d_complete_waiters() |  | `Col7` | `Col7` |  |  |

**Parents and children**

| Function | Series | lockref-count | atomic-count | tree | Not modelled, because |
|---|---|---|---|---|---|
| d_add_child() | changed |  |  | `Kids` |  |
| d_del_child() | changed | `Lput1` | `Lput1` | `Kids` |  |
| d_alloc() |  |  |  | `Init` |  |
| d_duplicate() |  |  |  |  | d_alloc() for a rename: a new dentry on the list of its parent, as d_alloc() |
| d_detach_cursor() | changed |  |  |  | a cursor leaves the list of children with d_del_child() and the warning that its caller holds the parent, as in `__d_move()`; cursors aren't modelled |

**The LRU and the shrinkers**

| Function | Series | lockref-count | atomic-count | tree | Not modelled, because |
|---|---|---|---|---|---|
| dentry_lru_isolate() | changed | `Lru1`, `Lru2`, `Lru4` +1 | `Lru1`, `Lru2`, `Lru3` +3 | `Lru1`, `Lru2`, `Lru3` +1 |  |
| shrink_dentry_list() |  | `ListLock`, `ListDel` | `ListLock`, `ListDel` | `Lru5` |  |
| shrink_kill() |  | `ListDel` | `ListDel` | `Kill8` |  |
| `__move_to_shrink_list()` | changed | `Col2`, `Prune3` | `Fuse6`, `ColMove`, `ColVictim` +1 |  |  |
| d_lru_add() |  | `Retain` | `Retain` |  |  |
| d_lru_del() |  | `KillDetach` | `KillDetach` |  |  |
| d_shrink_add() |  | `Col2` | `ColMove` |  |  |
| d_shrink_del() |  | `ListDel` | `ListDel` |  |  |
| d_lru_isolate() |  | `Lru4` | `Lru4` |  |  |
| d_lru_shrink_move() |  | `Lru6` | `Lru6` |  |  |
| d_prune_aliases() |  | `Prune1`, `Prune2`, `Prune3` | `Prune1`, `Prune2`, `Prune3` |  |  |
| d_walk() |  | `Col1`, `Col3` | `Col1`, `Col3` |  |  |
| select_collect() | changed | `Col2` | `Col2`, `ColMove` |  |  |
| select_collect2() | changed | `Col4` | `Col4`, `ColVictim` |  |  |
| shrink_dcache_tree() | changed | `Col2`, `Col4`, `Col5` +2 | `ColMove`, `Col4`, `Col5` +2 |  |  |
| find_submount() |  |  |  |  | dget_dlock() of a dentry that d_walk() found on its parent's list with both locks held; d_walk() isn't modelled |
| d_next_sibling_sched() |  |  |  |  | reads d_count() for d_walk(); d_walk() isn't modelled |

**Rename, d_splice_alias(), d_add()**

| Function | Series | lockref-count | atomic-count | tree | Not modelled, because |
|---|---|---|---|---|---|
| `__d_move()` | changed |  |  | `Move1`, `Move2`, `Move3` +10 |  |
| d_move() |  |  |  | `MoveLock`, `MoveUnlock` |  |
| d_exchange() |  |  |  | `MoveLock`, `MoveUnlock` |  |
| `__d_unalias()` |  |  |  | `Splice5` |  |
| d_splice_alias_ops() |  |  |  | `Splice0`, `Splice1`, `Splice2` +4 |  |
| `__d_add()` |  |  |  | `Add1`, `Add2` |  |
| `__d_instantiate()` |  |  |  | `Add2` |  |

**Unlink and invalidation**

| Function | Series | lockref-count | atomic-count | tree | Not modelled, because |
|---|---|---|---|---|---|
| d_delete() | changed | `Del1`, `Del2`, `Del3` +2 | `Del1`, `Del2`, `Del4` +1 |  |  |
| d_delete_drop() |  | `Del4` | `Del4` |  |  |
| d_invalidate() |  |  |  | `Inval1`, `Inval2` |  |
| `__d_drop()` |  | `KillDetach`, `Del4`, `Drop` | `KillDetach`, `Del4`, `Drop` +2 | `Kill3` |  |
| d_drop() |  | `Drop` | `Drop` |  |  |

**Umount**

| Function | Series | lockref-count | atomic-count | tree | Not modelled, because |
|---|---|---|---|---|---|
| select_collect_umount() | changed |  |  |  | umount: drops the reference of a persistent dentry with d_lock held when nobody else can hold dentries of the filesystem |
| umount_check() | changed |  |  |  | umount: reads the count for a message |
| do_one_tree() | changed |  |  |  | umount |
| shrink_dcache_for_umount() | changed |  |  |  | umount, and the secondary roots |

**Outside fs/dcache.c: the callers of the helpers of the count**

| Function | lockref-count | atomic-count | tree | Not modelled, because |
|---|---|---|---|---|
| afs_unlink() in fs/afs/dir.c | `Afs1`, `Afs2`, `Afs3` +1 | `Afs1`, `Afs3`, `Afs4` |  |  |
| afs_rename() in fs/afs/dir.c |  | `Amv1`, `Amv3`, `Amv4` |  |  |
| positive_after() in fs/autofs/expire.c |  |  |  | dget_dlock() of a child found on its parent's list with both locks held |
| autofs_lookup_active() in fs/autofs/root.c |  |  |  | dget_dlock() with d_lock held of a dentry on a list of the filesystem, after a look at d_count() |
| autofs_lookup_expiring() in fs/autofs/root.c |  |  |  | the same |
| __dcache_find_get_entry() in fs/ceph/dir.c |  |  |  | dget_not_dead() of a dentry from ceph's readdir cache; its caller looks again under d_lock. From reading |
| __dentry_leases_walk() in fs/ceph/dir.c |  |  |  | d_dead() with d_lock held |
| ceph_wait_on_conflict_unlink() in fs/ceph/mds_client.c |  |  |  | dget_dlock() with d_lock held of a dentry in a hash of the filesystem |
| d_find_primary() in fs/ceph/mds_client.c | `IAlias1`, `IAlias2`, `Alias3` | `Alias1`, `Alias3` |  |  |
| detach_attrs() in fs/configfs/dir.c |  |  |  | dget_dlock() of a child with both locks held |
| find_acceptable_alias() in fs/exportfs/expfs.c |  |  |  | dget_alias_ilocked() under i_lock: the alias walk of the single-dentry models (`alias`), by another caller |
| fuse_dentry_tree_work() in fs/fuse/dir.c |  | `Fuse1`, `Fuse2`, `Fuse3` +4 |  |  |
| scan_positives() in fs/libfs.c |  |  |  | dget_dlock() of a child with both locks held |
| find_next_child() in fs/libfs.c |  |  |  | the same |
| stashed_dentry_get() in fs/libfs.c | `Get`, `GetOut`, `Stash1` +1 | `Get`, `GetOut`, `Stash1` +1 |  |  |
| stash_dentry() in fs/libfs.c |  |  |  | dget_not_dead() of the stashed dentry, as stashed_dentry_get() (`stash`) |
| __legitimize_path() in fs/namei.c | `Get`, `Walk2`, `GetPeek` | `Get`, `Walk2`, `GetPeek` | `Walk6`, `Walk9` |  |
| try_to_unlazy_next() in fs/namei.c | `Get`, `GetOut`, `Walk2` +1 | `Get`, `GetOut`, `Walk2` +1 | `Walk6`, `Walk8`, `Walk9` +1 |  |
| nfs_unlink() in fs/nfs/dir.c |  | `Nfs1`, `Nfs3`, `Nfs4` +1 |  |  |
| nfs_rename() in fs/nfs/dir.c |  | `Nfs1`, `Nfs3`, `Nfs4` +1 |  |  |
| ocfs2_find_local_alias() in fs/ocfs2/dcache.c |  |  |  | dget_dlock() with d_lock held in a walk of the aliases under i_lock |
| ovl_lookup_positive_unlocked() in fs/overlayfs/namei.c |  | `Ovl1`, `Ovl2`, `Ovl4` +1 |  |  |
| __cifs_unlink() in fs/smb/client/inode.c |  | `Cifs1`, `Cifs2`, `Cifs3` +2 |  |  |

Outside fs/dcache.c d_count() is read in 15 places of 13 files. They
look at the count and don't change it, and no model has them. The looks
that afs_rename(), `__cifs_unlink()`, nfs_unlink() and nfs_rename() had
were four more. The series makes them freezes, which are in the table
above, and the looks as they were are in the litmus tests (`DREF-S1`,
`DREF-S2` and `DREF-U6m` in
[`atomic-count/litmus/`](atomic-count/litmus/)).

What no model here shows:

- That the steps are the code. The code maps say which lines a step
  stands for and flag a function that changed. Whether a step does what
  its lines do is from reading.
- More than the configurations: one dentry, or six with one task that
  moves them, up to four tasks, a count of a few references.
- Weak memory beyond the litmus tests, which have one shape and two to
  four processes each, and beyond the three places where the
  single-dentry models have it. The tree model is sequentially
  consistent.
- What a compiler does to plain accesses, and an architecture: the
  litmus tests ran under the kernel's memory model only.
- The code that isn't modelled: umount, d_walk() and its callers, the
  cursors of libfs, the secondary roots, the hash chains as lists,
  i_dir_seq, the filesystems that look at d_count().
