#!/usr/bin/env python3
"""nitmod_link.py build and the Lua import must give the same bridge.

usage: check_schema.py <home after test_module.lua phase 2> <scratch file>
"""
import os
import re
import sqlite3
import subprocess
import sys

home, out = sys.argv[1], sys.argv[2]
tool = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "nitmod_link.py")
if os.path.exists(out):
    os.remove(out)
# --server: a local port nobody answers on (the tool refuses to --write while a game server answers)
subprocess.run([sys.executable, tool, "build", "--write", "--server", "127.0.0.1:9", "--bridge", out,
                os.path.join(home, "srv1/nitmod/NITMOD_DB.sqlite"),
                os.path.join(home, "srv2/nitmod_custom/NITMOD_DB.sqlite"),
                os.path.join(home, "srv3/nitmod/NITMOD_DB.sqlite")], check=True)
lua_bridge = os.path.join(home, "legacy_eg/nitmod_import.sqlite")


def schema(path):
    con = sqlite3.connect(path)
    return {n: re.sub(r"\s+", " ", s) for n, s in con.execute("SELECT name, sql FROM sqlite_master WHERE sql IS NOT NULL")}


def rows(path, sql):
    return sqlite3.connect(path).execute(sql).fetchall()


assert schema(out) == schema(lua_bridge), "schema differs"
q = ("SELECT n_guid, link_hash, name, ip, mac, level, last_seen, xp0, xp1, xp2, xp3, xp4, xp5, xp6 "
     "FROM nitmod_users ORDER BY 1")
assert rows(out, q) == rows(lua_bridge, q), "users differ"     # includes the SHA-1 link hashes
q = "SELECT kind, n_guid, ip, made, expires, reason, issuer FROM nitmod_bans ORDER BY 1, 2, 3"
assert rows(out, q) == rows(lua_bridge, q), "bans differ"
print("python and lua bridges identical")
