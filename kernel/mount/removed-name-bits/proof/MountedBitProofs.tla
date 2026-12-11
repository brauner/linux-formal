------------------------- MODULE MountedBitProofs -------------------------
(***************************************************************************)
(* The trap as merged keeps its promises for any number of dentries, tasks *)
(* and mounts, with and without vfs.fixes, with get_mountpoint()'s -EBUSY  *)
(* retried or failed, and with removed directories hashed again or not.    *)
(* The lemmas per action are in the MBP_* modules. tlapm takes them as     *)
(* given here: they are proved only if every MBP_* module checks too,      *)
(* see check.sh.                                                           *)
(***************************************************************************)
EXTENDS MBP_MountBegin, MBP_RmMark, MBP_WFind, MBP_InvPick, MBP_FnBegin, MBP_FnCheck, MBP_FnDelete, MBP_WFindRoot, MBP_WRLookup, MBP_CopyTree, MBP_GmMounted, MBP_GmUnlinked, MBP_GmLookup, MBP_GmAlloc, MBP_GmSet, MBP_Attach, MBP_RmDetachBegin, MBP_RmDetachUmount, MBP_RmDetachUnpin, MBP_RmDelete, MBP_InvDetachBegin, MBP_InvDetachUmount, MBP_InvDetachUnpin, MBP_WFlags, MBP_WLookup, MBP_WCheck1, MBP_WCheck2, MBP_WLand, MBP_Umount, MBP_Unhash, MBP_Rehash, MBP_Create, MBP_Evict, MBP_Unchanged, MBP_Init, TLAPS

LEMMA NextIInv == IInv /\ [Next]_vars => IInv'
<1> SUFFICES ASSUME IInv, [Next]_vars PROVE IInv' OBVIOUS
<1>1. CASE \E p \in Procs, d \in Dentries : MountBegin(p, d)
  <2>1. PICK p \in Procs, d \in Dentries : MountBegin(p, d) BY <1>1
  <2>Inv_Type. Inv_Type' BY <2>1, MountBegin_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, MountBegin_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, MountBegin_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, MountBegin_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, MountBegin_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, MountBegin_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, MountBegin_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, MountBegin_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, MountBegin_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, MountBegin_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, MountBegin_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, MountBegin_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, MountBegin_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, MountBegin_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, MountBegin_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, MountBegin_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, MountBegin_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, MountBegin_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, MountBegin_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, MountBegin_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, MountBegin_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, MountBegin_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, MountBegin_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, MountBegin_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, MountBegin_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, MountBegin_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, MountBegin_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, MountBegin_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>2. CASE \E p \in Procs, d \in Dentries : RmMark(p, d)
  <2>1. PICK p \in Procs, d \in Dentries : RmMark(p, d) BY <1>2
  <2>Inv_Type. Inv_Type' BY <2>1, RmMark_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, RmMark_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, RmMark_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, RmMark_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, RmMark_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, RmMark_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, RmMark_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, RmMark_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, RmMark_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, RmMark_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, RmMark_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, RmMark_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, RmMark_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, RmMark_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, RmMark_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, RmMark_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, RmMark_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, RmMark_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, RmMark_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, RmMark_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, RmMark_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, RmMark_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, RmMark_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, RmMark_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, RmMark_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, RmMark_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, RmMark_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, RmMark_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>3. CASE \E p \in Procs, d \in Dentries : WFind(p, d)
  <2>1. PICK p \in Procs, d \in Dentries : WFind(p, d) BY <1>3
  <2>Inv_Type. Inv_Type' BY <2>1, WFind_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, WFind_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, WFind_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, WFind_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, WFind_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, WFind_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, WFind_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, WFind_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, WFind_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, WFind_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, WFind_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, WFind_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, WFind_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, WFind_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, WFind_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, WFind_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, WFind_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, WFind_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, WFind_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, WFind_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, WFind_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, WFind_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, WFind_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, WFind_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, WFind_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, WFind_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, WFind_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, WFind_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>4. CASE \E p \in Procs, d \in Dentries : InvPick(p, d)
  <2>1. PICK p \in Procs, d \in Dentries : InvPick(p, d) BY <1>4
  <2>Inv_Type. Inv_Type' BY <2>1, InvPick_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, InvPick_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, InvPick_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, InvPick_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, InvPick_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, InvPick_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, InvPick_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, InvPick_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, InvPick_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, InvPick_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, InvPick_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, InvPick_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, InvPick_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, InvPick_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, InvPick_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, InvPick_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, InvPick_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, InvPick_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, InvPick_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, InvPick_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, InvPick_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, InvPick_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, InvPick_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, InvPick_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, InvPick_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, InvPick_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, InvPick_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, InvPick_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>5. CASE \E p \in Procs, d \in Dentries : FnBegin(p, d)
  <2>1. PICK p \in Procs, d \in Dentries : FnBegin(p, d) BY <1>5
  <2>Inv_Type. Inv_Type' BY <2>1, FnBegin_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, FnBegin_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, FnBegin_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, FnBegin_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, FnBegin_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, FnBegin_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, FnBegin_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, FnBegin_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, FnBegin_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, FnBegin_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, FnBegin_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, FnBegin_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, FnBegin_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, FnBegin_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, FnBegin_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, FnBegin_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, FnBegin_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, FnBegin_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, FnBegin_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, FnBegin_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, FnBegin_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, FnBegin_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, FnBegin_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, FnBegin_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, FnBegin_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, FnBegin_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, FnBegin_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, FnBegin_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>6. CASE \E p \in Procs : FnCheck(p)
  <2>1. PICK p \in Procs : FnCheck(p) BY <1>6
  <2>Inv_Type. Inv_Type' BY <2>1, FnCheck_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, FnCheck_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, FnCheck_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, FnCheck_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, FnCheck_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, FnCheck_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, FnCheck_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, FnCheck_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, FnCheck_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, FnCheck_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, FnCheck_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, FnCheck_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, FnCheck_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, FnCheck_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, FnCheck_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, FnCheck_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, FnCheck_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, FnCheck_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, FnCheck_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, FnCheck_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, FnCheck_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, FnCheck_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, FnCheck_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, FnCheck_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, FnCheck_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, FnCheck_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, FnCheck_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, FnCheck_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>7. CASE \E p \in Procs : FnDelete(p)
  <2>1. PICK p \in Procs : FnDelete(p) BY <1>7
  <2>Inv_Type. Inv_Type' BY <2>1, FnDelete_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, FnDelete_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, FnDelete_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, FnDelete_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, FnDelete_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, FnDelete_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, FnDelete_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, FnDelete_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, FnDelete_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, FnDelete_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, FnDelete_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, FnDelete_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, FnDelete_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, FnDelete_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, FnDelete_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, FnDelete_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, FnDelete_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, FnDelete_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, FnDelete_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, FnDelete_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, FnDelete_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, FnDelete_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, FnDelete_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, FnDelete_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, FnDelete_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, FnDelete_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, FnDelete_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, FnDelete_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>8. CASE \E p \in Procs, d \in Dentries : WFindRoot(p, d)
  <2>1. PICK p \in Procs, d \in Dentries : WFindRoot(p, d) BY <1>8
  <2>Inv_Type. Inv_Type' BY <2>1, WFindRoot_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, WFindRoot_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, WFindRoot_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, WFindRoot_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, WFindRoot_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, WFindRoot_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, WFindRoot_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, WFindRoot_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, WFindRoot_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, WFindRoot_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, WFindRoot_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, WFindRoot_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, WFindRoot_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, WFindRoot_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, WFindRoot_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, WFindRoot_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, WFindRoot_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, WFindRoot_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, WFindRoot_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, WFindRoot_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, WFindRoot_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, WFindRoot_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, WFindRoot_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, WFindRoot_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, WFindRoot_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, WFindRoot_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, WFindRoot_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, WFindRoot_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>9. CASE \E p \in Procs : WRLookup(p)
  <2>1. PICK p \in Procs : WRLookup(p) BY <1>9
  <2>Inv_Type. Inv_Type' BY <2>1, WRLookup_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, WRLookup_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, WRLookup_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, WRLookup_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, WRLookup_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, WRLookup_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, WRLookup_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, WRLookup_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, WRLookup_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, WRLookup_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, WRLookup_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, WRLookup_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, WRLookup_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, WRLookup_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, WRLookup_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, WRLookup_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, WRLookup_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, WRLookup_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, WRLookup_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, WRLookup_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, WRLookup_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, WRLookup_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, WRLookup_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, WRLookup_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, WRLookup_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, WRLookup_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, WRLookup_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, WRLookup_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>10. CASE \E d \in Dentries : CopyTree(d)
  <2>1. PICK d \in Dentries : CopyTree(d) BY <1>10
  <2>Inv_Type. Inv_Type' BY <2>1, CopyTree_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, CopyTree_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, CopyTree_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, CopyTree_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, CopyTree_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, CopyTree_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, CopyTree_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, CopyTree_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, CopyTree_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, CopyTree_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, CopyTree_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, CopyTree_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, CopyTree_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, CopyTree_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, CopyTree_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, CopyTree_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, CopyTree_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, CopyTree_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, CopyTree_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, CopyTree_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, CopyTree_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, CopyTree_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, CopyTree_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, CopyTree_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, CopyTree_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, CopyTree_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, CopyTree_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, CopyTree_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>11. CASE \E p \in Procs : GmMounted(p)
  <2>1. PICK p \in Procs : GmMounted(p) BY <1>11
  <2>Inv_Type. Inv_Type' BY <2>1, GmMounted_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, GmMounted_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, GmMounted_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, GmMounted_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, GmMounted_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, GmMounted_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, GmMounted_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, GmMounted_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, GmMounted_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, GmMounted_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, GmMounted_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, GmMounted_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, GmMounted_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, GmMounted_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, GmMounted_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, GmMounted_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, GmMounted_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, GmMounted_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, GmMounted_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, GmMounted_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, GmMounted_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, GmMounted_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, GmMounted_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, GmMounted_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, GmMounted_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, GmMounted_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, GmMounted_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, GmMounted_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>12. CASE \E p \in Procs : GmUnlinked(p)
  <2>1. PICK p \in Procs : GmUnlinked(p) BY <1>12
  <2>Inv_Type. Inv_Type' BY <2>1, GmUnlinked_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, GmUnlinked_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, GmUnlinked_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, GmUnlinked_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, GmUnlinked_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, GmUnlinked_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, GmUnlinked_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, GmUnlinked_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, GmUnlinked_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, GmUnlinked_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, GmUnlinked_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, GmUnlinked_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, GmUnlinked_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, GmUnlinked_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, GmUnlinked_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, GmUnlinked_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, GmUnlinked_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, GmUnlinked_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, GmUnlinked_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, GmUnlinked_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, GmUnlinked_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, GmUnlinked_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, GmUnlinked_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, GmUnlinked_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, GmUnlinked_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, GmUnlinked_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, GmUnlinked_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, GmUnlinked_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>13. CASE \E p \in Procs : GmLookup(p)
  <2>1. PICK p \in Procs : GmLookup(p) BY <1>13
  <2>Inv_Type. Inv_Type' BY <2>1, GmLookup_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, GmLookup_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, GmLookup_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, GmLookup_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, GmLookup_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, GmLookup_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, GmLookup_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, GmLookup_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, GmLookup_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, GmLookup_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, GmLookup_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, GmLookup_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, GmLookup_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, GmLookup_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, GmLookup_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, GmLookup_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, GmLookup_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, GmLookup_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, GmLookup_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, GmLookup_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, GmLookup_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, GmLookup_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, GmLookup_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, GmLookup_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, GmLookup_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, GmLookup_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, GmLookup_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, GmLookup_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>14. CASE \E p \in Procs : GmAlloc(p)
  <2>1. PICK p \in Procs : GmAlloc(p) BY <1>14
  <2>Inv_Type. Inv_Type' BY <2>1, GmAlloc_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, GmAlloc_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, GmAlloc_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, GmAlloc_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, GmAlloc_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, GmAlloc_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, GmAlloc_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, GmAlloc_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, GmAlloc_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, GmAlloc_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, GmAlloc_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, GmAlloc_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, GmAlloc_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, GmAlloc_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, GmAlloc_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, GmAlloc_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, GmAlloc_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, GmAlloc_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, GmAlloc_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, GmAlloc_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, GmAlloc_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, GmAlloc_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, GmAlloc_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, GmAlloc_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, GmAlloc_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, GmAlloc_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, GmAlloc_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, GmAlloc_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>15. CASE \E p \in Procs : GmSet(p)
  <2>1. PICK p \in Procs : GmSet(p) BY <1>15
  <2>Inv_Type. Inv_Type' BY <2>1, GmSet_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, GmSet_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, GmSet_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, GmSet_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, GmSet_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, GmSet_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, GmSet_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, GmSet_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, GmSet_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, GmSet_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, GmSet_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, GmSet_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, GmSet_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, GmSet_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, GmSet_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, GmSet_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, GmSet_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, GmSet_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, GmSet_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, GmSet_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, GmSet_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, GmSet_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, GmSet_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, GmSet_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, GmSet_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, GmSet_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, GmSet_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, GmSet_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>16. CASE \E p \in Procs : Attach(p)
  <2>1. PICK p \in Procs : Attach(p) BY <1>16
  <2>Inv_Type. Inv_Type' BY <2>1, Attach_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, Attach_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, Attach_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, Attach_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, Attach_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, Attach_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, Attach_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, Attach_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, Attach_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, Attach_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, Attach_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, Attach_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, Attach_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, Attach_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, Attach_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, Attach_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, Attach_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, Attach_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, Attach_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, Attach_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, Attach_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, Attach_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, Attach_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, Attach_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, Attach_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, Attach_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, Attach_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, Attach_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>17. CASE \E p \in Procs : RmDetachBegin(p)
  <2>1. PICK p \in Procs : RmDetachBegin(p) BY <1>17
  <2>Inv_Type. Inv_Type' BY <2>1, RmDetachBegin_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, RmDetachBegin_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, RmDetachBegin_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, RmDetachBegin_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, RmDetachBegin_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, RmDetachBegin_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, RmDetachBegin_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, RmDetachBegin_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, RmDetachBegin_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, RmDetachBegin_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, RmDetachBegin_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, RmDetachBegin_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, RmDetachBegin_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, RmDetachBegin_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, RmDetachBegin_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, RmDetachBegin_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, RmDetachBegin_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, RmDetachBegin_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, RmDetachBegin_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, RmDetachBegin_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, RmDetachBegin_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, RmDetachBegin_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, RmDetachBegin_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, RmDetachBegin_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, RmDetachBegin_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, RmDetachBegin_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, RmDetachBegin_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, RmDetachBegin_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>18. CASE \E p \in Procs : RmDetachUmount(p)
  <2>1. PICK p \in Procs : RmDetachUmount(p) BY <1>18
  <2>Inv_Type. Inv_Type' BY <2>1, RmDetachUmount_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, RmDetachUmount_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, RmDetachUmount_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, RmDetachUmount_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, RmDetachUmount_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, RmDetachUmount_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, RmDetachUmount_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, RmDetachUmount_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, RmDetachUmount_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, RmDetachUmount_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, RmDetachUmount_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, RmDetachUmount_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, RmDetachUmount_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, RmDetachUmount_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, RmDetachUmount_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, RmDetachUmount_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, RmDetachUmount_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, RmDetachUmount_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, RmDetachUmount_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, RmDetachUmount_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, RmDetachUmount_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, RmDetachUmount_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, RmDetachUmount_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, RmDetachUmount_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, RmDetachUmount_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, RmDetachUmount_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, RmDetachUmount_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, RmDetachUmount_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>19. CASE \E p \in Procs : RmDetachUnpin(p)
  <2>1. PICK p \in Procs : RmDetachUnpin(p) BY <1>19
  <2>Inv_Type. Inv_Type' BY <2>1, RmDetachUnpin_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, RmDetachUnpin_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, RmDetachUnpin_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, RmDetachUnpin_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, RmDetachUnpin_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, RmDetachUnpin_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, RmDetachUnpin_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, RmDetachUnpin_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, RmDetachUnpin_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, RmDetachUnpin_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, RmDetachUnpin_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, RmDetachUnpin_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, RmDetachUnpin_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, RmDetachUnpin_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, RmDetachUnpin_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, RmDetachUnpin_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, RmDetachUnpin_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, RmDetachUnpin_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, RmDetachUnpin_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, RmDetachUnpin_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, RmDetachUnpin_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, RmDetachUnpin_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, RmDetachUnpin_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, RmDetachUnpin_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, RmDetachUnpin_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, RmDetachUnpin_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, RmDetachUnpin_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, RmDetachUnpin_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>20. CASE \E p \in Procs : RmDelete(p)
  <2>1. PICK p \in Procs : RmDelete(p) BY <1>20
  <2>Inv_Type. Inv_Type' BY <2>1, RmDelete_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, RmDelete_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, RmDelete_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, RmDelete_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, RmDelete_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, RmDelete_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, RmDelete_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, RmDelete_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, RmDelete_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, RmDelete_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, RmDelete_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, RmDelete_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, RmDelete_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, RmDelete_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, RmDelete_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, RmDelete_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, RmDelete_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, RmDelete_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, RmDelete_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, RmDelete_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, RmDelete_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, RmDelete_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, RmDelete_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, RmDelete_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, RmDelete_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, RmDelete_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, RmDelete_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, RmDelete_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>21. CASE \E p \in Procs : InvDetachBegin(p)
  <2>1. PICK p \in Procs : InvDetachBegin(p) BY <1>21
  <2>Inv_Type. Inv_Type' BY <2>1, InvDetachBegin_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, InvDetachBegin_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, InvDetachBegin_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, InvDetachBegin_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, InvDetachBegin_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, InvDetachBegin_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, InvDetachBegin_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, InvDetachBegin_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, InvDetachBegin_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, InvDetachBegin_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, InvDetachBegin_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, InvDetachBegin_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, InvDetachBegin_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, InvDetachBegin_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, InvDetachBegin_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, InvDetachBegin_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, InvDetachBegin_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, InvDetachBegin_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, InvDetachBegin_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, InvDetachBegin_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, InvDetachBegin_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, InvDetachBegin_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, InvDetachBegin_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, InvDetachBegin_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, InvDetachBegin_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, InvDetachBegin_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, InvDetachBegin_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, InvDetachBegin_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>22. CASE \E p \in Procs : InvDetachUmount(p)
  <2>1. PICK p \in Procs : InvDetachUmount(p) BY <1>22
  <2>Inv_Type. Inv_Type' BY <2>1, InvDetachUmount_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, InvDetachUmount_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, InvDetachUmount_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, InvDetachUmount_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, InvDetachUmount_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, InvDetachUmount_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, InvDetachUmount_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, InvDetachUmount_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, InvDetachUmount_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, InvDetachUmount_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, InvDetachUmount_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, InvDetachUmount_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, InvDetachUmount_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, InvDetachUmount_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, InvDetachUmount_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, InvDetachUmount_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, InvDetachUmount_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, InvDetachUmount_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, InvDetachUmount_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, InvDetachUmount_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, InvDetachUmount_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, InvDetachUmount_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, InvDetachUmount_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, InvDetachUmount_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, InvDetachUmount_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, InvDetachUmount_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, InvDetachUmount_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, InvDetachUmount_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>23. CASE \E p \in Procs : InvDetachUnpin(p)
  <2>1. PICK p \in Procs : InvDetachUnpin(p) BY <1>23
  <2>Inv_Type. Inv_Type' BY <2>1, InvDetachUnpin_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, InvDetachUnpin_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, InvDetachUnpin_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, InvDetachUnpin_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, InvDetachUnpin_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, InvDetachUnpin_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, InvDetachUnpin_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, InvDetachUnpin_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, InvDetachUnpin_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, InvDetachUnpin_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, InvDetachUnpin_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, InvDetachUnpin_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, InvDetachUnpin_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, InvDetachUnpin_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, InvDetachUnpin_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, InvDetachUnpin_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, InvDetachUnpin_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, InvDetachUnpin_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, InvDetachUnpin_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, InvDetachUnpin_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, InvDetachUnpin_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, InvDetachUnpin_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, InvDetachUnpin_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, InvDetachUnpin_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, InvDetachUnpin_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, InvDetachUnpin_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, InvDetachUnpin_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, InvDetachUnpin_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>24. CASE \E p \in Procs : WFlags(p)
  <2>1. PICK p \in Procs : WFlags(p) BY <1>24
  <2>Inv_Type. Inv_Type' BY <2>1, WFlags_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, WFlags_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, WFlags_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, WFlags_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, WFlags_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, WFlags_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, WFlags_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, WFlags_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, WFlags_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, WFlags_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, WFlags_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, WFlags_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, WFlags_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, WFlags_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, WFlags_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, WFlags_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, WFlags_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, WFlags_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, WFlags_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, WFlags_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, WFlags_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, WFlags_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, WFlags_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, WFlags_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, WFlags_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, WFlags_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, WFlags_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, WFlags_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>25. CASE \E p \in Procs : WLookup(p)
  <2>1. PICK p \in Procs : WLookup(p) BY <1>25
  <2>Inv_Type. Inv_Type' BY <2>1, WLookup_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, WLookup_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, WLookup_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, WLookup_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, WLookup_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, WLookup_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, WLookup_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, WLookup_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, WLookup_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, WLookup_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, WLookup_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, WLookup_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, WLookup_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, WLookup_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, WLookup_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, WLookup_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, WLookup_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, WLookup_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, WLookup_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, WLookup_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, WLookup_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, WLookup_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, WLookup_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, WLookup_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, WLookup_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, WLookup_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, WLookup_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, WLookup_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>26. CASE \E p \in Procs : WCheck1(p)
  <2>1. PICK p \in Procs : WCheck1(p) BY <1>26
  <2>Inv_Type. Inv_Type' BY <2>1, WCheck1_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, WCheck1_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, WCheck1_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, WCheck1_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, WCheck1_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, WCheck1_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, WCheck1_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, WCheck1_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, WCheck1_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, WCheck1_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, WCheck1_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, WCheck1_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, WCheck1_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, WCheck1_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, WCheck1_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, WCheck1_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, WCheck1_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, WCheck1_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, WCheck1_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, WCheck1_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, WCheck1_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, WCheck1_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, WCheck1_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, WCheck1_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, WCheck1_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, WCheck1_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, WCheck1_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, WCheck1_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>27. CASE \E p \in Procs : WCheck2(p)
  <2>1. PICK p \in Procs : WCheck2(p) BY <1>27
  <2>Inv_Type. Inv_Type' BY <2>1, WCheck2_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, WCheck2_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, WCheck2_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, WCheck2_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, WCheck2_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, WCheck2_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, WCheck2_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, WCheck2_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, WCheck2_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, WCheck2_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, WCheck2_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, WCheck2_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, WCheck2_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, WCheck2_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, WCheck2_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, WCheck2_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, WCheck2_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, WCheck2_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, WCheck2_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, WCheck2_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, WCheck2_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, WCheck2_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, WCheck2_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, WCheck2_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, WCheck2_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, WCheck2_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, WCheck2_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, WCheck2_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>28. CASE \E p \in Procs : WLand(p)
  <2>1. PICK p \in Procs : WLand(p) BY <1>28
  <2>Inv_Type. Inv_Type' BY <2>1, WLand_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, WLand_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, WLand_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, WLand_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, WLand_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, WLand_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, WLand_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, WLand_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, WLand_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, WLand_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, WLand_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, WLand_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, WLand_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, WLand_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, WLand_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, WLand_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, WLand_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, WLand_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, WLand_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, WLand_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, WLand_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, WLand_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, WLand_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, WLand_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, WLand_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, WLand_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, WLand_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, WLand_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>29. CASE \E d \in Dentries : Umount(d)
  <2>1. PICK d \in Dentries : Umount(d) BY <1>29
  <2>Inv_Type. Inv_Type' BY <2>1, Umount_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, Umount_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, Umount_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, Umount_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, Umount_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, Umount_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, Umount_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, Umount_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, Umount_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, Umount_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, Umount_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, Umount_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, Umount_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, Umount_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, Umount_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, Umount_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, Umount_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, Umount_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, Umount_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, Umount_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, Umount_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, Umount_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, Umount_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, Umount_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, Umount_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, Umount_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, Umount_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, Umount_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>30. CASE \E d \in Dentries : Unhash(d)
  <2>1. PICK d \in Dentries : Unhash(d) BY <1>30
  <2>Inv_Type. Inv_Type' BY <2>1, Unhash_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, Unhash_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, Unhash_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, Unhash_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, Unhash_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, Unhash_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, Unhash_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, Unhash_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, Unhash_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, Unhash_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, Unhash_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, Unhash_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, Unhash_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, Unhash_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, Unhash_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, Unhash_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, Unhash_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, Unhash_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, Unhash_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, Unhash_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, Unhash_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, Unhash_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, Unhash_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, Unhash_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, Unhash_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, Unhash_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, Unhash_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, Unhash_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>31. CASE \E d \in Dentries : Rehash(d)
  <2>1. PICK d \in Dentries : Rehash(d) BY <1>31
  <2>Inv_Type. Inv_Type' BY <2>1, Rehash_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, Rehash_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, Rehash_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, Rehash_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, Rehash_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, Rehash_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, Rehash_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, Rehash_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, Rehash_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, Rehash_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, Rehash_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, Rehash_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, Rehash_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, Rehash_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, Rehash_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, Rehash_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, Rehash_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, Rehash_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, Rehash_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, Rehash_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, Rehash_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, Rehash_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, Rehash_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, Rehash_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, Rehash_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, Rehash_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, Rehash_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, Rehash_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>32. CASE \E d \in Dentries : Create(d)
  <2>1. PICK d \in Dentries : Create(d) BY <1>32
  <2>Inv_Type. Inv_Type' BY <2>1, Create_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, Create_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, Create_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, Create_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, Create_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, Create_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, Create_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, Create_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, Create_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, Create_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, Create_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, Create_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, Create_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, Create_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, Create_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, Create_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, Create_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, Create_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, Create_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, Create_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, Create_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, Create_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, Create_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, Create_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, Create_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, Create_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, Create_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, Create_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>33. CASE \E d \in Dentries : Evict(d)
  <2>1. PICK d \in Dentries : Evict(d) BY <1>33
  <2>Inv_Type. Inv_Type' BY <2>1, Evict_Inv_Type
  <2>Inv_NsHolder. Inv_NsHolder' BY <2>1, Evict_Inv_NsHolder
  <2>Inv_NsOwner. Inv_NsOwner' BY <2>1, Evict_Inv_NsOwner
  <2>Inv_Pin. Inv_Pin' BY <2>1, Evict_Inv_Pin
  <2>Inv_PinMp. Inv_PinMp' BY <2>1, Evict_Inv_PinMp
  <2>Inv_Exact. Inv_Exact' BY <2>1, Evict_Inv_Exact
  <2>Inv_MountsMp. Inv_MountsMp' BY <2>1, Evict_Inv_MountsMp
  <2>Inv_MpUsed. Inv_MpUsed' BY <2>1, Evict_Inv_MpUsed
  <2>Inv_Born. Inv_Born' BY <2>1, Evict_Inv_Born
  <2>Inv_Cant. Inv_Cant' BY <2>1, Evict_Inv_Cant
  <2>Inv_Removed. Inv_Removed' BY <2>1, Evict_Inv_Removed
  <2>Inv_Remover. Inv_Remover' BY <2>1, Evict_Inv_Remover
  <2>Inv_FnTgt. Inv_FnTgt' BY <2>1, Evict_Inv_FnTgt
  <2>Inv_InvTgt. Inv_InvTgt' BY <2>1, Evict_Inv_InvTgt
  <2>Inv_Rmv. Inv_Rmv' BY <2>1, Evict_Inv_Rmv
  <2>Inv_UnpinClean. Inv_UnpinClean' BY <2>1, Evict_Inv_UnpinClean
  <2>Inv_RootWalk. Inv_RootWalk' BY <2>1, Evict_Inv_RootWalk
  <2>Inv_Unc. Inv_Unc' BY <2>1, Evict_Inv_Unc
  <2>Inv_GmBit. Inv_GmBit' BY <2>1, Evict_Inv_GmBit
  <2>Inv_Steps. Inv_Steps' BY <2>1, Evict_Inv_Steps
  <2>Inv_Spin. Inv_Spin' BY <2>1, Evict_Inv_Spin
  <2>Inv_Ebusy. Inv_Ebusy' BY <2>1, Evict_Inv_Ebusy
  <2>Inv_Nebusy. Inv_Nebusy' BY <2>1, Evict_Inv_Nebusy
  <2>Inv_Lost. Inv_Lost' BY <2>1, Evict_Inv_Lost
  <2>Inv_Rvu. Inv_Rvu' BY <2>1, Evict_Inv_Rvu
  <2>Inv_DetachUnhashed. Inv_DetachUnhashed' BY <2>1, Evict_Inv_DetachUnhashed
  <2>Inv_LostUnhashed. Inv_LostUnhashed' BY <2>1, Evict_Inv_LostUnhashed
  <2>Inv_Land. Inv_Land' BY <2>1, Evict_Inv_Land
  <2> QED BY <2>Inv_Type, <2>Inv_NsHolder, <2>Inv_NsOwner, <2>Inv_Pin, <2>Inv_PinMp, <2>Inv_Exact, <2>Inv_MountsMp, <2>Inv_MpUsed, <2>Inv_Born, <2>Inv_Cant, <2>Inv_Removed, <2>Inv_Remover, <2>Inv_FnTgt, <2>Inv_InvTgt, <2>Inv_Rmv, <2>Inv_UnpinClean, <2>Inv_RootWalk, <2>Inv_Unc, <2>Inv_GmBit, <2>Inv_Steps, <2>Inv_Spin, <2>Inv_Ebusy, <2>Inv_Nebusy, <2>Inv_Lost, <2>Inv_Rvu, <2>Inv_DetachUnhashed, <2>Inv_LostUnhashed, <2>Inv_Land DEF IInv
<1>34. CASE UNCHANGED vars
  BY <1>34, Unchanged_Inv_Type, Unchanged_Inv_NsHolder, Unchanged_Inv_NsOwner, Unchanged_Inv_Pin, Unchanged_Inv_PinMp, Unchanged_Inv_Exact, Unchanged_Inv_MountsMp, Unchanged_Inv_MpUsed, Unchanged_Inv_Born, Unchanged_Inv_Cant, Unchanged_Inv_Removed, Unchanged_Inv_Remover, Unchanged_Inv_FnTgt, Unchanged_Inv_InvTgt, Unchanged_Inv_Rmv, Unchanged_Inv_UnpinClean, Unchanged_Inv_RootWalk, Unchanged_Inv_Unc, Unchanged_Inv_GmBit, Unchanged_Inv_Steps, Unchanged_Inv_Spin, Unchanged_Inv_Ebusy, Unchanged_Inv_Nebusy, Unchanged_Inv_Lost, Unchanged_Inv_Rvu, Unchanged_Inv_DetachUnhashed, Unchanged_Inv_LostUnhashed, Unchanged_Inv_Land DEF IInv
<1> QED BY <1>1, <1>2, <1>3, <1>4, <1>5, <1>6, <1>7, <1>8, <1>9, <1>10, <1>11, <1>12, <1>13, <1>14, <1>15, <1>16, <1>17, <1>18, <1>19, <1>20, <1>21, <1>22, <1>23, <1>24, <1>25, <1>26, <1>27, <1>28, <1>29, <1>30, <1>31, <1>32, <1>33, <1>34 DEF Next, ProcStep

THEOREM Invariant == Spec => []IInv
BY InitIInv, NextIInv, PTL DEF Spec

\* what the invariant gives in every reachable state
LEMMA IInvTypeOK == IInv => TypeOK BY DEF IInv, Inv_Type
LEMMA IInvBounded == IInv => Bounded BY DEF IInv, Inv_Steps, StepsOK, Bounded
LEMMA IInvExact == IInv => MountedExact BY DEF IInv, Inv_Exact, MountedExact
LEMMA IInvNoEbusy == IInv => NoEbusy BY DEF IInv, Inv_Ebusy, NoEbusy
LEMMA IInvUncCant == IInv => UncCant BY DEF IInv, Inv_Unc, UncCant
LEMMA IInvNoSpin == IInv => NoSpin BY DEF IInv, Inv_Spin, NoSpin
LEMMA IInvNoRevealUnhashed == IInv => NoRevealUnhashed
  BY DEF IInv, Inv_Rvu, NoRevealUnhashed
LEMMA IInvNoNotifyEbusy == IInv => NoNotifyEbusy BY DEF IInv, Inv_Nebusy, NoNotifyEbusy
LEMMA IInvEbusyRemoved == IInv => EbusyRemoved
  BY DEF IInv, Inv_Type, TypeOK, Inv_GmBit, Inv_Exact, EbusyRemoved
LEMMA IInvNoStaleLive == IInv => NoStaleLive BY DEF IInv, Inv_Exact, NoStaleLive, Stale
LEMMA IInvNoReveal == IInv => (~REVIVE => NoReveal)
  BY ConstAssumptions DEF IInv, Inv_Land, NoReveal

\* get_mountpoint() takes at most five steps, also with mainline's retry;
\* DCACHE_MOUNTED is set exactly when a struct mountpoint exists, so
\* d_set_mounted() never answers -EBUSY; DCACHE_UNCOVERED is only on
\* removed names; d_invalidate() doesn't spin; a walk whose cover went
\* with the removed name never goes on with it while it is unhashed; and
\* FUSE_NOTIFY_DELETE never sees -EBUSY on a name nothing is mounted on; the
\* checks for the earlier shapes, EbusyRemoved and NoStaleLive, hold trivially
THEOREM Safety == Spec => [](TypeOK /\ Bounded /\ MountedExact /\ NoEbusy /\
                             UncCant /\ NoSpin /\ NoRevealUnhashed /\ NoNotifyEbusy /\
                             EbusyRemoved /\ NoStaleLive)
<1>1. IInv => TypeOK /\ Bounded /\ MountedExact /\ NoEbusy /\ UncCant /\
              NoSpin /\ NoRevealUnhashed /\ NoNotifyEbusy /\ EbusyRemoved /\ NoStaleLive
  BY IInvTypeOK, IInvBounded, IInvExact, IInvNoEbusy, IInvUncCant, IInvNoSpin,
     IInvNoRevealUnhashed, IInvNoNotifyEbusy, IInvEbusyRemoved, IInvNoStaleLive
<1> QED BY <1>1, Invariant, PTL

\* without revival the walk never goes on with the name at all
THEOREM Trap == Spec => [](~REVIVE => NoReveal)
BY IInvNoReveal, Invariant, PTL

=============================================================================
