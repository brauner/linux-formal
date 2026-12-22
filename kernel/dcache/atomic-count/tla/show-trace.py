#!/usr/bin/env python3
"""Print the error trace of a TLC log compactly, one line per state:

    ./show-trace.py logs/<config>.log

    step  action  task   count  d_lock i_lock  dentry  memory  tasks  [bad]

The dentry is H (hashed), P (positive), where its d_lru is ("lru",
"shrink:<owner>" or "-"), R (DCACHE_REFERENCED), K (DCACHE_DENTRY_KILLED),
S (the stashed pointer points at it) and ->d_seq, and then, if they are
set: D (DCACHE_OP_DELETE and ->d_delete() says no), B (DCACHE_PRIVATE), U
(an unlink or a rename acts as the only user behind that flag), T (its
node is in fuse's tree) and tl=<who holds the lock of that tree>.  The
memory is "live", "rcu{<who the grace period waits for>}" or "freed".  A
task is <label>(<references>) with * inside a read-side section, + with an
increment pending on a frozen count, v with a reference validated as
positive and ! with a decrement that no reference stood for and that it
hasn't taken back.  The first lines say what was violated and what each
task runs."""
import re, sys


def states(text):
    """[(number, action, {variable: text})] of the trace in a TLC log."""
    out = []
    cur = None
    var = None
    for line in text.split("\n"):
        m = re.match(r"^State (\d+): <?([\w ]+?)(?: line .*)?>?\s*$", line)
        if m:
            cur = (int(m.group(1)), m.group(2).split()[0], {})
            out.append(cur)
            var = None
            continue
        if cur is None:
            continue
        m = re.match(r"^/\\ (\w+) = (.*)$", line)
        if m:
            var = m.group(1)
            cur[2][var] = m.group(2)
        elif line.strip() == "" or line.startswith(("Error:", "Back to state", "Stuttering", "Finished")):
            var = None
            if not line.strip() == "":
                cur = None
        elif var:
            cur[2][var] += " " + line.strip()
    return out


def fields(rec):
    return dict(re.findall(r'(\w+) \|-> ("[^"]*"|\{[^}]*\}|-?\w+)', rec))


def per_task(rec):
    return {t: fields(body) for t, body in re.findall(r"(T\d) \|->\s*\[([^\]]*)\]", rec)}


def show(path):
    text = open(path, errors="replace").read()
    for line in text.split("\n"):
        if line.startswith("Error:") and "behavior" not in line:
            print(line[len("Error: "):])
    sts = states(text)
    if not sts:
        return
    own0 = per_task(sts[0][2].get("own", ""))
    active = [t for t in sorted(own0) if own0[t].get("kind", '"none"') != '"none"']
    print("tasks: " + ", ".join("%s %s" % (t, own0[t]["kind"].strip('"')) for t in active))
    prev = None
    for n, act, v in sts:
        d = fields(v.get("d", ""))
        mem = fields(v.get("mem", ""))
        pcs = fields(v.get("pc", ""))
        own = per_task(v.get("own", ""))
        who = ""
        if prev is not None:
            ppc = fields(prev.get("pc", ""))
            moved = [t for t in active if pcs.get(t) != ppc.get(t) or v.get("reg") != prev.get("reg") and
                     per_task(v.get("reg", "")).get(t) != per_task(prev.get("reg", "")).get(t)]
            pown = per_task(prev.get("own", ""))
            moved = moved or [t for t in active if own.get(t) != pown.get(t)]
            who = moved[0] if moved else ""
        lru = d.get("lru", '"?"').strip('"')
        if lru == "shrink":
            lru += ":" + d.get("shr", "").strip('"')
        elif lru == "none":
            lru = "-"
        dent = "%s%s %s %s%s%s seq=%s" % ("H" if d.get("hashed") == "TRUE" else "-",
                                          "P" if d.get("pos") == "TRUE" else "-", lru,
                                          "R" if d.get("refd") == "TRUE" else "-",
                                          "K" if d.get("killed") == "TRUE" else "-",
                                          "S" if d.get("stash") == "TRUE" else "-", d.get("seq", "?"))
        more = "".join(c for c, k in (("D", "nocache"), ("B", "priv"), ("U", "ulk"), ("T", "tree")) if d.get(k) == "TRUE")
        if d.get("blk", '"none"').strip('"') != "none":
            more += " tl=" + d["blk"].strip('"')
        if more:
            dent += " " + more.strip()
        st = mem.get("st", '"?"').strip('"')
        if st == "rcu":
            st += mem.get("gpw", "{}").replace('"', "").replace(" ", "")
        tasks = []
        for t in active:
            o = own.get(t, {})
            tasks.append("%s=%s(%s)%s%s%s%s" % (t, pcs.get(t, '"?"').strip('"'), o.get("refs", "?"),
                                               "*" if o.get("rd", "0") != "0" else "",
                                               "+" if o.get("pend", "0") != "0" else "",
                                               "v" if o.get("val") == "TRUE" else "",
                                               "!" if o.get("owe", "0") != "0" else ""))
        bad = v.get("bad", "{}")
        lock = lambda x: v.get(x, '"?"').strip('"').replace("none", "-")
        print("%3d %-11s %-2s cnt=%-4s dl=%-2s il=%-2s %-22s %-10s %s%s" % (
            n, act, who, v.get("cnt", "?"), lock("dlock"), lock("ilock"), dent, st, " ".join(tasks),
            "" if bad == "{}" else "  bad=" + bad))
        prev = v
    for line in text.split("\n"):
        if line.startswith(("Back to state", "Stuttering")):
            print(line)


if __name__ == "__main__":
    show(sys.argv[1])
