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
