------------------------------ MODULE MountedBit ------------------------------
(***************************************************************************)
(* DCACHE_MOUNTED, DCACHE_CANT_MOUNT and DCACHE_UNCOVERED around          *)
(* get_mountpoint(), maybe_free_mountpoint(), __detach_mounts(),          *)
(* d_invalidate() and the mount step of a path walk, for the removed-name *)
(* trap of vfs-7.5.mount.                                                 *)
(*                                                                         *)
(* MARK = "uncovered" is the trap as it is on the branch:                 *)
(* __detach_mounts() marks a removed name with DCACHE_UNCOVERED and       *)
(* DCACHE_MOUNTED works as in mainline. MARK = "mounted" covers the       *)
(* earlier shapes that kept DCACHE_MOUNTED on removed names instead.      *)
(* README.md maps every action to the code.                               *)
(***************************************************************************)
EXTENDS Naturals

CONSTANTS
    Dentries,       \* dentry slots, a freed dentry's slot is reused
    Procs,          \* tasks
    NoProc,         \* namespace_sem is free
    Roots,          \* IS_ROOT(): never unlinked, never removed
    Born,           \* born with DCACHE_CANT_MOUNT: procfs, hfs rsrc, knullfs
    CHECK_CANT,     \* d_set_mounted() refuses cant_mount(): no vfs.fixes
    MARK,           \* what tells a walk that found a removed name that it went:
                    \*   "uncovered"     DCACHE_UNCOVERED from __detach_mounts()
                    \*   "mounted"       DCACHE_MOUNTED kept on removed names
    KEEP,           \* MARK = "mounted": maybe_free_mountpoint() keeps the bit
                    \*   "never"         mainline
                    \*   "cant"          the trap as posted
                    \*   "cant_unlinked" Pavee Zheng's patch, folded
    EBUSY,          \* get_mountpoint() on -EBUSY from d_set_mounted():
                    \*   "retry"         goto mountpoint (mainline)
                    \*   "enoent"        fail
    REVIVE,         \* a removed directory can be hashed again: fuse
                    \* d_splice_alias() of its unhashed alias (FUSE and NFS
                    \* checked; any filesystem that hands out a removed
                    \* directory's inode again would do the same)
    RCLEAR,         \* hashing a dentry again clears the mark
    BORN_REHASH,    \* a born dentry can be hashed again (an older directory
                    \* alias through d_splice_alias(), an hfs resource fork)
    MUT             \* MARK = "uncovered" broken on purpose:
                    \*   "none"
                    \*   "nomanaged"     the bit is not in DCACHE_MANAGED_DENTRY
                    \*   "setfree"       set by maybe_free_mountpoint() where
                    \*                   the fold kept DCACHE_MOUNTED
                    \*   "setlate"       set after the mounts went, at the unpin
                    \*   "snapshot"      the check reads the flags snapshot of
                    \*                   traverse_mounts(), not d_flags again
                    \*   "noskip"        find_submount() doesn't skip
                    \*                   cant_mount() dentries
                    \*   "nodelclear"    d_delete() doesn't clear the bit
                    \*   "rootedgo"      a removal takes the mounts on the root
                    \*                   of their parent too

ASSUME ConstAssumptions ==
    /\ NoProc \notin Procs
    /\ Dentries # {}
    /\ Roots \subseteq Dentries
    /\ Born \subseteq Dentries
    /\ CHECK_CANT \in BOOLEAN
    /\ REVIVE \in BOOLEAN
    /\ RCLEAR \in BOOLEAN
    /\ BORN_REHASH \in BOOLEAN
    /\ MARK \in {"mounted", "uncovered"}
    /\ KEEP \in {"never", "cant", "cant_unlinked"}
    /\ EBUSY \in {"retry", "enoent"}
    /\ MUT \in {"none", "nomanaged", "setfree", "setlate", "snapshot", "noskip",
               "nodelclear", "rootedgo"}
    /\ MARK = "uncovered" => KEEP = "never"
    /\ MUT # "none" => MARK = "uncovered"

VARIABLES
    hashed,     \* !d_unhashed()
    neg,        \* negative dentry
    cant,       \* DCACHE_CANT_MOUNT
    mbit,       \* DCACHE_MOUNTED
    unc,        \* DCACHE_UNCOVERED
    mp,         \* a struct mountpoint for the dentry is in the mountpoint hash
    named,      \* mounts on it a walk finds by name: lookup_mnt() on the parent
    rooted,     \* mounts on it as the root of their parent, and their covers:
                \* __detach_mounts() of a removed name leaves them
    removed,    \* ghost: dont_mount() by a remover
    nfs,        \* the dentry is on NFS, otherwise FUSE or another filesystem
    ns,         \* namespace_sem holder
    pc,         \* per task: where it is
    tgt,        \* per task: the dentry it works on
    pin,        \* per task: holds a pinned_mountpoint on tgt
    rmv,        \* per task in __detach_mounts(): its `removed`
    steps,      \* per task: get_mountpoint() steps in this call
    seen,       \* per walk: the name was covered when the walk found it
    snap,       \* per walk: DCACHE_UNCOVERED in the flags snapshot
    lost,       \* per walk: __detach_mounts() of the removed name took that
                \* cover
    lostR,      \* per walk: any __detach_mounts() took that cover while the
                \* name was cant_mount(), d_invalidate() included
    spin,       \* ghost: d_invalidate() found a victim it can't detach
    ebusy,      \* ghost: d_set_mounted() answered -EBUSY to get_mountpoint()
    rvu,        \* ghost: a walk whose cover went with its removed name went on
                \* with the name while it was unhashed
    nebusy      \* ghost: FUSE_NOTIFY_DELETE failed with -EBUSY on a name
                \* nothing is mounted on

dvars == <<hashed, neg, cant, mbit, unc, mp, named, rooted, removed, nfs>>
pvars == <<ns, pc, tgt, pin, rmv, steps, seen, snap, lost, lostR>>
gvars == <<spin, ebusy, rvu, nebusy>>
vars == <<dvars, pvars, gvars>>

GM == {"gm_mounted", "gm_unlinked", "gm_lookup", "gm_alloc", "gm_set"}
\* in __detach_mounts() with namespace_sem and the pin, for a remover and
\* for d_invalidate()
Detaching == {"rm_umount", "rm_unpin", "inv_umount", "inv_unpin"}
WalkMid == {"w_flags", "w_lookup", "w_check1", "w_check2"}
Labels == {"idle", "attach", "rm_detach", "rm_delete", "inv_detach", "w_land",
           "fn_check", "fn_delete", "wr_lookup"}
          \cup GM \cup Detaching \cup WalkMid
\* where a task holds namespace_sem, where it holds a pin
NsLabels == GM \cup {"attach"} \cup Detaching
PinLabels == {"attach"} \cup Detaching

Unlinked(d) == ~hashed[d] /\ d \notin Roots        \* d_unlinked()
Stale(d) == mbit[d] /\ ~mp[d]
Pinned(d) == \E q \in Procs : pin[q] /\ tgt[q] = d
\* does a task other than p hold a reference to d
HeldByOther(p, d) == \E q \in Procs : q # p /\ pc[q] # "idle" /\ tgt[q] = d
Held(d) == \E q \in Procs : pc[q] # "idle" /\ tgt[q] = d
\* a remover and FUSE_NOTIFY_DELETE hold the inode lock of the parent from
\* finding the name to d_delete(), so only one of them works on a name
ParentLabels == {"rm_detach", "rm_umount", "rm_unpin", "rm_delete", "fn_check",
                 "fn_delete"}
ParentLocked(d) == \E q \in Procs : pc[q] \in ParentLabels /\ tgt[q] = d

\* maybe_free_mountpoint(): does d keep DCACHE_MOUNTED, h is d hashed then
Keep(d, h) ==
    CASE KEEP = "never" -> FALSE
      [] KEEP = "cant" -> cant[d]
      [] KEEP = "cant_unlinked" -> cant[d] /\ ~h /\ d \notin Roots
\* MUT = "setfree": the mark goes where the fold kept DCACHE_MOUNTED
FreeSet(d, h) == MUT = "setfree" /\ cant[d] /\ ~h /\ d \notin Roots

\* would find_submount() pick d again, b is DCACHE_MOUNTED by then
Repick(d, b) == b /\ (~cant[d] \/ MUT = "noskip")

\* the last mount, cover or pin left: maybe_free_mountpoint() frees it
Free(d, h) ==
    /\ mp' = [mp EXCEPT ![d] = FALSE]
    /\ mbit' = [mbit EXCEPT ![d] = Keep(d, h)]
    /\ unc' = [unc EXCEPT ![d] = @ \/ FreeSet(d, h)]

Init ==
    /\ hashed = [d \in Dentries |-> TRUE]
    /\ neg = [d \in Dentries |-> FALSE]
    /\ cant = [d \in Dentries |-> d \in Born]
    /\ mbit = [d \in Dentries |-> FALSE]
    /\ unc = [d \in Dentries |-> FALSE]
    /\ mp = [d \in Dentries |-> FALSE]
    /\ named = [d \in Dentries |-> 0]
    /\ rooted = [d \in Dentries |-> 0]
    /\ removed = [d \in Dentries |-> FALSE]
    /\ nfs \in [Dentries -> BOOLEAN]
    /\ \A d \in Born : ~nfs[d]
    /\ ns = NoProc
    /\ pc = [p \in Procs |-> "idle"]
    /\ tgt = [p \in Procs |-> CHOOSE d \in Dentries : TRUE]
    /\ pin = [p \in Procs |-> FALSE]
    /\ rmv = [p \in Procs |-> FALSE]
    /\ steps = [p \in Procs |-> 0]
    /\ seen = [p \in Procs |-> FALSE]
    /\ snap = [p \in Procs |-> FALSE]
    /\ lost = [p \in Procs |-> FALSE]
    /\ lostR = [p \in Procs |-> FALSE]
    /\ spin = FALSE
    /\ ebusy = FALSE
    /\ rvu = FALSE
    /\ nebusy = FALSE

(***************************************************************************)
(* Mounting. do_lock_mount() and lock_mount_exact() take namespace_sem and *)
(* refuse a cant_mount() dentry before get_mountpoint(). attach_recursive_ *)
(* mnt() calls get_mountpoint() on the root of the tree it attaches, a     *)
(* bind source included, without that check. So any positive dentry can   *)
(* get here.                                                               *)
(***************************************************************************)
MountBegin(p, d) ==
    /\ pc[p] = "idle"
    /\ ns = NoProc
    /\ ~neg[d]
    /\ ns' = p
    /\ pc' = [pc EXCEPT ![p] = "gm_mounted"]
    /\ tgt' = [tgt EXCEPT ![p] = d]
    /\ steps' = [steps EXCEPT ![p] = 0]
    /\ UNCHANGED <<dvars, pin, rmv, seen, snap, lost, lostR, gvars>>

\* one step of get_mountpoint() to label l
Step(p, l) ==
    /\ pc' = [pc EXCEPT ![p] = l]
    /\ steps' = [steps EXCEPT ![p] = @ + 1]
\* get_mountpoint() fails, the caller drops namespace_sem
Fail(p) ==
    /\ pc' = [pc EXCEPT ![p] = "idle"]
    /\ steps' = [steps EXCEPT ![p] = @ + 1]
    /\ ns' = NoProc

\* if (d_mountpoint(dentry))
GmMounted(p) ==
    /\ pc[p] = "gm_mounted"
    /\ Step(p, IF mbit[tgt[p]] THEN "gm_unlinked" ELSE "gm_alloc")
    /\ UNCHANGED <<dvars, ns, tgt, pin, rmv, seen, snap, lost, lostR, gvars>>

\* if (d_unlinked(dentry)) return -ENOENT;
GmUnlinked(p) ==
    /\ pc[p] = "gm_unlinked"
    /\ IF Unlinked(tgt[p])
       THEN Fail(p)
       ELSE Step(p, "gm_lookup") /\ UNCHANGED ns
    /\ UNCHANGED <<dvars, tgt, pin, rmv, seen, snap, lost, lostR, gvars>>

\* lookup_mountpoint() under mount_lock: pins it if it is there
GmLookup(p) ==
    /\ pc[p] = "gm_lookup"
    /\ IF mp[tgt[p]]
       THEN Step(p, "attach") /\ pin' = [pin EXCEPT ![p] = TRUE]
       ELSE Step(p, "gm_alloc") /\ UNCHANGED pin
    /\ UNCHANGED <<dvars, ns, tgt, rmv, seen, snap, lost, lostR, gvars>>

\* kmalloc_obj(struct mountpoint) can fail
GmAlloc(p) ==
    /\ pc[p] = "gm_alloc"
    /\ \/ Step(p, "gm_set") /\ UNCHANGED ns
       \/ Fail(p)
    /\ UNCHANGED <<dvars, tgt, pin, rmv, seen, snap, lost, lostR, gvars>>

\* d_set_mounted() returns -ENOENT
SetEnoent(d) == Unlinked(d) \/ (CHECK_CANT /\ cant[d])

\* d_set_mounted() under rename_lock and d_lock, then get_mountpoint()
GmSet(p) ==
    LET d == tgt[p] IN
    /\ pc[p] = "gm_set"
    /\ \/ \* an ancestor is unhashed, or SetEnoent(d): -ENOENT
          /\ Fail(p)
          /\ UNCHANGED <<dvars, pin, gvars>>
       \/ \* -EBUSY
          /\ ~SetEnoent(d)
          /\ mbit[d]
          /\ ebusy' = TRUE
          /\ IF EBUSY = "retry"
             THEN Step(p, "gm_mounted") /\ UNCHANGED ns
             ELSE Fail(p)
          /\ UNCHANGED <<dvars, pin, spin, rvu, nebusy>>
       \/ \* sets DCACHE_MOUNTED, the new mountpoint goes into the hash pinned
          /\ ~SetEnoent(d)
          /\ ~mbit[d]
          /\ mbit' = [mbit EXCEPT ![d] = TRUE]
          /\ mp' = [mp EXCEPT ![d] = TRUE]
          /\ pin' = [pin EXCEPT ![p] = TRUE]
          /\ Step(p, "attach")
          /\ UNCHANGED <<hashed, neg, cant, unc, named, rooted, removed, nfs, ns,
                         gvars>>
    /\ UNCHANGED <<tgt, rmv, seen, snap, lost, lostR>>

\* the caller mounts on it or not, unlock_mount(): unpin, namespace_unlock().
\* attach_recursive_mnt() pins the root of the tree it attaches while it
\* holds the pin on the destination; with namespace_sem held that is the
\* same as two get_mountpoint() runs, one pin each.
Attach(p) ==
    LET d == tgt[p] IN
    /\ pc[p] = "attach"
    /\ \E kind \in {"none", "named", "rooted"} :
         LET n == named[d] + (IF kind = "named" THEN 1 ELSE 0)
             r == rooted[d] + (IF kind = "rooted" THEN 1 ELSE 0)
         IN /\ named' = [named EXCEPT ![d] = n]
            /\ rooted' = [rooted EXCEPT ![d] = r]
            /\ IF n + r = 0
               THEN Free(d, hashed[d])
               ELSE UNCHANGED <<mp, mbit, unc>>
    /\ pin' = [pin EXCEPT ![p] = FALSE]
    /\ pc' = [pc EXCEPT ![p] = "idle"]
    /\ ns' = NoProc
    /\ UNCHANGED <<hashed, neg, cant, removed, nfs, tgt, rmv, steps, seen, snap,
                   lost, lostR, gvars>>

\* A mount on d goes: umount_tree() under namespace_sem, or the covers an
\* unmounted mount drops in mntput_final_locked() without it. Only a pin
\* keeps the mountpoint then.
Umount(d) ==
    /\ \/ /\ named[d] > 0
          /\ named' = [named EXCEPT ![d] = @ - 1]
          /\ UNCHANGED rooted
       \/ /\ rooted[d] > 0
          /\ rooted' = [rooted EXCEPT ![d] = @ - 1]
          /\ UNCHANGED named
    /\ IF named[d] + rooted[d] = 1 /\ ~Pinned(d)
       THEN Free(d, hashed[d])
       ELSE UNCHANGED <<mp, mbit, unc>>
    /\ UNCHANGED <<hashed, neg, cant, removed, nfs, pvars, gvars>>

(***************************************************************************)
(* __detach_mounts(), for a remover (vfs_rmdir(), vfs_unlink(),            *)
(* vfs_rename() on the victim) and for d_invalidate(). FUSE_NOTIFY_DELETE  *)
(* doesn't get here: it d_invalidate()s first, see FnBegin.               *)
(* `removed` is cant_mount() at the start. With namespace_sem and          *)
(* mount_lock it pins the mountpoint, then under d_lock marks the name     *)
(* and unhashes it; umount_tree() takes the mounts a walk finds by name,   *)
(* the ones on the root of their parent stay on a removed name; the unpin  *)
(* frees the mountpoint if nothing is left.                                *)
(***************************************************************************)
\* p (at "rm_detach" or "inv_detach") runs detach_mounts() on tgt[p]. It
\* returns without namespace_sem when DCACHE_MOUNTED is clear. Otherwise
\* __detach_mounts() samples `removed` on entry, before namespace_sem: an
\* invalidator may have sampled it before a remover's dont_mount() (early).
DetachBegin(p, umount, done) ==
    LET d == tgt[p] IN
    /\ ns = NoProc \/ ~mbit[d]
    /\ IF ~mp[d]
       THEN \* lookup_mountpoint() finds nothing: return. d_invalidate()'s
            \* find_submount() picks the same victim again if it still looks
            \* mounted.
            /\ pc' = [pc EXCEPT ![p] = done]
            /\ spin' = (spin \/ (pc[p] = "inv_detach" /\ Repick(d, mbit[d])))
            /\ UNCHANGED <<dvars, ns, tgt, pin, rmv, steps, seen, snap, lost, lostR,
                           ebusy, rvu, nebusy>>
       ELSE /\ ns = NoProc
            /\ ns' = p
            /\ pin' = [pin EXCEPT ![p] = TRUE]
            /\ \E early \in BOOLEAN :
                 /\ early => pc[p] = "inv_detach"
                 /\ rmv' = [rmv EXCEPT ![p] = cant[d] /\ ~early]
            /\ hashed' = [hashed EXCEPT ![d] = FALSE]
            /\ unc' = [unc EXCEPT ![d] =
                          @ \/ (MARK = "uncovered" /\ rmv'[p]
                                /\ MUT \notin {"setfree", "setlate"})]
            /\ pc' = [pc EXCEPT ![p] = umount]
            /\ UNCHANGED <<neg, cant, mbit, mp, named, rooted, removed, nfs, tgt,
                           steps, seen, snap, lost, lostR, gvars>>

\* umount_tree() and the covers: the mounts a walk finds by name go, those
\* on the root of their parent stay on a removed name
DetachUmount(p, unpin) ==
    LET d == tgt[p]
        r == IF rmv[p] /\ MUT # "rootedgo" THEN rooted[d] ELSE 0
        \* w's cover went: a walk by name with mounts on the name, a walk
        \* on the root of a bind of the name with mounts on that root
        took(w) == /\ tgt[w] = d
                   /\ seen[w]
                   /\ \/ pc[w] \in WalkMid /\ named[d] > 0
                      \/ pc[w] = "wr_lookup" /\ r < rooted[d]
    IN
    /\ named' = [named EXCEPT ![d] = 0]
    /\ rooted' = [rooted EXCEPT ![d] = r]
    /\ lost' = [w \in Procs |-> lost[w] \/ (rmv[p] /\ took(w))]
    /\ lostR' = [w \in Procs |-> lostR[w] \/ (cant[d] /\ took(w))]
    /\ pc' = [pc EXCEPT ![p] = unpin]
    /\ UNCHANGED <<hashed, neg, cant, mbit, unc, mp, removed, nfs, ns, tgt, pin,
                   rmv, steps, seen, snap, gvars>>

\* unpin_mountpoint(): maybe_free_mountpoint(), namespace_unlock()
DetachUnpin(p, done) ==
    LET d == tgt[p] IN
    /\ pin' = [pin EXCEPT ![p] = FALSE]
    /\ IF named[d] + rooted[d] = 0
       THEN /\ mp' = [mp EXCEPT ![d] = FALSE]
            /\ mbit' = [mbit EXCEPT ![d] = Keep(d, hashed[d])]
            /\ unc' = [unc EXCEPT ![d] =
                          \/ @
                          \/ FreeSet(d, hashed[d])
                          \/ (MUT = "setlate" /\ rmv[p])]
       ELSE /\ unc' = [unc EXCEPT ![d] = @ \/ (MUT = "setlate" /\ rmv[p])]
            /\ UNCHANGED <<mp, mbit>>
    /\ ns' = NoProc
    /\ pc' = [pc EXCEPT ![p] = done]
    /\ spin' = (spin \/ (pc[p] = "inv_unpin" /\ Repick(d, mbit'[d])))
    /\ UNCHANGED <<hashed, neg, cant, named, rooted, removed, nfs, tgt, rmv, steps,
                   seen, snap, lost, lostR, ebusy, rvu, nebusy>>

\* the remover's dont_mount(), after ->rmdir() or friends removed the name,
\* under the inode locks of the parent and of the victim (the victim's
\* orders it against the cant_mount() check of do_lock_mount())
RmMark(p, d) ==
    /\ pc[p] = "idle"
    /\ ~ParentLocked(d)
    /\ ~neg[d]
    /\ d \notin Roots
    /\ d \notin Born
    /\ cant' = [cant EXCEPT ![d] = TRUE]
    /\ removed' = [removed EXCEPT ![d] = TRUE]
    /\ pc' = [pc EXCEPT ![p] = "rm_detach"]
    /\ tgt' = [tgt EXCEPT ![p] = d]
    /\ UNCHANGED <<hashed, neg, mbit, unc, mp, named, rooted, nfs, ns, pin,
                   rmv, steps, seen, snap, lost, lostR, gvars>>

RmDetachBegin(p) == pc[p] = "rm_detach" /\ DetachBegin(p, "rm_umount", "rm_delete")
RmDetachUmount(p) == pc[p] = "rm_umount" /\ DetachUmount(p, "rm_unpin")
RmDetachUnpin(p) == pc[p] = "rm_unpin" /\ DetachUnpin(p, "rm_delete")

\* d_delete() with the only reference clears the bits with the inode
DeleteClear(d) ==
    IF MARK = "mounted"
    THEN mbit' = [mbit EXCEPT ![d] = FALSE] /\ UNCHANGED unc
    ELSE /\ unc' = [unc EXCEPT ![d] = @ /\ MUT = "nodelclear"]
         /\ UNCHANGED mbit

\* d_delete(): the only reference makes it negative and clears the bits,
\* otherwise __d_drop()
RmDelete(p) ==
    LET d == tgt[p] IN
    /\ pc[p] = "rm_delete"
    /\ \/ /\ ~mp[d]
          /\ ~HeldByOther(p, d)
          /\ \E drop \in BOOLEAN :
                hashed' = [hashed EXCEPT ![d] = hashed[d] /\ ~drop]
          /\ neg' = [neg EXCEPT ![d] = TRUE]
          /\ cant' = [cant EXCEPT ![d] = FALSE]
          /\ DeleteClear(d)
          /\ removed' = [removed EXCEPT ![d] = FALSE]
       \/ /\ hashed' = [hashed EXCEPT ![d] = FALSE]
          /\ UNCHANGED <<neg, cant, mbit, unc, removed, nfs>>
       \/ \* NFS silly rename: vfs_unlink() skips d_delete(), the dentry
          \* stays hashed under its .nfsXXXX name
          /\ nfs[d]
          /\ UNCHANGED <<hashed, neg, cant, mbit, unc, removed, nfs>>
    /\ pc' = [pc EXCEPT ![p] = "idle"]
    /\ UNCHANGED <<mp, named, rooted, nfs, ns, tgt, pin, rmv, steps, seen, snap,
                   lost, lostR, gvars>>

(***************************************************************************)
(* d_invalidate(): a failed ->d_revalidate(), FUSE_NOTIFY_INVAL_ENTRY,     *)
(* nfs. It unhashes the name, then find_submount() picks a victim below    *)
(* it with DCACHE_MOUNTED and without DCACHE_CANT_MOUNT and detach_mounts() *)
(* runs on it, until there is none.                                        *)
(***************************************************************************)
Unhash(d) ==
    /\ hashed[d]
    /\ d \notin Roots
    /\ hashed' = [hashed EXCEPT ![d] = FALSE]
    /\ UNCHANGED <<neg, cant, mbit, unc, mp, named, rooted, removed, nfs, pvars,
                   gvars>>

InvPick(p, v) ==
    /\ pc[p] = "idle"
    /\ Repick(v, mbit[v])
    /\ pc' = [pc EXCEPT ![p] = "inv_detach"]
    /\ tgt' = [tgt EXCEPT ![p] = v]
    /\ UNCHANGED <<dvars, ns, pin, rmv, steps, seen, snap, lost, lostR, gvars>>

InvDetachBegin(p) == pc[p] = "inv_detach" /\ DetachBegin(p, "inv_umount", "idle")
InvDetachUmount(p) == pc[p] = "inv_umount" /\ DetachUmount(p, "inv_unpin")
InvDetachUnpin(p) == pc[p] = "inv_unpin" /\ DetachUnpin(p, "idle")

(***************************************************************************)
(* FUSE_NOTIFY_DELETE: fuse_reverse_inval_entry() finds the hashed name,   *)
(* d_invalidate()s it, then refuses with -EBUSY if d_mountpoint(), else    *)
(* dont_mount() and d_delete(), all under the inode lock of the parent.    *)
(* The detach of d_invalidate() is InvPick and friends above.              *)
(***************************************************************************)
FnBegin(p, d) ==
    /\ pc[p] = "idle"
    /\ ~ParentLocked(d)
    /\ ~nfs[d]
    /\ hashed[d]
    /\ ~neg[d]
    /\ d \notin Roots
    /\ d \notin Born
    /\ hashed' = [hashed EXCEPT ![d] = FALSE]
    /\ pc' = [pc EXCEPT ![p] = "fn_check"]
    /\ tgt' = [tgt EXCEPT ![p] = d]
    /\ UNCHANGED <<neg, cant, mbit, unc, mp, named, rooted, removed, nfs, ns, pin,
                   rmv, steps, seen, snap, lost, lostR, gvars>>

FnCheck(p) ==
    LET d == tgt[p] IN
    /\ pc[p] = "fn_check"
    /\ pc' = [pc EXCEPT ![p] = IF mbit[d] THEN "idle" ELSE "fn_delete"]
    /\ IF mbit[d]
       THEN /\ nebusy' = (nebusy \/ (named[d] + rooted[d] = 0 /\ ~Pinned(d)))
            /\ UNCHANGED dvars
       ELSE /\ cant' = [cant EXCEPT ![d] = TRUE]
            /\ removed' = [removed EXCEPT ![d] = TRUE]
            /\ UNCHANGED <<hashed, neg, mbit, unc, mp, named, rooted, nfs, nebusy>>
    /\ UNCHANGED <<ns, tgt, pin, rmv, steps, seen, snap, lost, lostR, spin, ebusy, rvu>>

\* d_delete() of the name it removed
FnDelete(p) ==
    LET d == tgt[p] IN
    /\ pc[p] = "fn_delete"
    /\ \/ /\ ~mp[d]
          /\ ~HeldByOther(p, d)
          /\ \E drop \in BOOLEAN :
                hashed' = [hashed EXCEPT ![d] = hashed[d] /\ ~drop]
          /\ neg' = [neg EXCEPT ![d] = TRUE]
          /\ cant' = [cant EXCEPT ![d] = FALSE]
          /\ DeleteClear(d)
          /\ removed' = [removed EXCEPT ![d] = FALSE]
       \/ /\ hashed' = [hashed EXCEPT ![d] = FALSE]
          /\ UNCHANGED <<neg, cant, mbit, unc, removed, nfs>>
    /\ pc' = [pc EXCEPT ![p] = "idle"]
    /\ UNCHANGED <<mp, named, rooted, nfs, ns, tgt, pin, rmv, steps, seen, snap,
                   lost, lostR, gvars>>

(***************************************************************************)
(* The rest of the dcache.                                                 *)
(***************************************************************************)
\* d_splice_alias() hashes a directory's unhashed alias again: nfs after
\* d_invalidate(), fuse for a nodeid it hands out again (REVIVE for a
\* removed one; an NFS handle of a removed directory is stale), a born
\* dentry with BORN_REHASH.
Rehash(d) ==
    /\ ~hashed[d]
    /\ ~neg[d]
    /\ d \notin Roots
    /\ d \in Born => BORN_REHASH
    /\ removed[d] => REVIVE /\ ~nfs[d]
    /\ hashed' = [hashed EXCEPT ![d] = TRUE]
    /\ IF RCLEAR /\ MARK = "uncovered"
       THEN unc' = [unc EXCEPT ![d] = FALSE]
       ELSE UNCHANGED unc
    \* idealized: the kernel can't look for a mountpoint under d_lock
    /\ IF RCLEAR /\ MARK = "mounted" /\ cant[d] /\ ~mp[d]
       THEN mbit' = [mbit EXCEPT ![d] = FALSE]
       ELSE UNCHANGED mbit
    /\ UNCHANGED <<neg, cant, mp, named, rooted, removed, nfs, pvars, gvars>>

\* copy_tree() (clone and unshare with CLONE_NEWNS, open_tree(OPEN_TREE_CLONE),
\* bind -R, propagation) and reparent() put mounts on an existing struct
\* mountpoint under namespace_sem, without get_mountpoint() and its checks.
\* A copy of a mount on the name is one on the name, or one on the root of
\* its parent if the copy is rooted at the name.
CopyTree(d) ==
    /\ ns = NoProc
    /\ mp[d]
    /\ \/ /\ named[d] > 0
          /\ named' = [named EXCEPT ![d] = @ + 1]
          /\ UNCHANGED rooted
       \/ /\ named[d] + rooted[d] > 0
          /\ rooted' = [rooted EXCEPT ![d] = @ + 1]
          /\ UNCHANGED named
    /\ UNCHANGED <<hashed, neg, cant, mbit, unc, mp, removed, nfs, pvars, gvars>>

\* a create instantiates a hashed negative dentry
Create(d) ==
    /\ neg[d]
    /\ hashed[d]
    /\ neg' = [neg EXCEPT ![d] = FALSE]
    /\ UNCHANGED <<hashed, cant, mbit, unc, mp, named, rooted, removed, nfs, pvars,
                   gvars>>

\* the last reference is gone, the slot is reused by a new dentry
Evict(d) ==
    /\ ~mp[d]
    /\ ~Held(d)
    /\ hashed' = [hashed EXCEPT ![d] = TRUE]
    /\ \E n \in BOOLEAN : neg' = [neg EXCEPT ![d] = n /\ d \notin Born]
    /\ cant' = [cant EXCEPT ![d] = d \in Born]
    /\ mbit' = [mbit EXCEPT ![d] = FALSE]
    /\ unc' = [unc EXCEPT ![d] = FALSE]
    /\ removed' = [removed EXCEPT ![d] = FALSE]
    /\ \E f \in BOOLEAN : nfs' = [nfs EXCEPT ![d] = f /\ d \notin Born]
    /\ UNCHANGED <<mp, named, rooted, pvars, gvars>>

(***************************************************************************)
(* A ref-walk that found a name. An RCU walk doesn't go on with a name    *)
(* __detach_mounts() unhashed: __d_lookup_rcu() re-checks d_unhashed()     *)
(* after it read d_seq, a walk that found the name before fails its d_seq  *)
(* check at the next step or when it leaves RCU mode, and with             *)
(* DCACHE_MOUNTED still set __follow_mount_rcu() validates nd->m_seq (see  *)
(* ../litmus/). It restarts as a ref-walk, which doesn't find the name.    *)
(* WALK_HELD walks (".." and the in-place step of umount(".")) aren't      *)
(* trapped; a ".." into a removed directory finds an empty S_DEAD one.     *)
(***************************************************************************)
WFind(p, d) ==
    /\ pc[p] = "idle"
    /\ hashed[d]
    /\ ~neg[d]
    /\ d \notin Roots
    /\ pc' = [pc EXCEPT ![p] = "w_flags"]
    /\ tgt' = [tgt EXCEPT ![p] = d]
    /\ seen' = [seen EXCEPT ![p] = named[d] > 0]
    /\ lost' = [lost EXCEPT ![p] = FALSE]
    /\ lostR' = [lostR EXCEPT ![p] = FALSE]
    /\ UNCHANGED <<dvars, ns, pin, rmv, steps, snap, gvars>>

\* a walk that goes on with an unhashed name whose cover went with it
Land(p, d, l) == rvu' = (rvu \/ (l = "w_land" /\ lost[p] /\ ~hashed[d]))

\* traverse_mounts(): the flags snapshot. "mounted": the check sits in the
\* DCACHE_MOUNTED branch. "uncovered": the bit is in DCACHE_MANAGED_DENTRY,
\* lookup_mnt() only with DCACHE_MOUNTED, the check after it.
WFlags(p) ==
    LET d == tgt[p]
        l == IF mbit[d] THEN "w_lookup"
             ELSE IF MARK = "uncovered" /\ unc[d] /\ MUT # "nomanaged"
                  THEN "w_check1"
             ELSE "w_land"
    IN /\ pc[p] = "w_flags"
       /\ pc' = [pc EXCEPT ![p] = l]
       /\ snap' = [snap EXCEPT ![p] = unc[d]]
       /\ Land(p, d, l)
       /\ UNCHANGED <<dvars, ns, tgt, pin, rmv, steps, seen, lost, lostR, spin, ebusy,
                      nebusy>>

\* __traverse_mounts(): lookup_mnt() crosses onto a mount
WLookup(p) ==
    /\ pc[p] = "w_lookup"
    /\ pc' = [pc EXCEPT ![p] = IF named[tgt[p]] > 0 THEN "idle" ELSE "w_check1"]
    /\ UNCHANGED <<dvars, ns, tgt, pin, rmv, steps, seen, snap, lost, lostR, gvars>>

\* mountpoint_removed(), first load: the mark
WCheck1(p) ==
    LET d == tgt[p]
        m == CASE MARK = "mounted" -> cant[d]
               [] MUT = "snapshot" -> snap[p]
               [] OTHER -> unc[d]
        l == IF m THEN "w_check2" ELSE "w_land"
    IN /\ pc[p] = "w_check1"
       /\ pc' = [pc EXCEPT ![p] = l]
       /\ Land(p, d, l)
       /\ UNCHANGED <<dvars, ns, tgt, pin, rmv, steps, seen, snap, lost, lostR, spin,
                      ebusy, nebusy>>

\* mountpoint_removed(), second load: d_unhashed(), -ESTALE if it is
WCheck2(p) ==
    LET d == tgt[p]
        l == IF ~hashed[d] THEN "idle" ELSE "w_land"
    IN /\ pc[p] = "w_check2"
       /\ pc' = [pc EXCEPT ![p] = l]
       /\ Land(p, d, l)
       /\ UNCHANGED <<dvars, ns, tgt, pin, rmv, steps, seen, snap, lost, lostR, spin,
                      ebusy, nebusy>>

\* A walk on the root of a bind of d with a mount on that root: it got to d
\* by crossing onto the bind, not by its name. lookup_mnt() finds the mount
\* on the root, otherwise the walk goes on with d: mountpoint_removed() is
\* false there (path_mounted()), the trap leaves such roots alone.
WFindRoot(p, d) ==
    /\ pc[p] = "idle"
    /\ ~neg[d]
    /\ rooted[d] > 0
    /\ pc' = [pc EXCEPT ![p] = "wr_lookup"]
    /\ tgt' = [tgt EXCEPT ![p] = d]
    /\ seen' = [seen EXCEPT ![p] = TRUE]
    /\ lost' = [lost EXCEPT ![p] = FALSE]
    /\ lostR' = [lostR EXCEPT ![p] = FALSE]
    /\ UNCHANGED <<dvars, ns, pin, rmv, steps, snap, gvars>>

WRLookup(p) ==
    LET d == tgt[p]
        l == IF rooted[d] > 0 THEN "idle" ELSE "w_land"
    IN /\ pc[p] = "wr_lookup"
       /\ pc' = [pc EXCEPT ![p] = l]
       /\ Land(p, d, l)
       /\ UNCHANGED <<dvars, ns, tgt, pin, rmv, steps, seen, snap, lost, lostR,
                      spin, ebusy, nebusy>>

\* the walk goes on with the dentry it found
WLand(p) ==
    /\ pc[p] = "w_land"
    /\ pc' = [pc EXCEPT ![p] = "idle"]
    /\ UNCHANGED <<dvars, ns, tgt, pin, rmv, steps, seen, snap, lost, lostR, gvars>>

ProcStep(p) ==
    \/ GmMounted(p) \/ GmUnlinked(p) \/ GmLookup(p) \/ GmAlloc(p) \/ GmSet(p)
    \/ Attach(p)
    \/ RmDetachBegin(p) \/ RmDetachUmount(p) \/ RmDetachUnpin(p) \/ RmDelete(p)
    \/ InvDetachBegin(p) \/ InvDetachUmount(p) \/ InvDetachUnpin(p)
    \/ WFlags(p) \/ WLookup(p) \/ WCheck1(p) \/ WCheck2(p) \/ WLand(p)
    \/ WRLookup(p)
    \/ FnCheck(p) \/ FnDelete(p)

Next ==
    \/ \E p \in Procs, d \in Dentries : MountBegin(p, d) \/ RmMark(p, d)
                                       \/ WFind(p, d) \/ InvPick(p, d)
                                       \/ FnBegin(p, d) \/ WFindRoot(p, d)
    \/ \E p \in Procs : ProcStep(p)
    \/ \E d \in Dentries : Umount(d) \/ Unhash(d) \/ Rehash(d) \/ Create(d)
                           \/ Evict(d) \/ CopyTree(d)

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* Properties.                                                             *)
(***************************************************************************)
TypeOK ==
    /\ hashed \in [Dentries -> BOOLEAN]
    /\ neg \in [Dentries -> BOOLEAN]
    /\ cant \in [Dentries -> BOOLEAN]
    /\ mbit \in [Dentries -> BOOLEAN]
    /\ unc \in [Dentries -> BOOLEAN]
    /\ mp \in [Dentries -> BOOLEAN]
    /\ named \in [Dentries -> Nat]
    /\ rooted \in [Dentries -> Nat]
    /\ removed \in [Dentries -> BOOLEAN]
    /\ nfs \in [Dentries -> BOOLEAN]
    /\ ns \in Procs \cup {NoProc}
    /\ pc \in [Procs -> Labels]
    /\ tgt \in [Procs -> Dentries]
    /\ pin \in [Procs -> BOOLEAN]
    /\ rmv \in [Procs -> BOOLEAN]
    /\ steps \in [Procs -> Nat]
    /\ seen \in [Procs -> BOOLEAN]
    /\ snap \in [Procs -> BOOLEAN]
    /\ lost \in [Procs -> BOOLEAN]
    /\ lostR \in [Procs -> BOOLEAN]
    /\ spin \in BOOLEAN
    /\ ebusy \in BOOLEAN
    /\ rvu \in BOOLEAN
    /\ nebusy \in BOOLEAN

\* get_mountpoint() takes at most five steps: it has no retry loop
Bounded == \A p \in Procs : steps[p] <= 5

\* -EBUSY from d_set_mounted() only for a removed name that kept the bit,
\* has no mountpoint and was hashed again
EbusyRemoved ==
    \A p \in Procs :
        (pc[p] = "gm_set" /\ ~SetEnoent(tgt[p]) /\ mbit[tgt[p]])
            => ~mp[tgt[p]] /\ removed[tgt[p]] /\ tgt[p] \notin Born

\* only a removed name carries DCACHE_MOUNTED without a mountpoint while it
\* is not unlinked
NoStaleLive ==
    \A d \in Dentries : Stale(d) /\ ~Unlinked(d) => removed[d] /\ d \notin Born

\* d_invalidate()'s find_submount() loop ends
NoSpin == ~spin

\* a walk that found a covered name doesn't go on with it once the cover
\* went with the name (needs that no removed directory is hashed again)
NoReveal == \A p \in Procs : pc[p] = "w_land" => ~lost[p]

\* not while the name is unhashed, also when removed directories come back
NoRevealUnhashed == ~rvu

\* NOT a property of the trap, a known gap: the cover may go in a
\* d_invalidate() that runs before the remover's dont_mount() or samples
\* `removed` before it. Expected to fail with three tasks.
NoRevealRemoved == \A p \in Procs : pc[p] = "w_land" => ~lostR[p]

\* DCACHE_MOUNTED means exactly that a struct mountpoint exists
MountedExact == \A d \in Dentries : mbit[d] <=> mp[d]

\* d_set_mounted() never answers -EBUSY to get_mountpoint()
NoEbusy == ~ebusy

\* the separate bit is only ever on a removed name
UncCant == \A d \in Dentries : unc[d] => cant[d] /\ removed[d]

\* FUSE_NOTIFY_DELETE never fails with -EBUSY on a name nothing is mounted on
NoNotifyEbusy == ~nebusy

\* for TLC: keep the counters finite
Constraint ==
    /\ \A d \in Dentries : named[d] <= 1 /\ rooted[d] <= 1
    /\ \A p \in Procs : steps[p] <= 6

=============================================================================
