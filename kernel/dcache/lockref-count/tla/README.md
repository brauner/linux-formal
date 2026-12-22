# The TLA+ model of the count in a lockref

`DentryLockref.tla` is one dentry with its count in a lockref, the code
of fs/dcache.c, include/linux/dcache.h, lib/lockref.c, fs/namei.c,
fs/libfs.c, fs/afs/dir.c and fs/ceph/mds_client.c at 64d0b2eb8742 that
takes and drops references to it, and up to six tasks that run it.

A step is one access to something that another task can see, or a
stretch under d_lock that nobody can look into. The lockless steps on
the count carry the guard `Unlocked`: the cmpxchg of lib/lockref.c
compares the whole word, so it only goes through while d_lock is free,
and its fallback takes the lock. Both wait for the lock to be free, and
in the model they are one step that does.

The count is scaled from 32 bits to `BITS` bits. With `BITS = 6`, the
default, MAX is 31, MIN -32 and `DEADVAL`, the model's
`__LOCKREF_DEAD_VAL`, is -16. `Wrap()` wraps in two's complement as the
int does. The `wrap_*` configurations have `BITS = 3`: MAX is 3 and
`DEADVAL` -2.

Everything between the two pairs of `shared` markers, the world and the
properties, is the same text as in
[`../../atomic-count/tla/DentryAtomic.tla`](../../atomic-count/tla/DentryAtomic.tla).
`../../check-shared.sh` checks that, and that the layouts of the two
`gen-cfgs.py` are the same.

## Tasks and steps

A task has a kind, and a kind is a program of operations
(`Program`). `K1` to `K6` name the kinds of the six tasks. A kind of
`"any"` stands for every kind in `Kinds`, so that one run goes through
every mix. `START` names the initial states of the dentry (`Inits`):
`cached` (hashed, positive, on the LRU, referenced), `cold` (the same,
not referenced), `nolru`, `negative`, `nocache` (not worth keeping when
idle), `anon` (unhashed, with the stashed pointer on it) and `norcu`
(DCACHE_NORCU).

| Steps | Kernel |
|---|---|
| `Dispatch` | the next operation of a task's program |
| `Get`, `GetOut` | lockref_get_not_dead() of `__legitimize_path()`, try_to_unlazy_next(), stashed_dentry_get() and `__d_alloc_parallel()`, lockref_get_not_zero() of dget_parent(), lockref_get() of dget_alias_ilocked(): the cmpxchg loop or the same under d_lock; rcu_read_unlock() without a reference |
| `GetPeek` | the second read of d_seq of a lookup taken first: the gets of lib/lockref.c are relaxed cmpxchgs, and the smp_rmb() of read_seqcount_retry() orders that read after the read half of the cmpxchg and not after its write half. The look stands in for the read of `Walk2` and `Par2` if nothing wrote the word with the count and the lock before the get (`pk`) |
| `GetNorcu` | dget_alias_ilocked() for DCACHE_NORCU: d_lock and only a count above zero |
| `PutDec`, `PutWait`, `PutUnder` | fast_dput(): rcu_read_lock(), lockref_put_return(); when that gives up spin_lock(), the WARN_ON_ONCE() for a count that is zero or dead, and the decrement under the lock |
| `XputSkip` | the dput() of a task that holds no reference (`xput`, and the second one of `put2`) is `PutDec` like every other. It only comes while the count is what `XPUT_AT` says, and this step is the task that never finds it so |
| `PutFlags`, `PutHashed` | retain_dentry(dentry, false): READ_ONCE() of d_flags, then d_unhashed() and what the flags said |
| `PutPeek`, `PutDecQ` | the same with the look at d_flags taken first: lockref_put_return() is a relaxed cmpxchg, and the smp_rmb() of retain_dentry() orders the look after its read half and not after its write half. The look stands in for `PutFlags` if nothing wrote the word with the count and the lock before the cmpxchg (`pk`), else `PutFlags` looks again |
| `PutLocked`, `PutIdle`, `Retain` | the locked part of fast_dput(): spin_lock(), the count again, retain_dentry(dentry, true) with d_lru_add() or DCACHE_REFERENCED; or on to the kill |
| `Kill1`, `Kill3` to `Kill6` | lock_for_kill(): the count, spin_trylock() of i_lock; when that fails rcu_read_lock(), d_lock dropped, both locks in order, the inode and the count again |
| `KillDead`, `KillDetach` | dentry_kill(): lockref_mark_dead(); then `->d_prune()`, d_lru_del(), `__d_drop()` and dentry_unlink_inode() with the unlocks, all in the d_lock hold of `KillDead` |
| `KillRelock`, `KillUnlist` | spin_lock_nested(), dentry_unlist() with DCACHE_DENTRY_KILLED; a dentry on a shrink list is left to the list's owner |
| `Free`, `Gone` | dentry_free() with its three warnings: call_rcu(), or the free at once for DCACHE_NORCU; the grace period ends when everybody who was inside a read-side section has left it |
| `ListLock`, `ListDel` | shrink_dentry_list(): spin_lock(), d_shrink_del(), then dentry_free() of a killed dentry or shrink_kill() |
| `Walk1`, `Walk2` | `__d_lookup_rcu()`; with the reference read_seqcount_retry() of d_seq |
| `Lookup1` to `Lookup3` | `__d_lookup()`: the hash chain under rcu_read_lock(), spin_lock(), d_unhashed(), dget_dlock() |
| `Par1`, `Par2` | `__d_alloc_parallel()`: `__d_lookup_rcu()`; with the reference the check of d_seq and the dentry is returned, or dput() and again. Kind `parallel` looks twice, `ploop` until it has the dentry or finds none |
| `Dget` | dget() of a holder |
| `Del1` to `Del5` | d_delete(): i_lock, d_lock, `->d_lockref.count == 1`, then dentry_unlink_inode() or `__d_drop()` |
| `Drop` | d_drop() |
| `Afs1` to `Afs4` | afs_unlink(): d_lock, `d_count(dentry) > 1`, the silly rename or `__d_drop()` |
| `Lru1`, `Lru2`, `Lru4`, `Lru6` | dentry_lru_isolate(): spin_trylock(), a busy dentry is taken off the LRU; an idle one is rotated or moved to the shrink list |
| `Col1` to `Col7` | shrink_dcache_tree(): select_collect() and select_collect2() with `__move_to_shrink_list()`, the victim under rcu_read_lock(), shrink_kill() of it or the wait for a dying one |
| `Alias1`, `Alias3`, `Alias4` | d_find_any_alias(): i_lock, dget_alias_ilocked() |
| `AliasH1` to `AliasH3` | d_find_alias() of a non-directory: i_lock, d_lock, `!d_unhashed()`, dget_dlock() |
| `IAlias1`, `IAlias2` | d_find_primary() of ceph: i_lock and a plain dget() of the alias of a directory, which may be idle |
| `Prune1` to `Prune3` | d_prune_aliases(): i_lock, d_lock, `__move_to_shrink_list()` |
| `Stash1`, `Stash2` | stashed_dentry_get(): rcu_dereference() of the stashed pointer under guard(rcu)() |
| `Parent1` | dget_parent() up to its first get: READ_ONCE() of d_parent under rcu_read_lock() |
| `Lput1`, `Lput3` | the last child goes: d_del_child() in dentry_unlist() drops the reference of the parent under its d_lock, dentry_kill() looks at the count and finish_dput() at the rest |
| `Discard1` | d_make_discardable(): d_lock, the decrement, finish_dput() |
| `Flush`, `Wake` | `SB`: the store buffer drains; `PRIO`: the task with priority becomes runnable |

`own[t]` has what a task holds: its references, whether one of them was
validated on a positive dentry, and how deep it is inside read-side
sections. `bad` collects what went wrong and the properties read it.

## Switches

| Constant | On | Off |
|---|---|---|
| `FIX_LOCKREF` | the lockless steps on the count only go through while d_lock is free | they don't look at the lock: `NoRefOnDead`, `SoleUser`, `PositiveStays`, `NotLost` (`no_lockref_*`) |
| `GET_ORDER` | `"rmb"`: the relaxed cmpxchg of the get and the smp_rmb() of read_seqcount_retry(): the second read of d_seq may come before the cmpxchg while nothing writes the word in between | `"none"`: no smp_rmb(), the read may come first whatever happens in between: `PositiveStays`, `WalkSees`. `"full"`: the read comes after a fully ordered cmpxchg. `"acquire"` is `"rmb"` here: the lockref has no second look without the lock |
| `PUT_ORDER` | `"rmb"`: the relaxed cmpxchg of lockref_put_return() and the smp_rmb() of retain_dentry(): the look at d_flags may come before the cmpxchg while nothing writes the word in between | `"none"`: no smp_rmb(), the look may come before the cmpxchg whatever happens in between: `NotLost`. `"full"`: the look comes after a fully ordered cmpxchg |
| `FIX_KILL_RECHECK` | lock_for_kill() looks at the count again after it dropped d_lock for i_lock | `NoRefOnDead` |
| `NORCU_ALIAS` | `"locked"`: dget_alias_ilocked() takes d_lock for a DCACHE_NORCU dentry and only takes a count above zero | `"plain"`: lockref_get(): `NoUAF` |
| `FIX_FREE_LIST` | dentry_kill() leaves a dentry on a shrink list to the owner of the list | `NoUAF`, `NoWarn` |
| `FIX_LOOKUP_HASHED` | `__d_lookup()` checks d_unhashed() under d_lock | `NoRefOnDead` |
| `FIX_RETAIN_LRU` | the lockless retain_dentry() looks at DCACHE_LRU_LIST | `NotLost` |
| `FIX_WALK_SEQ` | the walk checks d_seq after it took its reference | `PositiveStays` |
| `FIX_KILL_BRIDGE` | lock_for_kill() is under rcu_read_lock() while it drops d_lock to take i_lock first | `NoUAF` |
| `FIX_VICTIM_RCU` | select_collect2() takes rcu_read_lock() before it drops d_lock of its victim, and shrink_dcache_tree() drops it once it has d_lock again | `NoUAF` |
| `FIX_PUT_GUARD` | fast_dput() is under rcu_read_lock() from the decrement on | `NoUAF` |
| `FIX_NORCU_CALLERS` | nobody calls d_delete() or afs_unlink() for a DCACHE_NORCU dentry | they are called: nothing breaks here (`no_norcu_callers`) |
| `FIX_ILOCK_CALLERS` | afs_unlink() never meets the plain dget() under i_lock | it does: nothing breaks here, lockref_get() waits for d_lock (`no_ilock_callers`) |
| `NEG_POLICY` | d_delete_drop() says yes, for dentry_negative_policy or a casefolded directory: d_delete() unhashes what it turns negative | it stays hashed |
| `BITS`, `BaseRefs` | the width of the count; references that nobody drops | |
| `SB` | the stores to DCACHE_LRU_LIST and DCACHE_REFERENCED of whoever holds d_lock reach memory when the lock is dropped, or earlier (`Flush`); the lockless retain_dentry() reads memory | every store is seen at once |
| `PRIO` | a task that sleeps until `Wake` and from then on runs whenever it can: the others only take a step while it can't | `"none"` |
| `TRACK_HIST` | record the witnesses | |
| `XPUT_AT` | | the count that a dput() for a reference nobody holds finds: `"idle"` (zero), `"dead"`, or `"any"` of those |
| `THEFT` | | such a dput() also comes while another task holds a reference |

## Properties

The properties and what they mean are in
[`../../README.md`](../../README.md). `Terminates` is checked under weak
fairness of every task (`FairSpec`). With `PRIO` it is checked under
`PrioSpec`, in which a task without priority only has a step while the
one with priority sleeps or has none. TLC checks for deadlock in every
run. `ImbWarned`, `ImbRestored`, `HeldCounted` and `NoBalancedWarn` are
for a dput() that nobody holds a reference for and are only asked of
the `imb_*` configurations.

The witnesses (`witness_*`, with `TRACK_HIST`) are invariants that must
be violated: they say that a case the green runs claim to cover is
reached. A get meets a dead count (`NoGetDead`), and a get of a dentry
found in the hash fails (`NoHashFail`); a put finds d_lock held
(`NoPutLocked`); the lockless retain_dentry() says "nothing to do"
(`NoRetainLockless`) and the locked one puts the dentry on the LRU
(`NoRetainAdd`); lock_for_kill() does the dance (`NoDance`), refuses a
busy dentry (`NoKillRefused`) and finds one busy after the dance
(`NoRecheckBusy`); a dentry is killed (`NoKill`), also on somebody's
shrink list (`NoKillListed`), and freed by the list's owner
(`NoFreeByOwner`) and by the grace period (`NoFreed`); the walk's d_seq
check passes and fails (`NoWalkOk`, `NoWalkRetry`) and
`__d_alloc_parallel()` finds the dentry a second time
(`NoParallelAgain`); d_delete() and afs_unlink() go both ways
(`NoDeleteSole`, `NoDeleteBusy`, `NoAfsSole`, `NoAfsBusy`); the LRU walk
isolates, rotates and moves (`NoLruIsolate`, `NoLruRotate`,
`NoLruMove`); select_collect() moves a dentry, select_collect2() picks a
victim and waits for a dying one (`NoCollectMove`, `NoCollectVictim`,
`NoWaitDying`); d_prune_aliases() moves one (`NoPruneMove`); the alias
list refuses an idle DCACHE_NORCU dentry (`NoNorcuRefused`); and the
plain dget() under i_lock takes an idle dentry (`NoIAliasIdle`).

## Configurations

`gen-cfgs.py` writes them, 150 in all. The first line of a `.cfg` says
what is expected of it, and `check.sh` compares.

| Configurations | What they are |
|---|---|
| `fixed_<layout>` | every protection on, one per layout, all safety properties; `fixed_pinned` has a reference nobody drops, `fixed_negpolicy` has `NEG_POLICY` |
| `mix2`, `mix3`, `mix3_norcu`, `mix4` | every mix of kinds, see [`../../README.md`](../../README.md) |
| `live_<layout>` | `Terminates` under weak fairness |
| `prio_parallel_loop`, `prio_parallel_loop_lru` | `Terminates` with the lookup of `__d_alloc_parallel()` as the task with priority over whoever kills the dentry |
| `sb_<layout>`, `sb_mix2`, `sb_mix3` | with the store buffer |
| `full_<layout>`, `full_mix2`, `full_mix3` | with a fully ordered get and put, which the lockref never had |
| `no_<protection>` | one protection off; the second line of the `.cfg` names the property that must fail |
| `wrap_count`, `wrap_dead`, `wrap_kill` | `BITS = 3`, a holder that takes seven more references and the LRU walk |
| `imb_*` | a dput() for a reference that nobody holds |
| `witness_*` | the witnesses |

## The code map

`codemap.tsv` names the C code behind every step of `DentryLockref.tla`
and behind the operators the steps share, at 64d0b2eb8742: the file, the
function, the part of it that the step does and its lines. Every row has
a hash of the whole function, from the comment right above it to its
closing brace. The lines are for people, the hash decides. A step that
no kernel code does has `-`: the program of a task, the store buffer,
the wakeup of the task with priority.

Run it on every new state of the code:

    ./codemap.py --repo <kernel tree> <new state>

It prints every function that changed, is gone or was renamed, with the
steps that model it, and exits with 1 then. Check those steps against
their code and change the model or the map where it has to. Then
`--update <new state>` moves the rows there.

Against 998ad22a8d41, where the patches for the count start in the
series of [`../../atomic-count/`](../../atomic-count/), it flags
nothing.

## Running

    ln -s "$(git rev-parse --show-toplevel)/tools/tla2tools.jar" .
    ./gen-cfgs.py               # writes the .cfg files
    ./check.sh fixed_lru 4      # one configuration, 4 workers, logs/fixed_lru.log
    JOBS=2 ./check-all.sh 4     # all of them, logs/summary.txt
    ONLY='no_*' ./check-all.sh  # some of them
    ./collect-traces.sh         # traces/<config>.txt of every violation
    ./show-trace.py logs/wrap_kill.log

`check.sh` takes `TLA2TOOLS` (default `./tla2tools.jar`), `TLC_HEAP`
(default 6g), `TLC_METADIR`, `TLC_FP` and `TLC_JAVA`. With `TLC_SKIP=1`
it runs nothing and reads the log that is there. Everything but the
mixes of three and four ends within seconds. Those have 7 to 10
million states each and take one to two minutes with 8 workers.

A trace in `traces/` has one line per state: the step, the task, the
count, who holds d_lock and i_lock, the dentry (`H` hashed, `P`
positive, its list, `R` referenced, `K` killed, `S` stashed, d_seq),
the memory, and per task its label, its references and `*` inside a
read-side section. With `PRIO` every step of a task is called
`PrioNext`, and the labels say which one it was.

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
| `fixed_*` (40) | pass | 40 to 55k | all properties hold in every layout |
| `mix2`, `mix3`, `mix4`, `mix3_norcu` | pass | 119k, 9.5M, 10.3M, 16k | and in every mix of two and three of the eighteen kinds from six initial states, of four of six kinds, and of three of the kinds that may touch a DCACHE_NORCU dentry |
| `live_*` (17) | pass | 96 to 4717 | every task gets through |
| `prio_*` (2) | pass | 170 to 2112 | a lookup that has priority over the killer gets through: lockref_get_not_dead() waits for d_lock and fails once the dentry is off the hash |
| `sb_*` (10) | pass | 96 to 9.8M | a store to d_flags that sits in a store buffer changes nothing: the put that has to see it can't get past d_lock before it |
| `no_lockref_kill`, `no_lockref_kill_stash` | `NoRefOnDead` | | a get between the look of lock_for_kill() and lockref_mark_dead() has a reference to a dead dentry |
| `no_lockref_delete`, `no_lockref_delete_positive`, `no_lockref_afs` | `SoleUser`, `PositiveStays` | | a get after d_delete() or afs_unlink() counted one reference |
| `no_lockref_lru`, `no_lockref_lru_walk` | `NotLost` | | the last dput() next to dentry_lru_isolate(): the put read DCACHE_LRU_LIST before the dentry was taken off the LRU, and it stays idle on no list |
| `no_kill_recheck*` (3) | `NoRefOnDead` | | a reference taken while lock_for_kill() waited for i_lock, by the alias list, the stash and the plain dget() under i_lock |
| `no_norcu_alias` | `NoUAF` | | an idle DCACHE_NORCU dentry is taken off the alias list while the last dput() is on its way to d_lock; it is freed at once under the second put |
| `no_free_list`, `no_free_list_warn` | `NoUAF`, `NoWarn` | | dentry_kill() frees a dentry that is on a shrink list |
| `no_lookup_hashed`, `no_lookup_hashed_drop` | `NoRefOnDead` | | `__d_lookup()` takes a dentry that was killed while it waited for d_lock |
| `no_retain_lru` | `NotLost` | | the lockless retain_dentry() leaves an idle dentry that is on no list |
| `no_walk_seq` | `PositiveStays` | | the walk keeps a dentry that d_delete() turned negative |
| `full_*` (8) | pass | 184 to 7.3M | a fully ordered get and put change nothing |
| `no_get_rmb`, `no_get_rmb_parallel`, `no_get_rmb_afs` | `PositiveStays`, `WalkSees` | | lockref_get_not_dead() without the smp_rmb() of read_seqcount_retry(): the lookup reads d_seq a second time, d_delete() or afs_unlink() acts as the only user and drops d_lock, and the cmpxchg goes through |
| `no_put_rmb`, `no_put_rmb_list` | `NotLost` | | lockref_put_return() without the smp_rmb() of retain_dentry(): the put looks at d_flags, dentry_lru_isolate() or shrink_dentry_list() takes the dentry off its list and drops d_lock, and the cmpxchg goes through |
| `no_put_guard` | `NoUAF` | | fast_dput() without rcu_read_lock(): the dentry is killed and freed between the decrement and the look at d_flags |
| `no_kill_bridge`, `no_victim_rcu` | `NoUAF` | | somebody else kills and frees the dentry while lock_for_kill() waits for i_lock, or before shrink_dcache_tree() has d_lock of the victim |
| `no_norcu_callers`, `no_ilock_callers` | pass | 591, 378 | see Switches |
| `wrap_count`, `wrap_dead`, `wrap_kill` | `Ledger`, `NoRefOnDead`, `KillOnce` | | the fourth reference makes the count negative, the sixth makes it the dead value, the eighth zero, and the LRU walk kills the dentry |
| `imb_lru`, `imb_lru_twice`, `imb_dead` | pass | 246, 394, 112 | a dput() for a reference that nobody holds, next to the LRU walk, as the second dput() of a holder, and for a dead dentry: lockref_put_return() refuses, the dput() takes d_lock, finds the count still zero or dead, warns and changes nothing |
| `imb_c_walk`, `imb_c_lookup` | `HeldCounted` | | a walk or `__d_lookup()` takes a reference between the refusal and the lock. The dput() finds a count of one with the lock held and takes it without a warning, and the task that took the reference holds a dentry with a count of zero |
| `imb_c_kill` | `NoRefOnDead` | | and a d_walk() kills the dentry under that reference |
| `imb_d_walk` | `NoBalancedWarn` | | the dput() of the walk finds a count of zero: it is the one that is warned about |
| `imb_d_count` | pass | 119 | and the count is right at the end: a warning was given and nobody put anything back |
| `imb_theft` | `HeldCounted` | | such a dput() while another task holds a reference takes that reference, and nothing can tell it from a balanced one |
| `witness_*` (30) | violated | | every case is reached |
