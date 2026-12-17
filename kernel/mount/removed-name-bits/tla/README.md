# TLA+ model of the dentry bits of a removed name

`MountedBit.tla` models DCACHE_MOUNTED, DCACHE_CANT_MOUNT and
DCACHE_UNCOVERED around get_mountpoint(), maybe_free_mountpoint(),
__detach_mounts(), d_invalidate(), FUSE_NOTIFY_DELETE and the mount step
of a path walk. `../proof/` proves the same model for the trap as merged.

## State

Per dentry slot (a freed dentry's slot is reused by a new dentry):

| variable | meaning |
|---|---|
| `hashed`, `neg` | !d_unhashed(), negative |
| `cant`, `mbit`, `unc` | DCACHE_CANT_MOUNT, DCACHE_MOUNTED, DCACHE_UNCOVERED |
| `mp` | a struct mountpoint exists for it |
| `named`, `rooted` | mounts a walk reaches through the name, and mounts and covers on the root of their parent (a bind of the dentry), which a walk reaches by crossing onto the bind |
| `removed` | ghost: unlink(), rmdir(), rename() or FUSE_NOTIFY_DELETE removed the name |
| `nfs` | the dentry is on NFS: silly rename, no revival, no FUSE_NOTIFY_DELETE |

Per task: `pc`, `tgt` (the dentry it works on), `pin` (holds a pinned
mountpoint), `rmv` (`removed` as __detach_mounts() sampled it), `steps`
(get_mountpoint() steps), and the walk ghosts `seen` (the walk saw a
mount on the dentry), `snap` (DCACHE_UNCOVERED in the d_flags snapshot of
traverse_mounts()),
`lost` (the remover's __detach_mounts() took that mount) and `lostR` (any
__detach_mounts() took it while the name was cant_mount()). Global: `ns`,
the task holding namespace_sem, and the ghosts `spin`, `ebusy`, `rvu` and
`nebusy` behind NoSpin, NoEbusy, NoRevealUnhashed and NoNotifyEbusy.

## Actions and the code

| action | code |
|---|---|
| `MountBegin`, `GmMounted`, `GmUnlinked`, `GmLookup`, `GmAlloc`, `GmSet`, `Attach` | a mount or a bind: get_mountpoint() step by step with d_set_mounted(), then the caller mounts or not and unlock_mount() unpins. Any positive dentry: attach_recursive_mnt() calls get_mountpoint() on the root of the tree it attaches, a bind source included, without the cant_mount() check of do_lock_mount(). It does so while it holds the pin on the destination; under namespace_sem that is the same as two runs, one pin each. The model lets mounts onto cant_mount() names happen that do_lock_mount(), lock_mount_exact() and, with vfs.fixes, mount_goes_beneath() refuse: more behaviors, not fewer |
| `Umount` | umount_tree() under namespace_sem, or the covers an unmounted mount drops in mntput_final_locked() without it |
| `RmMark` | the remover's dont_mount() once ->unlink(), ->rmdir() or ->rename() removed the name, under the inode locks of the parent and of the victim; the victim's orders it against the cant_mount() check of do_lock_mount() |
| `RmDetachBegin`, `RmDetachUmount`, `RmDetachUnpin` | the remover's detach_mounts(): the lock-free d_mountpoint() check, `removed = cant_mount()` before namespace_sem, lookup_mountpoint(), DCACHE_UNCOVERED and __d_drop() under d_lock, umount_tree() of the mounts reached by name and drop_cover(), unpin_mountpoint() |
| `RmDelete` | d_delete(): with the only reference the dentry goes negative and loses its bits, otherwise __d_drop(); on NFS the silly rename keeps it hashed |
| `Unhash` | d_drop(), and the __d_drop() of d_invalidate() itself |
| `InvPick` | d_invalidate(): find_submount() picks a dentry with DCACHE_MOUNTED and without DCACHE_CANT_MOUNT |
| `InvDetachBegin`, `InvDetachUmount`, `InvDetachUnpin` | detach_mounts() of that victim, with `removed` sampled before or after a remover's dont_mount() |
| `FnBegin`, `FnCheck`, `FnDelete` | fuse_reverse_inval_entry(): d_invalidate() of the hashed name, -EBUSY if d_mountpoint(), dont_mount(), d_delete() |
| `Rehash` | d_splice_alias() hashing an unhashed directory alias again: NFS after d_invalidate(), a FUSE nodeid handed out again (`REVIVE` for a removed one), an older alias of a dentry born unmountable (`BORN_REHASH`) |
| `CopyTree` | copy_tree() and reparent() putting mounts on an existing struct mountpoint without get_mountpoint() |
| `Create`, `Evict` | a create instantiates a hashed negative dentry; the last dput() frees the slot |
| `WFind`, `WFlags`, `WLookup`, `WCheck1`, `WCheck2`, `WLand` | a ref-walk that found the name: the d_flags snapshot of traverse_mounts(), lookup_mnt() in __traverse_mounts(), the two loads of mountpoint_removed(), going on with the dentry |
| `WFindRoot`, `WRLookup` | a walk on the root of a bind of the dentry, which mountpoint_removed() leaves alone (path_mounted()) |

An RCU walk doesn't go on with a name __detach_mounts() unhashed:
__d_lookup_rcu() re-checks d_unhashed() after it read d_seq, a walk that
found the name before the unhash fails its d_seq check at the next step
or when it leaves RCU mode, and with DCACHE_MOUNTED still set
__follow_mount_rcu() validates nd->m_seq, which __detach_mounts() changes.
So it restarts as a ref-walk, which the model has. `../litmus/` checks
each of these against the memory model.
The WALK_HELD steps of handle_dots() and handle_lookup_down() (".." and
the in-place step of umount(".")) aren't trapped and aren't modeled.

## The code map

`codemap.tsv` names the C code behind every step of `MountedBit.tla` at
a0c7ec6d5a6c: the file, the function, the part of it that the step does
and its lines. Every row has a hash of the whole function. The lines are
for people, the hash decides. It maps the trap as merged (`MARK` =
`"uncovered"`, `EBUSY` = `"enoent"`), the earlier shapes have no rows.

Run it on every new state of the code:

    ./codemap.py --repo <kernel tree> <new state>

It prints every function that changed, is gone or was renamed, with the
steps that model it, and exits with 1 then. Check those steps against
their code and change the model or the map where it has to. Then
`--update <new state>` moves the rows there.

## Constants

| constant | values |
|---|---|
| `MARK` | `"uncovered"`: DCACHE_UNCOVERED, as merged. `"mounted"`: the earlier shapes that kept DCACHE_MOUNTED on a removed name |
| `KEEP` | with `"mounted"`, where maybe_free_mountpoint() keeps the bit: `"never"` (mainline), `"cant"` (the trap as posted), `"cant_unlinked"` (Pavee Zheng's patch, folded into the trap) |
| `EBUSY` | get_mountpoint() on -EBUSY from d_set_mounted(): `"retry"` (mainline's goto) or `"enoent"` (WARN_ON_ONCE() and fail, as merged) |
| `CHECK_CANT` | d_set_mounted() refuses cant_mount() dentries: TRUE without vfs.fixes, FALSE with aad0a8ec0312 |
| `REVIVE` | a removed directory can be hashed again: FUSE, and any filesystem that hands out a removed directory's inode again through d_splice_alias() (only FUSE and NFS were checked) |
| `RCLEAR` | hashing a dentry again clears DCACHE_UNCOVERED |
| `BORN_REHASH` | a dentry born unmountable can be hashed again |
| `MUT` | the mark broken on purpose, see below |

The mutations, each of which some property has to catch: `nomanaged`
(DCACHE_UNCOVERED not in DCACHE_MANAGED_DENTRY), `setfree` (set by
maybe_free_mountpoint() where the fold kept DCACHE_MOUNTED), `setlate`
(set at the unpin, after the mounts went), `snapshot` (the check reads
the flags snapshot of traverse_mounts() instead of d_flags), `noskip`
(find_submount() doesn't skip cant_mount() dentries), `nodelclear`
(d_delete() doesn't clear the bit) and `rootedgo` (a removal takes the
mounts on the root of their parent too).

## Properties

| property | |
|---|---|
| `TypeOK`, `Bounded` | types; get_mountpoint() takes at most five steps |
| `MountedExact` | DCACHE_MOUNTED is set exactly when a struct mountpoint exists. In the code that holds for holders of namespace_sem or mount_lock: get_mountpoint() sets the bit before it hashes the mountpoint and maybe_free_mountpoint() clears it before it unhashes it |
| `NoEbusy`, `EbusyRemoved`, `NoStaleLive` | d_set_mounted() never answers -EBUSY to get_mountpoint(); with a kept bit only on a removed name hashed again; only a removed name carries DCACHE_MOUNTED without a mountpoint while it is hashed. The last two are for the earlier shapes; with the merged mark they hold because MountedExact does |
| `NoSpin` | d_invalidate() never picks a victim again after detaching it |
| `NoReveal` | a walk whose mount went with the removed name doesn't go on with the name |
| `NoRevealUnhashed` | not while the name is unhashed, also when removed directories come back |
| `UncCant` | DCACHE_UNCOVERED is only on removed names |
| `NoNotifyEbusy` | FUSE_NOTIFY_DELETE never refuses a name nothing is mounted on (or pinned: the model doesn't order FnCheck after the d_invalidate() of FnBegin, which in the code runs to completion first) |
| `NoRevealRemoved` | not a property of the trap but a known gap, see below |

## Running

`gen-cfgs.py` writes `cfgs/` and `cfgs3/`. The first line of every cfg
lists the invariants it is expected to break. `cfgs/` has two tasks and
two dentries: `small_*` one of them born unmountable, every family of
`MARK`/`KEEP`/`EBUSY`/`MUT`/`RCLEAR`; `root_*` one of them IS_ROOT(),
for the merged mark. Each with and without vfs.fixes and revival:
`<set>_<family>_<fixes|nofixes>_<revive|norevive>`. `cfgs3/`, all for
the merged mark:

| cfgs3 | |
|---|---|
| `gap_*` | three tasks on one dentry, exhaustive: must break NoRevealRemoved, the known gap |
| `ex3_*` | three tasks on one dentry, every behavior of up to `EX3_DEPTH` (32) steps (`MC_ex3.tla`); without the bound the state space doesn't fit |
| `two_*` | two tasks on one dentry with two mounts of each kind (`MC_two.tla`), exhaustive: a second mount on the name, `CopyTree` of a mount on the name, a detach that takes two at once |
| `sim3_*` | three tasks on two dentries, TLC -simulate for 30 minutes |
| `simroot_*` | two tasks on three dentries, one born unmountable and one IS_ROOT(), TLC -simulate for 30 minutes |

    ./run-tlc.sh cfgs 12 4      # 12 runs at a time, 4 workers each
    ./run-three.sh 6            # the three-task configurations
    ./check.sh cfgs/small_uncov_fixes_revive.cfg 16

`run-tlc.sh` runs each cfg once with every invariant it is expected to
keep and once per invariant it is expected to break, which must be found.
Needs `tla2tools.jar` here (or TLA2TOOLS) and puts TLC's states under
TLC_METADIR, which should not be a tmpfs.

## Results

Final run on jens with exactly these files: `run-tlc.sh cfgs 12 6` and
`run-three.sh 6`. `RESULTS.txt` is the table, `results-cfgs.txt` every
single run, `results-cfgs3.txt` the configurations in `cfgs3/`.

- 72 configurations, 71 as expected. The run that checks what
  `small_mut-noskip_fixes_revive` should keep was stopped after
  1,523,856,226 states (depth 55, 47.6 million left) without a violation;
  the three violations expected of it were found.
- The merged mark (`uncov`, `uncovr`, `root_*`) keeps everything; with
  revival only NoReveal goes. `uncovclr`, which clears the mark when the
  dentry is hashed again, loses NoRevealUnhashed with revival.
- `main` (no trap) loses NoReveal and NoRevealUnhashed everywhere.
  `posted` with vfs.fixes loses Bounded (the livelock), EbusyRemoved,
  MountedExact, NoEbusy and NoStaleLive (the procfs bind); `pavee` loses
  Bounded with vfs.fixes and revival; `enoentonly` and `fold` don't spin
  but lose MountedExact everywhere and, with revival, NoEbusy and
  NoNotifyEbusy.
- Mutations: `nomanaged`, `setfree`, `setlate`, `snapshot` and `rootedgo`
  lose NoReveal and NoRevealUnhashed; `setfree` with vfs.fixes also
  UncCant; `noskip` loses NoSpin, and with vfs.fixes also UncCant and
  NoReveal (a procfs dentry mounted on through the bind path gets
  detached and marked by d_invalidate() and hashed again); `nodelclear`
  loses UncCant.
- `cfgs3/`, see `results-cfgs3.txt`: `gap_*` break NoRevealRemoved
  (103,314 and 86,696 states). `ex3_*` keep every proved property in all
  states TLC reaches within 32 steps: 157,431,175, 361,791,313,
  139,506,012 and 287,226,278. With several workers TLC's search isn't
  strictly breadth first, it can reach a state first by a longer path
  and then not go on from it, so the bound is approximate at its edge
  (a probe of `ex3_fixes_revive` found 357,955,684). `two_*` keep them
  exhaustively (12,866,679, 21,416,116, 9,955,639 and 14,023,578). The
  30-minute simulations found no violation: `sim3_*` 1.0 to 1.2 billion
  states each, `simroot_*` 1.4 to 1.6 billion.
