# TLAPS proof for the trap as merged

The proof shows that `../tla/MountedBit.tla` with `MARK = "uncovered"`,
`KEEP = "never"`, `RCLEAR = FALSE` and no mutation keeps its promises for
any number of dentries, tasks and mounts. `CHECK_CANT` (vfs.fixes or
not), `EBUSY` (mainline's retry or the WARN_ON_ONCE() fallback),
`REVIVE` and `BORN_REHASH` are left open, so it holds for all their
combinations.

## Structure

- `MountedBitInv.tla`: the inductive invariant `IInv`, a conjunction of
  `Inv_*` conjuncts, and the assumption `Merged` that fixes the design.
- `MBP_<Action>.tla`: one lemma per action and conjunct, `IInv` and the
  action imply the conjunct in the next state.
- `MBP_Unchanged.tla`, `MBP_Init.tla`: stuttering steps, and `Init`
  implies `IInv`.
- `MountedBitProofs.tla`: `NextIInv` by a case split over the actions,
  then the theorems:

      THEOREM Invariant == Spec => []IInv
      THEOREM Safety == Spec => [](TypeOK /\ Bounded /\ MountedExact /\ NoEbusy /\
                                   UncCant /\ NoSpin /\ NoRevealUnhashed /\ NoNotifyEbusy /\
                                   EbusyRemoved /\ NoStaleLive)
      THEOREM Trap == Spec => [](~REVIVE => NoReveal)

`gen-proof.py [MUT] [dir]` writes all of these. Where an action writes
none of the variables a conjunct reads (the generator finds out from the
model's text), the lemma first shows those variables unchanged from the
action alone and then concludes; tlapm checks both steps, so a wrong
guess there fails instead of proving anything. Other lemmas get every
conjunct as context, or a smaller one listed in `CTX` where that is all
the argument needs. A lemma that the SMT backend doesn't get in one step
has a structured proof in `overrides/<Action>_<Conjunct>.tla`, which the
generator uses instead.

## Checking it

    TLAPM=/path/to/tlapm ./check.sh . 8

tlapm takes the lemmas of the modules a module EXTENDS as given and
doesn't check their proofs again. A module that EXTENDS one with a
failed proof still reports every obligation proved, so
MountedBitProofs.tla on its own says nothing about the MBP_* modules.
`check.sh` therefore runs tlapm on every module, with `--cleanfp` so
that no cached result counts, and writes the verdict for all of them
together to `RESULTS.txt`: PROVED only if every log reports all its
obligations proved, with the failed lemmas listed otherwise.

It uses `--method smt` (z3) and `--threads 2` per module: the default
method list ends in Isabelle, and tlapm's default of one thread per CPU
trips an assertion on big machines. `TLAPM_STRETCH` (default 10)
multiplies the timeouts: the v4 audit had two lemmas with every conjunct
in their context time out at 4 on a machine under load (they now get a
smaller one). A lemma that times out can be rerun alone with
`tlapm --line <n>`. The obligation counts in the logs include the
trivial ones, the hypotheses a step cites; 953 lemmas is the measure of
the proof itself.

Against a vacuous proof: TLC evaluates the assumptions of
`MountedBitInv.tla` and `IInv` itself on the reachable states of four
configurations (`iinv/`), so the assumptions can be met and the
invariant isn't stronger than what the model does. `run-mutants.sh`
generates the proof for each broken mark of `MUT`; each has to come out
NOT PROVED, and the lemmas that fail say where the proof needs the mark.

## Results

Final run on jens with exactly these files, `TLAPM_STRETCH=10`, 16
modules at a time: `RESULTS.txt`, VERDICT: PROVED, all 36 modules, 7889
obligations, in 25 minutes. `iinv/RESULTS.txt`: IInv holds in all four
configurations (207,674,296, 138,214,144, 22,749,948 and 16,452,672
states). `results-mutants.txt`: every broken mark comes out NOT PROVED,
failing at

| MUT | lemmas that fail |
|---|---|
| `nomanaged` | WFlags_Inv_Land, WFlags_Inv_Rvu: the walk doesn't take the mount step on the marked name |
| `setfree` | Attach_Inv_Unc, Umount_Inv_Unc, InvDetachBegin_Inv_Rmv, RmDetachBegin_Inv_Rmv (Attach_Inv_Type too, but only because its structured proof uses that FreeSet is FALSE) |
| `setlate` | InvDetachBegin_Inv_Rmv, RmDetachBegin_Inv_Rmv: the mark must come with the unhash |
| `snapshot` | WCheck1_Inv_Land, WCheck1_Inv_Rvu |
| `noskip` | InvPick_Inv_InvTgt, InvDetachUnpin_Inv_Spin |
| `nodelclear` | FnDelete_Inv_Unc, RmDelete_Inv_Unc |
| `rootedgo` | InvDetachUmount_Inv_RootWalk, RmDetachUmount_Inv_RootWalk |

The mutant proofs took five hours, the failing obligations run into
their timeouts.
