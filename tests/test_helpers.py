#!/usr/bin/env python3
"""The player helpers write `setu nm_link "<hash>"` (a plain `set` never reaches the server) with the same hash
as nitmod_link.py. Runs set_nmlink.sh on a made-up client home; checks set_nmlink.ps1 and PLAYERS.md as text.

usage: python3 tests/test_helpers.py   (needs sh, base64, od, awk and sha1sum or shasum)
"""
import base64
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, ROOT)
sys.path.insert(0, HERE)
import nitmod_link as nm  # noqa: E402
from fixture import make_nguid  # noqa: E402

G1, G2 = make_nguid("TESTALPHA"), make_nguid("TESTBRAVO")
home = tempfile.mkdtemp(prefix="nml-helper-")
etl = os.path.join(home, ".etlegacy")
for sub, name, guid in (("nitmod", "nkey.dat", G1), ("nitmod_custom", "nckey.dat", G2)):
    os.makedirs(os.path.join(etl, sub))
    with open(os.path.join(etl, sub, name), "wb") as fh:
        fh.write(base64.b64encode(guid.encode()))
os.makedirs(os.path.join(etl, "legacy"))
autoexec = os.path.join(etl, "legacy", "autoexec.cfg")
with open(autoexec, "w") as fh:
    fh.write('set name "keepme"\nsetu nm_link "OLD"\n')
env = dict(os.environ, HOME=home)
env.pop("ETL_HOMEPATH", None)
out = subprocess.run(["sh", os.path.join(ROOT, "client", "set_nmlink.sh")], env=env, capture_output=True, text=True)
assert out.returncode == 0, out.stdout + out.stderr
lines = open(autoexec).read().splitlines()
want = 'setu nm_link "%s,%s"' % (nm.link_hash(G1), nm.link_hash(G2))     # nkey.dat first, then nckey.dat
assert lines == ['set name "keepme"', want], lines            # old line replaced, other lines kept
assert G1 not in out.stdout and G2 not in out.stdout             # the GUID is never printed in full
out = subprocess.run(["sh", os.path.join(ROOT, "client", "set_nmlink.sh"), "--remove"], env=env, capture_output=True, text=True)
assert out.returncode == 0 and open(autoexec).read().splitlines() == ['set name "keepme"'], out.stdout

ps1 = open(os.path.join(ROOT, "client", "set_nmlink.ps1"), encoding="utf-8").read()
assert "'setu nm_link \"'" in ps1, "set_nmlink.ps1 must write setu"
assert not re.search(r"['\"]set nm_link", ps1), "set_nmlink.ps1 writes set instead of setu"
players = open(os.path.join(ROOT, "docs", "PLAYERS.md"), encoding="utf-8").read()
assert 'setu nm_link "' in players and "`set`" in players, "PLAYERS.md must say setu, not set"
assert not re.search(r"^\s*/?set nm_link", players, re.M), "PLAYERS.md shows a set line"
print("helper tests ok: setu with the same hashes as nitmod_link.py")
