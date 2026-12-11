-------------------- MODULE MBP_Attach --------------------
EXTENDS MountedBitInv, TLAPS

LEMMA Attach_Inv_Type == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Type'
<1> USE ConstAssumptions, Merged
<1>0. TypeOK BY DEF IInv, Inv_Type
<1>1. tgt[p] \in Dentries BY <1>0 DEF TypeOK
<1>2. /\ Keep(tgt[p], hashed[tgt[p]]) = FALSE
      /\ FreeSet(tgt[p], hashed[tgt[p]]) = FALSE
  BY DEF Keep, FreeSet
<1>3. PICK kind \in {"none", "named", "rooted"} :
        LET d == tgt[p]
            n == named[d] + (IF kind = "named" THEN 1 ELSE 0)
            r == rooted[d] + (IF kind = "rooted" THEN 1 ELSE 0)
        IN /\ named' = [named EXCEPT ![d] = n]
           /\ rooted' = [rooted EXCEPT ![d] = r]
           /\ \/ /\ mp' = [mp EXCEPT ![d] = FALSE]
                 /\ mbit' = [mbit EXCEPT ![d] = Keep(d, hashed[d])]
                 /\ unc' = [unc EXCEPT ![d] = @ \/ FreeSet(d, hashed[d])]
              \/ UNCHANGED <<mp, mbit, unc>>
  BY DEF Attach, Free
<1>4. named' \in [Dentries -> Nat] /\ rooted' \in [Dentries -> Nat]
  BY <1>0, <1>1, <1>3 DEF TypeOK
<1>5. mp' \in [Dentries -> BOOLEAN] BY <1>0, <1>1, <1>3 DEF TypeOK
<1>6. mbit' \in [Dentries -> BOOLEAN] BY <1>0, <1>1, <1>2, <1>3 DEF TypeOK
<1>7. unc' \in [Dentries -> BOOLEAN] BY <1>0, <1>1, <1>2, <1>3 DEF TypeOK
<1>8. /\ pin' = [pin EXCEPT ![p] = FALSE]
      /\ pc' = [pc EXCEPT ![p] = "idle"]
      /\ ns' = NoProc
      /\ UNCHANGED <<hashed, neg, cant, removed, nfs, tgt, rmv, steps, seen, snap,
                     lost, lostR, gvars>>
  BY DEF Attach
<1> QED BY <1>0, <1>4, <1>5, <1>6, <1>7, <1>8, SMTT(120) DEF Inv_Type, TypeOK, Labels, gvars
LEMMA Attach_Inv_NsHolder == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_NsHolder'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_NsOwner == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_NsOwner'
<1> USE ConstAssumptions
<1>0. TypeOK BY DEF IInv, Inv_Type
<1>1. /\ pc' = [pc EXCEPT ![p] = "idle"]
      /\ ns' = NoProc
      /\ pc[p] = "attach"
  BY DEF Attach
<1>2. ns = p BY <1>1 DEF IInv, Inv_NsOwner, NsLabels
<1>3. \A q \in Procs : pc[q] \in NsLabels => q = p BY <1>2 DEF IInv, Inv_NsOwner
<1> QED BY <1>0, <1>1, <1>3 DEF Inv_NsOwner, TypeOK, NsLabels, GM, Detaching
LEMMA Attach_Inv_Pin == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Pin'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_PinMp == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_PinMp'
<1> USE ConstAssumptions
<1>0. TypeOK BY DEF IInv, Inv_Type
<1>1. pc' = [pc EXCEPT ![p] = "idle"] /\ pc[p] = "attach" BY DEF Attach
<1>2. ns = p BY <1>1 DEF IInv, Inv_NsOwner, NsLabels
<1>3. \A q \in Procs : pc[q] \in PinLabels => q = p
  BY <1>2 DEF IInv, Inv_NsOwner, NsLabels, PinLabels
<1> QED BY <1>0, <1>1, <1>3 DEF Inv_PinMp, TypeOK, PinLabels, Detaching
LEMMA Attach_Inv_Exact == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Exact'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_MountsMp == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_MountsMp'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_MpUsed == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_MpUsed'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_Born == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Born'
<1>1. UNCHANGED <<neg, cant, removed>>
  BY SMTT(120) DEF Attach, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Born
LEMMA Attach_Inv_Cant == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Cant'
<1>1. UNCHANGED <<cant, removed>>
  BY SMTT(120) DEF Attach, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Cant
LEMMA Attach_Inv_Removed == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Removed'
<1>1. UNCHANGED <<neg, removed>>
  BY SMTT(120) DEF Attach, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Removed
LEMMA Attach_Inv_Remover == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Remover'
<1> USE ConstAssumptions
<1>0. TypeOK BY DEF IInv, Inv_Type
<1>1. pc' = [pc EXCEPT ![p] = "idle"] /\ removed' = removed /\ tgt' = tgt
  BY DEF Attach
<1> QED BY <1>0, <1>1 DEF IInv, Inv_Remover, TypeOK
LEMMA Attach_Inv_FnTgt == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_FnTgt'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_InvTgt == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_InvTgt'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_Rmv == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Rmv'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_UnpinClean == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_UnpinClean'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_RootWalk == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_RootWalk'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_Unc == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Unc'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_GmBit == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_GmBit'
<1> USE ConstAssumptions
<1>0. TypeOK BY DEF IInv, Inv_Type
<1>1. pc' = [pc EXCEPT ![p] = "idle"] /\ tgt' = tgt /\ pc[p] = "attach" BY DEF Attach
<1>2. ns = p BY <1>1 DEF IInv, Inv_NsOwner, NsLabels
<1>3. \A q \in Procs : pc[q] \in {"gm_alloc", "gm_set"} => q = p
  BY <1>2 DEF IInv, Inv_NsOwner, NsLabels, GM
<1> QED BY <1>0, <1>1, <1>3 DEF Inv_GmBit, TypeOK
LEMMA Attach_Inv_Steps == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Steps'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Steps, Inv_Type, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_Spin == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Spin'
<1>1. UNCHANGED <<spin>>
  BY SMTT(120) DEF Attach, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Spin
LEMMA Attach_Inv_Ebusy == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Ebusy'
<1>1. UNCHANGED <<ebusy>>
  BY SMTT(120) DEF Attach, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Ebusy
LEMMA Attach_Inv_Nebusy == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Nebusy'
<1>1. UNCHANGED <<nebusy>>
  BY SMTT(120) DEF Attach, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Nebusy
LEMMA Attach_Inv_Lost == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Lost'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_Rvu == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Rvu'
<1>1. UNCHANGED <<rvu>>
  BY SMTT(120) DEF Attach, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Rvu
LEMMA Attach_Inv_DetachUnhashed == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_DetachUnhashed'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_DetachUnhashed, Inv_Type, Inv_NsOwner, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_LostUnhashed == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_LostUnhashed'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Attach_Inv_Land == ASSUME IInv, NEW p \in Procs, Attach(p) PROVE Inv_Land'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Attach, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars

============================================================
