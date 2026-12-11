<1> USE ConstAssumptions
<1>0. TypeOK BY DEF IInv, Inv_Type
<1>1. pc[p] = "gm_alloc" BY DEF GmAlloc
<1>2. ns = p BY <1>1 DEF IInv, Inv_NsOwner, NsLabels, GM
<1>3. \A q \in Procs : pc[q] \in NsLabels => q = p BY <1>2 DEF IInv, Inv_NsOwner
<1>4. CASE pc' = [pc EXCEPT ![p] = "gm_set"] /\ ns' = ns
  BY <1>0, <1>2, <1>3, <1>4 DEF Inv_NsOwner, TypeOK, NsLabels, GM
<1>5. CASE pc' = [pc EXCEPT ![p] = "idle"] /\ ns' = NoProc
  BY <1>0, <1>3, <1>5 DEF Inv_NsOwner, TypeOK, NsLabels, GM, Detaching
<1> QED BY <1>4, <1>5 DEF GmAlloc, Step, Fail
