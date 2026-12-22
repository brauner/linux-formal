# Formal models of Linux kernel code

These are the formal models I write when I work on or review changes to
the VFS. Most of them are TLA+ specifications checked with TLC. Where
memory ordering matters there are litmus tests for the Linux kernel
memory model as well, run with herd7 under the kernel's model and the
AArch64 and POWER architectural models, and with klitmus7 on hardware.
The C functions of fs/super.c and of one mount series went through
CBMC, that series also through Dartagnan, and its TLA+ model was
validated against real kernel traces. The bitmap code of close_range()
ran as C on every table up to a small size.

The code covered here is concurrent and mostly lockless: reference
counts dropped on several CPUs at once, RCU path walks racing mount and
umount, the coredump rendezvous racing signals, exit and exec. A
reproducer only finds the interleavings it happens to hit. A model
checker goes through all of them for a small configuration. So every
protection the code has becomes a switch in the model. With a switch
off TLC finds the trace the protection is there for. With all of them on
it proves the properties for every interleaving of that configuration.

Many of the models were written to check a series before it was sent
or merged, others to review code that is already in. Along the way they
found bugs in mainline and in the series themselves, listed below.

## Layout

`kernel/` has one directory per subsystem and in it one directory per
model, named for what it models. `kernel/mount/core/` models the mount
code itself, `kernel/mount/gp-on-demand-proposal/` a series that changes
it. A model of a series may carry its own copy of a module of another
model with the series applied, and says so. Inside a model every method
has a directory of its own:

    tla/         TLA+ models, their TLC configurations, traces and results
    litmus/      litmus tests for the Linux kernel memory model
    cbmc/        CBMC harnesses of the C functions
    dat3m/       Dartagnan harnesses of the C functions
    trace/       validation of kernel traces against a TLA+ model
    exhaustive/  the C functions run on every input up to a small size

The README.md of a subsystem lists its models. The README.md of a model
is where to start: it says where the code stands, what the code does
and what the models check, pins the tree, and lists the findings with
what became of each. The README.md of a method directory is the
reference: which model action stands for which function, what the model
leaves out, every switch and property, and every configuration with its
result.

`tools/` is where the jars go, see [`tools/README.md`](tools/README.md).

## Where the code stands

The line under the title of every model's README says where the code
it describes stands:

    mainline            the code is in Linus' tree
    queued for vX.Y     applied to a tree for the next merge window
    proposed            not applied anywhere
    not merged          dropped or replaced, kept as the record

followed by what that means for the model: "as modelled", or what
changed in the code after the model ran. A model of a series that has
landed is a model of mainline as of that series. When a series lands
nothing moves, only that line changes. `git grep '^Status:' kernel`
lists them all.

## The models

File descriptor tables, [`kernel/files/`](kernel/files/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`sync-close/`](kernel/files/sync-close/) | the order in which a dying descriptor table closes its files, against exit, exec and fork | TLA+ | queued for v7.4 |
| [`close-range/`](kernel/files/close-range/) | close_range() with CLOSE_RANGE_EXCEPT and CLOSE_RANGE_CLOEXEC_ONLY, and the clone dup_fd() makes for it | TLA+, exhaustive C | queued for v7.4 |
| [`file-ref/`](kernel/files/file-ref/) | file_ref_t, the reference count of struct file: the rcuref scheme on an atomic_long_t with SLAB_TYPESAFE_BY_RCU recycling, against the fget-rcu lookup, close(), open(), epoll; and the ordering its lockless users need | TLA+, LKMM litmus | mainline, at v7.4-rc1 |

Coredumps, [`kernel/coredump/`](kernel/coredump/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`rendezvous/`](kernel/coredump/rendezvous/) | the coredump rendezvous and the signal, exit, fork, exec and io-wq code around it | TLA+ | queued for v7.4 |

The dcache, [`kernel/dcache/`](kernel/dcache/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`lockref-count/`](kernel/dcache/lockref-count/) | the reference count of a dentry in a lockref next to d_lock, with every way a reference is taken and dropped, the kill, the LRU and the shrink lists, d_delete(), afs_unlink(), the alias list and DCACHE_NORCU; and the count that wraps | TLA+ | mainline, at 64d0b2eb8742 |
| [`atomic-count/`](kernel/dcache/atomic-count/) | the same with the count as an atomic_long_t and a bit that freezes it, over the same world and with the same properties, the ten functions that freeze it, a dput() for a reference that nobody holds, and the ordering its lockless users need | TLA+, LKMM litmus | proposed |
| [`tree/`](kernel/dcache/tree/) | both counts in a tree of dentries: rename and d_splice_alias() next to the path walk, dget_parent(), the lookups, dput() with the kill going up through the parents, and the LRU walk | TLA+ | proposed |

libfs, [`kernel/libfs/`](kernel/libfs/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`offset-readdir/`](kernel/libfs/offset-readdir/) | readdir on tmpfs directories with stable offsets: the d_children walk and the descending walk of the offset tree that replaces it, against creates, unlinks, renames, exchanges and whiteouts | TLA+ | proposed |

Mounts, [`kernel/mount/`](kernel/mount/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`core/`](kernel/mount/core/) | the mount code: the propagation algebra against the documentation, a mount's reference count, the RCU path walk, do_lock_mount(), WRITE_HOLD and the lifetime of a mount namespace | TLA+ | mainline, at v7.3-rc3 |
| [`ownership/`](kernel/mount/ownership/) | who owns an unmounted mount: the reference count cycle a loop device can close, and four answers to it compared | TLA+ | mainline, at v7.3-rc3; three of the answers not merged |
| [`covers/`](kernel/mount/covers/) | mainline's answer: the cover an unmounted mount leaves on its unmounted parent instead of staying attached, and the lookups that find it | TLA+ | mainline |
| [`shrink-submounts/`](kernel/mount/shrink-submounts/) | shrink_submounts() taking the automounts below a mount down during a synchronous umount | TLA+ | mainline |
| [`vacant/`](kernel/mount/vacant/) | the vacant-mount series: unmounted mounts keep their own reference and are vacated in place | TLA+ | not merged |
| [`vacant-root-by-root/`](kernel/mount/vacant-root-by-root/) | the vacant-mount series with propagate_umount() handing the unmounted set back root by root | TLA+ | not merged |
| [`gp-on-demand-proposal/`](kernel/mount/gp-on-demand-proposal/) | unmounting without a grace period when nothing else holds the mounts | TLA+, LKMM litmus, Dartagnan, CBMC, trace validation | proposed |
| [`gp-on-demand/`](kernel/mount/gp-on-demand/) | the same series in its first shapes | TLA+ | not merged |

Pipes, [`kernel/pipe/`](kernel/pipe/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`unlocked-io/`](kernel/pipe/unlocked-io/) | the pipe without the lock across blocking I/O: claims on the tail for splice() out of the pipe and read() into faulting memory, reservations for splice() into the pipe through the private pipe of the task, for a write() that faults and for vmsplice(), pipe_release() without the lock, and who is told about room and data | TLA+, LKMM litmus | proposed |
| [`mainline/`](kernel/pipe/mainline/) | who gets the room in mainline's pipe next to a splice() loop, with the pipe mutex held across the read of the splice's source and a write's page fault | TLA+ | mainline |
| [`spinlock/`](kernel/pipe/spinlock/) | a design on top of the series: the pipe lock is the spinlock of rd_wait, every read() claims what it copies and every write() reserves what it copies, so that nothing under the lock sleeps or touches user memory | TLA+ | proposed, as a design |

Superblocks, [`kernel/super/`](kernel/super/):

| Model | What it models | Methods | Status |
|---|---|---|---|
| [`core/`](kernel/super/core/) | fs/super.c: the superblock lifecycle, the device-to-superblock table and the block layer's holder operations, and freezing | TLA+, CBMC, LKMM litmus | mainline, at fc1c25014ff8 |
| [`unborn-wait/`](kernel/super/unborn-wait/) | a version of a device table fix that wasn't taken, kept as the record of the alternative | TLA+, CBMC | not merged |
| [`dev-hash/`](kernel/super/dev-hash/) | the device table as a plain hashtable under a spinlock, with walks that keep their place with a cursor on the stack | TLA+ | proposed |

## What the models found

The model READMEs have the details, the traces and what became of each
finding. In short:

- **Mounts**: clone_mnt() drops T_UNBINDABLE, so a cloned namespace can
  bind what the original could not. A holder migrating between CPUs
  makes mnt_get_count() come out one short, and a synchronous umount
  succeeds with a file still open on the mount. do_set_group() accepts
  an unbindable target. And since v4.13 propagate_mount_busy() misses
  copies that propagate_umount() then takes, so again a synchronous
  umount succeeds with a mount in use. The documentation of shared
  subtrees disagrees with the code in five places. All four bugs and
  the worst of the documentation are fixed in mainline.
  [`kernel/mount/core/`](kernel/mount/core/)
- **Mount ownership**: the reference count cycle Michael Vogt reported,
  and two more ways to close it that the revert of 0342482a4d15 doesn't
  cover, one of them reproduced on a running kernel. With mainline's
  covers only cycles of pins survive, and a lookup on a dead parent
  still never shows what a locked mount covered.
  [`kernel/mount/ownership/`](kernel/mount/ownership/),
  [`kernel/mount/covers/`](kernel/mount/covers/)
- **shrink_submounts()**: checking every shrinkable submount before
  unmounting any lets propagation pull out a mount that is in use, and
  the walk that replaced it needs its restart or it follows a stale
  cursor. Fixed in mainline, with the restart.
  [`kernel/mount/shrink-submounts/`](kernel/mount/shrink-submounts/)
- **Superblocks**: the block layer's holder operations act on a
  superblock through a device claim it already dropped, which with btrfs
  leaves a filesystem frozen or a device that can't be mounted again. A
  freeze that fails at the last step leaves the superblocks frozen with
  a hold nobody owns, and a thaw behind the block layer's back leaves
  the device unmountable. A filesystem error that sets SB_RDONLY on a
  frozen superblock leaves its write locks held after the thaw.
  fserror_unmount() can miss its wakeup on weakly ordered CPUs, and
  concurrent writers lose s_flags updates.
  [`kernel/super/core/`](kernel/super/core/)
- **Coredumps**: the trace each patch of "coredump & signals: an
  impossible affair" fixes, among them a deadlock between an SQPOLL
  thread and its io-wq worker and a use-after-free in coredump_finish().
  As queued, io_uring can't cut a core dump short anymore. But a
  coredump signal forced onto an io-wq worker still brings the SQPOLL
  deadlock back, and with CAP_SYS_ADMIN IORING_OP_MADVISE with
  MADV_HWPOISON does exactly that. That path was followed through the
  code but hasn't been run.
  [`kernel/coredump/rendezvous/`](kernel/coredump/rendezvous/)
- **Closing files**: closing a dying descriptor table synchronously in
  ascending order hangs where the old order didn't, a failed fork can
  deadlock against sched_ext, and the foreground job of an exiting
  session leader can miss its SIGHUP.
  [`kernel/files/sync-close/`](kernel/files/sync-close/)
- **Offset directories**: since v6.14 readdir on tmpfs walks d_children,
  which stops agreeing with the stable offsets after a rename over a
- **file_ref**: the counter protocol holds and every protection in it is
  load-bearing. `__fget_files_rcu()` lost the dependency on its second
  load in the code-generation rewrite that followed the
  SLAB_TYPESAFE_BY_RCU conversion, so on arm64 and POWER a caller can
  read the fields of the previous incarnation of a file that another
  thread closed and reopened on the same descriptor. `file_ref_get()`
  needs acquire ordering and provides full ordering; `file_ref_put()`
  cannot be relaxed, its full barrier orders the cleared slot before the
  slab handoff on the synchronous free paths.
  [`kernel/files/file-ref/`](kernel/files/file-ref/)
  name, an exchange or a wrap of the offset allocator. An unlink between
  two getdents64() calls then makes it return untouched entries twice
  or skip them. The descending walk of the offset tree that replaces it
  returns every untouched entry exactly once, and it can take no
  references only because all writers hold i_rwsem exclusive. An
  lseek() past the end of the directory has returned the whole
  directory again since v6.14 as well, and still does with the fix.
  [`kernel/libfs/offset-readdir/`](kernel/libfs/offset-readdir/)
- **The vacant-mount series**: an RCU path walk that climbs out of a
  vacated bind mount, a double free and a lost release in drafts of the
  handoff, a lost release when a vacant mount rides the wrong list, and
  fsnotify accounting that never drops back to zero.
  [`kernel/mount/vacant/`](kernel/mount/vacant/)
- **The grace period on demand**: the protocol holds, the inner smp_mb()
  of mnt_get_count() is load-bearing in a way the TLA+ model can't show,
  and the three outer ones are redundant.
  [`kernel/mount/gp-on-demand-proposal/`](kernel/mount/gp-on-demand-proposal/)
- **The pipe without the lock across blocking I/O**: with every
  protection of the series on nothing is lost, duplicated or reordered,
  write() and vmsplice() return what they added, and nobody sleeps on
  room or data that is there, also while someone else's page fault or
  splice I/O never ends. Every rule of who is told is load-bearing.
  The end of a reservation has to tell whenever the pipe has room and
  not only when slots were left over, which it does. The model found
  that pipe_writable() and poll()'s second look loaded the head before
  max_usage, so that a writer whose two loads straddled a read from a
  pipe that isn't full and the start of a reservation slept on room
  that is there until the reservation ended, which it may never do.
  The series loads max_usage first now. A task that sleeps for room
  next to a splice loop has no progress guarantee: a single free slot
  goes to whoever is first, and that can be the splice for ever.
  Mainline has the same exposure, and a pipe lock taken in order
  doesn't help either of them.
  [`kernel/pipe/unlocked-io/`](kernel/pipe/unlocked-io/),
  [`kernel/pipe/mainline/`](kernel/pipe/mainline/)
- **The pipe with a spinlock as the pipe lock**: the design keeps every
  property of the series, and with it no locked step sleeps or copies
  from or to user memory. A read whose copy
  needs a page fault has to take out what it copied and tell the writers
  before it takes the fault, which the pipe being full hides from the
  lost-wakeup property. An O_NONBLOCK read that finds the tail claimed
  either gets -EAGAIN with data in the pipe whenever another read copies,
  or sleeps behind someone else's page fault, unless it waits only while
  the owner of the claim copies without faults.
  [`kernel/pipe/spinlock/`](kernel/pipe/spinlock/)
- **The reference count of a dentry**: the count in the lockref is an
  int and wraps when enough references are held, and then the dentry is
  killed with all of them held. With the count as an atomic_long_t that
  d_lock doesn't keep still anymore, every property the lockref has
  holds in every mix of the modelled paths. Each of the four freezes
  that the models have, the get and the put that respect them and every
  unfreeze is load-bearing. References are taken with relaxed atomics,
  as they are with the lockref, and dropped with release ones, and that
  is enough
  because of the smp_rmb() in retain_dentry() and the one in
  read_seqcount_retry(): without the first an idle dentry ends up on no
  list and without the second a walk misses a d_delete(), in both
  models. lock_for_kill() can't kill with a cmpxchg from zero in place
  of the freeze: under sequential consistency nothing breaks, but a
  cmpxchg that fails orders nothing against the last dput(), and an idle
  dentry ends up on no list. The slowpath of the get has to take d_lock
  before it says that a dentry is dead, or a lookup that tries again
  finds the same dentry again. A freeze doesn't stop a plain dget() by
  somebody without a reference. A dput() that finds the count frozen
  only has to wait for d_lock if it dropped the last reference. With a
  reference left in the count it is done, also when that reference is a
  get that still waits, and the dput() that drops it later does what
  was skipped. The dput() that takes a frozen count to zero has to
  wait, or an idle dentry ends up on no list.
  d_make_discardable() can go by what its decrement returns and leave a
  dentry that somebody else holds to their last dput(). With the count
  in a word of its own, the last dput() sees what another holder changed
  before it dropped its reference because that holder's decrement is a
  release, where the lockref needed nothing. A relaxed one would leave
  the unhash to the smp_wmb() behind it and miss a bit of d_flags that
  has none. In a tree of dentries a rename doesn't freeze anything, so
  with the atomic count a get or a put lands in the middle of
  `__d_move()` where the lockref made it wait for d_lock. Every such
  place has a check behind it: d_seq for the path walk and the first
  half of dget_parent(), the references of whoever renames for a put,
  and for the second half of dget_parent() its second look at d_parent
  under the parent's lock, which the lockref only needed after two
  renames and the atomic count needs after one. The freeze and the
  unfreeze are fully ordered, and in the litmus tests an acquire freeze
  and a release unfreeze do as well for every place in the code. The
  TLA+ models found no bug in the series. The litmus tests found one
  look at the count that the lockref made exact and the atomic count
  wouldn't have: afs_rename() took the target off the hash and then
  read the count, and a walk in RCU mode could take a reference that
  the look missed and still pass its check of d_seq. That is store
  buffering, which no interleaving shows. The series freezes the count
  around that look now, as it does in afs_unlink(). No model had the
  other filesystems that read the count. Reading them found four more
  functions that relied on d_lock keeping it still, and the litmus
  tests have each with and without its freeze: `__cifs_unlink()` looks
  at the count behind a flag that blocks opens, fuse_dentry_tree_work()
  sets a flag for the last dput() of a dentry that is in use, and
  nfs_unlink() and nfs_rename() look at the count and then block
  revalidation, where a get in between takes no weak ordering. The
  series freezes the count in all of them.
  [`kernel/dcache/`](kernel/dcache/)

## Reading a TLA+ directory

The `tla/` directories share their conventions.

- `<Name>.tla` is a model. Where a directory has `MC_<layout>.tla`
  files, each fixes the constants of one layout: which tasks, mounts or
  devices exist and what each one may do.
- `<layout>_<what>.cfg` is a TLC configuration, mostly generated by
  `gen-cfgs.py`. Its first line says what to expect: a pass, or the
  invariant or property that has to fail and why.
- The `FIX_*` constants are the switches. Each stands for a fix the
  code has or a series adds, and off means the code without it.
  Configurations with every fix on (`*_fixed` and the like) have to
  pass. Configurations with one fix off have to fail with the trace that
  fix prevents.
- Witnesses (`*_witness_*`) check an invariant that says some case
  never happens, and are expected to fail. That's the proof that the
  case is actually reached and the passing configurations aren't
  vacuous.
- `traces/` has the counterexamples of the configurations that are
  expected to fail, some with the interleaving in words. `RESULTS.txt`
  or the results section of the README has the verdict, the distinct
  states and the time of every configuration.
- Result headers name where a run was made. "jens" is a 512-core build
  machine shared with others, where the long runs went. "local" is a
  laptop.

## Running

The TLA+ models need Java 17 or newer and `tla2tools.jar` from
https://github.com/tlaplus/tlaplus/releases. The models were checked
with TLC 2.19, the tla2tools.jar of 08 August 2024, the trace validation
needs a newer one. Point `TLA2TOOLS` at the jar, or put it into `tools/`
and symlink it into the `tla/` directory:

    export TLA2TOOLS=/path/to/tla2tools.jar
    cd kernel/files/sync-close/tla
    ./check-all.sh                     # all 17 configurations, seconds
    cd ../../../coredump/rendezvous/tla
    ./check.sh cdhole_no_gate 4        # one bug configuration, 4 workers

`check.sh <configuration> [workers]` runs one configuration and logs it
to `logs/<configuration>.log`. Most directories also have `check-all.sh`
or `run-parallel.sh` with `summarize.sh` for the whole set, and a
`show-trace` or `extract-trace` script that prints a counterexample
compactly. Environment variables like `TLC_HEAP` and `TLC_METADIR`
tune a run, and the method README says which ones its scripts take.

The litmus tests need herd7 (herdtools7 7.58 was used) and the
`tools/memory-model` directory of a kernel tree:

    cd linux/tools/memory-model
    herd7 -conf linux-kernel.cfg <path>/litmus/MNT-A1-holder-get-before-put.litmus

CBMC, Dartagnan and the trace validation have their run notes in their
own directories.

How long a run takes varies a lot. Configurations that switch a fix off
stop at their counterexample in seconds to minutes. The green proofs
explore tens of millions of states and want a big machine and up to an
hour each, a few of the mount layouts much longer. Every README says
what to expect.

## Keeping a model in step with the code

A model directory can have a code map, `codemap.tsv` and `codemap.py`.
[`kernel/pipe/compare/tla/`](kernel/pipe/compare/tla/) has one. A row
names a step of the model, or an operator the steps share, and the code
it models: the file, the function or macro, the part of it that the
step does, its lines at the commit the map was made at and a hash of
the whole function. The lines are for people, the hash decides.

On every new state of the code a model follows, run

    ./codemap.py --repo <kernel tree> --from <old state> <new state>

It prints every function that changed, is gone or was renamed, with the
steps that model it. Check each of those steps against its code. If the
protocol changed, change the model and run again what the change
touched. Then `./codemap.py --update <new state>` moves the map to the
new state.

A new model comes with a code map from the start. The details are in
"The code map" in the README of
[`kernel/pipe/compare/tla/`](kernel/pipe/compare/tla/README.md).

## Caveats

- A model describes the tree it names. It isn't updated when the code
  changes afterwards, its status line says how far the code has moved.
  When a series changes enough, it gets a new model next to the old
  one, the way `kernel/mount/vacant/` was followed by
  `kernel/mount/vacant-root-by-root/`.
- TLC checks every interleaving of a small configuration: a few tasks, a
  handful of mounts, two CPUs. A pass is a proof for that
  configuration. Where it matters, the method README argues why the
  bound is enough or says that it isn't.
- Every model leaves things out, listed under "Abstractions" or "Not
  modelled" in its README. A pass says nothing about what isn't in the
  model.
- Branch names in the outcome columns are the branches the fixes were
  written on.

## License

MPL-2.0, see [`LICENSE`](LICENSE). Code copied in from elsewhere keeps
its own license: the CBMC harnesses contain functions copied from the
kernel, which are GPL-2.0, and the cat files under `dat3m/` are
GPL-2.0+, as their SPDX lines say.
