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
assert n.add_link(b, G2, CL2, "manual", "approved", replace_rejected=True) == "replaced"
assert b.execute("SELECT cl_guid, status FROM guid_link WHERE n_guid = ?", (G2,)).fetchone() == (CL2, "approved")
print("link tests ok")

# --- S8: build and apply are dry runs unless --write; --write refuses while the server runs, backs the
# files up, changes them in one transaction, and a second run changes nothing
import contextlib  # noqa: E402
import gc  # noqa: E402
import glob  # noqa: E402
import io  # noqa: E402
import socket  # noqa: E402
import sqlite3  # noqa: E402
import subprocess  # noqa: E402
import threading  # noqa: E402
from fixture import NITMOD_SCHEMA, ETL_SCHEMA, xpfield  # noqa: E402

n.PROBE_WAIT = 0.3


def run(*argv):
    """main() with its output; returns (output, exit message or None)."""
    gc.collect()          # sqlite3 connections opened inline below close only on collection (Windows sees them)
    buf = io.StringIO()
    try:
        with contextlib.redirect_stdout(buf):
            n.main(list(argv))
    except SystemExit as err:
        return buf.getvalue(), str(err.code)
    return buf.getvalue(), None


def free_port():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


class FakeServer(object):
    """Answers getstatus like a running game server."""
    def __init__(self):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.settimeout(0.2)
        self.addr = "127.0.0.1:%d" % self.sock.getsockname()[1]
        self.stop = False
        threading.Thread(target=self.loop, daemon=True).start()

    def loop(self):
        while not self.stop:
            try:
                data, peer = self.sock.recvfrom(2048)
            except socket.timeout:
                continue
            if data.startswith(b"\xff\xff\xff\xffgetstatus"):
                self.sock.sendto(b"\xff\xff\xff\xffstatusResponse\n\\sv_hostname\\test\n", peer)


d = tempfile.mkdtemp()
os.makedirs(os.path.join(d, "srv", "nitmod"))
src = os.path.join(d, "srv", "nitmod", "NITMOD_DB.sqlite")
c = sqlite3.connect(src)
c.executescript(NITMOD_SCHEMA)
c.execute("INSERT INTO users (name, guid, ip, level, xp, timestamp) VALUES (?,?,?,?,?,?)",
          ("Alpha", G1, "192.0.2.10:27960", 3, xpfield([100, 0, 0, 0, 0, 0, 0]), 1000))
c.execute("INSERT INTO users (name, guid, ip, level, xp, timestamp) VALUES (?,?,?,?,?,?)",
          ("Bravo", G2, "192.0.2.20", 0, xpfield([0, 50, 0, 0, 0, 0, 0]), 1000))
c.execute("INSERT INTO bans VALUES (?,?,?,?,?,?,?,?)", ("Bravo", G2, "", "", "spam", "x", "0", "Admin"))
c.commit()
c.close()
bridge = os.path.join(d, "bridge.sqlite")
closed = "127.0.0.1:%d" % free_port()

out, err = run("build", "--bridge", bridge, src)                       # dry run by default
assert err is None and "2 new users" in out and "dry run: nothing written" in out, out
assert not os.path.exists(bridge), "a dry run created the bridge"
out, err = run("build", "--write", "--bridge", bridge, src)            # --write needs --server
assert err and "--server" in err and not os.path.exists(bridge), err
srv = FakeServer()
out, err = run("build", "--write", "--server", srv.addr, "--bridge", bridge, src)
assert err and "refused" in err and srv.addr in err and not os.path.exists(bridge), (out, err)
out, err = run("build", "--write", "--server", closed, "--bridge", bridge, src)
assert err is None and "2 new users" in out and "backup" not in out, out   # nothing to back up yet
b = sqlite3.connect(bridge)
assert b.execute("SELECT ip FROM nitmod_users WHERE n_guid = ?", (G1,)).fetchone()[0] == "192.0.2.10"   # port stripped
assert b.execute("SELECT count(*) FROM nitmod_bans").fetchone()[0] == 1
before = b.execute("SELECT * FROM nitmod_users ORDER BY 1").fetchall()
b.close()
out, err = run("build", "--write", "--server", closed, "--bridge", bridge, src)   # second run
assert err is None and "0 new users, 0 updated, 2 unchanged, 0 new bans/mutes" in out, out
baks = glob.glob(bridge + ".bak-*")
assert len(baks) == 1 and sqlite3.connect(baks[0]).execute("SELECT * FROM nitmod_users ORDER BY 1").fetchall() == before
assert sqlite3.connect(bridge).execute("SELECT * FROM nitmod_users ORDER BY 1").fetchall() == before
print("build --write tests ok")

etl = os.path.join(d, "etl.db")
e = sqlite3.connect(etl)
e.execute(ETL_SCHEMA)
e.commit()
e.close()
b = sqlite3.connect(bridge)
assert n.add_link(b, G1, CL, "manual", "approved") == "new"
assert n.add_link(b, G2, CL2, "manual", "approved") == "new"
b.commit()
b.close()
links = "SELECT n_guid, status FROM guid_link ORDER BY 1"
xprows = "SELECT guid, skills FROM xpsave_users ORDER BY 1"

out, err = run("apply", "--bridge", bridge, "--etl-db", etl)            # dry run
assert err is None and "applied 2" in out and "dry run" in out, out
assert sqlite3.connect(etl).execute(xprows).fetchall() == []
assert {s for _, s in sqlite3.connect(bridge).execute(links)} == {"approved"}
out, err = run("apply", "--write", "--server", srv.addr, "--bridge", bridge, "--etl-db", etl)
assert err and "refused" in err, err
srv.stop = True
# a process that holds etl.db open, as a running ET:Legacy server does
holder = subprocess.Popen([sys.executable, "-c", "import sqlite3, sys, time; c = sqlite3.connect(sys.argv[1]); "
                           "c.execute('SELECT count(*) FROM sqlite_master').fetchone(); print('ready', flush=True); "
                           "time.sleep(60)", etl], stdout=subprocess.PIPE, text=True)
assert holder.stdout.readline().strip() == "ready"
try:
    out, err = run("apply", "--write", "--server", closed, "--bridge", bridge, "--etl-db", etl)
    if sys.platform.startswith("linux") or os.name == "nt":
        assert err and "refused" in err and "open in" in err, (out, err)
finally:
    holder.kill()
    holder.wait()
# one transaction over both files: a failure on the second player leaves the first one unwritten too
e = sqlite3.connect(etl)
e.execute("CREATE TRIGGER boom BEFORE INSERT ON xpsave_users WHEN NEW.guid = '%s' "
          "BEGIN SELECT RAISE(ABORT, 'boom'); END" % CL2)
e.commit()
e.close()
try:
    out, err = run("apply", "--write", "--server", closed, "--bridge", bridge, "--etl-db", etl)
    raise AssertionError("apply went through the failing trigger: %s %s" % (out, err))
except sqlite3.IntegrityError:
    pass
assert sqlite3.connect(etl).execute(xprows).fetchall() == []
assert {s for _, s in sqlite3.connect(bridge).execute(links)} == {"approved"}
e = sqlite3.connect(etl)
e.execute("DROP TRIGGER boom")
e.commit()
e.close()
out, err = run("apply", "--write", "--server", closed, "--bridge", bridge, "--etl-db", etl)
assert err is None and "applied 2" in out, out
assert [g for g, _ in sqlite3.connect(etl).execute(xprows)] == sorted([CL, CL2])
assert {s for _, s in sqlite3.connect(bridge).execute(links)} == {"applied"}
assert glob.glob(etl + ".bak-*") and len(glob.glob(bridge + ".bak-*")) >= 2
out, err = run("apply", "--write", "--server", closed, "--bridge", bridge, "--etl-db", etl)   # second run
assert err is None and "applied 0" in out, out
print("apply --write tests ok")

# --- S6: an approved pair replaces a claim that only waits for an admin; levels that wait can be decided
b = n.open_bridge(bridge)
G3 = make_nguid("TESTCHARLIE")
assert n.add_link(b, G3, "E1" * 16, "userinfo", "pending") == "new"
assert n.add_link(b, G3, "E2" * 16, "harvest:x", "pending") == "conflict:" + "E1" * 16
assert n.add_link(b, G3, "E2" * 16, "harvest:x", "approved") == "replaced"
assert b.execute("SELECT cl_guid, status FROM guid_link WHERE n_guid = ?", (G3,)).fetchone() == ("E2" * 16, "approved")
b.execute("INSERT INTO level_grant (cl_guid, level, status) VALUES (?, 3, 'pending')", (CL,))
b.commit()
out, err = run("pending", "--bridge", bridge)
assert "level %s -> WolfAdmin level 3" % CL in out and "1 level(s) pending" in out, out
out, err = run("approve-level", "--bridge", bridge, CL.lower())
assert "approved: 1 level(s)" in out, out
assert b.execute("SELECT status FROM level_grant WHERE cl_guid = ?", (CL,)).fetchone()[0] == "approved"
print("pending link and level tests ok")
