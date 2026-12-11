-------------------------- MODULE MountedBitInv --------------------------
(***************************************************************************)
(* The inductive invariant of MountedBit for the trap as merged:           *)
(* DCACHE_UNCOVERED marks the removed name, DCACHE_MOUNTED as in mainline. *)
(* CHECK_CANT, EBUSY and REVIVE are left open.                             *)
(***************************************************************************)
EXTENDS MountedBit

ASSUME Merged == MARK = "uncovered" /\ KEEP = "never" /\ MUT = "none" /\ RCLEAR = FALSE

\* a get_mountpoint() step only goes forward
StepsOK(p) ==
    /\ pc[p] = "gm_mounted" => steps[p] = 0
    /\ pc[p] = "gm_unlinked" => steps[p] = 1
    /\ pc[p] = "gm_lookup" => steps[p] = 2
    /\ pc[p] = "gm_alloc" => steps[p] \in {1, 3}
    /\ pc[p] = "gm_set" => steps[p] \in {2, 4}
    /\ steps[p] <= 5

Inv_Type ==
    TypeOK
Inv_NsHolder ==
    ns # NoProc => pc[ns] \in NsLabels
Inv_NsOwner ==
    \A p \in Procs : pc[p] \in NsLabels => ns = p
Inv_Pin ==
    \A p \in Procs : pin[p] <=> pc[p] \in PinLabels
Inv_PinMp ==
    \A p \in Procs : pc[p] \in PinLabels => mp[tgt[p]]
Inv_Exact ==
    \A d \in Dentries : mbit[d] <=> mp[d]
Inv_MountsMp ==
    \A d \in Dentries : named[d] + rooted[d] > 0 => mp[d]
Inv_MpUsed ==
    \A d \in Dentries : mp[d] => named[d] + rooted[d] > 0 \/ Pinned(d)
Inv_Born ==
    \A d \in Born : cant[d] /\ ~removed[d] /\ ~neg[d]
Inv_Cant ==
    \A d \in Dentries \ Born : cant[d] <=> removed[d]
Inv_Removed ==
    \A d \in Dentries : removed[d] => d \notin Roots /\ ~neg[d]
Inv_Remover ==
    \A p \in Procs : pc[p] \in {"rm_detach", "rm_umount", "rm_unpin", "rm_delete",
        "fn_delete"} => removed[tgt[p]]
Inv_FnTgt ==
    \A p \in Procs : pc[p] = "fn_check" =>
        ~neg[tgt[p]] /\ tgt[p] \notin Roots /\ tgt[p] \notin Born
Inv_InvTgt ==
    \A p \in Procs : pc[p] \in {"inv_detach", "inv_umount", "inv_unpin"}
        => tgt[p] \notin Born
Inv_Rmv ==
    \A p \in Procs : pc[p] \in Detaching /\ rmv[p] =>
        removed[tgt[p]] /\ unc[tgt[p]]
Inv_UnpinClean ==
    \A p \in Procs : pc[p] \in {"rm_unpin", "inv_unpin"} =>
        named[tgt[p]] = 0 /\ (~rmv[p] => rooted[tgt[p]] = 0)
Inv_RootWalk ==
    \A p \in Procs : pc[p] = "wr_lookup" => ~lost[p]
Inv_Unc ==
    \A d \in Dentries : unc[d] => cant[d] /\ removed[d]
Inv_GmBit ==
    \A p \in Procs : pc[p] \in {"gm_alloc", "gm_set"} /\ mbit[tgt[p]]
        => ~mp[tgt[p]]
Inv_Steps ==
    \A p \in Procs : StepsOK(p)
Inv_Spin ==
    ~spin
Inv_Ebusy ==
    ~ebusy
Inv_Nebusy ==
    ~nebusy
Inv_Lost ==
    \A p \in Procs : lost[p] /\ pc[p] \in WalkMid =>
        unc[tgt[p]] /\ removed[tgt[p]]
Inv_Rvu ==
    ~rvu
Inv_DetachUnhashed ==
    ~REVIVE => \A p \in Procs : pc[p] \in Detaching /\ rmv[p] =>
        ~hashed[tgt[p]]
Inv_LostUnhashed ==
    ~REVIVE => \A p \in Procs : lost[p] /\ pc[p] \in WalkMid =>
        ~hashed[tgt[p]]
Inv_Land ==
    ~REVIVE => \A p \in Procs : pc[p] = "w_land" => ~lost[p]

IInv ==
    /\ Inv_Type
    /\ Inv_NsHolder
    /\ Inv_NsOwner
    /\ Inv_Pin
    /\ Inv_PinMp
    /\ Inv_Exact
    /\ Inv_MountsMp
    /\ Inv_MpUsed
    /\ Inv_Born
    /\ Inv_Cant
    /\ Inv_Removed
    /\ Inv_Remover
    /\ Inv_FnTgt
    /\ Inv_InvTgt
    /\ Inv_Rmv
    /\ Inv_UnpinClean
    /\ Inv_RootWalk
    /\ Inv_Unc
    /\ Inv_GmBit
    /\ Inv_Steps
    /\ Inv_Spin
    /\ Inv_Ebusy
    /\ Inv_Nebusy
    /\ Inv_Lost
    /\ Inv_Rvu
    /\ Inv_DetachUnhashed
    /\ Inv_LostUnhashed
    /\ Inv_Land

=============================================================================
