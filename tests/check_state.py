#!/usr/bin/env python3
"""Checks the databases after both phases of test_module.lua. usage: check_state.py <home>"""
import glob
import os
import sqlite3
import struct
import sys

home = sys.argv[1]
ns = {}
exec(open(os.path.join(home, "params.py")).read(), ns)
P = ns["P"]
L = os.path.join(home, "legacy_eg")
b = sqlite3.connect(os.path.join(L, "nitmod_import.sqlite"))
e = sqlite3.connect(os.path.join(L, "etl.db"))
w = sqlite3.connect(os.path.join(L, "wolfadmin.db"))

for name, con in (("bridge", b), ("etl.db", e), ("wolfadmin.db", w)):
    assert con.execute("PRAGMA integrity_check").fetchone()[0] == "ok", name
assert w.execute("PRAGMA foreign_key_check").fetchall() == []

links = dict(((g, (c, s)) for g, c, s in b.execute("SELECT n_guid, cl_guid, status FROM guid_link")))
assert links == {P["A"]: (P["clA"], "applied"), P["B"]: (P["clB"], "applied"),
                 P["C"]: (P["clC"], "applied"), P["D"]: (P["clD"], "applied"),
                 P["E"]: (P["clE2"], "applied"),     # S6: the owner's IP claim replaced E1's waiting one
                 P["F"]: (P["clF2"], "applied")}, links   # S6: replaced F1's expired claim, then approved by IP
methods = dict(b.execute("SELECT n_guid, method FROM guid_link"))
assert methods[P["A"]] == "userinfo:ip" and methods[P["D"]] == "console" and methods[P["E"]] == "userinfo:ip", methods

users = {r[0]: r[1:] for r in b.execute("SELECT n_guid, level, sources FROM nitmod_users")}
assert set(users) == {P[k] for k in "ABCDEFG"}, users                   # bot and broken GUID skipped
assert users[P["A"]] == (3, "srv1/nitmod,srv2/nitmod_custom"), users[P["A"]]

xp = {g: (struct.unpack("<7i", s), struct.unpack("<7i", m)) for g, s, m in e.execute("SELECT guid, skills, medals FROM xpsave_users")}
assert xp[P["clA"]][0] == (1500, 800, 10, 0, 3200, 0, 75), xp[P["clA"]]       # best of both servers
assert xp[P["clB"]] == ((10, 2000, 50, 0, 0, 0, 0), (1, 2, 0, 0, 0, 0, 0)), xp[P["clB"]]   # max merge, medals kept
assert xp[P["clC"]][0] == (5,) * 7
assert xp[P["clD"]][0] == (7,) * 7
assert xp[P["clE2"]][0] == (11,) * 7 and xp[P["clF2"]][0] == (13,) * 7
assert set(xp) == {P["clA"], P["clB"], P["clC"], P["clD"], P["clE2"], P["clF2"]}, set(xp)   # nothing for E1, F1, F3

bans = {(k, g, ip): (st, cl) for k, g, ip, st, cl in b.execute("SELECT kind, n_guid, ip, state, cl_guid FROM nitmod_bans")}
assert bans == {("ban", P["C"], P["ipC"]): ("transferred", P["clC"]),
                ("ban", "", P["ipBan"]): ("lifted", None),
                ("mute", P["B"], P["ipB"]): ("transferred", P["clB"])}, bans   # expired ban not imported

wa = {g: (i, lvl) for i, g, lvl in w.execute("SELECT id, guid, level_id FROM player")}
assert set(wa) == {"X" * 32, P["clA"], P["clB"], P["clC"], P["clM"], P["clD"]}, wa      # clM: mute evader
assert wa[P["clA"]][1] == 3 and wa[P["clB"]][1] == 0, wa      # level map 3:3, after nml_approvelevel (S4)
assert wa[P["clD"]][1] == 4, wa                               # 5:4 at once: Delta's link was made by an admin
grants = {r[0]: r[1:] for r in b.execute("SELECT cl_guid, level, status FROM level_grant")}
assert grants == {P["clA"]: (3, "applied")}, grants
wb = w.execute("SELECT victim_id, invoker_id, expires, reason FROM ban").fetchall()
assert wb == [(wa[P["clC"]][0], 1, 2147483647, "N!tmod: aimbot (by Admin)")], wb
wm = sorted(w.execute("SELECT victim_id, invoker_id, type, reason FROM mute").fetchall())
assert wm == sorted([(wa[P["clB"]][0], 1, 3, "N!tmod: spam (by Admin)"),     # Bravo's own mute
                     (wa[P["clM"]][0], 1, 3, "N!tmod: spam (by Admin)")]), wm  # copied once to the new etkey

# the import backs the bridge up before it changes it: once before reading srv3, once before the forced import
baks = sorted(glob.glob(os.path.join(L, "nitmod_import.sqlite.bak-*")))
assert len(baks) == 2, baks
for i, path in enumerate(baks):
    c = sqlite3.connect(path)
    assert c.execute("PRAGMA integrity_check").fetchone()[0] == "ok", path
    names = {r[0] for r in c.execute("SELECT n_guid FROM nitmod_users")}
    assert (P["G"] in names) == (i == 1) and len(names) == 6 + i, (path, len(names))

print("state checks ok")
