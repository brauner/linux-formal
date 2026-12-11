# The dentry bits of a removed name

Status: proposed, as modeled. The trap was posted as "namespace: don't
reveal overmounted dentries that lost their mounts"
(https://patch.msgid.link/20261028-work-mount-trap-b4-v1-2-f20d9d0730d6@kernel.org).
The model follows the trap as it is on vfs-7.5.mount, where the removed
name is marked with DCACHE_UNCOVERED since Pavee Zheng reported that the
kept DCACHE_MOUNTED livelocks get_mountpoint()
(https://lore.kernel.org/20261205-patch-vfs-maybe-free-mountpoint-v1-1-3513519288ae@gmail.com).

| method | directory |
|---|---|
| TLA+ model of DCACHE_MOUNTED, DCACHE_CANT_MOUNT and DCACHE_UNCOVERED around mounts, removals, d_invalidate(), FUSE_NOTIFY_DELETE and the mount step of a walk, its TLC configurations and results | [`tla/`](tla/README.md) |
| TLAPS proof of the trap as merged, for any number of dentries, tasks and mounts | [`proof/`](proof/README.md) |

Tree: vfs-7.5.mount at a0c7ec6d5a6c, the trap is 038cdf3e5887. vfs.fixes
at aad0a8ec0312 for the configurations without the cant_mount() check in
d_set_mounted().

unlink(), rmdir() and rename() may remove a name that is a mountpoint in
another mount namespace. __detach_mounts() takes the mounts and unhashes
the name, but a walk that found the name before still holds the dentry
and steps onto what the mounts covered once they are gone. The trap lets
__traverse_mounts() fail such a walk: the remover marks the dentry with
DCACHE_CANT_MOUNT, __detach_mounts() marks it with DCACHE_UNCOVERED when
it unhashes it, and mountpoint_removed() is true for an unhashed and
uncovered dentry that isn't the root of the walk's mount. The walk is
redone with LOOKUP_REVAL and doesn't find the name again. Mounts on the
root of their parent, a bind of the removed dentry, stay as long as the
parent does.

The trap as posted kept DCACHE_MOUNTED on the removed name instead. A
lot of code takes DCACHE_MOUNTED to mean that a struct mountpoint
exists, and get_mountpoint() retries the -EBUSY of d_set_mounted() until
it finds one, forever with namespace_sem held on a kept bit. Binding a
removed directory that a FUSE server hands out again is enough for that,
as is binding an NFS silly-renamed file or an ephemeral procfs file
twice. Pavee's patch cleared the bit on live cant_mount() dentries,
which left the revived FUSE directory: a bind of it gets ENOENT and
FUSE_NOTIFY_DELETE of its name gets EBUSY. DCACHE_UNCOVERED gives the
removed name a bit of its own and DCACHE_MOUNTED keeps its meaning.

The model has the bits per dentry together with the struct mountpoint and
the mounts on it, and tasks that mount and bind, remove names,
invalidate them, send FUSE_NOTIFY_DELETE and walk, plus umounts, copies
of mount trees, revived directories and NFS silly renames. Constants
select the design: the kept DCACHE_MOUNTED of the posted trap and of the
fold, or DCACHE_UNCOVERED; mainline's -EBUSY retry or the WARN_ON_ONCE()
fallback; with or without vfs.fixes; with or without revival. Seven
mutations break the mark on purpose and have to be caught.

## Results

- TLAPS proves the trap as merged for any number of dentries, tasks and
  mounts, with and without vfs.fixes, with get_mountpoint()'s -EBUSY
  retried or failed, with and without revived directories and born
  dentries hashed again. Every one of the 36 modules checks on its own
  (953 lemmas, 7889 obligations counting the trivial ones). In every
  reachable state DCACHE_MOUNTED is set exactly when a struct mountpoint
  exists, get_mountpoint() never sees -EBUSY and takes at most five steps,
  FUSE_NOTIFY_DELETE never refuses a name nothing is mounted on,
  DCACHE_UNCOVERED is only on removed names, d_invalidate() never picks a
  victim again, and a walk whose mounts the remover took never goes on
  with the name while it is unhashed; without revival, not at all. The
  same proof for each of the seven broken marks fails where the mark is
  needed.
- TLC: 72 configurations with two tasks, 71 as expected. The run that
  checks what the noskip mutation keeps with vfs.fixes and revival was
  stopped after 1,523,856,226 states without a violation; the three
  violations expected of it were found. The largest exhaustive runs reach
  1.2 billion states. What the configurations show:
  - mainline reveals what the mounts covered;
  - the trap as posted livelocks get_mountpoint() with vfs.fixes;
  - Pavee's patch livelocks it with vfs.fixes and a revived directory;
  - the fold of it breaks MountedExact everywhere and, with a revived
    directory, NoEbusy and NoNotifyEbusy: the bind that gets ENOENT and
    FUSE_NOTIFY_DELETE that gets EBUSY, as in the VMs;
  - DCACHE_UNCOVERED keeps every property; with revival NoReveal goes,
    because the revived name is hashed again, NoRevealUnhashed stays.
    Clearing the mark when a dentry is hashed again would lose that too;
  - each mutation breaks what it is expected to break.
- The proof's invariant holds in every reachable state of four
  configurations, up to 207,674,296 states.
- More tasks, mounts and dentries for the merged mark: the three-task
  gap configurations break NoRevealRemoved as they should. Three tasks on
  one dentry keep every proved property in all states TLC reaches within
  32 steps (140 to 362 million). Two mounts of each kind on one dentry do,
  exhaustively (10 to 21 million). So do 30-minute simulations of three
  tasks on two dentries and of two tasks on three dentries, one of them
  IS_ROOT() (1.0 to 1.6 billion states each).
- `litmus/`: eleven LKMM tests, all as expected.
- An independent audit of the model, the proof and the tests against the
  code found the model faithful and the proof real; its findings on
  wording, the gap list and reproducibility are in here.

On jens, on one socket: the proof 25 minutes with 16 modules at a time,
the mutant proofs five hours, the sweep six hours with 12 runs of six
workers at a time (bounded by the stopped run), the invariant 13
minutes.

## What the trap doesn't cover

NoReveal and NoRevealUnhashed are about the mounts the remover's own
__detach_mounts() takes, after its own dont_mount(). Whenever a
d_invalidate() takes a name's mounts first, `removed` is false, nothing
is marked, and a walk that found the name before steps onto what they
covered, as before the trap. That holds for walks that arrive on the
root of a bind of the name as much as for walks by name. The ways there:

- a ->d_revalidate() that fails while the name is being removed (NFS,
  CIFS, ceph, FUSE);
- FUSE_NOTIFY_DELETE, which invalidates the name before it marks it;
- rmdir() of a btrfs subvolume: btrfs_delete_subvolume() calls
  d_invalidate() inside ->rmdir(), before vfs_rmdir() marks the name.
  Only an empty, dead directory is revealed, since rmdir() can't remove
  a non-empty subvolume;
- BTRFS_IOC_SNAP_DESTROY, which removes subvolumes, empty or not,
  through the same d_invalidate() and never calls dont_mount();
- rename() on f2fs with RENAME_WHITEOUT: f2fs_rename() invalidates both
  names inside ->rename(), before vfs_rename() marks the victim;
- the error path of jffs2_rename() that invalidates a victim the VFS
  then never marks;
- removals the kernel does itself through d_invalidate() without
  dont_mount(): __simple_recursive_removal() (debugfs, tracefs and other
  libfs users), eventfs_remove_events_dir(),
  proc_invalidate_siblings_dcache() and xrep_adoption_zap_dcache();
- a d_invalidate() that sampled `removed` before the remover's
  dont_mount(), since __detach_mounts() reads it before namespace_sem.

The model has this as `NoRevealRemoved`, which the three-task
configurations `cfgs3/gap_*` are expected to break. Related but no
reveal: configfs marks removed groups with dont_mount() without
detach_mounts(), so their mounts stay, and a d_invalidate() of an
ancestor now skips such a name.

## What the model leaves out

- Mount trees: a dentry has counts of mounts on its name and on the root
  of their parent, not the mounts themselves. Propagation and copies of
  trees are `CopyTree`, which adds a mount on an existing mountpoint.
  The proof has no bound on the counts; TLC bounds them at one of each
  kind, and at two in `cfgs3/two_*`.
- The refusals the code has on top: do_lock_mount() and
  lock_mount_exact() refuse cant_mount() dentries, and vfs.fixes makes
  attach_recursive_mnt() refuse a mount beneath one. The model lets
  those mounts happen, which only adds behaviors. Neither does it have
  the d_set_mounted_lock seqlock of vfs.fixes, which is about mounts
  below an unhashed ancestor, not about these bits.
- attach_recursive_mnt() pins the root of the tree it attaches while it
  holds the pin on the destination. Under namespace_sem that is the same
  as two get_mountpoint() runs, one pin each, which the model has.
- get_mountpoint() sets DCACHE_MOUNTED before it hashes the struct
  mountpoint, and maybe_free_mountpoint() clears the bit before it
  unhashes it; the model does each in one step. Holders of namespace_sem
  or mount_lock can't see the difference, lock-free readers see a mount
  in progress, which the model has as well.
- RCU walks: __d_lookup_rcu() re-checks d_unhashed() after reading d_seq,
  a walk that found the name before the unhash fails its d_seq check,
  and with DCACHE_MOUNTED still set __follow_mount_rcu() validates
  nd->m_seq. So an RCU walk that overlaps __detach_mounts() restarts as a
  ref-walk, which is what the model has. See `litmus/`.
- The WALK_HELD steps of ".." and of umount("."), which aren't trapped.
- autofs: autofs_d_manage() returning -EISDIR makes __traverse_mounts()
  go on with the dentry before mountpoint_removed() runs. That is the
  automount daemon walking its own removed, empty directory.
- Memory ordering: every step of the model is atomic; the two loads of
  mountpoint_removed() are separate steps. `litmus/` covers the orderings
  the walk relies on.
