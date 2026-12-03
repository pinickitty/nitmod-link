#!/usr/bin/env python3
"""Unit tests of nitmod_link.py (no network, no game). usage: python3 tests/test_python.py"""
import base64
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import nitmod_link as n  # noqa: E402
from fixture import make_nguid  # noqa: E402

G1 = make_nguid("TESTALPHA")
G2 = make_nguid("TESTBRAVO")
CL = "A1" * 16

# --- cl_guid: vector computed with ET:Legacy's own md5.c (tests/md5/run_md5_check.sh)
ETKEY = b"0000001002" + b"20200101" + b"0123456789"
assert n.cl_guid_from_etkey(ETKEY) == "043C073AE0616D728B8FFFBAEC75CDC2", n.cl_guid_from_etkey(ETKEY)
assert n._md5_seeded(b"abc", 0) == "900150983cd24fb0d6963f7d28e17f72"      # seed 0 = standard MD5

# --- n_guid from nkey.dat / nckey.dat
assert n.n_guid_from_nkey(base64.b64encode(G1.encode())) == G1
assert n.n_guid_from_nkey(base64.b64encode(G1.encode()) + b"\n") == G1
old = (base64.b64encode(G1.encode()) + b"\x00" + b"\xa5" * 100)[:100]        # older 100-byte nkey.dat
assert n.n_guid_from_nkey(old) == G1
for bad in (b"!!!!", base64.b64encode(b"000000000000000000000000BOT00001")):
    try:
        n.n_guid_from_nkey(bad)
        raise AssertionError("accepted %r" % bad)
    except ValueError:
        pass
assert n.link_hash(G1) == n.link_hash(G1).upper() and len(n.link_hash(G1)) == 40

# --- N!tmod XP field
xp = base64.b64encode(b"S0\\6621\\S1\\1299\\S2\\645\\S3\\182\\S4\\2739\\S5\\2103\\S6\\0\\").decode()
assert n.parse_nitmod_xp(xp) == [6621, 1299, 645, 182, 2739, 2103, 0]
assert n.parse_nitmod_xp("") == [0] * 7
assert n.parse_nitmod_xp("!!!") == [0] * 7
odd = base64.b64encode(b"S0\\12.7\\S4\\99\\S9\\5\\X\\1\\S2\\-40\\").decode()
assert n.parse_nitmod_xp(odd) == [12, 0, 0, 0, 99, 0, 0], n.parse_nitmod_xp(odd)

# --- GUID checks and merging
assert n.n_guid_valid(G1)
assert not n.n_guid_valid("000000000000000000000000BOT00001")
assert not n.n_guid_valid(G1[:-1] + "'")
assert n.norm_cl_guid(" " + CL.lower() + " ") == CL
assert n.norm_cl_guid("unknown") is None
assert n.merge_xp([10, 2000, 20, 0, 0, 0, 0], [0, 900, 50, 0, 0, 0, 0], "max") == [10, 2000, 50, 0, 0, 0, 0]
assert n.merge_xp([10, 0, 0, 0, 0, 0, 0], [5, 0, 0, 0, 0, 0, 0], "add")[0] == 15
assert n.merge_xp([10, 0, 0, 0, 0, 0, 0], [5, 0, 0, 0, 0, 0, 0], "replace")[0] == 5
assert n.merge_xp([10, 0, 0, 0, 0, 0, 0], [5, 0, 0, 0, 0, 0, 0], "skip")[0] == 10

# --- rcon parsing
st = n.parse_status("""map                   : oasis

num score ping name                                lastmsg address               qport rate  lastConnectTime
--- ----- ---- ----------------------------------- ------- --------------------- ----- ----- ---------------
  0     5   48 Some Player Name                          0 192.0.2.1:27960       1234 25000 61000
  1     0    0 [BOT]NoAmmo                               0 bot                       0 25000 9000
  2     0 CNCT x                                       50 [2001:db8::1]:27960     777 25000 10
""")
assert [(p["slot"], p["name"], p["ip"]) for p in st] == [(0, "Some Player Name", "192.0.2.1"), (2, "x", "2001:db8::1")], st
ui = n.parse_userinfo("userinfo\n--------\nname                ^1Some Player\ncl_guid             %s\n"
                      "n_guid              %s\nip                  192.0.2.1:27960\n" % (CL, G1))
assert ui["n_guid"] == G1 and ui["name"] == "^1Some Player", ui
print("unit tests ok")

# --- harvest with canned rcon replies: colour codes, bots, duplicate names, nc_guid, dropped reply
replies = {
    "status": "map                   : oasis\n\nnum score ping name lastmsg address qport rate lastConnectTime\n"
              "--- -----\n  0     5   48 ^1Real^7Guy^7      0 192.0.2.1:27960     1234 25000 61000\n"
              "  1     5   48 ^o[BOT]^7Beelz^7   0 bot     0 16384 1\n"
              "  2     5   48 Twin^7   0 198.51.100.1:1     1 1 1\n  3     5   48 ^2Twin^7   0 198.51.100.2:1     1 1 1\n",
    'dumpuser "RealGuy"': "userinfo\n--------\nname                      ^1Real^7Guy\nip                        192.0.2.1:27960\n"
                          "cl_guid                   %s\nnc_guid                   %s\n" % (CL.lower(), G2),
}
asked = []


def fake(cmd):
    asked.append(cmd)
    return replies.get(cmd, "Player x is not on the server\nNo player found.\n")


b = n.open_bridge(os.path.join(tempfile.mkdtemp(), "b.sqlite"))
seen, found = n.harvest_once(fake, b, "test", False)
assert (seen, found) == (3, 1), (seen, found, asked)
assert asked == ["status", 'dumpuser "RealGuy"'], asked      # bot skipped, duplicate 'Twin' skipped
assert b.execute("SELECT n_guid, cl_guid, status FROM guid_link").fetchall() == [(G2, CL, "approved")]
assert n.harvest_once(lambda c: "", b, "test", False) == (0, 0)  # dropped packet
print("harvest tests ok")

# --- links: one cl_guid per n_guid; only an admin's manual link replaces a rejected one
CL2 = "B2" * 16
assert n.add_link(b, G2, CL2, "harvest", "approved") == "conflict:" + CL
b.execute("UPDATE guid_link SET status = 'rejected' WHERE n_guid = ?", (G2,))
assert n.add_link(b, G2, CL2, "harvest", "approved") == "conflict:" + CL          # harvest never overrides
assert n.add_link(b, G2, CL2, "manual", "approved", replace_rejected=True) == "new"
assert b.execute("SELECT cl_guid, status FROM guid_link WHERE n_guid = ?", (G2,)).fetchone() == (CL2, "approved")
print("link tests ok")
