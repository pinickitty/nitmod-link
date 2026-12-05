#!/usr/bin/env python3
"""The module never prints an n_guid (S3): not in the game log ([log]), not in console replies ([con]),
not in chat to players ([sent]). Accounts show as #<number>.

usage: check_logs.py <home> <log file>...
"""
import os
import sys

home = sys.argv[1]
ns = {}
exec(open(os.path.join(home, "params.py")).read(), ns)
P = ns["P"]
secrets = {k: P[k] for k in "ABCDEFG"}
labels = 0
for path in sys.argv[2:]:
    for n, line in enumerate(open(path, encoding="utf-8", errors="replace"), 1):
        if not line.startswith(("[log]", "[con]", "[sent]")):
            continue      # "== console:" lines echo what the test typed, not module output
        for name, g in secrets.items():
            assert g not in line and g.lower() not in line, "%s:%d prints the n_guid of %s: %s" % (path, n, name, line)
        labels += "N!tmod account #" in line
assert labels > 0, "no account labels found"
print("log checks ok: no n_guid in module output, %d lines name accounts by number" % labels)
