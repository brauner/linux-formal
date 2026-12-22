# The TLA+ model of the count in a tree of dentries

`DentryTree.tla` is six dentries, the code of fs/dcache.c and fs/namei.c
that moves them, looks them up, takes and drops references to them and
kills them, and up to six tasks that run it. `COUNT` picks the count:
`"lockref"` is the code at 64d0b2eb8742, `"atomic"` the series at
92389007fe2d. [`../README.md`](../README.md) says what the model is for
and what it found. Note that 9939985545d4 and 92389007fe2d aren't part
of the series as it was sent and will be folded into it so their ids
will change.

A step is one access to something that another task can see, or a
stretch under locks that nobody can look into. A get and a put are one
step: an atomic operation, or with the lockref a cmpxchg that only goes
through while d_lock is free. With the lockref a get or a put that finds
the lock held waits for it, and the get is then one step with the lock,
which is the same as taking the lock, changing the count and dropping
the lock. `__d_move()` is fourteen steps: the four locks, the two
write_seqcount_begin(), the stores to d_parent, the names and the hash
as one step (nobody reads them without d_seq or one of the locks), each
d_add_child() and d_del_child() with its change of the parent's count as
a step of its own, the warning, `__d_rehash()` with the two
write_seqcount_end(), and the unlocks.

A task runs the operations of its kind one after the other. An
operation can put more in front of what the task still has to do: a
walk that took references drops them, dget_parent() whose check of
d_seq failed drops the parent and runs its second half, a lookup that
has to try again does.

## The steps

| Code | Steps |
|---|---|
| dget_not_dead(); lockref_get_not_dead(), lockref_get_not_zero() | `Get`, and for the atomic count dget_not_dead_slowpath(): `GetSlow` (unfrozen in the meantime), `GetLock`, `GetLocked` |
| fast_dput(), fast_dput_slowpath() | `PutDec`, `PutLook` (retain_dentry(dentry, false)), `PutLock`, `PutLocked` |
| finish_dput(), dentry_kill(), shrink_kill() | `Kill1` (lock_for_kill(): d_count_freeze_if_zero(), or the look at the lockref), `Kill1u` (unfreeze of a busy dentry), `Kill2`, `Kill2a`, `Kill2b` (i_lock by trylock, or the two locks in order under rcu_read_lock()), `Kill3` (d_mark_dead(), off the LRU, `__d_drop()`), `Kill4` (dentry_unlink_inode()), `Kill5`, `Kill6` (d_lock of the parent and of the dentry), `Kill7` (dentry_unlist() with d_del_child(), dentry_free()), `Kill8` (the look at the parent), `KillUp` (retain_dentry(parent, true) in finish_dput()) |
| d_move(), d_exchange(), `__d_move()` | `MoveLock`, `Move1` to `Move13`, `MoveUnlock` |
| d_splice_alias() | `Splice0` to `Splice5`, `Splice7`, `SpliceFail`; `__d_add()`: `Add1`, `Add2` |
| the RCU walk: `__d_lookup_rcu()`, lookup_fast(), try_to_unlazy_next(), `__legitimize_path()`, try_to_unlazy() | `Walk0` to `Walk4`, `Walk6`, `Walk8`, `Walk9`, `WalkOut`, `WalkNone` |
| dget_parent() | `Parent0`, `Parent1`, `Parent3`, `Parent3f` (the first half), `Parent5` to `Parent8` (the second) |
| `__d_lookup()` | `Look1` to `Look3` |
| `__d_alloc_parallel()`, d_wait_lookup(), d_lookup_done() | `Par1` to `Par9`, `ParRetry`, `LookupDone` |
| d_invalidate() | `Inval1`, `Inval2` |
| dentry_lru_isolate(), shrink_dentry_list() | `Lru1` to `Lru5` |

## Switches

`COUNT` is the count. The others are the protections, on by default.
What TLC finds without each is in Results.

| Switch | The protection |
|---|---|
| `KILL` | `"freeze"`: lock_for_kill() freezes an idle count with d_count_freeze_if_zero(). `"look"`: it looks at the count, as it does with the lockref |
| `LOOK_PARENT` | `"after"`: dentry_kill() looks at the count of the parent after d_del_child(). `"before"`: the look comes first |
| `PUT_WAIT` | `"last"`: fast_dput_slowpath() takes d_lock for a frozen count only if the decrement left no reference in it, and with one left the put is done. `"always"`: it takes d_lock for every frozen count, as the first version of the series had it. `"never"`: it is done for every frozen count |
| `FIX_CHILD_REF` | a parent holds a reference while it has children |
| `FIX_CHILD_PUT` | d_del_child() drops it with the last child |
| `FIX_KILL_UP` | dentry_kill() hands a parent that it left idle to its caller |
| `FIX_MOVE_PIN` | d_splice_alias() holds the old parent across `__d_unalias()` |
| `FIX_MOVE_SEQ` | `__d_move()` writes d_seq of both dentries |
| `FIX_MOVE_LOCKS` | `__d_move()` holds d_lock of the parents |
| `FIX_WALK_SEQ` | the path walk and `__d_alloc_parallel()` check d_seq of the dentry after their get |
| `FIX_PARENT_SEQ` | dget_parent() checks d_seq after its get |
| `FIX_PARENT_RECHECK` | dget_parent() looks at d_parent again under the parent's d_lock |
| `FIX_SPLICE_REF` | d_splice_alias() takes a reference to the alias under i_lock |
| `FIX_PAR_DEAD` | `__d_alloc_parallel()` checks d_dead() before it takes a dentry from the in-lookup hash |
| `FIX_PAR_RECHECK` | and looks at the dentry again after d_wait_lookup() |

`COLD`, `NOLRU` and `PIN` are the dentries that start without
DCACHE_REFERENCED, off the LRU, and held by somebody for good.
`TRACK_HIST` records the witnesses.

## Configurations

`./gen-cfgs.py` writes them, 366 in all. Every scenario is written
twice, `lr_*` with the lockref and `at_*` with the atomic count. The
first line of a `.cfg` says what has to come out and the second which
property has to fail.

| Name | What |
|---|---|
| `fixed_<scenario>` | every protection on, all properties |
| `live_<scenario>` | `Terminates` under weak fairness |
| `no_<protection>` | one protection off, or done another way |
| `witness_<case>` | a case that has to be reached: the property that says it isn't has to fail |

The kinds of tasks:

| Kind | What the task does |
|---|---|
| `mv` | d_move() of A onto B across two directories by a holder of A, B, P and Q, who drops the four references afterwards |
| `mvs` | the same with A and B in P |
| `xc`, `xc2` | d_exchange() of A and B; and the exchange back |
| `sp`, `sps` | d_splice_alias() of the directory inode for B, the dentry of a lookup in Q; in P |
| `wpa`, `wqb`, `wpb`, `wac` | the RCU walk of a in P, of b in Q, of b in P, of c in A, with try_to_unlazy_next() |
| `ipa`, `iqb`, `iac` | the same with a step into the dentry and try_to_unlazy() |
| `ga`, `gb`, `gc` | dget_parent() of A, B, C by a holder |
| `lpa`, `lqb`, `lpb`, `lac` | `__d_lookup()` of a in P, b in Q, b in P, c in A by a holder of the directory |
| `aqb`, `apb` | `__d_alloc_parallel()` of b in Q, in P, by a holder of the directory |
| `va`, `vb` | d_invalidate() of A, of B, by a holder |
| `pa`, `pb`, `pp`, `pq`, `pc` | a holder of A, B, P, Q, C that drops its reference |
| `ra`, `rb`, `rp`, `rq`, `rc` | the LRU walk on A, B, P, Q, C, twice |

The layouts:

| Layout | The tree at the start |
|---|---|
| `cross` | A in P and B in Q, both positive |
| `crossdc` | the same, and P isn't worth keeping |
| `neg` | B is negative |
| `same` | A and B in P |
| `killa`, `killap` | A isn't worth keeping; neither A nor P |
| `spl`, `spldc` | A is a directory with the inode that d_splice_alias() is told, B the new dentry of a lookup in Q; and P isn't worth keeping |
| `splsame` | the same with B in P |
| `splroot` | A is a root that isn't connected |
| `splnone` | no dentry has that inode |
| `inl`, `inlsame`, `inlroot`, `inlnone` | the four with B in the in-lookup hash |
| `crossc`, `killc`, `splc`, `splrootc` | `cross`, `killap`, `spl` and `splroot` with C as a child of A; in `killc` C isn't worth keeping either |

The scenarios:

The scenarios are the rows of the first table of Results: the kinds
of the tasks, the layouts, and the dentries that start without
DCACHE_REFERENCED or off the LRU.

## The code map

`codemap.tsv` names the C code behind every step of `DentryTree.tla` and
behind the operators the steps share: the file, the function, the part
of it that the step does and its lines. A step has two sets of rows:
those of model `atomic` are the series at 92389007fe2d, those of model
`lockref` the code at 64d0b2eb8742. Six steps are in the first set only,
because only the atomic count has them: `GetSlow`, `GetLock`,
`GetLocked`, `Kill1u`, `Lru3` and `SpliceFail`. Every row has a hash of
the whole function, from the comment right above it to its closing
brace. The lines are for people, the hash decides. A step that no kernel
code does has `-`.

Run it on every new state of the code:

    ./codemap.py --repo <kernel tree> --model atomic <the series>
    ./codemap.py --repo <kernel tree> --model lockref <the base>

It prints every function that changed, is gone or was renamed, with the
steps that model it, and exits with 1 then. Check those steps against
their code and change the model or the map where it has to. Then
`--update <new state>` moves the rows there. Against 998ad22a8d41, where
the patches for the count start, the rows of `lockref` flag nothing.

## Running

    ln -s "$(git rev-parse --show-toplevel)/tools/tla2tools.jar" .
    ./gen-cfgs.py               # writes the .cfg files
    ./check.sh at_fixed_move_walk 4     # one configuration, 4 workers
    JOBS=2 ./check-all.sh 4     # all of them, logs/summary.txt
    ONLY='*_no_*' ./check-all.sh        # some of them
    ./collect-traces.sh         # traces/<config>.txt of every violation
    ./show-trace.py logs/<config>.log

Everything ends within seconds but the scenarios of four and more
tasks, the largest of which has 3,550,055 states and takes about a
minute with 8 workers.

In a trace of `traces/` a line is a step: its number, the step, the
task, the dentries that changed, and the tasks with their label and the
references they hold. A dentry is shown as its count (`F` for frozen,
`DEAD`), who holds its d_lock, parent/list it is on, name, hash state,
d_seq, the LRU state with `R` for DCACHE_REFERENCED, the inode and `K`
for DCACHE_DENTRY_KILLED. A task has `*` while it is inside a read-side
section.

## Results

`RESULTS.txt` is the summary of the run and `traces/` has the trace of
every violation. TLC keeps another trace from run to run when it finds
several, so a trace is an example. Where a row tells a story it is the
one of the trace that is here.

All properties hold with every protection on (`fixed_*`), and every
task gets through (`live_*`). The states are those of the lockref and of
the atomic count:

| Scenario | Tasks | Layouts | States, lockref | States, atomic | `live_` |
|---|---|---|---|---|---|
| `dir4_kill` | `pc`, `wac`, `pa`, `rp` | `killc`; P not referenced | 9,233 | 28,418 |  |
| `dir4_move` | `mv`, `wac`, `gc`, `pc` | `crossc`, `killc` | 135,643 | 229,871 |  |
| `dir4_splice` | `sp`, `wac`, `gc`, `pp` | `splc` | 40,013 | 22,088 |  |
| `dir5_move` | `mv`, `wac`, `gc`, `pc`, `rc` | `crossc`, `killc`; C not referenced | 1,930,289 | 3,550,055 |  |
| `dir_kill` | `pc`, `wac`, `pa` | `killc` | 2,087 | 5,838 | yes |
| `dir_kill_parent` | `pc`, `gc`, `wpa` | `killc` | 1,833 | 3,023 |  |
| `dir_move_into` | `mv`, `iac`, `lac` | `crossc` | 5,428 | 4,045 |  |
| `dir_move_lru` | `mv`, `rc`, `ga` | `crossc`; C not referenced | 15,064 | 11,705 |  |
| `dir_move_put` | `mv`, `pc`, `wac` | `crossc`, `killc` | 56,241 | 110,754 |  |
| `dir_move_walk` | `mv`, `wac`, `gc` | `crossc` | 7,525 | 5,742 | yes |
| `dir_splice_lru` | `sp`, `rc`, `wqb` | `splc`; C not referenced | 40,883 | 45,637 |  |
| `dir_splice_put` | `sp`, `pc`, `iac` | `splc` | 2,515 | 2,515 | yes |
| `dir_splice_root` | `sp`, `pc`, `wac` | `splrootc` | 978 | 995 |  |
| `dir_splice_walk` | `sp`, `wac`, `gc` | `splc` | 10,357 | 8,646 |  |
| `dir_xchg_walk` | `xc`, `wac`, `gc` | `crossc` | 3,631 | 2,802 |  |
| `inl4` | `sp`, `aqb`, `wqb`, `ra` | `inl`, `inlnone`; A not referenced | 1,269,857 | 1,012,468 |  |
| `inl4_two` | `sp`, `aqb`, `aqb`, `wpa` | `inl` | 437,636 | 232,390 |  |
| `inl_look` | `sp`, `aqb`, `lqb` | `inl`, `inlnone` | 9,126 | 4,810 |  |
| `inl_lru` | `sp`, `aqb`, `ra` | `inl`; A not referenced | 58,721 | 50,664 | yes |
| `inl_root` | `sp`, `aqb`, `pa` | `inlroot` | 14,961 | 13,105 |  |
| `inl_same` | `sps`, `apb`, `wpa` | `inlsame` | 15,787 | 10,474 |  |
| `inl_two` | `sp`, `aqb`, `aqb` | `inl`, `inlnone` | 18,369 | 12,365 | yes |
| `inl_wait` | `sp`, `aqb`, `wpa` | `inl`, `inlnone` | 22,337 | 16,232 | yes |
| `kill4` | `pa`, `wpa`, `pp`, `rp` | `killa`, `killap`; P not referenced | 20,040 | 29,518 |  |
| `kill4_parent` | `pa`, `ga`, `wpa`, `rp` | `killa`, `killap`; P not referenced | 10,534 | 15,906 |  |
| `kill5` | `pa`, `wpa`, `ipa`, `pp`, `rp` | `killa`, `killap`; P not referenced | 568,056 | 1,417,079 |  |
| `kill6` | `pa`, `wpa`, `ipa`, `pp`, `rp`, `lpa` | `killa`; P not referenced | 2,494,444 | 3,330,769 |  |
| `kill_into` | `pa`, `ipa`, `ga` | `killa`, `killap` | 1,773 | 2,508 |  |
| `kill_look` | `pa`, `lpa`, `rp` | `killa`, `killap`; P not referenced | 2,462 | 2,565 |  |
| `kill_lru` | `pa`, `rp`, `wpa` | `killa`, `killap`; P not referenced | 5,067 | 7,783 | yes |
| `kill_parent` | `pa`, `ga`, `pp` | `killa`, `killap`; P off the LRU | 204 | 246 |  |
| `kill_walk` | `pa`, `wpa`, `pp` | `killa`, `killap` | 2,505 | 3,896 | yes |
| `kill_walk_nolru` | `pa`, `wpa`, `pp` | `killa`, `killap`; P off the LRU | 2,561 | 4,159 |  |
| `move4_dirs` | `mv`, `pp`, `pq`, `wpa` | `cross`, `crossdc`; P, Q off the LRU | 26,214 | 6,646 |  |
| `move4_inval` | `mv`, `va`, `vb`, `wqb` | `cross` | 262,911 | 177,760 |  |
| `move4_kill` | `mv`, `pb`, `wqb`, `pq` | `killa`, `killap`; Q off the LRU | 286,658 | 128,537 |  |
| `move4_lru` | `mv`, `ra`, `rp`, `wpa` | `cross`, `crossdc`; A, P not referenced | 1,353,026 | 2,893,961 |  |
| `move4_mix` | `mv`, `wpa`, `ga`, `lqb` | `cross`, `neg` | 609,534 | 245,314 |  |
| `move4_parent` | `mv`, `ga`, `wqb`, `rp` | `cross`, `crossdc`; P not referenced | 1,095,933 | 1,129,084 |  |
| `move4_put` | `mv`, `pa`, `pb`, `wqb` | `cross`, `crossdc` | 94,047 | 50,318 |  |
| `move4_walk` | `mv`, `wpa`, `wqb`, `pp` | `cross`, `crossdc` | 243,900 | 147,830 |  |
| `move5_lru` | `mv`, `ra`, `rp`, `wpa`, `pp` | `cross`; A, P not referenced | 1,676,959 | 2,431,940 |  |
| `move_into` | `mv`, `ipa`, `iqb` | `cross`, `neg` | 36,476 | 34,630 |  |
| `move_inval` | `mv`, `va`, `vb` | `cross` | 5,107 | 3,332 | yes |
| `move_inval_walk` | `mv`, `va`, `wqb` | `cross`, `neg` | 31,228 | 25,638 |  |
| `move_kill` | `mv`, `pb`, `wqb` | `killa`, `killap` | 54,364 | 55,505 | yes |
| `move_kill_lru` | `mv`, `pb`, `rq` | `killa`; Q not referenced | 2,353 | 2,455 |  |
| `move_kill_put` | `mv`, `pb`, `pq` | `killa`; Q off the LRU | 1,526 | 639 |  |
| `move_look` | `mv`, `lpa`, `lqb` | `cross`, `neg` | 8,250 | 3,490 |  |
| `move_lru` | `mv`, `ra`, `rb` | `cross`, `neg`; A, B not referenced | 16,328 | 17,130 | yes |
| `move_lru_dirs` | `mv`, `rp`, `rq` | `cross`, `crossdc`; P, Q not referenced | 4,325 | 6,137 |  |
| `move_parent` | `mv`, `ga`, `gb` | `cross`, `crossdc` | 29,690 | 22,673 | yes |
| `move_parent_put` | `mv`, `ga`, `pp` | `cross`, `crossdc` | 6,453 | 3,052 |  |
| `move_put` | `mv`, `pa`, `pb` | `cross`, `crossdc` | 2,254 | 1,178 |  |
| `move_walk` | `mv`, `wpa`, `wqb` | `cross`, `crossdc`, `neg` | 95,059 | 97,365 | yes |
| `move_walk_put` | `mv`, `wpa`, `pp` | `cross`, `crossdc` | 5,539 | 3,192 |  |
| `move_walk_putq` | `mv`, `wqb`, `pq` | `cross`, `neg` | 9,476 | 4,216 |  |
| `same_look_put` | `mvs`, `lpb`, `pp` | `same` | 1,830 | 558 |  |
| `same_parent` | `mvs`, `ga`, `gb` | `same` | 6,888 | 3,191 |  |
| `same_walk` | `mvs`, `wpa`, `wpb` | `same` | 26,413 | 21,213 |  |
| `splice4` | `sp`, `ra`, `wpa`, `pp` | `spl`, `spldc`; A not referenced | 825,312 | 1,594,280 |  |
| `splice4_inl` | `sp`, `aqb`, `ga`, `rp` | `inl`; P not referenced | 1,202,340 | 873,459 |  |
| `splice4_parent` | `sp`, `ga`, `wqb`, `rp` | `spl`, `spldc`; P not referenced | 1,419,468 | 1,234,002 |  |
| `splice4_put` | `sp`, `pa`, `pp`, `wqb` | `spl`, `spldc` | 55,407 | 25,811 |  |
| `splice_into` | `sp`, `ipa`, `iqb` | `spl` | 11,530 | 9,416 |  |
| `splice_inval` | `sp`, `va`, `wpa` | `spl` | 39,609 | 42,447 |  |
| `splice_look` | `sp`, `lpa`, `lqb` | `spl` | 3,737 | 1,795 |  |
| `splice_lru` | `sp`, `ra`, `wpa` | `spl`, `spldc`; A not referenced | 181,060 | 320,479 | yes |
| `splice_lru_dir` | `sp`, `rp`, `rq` | `spl`; P, Q not referenced | 9,403 | 11,506 |  |
| `splice_none` | `sp`, `wqb`, `lqb` | `splnone` | 1,456 | 1,255 |  |
| `splice_parent` | `sp`, `ga`, `pp` | `spl`, `spldc` | 15,024 | 13,048 |  |
| `splice_put` | `sp`, `pa`, `pp` | `spl`, `spldc` | 2,711 | 1,560 |  |
| `splice_root` | `sp`, `pa`, `wqb` | `splroot` | 12,273 | 11,802 | yes |
| `splice_root_parent` | `sp`, `pa`, `lqb` | `splroot` | 4,943 | 3,366 |  |
| `splice_same` | `sps`, `wpa`, `wpb` | `splsame` | 12,430 | 9,210 |  |
| `splice_walk` | `sp`, `wpa`, `wqb` | `spl`, `spldc` | 45,436 | 49,008 | yes |
| `xchg2_parent` | `xc2`, `ga`, `gb` | `cross` | 21,341 | 13,354 |  |
| `xchg2_walk` | `xc2`, `wpa`, `wqb` | `cross` | 54,461 | 47,873 |  |
| `xchg4` | `xc`, `wpa`, `gb`, `pq` | `cross` | 44,709 | 18,238 |  |
| `xchg4_twice` | `xc2`, `ga`, `gb`, `wpa` | `cross` | 1,098,693 | 593,557 |  |
| `xchg_lru` | `xc`, `rp`, `rq` | `cross`; P, Q not referenced | 803 | 998 |  |
| `xchg_parent` | `xc`, `ga`, `gb` | `cross` | 7,624 | 4,976 |  |
| `xchg_put` | `xc`, `pp`, `pq` | `cross`, `crossdc` | 530 | 176 | yes |
| `xchg_walk` | `xc`, `wpa`, `wqb` | `cross`, `crossdc` | 31,894 | 27,186 |  |

One protection off, or done another way. Where the two counts differ
the row says so:

| Configuration | Without | Scenario | lockref | atomic |
|---|---|---|---|---|
| `no_child_put` | d_del_child() keeps the reference when the last child goes | `mv` in `cross` | `Ledger` | `Ledger` |
| `no_child_put_kill` | d_del_child() keeps the reference when the last child goes | `pa` in `killa` | `Ledger` | `Ledger` |
| `no_child_ref` | a parent holds no reference for its children | `rp`, `wpa` in `cross`; P not referenced | `ParentAlive` | `ParentAlive` |
| `no_kill_freeze` | lock_for_kill() looks at the count and doesn't freeze it | `pa`, `wpa` in `killa` | - | `NoRefOnDead` |
| `no_kill_freeze_up` | lock_for_kill() looks at the count and doesn't freeze it | `pc`, `wpa` in `killc` | - | `NoRefOnDead` |
| `no_kill_up` | dentry_kill() doesn't hand up a parent that it left idle | `pa` in `killa`; P off the LRU | `NotLost` | `NotLost` |
| `no_kill_up_dc` | dentry_kill() doesn't hand up a parent that it left idle | `pa` in `killap` | `Reaped` | `Reaped` |
| `no_move_locks` | `__d_move()` doesn't hold d_lock of the parents | `mv`, `ga` in `cross` | `ParentRight` | `ParentRight` |
| `no_move_pin` | d_splice_alias() doesn't hold the old parent | `sp` in `spl` | `NoWarn` | `NoWarn` |
| `no_move_pin_held` | d_splice_alias() doesn't hold the old parent | `sp` in `spl` | `MoveHeld` | `MoveHeld` |
| `no_move_pin_lost` | d_splice_alias() doesn't hold the old parent | `sp` in `spl`; P off the LRU | `NotLost` | `NotLost` |
| `no_move_seq_parent` | `__d_move()` doesn't write d_seq | `mv`, `ga` in `cross` | `ParentRight` | `ParentRight` |
| `no_move_seq_walk` | `__d_move()` doesn't write d_seq | `mv`, `wpa` in `cross` | `WalkRight` | `WalkRight` |
| `no_move_seq_xchg` | `__d_move()` doesn't write d_seq | `xc`, `wqb` in `cross` | `WalkRight` | `WalkRight` |
| `no_par_dead` | `__d_alloc_parallel()` takes a dentry from the in-lookup hash without d_dead() | `sp`, `aqb` in `inl` | `NoRefOnDead` | `NoRefOnDead` |
| `no_par_recheck` | `__d_alloc_parallel()` doesn't look again after d_wait_lookup() | `sp`, `aqb` in `inl` | `WalkRight` | `WalkRight` |
| `no_parent_look` | dentry_kill() looks at the parent in front of d_del_child() | `pa`, `pp` in `killa`; P off the LRU | passes | `NotLost` |
| `no_parent_look_dc` | dentry_kill() looks at the parent in front of d_del_child() | `pa`, `pp`, `wpa` in `killap` | passes | `Reaped` |
| `no_parent_recheck` | dget_parent() doesn't look at d_parent again under the lock | `mv`, `ga` in `cross` | passes | `ParentRight` |
| `no_parent_recheck_dead` | dget_parent() doesn't look at d_parent again under the lock | `mv`, `ga` in `crossdc` | passes | `NoRefOnDead` |
| `no_parent_recheck_twice` | dget_parent() doesn't look at d_parent again under the lock | `xc2`, `ga` in `cross` | `ParentRight` | `ParentRight` |
| `no_parent_seq` | dget_parent() doesn't check d_seq | `mv`, `ga` in `cross` | `ParentRight` | `ParentRight` |
| `no_parent_seq_splice` | dget_parent() doesn't check d_seq | `sp`, `ga` in `spl` | `ParentRight` | `ParentRight` |
| `no_put_shortcut` | the dput() that is done when it leaves a reference in a frozen count: it takes d_lock for every frozen count, as the first version of the series had it | `pa`, `rp`, `wpa` in `killa`, `killap`; P not referenced | - | passes |
| `no_put_shortcut4` | the dput() that is done when it leaves a reference in a frozen count: it takes d_lock for every frozen count, as the first version of the series had it | `pa`, `wpa`, `pp`, `rp` in `killa`, `killap`; P not referenced | - | passes |
| `no_put_wait` | the wait of a dput() that took a frozen count to zero: it is done for every frozen count | `pa`, `ipa` in `killa` | - | `Reaped` |
| `no_splice_ref` | d_splice_alias() takes no reference to the alias | `sp`, `ra` in `spl`; A not referenced | `NoUAF` | `NoUAF` |
| `no_splice_ref_parent` | d_splice_alias() takes no reference to the alias | `sp`, `ra` in `spl`; A not referenced | `NoRefOnDead` | `NoRefOnDead` |
| `no_walk_seq` | no check of d_seq behind the get | `mv`, `wpa` in `cross` | `WalkRight` | `WalkRight` |
| `no_walk_seq_into` | no check of d_seq behind the get | `mv`, `ipa` in `cross` | `WalkRight` | `WalkRight` |
| `no_walk_seq_par` | no check of d_seq behind the get | `mv`, `aqb` in `cross` | `WalkRight` | `WalkRight` |
| `no_walk_seq_splice` | no check of d_seq behind the get | `sp`, `wpa` in `spl` | `WalkRight` | `WalkRight` |

The witnesses. "reached" is a violation of the property that says the
case doesn't happen. "never" is a pass:

| Case | Property | Scenario | lockref | atomic |
|---|---|---|---|---|
| `added` | `NoAdded` | `sp` in `splnone` | reached | reached |
| `added_after_kill` | `NoAdded` | `sp`, `ra` in `spl`; A not referenced | reached | reached |
| `dir_killed_up` | `NoKilledP` | `pc`, `pa` in `killc` | reached | reached |
| `dir_walk_ok` | `NoWalkOk` | `mv`, `wac` in `crossc` | reached | reached |
| `get_dead` | `NoGetDead` | `pa`, `wpa` in `killa` | - | reached |
| `get_frozen` | `NoGetFrozen` | `rp`, `wpa` in `cross`; P not referenced | - | reached |
| `get_mid_child` | `NoGetMidChild` | `mv`, `wpa` in `cross` | never | reached |
| `get_mid_dir` | `NoGetMidDir` | `mv`, `wpa` in `cross` | never | reached |
| `get_mid_into` | `NoGetMidChild` | `mv`, `ipa` in `cross` | never | reached |
| `get_mid_none` | `NoGetMidNone` | `mv`, `wpa` in `cross` | never | reached |
| `get_mid_par` | `NoGetMidPar` | `mv`, `aqb` in `cross` | never | reached |
| `get_mid_parent` | `NoGetMidParent` | `mv`, `ga` in `cross` | never | reached |
| `get_mid_splice` | `NoGetMidChild` | `sp`, `wpa` in `spl` | never | reached |
| `get_unfrozen` | `NoGetUnfrozen` | `rp`, `wpa` in `cross`; P not referenced | - | reached |
| `get_waited` | `NoGetWaited` | `rp`, `wpa` in `cross`; P not referenced | - | reached |
| `invalidated` | `NoInvalidated` | `mv`, `va` in `cross` | reached | reached |
| `kill_refused` | `NoKillRefused` | `pa`, `wpa` in `killa` | - | reached |
| `kill_refused_dance` | `NoKillRefused` | `sp`, `ra` in `spl`; A not referenced | reached | reached |
| `killed_b` | `NoKilledB` | `mv` in `cross` | reached | reached |
| `killed_p` | `NoKilledP` | `mv` in `crossdc` | reached | reached |
| `last_child` | `NoLastChild` | `pa` in `killa` | reached | reached |
| `look_found` | `NoLookFound` | `mv`, `lqb` in `neg` | reached | reached |
| `lru_isolated` | `NoLruIsolated` | `rp`, `pp` in `cross`; P not referenced | - | reached |
| `moved` | `NoMoved` | `mv` in `cross` | reached | reached |
| `moved_last` | `NoMovedLast` | `mv` in `cross` | reached | reached |
| `par_found` | `NoParFound` | `sp`, `aqb` in `inl` | reached | reached |
| `par_mismatch` | `NoParMismatch` | `sp`, `aqb` in `inl` | reached | reached |
| `par_none` | `NoParNone` | `sp`, `aqb` in `splnone` | reached | reached |
| `par_retry` | `NoParRetry` | `mv`, `aqb` in `cross` | reached | reached |
| `par_waited` | `NoParWaited` | `sp`, `aqb` in `inlnone` | reached | reached |
| `parent_fast` | `NoParentFast` | `mv`, `ga` in `cross` | reached | reached |
| `parent_idle` | `NoParentIdle` | `pa` in `killa` | reached | reached |
| `parent_kept` | `NoParentKept` | `pa` in `killa` | reached | reached |
| `parent_killed` | `NoKilledP` | `pa` in `killap` | reached | reached |
| `parent_retry` | `NoParentRetry` | `mv`, `ga` in `cross` | reached | reached |
| `parent_slow` | `NoParentSlow` | `mv`, `ga` in `cross` | reached | reached |
| `parent_stale` | `NoParentStale` | `mv`, `ga` in `cross` | never | reached |
| `parent_stale_twice` | `NoParentStale` | `xc2`, `ga` in `cross` | reached | reached |
| `pend_add` | `NoPendAdd` | `ra`, `pa`, `ipa` in `cross`; A not referenced | - | reached |
| `pend_ref` | `NoPendRef` | `ra`, `pa`, `ipa` in `cross`; A not referenced | - | reached |
| `put_busy` | `NoPutBusy` | `pa`, `wpa` in `killa` | reached | reached |
| `put_frozen` | `NoPutFrozen` | `rp`, `pp` in `cross`; P not referenced | - | reached |
| `put_left_kill` | `NoPutLeftKill` | `pa`, `wpa`, `ipa` in `killa` | - | reached |
| `put_left_lru` | `NoPutLeftLru` | `rp`, `pp` in `cross`; P not referenced | - | reached |
| `put_mid` | `NoPutMid` | `mv`, `pp` in `cross` | never | reached |
| `put_mid_moved` | `NoPutMid` | `mv`, `pa` in `cross` | never | reached |
| `put_pend_kill` | `NoPutPendKill` | `pa`, `wpa`, `ipa` in `killa` | - | reached |
| `put_pend_lru` | `NoPutPendLru` | `ra`, `pa`, `ipa` in `cross`; A not referenced | - | reached |
| `retain_lockless` | `NoRetainLockless` | `mv` in `cross` | reached | reached |
| `splice_killed_p` | `NoKilledP` | `sp` in `spldc` | reached | reached |
| `splice_root` | `NoSpliced` | `sp`, `pa` in `splroot` | reached | reached |
| `splice_stale` | `NoSpliceStale` | `sp` in `spl` | reached | reached |
| `spliced` | `NoSpliced` | `sp` in `spl` | reached | reached |
| `target_other` | `NoKilledB` | `mv`, `pb` in `cross` | reached | reached |
| `target_up` | `NoParentIdle` | `mv`, `pb` in `killa` | reached | reached |
| `walk_dead` | `NoWalkDead` | `pa`, `wpa` in `killa` | reached | reached |
| `walk_ok` | `NoWalkOk` | `mv`, `wpa` in `cross` | reached | reached |
| `walk_retry` | `NoWalkRetry` | `mv`, `wpa` in `cross` | reached | reached |
| `xchg_dip` | `NoXchgDip` | `xc` in `cross` | reached | reached |
