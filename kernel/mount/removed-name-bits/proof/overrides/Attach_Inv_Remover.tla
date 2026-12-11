<1> USE ConstAssumptions
<1>0. TypeOK BY DEF IInv, Inv_Type
<1>1. pc' = [pc EXCEPT ![p] = "idle"] /\ removed' = removed /\ tgt' = tgt
  BY DEF Attach
<1> QED BY <1>0, <1>1 DEF IInv, Inv_Remover, TypeOK
