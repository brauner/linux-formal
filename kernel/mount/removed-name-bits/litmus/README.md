# LKMM litmus tests: the walk against __detach_mounts()

Linux kernel memory model tests (herd7 >= 7.58, run against the tree's
`tools/memory-model`: `cd tools/memory-model && herd7 -conf
linux-kernel.cfg <test>`) for what the TLA+ model next door takes as
atomic: a walk's loads against the stores of __detach_mounts(). The model
interleaves the mount step load by load; these tests ask what keeps the
loads in order. `ML` is mount_lock's spinlock, `seq` its count, `D` the
dentry's d_lock; `mnt` is the mount in the mount hash, `unc` the
dentry's DCACHE_UNCOVERED, `hashed` its d_hash.pprev, `next` the link to
it in its hash chain and `dseq` its d_seq.

| test | shape | expected | result |
|---|---|---|---|
| `UNC-1-refwalk-seqcount` | __detach_mounts() marks and unhashes under d_lock, then takes the mount, all under write_seqlock(&mount_lock); lookup_mnt() validates an empty result with read_seqretry(), then mountpoint_removed() loads the mark and the hash state | Never | Never 0 37 |
| `UNC-1m-no-rmb` | UNC-1 without the smp_rmb()s of read_seqbegin() and read_seqretry() | Sometimes | Sometimes 6 42 |
| `UNC-1m-no-wmb` | UNC-1 without the smp_wmb()s of write_seqlock() and write_sequnlock() | Sometimes | Sometimes 6 42 |
| `UNC-1m-mark-after-unlock` | UNC-1 with the mark and the unhash after write_sequnlock() | Sometimes | Sometimes 3 37 |
| `UNC-2-rcu-lookup-recheck` | __d_lookup_rcu() reaches the dentry through its chain, reads d_seq and re-checks d_unhashed(); __d_drop() unlinks, clears pprev, then write_seqcount_invalidate() | Never | Never 0 6 |
| `UNC-2m-no-recheck` | UNC-2 without the d_unhashed() re-check | Sometimes | Sometimes 1 3 |
| `UNC-3-rcu-mountstep` | an RCU walk with nd->m_seq from path_init() finds the name hashed and no mount, and read_seqretry(&mount_lock, nd->m_seq) passes | Never | Never 0 18 |
| `UNC-4-rcu-flags-only` | the RCU walk finds the name hashed but d_flags without DCACHE_MOUNTED, so __follow_mount_rcu() does no mount_lock check, and the d_seq check of the next step passes (from the v4 audit) | Never | Never 0 16 |
| `UNC-4m-no-retry-rmb` | UNC-4 without the smp_rmb() of read_seqcount_retry() | Sometimes | Sometimes 1 19 |
| `UNC-5-refwalk-flags-only` | the ref-walk's d_flags snapshot (smp_load_acquire() in traverse_mounts()) has DCACHE_UNCOVERED without DCACHE_MOUNTED, so lookup_mnt() is skipped, and mountpoint_removed() misses the mark or the unhash (from the v4 audit) | Never | Never 0 11 |
| `UNC-5m-plain-snapshot` | UNC-5 with a plain READ_ONCE() for the snapshot | Sometimes | Sometimes 1 11 |

What they say: a ref-walk whose lookup_mnt() comes back empty for the
mount the remover took always sees DCACHE_UNCOVERED and the unhash. The
count of mount_lock carries that, both of its barrier pairs are needed,
and so is doing the mark inside the write section; the order of the mark
and the umount inside the section doesn't matter. An RCU walk doesn't get
there with the removed name. __d_lookup_rcu() doesn't return a dentry
that was unhashed by the time it read d_seq, because it re-checks
d_unhashed() after that read; d_seq alone doesn't do it, since a lookup
that reached the dentry before the unlink and read d_seq after the
invalidation has a current count (UNC-2m, allowed even under sequential
consistency). An RCU mount step that finds DCACHE_MOUNTED but no mount
validates nd->m_seq, which __detach_mounts() changes; one that finds
DCACHE_MOUNTED already cleared doesn't look at mount_lock at all, and
then the d_seq check of the next step stops it (UNC-4), because
maybe_free_mountpoint() clears the bit after __d_drop() invalidated
d_seq, under the same d_lock. Either way a walk that found the name
before the removal drops to a ref-walk. A ref-walk whose snapshot
already has DCACHE_MOUNTED cleared skips lookup_mnt() and still sees the
mark and the unhash, thanks to the acquire of the snapshot (UNC-5).

The tests leave out what namespace_sem does for the writer side (one
__detach_mounts() at a time) and the dentry reference that keeps the
ref-walk's dentry alive. A read of the count at 1 means read_seqbegin()
spins; the tests look at the two values it can return.
