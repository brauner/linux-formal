<1> USE ConstAssumptions
<1>0. TypeOK BY DEF IInv, Inv_Type
<1>1. /\ pc' = [pc EXCEPT ![p] = "idle"]
      /\ ns' = NoProc
      /\ pc[p] = "attach"
  BY DEF Attach
<1>2. ns = p BY <1>1 DEF IInv, Inv_NsOwner, NsLabels
<1>3. \A q \in Procs : pc[q] \in NsLabels => q = p BY <1>2 DEF IInv, Inv_NsOwner
<1> QED BY <1>0, <1>1, <1>3 DEF Inv_NsOwner, TypeOK, NsLabels, GM, Detaching
