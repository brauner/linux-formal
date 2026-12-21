#!/bin/bash
# The two models are over the same world and check the same properties:
# everything between the "shared" markers of DentryLockref.tla and
# DentryAtomic.tla is the same text.  Exit status 1 and a diff if it isn't.
# The layouts of the two gen-cfgs.py are compared the same way.
cd "$(dirname "$0")"
shared() { sed -n '/^(\* ---- shared: /,/^(\* ---- end of shared /p' "$1"; }
layouts() { sed -n '/^LAYOUTS = {/,/^LIVE = /p' "$1"; }
status=0
diff <(shared lockref-count/tla/DentryLockref.tla) <(shared atomic-count/tla/DentryAtomic.tla) || status=1
diff <(layouts lockref-count/tla/gen-cfgs.py) <(layouts atomic-count/tla/gen-cfgs.py) || status=1
n=$(shared atomic-count/tla/DentryAtomic.tla | wc -l)
[ "$n" -gt 100 ] || { echo "no shared text found"; status=1; }
[ $status = 0 ] && echo "shared: $n lines of the specifications and the layouts are the same"
exit $status
