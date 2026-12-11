------------------------------- MODULE MC_ex3 -------------------------------
(***************************************************************************)
(* For TLC only: the ex3_* configurations, three tasks on one dentry,      *)
(* checked exhaustively up to EX3_DEPTH steps. Without the bound the       *)
(* state space doesn't fit; the proof covers any number of tasks anyway.  *)
(***************************************************************************)
EXTENDS MountedBit, TLC

EX3_DEPTH == 32

DepthConstraint == Constraint /\ TLCGet("level") <= EX3_DEPTH
=============================================================================
