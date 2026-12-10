#!/usr/bin/env python3
"""Generate the MC_<layout>.tla modules and the <layout>_<what>.cfg files.

A layout says which tasks there are and what each one does, see the comment
above Kinds in Pipe.tla. A configuration picks a layout, the switches, the
invariants or properties and says what to expect on its first line.
"""
import os

TREE = "work.pipe.mutex 1410865e2680"
HERE = os.path.dirname(os.path.abspath(__file__))

SWITCHES = ["FIX_RESERVE", "FIX_RESIZE_RSV", "FIX_CLAIM", "FIX_CLAIM_EOF",
            "FIX_CLAIM_MARK", "FIX_NOSPACE", "FIX_POLL_RECHECK", "FIX_SHORT_MARK",
            "FIX_VMS_WAKE", "FIX_SLOT", "FIX_COUNT_ASIDE", "FIX_COUNT_VMS",
            "FIX_COUNT_TEE", "FIX_PAY", "FIX_PASS_ON", "FIX_WAS_EMPTY",
            "FIX_ROOM_CHECK", "FIX_UNRESERVE_WAKE"]

SAFETY = ["TypeOK", "Integrity", "Accounting", "RoomWaiters", "Claims", "NoBad"]
ENV = ["begin", "fault", "io", "src", "kill"]


def R(k, n, ops=1, nb=False, flt="none", ew="none", aw=False, src=0, sock=False,
      kill=False, loop=False):
    return dict(k=k, n=n, ops=ops, nb=nb, flt=flt, ew=ew, aw=aw, src=src, sock=sock,
                kill=kill, loop=loop)


# ---- layouts ------------------------------------------------------------
# slots: the ring the pipe starts with; track: units carry their identity;
# unfair: the environment steps that may never happen.
LAYOUTS = {
    "rw": dict(
        desc="write() of 3 units and two of 1 unit, both may fault with the pipe locked "
             "and wait until what they wrote is read before they close; read() of 2 units "
             "until EOF, may fault; 2 slots",
        slots=2, tasks=dict(w1=R("w", 3, flt="slow", aw=True),
                            w2=R("w", 1, ops=2, flt="slow", aw=True),
                            r1=R("r", 2, ops=0, flt="slow"))),
    "big": dict(
        desc="write() of 4 units (two pages) that may fault next to a write() of 1 unit, "
             "both wait for their data to be read; read() of 1 unit until EOF that may "
             "fault; 2 slots, so the write doesn't fit while the other one is in",
        slots=2, torn=True, tasks=dict(w1=R("w", 4, flt="slow", aw=True),
                            w2=R("w", 1, flt="slow", aw=True),
                            r1=R("r", 1, ops=0, flt="slow"))),
    "efault": dict(
        desc="as rw, but the memory may not be there at all: copies without the lock "
             "can fail with -EFAULT",
        slots=2, tasks=dict(w1=R("w", 3, flt="efault", aw=True),
                            w2=R("w", 1, flt="efault", aw=True),
                            r1=R("r", 2, ops=0, flt="efault"))),
    "two": dict(
        desc="two readers: one read() of 1 unit that may fault and then closes, one of 2 "
             "units until EOF; a write() of 3 units that waits for its data to be read",
        slots=2, tasks=dict(w1=R("w", 3, aw=True),
                            r1=R("r", 1, ops=1, flt="slow"),
                            r2=R("r", 2, ops=0))),
    "eof": dict(
        desc="as two, but the writer closes right after its write()",
        slots=2, tasks=dict(w1=R("w", 3),
                            r1=R("r", 1, ops=1, flt="slow"),
                            r2=R("r", 2, ops=0))),
    "drain": dict(
        desc="splice() of 2 units out of the pipe, ->write_iter() takes some of it or "
             "fails; read() of 2 units until EOF; write() of 3 units that waits for its "
             "data to be read",
        slots=2, tasks=dict(w1=R("w", 3, aw=True),
                            d1=R("d", 2, ops=1),
                            r1=R("r", 2, ops=0))),
    "fill": dict(
        desc="splice() of 2 units into the pipe from a file with 2 units; two write()s "
             "of 1 unit that wait for their data to be read; read() of 2 units until EOF",
        slots=2, torn=True, tasks=dict(f1=R("f", 2, src=2),
                            w1=R("w", 1, ops=2, aw=True),
                            r1=R("r", 2, ops=0))),
    "sock": dict(
        desc="splice() of 2 units into the pipe from a socket with 2 units, which gets "
             "all the room; a write() of 1 unit that may fault and waits for its data to "
             "be read; read() of 1 unit until EOF",
        slots=2, torn=True, tasks=dict(f1=R("f", 2, src=2, sock=True),
                            w1=R("w", 1, flt="slow", aw=True),
                            r1=R("r", 1, ops=0))),
    "edge": dict(
        desc="O_NONBLOCK write() of 2 units that waits with EPOLLET after -EAGAIN or a "
             "short count; two splice()s of 1 unit into the pipe from a socket with 1 "
             "unit, the second gets EOF; read() of 1 unit until EOF",
        slots=2, tasks=dict(f1=R("f", 1, ops=2, src=1, sock=True),
                            w1=R("w", 2, nb=True, ew="epoll"),
                            r1=R("r", 1, ops=0))),
    "poll": dict(
        desc="as edge, the writer waits in poll() after -EAGAIN or a short count",
        slots=2, tasks=dict(f1=R("f", 1, ops=2, src=1, sock=True),
                            w1=R("w", 2, nb=True, ew="poll"),
                            r1=R("r", 1, ops=0))),
    "pollfirst": dict(
        desc="as edge, the writer calls poll() before every write()",
        slots=2, tasks=dict(f1=R("f", 1, ops=2, src=1, sock=True),
                            w1=R("w", 2, nb=True, ew="pollfirst"),
                            r1=R("r", 1, ops=0))),
    "sigio": dict(
        desc="as edge, the write end has O_ASYNC and the writer waits for SIGIO",
        slots=2, tasks=dict(f1=R("f", 1, ops=2, src=1, sock=True),
                            w1=R("w", 2, nb=True, ew="sigio"),
                            r1=R("r", 1, ops=0))),
    "short": dict(
        desc="O_NONBLOCK vmsplice() of 4 units (two pages) that waits with EPOLLET after "
             "-EAGAIN or a short count; splice() of 1 unit into the pipe from a file with "
             "nothing left; read() of 1 unit until EOF; 3 slots",
        slots=3, tasks=dict(f1=R("f", 1, src=0),
                            v1=R("v", 4, nb=True, ew="epoll"),
                            r1=R("r", 1, ops=0))),
    "fshort": dict(
        desc="splice() with SPLICE_F_NONBLOCK of 3 units from a file with 3 units that "
             "waits with EPOLLET after -EAGAIN or a short count; splice() of 1 unit from a "
             "file at its end, which reserves 2 slots; read() of 1 unit until EOF; 3 slots",
        slots=3, tasks=dict(f1=R("f", 3, src=3, nb=True, ew="epoll"),
                            f2=R("f", 1, src=0),
                            r1=R("r", 1, ops=0))),
    "vms": dict(
        desc="O_NONBLOCK vmsplice() of 4 units (two pages) that waits with EPOLLET after "
             "-EAGAIN or a short count; write() of 1 unit; read() of 1 unit until EOF",
        slots=2, torn=True, tasks=dict(v1=R("v", 4, nb=True, ew="epoll"),
                            w1=R("w", 1),
                            r1=R("r", 1, ops=0))),
    "vmsf": dict(
        desc="vmsplice() of 3 units whose pages may not be there; two write()s of 1 unit "
             "that wait for their data to be read; read() of 2 units until EOF",
        slots=2, torn=True, tasks=dict(v1=R("v", 3, flt="efault"),
                            w1=R("w", 1, ops=2, aw=True),
                            r1=R("r", 2, ops=0))),
    "tee": dict(
        desc="tee() with SPLICE_F_NONBLOCK of 2 units into the pipe that waits with "
             "EPOLLET after -EAGAIN or a short count; splice() into the pipe from a socket "
             "with 1 unit; read() of 1 unit until EOF",
        slots=2, torn=True, tasks=dict(t1=R("t", 2, nb=True, ew="epoll"),
                            f1=R("f", 1, src=1, sock=True),
                            r1=R("r", 1, ops=0))),
    "resize": dict(
        desc="F_SETPIPE_SZ to 1 slot that waits for reservations and claims; splice() "
             "into the pipe from a socket with 1 unit; read() of 1 unit until EOF",
        slots=2, tasks=dict(z1=R("z", 1),
                            f1=R("f", 1, src=1, sock=True),
                            r1=R("r", 1, ops=0))),
    "resizec": dict(
        desc="F_SETPIPE_SZ to 1 slot that waits for reservations and claims; write() of 4 "
             "units (two pages); splice() of 2 units out of the pipe until EOF",
        slots=2, tasks=dict(z1=R("z", 1),
                            w1=R("w", 4),
                            d1=R("d", 2, ops=0))),
    "resizenb": dict(
        desc="F_SETPIPE_SZ to 1 slot with O_NONBLOCK that waits with EPOLLET after "
             "-EBUSY; splice() into the pipe from a socket with 1 unit; read() of 1 unit "
             "until EOF",
        slots=2, tasks=dict(z1=R("z", 1, nb=True, ew="epoll"),
                            f1=R("f", 1, src=1, sock=True),
                            r1=R("r", 1, ops=0))),
    "kill": dict(
        desc="a write() of 3 units that may fault, a splice() into the pipe from a socket "
             "with 1 unit and a read() of 2 units until EOF, each of them may be killed",
        slots=2, torn=True, tasks=dict(w1=R("w", 3, flt="slow", kill=True),
                            f1=R("f", 1, src=1, sock=True, kill=True),
                            r1=R("r", 2, ops=0, flt="slow", kill=True))),
    "killd": dict(
        desc="a splice() of 2 units out of the pipe, a F_SETPIPE_SZ to 1 slot and a "
             "write() of 2 units, each of them may be killed",
        slots=2, torn=True, tasks=dict(d1=R("d", 2, ops=0, kill=True),
                            z1=R("z", 1, kill=True),
                            w1=R("w", 2, kill=True))),
    "killw": dict(
        desc="a write() of 3 units that may fault and a read() of 2 units until EOF, both may "
             "be killed; for the check of CanStep() and CanEnv()",
        slots=1, torn=True, tasks=dict(w1=R("w", 3, flt="slow", kill=True),
                                       r1=R("r", 2, ops=0, kill=True))),
    "room": dict(
        desc="a write() of 5 units (three buffers) that blocks; a read() of 4 units until "
             "EOF; a splice() of 1 unit from a socket with 1 unit; the two loads of "
             "pipe_writable() are separate steps",
        slots=2, torn=True, tasks=dict(w1=R("w", 5),
                                       r1=R("r", 4, ops=0),
                                       f1=R("f", 1, src=1, sock=True))),
    "mix": dict(
        desc="everything at once: a splice() of 1 unit into the pipe from a socket with 1 "
             "unit, a splice() of 2 units out of the pipe, a write() of 2 units that may "
             "fault and waits for its data to be read, a read() of 1 unit until EOF that "
             "may fault",
        slots=2, torn=True, tasks=dict(f1=R("f", 1, src=1, sock=True), d1=R("d", 2, ops=1),
                            w1=R("w", 2, flt="slow", aw=True),
                            r1=R("r", 1, ops=0, flt="slow"))),
    # ---- liveness: page faults, splice I/O and the start of a call may take
    # for ever; units carry no identity
    "lrw": dict(
        desc="liveness: write() of 3 units that may fault, write() of 1 unit, read() of "
             "2 units until EOF that may fault",
        slots=2, torn=True, track=False, unfair=ENV,
        tasks=dict(w1=R("w", 3, flt="slow"), w2=R("w", 1), r1=R("r", 2, ops=0, flt="slow"))),
    "lpass": dict(
        desc="liveness: a write() of a page fills the pipe, two more write()s of a page "
             "that may fault sleep for room, read() of a page until EOF; 1 slot",
        slots=1, torn=True, track=False, unfair=ENV,
        tasks=dict(w0=R("w", 2), w1=R("w", 2, flt="slow"), w2=R("w", 2, flt="slow"),
                   r1=R("r", 2, ops=0))),
    "lrd": dict(
        desc="liveness: two read()s of 1 unit until EOF that may fault, a write() of 2 units",
        slots=2, track=False, unfair=ENV,
        tasks=dict(w1=R("w", 2), r1=R("r", 1, ops=0, flt="slow"),
                   r2=R("r", 1, ops=0, flt="slow"))),
    "lclaim": dict(
        desc="liveness: splice() of 2 units out of the pipe, read() of 1 unit until EOF, "
             "write() of 2 units",
        slots=2, track=False, unfair=ENV,
        tasks=dict(w1=R("w", 2), d1=R("d", 2, ops=0), r1=R("r", 1, ops=0))),
    "lfill": dict(
        desc="liveness: splice() of 2 units into the pipe from a socket with 2 units, "
             "write() of 1 unit that may fault, read() of 1 unit until EOF",
        slots=2, torn=True, track=False, unfair=ENV,
        tasks=dict(f1=R("f", 2, src=2, sock=True), w1=R("w", 1, flt="slow"),
                   r1=R("r", 1, ops=0))),
    "ledge": dict(
        desc="liveness: as edge",
        slots=2, track=False, unfair=ENV,
        tasks=dict(f1=R("f", 2, src=1, sock=True), w1=R("w", 2, nb=True, ew="epoll"),
                   r1=R("r", 1, ops=0))),
    "lmix": dict(
        desc="liveness: as mix",
        slots=2, torn=True, track=False, unfair=ENV,
        tasks=dict(f1=R("f", 1, src=1, sock=True), d1=R("d", 2, ops=1),
                   w1=R("w", 2, flt="slow"), r1=R("r", 1, ops=0, flt="slow"))),
    "lresize": dict(
        desc="liveness: as resizenb",
        slots=2, track=False, unfair=ENV,
        tasks=dict(z1=R("z", 1, nb=True, ew="epoll"), f1=R("f", 1, src=1, sock=True),
                   r1=R("r", 1, ops=0))),
    "ltee": dict(
        desc="liveness: as tee",
        slots=2, torn=True, track=False, unfair=ENV,
        tasks=dict(t1=R("t", 2, nb=True, ew="epoll"), f1=R("f", 1, src=1, sock=True),
                   r1=R("r", 1, ops=0))),
    "lshort": dict(
        desc="liveness: as short",
        slots=3, track=False, unfair=ENV,
        tasks=dict(f1=R("f", 1, src=0), v1=R("v", 4, nb=True, ew="epoll"),
                   r1=R("r", 1, ops=0))),
    "lvms": dict(
        desc="liveness: vmsplice() of 4 units whose pages take their time, write() of 1 "
             "unit, read() of 1 unit until EOF",
        slots=2, torn=True, track=False, unfair=ENV,
        tasks=dict(v1=R("v", 4), w1=R("w", 1), r1=R("r", 1, ops=0))),
    # ---- starvation: everything is fair, the splice never stops
    "starve": dict(
        desc="a splice() from a socket that always has data, in a loop; a read() of 1 unit "
             "in a loop; one write() of 1 unit that blocks; 2 slots; every step is fair",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(f1=R("f", 2, sock=True, loop=True), r1=R("r", 1, loop=True),
                   w1=R("w", 1))),
    "starve3": dict(
        desc="as starve with 3 slots",
        slots=3, track=False, unfair=["kill"],
        tasks=dict(f1=R("f", 2, sock=True, loop=True), r1=R("r", 1, loop=True),
                   w1=R("w", 1))),
    "starver": dict(
        desc="as starve, the reader reads 2 units at a time",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(f1=R("f", 2, sock=True, loop=True), r1=R("r", 2, loop=True),
                   w1=R("w", 1))),
    "starvea": dict(
        desc="as starver, the write faults with the pipe locked and copies aside",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(f1=R("f", 2, sock=True, loop=True), r1=R("r", 2, loop=True),
                   w1=R("w", 1, flt="slow"))),
    "starvev": dict(
        desc="as starver with a vmsplice() of 1 unit instead of the write()",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(f1=R("f", 2, sock=True, loop=True), r1=R("r", 2, loop=True),
                   v1=R("v", 1))),
    "starvet": dict(
        desc="as starver with a tee() of 1 unit instead of the write()",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(f1=R("f", 2, sock=True, loop=True), r1=R("r", 2, loop=True),
                   t1=R("t", 1))),
}


def tla_val(v):
    if isinstance(v, bool):
        return "TRUE" if v else "FALSE"
    if isinstance(v, int):
        return str(v)
    return '"%s"' % v


def role(r):
    return "[" + ", ".join("%s |-> %s" % (k, tla_val(r[k])) for k in
                           ["k", "n", "ops", "nb", "flt", "ew", "aw", "src", "sock",
                            "kill", "loop"]) + "]"


def write_mc(name, lay):
    tasks = lay["tasks"]
    lines = ["---------------------------- MODULE MC_%s ----------------------------" % name,
             "(* The %s layout for Pipe: %s. *)" % (name, lay["desc"]),
             "(* Generated by gen-cfgs.py. *)",
             "EXTENDS Pipe", "",
             "TasksDef == {%s}" % ", ".join('"%s"' % t for t in tasks),
             "RoleDef == [t \\in TasksDef |->"]
    first = True
    for t, r in tasks.items():
        lines.append("    %s t = \"%s\" -> %s" % ("CASE" if first else "  []", t, role(r)))
        first = False
    lines[-1] += "]"
    lines.append("UnfairDef == {%s}" % ", ".join('"%s"' % u for u in lay.get("unfair", ["kill"])))
    lines.append("SlotsDef == %d" % lay["slots"])
    lines.append("TrackDef == %s" % tla_val(lay.get("track", True)))
    lines.append("TornDef == %s" % tla_val(lay.get("torn", False)))
    lines.append("ParityDef == %s" % tla_val("unfair" in lay))
    for t in tasks:
        lines.append("Done_%s == Done(\"%s\")" % (t, t))
    lines.append("=" * 77)
    with open(os.path.join(HERE, "MC_%s.tla" % name), "w") as f:
        f.write("\n".join(lines) + "\n")


CONFIGS = {}


def add(name, sw, invs=None, props=(), expect="pass", spec=None, deadlock=None):
    layout = name.split("_")[0]
    assert layout in LAYOUTS, name
    if deadlock is None:
        deadlock = not props
    CONFIGS[name] = dict(layout=layout, sw=sw, invs=SAFETY if invs is None else invs,
                         props=list(props), expect=expect, spec=spec, deadlock=deadlock)


FIXED = {s: True for s in SWITCHES}


def off(*names):
    d = dict(FIXED)
    for n in names:
        d[n] = False
    return d


# ---- the series as it is: every invariant holds, nobody is stuck -----------
for lay in ["rw", "big", "efault", "two", "eof", "drain", "fill", "sock", "edge", "poll",
            "pollfirst", "sigio", "short", "fshort", "vms", "vmsf", "tee", "resize",
            "resizec", "resizenb", "kill", "killd", "room", "mix"]:
    add(lay + "_fixed", FIXED)

# ---- each protection, switched off -------------------------------------------
add("fill_no_reserve", off("FIX_RESERVE"), invs=["NoBad"],
    expect="violation: NoBad (staged-lost), without the reservation another writer takes "
           "the room while the splice reads and what it read doesn't fit anymore: data a "
           "socket or /dev/fuse can't hand out again is lost")
add("sock_no_reserve", off("FIX_RESERVE"), invs=["NoBad"],
    expect="violation: NoBad (staged-lost), as fill_no_reserve for a socket")
add("resizenb_no_resize_rsv", off("FIX_RESIZE_RSV"), invs=["Accounting"],
    expect="violation: Accounting, a resize that doesn't count the reserved slots shrinks "
           "the ring under a reservation and max_usage ends up bigger than the ring")
add("two_no_claim", off("FIX_CLAIM"), invs=["Integrity", "NoBad"],
    expect="violation: Integrity or NoBad (claim-mismatch), without the claim a second "
           "reader takes the buffers the first one copies without the lock and the first "
           "one takes out what it never copied")
add("drain_no_claim", off("FIX_CLAIM"), invs=["Integrity", "NoBad"],
    expect="violation: Integrity or NoBad (claim-mismatch), as two_no_claim for the buffers "
           "a splice writes out")
add("eof_no_claim_eof", off("FIX_CLAIM_EOF"), invs=["NoBad"],
    expect="violation: NoBad (eof-with-data), a read() returns EOF while the writers are "
           "gone and another reader has the tail claimed, which it may leave in the pipe")
add("two_no_claim_mark", off("FIX_CLAIM_MARK"), invs=SAFETY,
    expect="deadlock: a reader that a claim turned away sleeps and the end of the claim "
           "doesn't wake it up")
add("resizec_no_claim_mark", off("FIX_CLAIM_MARK"), invs=SAFETY,
    expect="deadlock: F_SETPIPE_SZ waits for a claim to go and isn't woken up when it does")
add("edge_no_nospace", off("FIX_NOSPACE"), invs=SAFETY,
    expect="deadlock: a writer that got -EAGAIN because a splice had the room reserved "
           "isn't told when the reservation ends and waits for an EPOLLET event for ever")
add("poll_no_nospace", off("FIX_NOSPACE"), invs=SAFETY,
    expect="deadlock: as edge_no_nospace for poll()")
add("sigio_no_nospace", off("FIX_NOSPACE"), invs=SAFETY,
    expect="deadlock: as edge_no_nospace for SIGIO")
add("resizenb_no_nospace", off("FIX_NOSPACE"), invs=SAFETY,
    expect="deadlock: a resize with O_NONBLOCK that got -EBUSY because of a reservation "
           "isn't told when it ends")
add("edge_no_recheck", off("FIX_POLL_RECHECK"), invs=SAFETY,
    expect="deadlock: the reservation ends between the first look of pipe_poll() and its "
           "mark, nobody sees the mark and poll() reports no room")
add("pollfirst_no_recheck", off("FIX_POLL_RECHECK"), invs=SAFETY,
    expect="deadlock: as edge_no_recheck for a writer that polls first")
add("short_no_short_mark", off("FIX_SHORT_MARK"), invs=SAFETY,
    expect="deadlock: vmsplice() returns a short count because a reservation has the rest "
           "of the room; its caller waits for an EPOLLET event and isn't told when the "
           "reservation ends")
add("fshort_no_short_mark", off("FIX_SHORT_MARK"), invs=SAFETY,
    expect="deadlock: as short_no_short_mark for a splice() whose reservation another "
           "one's cut short")
add("vms_no_vms_wake", off("FIX_VMS_WAKE"), invs=SAFETY,
    expect="deadlock: a reader makes room while vmsplice() gets its pages, the call returns "
           "what fitted when it looked and its caller waits for an EPOLLET event that never "
           "comes, as nobody takes anything out of a full pipe")
add("rw_no_was_empty", off("FIX_WAS_EMPTY"), invs=SAFETY,
    expect="deadlock: a write that copied aside adds its data to a pipe the reader emptied "
           "and went to sleep on meanwhile, and doesn't wake it up")
add("big_no_was_empty", off("FIX_WAS_EMPTY"), invs=SAFETY,
    expect="deadlock: as rw_no_was_empty")
add("big_no_pay", off("FIX_PAY"), invs=SAFETY,
    expect="deadlock: a write adds what fits, doesn't tell the readers and goes off to copy "
           "the rest without the lock; once back the pipe isn't empty and it never does")
add("resize_no_unreserve_wake", off("FIX_UNRESERVE_WAKE"), invs=SAFETY,
    expect="deadlock: F_SETPIPE_SZ waits for a reservation and its end doesn't wake it up")
add("room_no_room_check", off("FIX_ROOM_CHECK"), invs=SAFETY,
    expect="deadlock: a reservation that left a slot for the writer is used up and the "
           "pipe has room, but the writer put the head after the link together with the "
           "max_usage before the unreserve, went to sleep, and the end of the reservation "
           "only tells when slots were left over")

# ---- witnesses: the passing configurations reach these ---------------------
for lay, wit, why in [
        ("rw", "NeverAside", "a write copies aside without the lock"),
        ("rw", "NeverBatch", "a read copies a batch without the lock"),
        ("rw", "NeverSleepsForData", "a reader sleeps for data"),
        ("big", "NeverSleepsForRoom", "a writer sleeps for room"),
        ("rw", "NeverMergedIntoClaim", "a write merges into a buffer that a reader has "
                                       "claimed and copies"),
        ("rw", "NeverDone", "every task gets to the end"),
        ("two", "NeverClaimTurnsAway", "a claim turns a reader away"),
        ("drain", "NeverDrainIO", "a splice writes out claimed buffers"),
        ("fill", "NeverStaged", "a splice reads into the private pipe"),
        ("fill", "NeverCounted", "someone waits for room counted"),
        ("starver", "NeverSlotLeft", "a reservation leaves a slot for someone who waits"),
        ("edge", "NeverEdgeWait", "a writer waits for an EPOLLET event"),
        ("edge", "NeverNospace", "the room_nospace mark is left"),
        ("resize", "NeverShrinkWaits", "a resize waits for a reservation"),
        ("resizec", "NeverShrinkWaits", "a resize waits for a claim"),
        ("kill", "NeverDone", "the tasks get to the end when they may be killed")]:
    add("%s_witness_%s" % (lay, wit[5:].lower()), FIXED, invs=[wit],
        expect="violation: %s, %s" % (wit, why))

# ---- liveness: nobody sleeps on what is there while someone else is in a
# page fault or in splice I/O that may take for ever --------------------------
for lay in ["lrw", "lpass", "lrd", "lclaim", "lfill", "ledge", "lvms", "lmix", "lresize",
            "ltee", "lshort"]:
    add(lay + "_fixed", FIXED, invs=["TypeOK", "Accounting", "RoomWaiters", "Claims"],
        props=["NoLostWakeup"], spec="LiveSpec")
add("lrw_no_pay", off("FIX_PAY"), invs=["TypeOK"], props=["NoLostWakeup"], spec="LiveSpec",
    expect="violation: NoLostWakeup, a reader that made room in a full pipe takes a page "
           "fault that never ends and the writer sleeps on that room")
add("lpass_no_pass_on", off("FIX_PASS_ON"), invs=["TypeOK"], props=["NoLostWakeup"],
    spec="LiveSpec",
    expect="violation: NoLostWakeup, the writer that got the exclusive wakeup takes a page "
           "fault that never ends and doesn't wake up the next one, which sleeps on room "
           "that is there")
add("lrd_no_pass_on", off("FIX_PASS_ON"), invs=["TypeOK"], props=["NoLostWakeup"],
    spec="LiveSpec",
    expect="violation: NoLostWakeup, as lpass_no_pass_on for readers")
add("lclaim_no_claim_mark", off("FIX_CLAIM_MARK"), invs=["TypeOK"], props=["NoLostWakeup"],
    spec="LiveSpec",
    expect="violation: NoLostWakeup, the reader a claim turned away isn't woken up when "
           "the claim ends")
add("ledge_no_nospace", off("FIX_NOSPACE"), invs=["TypeOK"], props=["NoLostWakeup"],
    spec="LiveSpec",
    expect="violation: NoLostWakeup, as edge_no_nospace")

# ---- starvation: a task that sleeps for room next to a splice loop --------
# Not a property of the series: with every fix on there is a fair schedule in
# which the woken task never gets in.  The slot a reservation leaves for those
# who wait is left while that reservation is held; once it ends, a single free
# slot goes to whoever is first, and the splice's next pipe_reserve() can be
# first every time.  So these say what the slot rule doesn't promise, and the
# configurations with the slot or the counting switched off fail the same way.
STARVE = ("violation: Done_%s, a fair schedule in which %s is woken up for room every "
          "time and the splice loop's next reservation takes the single free slot before "
          "it gets to the pipe lock: a single free slot goes to whoever is first")
for lay, t, who in [("starve", "w1", "the write()"), ("starve3", "w1", "the write()"),
                    ("starver", "w1", "the write()"),
                    ("starvea", "w1", "the write() that copies aside"),
                    ("starvev", "v1", "vmsplice()"), ("starvet", "t1", "tee()")]:
    add("%s_fixed" % lay, FIXED, invs=["TypeOK", "Accounting", "RoomWaiters"],
        props=["Done_%s" % t], spec="LiveSpec", expect=STARVE % (t, who))

# ---- the fairness of LiveSpec: CanStep() and CanEnv() against ENABLED -------
# Slow: TLC's ENABLED costs exponentially more in the locked steps.
for lay in ["two", "edge", "resizec", "short", "tee", "killw", "killd"]:
    add("%s_enabled" % lay, FIXED, invs=["CanStepOK", "CanEnvOK"],
        expect="pass: CanStep() and CanEnv() hold exactly when TLC finds the steps enabled")


def write_cfg(name, c):
    lay = LAYOUTS[c["layout"]]
    spec = c["spec"] or "Spec"
    lines = ["\\* generated by gen-cfgs.py: Pipe (%s), expected: %s" % (TREE, c["expect"])]
    if not c["deadlock"]:
        lines.append("\\* deadlock: ignore")
    lines += ["SPECIFICATION %s" % spec, "CONSTANTS",
              "  Tasks <- TasksDef", "  Role <- RoleDef", "  Unfair <- UnfairDef",
              "  Slots0 <- SlotsDef", "  Track <- TrackDef", "  Torn <- TornDef",
              "  Parity <- ParityDef",
              "  PG = 2"]
    for s in SWITCHES:
        lines.append("  %s = %s" % (s, tla_val(c["sw"][s])))
    if c["invs"]:
        lines.append("INVARIANTS " + " ".join(c["invs"]))
    if c["props"]:
        lines.append("PROPERTIES " + " ".join(c["props"]))
    with open(os.path.join(HERE, name + ".cfg"), "w") as f:
        f.write("\n".join(lines) + "\n")


def main():
    for f in os.listdir(HERE):
        if f.endswith(".cfg") or (f.startswith("MC_") and f.endswith(".tla")):
            os.remove(os.path.join(HERE, f))
    used = {c["layout"] for c in CONFIGS.values()}
    for name, lay in LAYOUTS.items():
        if name in used:
            write_mc(name, lay)
    for name, c in CONFIGS.items():
        write_cfg(name, c)
    print("%d layouts, %d configurations" % (len(used), len(CONFIGS)))


if __name__ == "__main__":
    main()
