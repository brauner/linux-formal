-------------------- MODULE MBP_FnBegin --------------------
EXTENDS MountedBitInv, TLAPS

LEMMA FnBegin_Inv_Type == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Type'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_NsHolder == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_NsHolder'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_NsOwner == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_NsOwner'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_Pin == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Pin'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_PinMp == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_PinMp'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_Exact == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Exact'
<1>1. UNCHANGED <<mbit, mp>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Exact
LEMMA FnBegin_Inv_MountsMp == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_MountsMp'
<1>1. UNCHANGED <<mp, named, rooted>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_MountsMp
LEMMA FnBegin_Inv_MpUsed == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_MpUsed'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_Born == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Born'
<1>1. UNCHANGED <<neg, cant, removed>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Born
LEMMA FnBegin_Inv_Cant == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Cant'
<1>1. UNCHANGED <<cant, removed>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Cant
LEMMA FnBegin_Inv_Removed == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Removed'
<1>1. UNCHANGED <<neg, removed>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Removed
LEMMA FnBegin_Inv_Remover == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Remover'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_FnTgt == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_FnTgt'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_InvTgt == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_InvTgt'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_Rmv == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Rmv'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_UnpinClean == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_UnpinClean'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_RootWalk == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_RootWalk'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_Unc == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Unc'
<1>1. UNCHANGED <<cant, unc, removed>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Unc
LEMMA FnBegin_Inv_GmBit == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_GmBit'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_Steps == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Steps'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_Spin == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Spin'
<1>1. UNCHANGED <<spin>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Spin
LEMMA FnBegin_Inv_Ebusy == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Ebusy'
<1>1. UNCHANGED <<ebusy>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Ebusy
LEMMA FnBegin_Inv_Nebusy == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Nebusy'
<1>1. UNCHANGED <<nebusy>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Nebusy
LEMMA FnBegin_Inv_Lost == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Lost'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_Rvu == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Rvu'
<1>1. UNCHANGED <<rvu>>
  BY SMTT(120) DEF FnBegin, ParentLocked, ParentLabels, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Rvu
LEMMA FnBegin_Inv_DetachUnhashed == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_DetachUnhashed'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_LostUnhashed == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_LostUnhashed'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA FnBegin_Inv_Land == ASSUME IInv, NEW p \in Procs, NEW d \in Dentries, FnBegin(p, d) PROVE Inv_Land'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, FnBegin, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars

============================================================
