------------------------------- MODULE PipeBase -------------------------------
(***************************************************************************)
(* The base: mainline 55b53566aca7, whose fs/pipe.c, fs/splice.c and       *)
(* include/linux/pipe_fs_i.h are those of v7.4-rc5.  The pipe mutex is a   *)
(* lock that is held across what may sleep in a locked section, as the     *)
(* code holds it: the page fault of the copy of read() and write(), the    *)
(* read of a splice's source (do_splice_read()), ->write_iter() of a       *)
(* splice out of the pipe and getting the pages of vmsplice().  Whoever    *)
(* else wants the lock waits for it, not killable (mutex_lock()), close()  *)
(* and O_NONBLOCK callers included.  No claims, no reservations, no marks: *)
(* those fields of the state keep their initial values.  README.md maps    *)
(* every action to the code with the line numbers of 55b53566aca7.         *)
(***************************************************************************)
EXTENDS PipeCommon

\* The steps that take the pipe mutex, and the places where its holder keeps
\* it across a step: a task at one of HeldPcs holds the mutex.
LockPcs == {"w_lock", "w_relock", "r_lock", "r_relock", "d_lock", "d_wrelock",
            "f_lock", "f_wrelock", "v_lock", "v_wrelock", "t_plock", "t_wrelock",
            "t_lock", "z_lock", "fin", "x_lock", "q_lock", "o_lock", "o_relock", "k_ilock", "k_lock"}
HeldPcs == {"hs", "w_fault", "w_cont", "r_fault", "r_cont", "d_io", "d_relock",
            "f_read", "f_link", "v_get", "v_link", "r_conf", "r_ccont", "d_conf", "d_ccont"}
\* The steps of a holder that may sleep for long.
SleepPcs == {"w_fault", "r_fault", "d_io", "f_read", "v_get"}
LockFree(t) == ~\E u \in Tasks : u # t /\ pc[u] \in HeldPcs
\* one task's part of it: the liveness check can take one task at a time
NoLostWakeupOf(t) == SleepsOn(t, LockFree(t)) ~> ~SleepsOn(t, LockFree(t))
NoLostWakeup == \A t \in Tasks : NoLostWakeupOf(t)

\* EPOLLET readers make every write wake the readers (pseudo_edgetrigger,
\* pipe_poll() fs/pipe.c:707-708, anon_pipe_write() 628).
PseudoET == \E u \in Tasks : ReadEnd(u) /\ Role[u].ew = "epoll"

\* Copies that may fault in one lock hold: how many go through before one
\* faults, -1 none.
FaultChoices(t) == IF Role[t].flt = "none" THEN {-1} ELSE -1..(Slots0 + 1)

(***************************************************************************)
(* write(): anon_pipe_write() fs/pipe.c:464-633.                           *)
(***************************************************************************)
\* out: wake_next_writer only if there is room, the unlock, then the readers
\* if the pipe was empty (or an EPOLLET reader asked), SIGIO to them, the
\* next writer.
WOut(s) ==
    LET s1 == [s EXCEPT !.l.wn = @ /\ ~Full(s.p)]
    IN Unlock(s1, (IF s1.l.wem \/ PseudoET THEN {"rd1"} ELSE {}) \cup {"sigr"}
                  \cup (IF s1.l.wn THEN {"wr1"} ELSE {}), "w_ret")

\* Row 29: the first new page of the write can't be had, see NmState().
WNomemStart(s) ==
    WOut(NmState([s EXCEPT !.l.ret = 0, !.l.err = "", !.l.wn = FALSE, !.l.wem = Empty(s.p),
                           !.l.wm = 0, !.l.werr = ""]))

\* A page of the write into a new buffer, published at once (pipe->head).
WPage(s) ==
    LET k == Min(PG, Len(s.l.src))
    IN [AddBuf(s, SubSeq(s.l.src, 1, k), TRUE)
           EXCEPT !.l.src = SubSeq(@, k + 1, Len(@)), !.l.ret = @ + k]

\* The for (;;) 534-611: readers 535-541, room 544, the copy of a page with
\* page faults allowed and the mutex held 556 (fk = 0: it faults,
\* "w_fault"), the page published at once 564, or the wait 585-610.
RECURSIVE WLoop(_, _)
WLoop(s, fk) ==
    IF s.p.readers = 0 THEN WOut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EPIPE" ELSE @])
    ELSE IF ~Full(s.p) THEN
        IF fk = 0 THEN Hold(s, "w_fault")
        ELSE LET s1 == WPage(s)
             IN IF s1.l.src = <<>> THEN WOut(s1) ELSE WLoop(s1, fk - 1)
    ELSE IF Role[s.t].nb THEN WOut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EAGAIN" ELSE @])
    ELSE IF s.l.kill THEN WOut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "ERESTARTSYS" ELSE @])
    \* it doesn't fit: what went in so far can be read while it waits (split)
    ELSE Unlock([s EXCEPT !.l.split = TRUE], (IF s.l.wem THEN {"rd1"} ELSE {}) \cup {"sigr"}, "w_wait")

\* anon_pipe_prefill_and_lock() 491, the readers 493-498, the merge of the
\* first len % PAGE_SIZE units into the last buffer 509-532, whose copy may
\* fault too (wm: the merge is what faulted).
WStart(s, fk) ==
    LET s0 == [s EXCEPT !.l.ret = 0, !.l.err = "", !.l.wn = FALSE, !.l.wem = FALSE,
                        !.l.wm = 0, !.l.werr = ""]
        r == s.p.ring
        n == Len(r)
        chars == Len(s.l.src) % PG
    IN IF s.p.readers = 0 THEN WOut([s0 EXCEPT !.l.err = "EPIPE"])
       ELSE LET s1 == [s0 EXCEPT !.l.wem = Empty(s.p)]
            IN IF chars > 0 /\ n > 0 /\ r[n].m /\ r[n].sp >= chars THEN
                   IF fk = 0 THEN Hold([s1 EXCEPT !.l.wm = chars], "w_fault")
                   ELSE LET s2 == [MergeLast(s1, SubSeq(s.l.src, 1, chars))
                                       EXCEPT !.l.src = SubSeq(@, chars + 1, Len(@)),
                                              !.l.ret = chars]
                        IN IF s2.l.src = <<>> THEN WOut(s2) ELSE WLoop(s2, fk - 1)
               ELSE WLoop(s1, fk)

\* The fault is over and the copy completes (ok), or the memory isn't there:
\* a merge that fails ends the write with -EFAULT (522-524), a page that
\* can't be had in full with -EFAULT or the count (557-562).
WCont(s, ok) ==
    IF s.l.wm > 0 THEN
        IF ~ok THEN WOut([s EXCEPT !.l.wm = 0, !.l.err = "EFAULT", !.l.ret = 0])
        ELSE LET chars == s.l.wm
                 s2 == [MergeLast(s, SubSeq(s.l.src, 1, chars))
                           EXCEPT !.l.src = SubSeq(@, chars + 1, Len(@)), !.l.ret = chars,
                                  !.l.wm = 0]
             IN IF s2.l.src = <<>> THEN WOut(s2) ELSE WLoop(s2, -1)
    ELSE IF ~ok THEN WOut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EFAULT" ELSE @])
    ELSE LET s1 == WPage(s)
         IN IF s1.l.src = <<>> THEN WOut(s1) ELSE WLoop(s1, -1)

\* After the wait 603-610: mutex_lock(), was_empty anew, wake_next_writer.
WRelock(s, fk) == WLoop([s EXCEPT !.l.wem = Empty(s.p), !.l.wn = TRUE], fk)

(***************************************************************************)
(* read(): anon_pipe_read() fs/pipe.c:301-437.                             *)
(***************************************************************************)
\* out: the unlock, then the writers if a buffer went from a full pipe, the
\* next reader if there is data, SIGIO to the writers (427-436).  Never EOF
\* with data in the pipe.
ROut(s) ==
    LET wnr == s.l.wn /\ ~Empty(s.p)
        eofbad == IF s.l.ret = 0 /\ s.l.err = "" /\ ~Empty(s.p) THEN {"eof-with-data"} ELSE {}
    IN Unlock([s EXCEPT !.l.wn = wnr, !.l.wwr = FALSE, !.bad = @ \cup eofbad],
              (IF s.l.wwr THEN {"wr1"} ELSE {}) \cup (IF wnr THEN {"rd1"} ELSE {})
              \cup {"sigw"}, "r_ret")

\* Nothing (more) to take: EOF or done (403-406), -EAGAIN (407-411), or the
\* wait (412-425).
REmpty(s) ==
    IF s.p.writers = 0 \/ s.l.ret > 0 THEN ROut(s)
    ELSE IF Role[s.t].nb THEN ROut([s EXCEPT !.l.err = "EAGAIN"])
    ELSE Unlock(s, {}, "r_wait")

\* The copy of the buffer at the tail, with the mutex held, and what it
\* takes out (376-395); wake_writer if it went from a full pipe (393).
RTake(s) ==
    LET buf == s.p.ring[1]
        chars == Min(Len(buf.d), s.l.len)
        taken == SubSeq(buf.d, 1, chars)
        rest == SubSeq(buf.d, chars + 1, Len(buf.d))
        gone == buf.k \/ rest = <<>>
        pp1 == [s.p EXCEPT !.ring = IF gone THEN Tail(@)
                                    ELSE [@ EXCEPT ![1] = [@ EXCEPT !.d = rest]],
                           !.nl = @ \/ (gone /\ buf.ls)]
    IN [s EXCEPT !.p = pp1, !.rem = @ \o taken, !.drop = @ \o (IF buf.k THEN rest ELSE <<>>),
                 !.l.ret = @ + chars, !.l.len = IF buf.k THEN 0 ELSE @ - chars,
                 !.l.wwr = @ \/ (gone /\ Full(s.p))]

RECURSIVE RLoop(_, _)
\* note_loss first (331-350): the copy of the loss record may fault, with
\* the mutex held (lf: what the fault was for).
RLoop(s, fk) ==
    IF s.p.nl THEN
        IF fk = 0 THEN Hold([s EXCEPT !.l.lf = TRUE], "r_fault")
        ELSE LET s1 == RLoss(s) IN IF s1.l.len = 0 THEN ROut(s1) ELSE RLoop(s1, fk - 1)
    ELSE IF ~Empty(s.p) THEN
        \* pipe_buf_confirm() 369-374 waits for the folio with the mutex held
        IF s.p.ring[1].cs THEN Hold(s, "r_conf")
        ELSE IF s.p.ring[1].wh /\ Len(s.p.ring[1].d) > s.l.len
        THEN ROut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "ENOBUFS" ELSE @])
        ELSE IF fk = 0 THEN Hold(s, "r_fault")
        ELSE LET s1 == RTake(s)
             IN IF s1.l.len = 0 THEN ROut(s1)
                ELSE IF ~Empty(s1.p) THEN RLoop(s1, fk - 1)
                ELSE REmpty(s1)
    ELSE REmpty(s)

\* After the fault, with the mutex held: the copy completes, or -EFAULT or
\* the count (377-381).
RCont(s, ok) ==
    IF ~ok THEN ROut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EFAULT" ELSE @, !.l.lf = FALSE])
    ELSE IF s.l.lf THEN
        LET s1 == RLoss([s EXCEPT !.l.lf = FALSE])
        IN IF s1.l.len = 0 THEN ROut(s1) ELSE RLoop(s1, -1)
    ELSE LET s1 == RTake(s)
         IN IF s1.l.len = 0 THEN ROut(s1)
            ELSE IF ~Empty(s1.p) THEN RLoop(s1, -1)
            ELSE REmpty(s1)

(***************************************************************************)
(* splice() out of the pipe: iter_file_splice_write() fs/splice.c:587-699  *)
(* (lock 607, ->write_iter() 661 with the mutex held, unlock 699) and      *)
(* splice_from_pipe_next() 456-478.                                        *)
(***************************************************************************)
\* splice_from_pipe_end() 697 (its wakeup 515) with the mutex held, then the
\* unlock.
DDone(s) ==
    [s EXCEPT !.now = @ \cup (IF s.l.nwk THEN {"wr1", "sigw"} ELSE {}), !.l.nwk = FALSE,
              !.l.post = {}, !.l.after = "d_ret", !.nxt = "post"]

\* The while (pipe_empty()) loop of splice_from_pipe_next(), then
\* ->write_iter() with the mutex held ("d_io").
DHas(s) ==
    IF ~Empty(s.p) THEN
        LET segs == BatchC(s.p.ring, Min(s.l.len, Len(Flat(s.p.ring))), 1, FALSE)
        \* the vector confirms each buffer with the mutex held, and may wait
        IN IF \E i \in 1..Len(segs) : s.p.ring[i].cs THEN Hold(s, "d_conf")
           ELSE Hold([s EXCEPT !.l.snap = segs], "d_io")
    ELSE IF s.p.writers = 0 THEN DDone(s)
    ELSE IF s.l.nsp > 0 THEN DDone(s)
    ELSE IF Role[s.t].nb THEN DDone([s EXCEPT !.l.err = "EAGAIN"])
    ELSE IF s.l.kill THEN DDone([s EXCEPT !.l.err = "ERESTARTSYS"])
    ELSE [s EXCEPT !.now = @ \cup (IF s.l.nwk THEN {"wr1", "sigw"} ELSE {}),
                   !.l.nwk = FALSE, !.l.post = {},
                        !.l.after = IF s.l.sig THEN "d_ret" ELSE "d_wait",
                        !.l.err = IF s.l.sig THEN "EINTR" ELSE @, !.nxt = "post"]

DNext(s) == IF s.l.kill THEN DDone([s EXCEPT !.l.err = "ERESTARTSYS"]) ELSE DHas(s)

\* After the confirms waited, the mutex still held: one that failed drops
\* the whole batch and ends the call ("last"), else go on.
DCCont(s) ==
    LET segs == BatchC(s.p.ring, Min(s.l.len, Len(Flat(s.p.ring))), 1, FALSE)
    IN IF \E i \in 1..Len(segs) : s.p.ring[i].ce
       THEN DDone([s EXCEPT !.l.err = IF s.l.nsp = 0 THEN "EIO" ELSE @, !.l.cff = TRUE])
       ELSE DHas([s EXCEPT !.p.ring = ClearCs(@, Len(segs))])
RCCont(s) ==
    IF s.p.ring[1].ce THEN ROut([s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EIO" ELSE @])
    ELSE RLoop([s EXCEPT !.p.ring[1].cs = FALSE], -1)
R_Conf(t) == At(t, "r_conf") /\ Env("fault") /\ Go(t, "r_ccont") /\ UNCHANGED <<L, p, q, ev, sg, h>>
R_CCont(t) == At(t, "r_ccont") /\ Commit(t, RCCont(S0(t)))
D_Conf(t) == At(t, "d_conf") /\ Env("fault") /\ Go(t, "d_ccont") /\ UNCHANGED <<L, p, q, ev, sg, h>>
D_CCont(t) == At(t, "d_ccont") /\ Commit(t, DCCont(S0(t)))

\* After ->write_iter(), the mutex still held: take out what was written.
DCont(s) ==
    IF s.l.io = 0 THEN DDone([s EXCEPT !.l.snap = <<>>,
                                        !.l.err = IF s.l.nsp = 0 THEN "EIO" ELSE @])
    ELSE LET got == SubSeq(Flat(s.p.ring), 1, s.l.io)
             s1 == [s EXCEPT !.p.ring = DropUnits(@, s.l.io), !.rem = @ \o got,
                             !.l.nsp = @ + s.l.io, !.l.len = @ - s.l.io,
                             !.l.nwk = @ \/ FreedBufs(s.p.ring, s.l.io) > 0,
                             !.l.snap = <<>>, !.l.io = 0]
         IN IF s1.l.len = 0 THEN DDone(s1) ELSE DNext(s1)

(***************************************************************************)
(* splice() into the pipe: splice_file_to_pipe() fs/splice.c:1235-1248     *)
(* with wait_for_space() 1214-1227: do_splice_read() 1245 with the mutex   *)
(* held (lock 1242, unlock 1246).                                          *)
(***************************************************************************)
FSpace(s) ==
    IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, "f_ret")
    ELSE IF ~Full(s.p) THEN Hold([s EXCEPT !.l.vmax = Room(s.p)], "f_read")
    ELSE IF Role[s.t].nb THEN Unlock([s EXCEPT !.l.err = "EAGAIN"], {}, "f_ret")
    ELSE IF s.l.kill THEN Unlock([s EXCEPT !.l.err = "ERESTARTSYS"], {}, "f_ret")
    ELSE Unlock(s, {}, "f_wait")

\* What the read brought goes in, the room was held; the unlock, then the
\* readers (wakeup_pipe_readers() 1248).
FLink(s) ==
    LET k == Len(s.l.stg)
        s1 == [s EXCEPT !.l.io = 0]
        s2 == [s1 EXCEPT !.p.ring = @ \o [i \in 1..k |-> IF i = 1 /\ s.l.cebuf
                                                       THEN CBuf(s.l.stg[i])
                                                       ELSE IF i = 1 /\ s.l.csbuf
                                                       THEN SBuf(s.l.stg[i])
                                                       ELSE Buf(s.l.stg[i], FALSE)],
                         !.app = @ \o Cat(s.l.stg), !.l.cebuf = FALSE, !.l.csbuf = FALSE]
    IN Unlock([s2 EXCEPT !.l.stg = <<>>], IF k > 0 THEN {"rd1", "sigr"} ELSE {}, "f_ret")

(***************************************************************************)
(* vmsplice() into the pipe: vmsplice_to_pipe() fs/splice.c:1505-1511:     *)
(* iter_to_pipe() 1398 pins the pages (1413) with the mutex held and adds  *)
(* what fits.                                                              *)
(***************************************************************************)
VSpace(s) ==
    IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, "v_ret")
    ELSE IF ~Full(s.p) THEN Hold([s EXCEPT !.l.vmax = Room(s.p)], "v_get")
    ELSE IF Role[s.t].nb THEN Unlock([s EXCEPT !.l.err = "EAGAIN"], {}, "v_ret")
    ELSE IF s.l.kill THEN Unlock([s EXCEPT !.l.err = "ERESTARTSYS"], {}, "v_ret")
    ELSE Unlock(s, {}, "v_wait")

VLink(s) ==
    LET n == Len(s.l.vp)
        s1 == [s EXCEPT !.p.ring = @ \o [i \in 1..n |-> Buf(s.l.vp[i], FALSE)],
                        !.app = @ \o Cat(s.l.vp), !.l.ret = @ + Len(Cat(s.l.vp))]
    IN Unlock([s1 EXCEPT !.l.vp = <<>>,
                         !.l.err = IF n = 0 /\ s1.l.ret = 0 THEN "EFAULT" ELSE @],
              IF n > 0 THEN {"rd1", "sigr"} ELSE {}, "v_ret")

(***************************************************************************)
(* tee() into the pipe: link_pipe() fs/splice.c:1822-1900 with opipe_prep()*)
(* 1644-1663, an input pipe that always has data.                          *)
(***************************************************************************)
\* opipe_prep() with the mutex: while full, the checks and the wait.
TSpace(s) ==
    IF s.p.readers = 0 THEN Unlock([s EXCEPT !.l.err = "EPIPE"], {}, "t_ret")
    ELSE IF ~Full(s.p) THEN Unlock(s, {}, "t_lock")
    ELSE IF Role[s.t].nb THEN Unlock([s EXCEPT !.l.err = "EAGAIN"], {}, "t_ret")
    ELSE IF s.l.kill THEN Unlock([s EXCEPT !.l.err = "ERESTARTSYS"], {}, "t_ret")
    ELSE Unlock(s, {}, "t_wait")

RECURSIVE TLinkLoop(_)
TLinkLoop(s) ==
    IF s.p.readers = 0 THEN [s EXCEPT !.l.err = IF s.l.ret = 0 THEN "EPIPE" ELSE @, !.l.io = 1]
    ELSE IF Full(s.p) THEN
        IF s.l.ret > 0 THEN [s EXCEPT !.l.io = 1]
        ELSE IF Role[s.t].nb THEN [s EXCEPT !.l.err = "EAGAIN", !.l.io = 1]
        ELSE [s EXCEPT !.l.io = 2]
    ELSE LET u == Unit(s.t, s.l.nx + 1)
             s1 == [AddBuf(s, <<u>>, FALSE) EXCEPT !.l.nx = @ + 1, !.l.ret = @ + 1,
                                                   !.l.len = @ - 1]
         IN IF s1.l.len = 0 THEN [s1 EXCEPT !.l.io = 1] ELSE TLinkLoop(s1)

TLink(s) ==
    LET s1 == TLinkLoop(s)
    IN IF s1.l.io = 2 THEN Unlock([s1 EXCEPT !.l.io = 0], {}, "t_prep")
       ELSE Unlock([s1 EXCEPT !.l.io = 0], IF s1.l.ret > 0 THEN {"rd1", "sigr"} ELSE {}, "t_ret")

(***************************************************************************)
(* F_SETPIPE_SZ: pipe_fcntl() fs/pipe.c:1467-1490, pipe_set_size()         *)
(* 1415-1451, pipe_resize_ring() 1339-1397: -EBUSY at once if the buffers   *)
(* don't fit (1361), no waiting; the wakeup of the writers with the mutex  *)
(* held.                                                                   *)
(***************************************************************************)
ZSetSize(s) ==
    LET n == Role[s.t].n
    IN IF n < Len(s.p.ring) THEN Unlock([s EXCEPT !.l.err = "EBUSY"], {}, "z_ret")
       ELSE [s EXCEPT !.p.slots = n, !.p.maxu = n, !.now = @ \cup {"wr1"}, !.l.err = "",
                      !.l.post = {}, !.l.after = "z_ret", !.nxt = "post"]

(***************************************************************************)
(* The actions.                                                            *)
(***************************************************************************)
\* Close: pipe_release() fs/pipe.c:765-786 takes the mutex, and if one side
\* is gone now wakes both and sends SIGIO, with it held.
Fin(t) ==
    /\ At(t, "fin") /\ LockFree(t)
    /\ Role[t].aw => (Empty(p) \/ p.readers = 0 \/ L[t].kill)
    /\ LET pp == [p EXCEPT !.readers = @ - (IF ReadEnd(t) THEN 1 ELSE 0),
                           !.writers = @ - (IF WriteEnd(t) THEN 1 ELSE 0),
                           !.fasw = @ \ {t}, !.fasr = @ \ {t}]
           wake == (pp.readers = 0) # (pp.writers = 0)
           qq == [q EXCEPT !.rd.pl = @ \ {t}, !.wr.pl = @ \ {t}]
           wk == Wakes(qq, ev, sg, pp, IF wake THEN {"rdA", "wrA", "sigr", "sigw"} ELSE {})
       IN /\ p' = pp /\ q' = wk.q /\ ev' = wk.ev /\ sg' = wk.sg
    /\ Go(t, "done")
    /\ UNCHANGED <<L, h>>

DiePcs == {"w_begin", "r_begin", "d_begin", "f_begin", "v_begin", "t_begin", "z_begin",
           "e_wait", "e_poll", "e_psleep", "e_pdone", "e_sig", "x_begin", "q_begin", "o_begin", "y_begin", "k_begin"}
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
                               ![t].op = IF Role[t].loop THEN @ ELSE @ + 1,
                               ![t].retry = "w_lock"]
             /\ Go(t, IF Role[t].ew = "pollfirst" THEN "e_poll" ELSE "w_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

W_Lock(t) ==
    /\ At(t, "w_lock") /\ LockFree(t)
    /\ \/ \E fk \in FaultChoices(t) : Commit(t, WStart([S0(t) EXCEPT !.l.opu = L[t].src], fk))
       \/ Role[t].nm /\ NmNeedsPage(S0(t))
          /\ Commit(t, WNomemStart([S0(t) EXCEPT !.l.opu = L[t].src]))

W_Wait(t) == At(t, "w_wait") /\ RoomWait(t, TRUE, "w_relock")
W_Wait2(t) == At(t, "w_wait2") /\ RoomWait2(t, "w_wait", "w_relock")

W_Relock(t) ==
    /\ At(t, "w_relock") /\ LockFree(t)
    /\ \E fk \in FaultChoices(t) : Commit(t, WRelock(S0(t), fk))

\* The page fault of the copy, the mutex held; with "efault" the memory may
\* not be there.
W_Fault(t) ==
    /\ At(t, "w_fault") /\ Env("fault")
    /\ \E ok \in (IF Role[t].flt = "efault" THEN BOOLEAN ELSE {TRUE}) :
          L' = [L EXCEPT ![t].werr = IF ok THEN "" ELSE "EFAULT"]
    /\ Go(t, "w_cont")
    /\ UNCHANGED <<p, q, ev, sg, h>>

W_Cont(t) ==
    /\ At(t, "w_cont")
    /\ Commit(t, WCont([S0(t) EXCEPT !.l.werr = ""], L[t].werr = ""))

W_Ret(t) ==
    /\ At(t, "w_ret")
    /\ h' = [h EXCEPT !.bad = @ \cup WCheck(t)]
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "ENOMEM" THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.src # <<>> /\ Role[t].nb THEN EdgePc(t)
                 ELSE IF l.src # <<>> THEN "w_lock"
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].ret = 0, ![t].err = "", ![t].wn = FALSE,
                            ![t].retry = "w_lock", ![t].split = FALSE]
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

R_Lock(t) ==
    /\ At(t, "r_lock") /\ LockFree(t)
    /\ \E fk \in FaultChoices(t) :
          Commit(t, RLoop([S0(t) EXCEPT !.l.ret = 0, !.l.err = "", !.l.wn = FALSE,
                                        !.l.wwr = FALSE, !.l.len = Role[t].n], fk))

\* wait_event_interruptible_exclusive(rd_wait, pipe_readable()) 421-422: a
\* signal returns -ERESTARTSYS at once.
R_Wait(t) ==
    /\ At(t, "r_wait")
    /\ Wait(t, "rd", TRUE, Readable(p), p, "r_relock", "r_intr")

R_Intr(t) ==
    /\ At(t, "r_intr")
    \* Role.rs: a stop or freeze, or a handler with SA_RESTART, restarts
    /\ LET rr == Role[t].rs /\ ~Role[t].rx /\ ~L[t].kill
       IN /\ L' = [L EXCEPT ![t].err = IF rr THEN "" ELSE IF L[t].kill THEN "ERESTARTSYS"
                                                         ELSE "EINTR",
                            ![t].sig = FALSE]
          /\ Go(t, IF rr THEN "r_lock" ELSE "r_ret")
    /\ UNCHANGED <<p, q, ev, sg, h>>

R_Relock(t) ==
    /\ At(t, "r_relock") /\ LockFree(t)
    /\ \E fk \in FaultChoices(t) : Commit(t, RLoop([S0(t) EXCEPT !.l = [L[t] EXCEPT !.wn = TRUE]], fk))

R_Fault(t) ==
    /\ At(t, "r_fault") /\ Env("fault")
    /\ \E ok \in (IF Role[t].flt = "efault" THEN BOOLEAN ELSE {TRUE}) :
          L' = [L EXCEPT ![t].werr = IF ok THEN "" ELSE "EFAULT"]
    /\ Go(t, "r_cont")
    /\ UNCHANGED <<p, q, ev, sg, h>>

R_Cont(t) ==
    /\ At(t, "r_cont")
    /\ Commit(t, RCont([S0(t) EXCEPT !.l.werr = ""], L[t].werr = ""))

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
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].ret = 0, ![t].err = "",
                            ![t].len = IF go = "r_lock" \/ go \in {"e_wait", "e_poll", "e_sig"}
                                       THEN Role[t].n ELSE 0]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- splice() out of the pipe -------------------------------------------
D_Begin(t) ==
    /\ At(t, "d_begin") /\ Env("begin")
    /\ IF (Role[t].ops = 0 \/ More(t)) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].nsp = 0,
                           ![t].op = IF Role[t].loop \/ Role[t].ops = 0 THEN @ ELSE @ + 1,
                           ![t].nwk = FALSE, ![t].err = "", ![t].retry = "d_lock", ![t].cff = FALSE]
            /\ Go(t, "d_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

D_Lock(t) == At(t, "d_lock") /\ LockFree(t) /\ Commit(t, DNext(S0(t)))

\* pipe_wait_readable() fs/pipe.c:1125-1127.
D_Wait(t) ==
    /\ At(t, "d_wait")
    /\ Wait(t, "rd", FALSE, Readable(p), p, "d_wrelock", "d_wrelock")

D_WRelock(t) == At(t, "d_wrelock") /\ LockFree(t) /\ Commit(t, DNext(S0(t)))

\* ->write_iter(), the mutex held: takes some of what is there, or fails.
D_IO(t) ==
    /\ At(t, "d_io") /\ Env("io")
    /\ \E n \in 0..Len(Cat(L[t].snap)) : L' = [L EXCEPT ![t].io = n]
    /\ Go(t, "d_relock")
    /\ UNCHANGED <<p, q, ev, sg, h>>

D_Relock(t) == At(t, "d_relock") /\ Commit(t, DCont(S0(t)))

D_Ret(t) ==
    /\ At(t, "d_ret")
    /\ LET l == L[t]
           eof == l.nsp = 0 /\ l.err = ""
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 ELSE IF l.err \in {"ERESTARTSYS", "EIO", "EINTR"} THEN "d_lock"
                 ELSE IF eof /\ Role[t].ops = 0 THEN "fin"
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].nsp = 0,
                            ![t].len = Role[t].n, ![t].nwk = FALSE]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- splice() into the pipe ---------------------------------------------
F_Begin(t) ==
    /\ At(t, "f_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].op = IF Role[t].loop THEN @ ELSE @ + 1,
                           ![t].ret = 0, ![t].err = "", ![t].retry = "f_lock"]
            /\ Go(t, "f_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

F_Lock(t) == At(t, "f_lock") /\ LockFree(t) /\ Commit(t, FSpace(S0(t)))

\* pipe_wait_writable() fs/pipe.c:1120-1124: not counted.
F_Wait(t) == At(t, "f_wait") /\ RoomWait(t, FALSE, "f_wrelock")
F_Wait2(t) == At(t, "f_wait2") /\ RoomWait2(t, "f_wait", "f_wrelock")

F_WRelock(t) == At(t, "f_wrelock") /\ LockFree(t) /\ Commit(t, FSpace(S0(t)))

\* do_splice_read() 1245, the mutex held: up to the room, a unit a buffer;
\* a file reads what it has, a socket may give less.
F_Read(t) ==
    /\ At(t, "f_read") /\ Env("src")
    /\ LET left == IF Role[t].loop THEN Role[t].n ELSE Role[t].src - L[t].sav
           most == Min(Min(L[t].len, L[t].vmax), left)
       IN \E k \in (IF most = 0 THEN {0} ELSE IF Role[t].sock THEN 1..most ELSE {most}) :
          \E z \in (IF Role[t].zb /\ k + 1 <= L[t].vmax THEN BOOLEAN ELSE {FALSE}),
             ce \in (IF Role[t].ce /\ k > 0 THEN BOOLEAN ELSE {FALSE}),
             cs \in (IF Role[t].cs /\ k > 0 THEN BOOLEAN ELSE {FALSE}) :
          L' = [L EXCEPT ![t].stg = (IF z THEN <<<<>>>> ELSE <<>>)
                                    \o [i \in 1..k |-> <<Unit(t, L[t].sav + i)>>],
                         ![t].cebuf = ce, ![t].csbuf = cs /\ ~ce,
                         ![t].sav = IF Role[t].loop THEN @ ELSE @ + k,
                         ![t].ret = k]
    /\ Go(t, "f_link")
    /\ UNCHANGED <<p, q, ev, sg, h>>

F_Link(t) == At(t, "f_link") /\ Commit(t, FLink(S0(t)))

F_Ret(t) ==
    /\ At(t, "f_ret")
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.err = "EAGAIN" THEN EdgePc(t)
                 ELSE IF l.err \in {"ERESTARTSYS", "EINTR"} THEN "f_lock"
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
                               ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].ret = 0,
                               ![t].err = "", ![t].retry = "v_lock"]
             /\ Go(t, "v_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

V_Lock(t) == At(t, "v_lock") /\ LockFree(t) /\ Commit(t, VSpace(S0(t)))

V_Wait(t) == At(t, "v_wait") /\ RoomWait(t, FALSE, "v_wrelock")
V_Wait2(t) == At(t, "v_wait2") /\ RoomWait2(t, "v_wait", "v_wrelock")

V_WRelock(t) == At(t, "v_wrelock") /\ LockFree(t) /\ Commit(t, VSpace(S0(t)))

\* iov_iter_get_pages2() 1413, the mutex held: up to the room; a page that
\* can't be had ends it early ("efault").
V_Get(t) ==
    /\ At(t, "v_get") /\ Env("fault")
    /\ LET pages == CeilDiv(Len(L[t].src), PG)
           most == Min(pages, L[t].vmax)
       IN \E k \in (IF Role[t].flt = "efault" THEN 0..most ELSE {most}) :
          L' = [L EXCEPT ![t].vp = [i \in 1..k |-> SubSeq(L[t].src, (i - 1) * PG + 1,
                                                          Min(i * PG, Len(L[t].src)))],
                         ![t].src = SubSeq(@, k * PG + 1, Len(@))]
    /\ Go(t, "v_link")
    /\ UNCHANGED <<p, q, ev, sg, h>>

V_Link(t) == At(t, "v_link") /\ Commit(t, VLink(S0(t)))

V_Ret(t) ==
    /\ At(t, "v_ret")
    /\ h' = [h EXCEPT !.bad = @ \cup WCheck(t)]
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EPIPE" THEN "fin"
                 ELSE IF l.src # <<>> /\ Role[t].nb THEN EdgePc(t)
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
       THEN L' = [L EXCEPT ![t].len = Role[t].n, ![t].op = IF Role[t].loop THEN @ ELSE @ + 1,
                           ![t].ret = 0, ![t].err = "", ![t].retry = "t_prep"]
            /\ Go(t, "t_prep")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* opipe_prep()'s look without the mutex before 1644: head, tail and
\* max_usage as separate loads; whatever it says, link_pipe() looks again.
T_Prep(t) ==
    /\ At(t, "t_prep")
    /\ \E full \in BOOLEAN : Go(t, IF full THEN "t_plock" ELSE "t_lock")
    /\ UNCHANGED <<L, p, q, ev, sg, h>>

T_PLock(t) == At(t, "t_plock") /\ LockFree(t) /\ Commit(t, TSpace(S0(t)))

T_Wait(t) == At(t, "t_wait") /\ RoomWait(t, FALSE, "t_wrelock")
T_Wait2(t) == At(t, "t_wait2") /\ RoomWait2(t, "t_wait", "t_wrelock")

T_WRelock(t) == At(t, "t_wrelock") /\ LockFree(t) /\ Commit(t, TSpace(S0(t)))

\* pipe_double_lock() 1822 (fs/pipe.c:102-112): not killable.
T_Lock(t) == At(t, "t_lock") /\ LockFree(t) /\ Commit(t, TLink(S0(t)))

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
       THEN L' = [L EXCEPT ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].err = "",
                           ![t].retry = "z_lock"]
            /\ Go(t, "z_lock")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>

Z_Lock(t) == At(t, "z_lock") /\ LockFree(t) /\ Commit(t, ZSetSize(S0(t)))

Z_Ret(t) ==
    /\ At(t, "z_ret")
    /\ LET l == L[t]
           go == IF l.kill THEN "fin"
                 ELSE IF l.err = "EBUSY" /\ Role[t].nb THEN EdgePc(t)
                 ELSE NextOp(t)
       IN /\ Go(t, go)
          /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].retry = "z_lock"]
    /\ UNCHANGED <<p, q, ev, sg, h>>

\* ---- waiting without blocking: epoll, poll() and SIGIO -------------------
\* pipe_poll() fs/pipe.c:692-745: no marks, no second look; the entry is on
\* the queue before the look.
E_Wait(t) ==
    /\ At(t, "e_wait") /\ ev[t]
    /\ ev' = [ev EXCEPT ![t] = FALSE]
    /\ Go(t, IF PollOK(t, p) THEN L[t].retry ELSE "e_wait")
    /\ UNCHANGED <<L, p, q, sg, h>>

E_Poll(t) ==
    /\ At(t, "e_poll")
    /\ q' = [q EXCEPT ![Side(t)].pl = @ \cup {t}]
    /\ Go(t, IF PollOK(t, p) THEN "e_pdone" ELSE "e_psleep")
    /\ UNCHANGED <<L, p, ev, sg, h>>

E_PSleep(t) ==
    /\ At(t, "e_psleep") /\ ev[t]
    /\ ev' = [ev EXCEPT ![t] = FALSE]
    /\ Go(t, "e_poll")
    /\ UNCHANGED <<L, p, q, sg, h>>

E_PDone(t) ==
    /\ At(t, "e_pdone")
    /\ q' = [q EXCEPT ![Side(t)].pl = @ \ {t}]
    /\ ev' = [ev EXCEPT ![t] = FALSE]
    /\ Go(t, L[t].retry)
    /\ UNCHANGED <<L, p, sg, h>>

E_Sig(t) ==
    /\ At(t, "e_sig") /\ sg[t]
    /\ sg' = [sg EXCEPT ![t] = FALSE]
    /\ Go(t, L[t].retry)
    /\ UNCHANGED <<L, p, q, ev, h>>

(***************************************************************************)
(* The specification.                                                      *)
(***************************************************************************)
\* /dev/fuse takes buffers out of the pipe, see XTake().
X_Begin(t) ==
    /\ At(t, "x_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].err = "",
                           ![t].retry = "x_lock"]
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

X_Lock(t) == At(t, "x_lock") /\ LockFree(t) /\ Commit(t, XTake(S0(t)))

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

Q_Lock(t) == At(t, "q_lock") /\ LockFree(t) /\ Commit(t, QLook(S0(t), p.maxu))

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

O_Lock(t) == At(t, "o_lock") /\ LockFree(t) /\ Commit(t, OOpen(S0(t)))
\* pipe_wait_readable() takes the mutex again before the counter is looked at.
O_Relock(t) == At(t, "o_relock") /\ LockFree(t) /\ Commit(t, Unlock(S0(t), {}, "o_ret"))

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
Y_Post(t) == At(t, "y_post") /\ Commit(t, YPost(S0(t)))

TaskStep(t) ==
    \/ Post(t) \/ Fin(t) \/ Die(t)
    \/ W_Lock(t) \/ W_Wait(t) \/ W_Wait2(t) \/ W_Relock(t) \/ W_Cont(t) \/ W_Ret(t)
    \/ R_Lock(t) \/ R_Wait(t) \/ R_Intr(t) \/ R_Relock(t) \/ R_Cont(t) \/ R_Ret(t)
    \/ D_Lock(t) \/ D_Wait(t) \/ D_WRelock(t) \/ D_Relock(t) \/ D_Ret(t)
    \/ F_Lock(t) \/ F_Wait(t) \/ F_Wait2(t) \/ F_WRelock(t) \/ F_Link(t) \/ F_Ret(t)
    \/ V_Lock(t) \/ V_Wait(t) \/ V_Wait2(t) \/ V_WRelock(t) \/ V_Link(t) \/ V_Ret(t)
    \/ T_Prep(t) \/ T_PLock(t) \/ T_Wait(t) \/ T_Wait2(t) \/ T_WRelock(t) \/ T_Lock(t)
    \/ T_Ret(t)
    \/ Z_Lock(t) \/ Z_Ret(t)
    \/ X_Lock(t) \/ X_Ret(t)
    \/ Q_Lock(t) \/ Q_Ret(t)
    \/ O_Lock(t) \/ O_Wait(t) \/ O_Relock(t) \/ OIntr(t) \/ O_Ret(t)
    \/ Y_Post(t) \/ Y_Ret(t)
    \/ E_Wait(t) \/ E_Poll(t) \/ E_PSleep(t) \/ E_PDone(t) \/ E_Sig(t)
    \/ KTask(t, Commit, LockFree(t), FALSE)
    \/ R_CCont(t) \/ D_CCont(t)

EnvStep(t, kind) ==
    CASE kind = "begin" -> W_Begin(t) \/ R_Begin(t) \/ D_Begin(t) \/ F_Begin(t)
                           \/ V_Begin(t) \/ T_Begin(t) \/ Z_Begin(t) \/ X_Begin(t) \/ Q_Begin(t) \/ O_Begin(t) \/ Y_Begin(t) \/ K_Begin(t)
      [] kind = "fault" -> W_Fault(t) \/ R_Fault(t) \/ V_Get(t) \/ R_Conf(t) \/ D_Conf(t)
      [] kind = "io"    -> D_IO(t)
      [] kind = "src"   -> F_Read(t)
      [] kind = "kill"  -> Kill(t)
      [] kind = "sig"   -> SigEnv(t)
      [] kind = "msleep" -> MSleepEnd(t)

EnvKinds == {"begin", "fault", "io", "src", "kill", "sig", "msleep"}

Finished == /\ \A t \in Tasks : pc[t] = "done"
            /\ UNCHANGED vars

\* When a step of t is enabled (checked against ENABLED by *_enabled).
AlwaysPcs == {"post", "w_cont", "w_wait2", "w_ret", "r_cont", "r_intr", "r_ret",
              "d_relock", "d_ret", "f_link", "f_wait2", "f_ret", "v_link", "v_wait2",
              "v_ret", "t_prep", "t_wait2", "t_ret", "z_ret", "e_poll", "e_pdone", "x_ret", "q_ret", "o_ret", "o_intr", "y_post", "y_ret", "k_prep", "k_intr", "k_ret", "r_ccont", "d_ccont"}
WaitPcs == {"w_wait", "f_wait", "v_wait", "t_wait", "r_wait", "d_wait", "o_wait", "k_iwait", "k_cwait"}
BeginPcs == {"w_begin", "r_begin", "d_begin", "f_begin", "v_begin", "t_begin", "z_begin", "x_begin", "q_begin", "o_begin", "y_begin", "k_begin"}

CanStep0(t) ==
    \/ pc[t] \in AlwaysPcs
    \/ pc[t] \in LockPcs \ {"fin"} /\ LockFree(t)
    \/ pc[t] = "fin" /\ LockFree(t) /\ (Role[t].aw => (Empty(p) \/ p.readers = 0 \/ L[t].kill))
    \/ pc[t] \in WaitPcs /\ ~Asleep(t)
    \/ pc[t] \in {"e_wait", "e_psleep"} /\ ev[t]
    \/ pc[t] = "e_sig" /\ sg[t]
    \/ pc[t] \in DiePcs /\ L[t].kill

\* With LOCK_FIFO a task at a lock step waits for the ones before it.
CanStep(t) == CanStep0(t) /\ FirstAt(t, LockPcs)

CanEnv(t, k) ==
    CASE k = "begin" -> pc[t] \in BeginPcs
      [] k = "fault" -> pc[t] \in {"w_fault", "r_fault", "v_get", "r_conf", "d_conf"}
      [] k = "io"    -> pc[t] = "d_io"
      [] k = "src"   -> pc[t] = "f_read"
      [] k = "sig"   -> CanSig(t)
      [] k = "msleep" -> pc[t] = "hs"
      [] k = "kill"  -> Role[t].kill /\ ~L[t].kill /\ pc[t] # "done"

CanStepOK == \A t \in Tasks : CanStep(t) <=> ENABLED (FirstAt(t, LockPcs) /\ TaskStep(t))
CanEnvOK == \A t \in Tasks, k \in EnvKinds : CanEnv(t, k) <=> ENABLED EnvStep(t, k)

(***************************************************************************)
(* The properties of the design that need this model's places.             *)
(***************************************************************************)
\* Nothing that may sleep for long runs with the mutex held.  Mainline does.
NoSleepLocked == \A t \in Tasks : pc[t] \notin SleepPcs
\* An O_NONBLOCK read() doesn't wait for someone else's page fault: on the
\* mutex here.
MutexWait(t) == pc[t] \in LockPcs /\ ~LockFree(t)
NonblockReturns ==
    \A t \in Tasks : Role[t].k = "r" /\ Role[t].nb => (MutexWait(t) ~> ~MutexWait(t))
\* A task with a fatal signal gets out of whatever it waits for.
KillReturns == \A t \in Tasks : Role[t].kill => (L[t].kill ~> pc[t] \in {"fin", "done"})

Terminal == \A t \in Tasks : ~CanStep(t) /\ \A k \in EnvKinds : ~CanEnv(t, k)
Report == /\ OBS /\ Terminal
          /\ PrintT(<<"OUTCOME", obs, [t \in Tasks |-> pc[t]]>>)
          /\ UNCHANGED vars

Next == \/ \E t \in Tasks :
            /\ FirstAt(t, LockPcs)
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

\* Witnesses.
NeverHeldFault == \A t \in Tasks : pc[t] # "w_fault" /\ pc[t] # "r_fault"
\* Row 31: the copy of the loss record faults with the mutex held.
NeverLossFault == \A t \in Tasks : ~(pc[t] = "r_fault" /\ L[t].lf)
NeverWaitsForLock == \A t \in Tasks : ~MutexWait(t)
NeverDoneB == ~\A t \in Tasks : pc[t] = "done"
\* kernel/pipe/mainline's witnesses, as far as they don't need its places.
NeverSleepsForRoom == \A t \in Tasks : ~(Asleep(t) /\ pc[t] \in {"w_wait", "v_wait", "t_wait", "f_wait"})
NeverSpliceRead == \A t \in Tasks : pc[t] # "f_read"
NeverQueued == \A t \in Tasks : ~(t \in Range(mq) /\ ~LockFree(t))
=============================================================================
