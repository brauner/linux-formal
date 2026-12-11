-------------------- MODULE MBP_Umount --------------------
EXTENDS MountedBitInv, TLAPS

LEMMA Umount_Inv_Type == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Type'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_NsHolder == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_NsHolder'
<1>1. UNCHANGED <<ns, pc>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_NsHolder, NsLabels, GM, Detaching
LEMMA Umount_Inv_NsOwner == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_NsOwner'
<1>1. UNCHANGED <<ns, pc>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_NsOwner, NsLabels, GM, Detaching
LEMMA Umount_Inv_Pin == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Pin'
<1>1. UNCHANGED <<pc, pin>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Pin, PinLabels, Detaching
LEMMA Umount_Inv_PinMp == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_PinMp'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_Exact == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Exact'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_MountsMp == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_MountsMp'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_MpUsed == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_MpUsed'
  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_MountsMp, Inv_MpUsed, Inv_Exact, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_Born == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Born'
<1>1. UNCHANGED <<neg, cant, removed>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Born
LEMMA Umount_Inv_Cant == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Cant'
<1>1. UNCHANGED <<cant, removed>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Cant
LEMMA Umount_Inv_Removed == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Removed'
<1>1. UNCHANGED <<neg, removed>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Removed
LEMMA Umount_Inv_Remover == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Remover'
<1>1. UNCHANGED <<removed, pc, tgt>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Remover
LEMMA Umount_Inv_FnTgt == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_FnTgt'
<1>1. UNCHANGED <<neg, pc, tgt>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_FnTgt
LEMMA Umount_Inv_InvTgt == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_InvTgt'
<1>1. UNCHANGED <<pc, tgt>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_InvTgt
LEMMA Umount_Inv_Rmv == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Rmv'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_UnpinClean == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_UnpinClean'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_RootWalk == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_RootWalk'
<1>1. UNCHANGED <<pc, lost>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_RootWalk
LEMMA Umount_Inv_Unc == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Unc'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_GmBit == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_GmBit'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_Steps == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Steps'
<1>1. UNCHANGED <<pc, steps>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Steps, StepsOK
LEMMA Umount_Inv_Spin == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Spin'
<1>1. UNCHANGED <<spin>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Spin
LEMMA Umount_Inv_Ebusy == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Ebusy'
<1>1. UNCHANGED <<ebusy>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Ebusy
LEMMA Umount_Inv_Nebusy == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Nebusy'
<1>1. UNCHANGED <<nebusy>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Nebusy
LEMMA Umount_Inv_Lost == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Lost'
  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, Inv_Type, Inv_NsHolder, Inv_NsOwner, Inv_Pin, Inv_PinMp, Inv_Exact, Inv_MountsMp, Inv_MpUsed, Inv_Born, Inv_Cant, Inv_Removed, Inv_Remover, Inv_FnTgt, Inv_InvTgt, Inv_Rmv, Inv_UnpinClean, Inv_RootWalk, Inv_Unc, Inv_GmBit, Inv_Steps, Inv_Spin, Inv_Ebusy, Inv_Nebusy, Inv_Lost, Inv_Rvu, Inv_DetachUnhashed, Inv_LostUnhashed, Inv_Land, Umount, TypeOK, Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, dvars, pvars, gvars
LEMMA Umount_Inv_Rvu == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Rvu'
<1>1. UNCHANGED <<rvu>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Rvu
LEMMA Umount_Inv_DetachUnhashed == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_DetachUnhashed'
<1>1. UNCHANGED <<hashed, pc, tgt, rmv>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_DetachUnhashed, Detaching
LEMMA Umount_Inv_LostUnhashed == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_LostUnhashed'
<1>1. UNCHANGED <<hashed, pc, tgt, lost>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_LostUnhashed, WalkMid
LEMMA Umount_Inv_Land == ASSUME IInv, NEW d \in Dentries, Umount(d) PROVE Inv_Land'
<1>1. UNCHANGED <<pc, lost>>
  BY SMTT(120) DEF Umount, Pinned, Free, Keep, FreeSet, dvars, pvars, gvars
<1> QED BY <1>1 DEF IInv, Inv_Land

============================================================
