------------------------------ MODULE PipeSpin ------------------------------
(***************************************************************************)
(* The pipe with a spinlock as the pipe lock: a design on top of           *)
(* work.pipe.mutex.legible a5847e22f0ed.  The pipe lock is the spinlock of *)
(* rd_wait, and nothing under it sleeps or touches user memory.            *)
(*                                                                         *)
(* - read() claims the buffers at the tail every time (R1), copies them    *)
(*   without the lock and without page faults (R2), and if a copy needs a  *)
(*   fault, takes out what was copied and tells the writers before it      *)
(*   takes the fault (R2a); after the fault the rest is copied as the      *)
(*   fault path of a5847e22f0ed does (R2b), and what was copied is taken   *)
(*   out in one go (R3).                                                   *)
(* - write() reserves its room every time (W1), copies into pages of its  *)
(*   own without the lock (W2) and links them in one go (W3).  A write     *)
(*   smaller than a page may instead be copied to the stack first and go   *)
(*   in in one hold (SMALL_ONE_HOLD).                                      *)
(* - An O_NONBLOCK read that finds the tail claimed gets -EAGAIN, waits    *)
(*   for the claim, or spins while the owner copies without faults         *)
(*   (NB_CLAIMED).                                                         *)
(* - splice(), vmsplice(), tee() and F_SETPIPE_SZ as at a5847e22f0ed.      *)
(* - Taking the lock can't fail: no killable lock waits.                   *)
(*                                                                         *)
(* Every locked section is one step, which with a spinlock is literal.     *)
(* README.md maps the actions to the design and the code.                  *)
(***************************************************************************)
EXTENDS Naturals, Integers, Sequences, FiniteSets, TLC

CONSTANTS
    Tasks,          \* the tasks
    Role,           \* Role[t]: what task t does, see RoleOK
    PG,             \* units of data in a page
    Slots0,         \* the slots of the ring the pipe starts with
    Track,          \* units carry who made them and the history is kept
    Unfair,         \* the kinds of environment steps that may never
                    \* happen: "begin", "fault", "io", "src", "kill"
    Torn,           \* pipe_writable()'s loads of ->head_tail and
                    \* ->max_usage are steps of their own, in either order
    Parity,         \* keep tog, which the fairness of LiveSpec needs
    \* The switches.  TRUE is the design, see README.md.
    FIX_RESERVE,        \* splice() and vmsplice() reserve room before they
                        \* fill without the lock
    FIX_WRITE_RESERVE,  \* a write that faults reserves the room of what it
                        \* copies without the lock
    FIX_MERGE_ROOM,     \* the merge bytes of that write get a slot of their
                        \* own only if one is left over for its pages
    FIX_RESIZE_RSV,     \* a resize keeps the reserved slots
    FIX_CLAIM,          \* consumers claim the tail before they unlock
    FIX_CLAIM_EOF,      \* no EOF while the tail is claimed
    FIX_CLAIM_MARK,     \* those a claim turns away leave a mark, the end
                        \* of the claim wakes them
    FIX_NOSPACE,        \* those told "no room" who don't sleep leave a mark
    FIX_POLL_RECHECK,   \* the race breaker: poll() looks again after its mark
    FIX_SHORT_MARK,     \* a short count for lack of room leaves the mark
    FIX_SLOT,           \* a reservation leaves a slot per task that waits
    FIX_COUNT_TEE,      \* tee() counts from opipe_prep() to the two locks
    FIX_PAY,            \* owed wakeups are paid before a fault drops the lock
    FIX_PASS_ON,        \* an exclusive wakeup that isn't used is passed on
    FIX_WAS_EMPTY,      \* was_empty is looked at anew after every relock
    FIX_ROOM_CHECK,     \* the end of a reservation tells if the pipe has
                        \* room, not if slots were left over
    FIX_UNRESERVE_WAKE, \* giving back a reservation wakes a waiting resize
    FIX_SNAPSHOT,       \* opipe_prep() reads head and tail in one go
    FIX_NOFAULT_FIRST,  \* a read copies its batch without page faults first
                        \* and takes out what it copied before a fault
    FIX_MAX_FIRST,      \* pipe_writable() and poll()'s second look load
                        \* ->max_usage, then ->head_tail, smp_rmb() between
                        \* (pipe_is_full_lockless())
    \* Choices of the design that change behaviour.
    NB_CLAIMED,     \* an O_NONBLOCK read that finds the tail claimed:
                    \* "eagain" (-EAGAIN, as at a5847e22f0ed), "wait" (sleeps
                    \* until the claim ends) or "spin" (waits while the owner
                    \* copies without faults, -EAGAIN once it may block)
    SMALL_ONE_HOLD  \* a write smaller than a page is copied to the stack
                    \* before the lock and goes in in one hold

VARIABLES
    pc,     \* pc[t]: where task t is
    L,      \* L[t]: the locals of task t
    p,      \* the pipe
    q,      \* the wait queues rd_wait and wr_wait
    ev,     \* ev[t]: a wakeup hit the poll or epoll entry of t
    sg,     \* sg[t]: SIGIO was sent to t
    h,      \* history: units added, units taken, failed checks
    tog     \* tog[t] flips with every step of t, see Fairness

vars == <<pc, L, p, q, ev, sg, h, tog>>

NoTask == "-"
Min(a, b) == IF a < b THEN a ELSE b
Range(s) == {s[i] : i \in DOMAIN s}
CeilDiv(a, b) == (a + b - 1) \div b
PIPE_DEF_BUFFERS == 16

RECURSIVE Cat(_)
Cat(ss) == IF ss = <<>> THEN <<>> ELSE Head(ss) \o Cat(Tail(ss))

(***************************************************************************)
(* What a task does.                                                       *)
(*   k     "w" write(), "r" read(), "d" splice() out of the pipe,          *)
(*         "f" splice() into the pipe, "v" vmsplice(), "t" tee() into the *)
(*         pipe, "z" F_SETPIPE_SZ                                          *)
(*   n     units per call; for "z" the slots to resize to                  *)
(*   ops   calls; 0 for "r" and "d": until EOF; for every kind with loop   *)
(*         set: for ever                                                   *)
(*   nb    O_NONBLOCK / SPLICE_F_NONBLOCK                                  *)
(*   flt   "none", "slow": copies with the pipe locked may fault and the   *)
(*         copy without it gets the memory; "efault": it may not           *)
(*   ew    how a caller that doesn't block waits after -EAGAIN or a short *)
(*         count: "epoll" (EPOLLET, registered before), "poll" (poll()),   *)
(*         "sigio" (O_ASYNC), "pollfirst" (poll() before every call)       *)
(*   aw    a writer waits until what it wrote is read before it closes    *)
(*   src   the units the source of a splice into the pipe has             *)
(*   sock  the source is a socket with ->splice_read(): all the room       *)
(*   kill  the task may get a fatal signal                                 *)
(*   loop  the task never stops                                            *)
(***************************************************************************)
Kinds == {"w", "r", "d", "f", "v", "t", "z"}
RoleOK == \A t \in Tasks : Role[t].k \in Kinds

ReadEnd(t) == Role[t].k \in {"r", "d"}
WriteEnd(t) == Role[t].k \in {"w", "f", "v", "t", "z"}

\* A unit of data: who made it and its number, or just "x".
Unit(t, i) == IF Track THEN <<t, i>> ELSE "x"
Units(t, from, n) == [i \in 1..n |-> Unit(t, from + i)]

(***************************************************************************)
(* The pipe.  ring holds the buffers from the tail to the head, each the  *)
(* units it has, how many more units fit behind them in its page          *)
(* (PAGE_SIZE - offset - len) and PIPE_BUF_FLAG_CAN_MERGE.  max_usage      *)
(* plus reserved is the size of the pipe.                                 *)
(***************************************************************************)
Buf(d, m) == [d |-> d, sp |-> PG - Len(d), m |-> m]
Flat(r) == Cat([i \in DOMAIN r |-> r[i].d])

Empty(pp) == pp.ring = <<>>
Full(pp) == Len(pp.ring) >= pp.maxu
Room(pp) == IF Len(pp.ring) < pp.maxu THEN pp.maxu - Len(pp.ring) ELSE 0
\* pipe_writable(), pipe_readable() without the mark, see Readable*()
Writable(pp) == ~Full(pp) \/ pp.readers = 0
Readable(pp) == IF ~Empty(pp) THEN pp.clm = 0 ELSE pp.writers = 0
\* F_SETPIPE_SZ to n slots wouldn't be -EBUSY
ResizeOK(pp, n) == n >= Len(pp.ring) + pp.rsv

\* pipe_claimed() for everyone but the owner: a claimed tail gets the mark.
ClaimedMark(pp) ==
    IF pp.clm > 0 /\ FIX_CLAIM_MARK THEN [pp EXCEPT !.cw = TRUE] ELSE pp

\* pipe_set_nospace(): room_nospace, and room_async if writers want SIGIO.
SetNospace(pp) ==
    IF FIX_NOSPACE THEN [pp EXCEPT !.nsp = TRUE, !.nas = @ \/ pp.fasw # {}]
    ELSE pp
\* The same for a short count for lack of room.
SetShort(pp) == IF FIX_SHORT_MARK THEN SetNospace(pp) ELSE pp

\* pipe_check_space(): clear the marks, wake if one was found or someone
\* waits for room, SIGIO only for room_async.
CheckSpace(pp) ==
    [p |-> [pp EXCEPT !.nsp = FALSE, !.nas = FALSE],
     wake |-> pp.nsp \/ pp.rw > 0, async |-> pp.nas]

\* pipe_read_made_room(): a reader took a buffer out of a full pipe.
MadeRoom(pp) ==
    IF pp.rsv = 0 THEN [p |-> pp, wake |-> TRUE]
    ELSE LET c == CheckSpace(pp) IN [p |-> c.p, wake |-> c.wake \/ c.async]

\* pipe_end_claim(): the owner drops the claim, was anyone turned away?
\* cflt: the owner may block (NB_CLAIMED = "spin" only).
EndClaim(pp) ==
    [p |-> [pp EXCEPT !.clm = 0, !.cown = NoTask, !.cw = FALSE, !.cflt = FALSE],
     told |-> pp.cw]

(***************************************************************************)
(* Wait queues.  ne: tasks asleep in a non-exclusive wait, ex: tasks       *)
(* asleep in an exclusive wait in the order they queued, pl: poll and      *)
(* epoll entries, which stay.  A wakeup removes the tasks it wakes         *)
(* (autoremove_wake_function()), they look at their condition again.       *)
(***************************************************************************)
Q0 == [ne |-> {}, ex |-> <<>>, pl |-> {}]
OnQ(Q, t) == t \in Q.ne \/ t \in Range(Q.ex)
Asleep(t) == OnQ(q.rd, t) \/ OnQ(q.wr, t)
AfterWake(Q, all) ==
    [Q EXCEPT !.ne = {}, !.ex = IF all \/ Q.ex = <<>> THEN <<>> ELSE Tail(Q.ex)]
Enq(qq, qn, t, ex) ==
    IF ex THEN [qq EXCEPT ![qn].ex = Append(@, t)]
    ELSE [qq EXCEPT ![qn].ne = @ \cup {t}]
DeqAll(qq, t) ==
    [n \in {"rd", "wr"} |->
        [qq[n] EXCEPT !.ne = @ \ {t}, !.ex = SelectSeq(@, LAMBDA x : x # t)]]

(***************************************************************************)
(* Wakeups, as a set of tags:                                              *)
(*   "rd1"/"wr1"  wake_up_interruptible{,_sync}_poll(): every non-         *)
(*                exclusive waiter and one exclusive one                  *)
(*   "rdA"/"wrA"  wake_up_all(), wake_up_interruptible_all()               *)
(*   "sigr"/"sigw" kill_fasync() of the readers / the writers             *)
(*   "uncl"       the wakeup of pipe_unclaim(): "rdA", and SIGIO to the    *)
(*                readers if the pipe is readable                          *)
(***************************************************************************)
Wakes(qq, evv, sgg, pp, W) ==
    LET rdA == "rdA" \in W \/ "uncl" \in W
        rdH == rdA \/ "rd1" \in W
        wrA == "wrA" \in W
        wrH == wrA \/ "wr1" \in W
        sigR == "sigr" \in W \/ ("uncl" \in W /\ Readable(pp))
        sigW == "sigw" \in W
    IN [q  |-> [rd |-> IF rdH THEN AfterWake(qq.rd, rdA) ELSE qq.rd,
                wr |-> IF wrH THEN AfterWake(qq.wr, wrA) ELSE qq.wr],
        ev |-> [t \in Tasks |-> evv[t] \/ (rdH /\ t \in qq.rd.pl)
                                       \/ (wrH /\ t \in qq.wr.pl)],
        sg |-> [t \in Tasks |-> sgg[t] \/ (sigR /\ t \in pp.fasr)
                                       \/ (sigW /\ t \in pp.fasw)]]

\* pipe_unclaim() reads pipe_readable(), which marks a new claim.
UnclMark(pp, W) ==
    IF "uncl" \in W /\ ~Empty(pp) THEN ClaimedMark(pp) ELSE pp

(***************************************************************************)
(* Locals.  The same record for every task, unused fields stay as here.   *)
(* A write: wm the merge units it copies first, wmg them once copied, wnp  *)
(* the pages it copies, wpg them once copied, werr the error of the copy,  *)
(* mrev: the merge bytes found no room and nothing went in, stk: what a    *)
(* small write copied to the stack.  A read: cpd0 what it copied without  *)
(* faults and still holds while it takes a fault.                          *)
(***************************************************************************)
L0 == [op |-> 0, nx |-> 0, src |-> <<>>, opu |-> <<>>, len |-> 0,
       ret |-> 0, err |-> "", wem |-> FALSE, wn |-> FALSE, wwr |-> FALSE,
       flt |-> FALSE, ref |-> FALSE,
       added |-> 0, split |-> FALSE, cnt |-> FALSE, stk |-> <<>>, cpd0 |-> 0,
       wm |-> 0, wmg |-> <<>>, wnp |-> 0, wpg |-> <<>>, werr |-> "", mrev |-> FALSE,
       snap |-> <<>>, cpd |-> 0, rsv |-> 0, stg |-> <<>>, sav |-> 0,
       post |-> {}, after |-> "", nwk |-> FALSE, nsp |-> 0, io |-> 0,
       vp |-> <<>>, vmax |-> 0, retry |-> "",
       tu |-> -1, tm |-> -1, kill |-> FALSE]

\* Where an operation starts.
BeginPc(t) == CASE Role[t].k = "w" -> "w_begin"
                [] Role[t].k = "r" -> "r_begin"
                [] Role[t].k = "d" -> "d_begin"
                [] Role[t].k = "f" -> "f_begin"
                [] Role[t].k = "v" -> "v_begin"
                [] Role[t].k = "t" -> "t_begin"
                [] Role[t].k = "z" -> "z_begin"

Init ==
    /\ pc = [t \in Tasks |-> BeginPc(t)]
    /\ L = [t \in Tasks |-> L0]
    /\ p = [ring |-> <<>>, slots |-> Slots0, maxu |-> Slots0, rsv |-> 0,
            clm |-> 0, cown |-> NoTask, cw |-> FALSE, cflt |-> FALSE, nsp |-> FALSE,
            nas |-> FALSE, rw |-> 0, rsvw |-> FALSE,
            readers |-> Cardinality({t \in Tasks : ReadEnd(t)}),
            writers |-> Cardinality({t \in Tasks : WriteEnd(t)}),
            fasw |-> {t \in Tasks : WriteEnd(t) /\ Role[t].ew = "sigio"},
            fasr |-> {t \in Tasks : ReadEnd(t) /\ Role[t].ew = "sigio"}]
    \* EPOLL_CTL_ADD before anything happens, and the event it found on an
    \* empty pipe was consumed by a first epoll_wait().
    /\ q = [rd |-> [Q0 EXCEPT !.pl = {t \in Tasks : ReadEnd(t) /\ Role[t].ew = "epoll"}],
            wr |-> [Q0 EXCEPT !.pl = {t \in Tasks : WriteEnd(t) /\ Role[t].ew = "epoll"}]]
    /\ ev = [t \in Tasks |-> FALSE]
    /\ sg = [t \in Tasks |-> FALSE]
    /\ h = [ins |-> <<>>, con |-> <<>>, bad |-> {}]
    /\ tog = [t \in Tasks |-> 0]

(***************************************************************************)
(* A locked section runs on a record s: the pipe, the locals of the task,  *)
(* wakeups done with the pipe locked, units added and taken, failed        *)
(* checks, and where the task goes next.  Wakeups done after the unlock    *)
(* go into s.l.post and are done by Post.                                  *)
(***************************************************************************)
S0(t) == [t |-> t, p |-> p, l |-> L[t], now |-> {}, app |-> <<>>,
          rem |-> <<>>, bad |-> {}, nxt |-> pc[t]]

\* Go to "post" for the wakeups after the unlock, then to after.
Unlock(s, W, after) == [s EXCEPT !.l.post = W, !.l.after = after, !.nxt = "post"]

\* NoSleepLocked: every locked section ends in pipe_unlock() within its step,
\* so nothing that may sleep or fault runs with the lock held.
Commit(t, s) ==
    LET wk == Wakes(q, ev, sg, s.p, s.now)
    IN /\ Assert(s.nxt = "post", <<"a locked section that doesn't unlock", t, pc[t]>>)
       /\ p' = UnclMark(s.p, s.now)
       /\ L' = [L EXCEPT ![t] = s.l]
       /\ pc' = [pc EXCEPT ![t] = s.nxt]
       /\ q' = wk.q
       /\ ev' = wk.ev
       /\ sg' = wk.sg
       /\ h' = [h EXCEPT !.ins = IF Track THEN @ \o s.app ELSE @,
                         !.con = IF Track THEN @ \o s.rem ELSE @,
                         !.bad = @ \cup s.bad]

AddBuf(s, d, m) == [s EXCEPT !.p.ring = Append(@, Buf(d, m)), !.app = @ \o d]
MergeLast(s, d) ==
    LET n == Len(s.p.ring)
    IN [s EXCEPT !.p.ring[n] = [@ EXCEPT !.d = @ \o d, !.sp = @ - Len(d)],
                 !.app = @ \o d]

(***************************************************************************)
(* write(): W1 reserves, W2 copies without the lock, W3 links; the code of *)
(* anon_pipe_write_fault() at a5847e22f0ed is the only path.               *)
(***************************************************************************)
\* The wakeups of out_unlocked:.
WPost(l) == (IF l.wem THEN {"rd1"} ELSE {}) \cup {"sigr"}
            \cup (IF l.wn /\ FIX_PASS_ON THEN {"wr1"} ELSE {})

\* out: publish, mark a refusal, unlock.
WOut(s) ==
    LET pp1 == IF s.l.ref THEN SetNospace(s.p) ELSE s.p
        s1 == [s EXCEPT !.p = pp1, !.l.wn = @ /\ ~Full(pp1)]
    IN Unlock(s1, WPost(s1.l), "w_ret")

\* The pipe is full: what went in so far can be read while we wait.  A small
\* write that doesn't wait gives back what it copied to the stack.
WFull(s) ==
    LET s1 == [s EXCEPT !.l.split = TRUE]
        s2 == [s1 EXCEPT !.l.src = s.l.stk \o @, !.l.stk = <<>>]
    IN IF Role[s.t].nb THEN
          WOut([s2 EXCEPT !.l.ref = TRUE, !.l.err = IF s1.l.ret = 0 THEN "EAGAIN" ELSE @])
       ELSE IF s.l.kill THEN
          WOut([s2 EXCEPT !.l.err = IF s1.l.ret = 0 THEN "ERESTARTSYS" ELSE @])
       ELSE Unlock([s1 EXCEPT !.p.rw = @ + 1, !.l.cnt = TRUE],
                   (IF s1.l.wem THEN {"rd1"} ELSE {}) \cup {"sigr"}, "w_wait")

\* W1 after the checks: reserve the room for the merge units and the pages
\* that follow, with no slot left for those who wait (__pipe_reserve()), pay
\* what is owed and go off to copy.  A write that gets fewer slots than it
\* has pages doesn't go in as one piece.
WFault(s, merge) ==
    LET npages == CeilDiv(Len(s.l.src) - merge, PG)
        nr == Min(npages + (IF merge > 0 THEN 1 ELSE 0), Room(s.p))
        r == IF FIX_WRITE_RESERVE THEN nr ELSE 0
        np == Min(npages, nr)
        pp == [s.p EXCEPT !.rsv = @ + r, !.maxu = @ - r]
        pay == FIX_PAY /\ s.l.added > 0
        pass == FIX_PAY /\ FIX_PASS_ON /\ s.l.wn /\ ~Full(pp)
        W == (IF pay THEN (IF s.l.wem THEN {"rd1"} ELSE {}) \cup {"sigr"} ELSE {})
             \cup (IF pass THEN {"wr1"} ELSE {})
    IN Unlock([s EXCEPT !.p = pp, !.l.rsv = r, !.l.flt = TRUE,
                        !.l.wm = merge, !.l.wnp = np, !.l.wmg = <<>>, !.l.wpg = <<>>,
                        !.l.werr = "", !.l.split = @ \/ np < npages,
                        !.l.wn = IF pass THEN FALSE ELSE @],
              W, "w_fcopy")

RECURSIVE AddWPages(_, _)
AddWPages(s, pg) ==
    IF pg = <<>> THEN s
    ELSE AddWPages([AddBuf(s, Head(pg), TRUE) EXCEPT !.l.ret = @ + Len(Head(pg)),
                                                     !.l.added = @ + Len(Head(pg))],
                   Tail(pg))

\* The for (;;) of anon_pipe_write(): room or the wait for it.
WLoop(s) == IF ~Full(s.p) THEN WFault(s, 0) ELSE WFull(s)

\* W3: give the reservation back, the merge units into the last buffer or
\* a buffer of their own, the pages after them, pipe_end_reserve(); then
\* the next W1 in the same hold or out.
WFRelock(s) ==
    LET l == s.l
        r == l.rsv
        pp0 == [s.p EXCEPT !.rsv = @ - r, !.maxu = @ + r,
                           !.rsvw = IF FIX_UNRESERVE_WAKE THEN FALSE ELSE @]
        wres == IF FIX_UNRESERVE_WAKE /\ s.p.rsvw THEN {"wrA"} ELSE {}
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
        s3 == IF tell
              THEN [s2 EXCEPT !.p = cs.p,
                              !.now = @ \cup (IF cs.wake THEN {"wr1"} ELSE {})
                                        \cup (IF cs.async THEN {"sigw"} ELSE {})]
              ELSE s2
        err == IF mgok THEN l.werr ELSE ""
        s4 == [s3 EXCEPT !.l.wm = 0, !.l.wmg = <<>>, !.l.wpg = <<>>, !.l.wnp = 0,
                         !.l.werr = ""]
    IN IF err # "" THEN WOut([s4 EXCEPT !.l.err = IF s4.l.ret = 0 THEN err ELSE @])
       ELSE IF s4.l.src = <<>> THEN WOut(s4)
       ELSE WLoop(s4)

\* W1: readers, the merge units if the last buffer takes them now, room.
WStart(s) ==
    LET s0 == [s EXCEPT !.l.ret = 0, !.l.err = "", !.l.flt = FALSE, !.l.ref = FALSE,
                        !.l.wn = FALSE, !.l.wem = FALSE, !.l.added = 0,
                        !.l.split = FALSE, !.l.mrev = FALSE]
        r == s.p.ring
        n == Len(r)
        chars == Len(s.l.src) % PG
    IN IF s.p.readers = 0 THEN WOut([s0 EXCEPT !.l.err = "EPIPE"])
       ELSE LET s1 == [s0 EXCEPT !.l.wem = Empty(s.p)]
            IN IF chars > 0 /\ n > 0 /\ r[n].m /\ r[n].sp >= chars THEN WFault(s1, chars)
               ELSE WLoop(s1)

\* SMALL_ONE_HOLD: a write smaller than a page that was copied to the stack
\* goes in in this hold, merged into the last buffer or as a buffer of its
\* own.
WSmall(s) ==
    LET d == s.l.stk
        r == s.p.ring
        n == Len(r)
        s0 == [s EXCEPT !.l.wem = Empty(s.p)]
    IN IF s.p.readers = 0 THEN
          WOut([s0 EXCEPT !.l.err = IF s0.l.ret = 0 THEN "EPIPE" ELSE @,
                          !.l.src = d \o @, !.l.stk = <<>>])
       ELSE IF n > 0 /\ r[n].m /\ r[n].sp >= Len(d) THEN
          WOut([MergeLast(s0, d) EXCEPT !.l.ret = @ + Len(d), !.l.stk = <<>>])
       ELSE IF ~Full(s.p) THEN
          WOut([AddBuf(s0, d, TRUE) EXCEPT !.l.ret = @ + Len(d), !.l.stk = <<>>])
       ELSE WFull(s0)

WStartSmall(s) ==
    WSmall([s EXCEPT !.l.ret = 0, !.l.err = "", !.l.flt = FALSE, !.l.ref = FALSE,
                     !.l.wn = FALSE, !.l.wem = FALSE, !.l.added = 0,
                     !.l.split = FALSE, !.l.mrev = FALSE])

\* After the wait for room: the count goes, readers are looked for again.
WRelock(s) ==
    LET s1 == [s EXCEPT !.p.rw = @ - 1, !.l.cnt = FALSE, !.l.added = 0,
                        !.l.wem = Empty(s.p)]
    IN IF s.p.readers = 0 /\ s.l.stk = <<>>
       THEN WOut([s1 EXCEPT !.l.err = IF s1.l.ret = 0 THEN "EPIPE" ELSE @])
       ELSE IF s.l.stk # <<>> THEN WSmall(s1)
       ELSE WLoop(s1)

\* Whether a write goes in in one hold.
Small(t) == SMALL_ONE_HOLD /\ Role[t].k = "w" /\ Role[t].n < PG
WRetry(t) == IF Small(t) THEN "w_stk" ELSE "w_lock"

(***************************************************************************)
(* read(): R1 claims, R2 copies without faults and without the lock, R2a   *)
(* takes out what was copied before a fault, R2b copies with faults, R3    *)
(* takes out what was copied.                                              *)
(***************************************************************************)
\* The batch of pipe_copy_tail_fault(): from buffer i on, tot units.
RECURSIVE Batch(_, _, _)
Batch(r, tot, i) ==
    IF i > Len(r) \/ tot = 0 \/ i > PIPE_DEF_BUFFERS THEN <<>>
    ELSE LET k == Min(Len(r[i].d), tot)
         IN <<SubSeq(r[i].d, 1, k)>> \o Batch(r, tot - k, i + 1)

\* Take the units of segs out of the tail after a batch: they must be the
\* ones that were claimed.  Returns the pipe, the units, failed checks and
\* whether writers have to be woken.
RECURSIVE TakeSegs(_, _)
TakeSegs(pp, segs) ==
    IF segs = <<>> THEN [p |-> pp, units |-> <<>>, bad |-> {}, wake |-> FALSE]
    ELSE IF Empty(pp) THEN [p |-> pp, units |-> <<>>, bad |-> {"claim-gone"}, wake |-> FALSE]
    ELSE LET seg == Head(segs)
             buf == pp.ring[1]
             c == Min(Len(seg), Len(buf.d))
             taken == SubSeq(buf.d, 1, c)
             rest == SubSeq(buf.d, c + 1, Len(buf.d))
             gone == rest = <<>>
             pp1 == [pp EXCEPT !.ring = IF gone THEN Tail(@)
                                        ELSE [@ EXCEPT ![1] = [@ EXCEPT !.d = rest]]]
             mr == IF gone /\ Full(pp) THEN MadeRoom(pp1) ELSE [p |-> pp1, wake |-> FALSE]
             more == TakeSegs(mr.p, Tail(segs))
         IN [p |-> more.p, units |-> taken \o more.units,
             bad |-> (IF taken # seg THEN {"claim-mismatch"} ELSE {})
                     \cup (IF ~gone /\ Tail(segs) # <<>> THEN {"batch-left"} ELSE {})
                     \cup more.bad,
             wake |-> mr.wake \/ more.wake]

\* The end of anon_pipe_read(): unlock and the wakeups of out_unlocked:.
ROut(s) ==
    LET hd == ~Empty(s.p) /\ s.p.clm = 0
        pp1 == ClaimedMark(s.p)
        wn1 == s.l.wn /\ hd
        eofbad == IF s.l.ret = 0 /\ s.l.err = "" /\ ~Empty(s.p) THEN {"eof-with-data"} ELSE {}
    IN Unlock([s EXCEPT !.p = pp1, !.l.wn = wn1, !.bad = @ \cup eofbad,
                        !.l.wwr = FALSE],
              (IF s.l.wwr THEN {"wr1"} ELSE {}) \cup (IF wn1 /\ FIX_PASS_ON THEN {"rd1"} ELSE {})
              \cup {"sigw"}, "r_ret")

\* Nothing to take: EOF, done, -EAGAIN or wait.  An O_NONBLOCK read that
\* finds the tail claimed does what NB_CLAIMED says.
REmpty(s) ==
    LET eof == IF FIX_CLAIM_EOF THEN s.p.clm = 0 /\ s.p.writers = 0 ELSE s.p.writers = 0
    IN IF eof \/ s.l.ret > 0 THEN ROut(s)
       ELSE IF Role[s.t].nb THEN
          IF s.p.clm > 0 /\ NB_CLAIMED = "wait" THEN Unlock(s, {}, "r_wcl")
          ELSE IF s.p.clm > 0 /\ NB_CLAIMED = "spin" /\ ~s.p.cflt THEN Unlock(s, {}, "r_spin")
          ELSE ROut([s EXCEPT !.l.err = "EAGAIN"])
       ELSE Unlock(s, {}, "r_wait")

\* R1, and the claim of the next batch in R3: claim the buffers at the
\* tail, no more than the read takes and, from the first claim of the call
\* on, no more than what was there then (pipe_tail_bytes()); pay what is
\* owed and go off to copy.
RLoop(s) ==
    LET pp == s.p
        l == s.l
    IN IF ~Empty(pp) /\ pp.clm = 0 THEN
          LET tot == IF l.flt THEN l.len ELSE Min(Len(Flat(pp.ring)), l.len)
              segs == Batch(pp.ring, tot, 1)
              pay == FIX_PAY /\ l.wwr
          IN Unlock([s EXCEPT !.p = IF FIX_CLAIM THEN [pp EXCEPT !.clm = Len(segs),
                                                                 !.cown = s.t]
                                    ELSE pp,
                              !.l.flt = TRUE, !.l.len = tot, !.l.snap = segs,
                              !.l.cpd = 0, !.l.cpd0 = 0,
                              !.l.wwr = IF pay THEN FALSE ELSE @],
                    IF pay THEN {"wr1", "sigw"} ELSE {}, "r_copy")
       ELSE REmpty([s EXCEPT !.p = ClaimedMark(pp)])

\* R2a: the copy without faults stopped at a buffer that needs one.  Take
\* out what was copied (pipe_unclaim() with its wakeup), claim the rest of
\* the batch again and tell the writers about the room before the fault.
R2a(s) ==
    LET ec == EndClaim(s.p)
        pp0 == IF FIX_CLAIM THEN ec.p ELSE s.p
        told == FIX_CLAIM /\ ec.told
        k == s.l.cpd
        tk == TakeSegs(pp0, SubSeq(s.l.snap, 1, k))
        n == Len(Cat(SubSeq(s.l.snap, 1, k)))
        rest == SubSeq(s.l.snap, k + 1, Len(s.l.snap))
        owed == s.l.wwr \/ tk.wake
        pay == FIX_PAY /\ owed
        pp1 == IF FIX_CLAIM THEN [tk.p EXCEPT !.clm = Len(rest), !.cown = s.t,
                                             !.cflt = (NB_CLAIMED = "spin")]
               ELSE tk.p
    IN Unlock([s EXCEPT !.p = pp1, !.rem = @ \o tk.units, !.bad = @ \cup tk.bad,
                        !.now = @ \cup (IF told THEN {"uncl"} ELSE {}),
                        !.l.ret = @ + n, !.l.len = @ - n, !.l.snap = rest, !.l.cpd = 0,
                        !.l.wwr = IF pay THEN FALSE ELSE owed],
              IF pay THEN {"wr1", "sigw"} ELSE {}, "r_fcopy")

\* R3: take out what was copied, the end of the claim with its wakeup
\* (pipe_unclaim(), the pipe locked), and the next batch in the same hold.
RFRelock(s) ==
    LET ec == EndClaim(s.p)
        pp0 == IF FIX_CLAIM THEN ec.p ELSE s.p
        told == FIX_CLAIM /\ ec.told
        tk == TakeSegs(pp0, SubSeq(s.l.snap, 1, s.l.cpd))
        n == Len(Cat(SubSeq(s.l.snap, 1, s.l.cpd)))
        stop == s.l.cpd < Len(s.l.snap)
        s1 == [s EXCEPT !.p = tk.p, !.rem = @ \o tk.units, !.bad = @ \cup tk.bad,
                        !.now = @ \cup (IF told THEN {"uncl"} ELSE {}),
                        !.l.ret = @ + n, !.l.len = @ - n,
                        !.l.wwr = @ \/ tk.wake, !.l.snap = <<>>, !.l.cpd = 0]
    IN IF stop THEN ROut([s1 EXCEPT !.l.err = IF s1.l.ret = 0 THEN "EFAULT" ELSE @])
       ELSE IF s1.l.len = 0 \/ Empty(s1.p) THEN ROut(s1)
       ELSE RLoop(s1)

(***************************************************************************)
(* splice() out of the pipe: iter_file_splice_write().                     *)
(***************************************************************************)
\* splice_from_pipe_end() and the unlock; the wakeup is done locked.
DDone(s) ==
    [s EXCEPT !.now = @ \cup (IF s.l.nwk THEN {"wr1", "sigw"} ELSE {}), !.l.nwk = FALSE,
              !.l.post = {}, !.l.after = "d_ret", !.nxt = "post"]

\* The while (!pipe_has_data()) loop of splice_from_pipe_next(), then the
\* claim of the buffers for ->write_iter() and the unlock.
DHas(s) ==
    IF ~Empty(s.p) /\ s.p.clm = 0 THEN
        LET segs == Batch(s.p.ring, Min(s.l.len, Len(Flat(s.p.ring))), 1)
            segs1 == SubSeq(segs, 1, Min(Len(segs), s.p.maxu))
            s1 == [s EXCEPT !.p = IF FIX_CLAIM THEN [@ EXCEPT !.clm = Len(segs1), !.cown = s.t,
                                                        !.cflt = (NB_CLAIMED = "spin")]
                                  ELSE @,
                            !.l.snap = segs1, !.l.nwk = FALSE]
        IN Unlock(s1, IF s.l.nwk THEN {"wr1", "sigw"} ELSE {}, "d_io")
    ELSE LET s0 == [s EXCEPT !.p = ClaimedMark(@)] IN
        IF Empty(s0.p) /\ s0.p.writers = 0 THEN DDone(s0)
        ELSE IF s0.l.nsp > 0 THEN DDone(s0)
        ELSE IF Role[s.t].nb THEN DDone([s0 EXCEPT !.l.err = "EAGAIN"])
        ELSE IF s0.l.kill THEN DDone([s0 EXCEPT !.l.err = "ERESTARTSYS"])
        ELSE \* pipe_wait_readable(), the writers are told first
             [s0 EXCEPT !.now = @ \cup (IF s0.l.nwk THEN {"wr1", "sigw"} ELSE {}),
                        !.l.nwk = FALSE, !.l.post = {}, !.l.after = "d_wait", !.nxt = "post"]

\* splice_from_pipe_next() from the top: a pending signal ends it first.
DNext(s) == IF s.l.kill THEN DDone([s EXCEPT !.l.err = "ERESTARTSYS"]) ELSE DHas(s)

\* Take k units off the tail: whole buffers go, the last one may stay.
RECURSIVE DropUnits(_, _)
DropUnits(r, k) ==
    IF k = 0 \/ r = <<>> THEN r
    ELSE IF k >= Len(r[1].d) THEN DropUnits(Tail(r), k - Len(r[1].d))
    ELSE <<[r[1] EXCEPT !.d = SubSeq(@, k + 1, Len(@))]>> \o Tail(r)

\* How many buffers that frees.
RECURSIVE FreedBufs(_, _)
FreedBufs(r, k) ==
    IF k = 0 \/ r = <<>> THEN 0
    ELSE IF k >= Len(r[1].d) THEN 1 + FreedBufs(Tail(r), k - Len(r[1].d))
    ELSE 0

\* The relock after ->write_iter(): take out what was written, unclaim.
DRelock(s) ==
    LET ec == EndClaim(s.p)
        pp0 == IF FIX_CLAIM THEN ec.p ELSE s.p
        told == FIX_CLAIM /\ ec.told
        W == IF told THEN {"uncl"} ELSE {}
    IN IF s.l.io = 0 THEN DDone([s EXCEPT !.p = pp0, !.now = @ \cup W, !.l.snap = <<>>,
                                         !.l.err = IF s.l.nsp = 0 THEN "EIO" ELSE @])
       ELSE LET units == SubSeq(Cat(s.l.snap), 1, s.l.io)
                got == SubSeq(Flat(pp0.ring), 1, s.l.io)
                s1 == [s EXCEPT !.p = [pp0 EXCEPT !.ring = DropUnits(@, s.l.io)],
                                !.rem = @ \o got, !.now = @ \cup W,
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
            r == IF FIX_RESERVE THEN Min(want, room - others) ELSE 0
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
        wres == IF FIX_UNRESERVE_WAKE /\ s.p.rsvw THEN {"wrA"} ELSE {}
        s0 == [s EXCEPT !.p = pp0, !.now = @ \cup wres, !.l.io = 0]
        s1 == MoveStaged(s0, s.l.stg)
        nr == s1.l.io
        ret == s.l.ret
        short == nr = r /\ ret > 0 /\ ret < s.l.len
        pp2 == IF short THEN SetShort(s1.p) ELSE s1.p
        tell == IF FIX_ROOM_CHECK THEN ~Full(pp2) ELSE nr < r /\ ~Full(pp2)
        cs == CheckSpace(pp2)
        pp3 == IF tell THEN cs.p ELSE pp2
        Wnow == (IF tell /\ cs.wake THEN {"wr1"} ELSE {})
                \cup (IF tell /\ cs.async THEN {"sigw"} ELSE {})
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
VReserve(s) ==
    IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, "v_ret")
    ELSE IF ~Full(s.p) THEN
        LET room == Room(s.p)
            others == IF FIX_SLOT THEN Min(s.p.rw, room \div 2) ELSE 0
            want == Min(CeilDiv(Len(s.l.src), PG), s.p.maxu)
            r == IF FIX_RESERVE THEN Min(want, room - others) ELSE 0
        IN Unlock([s EXCEPT !.p.rsv = @ + r, !.p.maxu = @ - r, !.l.rsv = r,
                            !.l.vmax = Min(want, room)], {}, "v_get")
    ELSE IF Role[s.t].nb THEN
        Unlock([s EXCEPT !.p = SetNospace(@), !.l.err = "EAGAIN"], {}, "v_ret")
    ELSE IF s.l.kill THEN Unlock([s EXCEPT !.l.err = "ERESTARTSYS"], {}, "v_ret")
    ELSE Unlock([s EXCEPT !.p.rw = @ + 1, !.l.cnt = TRUE], {}, "v_wait")

\* vmsplice_link_pages(): with the reservation all of them fit.  One that
\* doesn't hits the WARN and isn't linked, nor is any after it.
RECURSIVE LinkPages(_, _)
LinkPages(s, pg) ==
    IF pg = <<>> THEN s
    ELSE IF Full(s.p) THEN [s EXCEPT !.bad = @ \cup {"link-warn"}]
    ELSE LinkPages([AddBuf(s, Head(pg), FALSE) EXCEPT !.l.io = @ + 1,
                                                      !.l.ret = @ + Len(Head(pg))],
                   Tail(pg))

\* The relock after getting the pages, uninterruptible: give the reservation
\* back, link the pages, mark a short count for lack of room, tell the
\* writers with the pipe locked (pipe_end_reserve()) and the readers after
\* the unlock.  What wasn't linked goes back to the caller.
VLink(s) ==
    LET r == s.l.rsv
        pp0 == [s.p EXCEPT !.rsv = @ - r, !.maxu = @ + r,
                           !.rsvw = IF FIX_UNRESERVE_WAKE THEN FALSE ELSE @]
        wres == IF FIX_UNRESERVE_WAKE /\ s.p.rsvw THEN {"wrA"} ELSE {}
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
        Wnow == (IF tell /\ cs.wake THEN {"wr1"} ELSE {})
                \cup (IF tell /\ cs.async THEN {"sigw"} ELSE {})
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
ZSetSize(s) ==
    LET n == Role[s.t].n
        busy == IF FIX_RESIZE_RSV THEN n < Len(s.p.ring) + s.p.rsv ELSE n < Len(s.p.ring)
    IN IF busy THEN Unlock([s EXCEPT !.l.err = "EBUSY"], {}, "z_ret")
       ELSE [s EXCEPT !.p.slots = n,
                      !.p.maxu = IF FIX_RESIZE_RSV THEN n - s.p.rsv ELSE n,
                      !.now = @ \cup {"wr1"}, !.l.err = "", !.l.post = {},
                      !.l.after = "z_ret", !.nxt = "post"]

ZShrink(s) ==
    LET n == Role[s.t].n
        use == Len(s.p.ring)
    IN IF Role[s.t].nb THEN
          ZSetSize(IF s.p.rsv > 0 /\ n < use + s.p.rsv THEN [s EXCEPT !.p = SetNospace(@)] ELSE s)
       ELSE IF n >= use + s.p.rsv \/ n < use - s.p.clm THEN ZSetSize(s)
       ELSE IF s.p.clm > 0 THEN Unlock([s EXCEPT !.p = ClaimedMark(@)], {}, "z_wcl")
       ELSE Unlock([s EXCEPT !.p.rsvw = TRUE], {}, "z_wrs")

(***************************************************************************)
(* The actions.                                                            *)
(***************************************************************************)
At(t, l) == pc[t] = l
Go(t, l) == pc' = [pc EXCEPT ![t] = l]
Env(kind) == TRUE   \* a marker for the environment steps, see EnvStep()

\* The wakeups after an unlock.
Post(t) ==
    /\ At(t, "post")
    /\ LET wk == Wakes(q, ev, sg, p, L[t].post)
       IN /\ p' = UnclMark(p, L[t].post)
          /\ q' = wk.q /\ ev' = wk.ev /\ sg' = wk.sg
    /\ L' = [L EXCEPT ![t].post = {}]
    /\ Go(t, L[t].after)
    /\ UNCHANGED h

\* prepare_to_wait_event() and the condition in one step: the task is on
\* the queue before it looks.  ok: the condition, pp: the pipe after the
\* look (pipe_claimed() leaves its mark).  A fatal signal ends the wait.
Wait(t, qn, ex, ok, pp, okpc, intrpc) ==
    /\ ~Asleep(t)
    /\ p' = pp
    /\ IF ok THEN Go(t, okpc) /\ UNCHANGED q
       ELSE IF L[t].kill THEN Go(t, intrpc) /\ UNCHANGED q
       ELSE q' = Enq(q, qn, t, ex) /\ UNCHANGED pc
    /\ UNCHANGED <<L, ev, sg, h>>

\* wait_event*(pipe->wr_wait, pipe_writable(pipe)), whose return value
\* everybody ignores.  With Torn the two loads of pipe_writable() are two
\* steps: ->max_usage first with FIX_MAX_FIRST, as the smp_rmb() of
\* pipe_is_full_lockless() orders them, in either order without it.  The
\* task is on the queue before the first one.
LoadOrder == IF FIX_MAX_FIRST THEN {"m"} ELSE {"u", "m"}
RoomWait(t, ex, okpc) ==
    IF ~Torn THEN Wait(t, "wr", ex, Writable(p), p, okpc, okpc)
    ELSE /\ ~Asleep(t)
         /\ q' = Enq(q, "wr", t, ex)
         /\ \E which \in LoadOrder :
               L' = [L EXCEPT ![t].tu = IF which = "u" THEN Len(p.ring) ELSE -1,
                              ![t].tm = IF which = "m" THEN p.maxu ELSE -1]
         /\ Go(t, pc[t] \o "2")
         /\ UNCHANGED <<p, ev, sg, h>>

\* The second load and the decision.  Woken up meanwhile, it looks again.
RoomWait2(t, waitpc, okpc) ==
    LET u == IF L[t].tu >= 0 THEN L[t].tu ELSE Len(p.ring)
        m == IF L[t].tm >= 0 THEN L[t].tm ELSE p.maxu
        ok == u < m \/ p.readers = 0
    IN /\ L' = [L EXCEPT ![t].tu = -1, ![t].tm = -1]
       /\ IF ok \/ L[t].kill THEN q' = DeqAll(q, t) /\ Go(t, okpc)
          ELSE UNCHANGED q /\ Go(t, waitpc)
       /\ UNCHANGED <<p, ev, sg, h>>

\* Close: pipe_fasync() off, eventpoll_release(), pipe_release().
Release(t) ==
    LET pp == [p EXCEPT !.readers = @ - (IF ReadEnd(t) THEN 1 ELSE 0),
                        !.writers = @ - (IF WriteEnd(t) THEN 1 ELSE 0),
                        !.fasw = @ \ {t}, !.fasr = @ \ {t}]
        wake == (pp.readers = 0) # (pp.writers = 0)
        qq == [q EXCEPT !.rd.pl = @ \ {t}, !.wr.pl = @ \ {t}]
        wk == Wakes(qq, ev, sg, pp, IF wake THEN {"rdA", "wrA", "sigr", "sigw"} ELSE {})
    IN /\ p' = pp /\ q' = wk.q /\ ev' = wk.ev /\ sg' = wk.sg

Fin(t) ==
    /\ At(t, "fin")
    /\ Role[t].aw => (Empty(p) \/ p.readers = 0 \/ L[t].kill)
    /\ Release(t)
    /\ Go(t, "done")
    /\ UNCHANGED <<L, h>>

\* A fatal signal: it wakes the task out of an interruptible sleep.
Kill(t) ==
    /\ Role[t].kill /\ ~L[t].kill /\ pc[t] # "done"
    /\ L' = [L EXCEPT ![t].kill = TRUE]
    /\ q' = DeqAll(q, t)
    /\ UNCHANGED <<pc, p, ev, sg, h>>

\* A killed task that is between calls or waits in userspace exits.
DiePcs == {"w_begin", "r_begin", "d_begin", "f_begin", "v_begin", "t_begin", "z_begin",
           "e_wait", "e_mark", "e_mark2", "e_poll", "e_pmark", "e_pmark2", "e_psleep",
           "e_pdone", "e_sig"}
Die(t) ==
    /\ pc[t] \in DiePcs /\ L[t].kill
    /\ q' = [n \in {"rd", "wr"} |-> [q[n] EXCEPT !.pl = @ \ {t}]]
    /\ Go(t, "fin")
    /\ UNCHANGED <<L, p, ev, sg, h>>

\* Next operation, or the end.
More(t) == Role[t].loop \/ L[t].op < Role[t].ops
NextOp(t) == IF L[t].kill THEN "fin" ELSE BeginPc(t)

\* The checks of a write that returned: what it added is the first ret
\* units of what it was given, in one piece unless it had to stop for room.
WCheck(t) ==
    IF ~Track THEN {}
    ELSE LET mine == SelectSeq(h.ins, LAMBDA u : u \in Range(L[t].opu))
             pos == {i \in DOMAIN h.ins : h.ins[i] \in Range(L[t].opu)}
             n == IF L[t].ret > 0 THEN L[t].ret ELSE 0
             contig == pos = {} \/ \A i \in pos, j \in pos : \A k \in i..j : k \in pos
         IN (IF mine # SubSeq(L[t].opu, 1, n) THEN {"write-count"} ELSE {})
            \cup (IF ~L[t].split /\ ~contig THEN {"write-split"} ELSE {})

\* After -EAGAIN or a short count, how a caller that doesn't block waits.
EdgePc(t) == CASE Role[t].ew = "epoll" -> "e_wait"
               [] Role[t].ew = "poll" -> "e_poll"
               [] Role[t].ew = "pollfirst" -> "e_poll"
               [] Role[t].ew = "sigio" -> "e_sig"
               [] OTHER -> "fin"

Side(t) == IF ReadEnd(t) THEN "rd" ELSE "wr"
\* What poll() reports for the task's end: EPOLLIN/EPOLLHUP, EPOLLOUT/EPOLLERR.
PollOK(t, pp) == IF ReadEnd(t) THEN Readable(pp) ELSE Writable(pp)

\* ---- write() ----------------------------------------------------------
W_Begin(t) ==
    /\ At(t, "w_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill THEN
          LET u == Units(t, L[t].nx, Role[t].n)
          IN /\ L' = [L EXCEPT ![t].src = u, ![t].opu = u, ![t].nx = @ + Role[t].n,
                               ![t].op = IF Role[t].loop THEN @ ELSE @ + 1,
                               ![t].retry = WRetry(t)]
             /\ Go(t, IF Role[t].ew = "pollfirst" THEN "e_poll" ELSE WRetry(t))
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* SMALL_ONE_HOLD: the copy of a small write to the stack, without the lock; with
\* "efault" it may get only part of it, or nothing (-EFAULT).
W_Stk(t) ==
    /\ At(t, "w_stk")
    /\ \E c \in (IF Role[t].flt = "efault" THEN 0..Len(L[t].src) ELSE {Len(L[t].src)}) :
          IF c = 0 THEN L' = [L EXCEPT ![t].opu = L[t].src, ![t].ret = 0, ![t].err = "EFAULT"]
                       /\ Go(t, "w_ret")
          ELSE L' = [L EXCEPT ![t].opu = L[t].src, ![t].stk = SubSeq(L[t].src, 1, c),
                              ![t].src = SubSeq(L[t].src, c + 1, Len(L[t].src))]
               /\ Go(t, "w_lock")
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* W1, or a small write in one hold.
W_Lock(t) ==
    /\ At(t, "w_lock")
    /\ IF L[t].stk # <<>> THEN Commit(t, WStartSmall(S0(t)))
       ELSE Commit(t, WStart([S0(t) EXCEPT !.l.opu = L[t].src]))

W_Wait(t) == At(t, "w_wait") /\ RoomWait(t, TRUE, "w_relock")
W_Wait2(t) == At(t, "w_wait2") /\ RoomWait2(t, "w_wait", "w_relock")
\* wake_next_writer = true once the wait is over, see W_Relock

W_Relock(t) ==
    /\ At(t, "w_relock")
    /\ Commit(t, WRelock([S0(t) EXCEPT !.l = [L[t] EXCEPT !.wn = TRUE]]))

\* W2: the copies without the lock: the merge units into a page of their
\* own, then the pages.  With "efault" the copy can stop at any of them; a
\* page that can't be had in full isn't written.  An environment step if the
\* memory may fault, a step of the task if it can't.
W_FCopy(t) ==
    /\ At(t, "w_fcopy")
    /\ LET l == L[t]
           needm == l.wm > 0
           copies == (IF needm THEN 1 ELSE 0) + l.wnp
       IN \E ok \in (IF Role[t].flt = "efault" THEN 0..copies ELSE {copies}) :
          LET mok == needm /\ ok >= 1
              src1 == IF mok THEN SubSeq(l.src, l.wm + 1, Len(l.src)) ELSE l.src
              k == IF needm THEN (IF mok THEN ok - 1 ELSE 0) ELSE ok
              newpg == [i \in 1..k |-> SubSeq(src1, (i - 1) * PG + 1, Min(i * PG, Len(src1)))]
          IN L' = [L EXCEPT ![t].wmg = IF mok THEN SubSeq(l.src, 1, l.wm) ELSE <<>>,
                            ![t].wpg = newpg,
                            ![t].src = SubSeq(src1, k * PG + 1, Len(src1)),
                            ![t].werr = IF ok < copies THEN "EFAULT" ELSE ""]
    /\ Go(t, "w_flock")
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* W3.
W_FLock(t) == At(t, "w_flock") /\ Commit(t, WFRelock(S0(t)))

W_Ret(t) ==
    /\ At(t, "w_ret")
    /\ h' = [h EXCEPT !.bad = @ \cup WCheck(t)]
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.src # <<>> /\ Role[t].nb THEN EdgePc(t)
                 ELSE IF l.src # <<>> THEN WRetry(t)       \* -ERESTARTSYS: restart
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].ret = 0, ![t].err = "", ![t].split = FALSE,
                            ![t].flt = FALSE, ![t].wn = FALSE, ![t].mrev = FALSE,
                            ![t].retry = WRetry(t)]
    /\ UNCHANGED <<p, q, ev, sg>>

\* ---- read() -----------------------------------------------------------
R_Begin(t) ==
    /\ At(t, "r_begin") /\ Env("begin")
    /\ IF (Role[t].ops = 0 \/ More(t)) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].retry = "r_lock",
                           ![t].op = IF Role[t].loop \/ Role[t].ops = 0 THEN @ ELSE @ + 1]
            /\ Go(t, "r_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* R1.
R_Lock(t) ==
    /\ At(t, "r_lock")
    /\ Commit(t, RLoop([S0(t) EXCEPT !.l.ret = 0, !.l.err = "", !.l.flt = FALSE,
                                     !.l.wn = FALSE, !.l.wwr = FALSE,
                                     !.l.len = Role[t].n]))

R_Wait(t) ==
    /\ At(t, "r_wait")
    /\ Wait(t, "rd", TRUE, Readable(p), IF Empty(p) THEN p ELSE ClaimedMark(p),
            "r_relock", "r_intr")

\* wait_event_interruptible_exclusive() was interrupted: -ERESTARTSYS.
R_Intr(t) ==
    /\ At(t, "r_intr")
    /\ L' = [L EXCEPT ![t].err = "ERESTARTSYS"]
    /\ Go(t, "r_ret")
    /\ UNCHANGED <<p, q, ev, sg, h>>

R_Relock(t) ==
    /\ At(t, "r_relock")
    /\ Commit(t, RLoop([S0(t) EXCEPT !.l = [L[t] EXCEPT !.wn = TRUE]]))

\* NB_CLAIMED = "wait": an O_NONBLOCK read sleeps until the claim ends, then
\* starts over.
R_WCl(t) ==
    /\ At(t, "r_wcl")
    /\ Wait(t, "rd", FALSE, p.clm = 0, ClaimedMark(p), "r_lock", "r_intr")

\* NB_CLAIMED = "spin": without the lock, until the claim ends or its owner may
\* block; then it starts over.
R_Spin(t) ==
    /\ At(t, "r_spin") /\ (p.clm = 0 \/ p.cflt)
    /\ Go(t, "r_lock")
    /\ UNCHANGED <<L, p, q, ev, sg, h>>

\* R2: the copy of the claimed batch without the lock and without page
\* faults, which can't block.  If the memory may fault it can stop at any
\* buffer: with FIX_NOFAULT_FIRST and something copied, R2a takes that out
\* before the fault is taken; otherwise the fault is taken with the claim as
\* it is (cpd0: copied and still held).
R_Copy(t) ==
    /\ At(t, "r_copy")
    /\ LET n == Len(L[t].snap)
       IN \E k \in (IF Role[t].flt = "none" THEN {n} ELSE 0..n) :
            IF k = n THEN L' = [L EXCEPT ![t].cpd = n] /\ Go(t, "r_frelock") /\ UNCHANGED p
            ELSE IF FIX_NOFAULT_FIRST /\ k > 0 THEN
               L' = [L EXCEPT ![t].cpd = k] /\ Go(t, "r_2a") /\ UNCHANGED p
            ELSE /\ L' = [L EXCEPT ![t].cpd0 = k]
                 /\ Go(t, "r_fcopy")
                 /\ p' = IF NB_CLAIMED = "spin" /\ p.cown = t THEN [p EXCEPT !.cflt = TRUE] ELSE p
    /\ UNCHANGED <<q, ev, sg, h>>

R_2A(t) == At(t, "r_2a") /\ Commit(t, R2a(S0(t)))

\* R2b: the rest of the batch with page faults allowed; with "efault" it may
\* stop early, after what R2 copied.
R_FCopy(t) ==
    /\ At(t, "r_fcopy") /\ Env("fault")
    /\ \E c \in (IF Role[t].flt = "efault" THEN L[t].cpd0..Len(L[t].snap)
                  ELSE {Len(L[t].snap)}) :
          L' = [L EXCEPT ![t].cpd = c, ![t].cpd0 = 0]
    /\ Go(t, "r_frelock")
    /\ UNCHANGED <<p, q, ev, sg, h>>

R_FRelock(t) == At(t, "r_frelock") /\ Commit(t, RFRelock(S0(t)))

R_Ret(t) ==
    /\ At(t, "r_ret")
    /\ LET l == L[t]
           eof == l.ret = 0 /\ l.err = ""
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 ELSE IF l.err = "ERESTARTSYS" THEN "r_lock"
                 ELSE IF eof /\ Role[t].ops = 0 THEN "fin"
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].ret = 0, ![t].err = "", ![t].flt = FALSE,
                            ![t].len = IF go = "r_lock" \/ go \in {"e_wait", "e_poll", "e_sig"}
                                       THEN Role[t].n ELSE 0]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- splice() out of the pipe -------------------------------------------
D_Begin(t) ==
    /\ At(t, "d_begin") /\ Env("begin")
    /\ IF (Role[t].ops = 0 \/ More(t)) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].nsp = 0,
                           ![t].op = IF Role[t].loop \/ Role[t].ops = 0 THEN @ ELSE @ + 1,
                           ![t].nwk = FALSE, ![t].err = "", ![t].retry = "d_lock"]
            /\ Go(t, "d_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

D_Lock(t) == At(t, "d_lock") /\ Commit(t, DNext(S0(t)))

\* pipe_wait_readable(): wait_event_interruptible(), then pipe_lock().
D_Wait(t) ==
    /\ At(t, "d_wait")
    /\ Wait(t, "rd", FALSE, Readable(p), IF Empty(p) THEN p ELSE ClaimedMark(p),
            "d_wrelock", "d_wrelock")

D_WRelock(t) == At(t, "d_wrelock") /\ Commit(t, DHas(S0(t)))

\* ->write_iter(): takes some of what was claimed, or fails.
D_IO(t) ==
    /\ At(t, "d_io") /\ Env("io")
    /\ \E n \in 0..Len(Cat(L[t].snap)) : L' = [L EXCEPT ![t].io = n]
    /\ Go(t, "d_relock")
    /\ UNCHANGED <<p, q, ev, sg, h>>

D_Relock(t) == At(t, "d_relock") /\ Commit(t, DRelock(S0(t)))

D_Ret(t) ==
    /\ At(t, "d_ret")
    /\ LET l == L[t]
           eof == l.nsp = 0 /\ l.err = ""
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 \* ->write_iter() failed: the caller tries again
                 ELSE IF l.err \in {"ERESTARTSYS", "EIO"} THEN "d_lock"
                 ELSE IF eof /\ Role[t].ops = 0 THEN "fin"
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].err = "", ![t].nsp = 0, ![t].len = Role[t].n,
                            ![t].nwk = FALSE]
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

F_Lock(t) == At(t, "f_lock") /\ Commit(t, FSpace(S0(t)))

\* pipe_wait_writable(): counted, wait_event_interruptible(), pipe_lock().
F_Wait(t) == At(t, "f_wait") /\ RoomWait(t, FALSE, "f_wrelock")
F_Wait2(t) == At(t, "f_wait2") /\ RoomWait2(t, "f_wait", "f_wrelock")

F_WRelock(t) ==
    /\ At(t, "f_wrelock")
    /\ Commit(t, FSpace([S0(t) EXCEPT !.p.rw = @ - 1, !.l.cnt = FALSE]))

\* do_splice_read() into the private pipe, no lock: up to the reserved
\* slots, a unit a buffer; the source has Role[t].src units, then EOF.  A
\* file reads what it has, a socket may return less.
F_Read(t) ==
    /\ At(t, "f_read") /\ Env("src")
    /\ LET left == IF Role[t].loop THEN Role[t].n ELSE Role[t].src - L[t].sav
           cap == IF FIX_RESERVE THEN L[t].rsv ELSE Role[t].n
           most == Min(Min(L[t].len, cap), left)
       IN \E k \in (IF most = 0 THEN {0} ELSE IF Role[t].sock THEN 1..most ELSE {most}) :
          L' = [L EXCEPT ![t].stg = [i \in 1..k |-> <<Unit(t, L[t].sav + i)>>],
                         ![t].sav = IF Role[t].loop THEN @ ELSE @ + k,
                         ![t].ret = k]
    /\ Go(t, "f_link")
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* The lock after the read isn't given up on.
F_Link(t) == At(t, "f_link") /\ Commit(t, FLink(S0(t)))

F_Ret(t) ==
    /\ At(t, "f_ret")
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 ELSE IF l.err = "ERESTARTSYS" THEN "f_lock"
                 \* a short count while the source has more: the pipe is full
                 ELSE IF l.ret > 0 /\ l.ret < l.len /\ Role[t].nb
                         /\ (Role[t].loop \/ l.sav < Role[t].src) THEN EdgePc(t)
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].err = "", ![t].ret = 0, ![t].retry = "f_lock"]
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

V_Lock(t) == At(t, "v_lock") /\ Commit(t, VReserve(S0(t)))

V_Wait(t) == At(t, "v_wait") /\ RoomWait(t, FALSE, "v_wrelock")
V_Wait2(t) == At(t, "v_wait2") /\ RoomWait2(t, "v_wait", "v_wrelock")

\* pipe_wait_writable(): pipe_lock(), the count goes, wait_for_space() again.
V_WRelock(t) ==
    /\ At(t, "v_wrelock")
    /\ Commit(t, VReserve([S0(t) EXCEPT !.p.rw = @ - 1, !.l.cnt = FALSE]))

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
V_Link(t) == At(t, "v_link") /\ Commit(t, VLink(S0(t)))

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
          /\ L' = [L EXCEPT ![t].err = "", ![t].ret = 0, ![t].opu = l.src,
                            ![t].retry = "v_lock"]
    /\ UNCHANGED <<p, q, ev, sg>>

\* ---- tee() into the pipe ------------------------------------------------
T_Begin(t) ==
    /\ At(t, "t_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].ret = 0,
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
    /\ Commit(t, VSpace(S0(t), "t_lock", "t_wait", "t_ret", FIX_COUNT_TEE))

T_Wait(t) == At(t, "t_wait") /\ RoomWait(t, FALSE, "t_wrelock")
T_Wait2(t) == At(t, "t_wait2") /\ RoomWait2(t, "t_wait", "t_wrelock")

T_WRelock(t) ==
    /\ At(t, "t_wrelock")
    /\ Commit(t, VSpace([S0(t) EXCEPT !.p.rw = @ - 1, !.l.cnt = FALSE],
                        "t_lock", "t_wait", "t_ret", FIX_COUNT_TEE))

\* Both pipes locked, then the loop of link_pipe().
T_Lock(t) == At(t, "t_lock") /\ Commit(t, TLink(S0(t)))

T_Ret(t) ==
    /\ At(t, "t_ret")
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 ELSE IF l.err = "ERESTARTSYS" THEN "t_prep"
                 ELSE IF l.len > 0 /\ Role[t].nb THEN EdgePc(t)
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].err = "", ![t].ret = 0, ![t].retry = "t_prep"]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- F_SETPIPE_SZ -------------------------------------------------------
Z_Begin(t) ==
    /\ At(t, "z_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].err = "", ![t].retry = "z_lock"]
            /\ Go(t, "z_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

Z_Lock(t) == At(t, "z_lock") /\ Commit(t, ZShrink(S0(t)))

\* pipe_wait_unclaimed(): -ERESTARTNOINTR for a signal, the call restarts.
Z_WCl(t) ==
    /\ At(t, "z_wcl")
    /\ Wait(t, "rd", FALSE, p.clm = 0, ClaimedMark(p), "z_lock", "z_ret")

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
          /\ L' = [L EXCEPT ![t].err = "", ![t].retry = "z_lock"]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- waiting without blocking: epoll, poll() and SIGIO -------------------
\* epoll_wait() returns the item: ep_item_poll() runs pipe_poll() again.
E_Wait(t) ==
    /\ At(t, "e_wait") /\ ev[t]
    /\ ev' = [ev EXCEPT ![t] = FALSE]
    /\ IF PollOK(t, p) THEN Go(t, L[t].retry) /\ UNCHANGED p
       ELSE IF ReadEnd(t) THEN Go(t, "e_wait") /\ p' = ClaimedMark(p)
       ELSE Go(t, "e_mark") /\ UNCHANGED p
    /\ UNCHANGED <<L, q, sg, h>>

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
       ELSE IF ReadEnd(t) THEN Go(t, "e_psleep") /\ p' = ClaimedMark(p)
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
TaskStep(t) ==
    \/ Post(t) \/ Fin(t) \/ Die(t)
    \/ W_Lock(t) \/ W_Wait(t) \/ W_Wait2(t) \/ W_Relock(t) \/ W_FLock(t) \/ W_Ret(t)
    \/ (Role[t].flt = "none" /\ (W_FCopy(t) \/ W_Stk(t)))
    \/ R_Lock(t) \/ R_Wait(t) \/ R_Intr(t) \/ R_Relock(t) \/ R_FRelock(t) \/ R_Ret(t)
    \/ R_Copy(t) \/ R_2A(t) \/ R_WCl(t) \/ R_Spin(t)
    \/ D_Lock(t) \/ D_Wait(t) \/ D_WRelock(t) \/ D_Relock(t) \/ D_Ret(t)
    \/ F_Lock(t) \/ F_Wait(t) \/ F_Wait2(t) \/ F_WRelock(t) \/ F_Link(t) \/ F_Ret(t)
    \/ V_Lock(t) \/ V_Wait(t) \/ V_Wait2(t) \/ V_WRelock(t) \/ V_Link(t) \/ V_Ret(t)
    \/ T_Prep(t) \/ T_PLock(t) \/ T_Wait(t) \/ T_Wait2(t) \/ T_WRelock(t) \/ T_Lock(t)
    \/ T_Ret(t)
    \/ Z_Lock(t) \/ Z_WCl(t) \/ Z_WRs(t) \/ Z_Ret(t)
    \/ E_Wait(t) \/ E_Mark(t) \/ E_Mark2(t) \/ E_Poll(t) \/ E_PMark(t) \/ E_PMark2(t)
    \/ E_PSleep(t)
    \/ E_PDone(t) \/ E_Sig(t)

\* Steps decided by the environment, by kind.
EnvStep(t, kind) ==
    CASE kind = "begin" -> W_Begin(t) \/ R_Begin(t) \/ D_Begin(t) \/ F_Begin(t)
                           \/ V_Begin(t) \/ T_Begin(t) \/ Z_Begin(t)
      [] kind = "fault" -> (Role[t].flt # "none" /\ (W_FCopy(t) \/ W_Stk(t)))
                           \/ R_FCopy(t) \/ V_Get(t)
      [] kind = "io"    -> D_IO(t)
      [] kind = "src"   -> F_Read(t)
      [] kind = "kill"  -> Kill(t)

EnvKinds == {"begin", "fault", "io", "src", "kill"}

Finished == /\ \A t \in Tasks : pc[t] = "done"
            /\ UNCHANGED vars

Next == \/ \E t \in Tasks :
            /\ TaskStep(t) \/ \E k \in EnvKinds : EnvStep(t, k)
            /\ tog' = [tog EXCEPT ![t] = IF Parity THEN 1 - @ ELSE @]
        \/ Finished

Spec == Init /\ [][Next]_vars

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
              "r_lock", "r_intr", "r_relock", "r_copy", "r_2a", "r_frelock", "r_ret",
              "d_lock", "d_wrelock", "d_relock", "d_ret",
              "f_lock", "f_wait2", "f_wrelock", "f_link", "f_ret",
              "v_lock", "v_wait2", "v_wrelock", "v_link", "v_ret",
              "t_prep", "t_plock", "t_wait2", "t_wrelock", "t_lock", "t_ret",
              "z_lock", "z_ret", "e_mark", "e_mark2", "e_poll", "e_pmark", "e_pmark2",
              "e_pdone"}
WaitPcs == {"w_wait", "f_wait", "v_wait", "t_wait", "r_wait", "r_wcl", "d_wait", "z_wcl",
            "z_wrs"}
BeginPcs == {"w_begin", "r_begin", "d_begin", "f_begin", "v_begin", "t_begin", "z_begin"}

CanStep(t) ==
    \/ pc[t] \in AlwaysPcs
    \/ pc[t] \in WaitPcs /\ ~Asleep(t)
    \/ pc[t] \in {"w_fcopy", "w_stk"} /\ Role[t].flt = "none"
    \/ pc[t] = "r_spin" /\ (p.clm = 0 \/ p.cflt)
    \/ pc[t] \in {"e_wait", "e_psleep"} /\ ev[t]
    \/ pc[t] = "e_sig" /\ sg[t]
    \/ pc[t] = "fin" /\ (Role[t].aw => (Empty(p) \/ p.readers = 0 \/ L[t].kill))
    \/ pc[t] \in DiePcs /\ L[t].kill

CanEnv(t, k) ==
    CASE k = "begin" -> pc[t] \in BeginPcs
      [] k = "fault" -> (pc[t] \in {"r_fcopy", "v_get"}
                           \/ (pc[t] \in {"w_fcopy", "w_stk"} /\ Role[t].flt # "none"))
      [] k = "io"    -> pc[t] = "d_io"
      [] k = "src"   -> pc[t] = "f_read"
      [] k = "kill"  -> Role[t].kill /\ ~L[t].kill /\ pc[t] # "done"

Fairness ==
    \A t \in Tasks :
        /\ []<>(~CanStep(t)) \/ ([]<>(tog[t] = 0) /\ []<>(tog[t] = 1))
        /\ \A k \in EnvKinds \ Unfair : []<>(~CanEnv(t, k))

LiveSpec == Spec /\ Fairness

\* CanStep() and CanEnv() say when the actions are enabled: checked in the
\* safety configurations against what TLC computes.
CanStepOK == \A t \in Tasks : CanStep(t) <=> ENABLED TaskStep(t)
CanEnvOK == \A t \in Tasks, k \in EnvKinds : CanEnv(t, k) <=> ENABLED EnvStep(t, k)

(***************************************************************************)
(* Properties.                                                             *)
(***************************************************************************)
RECURSIVE SumRsv(_)
SumRsv(S) == IF S = {} THEN 0
             ELSE LET x == CHOOSE x \in S : TRUE IN L[x].rsv + SumRsv(S \ {x})
TypeOK ==
    /\ \A t \in Tasks : pc[t] \in STRING
    /\ p.rw \in Nat /\ p.rsv \in Nat /\ p.clm \in Nat /\ p.maxu \in Nat

\* Every unit that went in is taken out once, in order, or still in.
Integrity == Track => h.con \o Flat(p.ring) = h.ins

\* The size of the pipe is what is usable plus what is reserved, and the
\* ring never holds more than what is usable.
Accounting ==
    /\ p.maxu + p.rsv = p.slots
    /\ Len(p.ring) <= p.maxu
    /\ p.rsv = SumRsv(Tasks)

\* room_waiters is the number of tasks counted in it.
RoomWaiters == p.rw = Cardinality({t \in Tasks : L[t].cnt})

\* A claim has an owner whose snapshot is what the tail holds.
Claims ==
    /\ (p.clm = 0) <=> (p.cown = NoTask)
    /\ p.clm > 0 =>
         /\ p.clm <= Len(p.ring)
         /\ Track => \A i \in 1..Len(L[p.cown].snap) :
                       SubSeq(p.ring[i].d, 1, Len(L[p.cown].snap[i])) = L[p.cown].snap[i]

\* No check inside a step failed: staged data that didn't fit, claimed
\* data that wasn't what the owner took out, EOF with data in the pipe, a
\* write whose count doesn't match what went in or that went in in pieces.
NoBad == h.bad = {}

\* Who sleeps and what for.
KernelWait(t) == Asleep(t) /\ pc[t] \notin {"w_wait2", "f_wait2", "v_wait2", "t_wait2"}
EdgeWait(t) == \/ pc[t] = "e_wait" /\ ~ev[t]
               \/ pc[t] = "e_psleep" /\ ~ev[t]
               \/ pc[t] = "e_sig" /\ ~sg[t]
Sleeping(t) == KernelWait(t) \/ EdgeWait(t)

\* The condition the sleep is for, as the task would see it now.
WaitFor(t) ==
    CASE pc[t] \in {"w_wait", "f_wait", "v_wait", "t_wait"} -> Writable(p)
      [] pc[t] \in {"r_wait", "d_wait"} -> Readable(p)
      [] pc[t] \in {"z_wcl", "r_wcl"} -> p.clm = 0
      [] pc[t] = "z_wrs" -> ~p.rsvw
      [] pc[t] \in {"e_wait", "e_psleep", "e_sig"} ->
            IF Role[t].k = "z" THEN ResizeOK(p, Role[t].n) ELSE PollOK(t, p)
      [] OTHER -> FALSE

\* Nobody sleeps on what is there for longer than it takes the others to
\* tell: not while someone else is in a page fault or in splice I/O, which
\* may take forever.
NoLostWakeup == \A t \in Tasks : (Sleeping(t) /\ WaitFor(t)) ~> ~(Sleeping(t) /\ WaitFor(t))

\* The task gets through all it does.
Done(t) == <>(pc[t] = "done")

\* The steps that take the pipe lock: every action whose step is Commit().
LockPcs == {"w_lock", "w_relock", "w_flock", "r_lock", "r_relock", "r_2a", "r_frelock",
            "d_lock", "d_wrelock", "d_relock", "f_lock", "f_wrelock", "f_link",
            "v_lock", "v_wrelock", "v_link", "t_plock", "t_wrelock", "t_lock", "z_lock"}

\* No locked step touches user memory: a write's units leave its iov only in
\* the copies without the lock, and units reach a reader only in the steps
\* that take out what it claimed and copied without the lock.
EveryCopyUnlocked ==
    [][\A t \in Tasks :
         pc[t] \in LockPcs /\ pc'[t] # pc[t] =>
            /\ Len(L'[t].src) >= Len(L[t].src)
            /\ (pc[t] \notin {"r_2a", "r_frelock", "d_relock"} => h'.con = h.con)]_vars

\* While a read may sit in a page fault, its claim holds nothing it has
\* copied already: that room is out of the pipe and the writers were told.
CopiedNotHeld == \A t \in Tasks : pc[t] = "r_fcopy" => L[t].cpd0 = 0

\* An O_NONBLOCK read() gets -EAGAIN only from an empty pipe.
EagainStep(t) == Role[t].k = "r" /\ L'[t].err = "EAGAIN" /\ L[t].err # "EAGAIN"
NoEagainWithData == [][\A t \in Tasks : EagainStep(t) => Empty(p)]_vars
\* ... or from a pipe whose tail is claimed by someone who may block.
NoEagainBehindCopy == [][\A t \in Tasks : EagainStep(t) => Empty(p) \/ p.cflt]_vars

\* An O_NONBLOCK read() doesn't wait for others for longer than their
\* copies without faults take.
NonblockReturns ==
    \A t \in Tasks : Role[t].k = "r" /\ Role[t].nb =>
        ((pc[t] \in {"r_wcl", "r_spin"}) ~> (pc[t] \notin {"r_wcl", "r_spin"}))


(***************************************************************************)
(* Witnesses: each says that something never happens and has to fail, so *)
(* that the passing configurations are known to reach it.                  *)
(***************************************************************************)
NeverWriteFault == \A t \in Tasks : pc[t] # "w_fcopy"
\* A write copies while another one links.
NeverWriteReserved ==
    ~\E t1, t2 \in Tasks : t1 # t2 /\ pc[t1] = "w_fcopy" /\ L[t1].rsv > 0 /\ pc[t2] = "w_flock"
NeverR2a == \A t \in Tasks : pc[t] # "r_2a"
NeverSmall == \A t \in Tasks : pc[t] # "w_stk"
\* An O_NONBLOCK read is turned away from data by a claim, waits for one or
\* spins on one.
NeverNbTurnedAway == ~\E t \in Tasks : Role[t].nb /\ Role[t].k = "r" /\ pc[t] = "r_ret"
                                       /\ L[t].err = "EAGAIN" /\ ~Empty(p)
NeverNbWaitsForClaim == \A t \in Tasks : pc[t] # "r_wcl"
NeverNbSpins == \A t \in Tasks : pc[t] # "r_spin"
NeverMergeRevert == \A t \in Tasks : ~L[t].mrev
NeverVmsGet == \A t \in Tasks : ~(pc[t] = "v_get" /\ L[t].rsv > 0)
\* A writer sleeps for room while another one's fault holds the room it
\* reserved: the room isn't there for the sleeper until that copy is done.
NeverWaitsBehindFault ==
    ~\E t1, t2 \in Tasks : /\ pc[t1] \in {"w_fcopy", "w_flock"} /\ L[t1].rsv > 0
                           /\ Asleep(t2) /\ pc[t2] = "w_wait"
NeverBatch == \A t \in Tasks : pc[t] # "r_fcopy"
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

=============================================================================
