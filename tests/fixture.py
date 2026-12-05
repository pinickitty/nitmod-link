#!/usr/bin/env python3
"""Synthetic test world for nitmod_link: two N!tmod databases, an etl.db and a WolfAdmin database.

All players, GUIDs and IPs here are made up (documentation IP ranges and generated GUIDs).

usage: fixture.py <home> <wolfadmin sqlite.sql>
Writes <home>/srv1/nitmod/NITMOD_DB.sqlite, <home>/srv2/nitmod_custom/NITMOD_DB.sqlite,
<home>/srv3/nitmod/NITMOD_DB.sqlite (only imported in phase 2, for the dry run),
<home>/legacy_eg/etl.db, <home>/legacy_eg/wolfadmin.db and <home>/params.lua (values for the Lua test).
"""
import base64
import os
import shutil
import sqlite3
import struct
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import nitmod_link as nm  # noqa: E402

ALNUM = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"

# N!tmod 2.3.5 / nitmod_custom table definitions (as the qagame creates them)
NITMOD_SCHEMA = """
CREATE TABLE "users" (`id` INTEGER, `name` char(64), `guid` varchar(33) UNIQUE, `ip` char(15), `level` INT,
  `flags` varchar(1024), `gtext` varchar(128), `gsound` varchar(64), `mac` char(17), `xp` varchar(1024),
  `timestamp` INT, `login` char(32), `password` char(40), PRIMARY KEY(`id` AUTOINCREMENT));
CREATE TABLE bans (name char(64), guid char(34), ip char(18), mac char(18), reason varchar(128), made char(20),
  expires char(20), banner char(64));
CREATE TABLE mutes (name char(64), guid char(34), ip char(18), mac char(18), reason varchar(128), made char(20),
  expires char(20), muter char(64));
"""
# ET:Legacy 2.86 src/db/db_sqlite3.c
ETL_SCHEMA = ("CREATE TABLE IF NOT EXISTS xpsave_users (guid TEXT PRIMARY KEY NOT NULL, skills BLOB NOT NULL, "
              "medals BLOB NOT NULL, created TEXT, updated TEXT, UNIQUE (guid));")


def make_nguid(stem):
    """A valid n_guid (32 letters/digits, byte sum divisible by 100) built from a readable stem."""
    stem = (stem.upper() + "0" * 29)[:29]
    for a in ALNUM:
        for b in ALNUM:
            for c in ALNUM:
                cand = stem + a + b + c
                if nm.n_guid_valid(cand):
                    return cand
    raise ValueError(stem)


def xpfield(vals):
    return base64.b64encode("".join("S%d\\%s\\" % (i, v) for i, v in enumerate(vals)).encode()).decode()


def main(home, wa_sql):
    now = int(time.time())
    shutil.rmtree(home, ignore_errors=True)
    for d in ("legacy_eg", "srv1/nitmod", "srv2/nitmod_custom", "srv3/nitmod"):
        os.makedirs(os.path.join(home, d))

    p = {
        "A": make_nguid("TESTALPHA"), "B": make_nguid("TESTBRAVO"), "C": make_nguid("TESTCHARLIE"),
        "D": make_nguid("TESTDELTA"), "E": make_nguid("TESTECHO"), "F": make_nguid("TESTFOXTROT"),
        "G": make_nguid("TESTGOLF"),
        "ipA": "192.0.2.10", "ipB": "192.0.2.20", "ipC": "192.0.2.30", "ipD": "192.0.2.40", "ipBan": "198.51.100.77",
        "ipE": "192.0.2.50", "ipF": "192.0.2.60",
        "clA": "A1" * 16, "clB": "B2" * 16, "clC": "C3" * 16, "clD": "D4" * 16, "clE": "E5" * 16, "clM": "C8" * 16,
        "clIp": "F6" * 16,
        # S6: E1 claims Echo from a wrong IP, the owner E2 then from Echo's IP; F1, F2, F3 claim Foxtrot
        "clE1": "1E" * 16, "clE2": "2E" * 16, "clF1": "1F" * 16, "clF2": "2F" * 16, "clF3": "3F" * 16,
    }
    s1 = sqlite3.connect(os.path.join(home, "srv1/nitmod/NITMOD_DB.sqlite"))
    s2 = sqlite3.connect(os.path.join(home, "srv2/nitmod_custom/NITMOD_DB.sqlite"))
    s1.executescript(NITMOD_SCHEMA)
    s2.executescript(NITMOD_SCHEMA)
    user = "INSERT INTO users (name, guid, ip, level, xp, timestamp) VALUES (?,?,?,?,?,?)"
    # Alpha plays on both servers (best XP per skill wins), N!tmod level 3
    s1.execute(user, ("^1Alpha", p["A"], p["ipA"] + ":27960", 3, xpfield([1500, 0, 10, 0, 3200, 0, 75]), now - 100))
    s2.execute(user, ("Alpha", p["A"], p["ipA"], 1, xpfield([100, 800, 0, 0, 0, 0, 0]), now - 50))
    # Bravo: XP and a running mute; Charlie: permanently banned; Delta: will connect from another IP
    s2.execute(user, ("Bravo", p["B"], p["ipB"], 0, xpfield([0, 900, 50, 0, 0, 0, 0]), now - 40))
    s2.execute(user, ("Char^1lie", p["C"], p["ipC"], 0, xpfield([5] * 7), now - 30))
    # Delta: N!tmod level 5 (map 5:4), linked by an admin, so the level is given at once
    s1.execute(user, ("Delta", p["D"], p["ipD"], 5, xpfield([7, 7, 7, 7, 7, 7, 7]), now - 20))
    # Echo: someone else claims first from a wrong IP; Foxtrot: claims that wait and expire
    s1.execute(user, ("Echo", p["E"], p["ipE"], 0, xpfield([11] * 7), now - 15))
    s1.execute(user, ("Foxtrot", p["F"], p["ipF"], 0, xpfield([13] * 7), now - 12))
    # rows N!tmod itself drops: bots and broken GUIDs
    s1.execute(user, ("[BOT]One", "000000000000000000000000BOT00001", "", 0, xpfield([9] * 7), now))
    s2.execute(user, ("broken", "SHORT", "203.0.113.9", 0, xpfield([9] * 7), now))
    ban = "INSERT INTO bans VALUES (?,?,?,?,?,?,?,?)"
    s2.execute(ban, ("Char^1lie", p["C"], p["ipC"], "", "aimbot", "12/01/26 20:00:00", "0", "^2Admin"))
    s2.execute(ban, ("ipban", "", p["ipBan"], "", "ban evasion", "12/01/26 21:00:00", str(now + 86400), "Admin"))
    s2.execute(ban, ("old", p["A"], p["ipA"], "", "expired one", "01/01/20 10:00:00", str(now - 10), "Admin"))
    s2.execute("INSERT INTO mutes VALUES (?,?,?,?,?,?,?,?)",
               ("Bravo", p["B"], p["ipB"], "", "spam", "12/02/26 10:00:00", str(now + 3600), "Admin"))
    s1.commit()
    s2.commit()
    # Golf: only in a third file, which phase 2 first reads with nml_importnow dry
    s3 = sqlite3.connect(os.path.join(home, "srv3/nitmod/NITMOD_DB.sqlite"))
    s3.executescript(NITMOD_SCHEMA)
    s3.execute(user, ("Golf", p["G"], "192.0.2.70", 0, xpfield([17] * 7), now - 5))
    s3.commit()

    e = sqlite3.connect(os.path.join(home, "legacy_eg/etl.db"))
    e.execute(ETL_SCHEMA)
    # Bravo already played on eGmod: max merge must keep the higher eGmod values
    e.execute("INSERT INTO xpsave_users VALUES (?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)",
              (p["clB"], struct.pack("<7i", 10, 2000, 20, 0, 0, 0, 0), struct.pack("<7i", 1, 2, 0, 0, 0, 0, 0)))
    e.commit()

    wa = sqlite3.connect(os.path.join(home, "legacy_eg/wolfadmin.db"))
    with open(wa_sql, encoding="utf-8") as fh:
        wa.executescript(fh.read())
    wa.commit()

    for k in ("A", "B", "C", "D", "E", "F", "G"):
        p["h" + k] = nm.link_hash(p[k])
    with open(os.path.join(home, "params.lua"), "w") as fh:
        fh.write("return {\n" + "".join("  %s = %r,\n" % (k, v) for k, v in sorted(p.items())) + "}\n")
    with open(os.path.join(home, "params.py"), "w") as fh:
        fh.write("P = %r\n" % p)
    print("fixture ready in", home)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
