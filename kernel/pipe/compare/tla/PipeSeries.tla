------------------------------ MODULE PipeSeries ------------------------------
(***************************************************************************)
(* The series: work.pipe.mutex.legible at a5847e22f0ed (code               *)
(* f28d08989b35), with the pipe mutex, and what later rounds changed       *)
(* behind switches: R5 (eb98cefcc584) and R6 (102d49454d35).  The actions  *)
(* are those of Pipe.tla of kernel/pipe/unlocked-io, which models the same *)
(* code; the state, the projection and the properties come from            *)
(* PipeCommon.  Every locked section of the series is one step: what       *)
(* sleeps with the mutex held before R6 is a step "hs" (SLEEPLOCK), see    *)
(* README.md.                                                              *)
(***************************************************************************)
EXTENDS PipeCommon

\* Every step that takes the pipe lock is CommitE(t, x): Commit() of the
\* hold that x computes.  ENABLED, which the self-checks evaluate, works out
\* the argument of an operator anew at every use of it inside the operator,
\* and Commit() uses s many times; the singleton binds it once.  \E over a
\* singleton is the step itself, so only how TLC evaluates it changes.
CommitE(t, x) == \E s0 \in {x} : Commit(t, s0)

\* The pipe lock is never held across a step here.
\* The pipe mutex is held across a step only by a task that sleeps at the
\* end of a section ("hs", SLEEPLOCK).
\* Held across steps: a sleep with the mutex held, and before r5 a confirm
\* that waits for the folio with it held.
HeldAcross == {"hs", "r_conf", "r_ccont", "d_conf", "d_ccont"}
LockFree(t) == ~\E u \in Tasks : u # t /\ pc[u] \in HeldAcross
\* Whenever nobody holds the pipe lock an empty pipe has no claim on it and
\* no tail kept for anyone: where no ->release() sleeps, every lock drop
\* under a claim leaves the claimed buffers in the pipe.
EmptyNoClaim ==
    (\A u \in Tasks : pc[u] \notin HeldAcross) => (Empty(p) => p.clm = 0 /\ ~p.ho)
\* one task's part of it: the liveness check can take one task at a time
NoLostWakeupOf(t) == SleepsOn(t, LockFree(t)) ~> ~SleepsOn(t, LockFree(t))
NoLostWakeup == \A t \in Tasks : NoLostWakeupOf(t)

\* The steps that take the pipe lock: every action whose step is Commit().
LockPcs == {"w_lock", "w_relock", "w_flock", "r_lock", "r_relock", "r_frelock",
            "d_lock", "d_wrelock", "d_relock", "f_lock", "f_wrelock", "f_link",
            "v_lock", "v_wrelock", "v_link", "t_plock", "t_wrelock", "t_lock", "z_lock", "x_lock", "q_lock", "o_lock", "o_relock",
            "r_lrelock", "tdrop", "k_ilock", "k_lock", "r_rellock", "r_frellock", "d_rellock",
            "s_lock", "s_wrelock", "s_rellock", "s_hrelock", "d_hrelock"}
            \cup (IF SPIN THEN {"y_post"} ELSE {})

\* pipe_tail_bytes(): how much of max is in the pipe; with HOLD_BUFS it
\* walks no more buffers than that and says max.  A watch queue says max.
TailBytes(pp, max) ==
    LET total == Len(Flat(pp.ring))
    IN IF WQ \/ total >= max THEN max
       ELSE IF HOLD_BUFS > 0 /\ Len(pp.ring) > HOLD_BUFS THEN max
       ELSE total
\* No more than HOLD_BUFS buffers in one hold.
BufsCap(n) == IF HOLD_BUFS > 0 THEN Min(n, HOLD_BUFS) ELSE n
\* HOLD_BYTES: a hold that has room for more of the write than that copies
\* none of it with the lock held: the write takes the way of a fault at its
\* first page, a reservation round (WFault), merge units included.
WBound(s, merge) ==
    HOLD_BYTES > 0 /\ ~Full(s.p) /\ Min(Len(s.l.src), merge + Room(s.p) * PG) > HOLD_BYTES

(***************************************************************************)
(* write(): anon_pipe_write() and anon_pipe_write_fault().                 *)
(***************************************************************************)
\* anon_pipe_write_undo(): take back the s.l.unc buffers and the merged
\* units this lock hold added, nobody has seen them; they go back to the
\* iov, the merged units first.
WUndo(s) ==
    LET r == s.p.ring
        k == s.l.unc
        n == Len(r)
        pages == Cat([i \in 1..k |-> r[n - k + i].d])
        r1 == SubSeq(r, 1, n - k)
        m == Len(r1)
        merged == s.l.mrg
        mg == IF merged > 0 THEN SubSeq(r1[m].d, Len(r1[m].d) - merged + 1, Len(r1[m].d))
              ELSE <<>>
        r2 == IF merged > 0
              THEN [r1 EXCEPT ![m] = [@ EXCEPT !.d = SubSeq(@, 1, Len(@) - merged),
                                               !.sp = @ + merged]]
              ELSE r1
        back == merged + Len(pages)
    IN [s EXCEPT !.p.ring = r2,
                 !.app = SubSeq(@, 1, Len(@) - back),
                 !.l.ret = @ - back,
                 !.l.src = mg \o pages \o @,
                 !.l.unc = 0, !.l.mrg = 0]

\* The wakeups of out_unlocked:.
WPost(l) == (IF l.wem THEN {"rd1"} ELSE {}) \cup {"sigr"}
            \cup (IF l.wn /\ FIX_PASS_ON THEN {"wr1"} ELSE {})

\* out: publish, mark a refusal, unlock.
WOut(s) ==
    LET pp1 == IF s.l.ref THEN SetNospace(s.p) ELSE s.p
        s1 == [s EXCEPT !.p = pp1, !.l.wn = @ /\ ~Full(pp1)]
    IN Unlock(s1, WPost(s1.l), "w_ret")

\* Row 29: the first new page of the write can't be had, see NmState().
WNomemStart(s) ==
    WOut(NmState([s EXCEPT !.l.ret = 0, !.l.err = "", !.l.flt = FALSE, !.l.ref = FALSE,
                           !.l.wn = FALSE, !.l.wem = Empty(s.p), !.l.mrg = 0, !.l.unc = 0,
                           !.l.added = 0, !.l.split = FALSE, !.l.mrev = FALSE]))

\* The pipe is full: what went in so far can be read while we wait.
WFull(s) ==
    LET s1 == [s EXCEPT !.l.mrg = 0, !.l.unc = 0, !.l.split = TRUE]
    IN IF Role[s.t].nb THEN
          WOut([s1 EXCEPT !.l.ref = TRUE, !.l.err = IF s1.l.ret = 0 THEN "EAGAIN" ELSE @])
       ELSE IF s.l.kill THEN
          WOut([s1 EXCEPT !.l.err = IF s1.l.ret = 0 THEN "ERESTARTSYS" ELSE @])
       ELSE Unlock([s1 EXCEPT !.p.rw = @ + 1, !.l.cnt = TRUE],
                   (IF s1.l.wem THEN {"rd1"} ELSE {}) \cup {"sigr"}, "w_wait")

\* anon_pipe_write_fault() up to the unlock: reserve the room for the merge
\* units and the pages that follow, with no slot left for those who wait
\* (__pipe_reserve()), pay what is owed and go off to copy.  A write that
\* gets fewer slots than it has pages doesn't go in as one piece.
WFault(s, merge) ==
    LET npages == CeilDiv(Len(s.l.src) - merge, PG)
        want == npages + (IF merge > 0 THEN 1 ELSE 0)
        nr == BufsCap(Min(want, Room(s.p)))
        \* HOLD_BUFS, not the room, keeps a write that fits from one round
        bs == HOLD_BUFS > 0 /\ want <= Room(s.p) /\ want > HOLD_BUFS
        r == IF FIX_WRITE_RESERVE THEN nr ELSE 0
        np == Min(npages, nr)
        pp == [s.p EXCEPT !.rsv = @ + r, !.maxu = @ - r]
        pay == FIX_PAY /\ s.l.added > 0
        pass == FIX_PAY /\ FIX_PASS_ON /\ s.l.wn /\ ~Full(pp)
        W == (IF pay THEN (IF s.l.wem THEN {"rd1"} ELSE {}) \cup {"sigr"} ELSE {})
             \cup (IF pass THEN {"wr1"} ELSE {})
    IN Unlock([s EXCEPT !.p = pp, !.l.rsv = r, !.l.flt = TRUE,
                        !.l.wm = merge, !.l.wnp = np, !.l.wmg = <<>>, !.l.wpg = <<>>,
                        !.l.werr = "", !.l.split = @ \/ np < npages, !.l.bs = @ \/ bs,
                        !.l.wn = IF pass THEN FALSE ELSE @],
              W, "w_fcopy")

RECURSIVE AddWPages(_, _)
AddWPages(s, pg) ==
    IF pg = <<>> THEN s
    ELSE AddWPages([AddBuf(s, Head(pg), TRUE) EXCEPT !.l.ret = @ + Len(Head(pg)),
                                                     !.l.added = @ + Len(Head(pg))],
                   Tail(pg))

\* r6: the write doesn't have the page it needs.  "publish" (anon_pipe_write()
\* at 102d49454d35, the pool is dry): what this lock hold added stays, the
\* head is stored (added) and the merged units stay too; the rest goes in by
\* a reservation without the lock, as after a fault but with no merge units.
\* "check" (1d8ea2b824be, anon_pipe_write_has_pages() at the first buffer of
\* a hold, DryChoices): nothing goes in under the hold, the merged units are
\* taken back, and the write goes on as when the copy faults.  "fault"
\* (8edfb2003359, anon_pipe_get_page() at any page): the same, for what the
\* hold added so far.
WDry(s) ==
    IF POOL_DRY \in {"check", "fault"} THEN WFault(WUndo(s), s.l.mrg)
    ELSE WFault([s EXCEPT !.l.added = @ + s.l.unc, !.l.unc = 0, !.l.mrg = 0], 0)

\* The for (;;) of anon_pipe_write().  fk: how many more copies with the
\* pipe locked go through before one faults, -1: none faults.  dk (r6): how
\* many more pages the pool has before it is dry, -1: enough.
RECURSIVE WLoop(_, _, _)
WLoop(s, fk, dk) ==
    IF ~Full(s.p) THEN
        IF dk = 0 THEN WDry(s)
        ELSE IF fk = 0 THEN WFault(WUndo(s), s.l.mrg)    \* the merged units go first again
        ELSE LET k == Min(PG, Len(s.l.src))
                 s1 == [AddBuf(s, SubSeq(s.l.src, 1, k), TRUE)
                            EXCEPT !.l.src = SubSeq(@, k + 1, Len(@)),
                                   !.l.ret = @ + k, !.l.unc = @ + 1]
             IN IF s1.l.src = <<>> THEN WOut(s1) ELSE WLoop(s1, fk - 1, dk - 1)
    ELSE WFull(s)

\* The wakeups of pipe_end_reserve() once there is space: those who were
\* kept out, and SIGIO for the writers.  With END_DEFER they are owed until
\* the unlock (PIPE_WAKE_SPACE, PIPE_WAKE_SPACE_SIGIO), else done with the
\* pipe locked.
EndRsv(cs) ==
    (IF cs.wake THEN {IF DEFER /\ END_DEFER THEN "wr1D" ELSE "wr1"} ELSE {})
    \cup (IF cs.async THEN {IF DEFER /\ END_DEFER THEN "sigwD" ELSE "sigw"} ELSE {})

\* The rest of anon_pipe_write_fault() once it has the pipe lock again,
\* which it takes uninterruptibly: give the reservation back, the merge
\* units into the last buffer or a buffer of their own, the pages after
\* them, pipe_end_reserve(); then back in anon_pipe_write().
WFRelock(s, fk, dk) ==
    LET l == s.l
        r == l.rsv
        pp0 == [s.p EXCEPT !.rsv = @ - r, !.maxu = @ + r,
                           !.rsvw = IF FIX_UNRESERVE_WAKE THEN FALSE ELSE @]
        wres == IF FIX_UNRESERVE_WAKE /\ s.p.rsvw THEN {IF DEFER THEN "wrD" ELSE "wrA"} ELSE {}
        s0 == [s EXCEPT !.p = pp0, !.now = @ \cup wres, !.l.rsv = 0,
                        !.l.wem = IF FIX_WAS_EMPTY THEN Empty(pp0) ELSE FALSE,
                        !.l.added = 0]
        n == Len(l.wpg)
        rr == pp0.ring
        nb == Len(rr)
        hasmg == l.wmg # <<>>
        canmerge == nb > 0 /\ rr[nb].m /\ rr[nb].sp >= Len(l.wmg)
        ownslot == IF FIX_MERGE_ROOM THEN Room(pp0) > n ELSE ~Full(pp0)
        mgok == ~hasmg \/ canmerge \/ ownslot
        \* anon_pipe_write_merge()
        s1 == IF ~hasmg THEN s0
              ELSE IF canmerge THEN [MergeLast(s0, l.wmg) EXCEPT !.l.ret = @ + Len(l.wmg),
                                                                 !.l.added = @ + Len(l.wmg)]
              ELSE IF ownslot THEN [AddBuf(s0, l.wmg, TRUE) EXCEPT !.l.ret = @ + Len(l.wmg),
                                                                   !.l.added = @ + Len(l.wmg)]
              \* No room for the merge bytes after all: none of it goes in.
              ELSE [s0 EXCEPT !.l.src = l.wmg \o Cat(l.wpg) \o @, !.l.mrev = TRUE]
        s2 == IF mgok THEN AddWPages(s1, l.wpg) ELSE s1
        \* pipe_end_reserve(), for a write that reserved anything
        tell == r > 0 /\ (IF FIX_ROOM_CHECK THEN ~Full(s2.p) ELSE n < r /\ ~Full(s2.p))
        cs == CheckSpace(s2.p)
        s3 == IF tell THEN [s2 EXCEPT !.p = cs.p, !.now = @ \cup EndRsv(cs)] ELSE s2
        err == IF mgok THEN l.werr ELSE ""
        s4 == [s3 EXCEPT !.l.wm = 0, !.l.wmg = <<>>, !.l.wpg = <<>>, !.l.wnp = 0,
                         !.l.werr = ""]
    IN IF err # "" THEN WOut([s4 EXCEPT !.l.err = IF s4.l.ret = 0 THEN err ELSE @])
       ELSE IF s4.l.src = <<>> THEN WOut(s4)
       ELSE IF WBound(s4, 0) THEN WFault(s4, 0)
       ELSE WLoop(s4, fk, dk)

\* anon_pipe_write() once the pipe is locked: readers, the merge, the loop.
WStart(s, fk, dk) ==
    LET s0 == [s EXCEPT !.l.ret = 0, !.l.err = "", !.l.flt = FALSE, !.l.ref = FALSE,
                        !.l.wn = FALSE, !.l.wem = FALSE, !.l.mrg = 0, !.l.unc = 0,
                        !.l.added = 0, !.l.split = FALSE, !.l.mrev = FALSE, !.l.bs = FALSE]
        r == s.p.ring
        n == Len(r)
        chars == Len(s.l.src) % PG
        mg == IF chars > 0 /\ n > 0 /\ r[n].m /\ r[n].sp >= chars THEN chars ELSE 0
    IN IF s.p.readers = 0 THEN WOut([s0 EXCEPT !.l.err = "EPIPE"])
       ELSE LET s1 == [s0 EXCEPT !.l.wem = Empty(s.p)]
            IN IF WBound(s1, mg) THEN WFault(s1, mg)
               ELSE IF mg > 0 THEN
                   \* Nothing is in the pipe yet when the merge faults.
                   IF fk = 0 THEN WFault(s1, chars)
                   ELSE LET s2 == [MergeLast(s1, SubSeq(s.l.src, 1, chars))
                                       EXCEPT !.l.src = SubSeq(@, chars + 1, Len(@)),
                                              !.l.ret = chars, !.l.mrg = chars]
                        IN IF s2.l.src = <<>> THEN WOut(s2) ELSE WLoop(s2, fk - 1, dk)
               ELSE WLoop(s1, fk, dk)

\* After the wait for room: the count goes, readers are looked for again.
WRelock(s, fk, dk) ==
    LET s1 == [s EXCEPT !.p.rw = @ - 1, !.l.cnt = FALSE, !.l.unc = 0, !.l.mrg = 0,
                        !.l.added = 0, !.l.wem = Empty(s.p)]
    IN IF s.p.readers = 0
       THEN WOut([s1 EXCEPT !.l.err = IF s1.l.ret = 0 THEN "EPIPE" ELSE @])
       ELSE IF WBound(s1, 0) THEN WFault(s1, 0)
       ELSE WLoop(s1, fk, dk)

\* Locked copies that may fault in one step: the merge and a page per slot.
FaultChoices(t) == IF Role[t].flt = "none" THEN {-1} ELSE -1..(Slots0 + 1)
\* r6: the pages a write has under the lock before it runs out, for a write
\* whose role says the pool may run dry (pd), whose pages may not be had
\* (nm) or that sleeps for them with the mutex held before r6 (hs).  -1:
\* enough.  With "check" it finds out before the first buffer of a hold: 0
\* (they don't cover the hold, nothing goes in) or -1.  With "fault" an
\* allocation under the lock may fail at any page.
DryChoices(t) ==
    IF R6 /\ (Role[t].pd \/ Role[t].nm \/ Role[t].hs)
    THEN IF POOL_DRY = "check" THEN {-1, 0} ELSE -1..(Slots0 - 1)
    ELSE {-1}

\* The end of anon_pipe_read(): unlock and the wakeups of out_unlocked:.
\* With "g2" a read that claimed in this call hands the tail over first.
ROut(s) ==
    LET hd == ~Empty(s.p) /\ ~ClaimedFor(s.p, s.t)
        pp1 == MarkFor(s.p, s.t)
        gr == IF s.l.flt THEN Grant(pp1, "g2") ELSE [p |-> pp1, W |-> {}]
        wn1 == s.l.wn /\ hd
        eofbad == IF s.l.ret = 0 /\ s.l.err = "" /\ ~Empty(s.p) THEN {"eof-with-data"} ELSE {}
        \* an O_ASYNC reader turned away: -EAGAIN with data in the pipe
        ta == s.t \in s.p.fasr /\ s.l.err = "EAGAIN" /\ s.l.ret = 0 /\ ~Empty(s.p)
    IN Unlock([s EXCEPT !.p = gr.p, !.now = @ \cup gr.W, !.l.wn = wn1, !.bad = @ \cup eofbad,
                        !.l.wwr = FALSE, !.l.ta = ta],
              (IF s.l.wwr THEN {"wr1"} ELSE {}) \cup (IF wn1 /\ FIX_PASS_ON THEN {"rd1"} ELSE {})
              \cup {"sigw"}, "r_ret")

\* Nothing to take: EOF, done, -EAGAIN or wait.  r6: without EMPTY_EOF an
\* empty pipe without writers whose claim counts from a tail that moved on
\* is no EOF, while the wait (pipe_readable()) is over at once for it: the
\* read goes round without sleeping until the claim ends (read-spin).  With
\* EMPTY_EOF it is EOF, and only a claimed pipe that isn't empty restarts
\* the read for a signal.
REmpty(s) ==
    LET eof == IF ~FIX_CLAIM_EOF THEN s.p.writers = 0
               ELSE IF R6 /\ EMPTY_EOF THEN Empty(s.p) /\ s.p.writers = 0
               ELSE s.p.clm = 0 /\ ~s.p.ho /\ s.p.writers = 0
        spin == Empty(s.p) /\ s.p.writers = 0 /\ ~eof
    IN IF eof \/ s.l.ret > 0 THEN ROut(s)
       \* rb: after that many rounds the read goes to io-wq and blocks
       ELSE IF Role[s.t].nb /\ ~(Role[s.t].rb > 0 /\ s.l.tries >= Role[s.t].rb)
       THEN ROut([s EXCEPT !.l.err = "EAGAIN",
                           !.l.tries = IF Role[s.t].rb > 0 THEN Min(@ + 1, Role[s.t].rb) ELSE @])
       \* E1_MODE "i": a pending signal and a claimed tail, -ERESTARTNOINTR
       \* before asking: the handler runs, the call starts over
       ELSE IF E1_MODE = "i" /\ s.l.sig /\ (s.p.clm > 0 \/ s.p.ho)
               /\ (~(R6 /\ EMPTY_EOF) \/ ~Empty(s.p))
       THEN IF Role[s.t].rx
            THEN Unlock([s EXCEPT !.l.sig = FALSE, !.l.err = "EINTR"], {}, "r_ret")
            ELSE Unlock([s EXCEPT !.l.sig = FALSE, !.l.hr = TRUE, !.l.hrc = TRUE], {}, "r_lock")
       ELSE Unlock([s EXCEPT !.p = Ask(@, s.t), !.bad = @ \cup (IF spin THEN {"read-spin"} ELSE {})],
                   {}, "r_wait")

\* The for (;;) of anon_pipe_read().  fk as for WLoop().
\* pipe_read_unlock() (fs/pipe.c:534-550) before the copy of the loss
\* record: the writers owed a wakeup, and the next reader if this one was
\* woken and there is something it can take.
RLossUnlock(s, after) ==
    LET pay == FIX_PAY /\ s.l.wwr
        pass == FIX_PASS_ON /\ s.l.wn /\ s.p.clm = 0 /\ ~s.p.ho /\ ~Empty(s.p)
    IN Unlock([s EXCEPT !.l.wwr = IF pay THEN FALSE ELSE @, !.l.wn = IF pass THEN FALSE ELSE @],
              (IF pay THEN {"wr1", "sigw"} ELSE {}) \cup (IF pass THEN {"rd1"} ELSE {}), after)

\* r6, DROP_WAKE: a release that leaves the pipe empty and without writers,
\* which is EOF now, wakes the readers before the release; the claim count
\* stays.  "gated": pipe_unclaim()'s wakeup with the lock held, only for a
\* mark (DropWake, before the unlock); "eof": wake_up_all() of rd_wait and
\* SIGIO after the unlock (DropWakeEof, on what Unlock() returns), whatever
\* the mark says.
DropWake(s) ==
    IF DROP_WAKE = "gated" /\ Empty(s.p) /\ s.p.writers = 0 /\ s.p.cw
    THEN [s EXCEPT !.p.cw = FALSE, !.now = @ \cup {"uncl1", "sigr"}]
    ELSE s
DropWakeEof(s) ==
    IF DROP_WAKE = "eof" /\ Empty(s.p) /\ s.p.writers = 0
    THEN [s EXCEPT !.l.post = @ \cup {"rdA", "sigr"}]
    ELSE s

\* r6: the buffer the read used up is one whose ->release() may sleep
\* (anon_pipe_release_tail()): out of the ring already, the read takes no
\* more than what the pipe holds now (pipe_tail_bytes()), pays what it owes
\* as pipe_read_unlock() does and releases it without the lock.  sv: the
\* buffers that were behind it, see RRelock().
RRelease(s) ==
    DropWakeEof(RLossUnlock(DropWake([s EXCEPT !.l.len = IF RHEAD THEN @ ELSE TailBytes(s.p, @),
                                               !.l.sv = Len(s.p.ring),
                                               \* RHEAD: from now on the batch path
                                               !.l.flt = @ \/ RHEAD]), "r_rel"))

RECURSIVE RLoop(_, _)
RLoop(s, fk) ==
    LET pp == s.p
        l == s.l
    IN IF pp.nl THEN
          \* the copy of the loss record with page faults disabled came up
          \* short (fs/pipe.c:779-815): anon_pipe_read_loss_fault()
          IF fk = 0 THEN RLossUnlock([s EXCEPT !.l.flt = @ \/ RHEAD], "r_lfault")
          ELSE LET s1 == RLoss(s) IN IF s1.l.len = 0 THEN ROut(s1) ELSE RLoop(s1, fk - 1)
       \* before r5 the confirm waits for the folio with the lock held
       ELSE IF ~R5 /\ ~Empty(pp) /\ ~ClaimedFor(pp, s.t) /\ pp.ring[1].cs THEN Hold(s, "r_conf")
       \* RHEAD: the head it remembered is reached, the rest isn't its
       ELSE IF RHEAD /\ ~Empty(pp) /\ ~ClaimedFor(pp, s.t) /\ RhLeft(s) <= 0
       THEN REmpty([s EXCEPT !.now = @ \cup {"capstop"}])
       ELSE IF ~Empty(pp) /\ ~ClaimedFor(pp, s.t) /\ pp.ring[1].wh /\ Len(pp.ring[1].d) > l.len THEN
          ROut([s EXCEPT !.l.err = IF l.ret = 0 THEN "ENOBUFS" ELSE @])
       ELSE IF ~Empty(pp) /\ ~ClaimedFor(pp, s.t) THEN
        LET buf == pp.ring[1]
            chars == Min(Len(buf.d), l.len)
        \* r5: a buffer that pipe_buf_try_confirm() doesn't pass takes the fault path
        \* HOLD_BYTES: the rest of a long read through claims, as after a fault
        IN IF (l.flt \/ fk = 0 \/ (R5 /\ buf.cs) \/ (HOLD_BYTES > 0 /\ l.ret >= HOLD_BYTES))
              /\ chars > 0 THEN
              \* The copy came up short: a batch without the lock.
              LET tot == IF l.flt \/ RHEAD THEN l.len ELSE TailBytes(pp, l.len)
                  segs0 == BatchC(pp.ring, tot, 1, ~R5)
                  segs == SubSeq(segs0, 1, Min(Len(segs0), RhLeft(s)))
                  pay == FIX_PAY /\ l.wwr
              IN Unlock([s EXCEPT !.p = IF FIX_CLAIM THEN [pp EXCEPT !.clm = Len(segs),
                                                                     !.cown = s.t]
                                        ELSE pp,
                                  !.l.flt = TRUE, !.l.len = tot, !.l.snap = segs,
                                  !.l.wwr = IF pay THEN FALSE ELSE @],
                        IF pay THEN {"wr1", "sigw"} ELSE {}, "r_fcopy")
           ELSE
              LET taken == SubSeq(buf.d, 1, chars)
                  rest == SubSeq(buf.d, chars + 1, Len(buf.d))
                  gone == buf.k \/ rest = <<>>
                  pp1 == [pp EXCEPT !.ring = IF gone THEN Tail(@)
                                             ELSE [@ EXCEPT ![1] = [@ EXCEPT !.d = rest]],
                                    !.nl = @ \/ (gone /\ buf.ls)]
                  mr == IF gone /\ Full(pp) THEN MadeRoom(pp1)
                        ELSE [p |-> pp1, wake |-> FALSE]
                  s1 == [s EXCEPT !.p = mr.p, !.rem = @ \o taken, !.l.ret = @ + chars,
                                  !.drop = @ \o (IF buf.k THEN rest ELSE <<>>),
                                  !.l.len = IF buf.k THEN 0 ELSE @ - chars,
                                  !.l.wwr = @ \/ mr.wake]
              IN IF R6 /\ gone /\ buf.sl THEN RRelease(s1)
                 ELSE IF s1.l.len = 0 THEN ROut(s1)
                 ELSE IF ~Empty(s1.p) THEN RLoop(s1, fk - 1)
                 ELSE REmpty(s1)
       ELSE REmpty([s EXCEPT !.p = MarkFor(pp, s.t)])

\* r6: the pipe lock again after the release, taken uninterruptibly.
\* anon_pipe_read() goes on with the head it read before the release: the
\* pipe looks empty to it if the others took out exactly the buffers that
\* were behind the released one (sv, which the steps of the others count
\* down, see Commit()).  Then it doesn't look at the claim (no mark) but
\* returns what it has, or -EAGAIN, or waits.
RRelock(s, fk) ==
    LET s0 == [s EXCEPT !.l.sv = 0]
    IN IF s.l.len = 0 THEN ROut(s0)
       ELSE IF ~RHEAD /\ s.l.sv = 0 THEN REmpty(s0)
       ELSE RLoop(s0, fk)

RLRelock(s, ok) ==
    IF ~ok THEN ROut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EFAULT" ELSE @])
    ELSE IF s.p.nl THEN LET s1 == RLoss(s) IN IF s1.l.len = 0 THEN ROut(s1) ELSE RLoop(s1, -1)
    ELSE RLoop(s, -1)

\* r6, CLAIM_DROP "fit": the claim count before a release without the lock
\* becomes what is left of the batch; nothing left ends the claim.
ClaimLeft(pp, n) ==
    IF CLAIM_DROP # "fit" THEN pp
    ELSE [pp EXCEPT !.clm = n, !.cown = IF n = 0 THEN NoTask ELSE @]

\* r6: the first buffer of the batch whose ->release() may sleep and that
\* the copy used up: it and those before it come out, the rest of the batch
\* stays claimed while the lock is dropped, the claim counting from a tail
\* that moved on; the read takes no more than what the pipe holds now and
\* pays what it owes (pipe_read_unlock(), no pass-on with the claim).
RFRelSl(s) == IF R6 THEN {i \in 1..Min(s.l.cpd, Len(s.p.ring)) :
                             s.p.ring[i].sl /\ Len(s.l.snap[i]) >= Len(s.p.ring[i].d)}
              ELSE {}
RFRel(s, j) ==
    LET segs == SubSeq(s.l.snap, 1, j)
        tk == TakeSegs(s.p, segs)
        n == Len(Cat(segs))
        s1 == [s EXCEPT !.p = ClaimLeft(tk.p, Len(s.l.snap) - j), !.rem = @ \o tk.units,
                        !.bad = @ \cup tk.bad, !.drop = @ \o tk.drop,
                        !.l.ret = @ + n, !.l.len = IF tk.pkt THEN 0 ELSE @ - n,
                        !.l.wwr = @ \/ tk.wake,
                        !.l.snap = SubSeq(@, j + 1, Len(@)), !.l.cpd = @ - j]
    IN DropWakeEof(RLossUnlock(DropWake([s1 EXCEPT !.l.len = IF RHEAD THEN @ ELSE TailBytes(s1.p, @)]),
                               "r_frel"))

\* After the copy of a batch: pipe_lock(), take out what was copied, the
\* end of the claim with its wakeup (pipe_unclaim(), the pipe locked), go on.
RFRelock(s) ==
  IF RFRelSl(s) # {} THEN RFRel(s, SetMin(RFRelSl(s)))
  ELSE
    LET ec == EndClaim(s.p)
        pp0 == IF FIX_CLAIM THEN ec.p ELSE s.p
        told == FIX_CLAIM /\ ec.told
        tk0 == TakeSegs(pp0, SubSeq(s.l.snap, 1, s.l.cpd))
        uc == Unclaim(s.p.cw, tk0.p, told)
        tk == [tk0 EXCEPT !.p = uc.p]
        n == Len(Cat(SubSeq(s.l.snap, 1, s.l.cpd)))
        stop == s.l.cpd < Len(s.l.snap)
        s1 == [s EXCEPT !.p = tk.p, !.rem = @ \o tk.units, !.bad = @ \cup tk.bad,
                        !.drop = @ \o tk.drop,
                        !.now = @ \cup uc.W,
                        !.l.ret = @ + n, !.l.len = IF tk.pkt THEN 0 ELSE @ - n,
                        !.l.wwr = @ \/ tk.wake, !.l.snap = <<>>, !.l.cpd = 0]
        \* r5: the copy stopped at a buffer whose confirm failed: -EIO
        cebad == R5 /\ stop /\ s.l.cpd + 1 <= Len(s.p.ring) /\ s.p.ring[s.l.cpd + 1].ce
    IN IF stop THEN ROut([s1 EXCEPT !.l.err = IF s1.l.ret = 0 THEN (IF cebad THEN "EIO" ELSE "EFAULT")
                                                ELSE @])
       ELSE IF s1.l.len = 0 \/ Empty(s1.p) THEN ROut(s1)
       ELSE RLoop(s1, -1)

(***************************************************************************)
(* The feed: splice() to /dev/null and the other actors of                 *)
(* __splice_from_pipe(), vmsplice() to memory (um, pipe_feed_user(), its   *)
(* copies not faulting): every buffer at the tail is taken with the lock   *)
(* held, one at a time.                                                    *)
(***************************************************************************)
RECURSIVE SFeed(_), SNext(_), SHas(_)
\* splice_from_pipe_end(): the writers are told with the lock held if they
\* are owed; the call returns what it took, or the error.
SDone(s) ==
    LET eofbad == IF s.l.nsp = 0 /\ s.l.err = "" /\ ~Empty(s.p) THEN {"eof-with-data"} ELSE {}
    IN [s EXCEPT !.now = @ \cup (IF s.l.nwk THEN {"wr1", "sigw"} ELSE {}),
                 !.bad = @ \cup eofbad,
                 !.l.nwk = FALSE, !.l.err = IF s.l.nsp > 0 THEN "" ELSE @, !.l.ret = s.l.nsp,
                 !.l.post = {}, !.l.after = "s_ret", !.nxt = "post"]
\* splice_release_tail(): the used-up buffer leaves the ring, the lock is
\* let go, the writers are woken (the readers too for EOF), ->release() may
\* sleep (s_rel) and the lock is taken again.  pipe_feed_user_release()
\* takes no more than the pipe holds then (um).
SRelTail(s) ==
    LET s0 == [s EXCEPT !.p.ring = Tail(@), !.l.nwk = FALSE]
        s1 == [s0 EXCEPT !.l.len = IF Role[s.t].um /\ ~RHEAD THEN TailBytes(s0.p, @) ELSE @]
        eof == Empty(s1.p) /\ s1.p.writers = 0
    IN Unlock(s1, {"wr1", "sigw"} \cup (IF eof THEN {"rdA", "sigr"} ELSE {}), "s_rel")
\* splice_from_pipe_feed() with the actor of /dev/null, and pipe_feed_user():
\* the units of the buffer at the tail go, a used-up buffer is released
\* with the lock held, or with it dropped if its ->release() may sleep (sl,
\* r6).  With HOLD_REL the walk stops after that many buffers and lets go
\* of the lock once (the writers told after the unlock), then goes back to
\* splice_from_pipe_next() (s_hrelock); fr = -1: no limit any more.
SFeed(s) ==
    IF s.l.len = 0 THEN SDone(s)
    ELSE IF Empty(s.p) THEN SNext(s)
    ELSE IF RHEAD /\ RhLeft(s) <= 0 THEN SDone([s EXCEPT !.now = @ \cup {"capstop"}])
    ELSE IF HOLD_REL > 0 /\ s.l.fr >= HOLD_REL
    THEN Unlock([s EXCEPT !.l.nwk = FALSE], IF s.l.nwk THEN {"wr1", "sigw"} ELSE {}, "s_hrelock")
    ELSE LET buf == s.p.ring[1]
             n == Min(Len(buf.d), s.l.len)
             rest == SubSeq(buf.d, n + 1, Len(buf.d))
             s1 == [s EXCEPT !.rem = @ \o SubSeq(buf.d, 1, n), !.l.len = @ - n,
                             !.l.nsp = @ + n, !.l.fr = IF @ >= 0 THEN @ + 1 ELSE @]
         IN IF rest # <<>> THEN SDone([s1 EXCEPT !.p.ring[1].d = rest])
            ELSE IF R6 /\ buf.sl THEN SRelTail(s1)
            ELSE SFeed([s1 EXCEPT !.p.ring = Tail(@), !.l.nwk = TRUE])
\* splice_from_pipe_next(): a signal first, then the while (!pipe_has_data())
\* loop: data that isn't claimed (else a mark), or EOF, done, -EAGAIN, a
\* signal, or pipe_wait_readable() with the writers told first.  No role
\* makes an empty buffer (eat_empty_buffer()).
SNext(s) == IF s.l.kill THEN SDone([s EXCEPT !.l.err = "ERESTARTSYS"]) ELSE SHas(s)
SHas(s) ==
    IF ~Empty(s.p) /\ ~ClaimedFor(s.p, s.t) THEN SFeed([s EXCEPT !.l.fr = 0])
    ELSE LET s0 == [s EXCEPT !.p = MarkFor(@, s.t)] IN
        IF Empty(s0.p) /\ s0.p.writers = 0 THEN SDone(s0)
        ELSE IF s0.l.nsp > 0 THEN SDone(s0)
        ELSE IF Role[s.t].nb THEN SDone([s0 EXCEPT !.l.err = "EAGAIN"])
        ELSE IF s0.l.kill THEN SDone([s0 EXCEPT !.l.err = "ERESTARTSYS"])
        ELSE IF s.l.sig THEN SDone([s0 EXCEPT !.l.err = "EINTR"])
        ELSE [s0 EXCEPT !.p = Ask(@, s.t),
                        !.now = @ \cup (IF s0.l.nwk THEN {"wr1", "sigw"} ELSE {}),
                        !.l.nwk = FALSE, !.l.post = {}, !.l.after = "s_wait", !.nxt = "post"]
\* After the release: 3db2cd439e7e goes on with whatever buffer is at the
\* tail, claimed or not (head and tail read again, so without the limit of
\* HOLD_REL); FEED_HANDBACK returns to splice_from_pipe_next(), which looks
\* at the claim, or ends the call if it is done.
SRelock(s) ==
    IF s.l.len = 0 THEN SDone(s)
    ELSE IF FEED_HANDBACK THEN SNext(s)
    ELSE SFeed([s EXCEPT !.l.fr = -1])

(***************************************************************************)
(* splice() out of the pipe: iter_file_splice_write().                     *)
(***************************************************************************)
\* splice_from_pipe_end() and the unlock; the wakeup is done locked.
\* With "g2" every exit after the lock hands the tail over first.
\* A splice() that returns 0 says that there is nothing more: not with data
\* in the pipe (eof-with-data).
DDone(s) ==
    LET gr == Grant(s.p, "g2")
        eofbad == IF s.l.nsp = 0 /\ s.l.err = "" /\ ~Empty(s.p) THEN {"eof-with-data"} ELSE {}
    IN [s EXCEPT !.p = gr.p,
                 !.now = @ \cup gr.W \cup (IF s.l.nwk THEN {"wr1", "sigw"} ELSE {}),
                 !.bad = @ \cup eofbad,
                 !.l.nwk = FALSE, !.l.post = {}, !.l.after = "d_ret", !.nxt = "post"]

\* The while (!pipe_has_data()) loop of splice_from_pipe_next(), then the
\* claim of the buffers for ->write_iter() and the unlock.
\* r6: the first time the call finds data it takes no more than the pipe
\* holds then (pipe_tail_bytes()); the vector holds nb buffers, which grows
\* only without the lock after ->write_iter(), where before r6 it grew to
\* ->max_usage with the lock held first.  Sized from ->max_usage (VEC
\* "maxu") it can be empty: then it claims nothing and ->write_iter() gets
\* nothing to write.
DHas(s) ==
    \* RHEAD: the head it remembered is reached
    IF RHEAD /\ ~Empty(s.p) /\ ~ClaimedFor(s.p, s.t) /\ RhLeft(s) <= 0
    THEN DDone([s EXCEPT !.now = @ \cup {"capstop"}])
    ELSE IF ~Empty(s.p) /\ ~ClaimedFor(s.p, s.t) THEN
        LET len == IF R6 /\ s.l.nsp = 0 /\ ~RHEAD THEN TailBytes(s.p, s.l.len) ELSE s.l.len
            segs == BatchC(s.p.ring, Min(len, Len(Flat(s.p.ring))), 1, R5)
            segs1 == SubSeq(segs, 1, Min(Min(Len(segs), BufsCap(IF R6 THEN s.l.nb ELSE s.p.maxu)),
                                         RhLeft(s)))
            s1 == [s EXCEPT !.p = IF FIX_CLAIM /\ segs1 # <<>> THEN [@ EXCEPT !.clm = Len(segs1), !.cown = s.t]
                                  ELSE @,
                            !.l.snap = segs1, !.l.nwk = FALSE, !.l.len = len]
        \* before r5 the vector confirms with the lock held and may wait; r5
        \* ends the batch in front of such a buffer, or takes it first and
        \* confirms it after the unlock ("first")
        IN IF ~R5 /\ \E i \in 1..Len(segs1) : s.p.ring[i].cs THEN Hold(s, "d_conf")
           ELSE Unlock(s1, IF s.l.nwk THEN {"wr1", "sigw"} ELSE {},
                       IF R5 /\ segs1 # <<>> /\ s.p.ring[1].cs THEN "d_conf2" ELSE "d_io")
    ELSE LET s0 == [s EXCEPT !.p = MarkFor(@, s.t)] IN
        IF Empty(s0.p) /\ s0.p.writers = 0 THEN DDone(s0)
        ELSE IF s0.l.nsp > 0 THEN DDone(s0)
        ELSE IF Role[s.t].nb THEN DDone([s0 EXCEPT !.l.err = "EAGAIN"])
        ELSE IF s0.l.kill THEN DDone([s0 EXCEPT !.l.err = "ERESTARTSYS"])
        ELSE IF s.l.sig THEN DDone([s0 EXCEPT !.l.err = "EINTR"])
        ELSE \* pipe_wait_readable(), the writers are told first
             [s0 EXCEPT !.p = Ask(@, s.t),
                        !.now = @ \cup (IF s0.l.nwk THEN {"wr1", "sigw"} ELSE {}),
                        !.l.nwk = FALSE, !.l.post = {}, !.l.after = "d_wait", !.nxt = "post"]

\* splice_from_pipe_next() from the top: a pending signal ends it first.
DNext(s) == IF s.l.kill THEN DDone([s EXCEPT !.l.err = "ERESTARTSYS"]) ELSE DHas(s)

\* Before r5: after the confirms waited with the lock held, one that failed
\* drops the whole batch and ends the call ("last"), else go on.
DCCont(s) ==
    LET segs == BatchC(s.p.ring, Min(s.l.len, Len(Flat(s.p.ring))), 1, FALSE)
    IN IF \E i \in 1..Len(segs) : s.p.ring[i].ce
       THEN DDone([s EXCEPT !.l.err = IF s.l.nsp = 0 THEN "EIO" ELSE @, !.l.cff = TRUE])
       ELSE DHas([s EXCEPT !.p.ring = ClearCs(@, Len(segs))])

\* r6: the buffers at the tail that the first k units use up, and those of
\* them whose ->release() may sleep.
UsedUp(r, k) == {i \in 1..Len(r) : Len(Flat(SubSeq(r, 1, i))) <= k
                                   /\ Len(Flat(SubSeq(r, 1, i - 1))) < k}
DSl(r, k) == IF R6 THEN {i \in UsedUp(r, k) : r[i].sl} ELSE {}

\* r6: ->write_iter() used up a buffer whose ->release() may sleep
\* (splice_release_tail()): it and those before it come out, the writers
\* are woken after the unlock for the room, which pays need_wakeup, and the
\* rest of the batch stays claimed while the lock is dropped, the claim
\* counting from a tail that moved on.  dio: what is left to take out.
DRel(s) ==
    LET r == s.p.ring
        j == SetMin(DSl(r, s.l.dio))
        u == Len(Flat(SubSeq(r, 1, j)))
        units == SubSeq(Cat(s.l.snap), 1, u)
        got == SubSeq(Flat(r), 1, u)
    IN DropWakeEof(Unlock(DropWake([s EXCEPT !.p = ClaimLeft([@ EXCEPT !.ring = DropUnits(@, u)],
                                                             Len(s.l.snap) - j),
                                             !.rem = @ \o got,
                                             !.bad = @ \cup (IF got # units THEN {"claim-mismatch"}
                                                              ELSE {}),
                                             !.l.dio = @ - u, !.l.snap = SubSeq(@, j + 1, Len(@)),
                                             !.l.nwk = FALSE]),
                          {"wr1", "sigw"}, "d_rel"))

\* HOLD_REL: __pipe_consume_claimed() lets go of the lock once after that
\* many released buffers if more of what ->write_iter() took is left
\* (PIPE_HOLD_RELEASE), tells the writers after the unlock and goes on with
\* the claim still on (d_hrelock).
DBreak(s) ==
    /\ HOLD_REL > 0
    /\ Cardinality(UsedUp(s.p.ring, s.l.dio)) >= HOLD_REL
    /\ s.l.dio > Len(Flat(SubSeq(s.p.ring, 1, HOLD_REL)))
DHRel(s) ==
    LET r == s.p.ring
        u == Len(Flat(SubSeq(r, 1, HOLD_REL)))
        units == SubSeq(Cat(s.l.snap), 1, u)
        got == SubSeq(Flat(r), 1, u)
    IN Unlock([s EXCEPT !.p.ring = DropUnits(@, u), !.rem = @ \o got,
                        !.bad = @ \cup (IF got # units THEN {"claim-mismatch"} ELSE {}),
                        !.l.dio = @ - u, !.l.snap = SubSeq(@, HOLD_REL + 1, Len(@)),
                        !.l.nwk = FALSE],
              {"wr1", "sigw"}, "d_hrelock")

\* r6: the pipe lock again after the release: the rest of what ->write_iter()
\* took comes out of the tail as it is now, then the claim ends.
DRest(s) ==
    IF DSl(s.p.ring, s.l.dio) # {} THEN DRel(s)
    ELSE IF DBreak(s) THEN DHRel(s)
    ELSE LET ec == EndClaim(s.p)
             pp0 == IF FIX_CLAIM THEN ec.p ELSE s.p
             told == FIX_CLAIM /\ ec.told
             units == SubSeq(Cat(s.l.snap), 1, s.l.dio)
             got == SubSeq(Flat(pp0.ring), 1, s.l.dio)
             u1 == Unclaim(s.p.cw, [pp0 EXCEPT !.ring = DropUnits(@, s.l.dio)], told)
             s1 == [s EXCEPT !.p = u1.p, !.rem = @ \o got, !.now = @ \cup u1.W,
                             !.bad = @ \cup (IF got # units THEN {"claim-mismatch"} ELSE {}),
                             !.l.nwk = @ \/ FreedBufs(pp0.ring, s.l.dio) > 0,
                             !.l.snap = <<>>, !.l.dio = 0]
         IN IF s1.l.len = 0 THEN DDone(s1) ELSE DNext(s1)

\* The relock after ->write_iter(): take out what was written, unclaim.  It
\* wrote nothing: an error, or 0 for an empty vector (r6), which ends the
\* call with what it has.
DRelock(s) ==
    LET ec == EndClaim(s.p)
        pp0 == IF FIX_CLAIM THEN ec.p ELSE s.p
        told == FIX_CLAIM /\ ec.told
        u0 == Unclaim(s.p.cw, pp0, told)
    IN IF s.l.io = 0 THEN DDone([s EXCEPT !.p = u0.p, !.now = @ \cup u0.W, !.l.snap = <<>>,
                                         !.l.err = IF s.l.nsp = 0 /\ s.l.snap # <<>> THEN "EIO"
                                                   ELSE @])
       ELSE IF DSl(s.p.ring, s.l.io) # {} THEN
           DRel([s EXCEPT !.l.nsp = @ + s.l.io, !.l.len = @ - s.l.io, !.l.dio = s.l.io,
                          !.l.io = 0])
       ELSE IF DBreak([s EXCEPT !.l.dio = s.l.io]) THEN
           DHRel([s EXCEPT !.l.nsp = @ + s.l.io, !.l.len = @ - s.l.io, !.l.dio = s.l.io,
                           !.l.io = 0])
       ELSE LET units == SubSeq(Cat(s.l.snap), 1, s.l.io)
                got == SubSeq(Flat(pp0.ring), 1, s.l.io)
                u1 == Unclaim(s.p.cw, [pp0 EXCEPT !.ring = DropUnits(@, s.l.io)], told)
                s1 == [s EXCEPT !.p = u1.p,
                                !.rem = @ \o got, !.now = @ \cup u1.W,
                                !.bad = @ \cup (IF got # units THEN {"claim-mismatch"} ELSE {}),
                                !.l.nsp = @ + s.l.io, !.l.len = @ - s.l.io,
                                !.l.nwk = @ \/ FreedBufs(pp0.ring, s.l.io) > 0,
                                !.l.snap = <<>>, !.l.io = 0]
            IN IF s1.l.len = 0 THEN DDone(s1) ELSE DNext(s1)

(***************************************************************************)
(* splice() into the pipe: splice_file_to_pipe().                          *)
(***************************************************************************)
\* wait_for_space() with the pipe locked, then pipe_reserve().
FSpace(s) ==
    IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, "f_ret")
    ELSE IF ~Full(s.p) THEN
        LET room == Room(s.p)
            others == IF FIX_SLOT THEN Min(s.p.rw, room \div 2) ELSE 0
            want == IF Role[s.t].sock THEN room
                    ELSE CeilDiv(s.l.len + PG - 1, PG) + 1
            r == IF FIX_RESERVE THEN Min(BufsCap(want), room - others) ELSE 0
        IN Unlock([s EXCEPT !.p.rsv = @ + r, !.p.maxu = @ - r, !.l.rsv = r], {}, "f_read")
    ELSE IF Role[s.t].nb THEN
        Unlock([s EXCEPT !.p = SetNospace(@), !.l.err = "EAGAIN"], {}, "f_ret")
    ELSE IF s.l.kill THEN Unlock([s EXCEPT !.l.err = "ERESTARTSYS"], {}, "f_ret")
    ELSE Unlock([s EXCEPT !.p.rw = @ + 1, !.l.cnt = TRUE], {}, "f_wait")

\* Move the staged buffers over; with the reservation they fit.
RECURSIVE MoveStaged(_, _)
MoveStaged(s, stg) ==
    IF stg = <<>> THEN s
    ELSE IF Full(s.p) THEN [s EXCEPT !.bad = @ \cup {"staged-lost"}]
    ELSE MoveStaged([AddBuf(s, Head(stg), FALSE) EXCEPT !.l.io = @ + 1], Tail(stg))

\* The relock after the read: unreserve, link, mark a short count, tell the
\* writers with the pipe locked (pipe_end_reserve()) and the readers after
\* the unlock (wakeup_pipe_readers()).
FLink(s) ==
    LET r == s.l.rsv
        pp0 == [s.p EXCEPT !.rsv = @ - r, !.maxu = @ + r,
                           !.rsvw = IF FIX_UNRESERVE_WAKE THEN FALSE ELSE @]
        wres == IF FIX_UNRESERVE_WAKE /\ s.p.rsvw THEN {IF DEFER THEN "wrD" ELSE "wrA"} ELSE {}
        s0 == [s EXCEPT !.p = pp0, !.now = @ \cup wres, !.l.io = 0]
        s1 == MoveStaged(s0, s.l.stg)
        nr == s1.l.io
        ret == s.l.ret
        short == nr = r /\ ret > 0 /\ ret < s.l.len
        pp2 == IF short THEN SetShort(s1.p) ELSE s1.p
        tell == IF FIX_ROOM_CHECK THEN ~Full(pp2) ELSE nr < r /\ ~Full(pp2)
        cs == CheckSpace(pp2)
        pp3 == IF tell THEN cs.p ELSE pp2
        Wnow == IF tell THEN EndRsv(cs) ELSE {}
        lost == IF Len(Cat(s.l.stg)) # Len(Cat(SubSeq(s.l.stg, 1, nr))) THEN {"staged-lost"} ELSE {}
    IN Unlock([s1 EXCEPT !.p = pp3, !.l.rsv = 0, !.l.stg = <<>>, !.l.io = 0,
                         !.now = @ \cup Wnow, !.bad = @ \cup lost],
              IF nr > 0 THEN {"rd1", "sigr"} ELSE {}, "f_ret")

(***************************************************************************)
(* vmsplice() to the pipe: vmsplice_to_pipe().                             *)
(***************************************************************************)
\* wait_for_space() for tee() with the pipe locked.
VSpace(s, ok, waitpc, retpc, count) ==
    IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, retpc)
    ELSE IF ~Full(s.p) THEN
        Unlock([s EXCEPT !.p.rw = IF count THEN @ + 1 ELSE @, !.l.cnt = count,
                         !.l.vmax = Room(s.p)], {}, ok)
    ELSE IF Role[s.t].nb THEN
        Unlock([s EXCEPT !.p = SetNospace(@), !.l.err = "EAGAIN"], {}, retpc)
    ELSE IF s.l.kill THEN Unlock([s EXCEPT !.l.err = "ERESTARTSYS"], {}, retpc)
    ELSE Unlock([s EXCEPT !.p.rw = @ + 1, !.l.cnt = TRUE], {}, waitpc)

\* wait_for_space() with the pipe locked, then pipe_reserve() for the pages
\* of the call, at most max_usage of them.
\* vmsplice_link_pages(): with the reservation all of them fit.  One that
\* doesn't hits the WARN and isn't linked, nor is any after it.
RECURSIVE LinkPages(_, _)
LinkPages(s, pg) ==
    IF pg = <<>> THEN s
    ELSE IF Full(s.p) THEN [s EXCEPT !.bad = @ \cup {"link-warn"}]
    ELSE LinkPages([AddBuf(s, Head(pg), FALSE) EXCEPT !.l.io = @ + 1,
                                                      !.l.ret = @ + Len(Head(pg))],
                   Tail(pg))

\* pf-B2 (a performance prototype for vmsplice() on
\* 5b05601c80d9): want = min(pages, pipe_room()); if get_user_pages_fast_only()
\* gets all of them (fast, a free choice here) they are linked in the same
\* lock hold, without a reservation, and only a short call leaves the
\* nospace mark and calls pipe_end_reserve().  Otherwise the call reserves
\* want slots and goes on as without B2.
VFast(s, n) ==
    LET pgs == [i \in 1..n |-> SubSeq(s.l.src, (i - 1) * PG + 1, Min(i * PG, Len(s.l.src)))]
        s0 == [s EXCEPT !.l.src = SubSeq(@, n * PG + 1, Len(@)), !.l.io = 0]
        s1 == LinkPages(s0, pgs)
        short == s1.l.src # <<>>
        pp2 == IF short THEN SetNospace(s1.p) ELSE s1.p
        tell == short /\ ~Full(pp2)
        cs == CheckSpace(pp2)
        pp3 == IF tell THEN cs.p ELSE pp2
        Wnow == IF tell THEN EndRsv(cs) ELSE {}
        s2 == [s1 EXCEPT !.p = pp3, !.now = @ \cup Wnow, !.l.io = 0]
    IN Unlock(s2, IF s1.l.io > 0 THEN {"rd1", "sigr"} ELSE {}, "v_ret")

VReserveF(s, fast) ==
    IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, "v_ret")
    ELSE IF ~Full(s.p) THEN
        LET room == Room(s.p)
            others == IF FIX_SLOT THEN Min(s.p.rw, room \div 2) ELSE 0
            want == BufsCap(Min(CeilDiv(Len(s.l.src), PG), s.p.maxu))
            r == IF FIX_RESERVE THEN Min(want, room - others) ELSE 0
        IN IF fast THEN VFast(s, r)
           ELSE Unlock([s EXCEPT !.p.rsv = @ + r, !.p.maxu = @ - r, !.l.rsv = r,
                                 !.l.vmax = Min(want, room)], {}, "v_get")
    ELSE IF Role[s.t].nb THEN
        Unlock([s EXCEPT !.p = SetNospace(@), !.l.err = "EAGAIN"], {}, "v_ret")
    ELSE IF s.l.kill THEN Unlock([s EXCEPT !.l.err = "ERESTARTSYS"], {}, "v_ret")
    ELSE Unlock([s EXCEPT !.p.rw = @ + 1, !.l.cnt = TRUE], {}, "v_wait")

\* The relock after getting the pages, uninterruptible: give the reservation
\* back, link the pages, mark a short count for lack of room, tell the
\* writers with the pipe locked (pipe_end_reserve()) and the readers after
\* the unlock.  What wasn't linked goes back to the caller.
VLink(s) ==
    LET r == s.l.rsv
        pp0 == [s.p EXCEPT !.rsv = @ - r, !.maxu = @ + r,
                           !.rsvw = IF FIX_UNRESERVE_WAKE THEN FALSE ELSE @]
        wres == IF FIX_UNRESERVE_WAKE /\ s.p.rsvw THEN {IF DEFER THEN "wrD" ELSE "wrA"} ELSE {}
        nr == Len(s.l.vp)
        s1 == LinkPages([s EXCEPT !.p = pp0, !.now = @ \cup wres, !.l.rsv = 0, !.l.io = 0],
                        s.l.vp)
        linked == s1.l.io
        back == Cat(SubSeq(s.l.vp, linked + 1, nr))
        cap == IF FIX_RESERVE THEN r ELSE s.l.vmax
        short == nr > 0 /\ nr = cap /\ s.l.src # <<>>
        pp2 == IF short THEN SetShort(s1.p) ELSE s1.p
        tell == IF FIX_ROOM_CHECK THEN ~Full(pp2) ELSE nr < r /\ ~Full(pp2)
        cs == CheckSpace(pp2)
        pp3 == IF tell THEN cs.p ELSE pp2
        Wnow == IF tell THEN EndRsv(cs) ELSE {}
        s2 == [s1 EXCEPT !.p = pp3, !.now = @ \cup Wnow, !.l.src = back \o @,
                         !.l.vp = <<>>, !.l.io = 0,
                         !.l.err = IF nr = 0 /\ s1.l.ret = 0 THEN "EFAULT" ELSE @]
    IN Unlock(s2, IF linked > 0 THEN {"rd1", "sigr"} ELSE {}, "v_ret")

(***************************************************************************)
(* tee() into the pipe: link_pipe() with an input pipe that always has     *)
(* data nobody claims.                                                     *)
(***************************************************************************)
RECURSIVE TLinkLoop(_)
TLinkLoop(s) ==
    IF s.p.readers = 0 THEN
        [s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EPIPE" ELSE @, !.l.io = 1]
    ELSE IF Full(s.p) THEN
        IF s.l.ret > 0 THEN [s EXCEPT !.p = SetShort(@), !.l.io = 1]
        ELSE IF Role[s.t].nb THEN [s EXCEPT !.p = SetNospace(@), !.l.err = "EAGAIN", !.l.io = 1]
        ELSE [s EXCEPT !.l.io = 2]    \* unlock both, retry
    ELSE LET u == Unit(s.t, s.l.nx + 1)
             s1 == [AddBuf(s, <<u>>, FALSE) EXCEPT !.l.nx = @ + 1, !.l.ret = @ + 1,
                                                   !.l.len = @ - 1]
         IN IF s1.l.len = 0 THEN [s1 EXCEPT !.l.io = 1] ELSE TLinkLoop(s1)

TLink(s) ==
    LET s0 == [s EXCEPT !.p.rw = IF s.l.cnt THEN @ - 1 ELSE @, !.l.cnt = FALSE]
        s1 == TLinkLoop(s0)
    IN IF s1.l.io = 2 THEN Unlock([s1 EXCEPT !.l.io = 0], {}, "t_prep")
       ELSE Unlock([s1 EXCEPT !.l.io = 0], IF s1.l.ret > 0 THEN {"rd1", "sigr"} ELSE {}, "t_ret")

(***************************************************************************)
(* F_SETPIPE_SZ: pipe_shrink_wait() and pipe_set_size().                   *)
(***************************************************************************)
\* r6: the first pass has no ring yet (zr): pipe_resize_ring() doesn't look
\* at the pipe then, the lock is dropped for the allocation and all of it
\* happens again.  An -EBUSY that a blocking call gets while the buffers
\* nobody claims would fit is one the wait for the claim should have saved
\* (busy-shrink): the claim is what its owner has left of its snapshot.
ZSetSize(s) ==
    LET n == Role[s.t].n
        busy == IF FIX_RESIZE_RSV THEN n < Len(s.p.ring) + s.p.rsv ELSE n < Len(s.p.ring)
        real == IF s.p.clm > 0 THEN Len(L[s.p.cown].snap) ELSE 0
        spurious == R6 /\ ~Role[s.t].nb /\ n >= Len(s.p.ring) - real
    IN IF R6 /\ ~s.l.zr THEN Unlock(s, {}, "z_alloc")
       ELSE IF busy THEN Unlock([s EXCEPT !.l.err = "EBUSY",
                                         !.bad = @ \cup (IF spurious THEN {"busy-shrink"} ELSE {})],
                                {}, "z_ret")
       ELSE [s EXCEPT !.p.slots = n,
                      !.p.maxu = IF FIX_RESIZE_RSV THEN n - s.p.rsv ELSE n,
                      !.now = @ \cup {"wr1"}, !.l.err = "", !.l.post = {},
                      !.l.after = "z_ret", !.nxt = "post"]

ZShrink(s) ==
    LET n == Role[s.t].n
        use == Len(s.p.ring)
        clm == IF CLAIM_DROP = "clamp" THEN Min(s.p.clm, use) ELSE s.p.clm
    IN IF Role[s.t].nb THEN
          ZSetSize(IF s.p.rsv > 0 /\ n < use + s.p.rsv THEN [s EXCEPT !.p = SetNospace(@)] ELSE s)
       \* usage - claimed is unsigned: a claim that counts from a tail that
       \* moved on (r6) can be more than the pipe holds, then it is huge;
       \* CLAIM_DROP "clamp" takes no more of it than the pipe holds
       ELSE IF n >= use + s.p.rsv \/ use < clm \/ n < use - clm THEN ZSetSize(s)
       ELSE IF ClaimedFor(s.p, s.t)
       THEN Unlock([s EXCEPT !.p = Ask(MarkFor(@, s.t), s.t)], {}, "z_wcl")
       ELSE Unlock([s EXCEPT !.p.rsvw = TRUE], {}, "z_wrs")

\* A locked step that can also end in the task being killed while it
\* waits for the lock (mutex_lock_killable()).
Killed(t, l) == KILLABLE /\ L[t].kill /\ L' = [L EXCEPT ![t] = l] /\ UNCHANGED <<p, q, ev, sg, h>>

Fin(t) ==
    /\ At(t, "fin")
    /\ Role[t].aw => (Empty(p) \/ p.readers = 0 \/ L[t].kill)
    /\ Release(t)
    /\ Go(t, "done")
    /\ UNCHANGED <<L, h>>

\* A killed task that is between calls or waits in userspace exits.
DiePcs == {"w_begin", "r_begin", "d_begin", "f_begin", "v_begin", "t_begin", "z_begin", "s_begin",
           "e_wait", "e_mark", "e_mark2", "e_poll", "e_pmark", "e_pmark2", "e_psleep",
           "e_pdone", "e_sig", "x_begin", "q_begin", "o_begin", "y_begin", "k_begin"}
Die(t) ==
    /\ pc[t] \in DiePcs /\ L[t].kill
    /\ q' = [n \in {"rd", "wr"} |-> [q[n] EXCEPT !.pl = @ \ {t}]]
    /\ Go(t, "fin")
    /\ UNCHANGED <<L, p, ev, sg, h>>

\* ---- write() ----------------------------------------------------------
W_Begin(t) ==
    /\ At(t, "w_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill THEN
          LET u == Units(t, L[t].nx, Role[t].n)
          \* without Track every unit is "x": a write that loops for ever
          \* counts none, or nx would grow without a bound
          IN /\ L' = [L EXCEPT ![t].src = u, ![t].opu = u,
                               ![t].nx = IF Track \/ ~Role[t].loop THEN @ + Role[t].n ELSE @,
                               ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].retry = "w_lock"]
             /\ Go(t, IF Role[t].ew = "pollfirst" THEN "e_poll" ELSE "w_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

W_Lock(t) ==
    /\ At(t, "w_lock")
    /\ \/ Killed(t, [L[t] EXCEPT !.err = "ERESTARTSYS", !.ret = 0, !.opu = L[t].src])
          /\ Go(t, "w_ret")
       \/ \E fk \in FaultChoices(t), dk \in DryChoices(t) :
             CommitE(t, WStart([S0(t) EXCEPT !.l.opu = L[t].src], fk, dk))
       \* r6 takes no page with the lock held but from the pool
       \/ ~R6 /\ Role[t].nm /\ NmNeedsPage(S0(t))
          /\ CommitE(t, WNomemStart([S0(t) EXCEPT !.l.opu = L[t].src]))

W_Wait(t) == At(t, "w_wait") /\ RoomWait(t, TRUE, "w_relock")
W_Wait2(t) == At(t, "w_wait2") /\ RoomWait2(t, "w_wait", "w_relock")
\* wake_next_writer = true once the wait is over, see W_Relock

W_Relock(t) ==
    /\ At(t, "w_relock")
    /\ LET l == [L[t] EXCEPT !.wn = TRUE] IN
       \/ /\ KILLABLE /\ L[t].kill
          /\ LET s == [S0(t) EXCEPT !.l = [l EXCEPT !.cnt = FALSE,
                                     !.err = IF l.ret = 0 THEN "ERESTARTSYS" ELSE @],
                                    !.p.rw = @ - 1]
             IN CommitE(t, Unlock(s, WPost(s.l), "w_ret"))
       \/ \E fk \in FaultChoices(t), dk \in DryChoices(t) :
             CommitE(t, WRelock([S0(t) EXCEPT !.l = l], fk, dk))

\* The copies of anon_pipe_write_fault() without the lock: the merge units
\* into a page of their own, then the pages.  With "efault" the copy can
\* stop at any of them; a page that can't be had in full isn't written.
W_FCopy(t) ==
    /\ At(t, "w_fcopy") /\ Env("fault")
    /\ LET l == L[t]
           needm == l.wm > 0
           copies == (IF needm THEN 1 ELSE 0) + l.wnp
       IN \/ \E ok \in (IF Role[t].flt = "efault" THEN 0..copies ELSE {copies}) :
             LET mok == needm /\ ok >= 1
                 src1 == IF mok THEN SubSeq(l.src, l.wm + 1, Len(l.src)) ELSE l.src
                 k == IF needm THEN (IF mok THEN ok - 1 ELSE 0) ELSE ok
                 newpg == [i \in 1..k |-> SubSeq(src1, (i - 1) * PG + 1, Min(i * PG, Len(src1)))]
             IN L' = [L EXCEPT ![t].wmg = IF mok THEN SubSeq(l.src, 1, l.wm) ELSE <<>>,
                               ![t].wpg = newpg,
                               ![t].src = SubSeq(src1, k * PG + 1, Len(src1)),
                               ![t].werr = IF ok < copies THEN "EFAULT" ELSE "",
                               \* r4: cond_resched() right after the unlock
                               ![t].rnd = IF SCHED /\ COND_RESCHED THEN 0 ELSE @]
          \* Row 29: no page for the merge units (alloc_page(), anon_pipe_write_fault()
          \* fs/pipe.c:1025-1145 at 0d883480335a): nothing is copied, -ENOMEM.
          \/ /\ Role[t].nm /\ needm
             /\ L' = [L EXCEPT ![t].wmg = <<>>, ![t].wpg = <<>>, ![t].werr = "ENOMEM",
                               ![t].rnd = IF SCHED /\ COND_RESCHED THEN 0 ELSE @]
          \* r6: the first of the pages can't be had (anon_pipe_write_unlocked()):
          \* the merge units, if any, are copied, then -ENOMEM.
          \/ /\ R6 /\ Role[t].nm /\ l.wnp > 0
             /\ L' = [L EXCEPT ![t].wmg = IF needm THEN SubSeq(l.src, 1, l.wm) ELSE <<>>,
                               ![t].wpg = <<>>,
                               ![t].src = IF needm THEN SubSeq(l.src, l.wm + 1, Len(l.src)) ELSE @,
                               ![t].werr = "ENOMEM",
                               ![t].rnd = IF SCHED /\ COND_RESCHED THEN 0 ELSE @]
    /\ Go(t, "w_flock")
    /\ UNCHANGED <<p, q, ev, sg, h>>
\* A write whose memory never needs a fault gets there only when the pool
\* was dry (r6): its copy takes no fault, the allocation always comes back.
W_FCopyEnv(t) == Role[t].flt # "none" /\ W_FCopy(t)
W_FCopyTask(t) == Role[t].flt = "none" /\ W_FCopy(t)

\* The relock of anon_pipe_write_fault(), pipe_lock(): not given up on.
W_FLock(t) ==
    /\ At(t, "w_flock")
    /\ \E fk \in FaultChoices(t), dk \in DryChoices(t) : CommitE(t, WFRelock(RndUp(S0(t)), fk, dk))

W_Ret(t) ==
    /\ At(t, "w_ret")
    /\ h' = [h EXCEPT !.bad = @ \cup WCheck(t)]
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "ENOMEM" THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.src # <<>> /\ Role[t].nb THEN EdgePc(t)
                 ELSE IF l.src # <<>> THEN "w_lock"        \* -ERESTARTSYS: restart
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].ret = 0, ![t].err = "", ![t].split = FALSE,
                            ![t].flt = FALSE, ![t].wn = FALSE, ![t].mrev = FALSE,
                            ![t].retry = "w_lock"]
    /\ UNCHANGED <<p, q, ev, sg>>

\* ---- read() -----------------------------------------------------------
R_Begin(t) ==
    /\ At(t, "r_begin") /\ Env("begin")
    /\ IF (Role[t].ops = 0 \/ More(t)) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].retry = "r_lock",
                           ![t].hr = FALSE, ![t].hrc = FALSE, ![t].tries = 0,
                           ![t].op = IF Role[t].loop \/ Role[t].ops = 0 THEN @ ELSE @ + 1]
            /\ Go(t, "r_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

R_Lock(t) ==
    /\ At(t, "r_lock")
    /\ \/ Killed(t, [L[t] EXCEPT !.err = "ERESTARTSYS"]) /\ Go(t, "r_ret")
       \/ \E fk \in FaultChoices(t) :
             CommitE(t, RLoop([S0(t) EXCEPT !.l.ret = 0, !.l.err = "", !.l.flt = FALSE,
                                           !.l.wn = FALSE, !.l.wwr = FALSE, !.l.rh = -1,
                                           !.l.rmax = -1,
                                           !.l.len = Role[t].n], fk))

R_Wait(t) ==
    /\ At(t, "r_wait")
    /\ Wait(t, "rd", ~InLine(p, t), RdWaitOK(p, t)
                           \/ (E1_MODE = "i" /\ L[t].sig /\ ~Empty(p)),
            LineMark(p, t), "r_relock", "r_intr")

\* wait_event_interruptible_exclusive() was interrupted: -ERESTARTSYS.  With
\* E1_MODE the call may restart instead (-ERESTARTNOINTR: the handler runs
\* and the call starts over, hr; hrc if it went by a claimed tail).  A turn
\* is dropped first.
R_Intr(t) ==
    /\ At(t, "r_intr")
    /\ LET e1 == ~L[t].kill /\ IF E1_MODE = "empty" THEN ~Empty(p)
                               ELSE IF E1_MODE = "claimed" THEN ClaimedFor(p, t)
                               ELSE IF E1_MODE = "x" THEN L[t].wcl
                               ELSE FALSE
           \* Role.rs: a stop or freeze, or SA_RESTART, restarts -ERESTARTSYS too
           \* Role.rx (aio, io-wq): every restart code ends the call with -EINTR
           rst == ~Role[t].rx /\ (e1 \/ (Role[t].rs /\ ~L[t].kill))
           byclaim == IF E1_MODE = "empty" THEN ClaimedFor(p, t) ELSE TRUE
           nxt == IF rst THEN "r_lock" ELSE "r_ret"
           own == Owns(p, t)
       IN /\ L' = [L EXCEPT ![t].err = IF rst THEN "" ELSE IF L[t].kill THEN "ERESTARTSYS"
                                                         ELSE "EINTR",
                            ![t].sig = FALSE, ![t].hr = @ \/ (e1 /\ rst),
                            ![t].hrc = @ \/ (e1 /\ rst /\ byclaim), ![t].wcl = FALSE,
                            ![t].dnext = IF own THEN nxt ELSE @, ![t].tw = FALSE, ![t].te = FALSE]
          /\ Go(t, IF own THEN "tdrop" ELSE nxt)
          /\ p' = Leave(p, t)
    /\ UNCHANGED <<q, ev, sg, h>>

\* The relock after the wait ends a turn first (pipe_end_turn()); a fatal
\* signal in it drops the turn.
R_Relock(t) ==
    /\ At(t, "r_relock")
    /\ LET l == [L[t] EXCEPT !.wn = TRUE]
           et == EndTurn(p, t)
           s0 == [S0(t) EXCEPT !.p = et.p, !.now = et.W]
       IN \/ /\ KILLABLE /\ L[t].kill
             /\ CommitE(t, Unlock([s0 EXCEPT !.l = [l EXCEPT !.err = "ERESTARTSYS"]],
                                 (IF FIX_PASS_ON THEN {"rd1"} ELSE {}) \cup {"sigw"}, "r_ret"))
          \/ \E fk \in FaultChoices(t) : CommitE(t, RLoop([s0 EXCEPT !.l = l], fk))

\* The copy of a batch without the lock; with "efault" it may stop early.
\* r5: each claimed buffer is confirmed before its copy (pipe_copy_claimed()),
\* the copy stops at one whose confirm fails.
R_FCopy(t) ==
    /\ At(t, "r_fcopy") /\ Env("fault")
    /\ LET n == Len(L[t].snap)
           \* the claim keeps them in the ring (but CLAIM_DROP "fit" may end it)
           fce == {i \in 1..n : R5 /\ i <= Len(p.ring) /\ p.ring[i].ce}
           cmax == IF fce # {} THEN SetMin(fce) - 1 ELSE n
       IN \E c \in (IF Role[t].flt = "efault" THEN 0..cmax ELSE {cmax}) :
          L' = [L EXCEPT ![t].cpd = c]
    /\ Go(t, "r_frelock")
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* With HOLD_BYTES a read whose memory doesn't fault copies without the
\* lock too: if its claim has no buffer to confirm, that is no page fault
\* and no I/O but a step of its own.  Without the bound such a read gets
\* there only through a buffer to confirm, and the copies of the rest of
\* the call stay the environment's, as before.
RCopyTask(t) ==
    /\ HOLD_BYTES > 0 /\ Role[t].flt = "none"
    /\ \A i \in 1..Min(Len(L[t].snap), Len(p.ring)) : ~p.ring[i].cs
R_FCopyEnv(t) == ~RCopyTask(t) /\ R_FCopy(t)
R_FCopyTask(t) == RCopyTask(t) /\ R_FCopy(t)

R_FRelock(t) == At(t, "r_frelock") /\ CommitE(t, RFRelock(RndUp(S0(t))))

\* r6: ->release() without the pipe lock; it may sleep (lock_sock() of an
\* SMC socket) and, where page faults may take forever, never come back.
\* Then pipe_lock(), uninterruptibly.
R_Rel(t) == At(t, "r_rel") /\ Env("msleep") /\ Go(t, "r_rellock") /\ UNCHANGED <<L, p, q, ev, sg, h>>
R_RelLock(t) ==
    /\ At(t, "r_rellock")
    /\ \E fk \in FaultChoices(t) : CommitE(t, RRelock(S0(t), fk))
R_FRel(t) == At(t, "r_frel") /\ Env("msleep") /\ Go(t, "r_frellock") /\ UNCHANGED <<L, p, q, ev, sg, h>>
R_FRelLock(t) == At(t, "r_frellock") /\ CommitE(t, RFRelock(S0(t)))
D_Rel(t) == At(t, "d_rel") /\ Env("msleep") /\ Go(t, "d_rellock") /\ UNCHANGED <<L, p, q, ev, sg, h>>
D_RelLock(t) == At(t, "d_rellock") /\ CommitE(t, DRest(S0(t)))
\* The lock again after the break of HOLD_REL, pipe_lock().
D_HRelock(t) == At(t, "d_hrelock") /\ CommitE(t, DRest(S0(t)))

\* Before r5: the confirm of the buffer at the tail waits with the lock held.
RCCont(s) ==
    IF s.p.ring[1].ce THEN ROut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EIO" ELSE @])
    ELSE RLoop([s EXCEPT !.p.ring[1].cs = FALSE], -1)
R_Conf(t) == At(t, "r_conf") /\ Env("fault") /\ Go(t, "r_ccont") /\ UNCHANGED <<L, p, q, ev, sg, h>>
R_CCont(t) == At(t, "r_ccont") /\ CommitE(t, RCCont(S0(t)))
NbGrow(t) == LET want == IF VEC = "ring" THEN p.slots ELSE p.maxu
            IN IF R6 /\ L[t].nb < want THEN want ELSE L[t].nb
D_Conf(t) == At(t, "d_conf") /\ Env("fault") /\ Go(t, "d_ccont") /\ UNCHANGED <<L, p, q, ev, sg, h>>
D_CCont(t) == At(t, "d_ccont") /\ CommitE(t, DCCont(S0(t)))
\* r5: the first buffer of the batch confirmed after the unlock; a failure
\* ends the call (the relock unclaims), else the I/O.
D_Conf2(t) ==
    /\ At(t, "d_conf2") /\ Env("fault")
    /\ IF p.ring[1].ce
       THEN L' = [L EXCEPT ![t].io = 0, ![t].cff = TRUE, ![t].nb = NbGrow(t)] /\ Go(t, "d_relock")
       ELSE Go(t, "d_io") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* anon_pipe_read_loss_fault() (fs/pipe.c:717-744): the loss record with
\* page faults, without the lock; with "efault" the copy may fail.  Then
\* the lock, and the record counts unless someone else reported the loss
\* meanwhile.
R_LFault(t) ==
    /\ At(t, "r_lfault") /\ Env("fault")
    /\ \E ok \in (IF Role[t].flt = "efault" THEN BOOLEAN ELSE {TRUE}) :
          L' = [L EXCEPT ![t].werr = IF ok THEN "" ELSE "EFAULT"]
    /\ Go(t, "r_lrelock")
    /\ UNCHANGED <<p, q, ev, sg, h>>

R_LRelock(t) ==
    /\ At(t, "r_lrelock")
    /\ CommitE(t, RLRelock([S0(t) EXCEPT !.l.werr = ""], L[t].werr = ""))

R_Ret(t) ==
    /\ At(t, "r_ret")
    /\ LET l == L[t]
           eof == l.ret = 0 /\ l.err = ""
           go == IF l.kill THEN "fin"
                 ELSE IF l.err \in {"EIO", "ENOBUFS"} THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 ELSE IF l.err \in {"ERESTARTSYS", "EINTR"} THEN "r_lock"
                 ELSE IF eof /\ Role[t].ops = 0 THEN "fin"
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].ret = 0, ![t].err = "", ![t].flt = FALSE,
                            ![t].len = IF go = "r_lock" \/ go \in {"e_wait", "e_poll", "e_sig"}
                                       THEN Role[t].n ELSE 0]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- splice() out of the pipe -------------------------------------------
D_Begin(t) ==
    /\ At(t, "d_begin") /\ Env("begin")
    /\ IF (Role[t].ops = 0 \/ More(t)) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].nsp = 0,
                           ![t].op = IF Role[t].loop \/ Role[t].ops = 0 THEN @ ELSE @ + 1,
                           ![t].nwk = FALSE, ![t].err = "", ![t].retry = "d_lock", ![t].cff = FALSE,
                           \* r6: the vector, sized without the lock
                           ![t].nb = IF ~R6 THEN 0 ELSE IF VEC = "ring" THEN p.slots ELSE p.maxu]
            /\ Go(t, "d_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

D_Lock(t) ==
    /\ At(t, "d_lock")
    /\ \/ Killed(t, [L[t] EXCEPT !.err = "ERESTARTSYS"]) /\ Go(t, "d_ret")
       \/ CommitE(t, DNext([S0(t) EXCEPT !.l.rh = -1, !.l.rmax = -1]))

\* pipe_wait_readable(): wait_event_interruptible(), then pipe_lock().
D_Wait(t) ==
    /\ At(t, "d_wait")
    /\ Wait(t, "rd", FALSE, RdWaitOK(p, t),
            LineMark(p, t), "d_wrelock", "d_wrelock")

\* pipe_lock() after pipe_wait_readable(), not interruptible: the turn ends.
D_WRelock(t) ==
    /\ At(t, "d_wrelock")
    /\ LET et == EndTurn(p, t) IN CommitE(t, DHas([S0(t) EXCEPT !.p = et.p, !.now = et.W]))

\* ->write_iter(): takes some of what was claimed, or fails.  r6: then the
\* vector grows to ->max_usage as it is now, without the lock.
D_IO(t) ==
    /\ At(t, "d_io") /\ Env("io")
    /\ \E n \in 0..Len(Cat(L[t].snap)) : L' = [L EXCEPT ![t].io = n, ![t].nb = NbGrow(t)]
    /\ Go(t, "d_relock")
    /\ UNCHANGED <<p, q, ev, sg, h>>

D_Relock(t) == At(t, "d_relock") /\ CommitE(t, DRelock(RndUp(S0(t))))

D_Ret(t) ==
    /\ At(t, "d_ret")
    /\ LET l == L[t]
           eof == l.nsp = 0 /\ l.err = ""
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 \* ->write_iter() failed: the caller tries again
                 ELSE IF l.err \in {"ERESTARTSYS", "EIO", "EINTR"} THEN "d_lock"
                 ELSE IF eof /\ Role[t].ops = 0 THEN "fin"
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].nsp = 0, ![t].len = Role[t].n,
                            ![t].nwk = FALSE]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- the feed: splice() to /dev/null, vmsplice() to memory ------------
S_Begin(t) ==
    /\ At(t, "s_begin") /\ Env("begin")
    /\ IF (Role[t].ops = 0 \/ More(t)) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].nsp = 0, ![t].ret = 0, ![t].fr = 0,
                           ![t].op = IF Role[t].loop \/ Role[t].ops = 0 THEN @ ELSE @ + 1,
                           ![t].nwk = FALSE, ![t].err = "", ![t].retry = "s_lock"]
            /\ Go(t, "s_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* splice_from_pipe() and vmsplice_to_user() take the lock with
\* pipe_lock(), not killable.
S_Lock(t) == At(t, "s_lock") /\ CommitE(t, SNext([S0(t) EXCEPT !.l.rh = -1, !.l.rmax = -1]))

\* pipe_wait_readable(): wait_event_interruptible(), then pipe_lock() and the
\* end of the turn, and the loop of splice_from_pipe_next() goes on.
S_Wait(t) ==
    /\ At(t, "s_wait")
    /\ Wait(t, "rd", FALSE, RdWaitOK(p, t),
            LineMark(p, t), "s_wrelock", "s_wrelock")
S_WRelock(t) ==
    /\ At(t, "s_wrelock")
    /\ LET et == EndTurn(p, t) IN CommitE(t, SHas([S0(t) EXCEPT !.p = et.p, !.now = et.W]))

\* ->release() with the lock dropped; it may sleep (an SMC socket).
S_Rel(t) == At(t, "s_rel") /\ Env("msleep") /\ Go(t, "s_rellock") /\ UNCHANGED <<L, p, q, ev, sg, h>>
S_RelLock(t) == At(t, "s_rellock") /\ CommitE(t, SRelock(S0(t)))
S_HRelock(t) == At(t, "s_hrelock") /\ CommitE(t, SNext(S0(t)))

S_Ret(t) ==
    /\ At(t, "s_ret")
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 ELSE IF l.err = "EINTR" THEN "s_lock"
                 ELSE IF l.nsp = 0 /\ l.err = "" /\ Role[t].ops = 0 THEN "fin"
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].nsp = 0,
                            ![t].len = Role[t].n, ![t].nwk = FALSE, ![t].ret = 0]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- splice() into the pipe ---------------------------------------------
F_Begin(t) ==
    /\ At(t, "f_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].ret = 0,
                           ![t].err = "", ![t].retry = "f_lock"]
            /\ Go(t, "f_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

F_Lock(t) ==
    /\ At(t, "f_lock")
    /\ \/ Killed(t, [L[t] EXCEPT !.err = "ERESTARTSYS"]) /\ Go(t, "f_ret")
       \/ CommitE(t, FSpace(S0(t)))

\* pipe_wait_writable(): counted, wait_event_interruptible(), pipe_lock().
F_Wait(t) == At(t, "f_wait") /\ RoomWait(t, FALSE, "f_wrelock")
F_Wait2(t) == At(t, "f_wait2") /\ RoomWait2(t, "f_wait", "f_wrelock")

F_WRelock(t) ==
    /\ At(t, "f_wrelock")
    /\ CommitE(t, FSpace([S0(t) EXCEPT !.p.rw = @ - 1, !.l.cnt = FALSE]))

\* do_splice_read() into the private pipe, no lock: up to the reserved
\* slots, a unit a buffer; the source has Role[t].src units, then EOF.  A
\* file reads what it has, a socket may return less.
F_Read(t) ==
    /\ At(t, "f_read") /\ Env("src")
    /\ LET left == IF Role[t].loop THEN Role[t].n ELSE Role[t].src - L[t].sav
           cap == IF FIX_RESERVE THEN L[t].rsv ELSE Role[t].n
           most == Min(Min(L[t].len, cap), left)
       IN \E k \in (IF most = 0 THEN {0} ELSE IF Role[t].sock THEN 1..most ELSE {most}) :
          \E z \in (IF Role[t].zb /\ k + 1 <= cap THEN BOOLEAN ELSE {FALSE}),
             ce \in (IF Role[t].ce /\ k > 0 THEN BOOLEAN ELSE {FALSE}),
             cs \in (IF Role[t].cs /\ k > 0 THEN BOOLEAN ELSE {FALSE}) :
          L' = [L EXCEPT ![t].stg = (IF z THEN <<<<>>>> ELSE <<>>)
                                    \o [i \in 1..k |-> <<Unit(t, L[t].sav + i)>>],
                         ![t].cebuf = ce, ![t].csbuf = cs /\ ~ce,
                         ![t].sav = IF Role[t].loop THEN @ ELSE @ + k,
                         ![t].ret = k]
    /\ Go(t, "f_link")
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* The lock after the read isn't given up on.
F_Link(t) == At(t, "f_link") /\ CommitE(t, FLink(S0(t)))

F_Ret(t) ==
    /\ At(t, "f_ret")
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 ELSE IF l.err \in {"ERESTARTSYS", "EINTR"} THEN "f_lock"
                 \* a short count while the source has more: the pipe is full
                 ELSE IF l.ret > 0 /\ l.ret < l.len /\ Role[t].nb
                         /\ (Role[t].loop \/ l.sav < Role[t].src) THEN EdgePc(t)
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].ret = 0, ![t].retry = "f_lock"]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- vmsplice() to the pipe ---------------------------------------------
V_Begin(t) ==
    /\ At(t, "v_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill THEN
          LET u == Units(t, L[t].nx, Role[t].n)
          IN /\ L' = [L EXCEPT ![t].src = u, ![t].opu = u, ![t].nx = @ + Role[t].n,
                               ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].ret = 0, ![t].err = "",
                               ![t].retry = "v_lock"]
             /\ Go(t, "v_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

V_Lock(t) ==
    /\ At(t, "v_lock")
    /\ \/ Killed(t, [L[t] EXCEPT !.err = "ERESTARTSYS"]) /\ Go(t, "v_ret")
       \/ \E fast \in (IF B2 THEN BOOLEAN ELSE {FALSE}) : CommitE(t, VReserveF(S0(t), fast))

V_Wait(t) == At(t, "v_wait") /\ RoomWait(t, FALSE, "v_wrelock")
V_Wait2(t) == At(t, "v_wait2") /\ RoomWait2(t, "v_wait", "v_wrelock")

\* pipe_wait_writable(): pipe_lock(), the count goes, wait_for_space() again.
V_WRelock(t) ==
    /\ At(t, "v_wrelock")
    /\ \E fast \in (IF B2 THEN BOOLEAN ELSE {FALSE}) :
          CommitE(t, VReserveF([S0(t) EXCEPT !.p.rw = @ - 1, !.l.cnt = FALSE], fast))

\* vmsplice_get_pages() without the lock: up to the reserved pages; a page
\* that can't be had ends it early ("efault").
V_Get(t) ==
    /\ At(t, "v_get") /\ Env("fault")
    /\ LET pages == CeilDiv(Len(L[t].src), PG)
           cap == IF FIX_RESERVE THEN L[t].rsv ELSE L[t].vmax
           most == Min(pages, cap)
       IN \E k \in (IF Role[t].flt = "efault" THEN 0..most ELSE {most}) :
          L' = [L EXCEPT ![t].vp = [i \in 1..k |-> SubSeq(L[t].src, (i - 1) * PG + 1,
                                                          Min(i * PG, Len(L[t].src)))],
                         ![t].src = SubSeq(@, k * PG + 1, Len(@))]
    /\ Go(t, "v_link")
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* The relock after the pages, pipe_lock(): not given up on.
V_Link(t) == At(t, "v_link") /\ CommitE(t, VLink(S0(t)))

V_Ret(t) ==
    /\ At(t, "v_ret")
    /\ h' = [h EXCEPT !.bad = @ \cup WCheck(t)]
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.src # <<>> /\ Role[t].nb THEN EdgePc(t)
                 \* a short count or -EFAULT: the caller goes on with the rest
                 ELSE IF l.src # <<>> THEN "v_lock"
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].ret = 0, ![t].opu = l.src,
                            ![t].retry = "v_lock"]
    /\ UNCHANGED <<p, q, ev, sg>>

\* ---- tee() into the pipe ------------------------------------------------
T_Begin(t) ==
    /\ At(t, "t_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = IF HOLD_BUFS > 0 THEN Min(Role[t].n, HOLD_BUFS * PG)
                                      ELSE Role[t].n,
                           ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].ret = 0,
                           ![t].err = "", ![t].retry = "t_prep"]
            /\ Go(t, "t_prep")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* opipe_prep(): the look without the lock, pipe_is_full_lockless(), which
\* reads head and tail in one go.  Without FIX_SNAPSHOT they are two loads
\* and the look may come out either way: whatever it says, the loop of
\* link_pipe() looks again with both pipes locked.
T_Prep(t) ==
    /\ At(t, "t_prep")
    /\ IF FIX_SNAPSHOT THEN Go(t, IF ~Full(p) THEN "t_lock" ELSE "t_plock")
       ELSE \E full \in BOOLEAN : Go(t, IF full THEN "t_plock" ELSE "t_lock")
    /\ UNCHANGED <<L, p, q, ev, sg, h>>

T_PLock(t) ==
    /\ At(t, "t_plock")
    /\ \/ Killed(t, [L[t] EXCEPT !.err = "ERESTARTSYS"]) /\ Go(t, "t_ret")
       \/ CommitE(t, VSpace(S0(t), "t_lock", "t_wait", "t_ret", FIX_COUNT_TEE))

T_Wait(t) == At(t, "t_wait") /\ RoomWait(t, FALSE, "t_wrelock")
T_Wait2(t) == At(t, "t_wait2") /\ RoomWait2(t, "t_wait", "t_wrelock")

T_WRelock(t) ==
    /\ At(t, "t_wrelock")
    /\ CommitE(t, VSpace([S0(t) EXCEPT !.p.rw = @ - 1, !.l.cnt = FALSE],
                        "t_lock", "t_wait", "t_ret", FIX_COUNT_TEE))

\* pipe_double_lock_killable(), then the loop of link_pipe().
T_Lock(t) ==
    /\ At(t, "t_lock")
    /\ \/ /\ KILLABLE /\ L[t].kill
          /\ L' = [L EXCEPT ![t].err = "ERESTARTSYS", ![t].cnt = FALSE]
          /\ p' = [p EXCEPT !.rw = IF L[t].cnt THEN @ - 1 ELSE @]
          /\ Go(t, "t_ret")
          /\ UNCHANGED <<q, ev, sg, h>>
       \/ CommitE(t, TLink(S0(t)))

T_Ret(t) ==
    /\ At(t, "t_ret")
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 ELSE IF l.err \in {"ERESTARTSYS", "EINTR"} THEN "t_prep"
                 ELSE IF l.len > 0 /\ Role[t].nb THEN EdgePc(t)
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].ret = 0, ![t].retry = "t_prep"]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- F_SETPIPE_SZ -------------------------------------------------------
Z_Begin(t) ==
    /\ At(t, "z_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].err = "", ![t].retry = "z_lock"]
            /\ Go(t, "z_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

Z_Lock(t) ==
    /\ At(t, "z_lock")
    /\ \/ Killed(t, [L[t] EXCEPT !.err = "ERESTARTSYS",
                                 !.dnext = IF Owns(p, t) THEN "z_ret" ELSE @])
          /\ Go(t, IF Owns(p, t) THEN "tdrop" ELSE "z_ret")
       \/ LET et == EndTurn(p, t)
          IN CommitE(t, ZShrink([S0(t) EXCEPT !.p = et.p, !.now = et.W]))

\* pipe_wait_unclaimed(): -ERESTARTNOINTR for a signal, the call restarts.
\* With CLAIM_TURN the turn is dropped first (z_intr).
Z_WCl(t) ==
    /\ At(t, "z_wcl")
    /\ Wait(t, "rd", FALSE, LineOK(p, t) \/ TurnFree(p), LineLook(p, t), "z_lock",
            IF CLAIM_TURN = "none" THEN "z_ret" ELSE "z_intr")

Z_Intr(t) ==
    /\ At(t, "z_intr")
    /\ LET nxt == IF L[t].kill THEN "z_ret" ELSE "z_lock"
           own == Owns(p, t)
       IN /\ L' = [L EXCEPT ![t].err = IF L[t].kill THEN "ERESTARTSYS" ELSE "",
                            ![t].sig = FALSE, ![t].dnext = IF own THEN nxt ELSE @,
                            ![t].tw = FALSE, ![t].te = FALSE]
          /\ Go(t, IF own THEN "tdrop" ELSE nxt)
          /\ p' = Leave(p, t)
    /\ UNCHANGED <<q, ev, sg, h>>

\* pipe_wait_unreserved()
Z_WRs(t) ==
    /\ At(t, "z_wrs")
    /\ Wait(t, "wr", FALSE, ~p.rsvw, p, "z_lock", "z_ret")

Z_Ret(t) ==
    /\ At(t, "z_ret")
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EBUSY" /\ Role[t].nb THEN EdgePc(t)
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].retry = "z_lock",
                            ![t].zr = FALSE]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* r6: the ring allocated without the lock (pipe_alloc_ring()), then the
\* lock again, killably (Z_Lock).  An allocation that fails is -ENOMEM.
Z_Alloc(t) ==
    /\ At(t, "z_alloc")
    /\ \E ok \in (IF Role[t].nm THEN BOOLEAN ELSE {TRUE}) :
          IF ok THEN L' = [L EXCEPT ![t].zr = TRUE] /\ Go(t, "z_lock")
          ELSE L' = [L EXCEPT ![t].err = "ENOMEM"] /\ Go(t, "z_ret")
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- waiting without blocking: epoll, poll() and SIGIO -------------------
\* epoll_wait() returns the item: ep_item_poll() runs pipe_poll() again.
E_Wait(t) ==
    /\ At(t, "e_wait") /\ ev[t]
    /\ ev' = [ev EXCEPT ![t] = FALSE]
    /\ IF ReadEnd(t) /\ Role[t].pt
       \* pipe_poll() of a reader whose role has pt: head and tail first, the
       \* claim and the writers in a step of their own (E_RPoll)
       THEN L' = [L EXCEPT ![t].tu = IF Empty(p) THEN 0 ELSE 1] /\ Go(t, "e_rpoll")
            /\ UNCHANGED <<p, q, sg, h>>
       \* iou: io_uring's oneshot poll arm issues the read again on every
       \* wakeup, whatever vfs_poll() says (IOU_POLL_REISSUE)
       ELSE /\ IF PollOK(t, p) \/ Role[t].iou THEN Go(t, L[t].retry) /\ UNCHANGED p
               ELSE IF ReadEnd(t) THEN Go(t, "e_wait") /\ p' = PollMark(p, t)
               ELSE Go(t, "e_mark") /\ UNCHANGED p
            /\ UNCHANGED <<L, q, sg, h>>

\* The rest of pipe_poll(): with the head and tail it read, pipe_claimed()
\* (which leaves the mark) for a pipe that wasn't empty, then the writers.
E_RPoll(t) ==
    /\ At(t, "e_rpoll")
    /\ LET empty == L[t].tu = 0
           look == ~(R6 /\ EMPTY_EOF /\ empty)
           ok == IF look /\ ClaimedFor(p, t) THEN FALSE ELSE IF empty THEN p.writers = 0 ELSE TRUE
       IN /\ p' = IF look THEN MarkFor(p, t) ELSE p
          /\ Go(t, IF ok THEN L[t].retry ELSE "e_wait")
    /\ L' = [L EXCEPT ![t].tu = -1]
    /\ UNCHANGED <<q, ev, sg, h>>

\* pipe_poll_room(): leave the marks, then the race breaker's second look.
\* With Torn the second look is the two loads of pipe_is_full_lockless(),
\* in the order of RoomWait(): the first one here, the second one in
\* PollLook2().  The first look stays one step: whatever it gets wrong ends
\* in the second look or in a retry.
PollLook1(t, pp, okpc, nopc, tornpc) ==
    IF ~FIX_POLL_RECHECK THEN Go(t, nopc) /\ UNCHANGED L
    ELSE IF ~Torn THEN Go(t, IF PollOK(t, pp) THEN okpc ELSE nopc) /\ UNCHANGED L
    ELSE /\ \E which \in LoadOrder :
               L' = [L EXCEPT ![t].tu = IF which = "u" THEN Len(pp.ring) ELSE -1,
                              ![t].tm = IF which = "m" THEN pp.maxu ELSE -1]
         /\ Go(t, tornpc)

PollLook2(t, okpc, nopc) ==
    LET u == IF L[t].tu >= 0 THEN L[t].tu ELSE Len(p.ring)
        m == IF L[t].tm >= 0 THEN L[t].tm ELSE p.maxu
    IN /\ Go(t, IF u < m \/ p.readers = 0 THEN okpc ELSE nopc)
       /\ L' = [L EXCEPT ![t].tu = -1, ![t].tm = -1]

E_Mark(t) ==
    /\ At(t, "e_mark")
    /\ p' = SetNospace(p)
    /\ PollLook1(t, SetNospace(p), L[t].retry, "e_wait", "e_mark2")
    /\ UNCHANGED <<q, ev, sg, h>>

E_Mark2(t) ==
    /\ At(t, "e_mark2")
    /\ PollLook2(t, L[t].retry, "e_wait")
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* poll(): poll_wait() puts the entry on the queue, then pipe_poll().
E_Poll(t) ==
    /\ At(t, "e_poll")
    /\ q' = [q EXCEPT ![Side(t)].pl = @ \cup {t}]
    /\ IF PollOK(t, p) THEN Go(t, "e_pdone") /\ UNCHANGED p
       ELSE IF ReadEnd(t) THEN Go(t, "e_psleep") /\ p' = PollMark(p, t)
       ELSE Go(t, "e_pmark") /\ UNCHANGED p
    /\ UNCHANGED <<L, ev, sg, h>>

E_PMark(t) ==
    /\ At(t, "e_pmark")
    /\ p' = SetNospace(p)
    /\ PollLook1(t, SetNospace(p), "e_pdone", "e_psleep", "e_pmark2")
    /\ UNCHANGED <<q, ev, sg, h>>

E_PMark2(t) ==
    /\ At(t, "e_pmark2")
    /\ PollLook2(t, "e_pdone", "e_psleep")
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* Asleep in poll() until a wakeup hits the entry, then pipe_poll() again.
E_PSleep(t) ==
    /\ At(t, "e_psleep") /\ ev[t]
    /\ ev' = [ev EXCEPT ![t] = FALSE]
    /\ Go(t, "e_poll")
    /\ UNCHANGED <<L, p, q, sg, h>>

\* poll() returns: the entry goes.
E_PDone(t) ==
    /\ At(t, "e_pdone")
    /\ q' = [q EXCEPT ![Side(t)].pl = @ \ {t}]
    /\ ev' = [ev EXCEPT ![t] = FALSE]
    /\ Go(t, L[t].retry)
    /\ UNCHANGED <<L, p, sg, h>>

\* SIGIO: the handler runs, the call is retried.
E_Sig(t) ==
    /\ At(t, "e_sig") /\ sg[t]
    /\ sg' = [sg EXCEPT ![t] = FALSE]
    /\ Go(t, L[t].retry)
    /\ UNCHANGED <<L, p, q, ev, h>>

(***************************************************************************)
(* The specification.                                                      *)
(***************************************************************************)
\* The steps of t that only t's progress decides.
\* /dev/fuse takes buffers out of the pipe, see XTake().
X_Begin(t) ==
    /\ At(t, "x_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].err = "",
                           ![t].retry = "x_lock",
                           \* r6: the array, for what the pipe holds now, without the lock
                           ![t].xa = IF R6 THEN Len(p.ring) ELSE 0]
            /\ Go(t, "x_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

X_Ret(t) ==
    /\ At(t, "x_ret")
    /\ LET go == IF L[t].kill THEN "fin"
                 ELSE IF L[t].err = "EAGAIN" THEN EdgePc(t)
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].ret = 0,
                            ![t].retry = "x_lock"]
    /\ UNCHANGED <<p, q, ev, sg, h>>

X_Lock(t) ==
    /\ At(t, "x_lock")
    /\ LET et == EndTurn(p, t) IN CommitE(t, XTake([S0(t) EXCEPT !.p = et.p, !.now = et.W]))

\* r6: a bigger array without the lock, then the lock again (XTake()).
X_Alloc(t) == At(t, "x_alloc") /\ Go(t, "x_lock") /\ UNCHANGED <<L, p, q, ev, sg, h>>

\* pipe_wait_unclaimed(): -ERESTARTNOINTR for a signal.  With CLAIM_TURN
\* the turn is dropped first (x_intr).
X_WCl(t) ==
    /\ At(t, "x_wcl")
    /\ Wait(t, "rd", FALSE, LineOK(p, t) \/ TurnFree(p), LineLook(p, t), "x_lock",
            IF CLAIM_TURN = "none" THEN "x_ret" ELSE "x_intr")

X_Intr(t) ==
    /\ At(t, "x_intr")
    /\ LET nxt == IF L[t].kill THEN "x_ret" ELSE "x_lock"
           own == Owns(p, t)
       IN /\ L' = [L EXCEPT ![t].sig = FALSE, ![t].dnext = IF own THEN nxt ELSE @,
                            ![t].tw = FALSE, ![t].te = FALSE]
          /\ Go(t, IF own THEN "tdrop" ELSE nxt)
          /\ p' = Leave(p, t)
    /\ UNCHANGED <<q, ev, sg, h>>

\* pipe_drop_turn(): a task whose turn it is leaves without the lock:
\* pipe_lock() uninterruptibly, end the turn, unlock, go on to dnext.
\* FIFO_TURN "site": then the first in line gets the tail ("unlock": the
\* unlock does that).
T_Drop(t) ==
    /\ At(t, "tdrop")
    /\ LET et == EndTurn(p, t)
           gr == IF FIFO_TURN = "site" THEN Grant(et.p, "g2") ELSE [p |-> et.p, W |-> {}]
       IN CommitE(t, Unlock([S0(t) EXCEPT !.p = gr.p, !.now = et.W \cup gr.W], {}, L[t].dnext))

\* F_GETPIPE_SZ and FIONREAD, see QLook().
Q_Begin(t) ==
    /\ At(t, "q_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].err = "",
                           ![t].retry = "q_lock"]
            /\ Go(t, "q_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

Q_Ret(t) ==
    /\ At(t, "q_ret")
    /\ Go(t, NextOp(t))
    /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].ret = 0]
    /\ UNCHANGED <<p, q, ev, sg, h>>

Q_Lock(t) == At(t, "q_lock") /\ CommitE(t, QLook(S0(t), p.maxu + p.rsv))

\* open() of a FIFO, see OOpen().
O_Begin(t) ==
    /\ At(t, "o_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].err = ""]
            /\ Go(t, "o_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

O_Wait(t) == At(t, "o_wait") /\ Wait(t, "rd", FALSE, PartnerCnt(t) # L[t].nsp, p, "o_relock", "o_intr")

O_Ret(t) ==
    /\ At(t, "o_ret")
    /\ Go(t, IF L[t].kill THEN "fin" ELSE NextOp(t))
    /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = ""]
    /\ UNCHANGED <<p, q, ev, sg, h>>

O_Lock(t) == At(t, "o_lock") /\ CommitE(t, OOpen(S0(t)))
O_Relock(t) == At(t, "o_relock") /\ CommitE(t, Unlock(S0(t), {}, "o_ret"))

\* A watch queue posts notifications, see YPost().
Y_Begin(t) ==
    /\ At(t, "y_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].err = ""]
            /\ Go(t, "y_post")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

Y_Ret(t) ==
    /\ At(t, "y_ret")
    /\ Go(t, IF L[t].kill THEN "fin" ELSE NextOp(t))
    /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].ret = 0]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* The spinlock of rd_wait, not the pipe lock: nobody waits for the mutex.
Y_Post(t) == At(t, "y_post") /\ CommitE(t, YPost(S0(t)))

TaskStep(t) ==
    \/ Post(t) \/ Fin(t) \/ Die(t)
    \/ W_Lock(t) \/ W_Wait(t) \/ W_Wait2(t) \/ W_Relock(t) \/ W_FLock(t) \/ W_Ret(t)
    \/ R_Lock(t) \/ R_Wait(t) \/ R_Intr(t) \/ R_Relock(t) \/ R_FRelock(t) \/ R_Ret(t)
    \/ D_Lock(t) \/ D_Wait(t) \/ D_WRelock(t) \/ D_Relock(t) \/ D_Ret(t)
    \/ S_Lock(t) \/ S_Wait(t) \/ S_WRelock(t) \/ S_RelLock(t) \/ S_HRelock(t) \/ S_Ret(t)
    \/ F_Lock(t) \/ F_Wait(t) \/ F_Wait2(t) \/ F_WRelock(t) \/ F_Link(t) \/ F_Ret(t)
    \/ V_Lock(t) \/ V_Wait(t) \/ V_Wait2(t) \/ V_WRelock(t) \/ V_Link(t) \/ V_Ret(t)
    \/ T_Prep(t) \/ T_PLock(t) \/ T_Wait(t) \/ T_Wait2(t) \/ T_WRelock(t) \/ T_Lock(t)
    \/ T_Ret(t)
    \/ Z_Lock(t) \/ Z_WCl(t) \/ Z_WRs(t) \/ Z_Ret(t)
    \/ X_Lock(t) \/ X_WCl(t) \/ X_Ret(t)
    \/ Q_Lock(t) \/ Q_Ret(t)
    \/ O_Lock(t) \/ O_Wait(t) \/ O_Relock(t) \/ OIntr(t) \/ O_Ret(t)
    \/ Y_Post(t) \/ Y_Ret(t) \/ R_LRelock(t) \/ T_Drop(t) \/ Z_Intr(t) \/ X_Intr(t)
    \/ E_Wait(t) \/ E_Mark(t) \/ E_Mark2(t) \/ E_Poll(t) \/ E_PMark(t) \/ E_PMark2(t)
    \/ E_PSleep(t)
    \/ E_PDone(t) \/ E_Sig(t)
    \/ KTask(t, CommitE, TRUE, KILLABLE)
    \/ R_CCont(t) \/ D_CCont(t)
    \/ W_FCopyTask(t) \/ R_FCopyTask(t) \/ R_RelLock(t) \/ R_FRelLock(t) \/ D_RelLock(t) \/ D_HRelock(t) \/ Z_Alloc(t)
    \/ X_Alloc(t)
    \/ E_RPoll(t)

\* Steps decided by the environment, by kind.
EnvStep(t, kind) ==
    CASE kind = "begin" -> W_Begin(t) \/ R_Begin(t) \/ D_Begin(t) \/ F_Begin(t)
                           \/ V_Begin(t) \/ T_Begin(t) \/ Z_Begin(t) \/ X_Begin(t) \/ Q_Begin(t) \/ O_Begin(t) \/ Y_Begin(t) \/ K_Begin(t)
                           \/ S_Begin(t)
      [] kind = "fault" -> W_FCopyEnv(t) \/ R_FCopyEnv(t) \/ V_Get(t) \/ R_LFault(t) \/ R_Conf(t)
                           \/ D_Conf(t) \/ D_Conf2(t)
      [] kind = "io"    -> D_IO(t)
      [] kind = "src"   -> F_Read(t)
      [] kind = "kill"  -> Kill(t)
      [] kind = "sig"   -> SigEnv(t)
      [] kind = "msleep" -> MSleepEnd(t) \/ R_Rel(t) \/ R_FRel(t) \/ D_Rel(t) \/ S_Rel(t)

EnvKinds == {"begin", "fault", "io", "src", "kill", "sig", "msleep"}

Finished == /\ \A t \in Tasks : pc[t] = "done"
            /\ UNCHANGED vars

(***************************************************************************)
(* Fairness.  Every step of a task is weakly fair but the environment's of *)
(* the kinds in Unfair: a page fault, the I/O of a splice and the start of *)
(* a call may take forever.                                                *)
(*                                                                         *)
(* WF_vars(TaskStep(t)) would make TLC evaluate ENABLED TaskStep(t) in     *)
(* every state, and TLC doesn't cache the arguments of operators while it  *)
(* does that, which makes the locked steps cost exponentially more.  So    *)
(* the same condition is written out: CanStep(t) is exactly when a step of *)
(* t is enabled, which the actions make easy to read off, and t takes      *)
(* infinitely many steps iff tog[t] flips infinitely often.  A task can't  *)
(* take infinitely many environment steps without steps of its own in      *)
(* between, so that is infinitely many steps of its own.  An environment   *)
(* step is enabled exactly while the task is at its pc and takes it away   *)
(* from there, so its weak fairness is []<>~CanEnv(t, k).                  *)
(***************************************************************************)
AlwaysPcs == {"post", "w_lock", "w_wait2", "w_relock", "w_flock", "w_ret",
              "r_lock", "r_intr", "r_relock", "r_frelock", "r_ret",
              "d_lock", "d_wrelock", "d_relock", "d_ret",
              "f_lock", "f_wait2", "f_wrelock", "f_link", "f_ret",
              "v_lock", "v_wait2", "v_wrelock", "v_link", "v_ret",
              "t_prep", "t_plock", "t_wait2", "t_wrelock", "t_lock", "t_ret",
              "z_lock", "z_ret", "e_mark", "e_mark2", "e_poll", "e_pmark", "e_pmark2",
              "e_pdone", "x_ret", "x_lock", "q_ret", "q_lock", "o_ret", "o_intr", "o_lock", "o_relock", "y_post", "y_ret",
              "r_lrelock", "tdrop", "z_intr", "x_intr", "k_prep", "k_intr", "k_ret", "k_ilock", "k_lock", "r_ccont", "d_ccont",
              "r_rellock", "r_frellock", "d_rellock", "d_hrelock", "z_alloc", "x_alloc", "e_rpoll",
              "s_lock", "s_wrelock", "s_rellock", "s_hrelock", "s_ret"}
WaitPcs == {"w_wait", "f_wait", "v_wait", "t_wait", "r_wait", "d_wait", "z_wcl", "z_wrs", "x_wcl", "o_wait", "k_iwait", "k_cwait", "s_wait"}
BeginPcs == {"w_begin", "r_begin", "d_begin", "f_begin", "v_begin", "t_begin", "z_begin", "x_begin", "q_begin", "o_begin", "y_begin", "k_begin", "s_begin"}
\* FIFO_TURN: a queued task is in its call and queued once, and not the
\* one whose turn it is.
TurnQueued ==
    /\ Len(p.tq) = Cardinality(Range(p.tq))
    /\ \A u \in Range(p.tq) : ~Owns(p, u) /\ pc[u] \notin BeginPcs \cup RetPcs \cup {"fin", "done"}

CanStep0(t) ==
    \/ pc[t] \in AlwaysPcs
    \/ pc[t] = "w_fcopy" /\ Role[t].flt = "none"
    \/ pc[t] = "r_fcopy" /\ RCopyTask(t)
    \/ pc[t] \in WaitPcs /\ ~Asleep(t)
    \/ pc[t] \in {"e_wait", "e_psleep"} /\ ev[t]
    \/ pc[t] = "e_sig" /\ sg[t]
    \/ pc[t] = "fin" /\ (Role[t].aw => (Empty(p) \/ p.readers = 0 \/ L[t].kill))
    \/ pc[t] \in DiePcs /\ L[t].kill

\* With LOCK_FIFO a task at a lock step waits for the ones before it.
CanStep(t) == CanStep0(t) /\ FirstAt(t, LockPcs) /\ (pc[t] \in LockPcs => LockFree(t))

CanEnv(t, k) ==
    CASE k = "begin" -> pc[t] \in BeginPcs
      [] k = "fault" -> \/ pc[t] \in {"v_get", "r_lfault", "r_conf", "d_conf", "d_conf2"}
                        \/ pc[t] = "r_fcopy" /\ ~RCopyTask(t)
                        \/ pc[t] = "w_fcopy" /\ Role[t].flt # "none"
      [] k = "io"    -> pc[t] = "d_io"
      [] k = "src"   -> pc[t] = "f_read"
      [] k = "sig"   -> CanSig(t)
      [] k = "msleep" -> pc[t] \in {"hs", "r_rel", "r_frel", "d_rel", "s_rel"}
      [] k = "kill"  -> Role[t].kill /\ ~L[t].kill /\ pc[t] # "done"

\* CanStep() and CanEnv() say when the actions are enabled: checked in the
\* safety configurations against what TLC computes.
CanStepOK == \A t \in Tasks : CanStep(t) <=> ENABLED (FirstAt(t, LockPcs) /\ (pc[t] \in LockPcs => LockFree(t)) /\ TaskStep(t))
CanEnvOK == \A t \in Tasks, k \in EnvKinds : CanEnv(t, k) <=> ENABLED EnvStep(t, k)

\* The same check split by the kind of step, by where the task is: the
\* waits (the sleeps on rd_wait and wr_wait, the in-line waits among them,
\* and the waits of epoll, poll and SIGIO), the steps that take the pipe
\* lock, post, the release and the steps that leave a wait or a line, and
\* everything else.  KindOf(t) is always one of StepKinds, so TaskStep(t)
\* is exactly \E k \in StepKinds : TaskStepK(t, k) and CanStep(t) exactly
\* \E k \in StepKinds : CanStepK(t, k), and the five checks together are
\* CanStepOK.  ENABLED of the locked steps is the costly part.
StepKinds == {"wait", "lock", "post", "leave", "rest"}
LeavePcs == {"fin", "r_intr", "z_intr", "x_intr", "k_intr", "o_intr"}
KindOf(t) == IF pc[t] \in WaitPcs \cup {"e_wait", "e_psleep", "e_sig"} THEN "wait"
             ELSE IF pc[t] \in LockPcs THEN "lock"
             ELSE IF pc[t] = "post" THEN "post"
             ELSE IF pc[t] \in LeavePcs THEN "leave"
             ELSE "rest"
TaskStepK(t, k) == KindOf(t) = k /\ TaskStep(t)
CanStepK(t, k) == KindOf(t) = k /\ CanStep(t)
CanStepOKK(k) ==
    \A t \in Tasks : CanStepK(t, k) <=> ENABLED (FirstAt(t, LockPcs) /\ (pc[t] \in LockPcs => LockFree(t))
                                               /\ TaskStepK(t, k))
CanStepOKWait == CanStepOKK("wait")
CanStepOKLock == CanStepOKK("lock")
CanStepOKPost == CanStepOKK("post")
CanStepOKLeave == CanStepOKK("leave")
CanStepOKRest == CanStepOKK("rest")

\* The properties the spinlock design of kernel/pipe/spinlock adds, for the
\* comparison.  The steps that take the pipe lock: every action whose step
\* is Commit().


\* No locked step touches user memory: a write's units leave its iov only in
\* copies without the lock, and units reach a reader only in the steps that
\* take out what it claimed and copied without the lock.  The series copies
\* with page faults disabled and the lock held first.
EveryCopyUnlocked ==
    [][\A t \in Tasks :
         pc[t] \in LockPcs /\ pc'[t] # pc[t] =>
            /\ Len(L'[t].src) >= Len(L[t].src)
            /\ (pc[t] \notin {"r_frelock", "d_relock"} => h'.con = h.con)]_vars

(***************************************************************************)
(* Witnesses: each says that something never happens and has to fail, so *)
(* that the passing configurations are known to reach it.                  *)
(***************************************************************************)
\* Whoever has a snapshot of claimed buffers owns the claim: nobody ended
\* it or took it over meanwhile.
ClaimOwned == \A t \in Tasks : L[t].snap # <<>> => p.cown = t
NeverWriteFault == \A t \in Tasks : pc[t] # "w_fcopy"
\* r6: a write that fits drops the pipe lock with a part of it in the pipe
\* and the rest still to add.
NeverWriteTorn ==
    \A t \in Tasks :
        ~((pc[t] \in {"w_fcopy", "w_flock"} \/ (pc[t] = "post" /\ L[t].after = "w_fcopy"))
          /\ L[t].ret > 0 /\ ~L[t].split)
NeverMergeRevert == \A t \in Tasks : ~L[t].mrev
NeverVmsGet == \A t \in Tasks : ~(pc[t] = "v_get" /\ L[t].rsv > 0)
\* A writer sleeps for room while another one's fault holds the room it
\* reserved: the room isn't there for the sleeper until that copy is done.
NeverWaitsBehindFault ==
    ~\E t1, t2 \in Tasks : /\ pc[t1] \in {"w_fcopy", "w_flock"} /\ L[t1].rsv > 0
                           /\ Asleep(t2) /\ pc[t2] = "w_wait"
NeverBatch == \A t \in Tasks : pc[t] # "r_fcopy"
\* Row 31: the copy of the loss record faults without the lock; someone
\* else reported the loss meanwhile; a claimed notification gets the mark.
NeverLossFault == \A t \in Tasks : pc[t] # "r_lfault"
NeverLossTaken == \A t \in Tasks : ~(pc[t] = "r_lrelock" /\ ~p.nl /\ L[t].werr = "")
NeverLossClaimed == ~(p.clm > 0 /\ p.ring # <<>> /\ p.ring[1].ls)
NeverDrainIO == \A t \in Tasks : pc[t] # "d_io"
NeverStaged == \A t \in Tasks : pc[t] # "f_read"
NeverDone == ~\A t \in Tasks : pc[t] = "done"
NeverClaimTurnsAway == ~(p.clm > 0 /\ p.cw)
NeverNospace == ~p.nsp
NeverCounted == p.rw = 0
NeverSlotLeft == \A t \in Tasks : ~(pc[t] = "f_read" /\ p.rw > 0 /\ Room(p) > 0)
NeverSleepsForRoom == \A t \in Tasks : ~(Asleep(t) /\ pc[t] = "w_wait")
NeverSleepsForData == \A t \in Tasks : ~(Asleep(t) /\ pc[t] = "r_wait")
NeverEdgeWait == \A t \in Tasks : pc[t] \notin {"e_wait", "e_psleep", "e_sig"}
NeverPollTorn == \A t \in Tasks : pc[t] \notin {"e_mark2", "e_pmark2"}
NeverShrinkWaits == \A t \in Tasks : pc[t] \notin {"z_wcl", "z_wrs"}
NeverMergedIntoClaim == ~(p.clm > 0 /\ p.clm = Len(p.ring) /\ Track
                          /\ Len(p.ring[p.clm].d) > Len(L[p.cown].snap[p.clm]))


\* A state in which no task can take a step: every task is done or waits
\* for good.  Report prints the projection there (OBS); the diff collects it.
Terminal == \A t \in Tasks : ~CanStep(t) /\ \A k \in EnvKinds : ~CanEnv(t, k)
Report == /\ OBS /\ Terminal
          /\ PrintT(<<"OUTCOME", obs, [t \in Tasks |-> pc[t]]>>)
          /\ UNCHANGED vars

Next == \/ \E t \in Tasks :
            /\ FirstAt(t, LockPcs)
            /\ pc[t] \in LockPcs => LockFree(t)
            /\ TaskStep(t) \/ \E k \in EnvKinds : EnvStep(t, k)
            /\ tog' = [tog EXCEPT ![t] = IF Parity THEN 1 - @ ELSE @]
            /\ mq' = MqNext(t, LockPcs)
            /\ obs' = ObsNext(t)
        \/ Finished
        \/ Report

Spec == Init /\ [][Next]_vars

Fairness ==
    \A t \in Tasks :
        /\ []<>(~CanStep(t)) \/ ([]<>(tog[t] = 0) /\ []<>(tog[t] = 1))
        /\ \A k \in FairEnv(t, EnvKinds) : []<>(~CanEnv(t, k))

LiveSpec == Spec /\ Fairness

\* Every step of a task strongly fair: a task that can take the lock
\* infinitely often takes it (kernel/pipe/mainline's LiveSpecSF).
SFairness ==
    \A t \in Tasks :
        /\ <>[](~CanStep(t)) \/ ([]<>(tog[t] = 0) /\ []<>(tog[t] = 1))
        /\ \A k \in FairEnv(t, EnvKinds) : []<>(~CanEnv(t, k))
LiveSpecSF == Spec /\ SFairness

=============================================================================
