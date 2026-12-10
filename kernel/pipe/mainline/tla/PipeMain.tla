------------------------------ MODULE PipeMain ------------------------------
(***************************************************************************)
(* Who gets the room in a pipe in mainline: fs/pipe.c, fs/splice.c and     *)
(* include/linux/pipe_fs_i.h at 55b53566aca7 (the same as in v7.4-rc5),    *)
(* include/linux/wait.h, kernel/sched/wait.c and kernel/locking/mutex.c   *)
(* at 55b53566aca7.  It is made for one question: does a task that sleeps  *)
(* for room get it next to a splice() into the same pipe in a loop.        *)
(*                                                                         *)
(* - write() (anon_pipe_write()) sleeps for room in an exclusive wait on   *)
(*   wr_wait and takes the pipe lock again once pipe_writable() saw room.  *)
(*   The copy of a page may fault with the pipe locked.                    *)
(* - splice() into the pipe (splice_file_to_pipe()), vmsplice()            *)
(*   (vmsplice_to_pipe()) and tee() into the pipe (link_pipe() and         *)
(*   opipe_prep()) sleep for room in pipe_wait_writable(): unlock, a       *)
(*   non-exclusive wait, lock.                                             *)
(* - splice() into the pipe holds the pipe lock across do_splice_read():   *)
(*   the read from its source is a step of its own with the lock held.     *)
(* - read() (anon_pipe_read()) wakes one exclusive and every non-exclusive *)
(*   waiter on wr_wait once it took a buffer out of a full pipe.           *)
(*                                                                         *)
(* The pipe lock is a variable, lk its owner.  FIFO = FALSE: whoever is at *)
(* a step that takes the lock while it is free may take it.  FIFO = TRUE:  *)
(* a task that finds it taken queues on it, the unlock hands it to the     *)
(* first one queued and nobody gets past the queue.  That is fairer than   *)
(* kernel/locking/mutex.c, see README.md.                                  *)
(***************************************************************************)
EXTENDS Naturals, Integers, Sequences, FiniteSets, TLC

CONSTANTS
    Tasks,      \* the tasks
    Role,       \* Role[t]: what task t does, see RoleOK
    Slots0,     \* pipe->max_usage
    Unfair,     \* the kinds of environment steps that may never happen:
                \* "begin", "src", "fault"
    Parity,     \* keep tog, which the fairness of LiveSpec needs
    FIFO        \* the pipe lock goes to the tasks queued on it in order

VARIABLES
    pc,     \* pc[t]: where task t is
    L,      \* L[t]: the locals of task t
    p,      \* the pipe
    q,      \* the wait queues rd_wait and wr_wait
    lk,     \* who holds the pipe lock
    mq,     \* FIFO: the tasks queued on the pipe lock, first one first
    tog     \* tog[t] flips with every step of t, see Fairness

vars == <<pc, L, p, q, lk, mq, tog>>

NoTask == "-"
Min(a, b) == IF a < b THEN a ELSE b
Range(s) == {s[i] : i \in DOMAIN s}

(***************************************************************************)
(* What a task does.                                                       *)
(*   k     "w" write(), "r" read(), "f" splice() into the pipe from a      *)
(*         source that always has data, "v" vmsplice(), "t" tee() into    *)
(*         the pipe from another pipe that always has data                 *)
(*   n     units per call; a unit is a buffer and takes a slot             *)
(*   ops   calls; 0 for "r": until EOF                                     *)
(*   loop  the task never stops                                            *)
(*   sock  "f": the source is a socket and may return less than the room  *)
(*         it gets; a file fills that room                                 *)
(*   flt   "w": "slow", the copy of a page may fault with the pipe locked *)
(***************************************************************************)
Kinds == {"w", "r", "f", "v", "t"}
RoleOK == \A t \in Tasks : Role[t].k \in Kinds
ReadEnd(t) == Role[t].k = "r"
WriteEnd(t) == Role[t].k \in {"w", "f", "v", "t"}

(***************************************************************************)
(* The pipe: n buffers in the ring, max_usage, the reader and writer       *)
(* counts.                                                                 *)
(***************************************************************************)
Empty(pp) == pp.n = 0
Full(pp) == pp.n >= pp.maxu
Room(pp) == IF pp.n < pp.maxu THEN pp.maxu - pp.n ELSE 0
\* pipe_writable() and pipe_readable(): what the waits look at.
Writable(pp) == ~Full(pp) \/ pp.readers = 0
Readable(pp) == ~Empty(pp) \/ pp.writers = 0

(***************************************************************************)
(* Wait queues.  ne: tasks asleep in a non-exclusive wait, ex: tasks       *)
(* asleep in an exclusive wait in the order they queued.  A wakeup takes   *)
(* the tasks it wakes off the queue (autoremove_wake_function()).          *)
(***************************************************************************)
Q0 == [ne |-> {}, ex |-> <<>>]
OnQ(Q, t) == t \in Q.ne \/ t \in Range(Q.ex)
Asleep(t) == OnQ(q.rd, t) \/ OnQ(q.wr, t)
AfterWake(Q, all) ==
    [Q EXCEPT !.ne = {}, !.ex = IF all \/ Q.ex = <<>> THEN <<>> ELSE Tail(Q.ex)]
Enq(qq, qn, t, ex) ==
    IF ex THEN [qq EXCEPT ![qn].ex = Append(@, t)]
    ELSE [qq EXCEPT ![qn].ne = @ \cup {t}]

\* Wakeups, as a set of tags:
\*   "rd1"/"wr1"  wake_up_interruptible{,_sync}_poll(): every non-exclusive
\*                waiter and one exclusive one (__wake_up_common())
\*   "rdA"/"wrA"  wake_up_interruptible_all()
Wakes(qq, W) ==
    LET rdA == "rdA" \in W
        rdH == rdA \/ "rd1" \in W
        wrA == "wrA" \in W
        wrH == wrA \/ "wr1" \in W
    IN [rd |-> IF rdH THEN AfterWake(qq.rd, rdA) ELSE qq.rd,
        wr |-> IF wrH THEN AfterWake(qq.wr, wrA) ELSE qq.wr]

(***************************************************************************)
(* Locals: the same record for every task.                                 *)
(*   left  units still to go: to write, to add, to read                   *)
(*   wem   was_empty of anon_pipe_write(), wnw its wake_next_writer        *)
(*   wwr   wake_writer of anon_pipe_read(), wnr its wake_next_reader       *)
(*   fk    the next page this write copies faults                         *)
(*   slp   the task went to sleep in its wait and hasn't looked since      *)
(*   post  the wakeups after the unlock, after where to go then            *)
(***************************************************************************)
L0 == [op |-> 0, left |-> 0, ret |-> 0, err |-> "", wem |-> FALSE,
       wnw |-> FALSE, wwr |-> FALSE, wnr |-> FALSE, fk |-> FALSE,
       slp |-> FALSE, post |-> {}, after |-> ""]

BeginPc(t) == CASE Role[t].k = "w" -> "w_begin"
                [] Role[t].k = "r" -> "r_begin"
                [] Role[t].k = "f" -> "f_begin"
                [] Role[t].k = "v" -> "v_begin"
                [] Role[t].k = "t" -> "t_begin"

\* Where the steps are.
AlwaysPcs == {"post", "w_cont", "w_ret", "r_ret", "f_ret", "v_ret", "t_prep", "t_ret"}
LockPcs == {"w_lock", "w_relock", "r_lock", "r_relock", "f_lock", "f_relock",
            "v_lock", "v_relock", "t_plock", "t_wrelock", "t_lock", "fin"}
WaitPcs == {"w_wait", "r_wait", "f_wait", "v_wait", "t_wait"}
BeginPcs == {"w_begin", "r_begin", "f_begin", "v_begin", "t_begin"}
HeldPcs == {"w_fault", "w_cont", "f_read"}
\* The waits for room of the tasks the question is about.
RoomPcs == {"w_wait", "v_wait", "t_wait"}

Init ==
    /\ pc = [t \in Tasks |-> BeginPc(t)]
    /\ L = [t \in Tasks |-> L0]
    /\ p = [n |-> 0, maxu |-> Slots0,
            readers |-> Cardinality({t \in Tasks : ReadEnd(t)}),
            writers |-> Cardinality({t \in Tasks : WriteEnd(t)})]
    /\ q = [rd |-> Q0, wr |-> Q0]
    /\ lk = NoTask
    /\ mq = <<>>
    /\ tog = [t \in Tasks |-> 0]

(***************************************************************************)
(* The pipe lock.  A step that takes it is enabled when LockFree(t).  With *)
(* FIFO a task that finds it taken queues (Queue), and giving it up hands  *)
(* it to the first one queued (__mutex_handoff() for every waiter).        *)
(***************************************************************************)
LockFree(t) == IF FIFO THEN lk = t \/ (lk = NoTask /\ mq = <<>>) ELSE lk = NoTask

(***************************************************************************)
(* A locked section runs on a record s: the pipe, the locals of the task,  *)
(* wakeups done with the pipe locked, where the task goes next and whether *)
(* it keeps the lock.  Wakeups done after the unlock go into s.l.post and  *)
(* are done by Post.                                                       *)
(***************************************************************************)
S0(t) == [t |-> t, p |-> p, l |-> L[t], now |-> {}, nxt |-> pc[t], hold |-> FALSE]

\* Unlock, go to "post" for the wakeups W, then to after.
Unlock(s, W, after) == [s EXCEPT !.l.post = W, !.l.after = after, !.nxt = "post",
                                 !.hold = FALSE]
\* Go on to nxt with the pipe lock held.
Hold(s, nxt) == [s EXCEPT !.nxt = nxt, !.hold = TRUE]

Commit(t, s) ==
    /\ p' = s.p
    /\ L' = [L EXCEPT ![t] = s.l]
    /\ pc' = [pc EXCEPT ![t] = s.nxt]
    /\ q' = Wakes(q, s.now)
    /\ IF s.hold THEN lk' = t /\ mq' = mq
       ELSE IF mq # <<>> THEN lk' = Head(mq) /\ mq' = Tail(mq)
       ELSE lk' = NoTask /\ mq' = mq

(***************************************************************************)
(* write(): anon_pipe_write(), fs/pipe.c:464-633.  No merging into the     *)
(* last buffer: what the pipe holds next to it never takes merges.         *)
(***************************************************************************)
\* out: wake_next_writer only while there is room.
WOut(s) ==
    Unlock(s, (IF s.l.wem THEN {"rd1"} ELSE {})
              \cup (IF s.l.wnw /\ ~Full(s.p) THEN {"wr1"} ELSE {}), "w_ret")

\* The loop: no readers, room, or unlock, wake the readers if the pipe was
\* empty and sleep.  A page whose copy faults goes to "w_fault" with the
\* pipe locked.
RECURSIVE WLoop(_)
WLoop(s) ==
    IF s.p.readers = 0 THEN WOut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EPIPE" ELSE @])
    ELSE IF Full(s.p) THEN Unlock(s, IF s.l.wem THEN {"rd1"} ELSE {}, "w_wait")
    ELSE IF s.l.fk THEN Hold([s EXCEPT !.l.fk = FALSE], "w_fault")
    ELSE LET s1 == [s EXCEPT !.p.n = @ + 1, !.l.left = @ - 1, !.l.ret = @ + 1]
         IN IF s1.l.left = 0 THEN WOut(s1) ELSE WLoop(s1)

\* anon_pipe_prefill_and_lock(), the check for readers, was_empty.
WStart(s, fk) ==
    IF s.p.readers = 0 THEN WOut([s EXCEPT !.l.err = "EPIPE"])
    ELSE WLoop([s EXCEPT !.l.wem = Empty(s.p), !.l.fk = fk])

\* After the wait: mutex_lock(), was_empty anew, wake_next_writer.
WRelock(s, fk) == WLoop([s EXCEPT !.l.wem = Empty(s.p), !.l.wnw = TRUE, !.l.fk = fk])

\* The fault is over, the copy completes and the page goes in.
WCont(s) ==
    LET s1 == [s EXCEPT !.p.n = @ + 1, !.l.left = @ - 1, !.l.ret = @ + 1]
    IN IF s1.l.left = 0 THEN WOut(s1) ELSE WLoop(s1)

(***************************************************************************)
(* read(): anon_pipe_read(), fs/pipe.c:301-437.  wake_writer is set when   *)
(* a buffer goes from a full pipe.                                         *)
(***************************************************************************)
ROut(s) ==
    Unlock([s EXCEPT !.l.wwr = FALSE, !.l.wnr = FALSE],
           (IF s.l.wwr THEN {"wr1"} ELSE {})
           \cup (IF s.l.wnr /\ ~Empty(s.p) THEN {"rd1"} ELSE {}), "r_ret")

RECURSIVE RLoop(_)
RLoop(s) ==
    IF ~Empty(s.p) THEN
        LET s1 == [s EXCEPT !.l.wwr = @ \/ Full(s.p), !.p.n = @ - 1,
                            !.l.ret = @ + 1, !.l.left = @ - 1]
        IN IF s1.l.left = 0 \/ Empty(s1.p) THEN ROut(s1) ELSE RLoop(s1)
    ELSE IF s.p.writers = 0 \/ s.l.ret > 0 THEN ROut(s)
    ELSE Unlock(s, {}, "r_wait")

(***************************************************************************)
(* splice() into the pipe: splice_file_to_pipe(), fs/splice.c:1235-1250,   *)
(* and wait_for_space(), fs/splice.c:1214-1229.  Room: do_splice_read()    *)
(* with the pipe locked, "f_read".                                         *)
(***************************************************************************)
FSpace(s) ==
    IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, "f_ret")
    ELSE IF Full(s.p) THEN Unlock(s, {}, "f_wait")
    ELSE Hold(s, "f_read")

(***************************************************************************)
(* vmsplice(): vmsplice_to_pipe(), fs/splice.c:1487-1509: wait_for_space() *)
(* and iter_to_pipe(), which adds pages while there is room.               *)
(***************************************************************************)
VSpace(s) ==
    IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, "v_ret")
    ELSE IF Full(s.p) THEN Unlock(s, {}, "v_wait")
    ELSE LET k == Min(s.l.left, Room(s.p))
         IN Unlock([s EXCEPT !.p.n = @ + k, !.l.left = @ - k, !.l.ret = @ + k],
                   {"rd1"}, "v_ret")

(***************************************************************************)
(* tee() into the pipe: link_pipe(), fs/splice.c:1795-1899.  opipe_prep()  *)
(* looks without the lock; if the pipe is full it waits with it.  The      *)
(* other pipe always has data, ipipe_prep() is left out.                   *)
(***************************************************************************)
\* opipe_prep() with the lock: while full, pipe_wait_writable(); then unlock.
TPrep(s) ==
    IF ~Full(s.p) THEN Unlock(s, {}, "t_lock")
    ELSE IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, "t_ret")
    ELSE Unlock(s, {}, "t_wait")

\* pipe_double_lock() and the loop of link_pipe().
RECURSIVE TLinkLoop(_)
TLinkLoop(s) ==
    IF s.p.readers = 0 THEN
        Unlock([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EPIPE" ELSE @],
               IF s.l.ret > 0 THEN {"rd1"} ELSE {}, "t_ret")
    ELSE IF Full(s.p) THEN
        IF s.l.ret > 0 THEN Unlock(s, {"rd1"}, "t_ret")
        ELSE Unlock(s, {}, "t_prep")    \* raced: unlock both, goto retry
    ELSE LET s1 == [s EXCEPT !.p.n = @ + 1, !.l.ret = @ + 1, !.l.left = @ - 1]
         IN IF s1.l.left = 0 THEN Unlock(s1, {"rd1"}, "t_ret") ELSE TLinkLoop(s1)

(***************************************************************************)
(* The actions.                                                            *)
(***************************************************************************)
At(t, l) == pc[t] = l
Go(t, l) == pc' = [pc EXCEPT ![t] = l]
Env(kind) == TRUE   \* a marker for the environment steps, see EnvStep()
More(t) == Role[t].loop \/ Role[t].ops = 0 \/ L[t].op < Role[t].ops
NextOp(t) == IF Role[t].loop \/ Role[t].ops = 0 THEN L[t].op ELSE L[t].op + 1

\* The wakeups after an unlock.
Post(t) ==
    /\ At(t, "post")
    /\ q' = Wakes(q, L[t].post)
    /\ L' = [L EXCEPT ![t].post = {}]
    /\ Go(t, L[t].after)
    /\ UNCHANGED <<p, lk, mq>>

\* wait_event_interruptible{,_exclusive}(): the first look, prepare_to_
\* wait_event() and the look after it are one step, the task is on the
\* queue before it looks.  Woken up, ___wait_event() looks once more before
\* it queues again (the look after cmd at 55b53566aca7).
Wait(t, qn, ex, ok, okpc) ==
    /\ ~Asleep(t)
    /\ IF L[t].slp THEN
          /\ L' = [L EXCEPT ![t].slp = FALSE]
          /\ IF ok THEN Go(t, okpc) ELSE UNCHANGED pc
          /\ UNCHANGED q
       ELSE IF ok THEN Go(t, okpc) /\ UNCHANGED <<q, L>>
       ELSE /\ q' = Enq(q, qn, t, ex)
            /\ L' = [L EXCEPT ![t].slp = TRUE]
            /\ UNCHANGED pc
    /\ UNCHANGED <<p, lk, mq>>

\* FIFO: the lock is taken, queue on it (the wait list of the mutex).
Queue(t) ==
    /\ FIFO /\ pc[t] \in LockPcs
    /\ lk # NoTask /\ lk # t /\ t \notin Range(mq)
    /\ mq' = Append(mq, t)
    /\ UNCHANGED <<pc, L, p, q, lk>>

\* Close: pipe_release() takes the pipe lock and, if one side is gone now,
\* wakes everybody with it held.
Fin(t) ==
    /\ At(t, "fin") /\ LockFree(t)
    /\ LET pp == [p EXCEPT !.readers = @ - (IF ReadEnd(t) THEN 1 ELSE 0),
                           !.writers = @ - (IF WriteEnd(t) THEN 1 ELSE 0)]
           wake == (pp.readers = 0) # (pp.writers = 0)
       IN Commit(t, [S0(t) EXCEPT !.p = pp, !.now = IF wake THEN {"rdA", "wrA"} ELSE {},
                                   !.nxt = "done"])

\* ---- write() ----------------------------------------------------------
W_Begin(t) ==
    /\ At(t, "w_begin") /\ Env("begin")
    /\ IF More(t)
       THEN /\ L' = [L EXCEPT ![t].left = Role[t].n, ![t].ret = 0, ![t].err = "",
                              ![t].wem = FALSE, ![t].wnw = FALSE, ![t].op = NextOp(t)]
            /\ Go(t, "w_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, lk, mq>>

FaultChoices(t) == IF Role[t].flt = "slow" THEN {FALSE, TRUE} ELSE {FALSE}

W_Lock(t) ==
    /\ At(t, "w_lock") /\ LockFree(t)
    /\ \E fk \in FaultChoices(t) : Commit(t, WStart(S0(t), fk))

W_Wait(t) == At(t, "w_wait") /\ Wait(t, "wr", TRUE, Writable(p), "w_relock")

W_Relock(t) ==
    /\ At(t, "w_relock") /\ LockFree(t)
    /\ \E fk \in FaultChoices(t) : Commit(t, WRelock(S0(t), fk))

\* The page fault in copy_page_from_iter(), with the pipe locked.
W_Fault(t) ==
    /\ At(t, "w_fault") /\ Env("fault")
    /\ Go(t, "w_cont")
    /\ UNCHANGED <<L, p, q, lk, mq>>

W_Cont(t) == At(t, "w_cont") /\ lk = t /\ Commit(t, WCont(S0(t)))

W_Ret(t) ==
    /\ At(t, "w_ret")
    /\ Go(t, IF L[t].err = "EPIPE" THEN "fin" ELSE "w_begin")
    /\ UNCHANGED <<L, p, q, lk, mq>>

\* ---- read() -----------------------------------------------------------
R_Begin(t) ==
    /\ At(t, "r_begin") /\ Env("begin")
    /\ IF More(t)
       THEN /\ L' = [L EXCEPT ![t].left = Role[t].n, ![t].ret = 0, ![t].err = "",
                              ![t].wwr = FALSE, ![t].wnr = FALSE, ![t].op = NextOp(t)]
            /\ Go(t, "r_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, lk, mq>>

R_Lock(t) == At(t, "r_lock") /\ LockFree(t) /\ Commit(t, RLoop(S0(t)))

R_Wait(t) == At(t, "r_wait") /\ Wait(t, "rd", TRUE, Readable(p), "r_relock")

\* wake_next_reader = true, mutex_lock(), the loop.
R_Relock(t) ==
    /\ At(t, "r_relock") /\ LockFree(t)
    /\ Commit(t, RLoop([S0(t) EXCEPT !.l.wnr = TRUE]))

\* 0: EOF.
R_Ret(t) ==
    /\ At(t, "r_ret")
    /\ Go(t, IF L[t].ret = 0 THEN "fin" ELSE "r_begin")
    /\ UNCHANGED <<L, p, q, lk, mq>>

\* ---- splice() into the pipe ---------------------------------------------
F_Begin(t) ==
    /\ At(t, "f_begin") /\ Env("begin")
    /\ IF More(t)
       THEN /\ L' = [L EXCEPT ![t].left = Role[t].n, ![t].ret = 0, ![t].err = "",
                              ![t].op = NextOp(t)]
            /\ Go(t, "f_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, lk, mq>>

F_Lock(t) == At(t, "f_lock") /\ LockFree(t) /\ Commit(t, FSpace(S0(t)))

\* pipe_wait_writable(): pipe_unlock(), wait_event_interruptible(),
\* pipe_lock().
F_Wait(t) == At(t, "f_wait") /\ Wait(t, "wr", FALSE, Writable(p), "f_relock")

F_Relock(t) == At(t, "f_relock") /\ LockFree(t) /\ Commit(t, FSpace(S0(t)))

\* do_splice_read() with the pipe locked: up to the room, a unit a buffer
\* (tcp_splice_read() -> splice_to_pipe() stops at a full pipe); a socket
\* may bring less.  Then pipe_unlock() and wakeup_pipe_readers().
F_Read(t) ==
    /\ At(t, "f_read") /\ Env("src") /\ lk = t
    /\ LET most == Min(L[t].left, Room(p))
       IN \E k \in (IF Role[t].sock THEN 1..most ELSE {most}) :
            Commit(t, Unlock([S0(t) EXCEPT !.p.n = @ + k, !.l.ret = k], {"rd1"}, "f_ret"))

F_Ret(t) ==
    /\ At(t, "f_ret")
    /\ Go(t, IF L[t].err = "EPIPE" THEN "fin" ELSE "f_begin")
    /\ UNCHANGED <<L, p, q, lk, mq>>

\* ---- vmsplice() to the pipe ---------------------------------------------
V_Begin(t) ==
    /\ At(t, "v_begin") /\ Env("begin")
    /\ IF More(t)
       THEN /\ L' = [L EXCEPT ![t].left = Role[t].n, ![t].ret = 0, ![t].err = "",
                              ![t].op = NextOp(t)]
            /\ Go(t, "v_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, lk, mq>>

V_Lock(t) == At(t, "v_lock") /\ LockFree(t) /\ Commit(t, VSpace(S0(t)))

V_Wait(t) == At(t, "v_wait") /\ Wait(t, "wr", FALSE, Writable(p), "v_relock")

V_Relock(t) == At(t, "v_relock") /\ LockFree(t) /\ Commit(t, VSpace(S0(t)))

\* A short count: the caller goes on with the rest.
V_Ret(t) ==
    /\ At(t, "v_ret")
    /\ Go(t, IF L[t].err = "EPIPE" THEN "fin"
             ELSE IF L[t].left > 0 THEN "v_lock" ELSE "v_begin")
    /\ UNCHANGED <<L, p, q, lk, mq>>

\* ---- tee() into the pipe ------------------------------------------------
T_Begin(t) ==
    /\ At(t, "t_begin") /\ Env("begin")
    /\ IF More(t)
       THEN /\ L' = [L EXCEPT ![t].left = Role[t].n, ![t].ret = 0, ![t].err = "",
                              ![t].op = NextOp(t)]
            /\ Go(t, "t_prep")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, lk, mq>>

\* opipe_prep(): the look without the lock.
T_Prep(t) ==
    /\ At(t, "t_prep")
    /\ Go(t, IF ~Full(p) THEN "t_lock" ELSE "t_plock")
    /\ UNCHANGED <<L, p, q, lk, mq>>

T_PLock(t) == At(t, "t_plock") /\ LockFree(t) /\ Commit(t, TPrep(S0(t)))

T_Wait(t) == At(t, "t_wait") /\ Wait(t, "wr", FALSE, Writable(p), "t_wrelock")

T_WRelock(t) == At(t, "t_wrelock") /\ LockFree(t) /\ Commit(t, TPrep(S0(t)))

T_Lock(t) ==
    /\ At(t, "t_lock") /\ LockFree(t)
    /\ Commit(t, TLinkLoop([S0(t) EXCEPT !.l.ret = 0]))

\* A short count: the caller goes on with the rest.
T_Ret(t) ==
    /\ At(t, "t_ret")
    /\ Go(t, IF L[t].err = "EPIPE" THEN "fin"
             ELSE IF L[t].left > 0 THEN "t_prep" ELSE "t_begin")
    /\ UNCHANGED <<L, p, q, lk, mq>>

(***************************************************************************)
(* The specification.                                                      *)
(***************************************************************************)
TaskStep(t) ==
    \/ Post(t) \/ Fin(t) \/ Queue(t)
    \/ W_Lock(t) \/ W_Wait(t) \/ W_Relock(t) \/ W_Cont(t) \/ W_Ret(t)
    \/ R_Lock(t) \/ R_Wait(t) \/ R_Relock(t) \/ R_Ret(t)
    \/ F_Lock(t) \/ F_Wait(t) \/ F_Relock(t) \/ F_Ret(t)
    \/ V_Lock(t) \/ V_Wait(t) \/ V_Relock(t) \/ V_Ret(t)
    \/ T_Prep(t) \/ T_PLock(t) \/ T_Wait(t) \/ T_WRelock(t) \/ T_Lock(t) \/ T_Ret(t)

EnvStep(t, kind) ==
    CASE kind = "begin" -> W_Begin(t) \/ R_Begin(t) \/ F_Begin(t) \/ V_Begin(t)
                           \/ T_Begin(t)
      [] kind = "src"   -> F_Read(t)
      [] kind = "fault" -> W_Fault(t)

EnvKinds == {"begin", "src", "fault"}

Finished == /\ \A t \in Tasks : pc[t] = "done"
            /\ UNCHANGED vars

Next == \/ \E t \in Tasks :
            /\ TaskStep(t) \/ \E k \in EnvKinds : EnvStep(t, k)
            /\ tog' = [tog EXCEPT ![t] = IF Parity THEN 1 - @ ELSE @]
        \/ Finished

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* Fairness, written out as in Pipe.tla of kernel/pipe/unlocked-io:        *)
(* CanStep(t) is exactly when a step of t is enabled and t takes           *)
(* infinitely many steps iff tog[t] flips infinitely often (an environment *)
(* step is always followed by a step of t's own).                         *)
(*                                                                         *)
(* WFair: every step of a task is weakly fair, as in Pipe.tla.  Here the   *)
(* lock can be held across steps, so a task can also be kept from it for   *)
(* ever.  SFair: every step of a task is strongly fair, which rules that   *)
(* out: a task that can take the lock infinitely often takes it.           *)
(***************************************************************************)
CanStep(t) ==
    \/ pc[t] \in AlwaysPcs
    \/ pc[t] \in WaitPcs /\ ~Asleep(t)
    \/ pc[t] \in LockPcs /\ (LockFree(t) \/ (FIFO /\ lk # NoTask /\ lk # t
                                              /\ t \notin Range(mq)))

CanEnv(t, k) ==
    CASE k = "begin" -> pc[t] \in BeginPcs
      [] k = "src"   -> pc[t] = "f_read"
      [] k = "fault" -> pc[t] = "w_fault"

WFair ==
    \A t \in Tasks :
        /\ []<>(~CanStep(t)) \/ ([]<>(tog[t] = 0) /\ []<>(tog[t] = 1))
        /\ \A k \in EnvKinds \ Unfair : []<>(~CanEnv(t, k))

SFair ==
    \A t \in Tasks :
        /\ <>[](~CanStep(t)) \/ ([]<>(tog[t] = 0) /\ []<>(tog[t] = 1))
        /\ \A k \in EnvKinds \ Unfair : []<>(~CanEnv(t, k))

LiveSpec == Spec /\ WFair
LiveSpecSF == Spec /\ SFair

\* CanStep() and CanEnv() say when the actions are enabled: checked against
\* what TLC computes.
CanStepOK == \A t \in Tasks : CanStep(t) <=> ENABLED TaskStep(t)
CanEnvOK == \A t \in Tasks, k \in EnvKinds : CanEnv(t, k) <=> ENABLED EnvStep(t, k)

(***************************************************************************)
(* Properties.                                                             *)
(***************************************************************************)
TypeOK ==
    /\ p.n \in 0..p.maxu
    /\ lk \in Tasks \cup {NoTask}
    /\ \A t \in Tasks : pc[t] \in STRING

\* Who holds the lock is where the code holds it; the queue is sane.
\* The rule of the spinlock design (kernel/pipe/spinlock), for the comparison:
\* nobody sits at a step that may sleep for ever, a page fault or the read
\* of a splice's source, with the pipe lock held.  Mainline does.
NoSleepLocked == \A t \in Tasks : pc[t] \in {"w_fault", "f_read"} => lk # t

LockInv ==
    /\ \A t \in Tasks : pc[t] \in HeldPcs => lk = t
    /\ lk # NoTask => (pc[lk] \in HeldPcs \/ (FIFO /\ pc[lk] \in LockPcs))
    /\ ~FIFO => mq = <<>>
    /\ lk = NoTask => mq = <<>>
    /\ Len(mq) = Cardinality(Range(mq))
    /\ \A i \in DOMAIN mq : pc[mq[i]] \in LockPcs /\ mq[i] # lk

\* A blocking write() that returns without an error wrote all of it.
NoBad == \A t \in Tasks : (pc[t] = "w_ret" /\ L[t].err = "") => L[t].ret = Role[t].n

\* Who sleeps and what for.
Sleeping(t) == Asleep(t)
WaitFor(t) ==
    CASE pc[t] \in {"w_wait", "f_wait", "v_wait", "t_wait"} -> Writable(p)
      [] pc[t] = "r_wait" -> Readable(p)
      [] OTHER -> FALSE

\* Nobody sleeps on what is there for longer than it takes to be told.
NoLostWakeup == \A t \in Tasks : (Sleeping(t) /\ WaitFor(t)) ~> ~(Sleeping(t) /\ WaitFor(t))

\* The task gets through all it does.
Done(t) == <>(pc[t] = "done")

(***************************************************************************)
(* Witnesses: each says that something never happens and has to fail, so  *)
(* that the configurations are known to reach it.                          *)
(***************************************************************************)
NeverSleepsForRoom == \A t \in Tasks : ~(Asleep(t) /\ pc[t] \in RoomPcs)
NeverWokenForRoom == \A t \in Tasks : ~(pc[t] \in RoomPcs /\ ~Asleep(t) /\ L[t].slp)
\* Woken up for room and the room is gone before it looks.
NeverWokenToNothing ==
    \A t \in Tasks : ~(pc[t] \in RoomPcs /\ ~Asleep(t) /\ L[t].slp /\ ~Writable(p))
\* Woken up, it saw room and the lock is taken: it waits for the lock.
NeverWaitsForLock == \A t \in Tasks : ~(pc[t] \in LockPcs /\ lk # NoTask /\ lk # t)
NeverQueued == mq = <<>>
NeverSpliceRead == \A t \in Tasks : pc[t] # "f_read"
NeverFault == \A t \in Tasks : pc[t] # "w_fault"
\* A sleeper for room that saw room loses it before it has the lock.
NeverLosesRoom ==
    \A t \in Tasks : ~(pc[t] \in {"w_relock", "v_relock", "t_wrelock"} /\ Full(p))

=============================================================================
