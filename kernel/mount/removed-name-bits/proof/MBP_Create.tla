-------------------- MODULE MBP_Create --------------------
EXTENDS MountedBitInv, TLAPS

LEMMA Create_Inv_Type == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Type'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Create, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Create_Inv_NsHolder == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_NsHolder'
<1>1. UNCHANGED <<ns, pc>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_NsHolder, NsLabels, GM, Detaching
LEMMA Create_Inv_NsOwner == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_NsOwner'
<1>1. UNCHANGED <<ns, pc>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_NsOwner, NsLabels, GM, Detaching
LEMMA Create_Inv_Pin == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Pin'
<1>1. UNCHANGED <<pc, pin>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Pin, PinLabels, Detaching
LEMMA Create_Inv_PinMp == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_PinMp'
<1>1. UNCHANGED <<mp, pc, tgt>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_PinMp, PinLabels, Detaching
LEMMA Create_Inv_Exact == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Exact'
<1>1. UNCHANGED <<mbit, mp>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Exact
LEMMA Create_Inv_MountsMp == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_MountsMp'
<1>1. UNCHANGED <<mp, named, rooted>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_MountsMp
LEMMA Create_Inv_MpUsed == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_MpUsed'
<1>1. UNCHANGED <<mp, named, rooted, tgt, pin>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_MpUsed, Pinned
LEMMA Create_Inv_Born == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Born'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Create, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Create_Inv_Cant == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Cant'
<1>1. UNCHANGED <<cant, removed>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Cant
LEMMA Create_Inv_Removed == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Removed'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Create, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Create_Inv_Remover == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Remover'
<1>1. UNCHANGED <<removed, pc, tgt>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Remover
LEMMA Create_Inv_FnTgt == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_FnTgt'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Create, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Create_Inv_InvTgt == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_InvTgt'
<1>1. UNCHANGED <<pc, tgt>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_InvTgt
LEMMA Create_Inv_Rmv == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Rmv'
<1>1. UNCHANGED <<unc, removed, pc, tgt, rmv>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Rmv, Detaching
LEMMA Create_Inv_UnpinClean == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_UnpinClean'
<1>1. UNCHANGED <<named, rooted, pc, tgt, rmv>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_UnpinClean
LEMMA Create_Inv_RootWalk == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_RootWalk'
<1>1. UNCHANGED <<pc, lost>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_RootWalk
LEMMA Create_Inv_Unc == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Unc'
<1>1. UNCHANGED <<cant, unc, removed>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Unc
LEMMA Create_Inv_GmBit == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_GmBit'
<1>1. UNCHANGED <<mbit, mp, pc, tgt>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_GmBit
LEMMA Create_Inv_Steps == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Steps'
<1>1. UNCHANGED <<pc, steps>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Steps, StepsOK
LEMMA Create_Inv_Spin == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Spin'
<1>1. UNCHANGED <<spin>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Spin
LEMMA Create_Inv_Ebusy == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Ebusy'
<1>1. UNCHANGED <<ebusy>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Ebusy
LEMMA Create_Inv_Nebusy == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Nebusy'
<1>1. UNCHANGED <<nebusy>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Nebusy
LEMMA Create_Inv_Lost == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Lost'
<1>1. UNCHANGED <<unc, removed, pc, tgt, lost>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Lost, WalkMid
LEMMA Create_Inv_Rvu == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Rvu'
<1>1. UNCHANGED <<rvu>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Rvu
LEMMA Create_Inv_DetachUnhashed == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_DetachUnhashed'
<1>1. UNCHANGED <<hashed, pc, tgt, rmv>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_DetachUnhashed, Detaching
LEMMA Create_Inv_LostUnhashed == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_LostUnhashed'
<1>1. UNCHANGED <<hashed, pc, tgt, lost>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_LostUnhashed, WalkMid
LEMMA Create_Inv_Land == ASSUME IInv, NEW d \in Dentries, Create(d) PROVE Inv_Land'
<1>1. UNCHANGED <<pc, lost>>
  BY SMTT(120) DEF Create, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Land

============================================================
