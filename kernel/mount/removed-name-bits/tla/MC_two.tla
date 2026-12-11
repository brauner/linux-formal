------------------------------- MODULE MC_two -------------------------------
(***************************************************************************)
(* For TLC only: the two_* configurations allow two mounts of each kind on *)
(* a dentry, so that a second mount on the name, CopyTree's copy of a      *)
(* mount on the name and a detach that takes two mounts at once happen     *)
(* inside the constraint. The proof has no bound at all.                   *)
(***************************************************************************)
EXTENDS MountedBit

TwoConstraint ==
    /\ \A d \in Dentries : named[d] <= 2 /\ rooted[d] <= 2
    /\ \A p \in Procs : steps[p] <= 6
=============================================================================
