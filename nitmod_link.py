#!/usr/bin/env python3
"""
nitmod_link.py - carry N!tmod XP over to an ET:Legacy based mod (eGmod).

N!tmod keys its players by n_guid (nkey.dat, base64), ET:Legacy keys them by
cl_guid (etkey, seeded MD5). The two only meet on the player's machine, so a
player is linked once (n_guid -> cl_guid) and the XP then moves into the
xpsave_users table of the mod's etl.db.

Everything is kept in one bridge database next to etl.db (default
nitmod_import.sqlite in the mod folder). The eGmod server Lua module
nitmod_link.lua reads the same file.

Subcommands
  guid      show cl_guid, n_guid and link hash from a player's key files
  build     load one or more N!tmod NITMOD_DB.sqlite files into the bridge
  harvest   read n_guid + cl_guid pairs from running N!tmod servers (rcon)
  link      link one n_guid to one cl_guid by hand (admin decision)
  pending   list links and levels that wait for an admin
  approve   approve a pending link       reject   reject a pending link
  approve-level / reject-level   decide a WolfAdmin level that waits (cl_guid)
  apply     write approved links into etl.db (server stopped)
  show      show what a cl_guid or n_guid has in the bridge and etl.db

build and apply are dry runs unless --write is given: they work on temporary
copies and print what would change. With --write they first check that the
game server is stopped (--server HOST:PORT, and on Linux and Windows that no
other process has the files open), back the files up next to themselves
(<file>.bak-<time>), and make all changes in one transaction. Running them a
second time changes nothing.

Python 3.8+, standard library only.
"""

import argparse
import base64
import hashlib
import math
import os
import re
import shutil
import socket
import sqlite3
import struct
import sys
import tempfile
import time

SK_NUM_SKILLS = 7
LINK_SALT = "eGmod-nitmod-link:"
CL_GUID_RE = re.compile(r"^[0-9A-F]{32}$")
N_GUID_RE = re.compile(r"^[0-9A-Za-z]{32}$")
MERGES = ("max", "add", "replace", "skip")

BRIDGE_SCHEMA = """
CREATE TABLE IF NOT EXISTS nitmod_users (
    n_guid    TEXT PRIMARY KEY NOT NULL,
    link_hash TEXT NOT NULL UNIQUE,
    name      TEXT,
    ip        TEXT,
    mac       TEXT,
    level     INT,
    xp0 INT NOT NULL DEFAULT 0, xp1 INT NOT NULL DEFAULT 0,
    xp2 INT NOT NULL DEFAULT 0, xp3 INT NOT NULL DEFAULT 0,
    xp4 INT NOT NULL DEFAULT 0, xp5 INT NOT NULL DEFAULT 0,
    xp6 INT NOT NULL DEFAULT 0,
    last_seen INT,
    sources   TEXT
);
CREATE TABLE IF NOT EXISTS guid_link (
    n_guid  TEXT PRIMARY KEY NOT NULL,
    cl_guid TEXT NOT NULL,
    method  TEXT NOT NULL,
    status  TEXT NOT NULL CHECK (status IN ('pending','approved','applied','rejected')),
    created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    applied TEXT,
    note    TEXT
);
CREATE INDEX IF NOT EXISTS guid_link_cl_guid ON guid_link (cl_guid);
CREATE TABLE IF NOT EXISTS nitmod_bans (
    kind    TEXT NOT NULL CHECK (kind IN ('ban','mute')),
    n_guid  TEXT NOT NULL DEFAULT '',
    ip      TEXT NOT NULL DEFAULT '',
    made    TEXT NOT NULL DEFAULT '',
    name    TEXT,
    reason  TEXT,
    expires INT NOT NULL DEFAULT 0,
    issuer  TEXT,
    source  TEXT,
    state   TEXT NOT NULL DEFAULT 'active' CHECK (state IN ('active','transferred','lifted')),
    cl_guid TEXT,
    PRIMARY KEY (kind, n_guid, ip, made)
);
CREATE TABLE IF NOT EXISTS import_log (
    path     TEXT PRIMARY KEY NOT NULL,
    imported TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    users    INT,
    bans     INT,
    mutes    INT
);
CREATE TABLE IF NOT EXISTS level_grant (
    cl_guid TEXT PRIMARY KEY NOT NULL,
    level   INT NOT NULL,
    status  TEXT NOT NULL CHECK (status IN ('pending','approved','applied','rejected')),
    created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    decided TEXT
);
"""
# the same schema as luascripts/nitmod_link/nitmod_link.lua (2.1), which also creates it


# --------------------------------------------------------------------------
# GUIDs
# --------------------------------------------------------------------------

def _md5_seeded(data, seed):
    """MD5 with ET's seeded start state (MD5InitSeed in ET:Legacy md5.c)."""
    mask = 0xFFFFFFFF
    shifts = [7, 12, 17, 22] * 4 + [5, 9, 14, 20] * 4 + [4, 11, 16, 23] * 4 + [6, 10, 15, 21] * 4
    consts = [int(abs(math.sin(i + 1)) * 2 ** 32) & mask for i in range(64)]
    state = [(0x67452301 + seed * 11) & mask, (0xEFCDAB89 + seed * 71) & mask,
             (0x98BADCFE + seed * 37) & mask, (0x10325476 + seed * 97) & mask]
    msg = data + b"\x80" + b"\x00" * ((55 - len(data)) % 64) + struct.pack("<Q", (8 * len(data)) & 0xFFFFFFFFFFFFFFFF)
    for off in range(0, len(msg), 64):
        words = struct.unpack("<16I", msg[off:off + 64])
        a, b, c, d = state
        for i in range(64):
            if i < 16:
                f, g = (b & c) | (~b & d), i
            elif i < 32:
                f, g = (d & b) | (~d & c), (5 * i + 1) % 16
            elif i < 48:
                f, g = b ^ c ^ d, (3 * i + 5) % 16
            else:
                f, g = c ^ (b | ~d), (7 * i) % 16
            f = (f + a + consts[i] + words[g]) & mask
            a, d, c = d, c, b
            b = (b + ((f << shifts[i]) | (f >> (32 - shifts[i])))) & mask
        state = [(x + y) & mask for x, y in zip(state, (a, b, c, d))]
    return struct.pack("<4I", *state).hex()


def cl_guid_from_etkey(raw):
    """cl_guid as the ET:Legacy client computes it (Com_MD5FileETCompat)."""
    if len(raw) < 28:
        raise ValueError("etkey is %d bytes, needs at least 28" % len(raw))
    key = raw[10:28].split(b"\x00")[0]
    first = _md5_seeded(key, 0x00B684A3)
    return _md5_seeded(first.encode("ascii"), 0x00051A56).upper()


def n_guid_valid(n_guid):
    """N!tmod's own test: 32 characters whose byte sum divides by 100."""
    return bool(n_guid) and N_GUID_RE.match(n_guid) is not None \
        and sum(n_guid.encode("ascii")) % 100 == 0


def n_guid_from_nkey(raw):
    """n_guid as the N!tmod client reads it: nkey.dat (2.3.x, nitrox_ReadNKey) and
    nckey.dat (nitmod_custom, NITMOD_DecodeNKey) are both plain base64 of the GUID."""
    # older clients wrote a fixed 100-byte buffer: base64, NUL, then leftover bytes;
    # N!tmod reads it as a C string, so only the part before the first NUL counts
    data = raw.split(b"\x00")[0].strip()
    try:
        text = base64.b64decode(data + b"=" * (-len(data) % 4)).split(b"\x00")[0]
    except ValueError:
        raise ValueError("nkey.dat is not base64")
    n_guid = text.decode("latin-1")
    if not n_guid_valid(n_guid):
        raise ValueError("nkey.dat does not hold a valid n_guid (N!tmod would make a new one)")
    return n_guid


def link_hash(n_guid):
    """What the player's client sends as nm_link: never the n_guid itself."""
    return hashlib.sha1((LINK_SALT + n_guid).encode("ascii")).hexdigest().upper()


def norm_cl_guid(value):
    value = (value or "").strip().upper()
    return value if CL_GUID_RE.match(value) else None


# --------------------------------------------------------------------------
# N!tmod XP and ET:Legacy xpsave blobs
# --------------------------------------------------------------------------

def parse_nitmod_xp(field):
    """users.xp is base64 of 'S0\\<xp>\\S1\\<xp>\\...'; returns 7 ints."""
    xp = [0] * SK_NUM_SKILLS
    if not field:
        return xp
    try:
        text = base64.b64decode(field + "=" * (-len(field) % 4)).decode("latin-1")
    except (ValueError, UnicodeDecodeError):
        return xp
    parts = text.strip("\\").split("\\")
    for key, value in zip(parts[0::2], parts[1::2]):
        if len(key) == 2 and key[0] == "S" and key[1].isdigit() and int(key[1]) < SK_NUM_SKILLS:
            try:
                xp[int(key[1])] = max(0, min(int(float(value)), 2 ** 31 - 1))
            except ValueError:
                pass
    return xp


def pack_ints(values):
    return struct.pack("<%di" % SK_NUM_SKILLS, *values)


def unpack_ints(blob):
    if not blob or len(blob) < 4 * SK_NUM_SKILLS:
        return [0] * SK_NUM_SKILLS
    return list(struct.unpack("<%di" % SK_NUM_SKILLS, blob[:4 * SK_NUM_SKILLS]))


def merge_xp(old, new, how):
    if old is None or how == "replace":
        return list(new)
    if how == "skip":
        return list(old)
    if how == "add":
        return [min(a + b, 2 ** 31 - 1) for a, b in zip(old, new)]
    return [max(a, b) for a, b in zip(old, new)]


# --------------------------------------------------------------------------
# databases
# --------------------------------------------------------------------------

def open_bridge(path):
    con = sqlite3.connect(path, timeout=10)
    con.executescript(BRIDGE_SCHEMA)
    return con


def schema_statements():
    return [stmt.strip() for stmt in BRIDGE_SCHEMA.split(";") if stmt.strip()]


def open_ro(path):
    if not os.path.isfile(path):
        sys.exit("no such file: %s" % path)
    return sqlite3.connect("file:%s?mode=ro" % os.path.abspath(path).replace("\\", "/"), uri=True)


# --------------------------------------------------------------------------
# --write safety: server stopped, backups, dry runs on copies
# --------------------------------------------------------------------------

PROBE_TRIES, PROBE_WAIT = 3, 1.2


def server_answers(addr, tries=None, wait=None):
    """True when a game server answers getstatus at host:port. The VPS firewall passes about one
    packet per second, so a lost packet is retried."""
    tries, wait = tries or PROBE_TRIES, wait or PROBE_WAIT
    host, _, port = addr.rpartition(":")
    host = host.strip("[]") or "127.0.0.1"
    try:
        family, kind, proto, _, sockaddr = socket.getaddrinfo(host, int(port), 0, socket.SOCK_DGRAM)[0]
    except (socket.gaierror, ValueError) as err:
        sys.exit("--server %s: %s" % (addr, err))
    sock = socket.socket(family, kind, proto)
    try:
        for _ in range(tries):
            sock.sendto(b"\xff\xff\xff\xffgetstatus", sockaddr)
            sock.settimeout(wait)
            try:
                if sock.recv(65536).startswith(b"\xff\xff\xff\xff"):
                    return True
            except socket.timeout:
                continue
            except OSError:          # Windows: port unreachable (nothing listens)
                time.sleep(wait)
                continue
        return False
    finally:
        sock.close()


def files_open_elsewhere(paths):
    """Processes other than this one that hold one of `paths` open: (["path: pid name"], how checked).
    A running ET:Legacy server keeps etl.db open for the whole game."""
    paths = [p for p in paths if os.path.exists(p)]
    if sys.platform.startswith("linux") and os.path.isdir("/proc"):
        targets = {os.path.realpath(p): p for p in paths}
        busy, denied = [], 0
        for pid in os.listdir("/proc"):
            if not pid.isdigit() or int(pid) == os.getpid():
                continue
            try:
                fds = os.listdir("/proc/%s/fd" % pid)
            except PermissionError:
                denied += 1
                continue
            except OSError:
                continue
            for fd in fds:
                try:
                    link = os.readlink("/proc/%s/fd/%s" % (pid, fd))
                except OSError:
                    continue
                if link in targets:
                    try:
                        with open("/proc/%s/comm" % pid) as fh:
                            name = fh.read().strip()
                    except OSError:
                        name = "?"
                    busy.append("%s: open in process %s (%s)" % (targets[link], pid, name))
        how = "all processes" if not denied else "%d processes could not be checked (not yours)" % denied
        return busy, how
    if os.name == "nt":
        import ctypes
        k32 = ctypes.WinDLL("kernel32", use_last_error=True)
        k32.CreateFileW.restype = ctypes.c_void_p
        k32.CreateFileW.argtypes = [ctypes.c_wchar_p, ctypes.c_uint32, ctypes.c_uint32, ctypes.c_void_p,
                                    ctypes.c_uint32, ctypes.c_uint32, ctypes.c_void_p]
        busy = []
        for p in paths:
            # no sharing at all: fails with a sharing violation while any other process has the file open
            h = k32.CreateFileW(os.path.abspath(p), 0x80000000, 0, None, 3, 0x80, None)
            if h is None or h == ctypes.c_void_p(-1).value:
                if ctypes.get_last_error() == 32:
                    busy.append("%s: open in another process" % p)
            else:
                k32.CloseHandle(ctypes.c_void_p(h))
        return busy, "all processes"
    return [], "not checked on this system"


def check_stopped(servers, files):
    """Refuse (exit) while the game server runs."""
    problems = []
    for addr in servers:
        if server_answers(addr):
            problems.append("the game server at %s answers" % addr)
        else:
            print("server check: no answer from %s" % addr)
    busy, how = files_open_elsewhere(files)
    problems += busy
    print("server check: open files looked up (%s)" % how)
    if problems:
        sys.exit("refused: the game server is running\n  " + "\n  ".join(problems)
                 + "\nStop it first (a running server overwrites etl.db rows of online players and uses the bridge).")


def copy_db(src, dest):
    """A consistent copy of an SQLite file (the backup API, not a byte copy)."""
    s = open_ro(src)
    d = sqlite3.connect(dest)
    try:
        s.backup(d)
    finally:
        d.close()
        s.close()


def backup_db(path):
    base = "%s.bak-%s" % (path, time.strftime("%Y%m%d-%H%M%S"))
    dest, n = base, 1
    while os.path.exists(dest):
        dest, n = "%s-%d" % (base, n), n + 1
    copy_db(path, dest)
    return dest


def run_on_targets(args, targets, work):
    """Runs work({name: path}) on the real files (--write) or on temporary copies (dry run).
    work makes all its changes in one transaction."""
    if args.write:
        if not args.server:
            sys.exit("--write needs --server HOST:PORT: the game server that uses these files, so the tool can "
                     "check that it is stopped (repeat it for more servers)")
        existing = [p for p in targets.values() if os.path.exists(p)]
        check_stopped(args.server, existing)
        for p in existing:
            print("backup  %s" % backup_db(p))
        work(targets)
        return
    tmp = tempfile.mkdtemp(prefix="nitmod_link-dry-")
    try:
        copies = {}
        for name, p in targets.items():
            copies[name] = os.path.join(tmp, name + ".sqlite")
            if os.path.exists(p):
                copy_db(p, copies[name])
        work(copies)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("dry run: nothing written; add --write (and --server HOST:PORT) to make these changes")


def transaction(con, fn):
    con.execute("BEGIN IMMEDIATE")
    try:
        result = fn()
    except BaseException:
        con.execute("ROLLBACK")
        raise
    con.execute("COMMIT")
    return result


def cmd_guid(args):
    if args.etkey:
        with open(args.etkey, "rb") as fh:
            print("cl_guid   %s" % cl_guid_from_etkey(fh.read()))
    for path in args.nkey or []:
        with open(path, "rb") as fh:
            try:
                n_guid = n_guid_from_nkey(fh.read())
            except ValueError as err:
                print("%s: %s" % (path, err))
                continue
        print("n_guid    %s   (%s)" % (n_guid, path))
        print("nm_link   %s" % link_hash(n_guid))


def cmd_build(args):
    for path in args.nitmod_db:
        if not os.path.isfile(path):
            sys.exit("no such file: %s" % path)
    run_on_targets(args, {"bridge": args.bridge}, lambda t: build_into(t["bridge"], args.nitmod_db, args.tag))


def build_into(bridge_path, nitmod_dbs, tag_arg=None):
    """Loads the N!tmod databases into the bridge in one transaction; returns the counts."""
    bridge = sqlite3.connect(bridge_path, timeout=10, isolation_level=None)
    count = {"read": 0, "skipped": 0, "new": 0, "updated": 0, "same": 0, "sanctions": 0, "new_sanctions": 0}

    def work():
        for stmt in schema_statements():
            bridge.execute(stmt)
        for path in nitmod_dbs:
            tag = tag_arg or os.path.basename(os.path.dirname(os.path.abspath(path))) or path
            src = open_ro(path)
            src.row_factory = sqlite3.Row
            for row in src.execute("SELECT name, guid, ip, mac, level, xp, timestamp FROM users"):
                n_guid = (row["guid"] or "").strip()
                if not n_guid_valid(n_guid):
                    count["skipped"] += 1          # bots and broken rows; N!tmod drops them too
                    continue
                count["read"] += 1
                count[_upsert_user(bridge, n_guid, row, parse_nitmod_xp(row["xp"]), tag)] += 1
            read, new = _import_bans(bridge, src, tag)
            count["sanctions"] += read
            count["new_sanctions"] += new
            src.close()
        count["total"] = bridge.execute("SELECT count(*) FROM nitmod_users").fetchone()[0]

    try:
        transaction(bridge, work)
    finally:
        bridge.close()
    print("read %d valid users (%d skipped), %d running bans/mutes" % (count["read"], count["skipped"], count["sanctions"]))
    print("changes: %d new users, %d updated, %d unchanged, %d new bans/mutes; bridge holds %d n_guids"
          % (count["new"], count["updated"], count["same"], count["new_sanctions"], count["total"]))
    return count


def _strip_port(ip):
    ip = (ip or "").strip()
    if ip.startswith("["):
        return ip[1:].split("]")[0]
    return ip.rsplit(":", 1)[0] if ip.count(":") == 1 else ip


def _import_bans(bridge, src, tag):
    """Running N!tmod bans and mutes (expires 0 = permanent, else unix time), as the Lua module does.
    Returns (running rows read, rows new in the bridge)."""
    now, count, new = int(time.time()), 0, 0
    for kind, table, by in (("ban", "bans", "banner"), ("mute", "mutes", "muter")):
        if not src.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (table,)).fetchone():
            continue
        # table and column names come from the fixed list above, never from input
        for row in src.execute("SELECT guid, ip, made, name, reason, expires, %s FROM %s" % (by, table)):
            n_guid = (row[0] or "").strip()
            n_guid = n_guid if n_guid_valid(n_guid) else ""
            ip = _strip_port(row[1])
            ip = ip if re.match(r"^[0-9A-Fa-f.:]{1,45}$", ip) else ""
            try:
                expires = int(float(row[5] or 0))
            except ValueError:
                expires = 0
            if (n_guid or ip) and (expires == 0 or expires > now):
                cur = bridge.execute("INSERT OR IGNORE INTO nitmod_bans (kind, n_guid, ip, made, name, reason, "
                                     "expires, issuer, source) VALUES (?,?,?,?,?,?,?,?,?)",
                                     (kind, n_guid, ip, row[2] or "", row[3], row[4], expires, row[6], tag))
                count += 1
                new += cur.rowcount
    return count, new


def _int(value):
    try:
        return int(float(value or 0))
    except (TypeError, ValueError):
        return 0


def _upsert_user(bridge, n_guid, row, xp, tag):
    """Same rules as the Lua import (upsert_user). Returns 'new', 'updated' or 'same'; a row that would not
    change is not written, so a second build changes nothing."""
    old = bridge.execute("SELECT xp0,xp1,xp2,xp3,xp4,xp5,xp6,last_seen,sources,name,ip,mac,level "
                         "FROM nitmod_users WHERE n_guid = ?", (n_guid,)).fetchone()
    stamp, ip, level = _int(row["timestamp"]), _strip_port(row["ip"]), _int(row["level"])
    if old is None:
        bridge.execute("INSERT INTO nitmod_users (n_guid, link_hash, name, ip, mac, level, "
                       "xp0,xp1,xp2,xp3,xp4,xp5,xp6, last_seen, sources) "
                       "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                       (n_guid, link_hash(n_guid), row["name"], ip, row["mac"], level, *xp, stamp, tag))
        return "new"
    best = [max(a, b) for a, b in zip(old[:SK_NUM_SKILLS], xp)]   # same player on several servers
    sources = ",".join(sorted(set((old[8] or "").split(",") + [tag]) - {""}))
    newer = stamp >= (old[7] or 0)
    values = best + [max(old[7] or 0, stamp), sources,
                     row["name"] if newer else old[9], ip if newer else old[10], row["mac"] if newer else old[11],
                     max(old[12] or 0, level)]
    if values == list(old[:SK_NUM_SKILLS]) + [old[7], old[8], old[9], old[10], old[11], old[12]]:
        return "same"
    bridge.execute("UPDATE nitmod_users SET xp0=?,xp1=?,xp2=?,xp3=?,xp4=?,xp5=?,xp6=?, last_seen=?, sources=?, "
                   "name=?, ip=?, mac=?, level=? WHERE n_guid=?", (*values, n_guid))
    return "updated"


def add_link(bridge, n_guid, cl_guid, method, status, note=None, replace_rejected=False):
    """Returns 'new', 'replaced', 'same' or 'conflict:<other cl_guid>'. An admin's manual link replaces a rejected
    one; an approved pair (harvest, manual) replaces a claim that only waits for an admin."""
    old = bridge.execute("SELECT cl_guid, status FROM guid_link WHERE n_guid = ?", (n_guid,)).fetchone()
    if old is not None:
        replace = (replace_rejected and old[1] == "rejected") or (old[1] == "pending" and status == "approved")
        if not replace:
            return "same" if old[0] == cl_guid else "conflict:" + old[0]
    bridge.execute("INSERT OR REPLACE INTO guid_link (n_guid, cl_guid, method, status, note) VALUES (?,?,?,?,?)",
                   (n_guid, cl_guid, method, status, note))
    return "new" if old is None else "replaced"


def cmd_link(args):
    cl_guid = norm_cl_guid(args.cl_guid)
    if not cl_guid or not n_guid_valid(args.n_guid):
        sys.exit("need a 32-hex cl_guid and a valid n_guid")
    bridge = open_bridge(args.bridge)
    print(add_link(bridge, args.n_guid, cl_guid, "manual", "approved", args.note, replace_rejected=True))
    bridge.commit()


def cmd_pending(args):
    bridge = open_bridge(args.bridge)
    rows = bridge.execute("SELECT l.n_guid, l.cl_guid, l.method, l.created, l.note, u.name, u.ip "
                          "FROM guid_link l LEFT JOIN nitmod_users u USING (n_guid) "
                          "WHERE l.status = 'pending' ORDER BY l.created").fetchall()
    for r in rows:
        print("%s -> %s  %s  %s  nitmod name %r ip %s  %s" % (r[0], r[1], r[2], r[3], r[5], r[6], r[4] or ""))
    print("%d link(s) pending" % len(rows))
    levels = bridge.execute("SELECT cl_guid, level, created FROM level_grant WHERE status = 'pending' "
                            "ORDER BY created").fetchall()
    for r in levels:
        print("level %s -> WolfAdmin level %d  (link approved by IP, %s)" % r)
    print("%d level(s) pending" % len(levels))


def cmd_set_status(args, status):
    bridge = open_bridge(args.bridge)
    cur = bridge.execute("UPDATE guid_link SET status = ? WHERE n_guid = ? AND status = 'pending'",
                         (status, args.n_guid))
    bridge.commit()
    print("%s: %d link(s)" % (status, cur.rowcount))


def cmd_set_level(args, status):
    bridge = open_bridge(args.bridge)
    cur = bridge.execute("UPDATE level_grant SET status = ?, decided = CURRENT_TIMESTAMP "
                         "WHERE cl_guid = ? AND status IN ('pending', 'approved', 'rejected')",
                         (status, (args.cl_guid or "").strip().upper()))
    bridge.commit()
    print("%s: %d level(s)%s" % (status, cur.rowcount,
                                 " (given on the player's next connect)" if status == "approved" and cur.rowcount else ""))


def cmd_apply(args):
    if not os.path.isfile(args.etl_db):
        sys.exit("no such file: %s" % args.etl_db)
    run_on_targets(args, {"bridge": args.bridge, "etl": args.etl_db},
                   lambda t: apply_into(t["bridge"], t["etl"], args.merge))


def apply_into(bridge_path, etl_path, how):
    """Writes the XP of approved links into etl.db; bridge and etl.db change in one transaction
    (etl.db is attached to the bridge connection). Returns the number of cl_guids applied."""
    con = sqlite3.connect(bridge_path, timeout=10, isolation_level=None)
    try:
        for stmt in schema_statements():
            con.execute(stmt)
        con.execute("ATTACH DATABASE ? AS etl", (etl_path,))
        if con.execute("SELECT count(*) FROM etl.sqlite_master WHERE name = 'xpsave_users'").fetchone()[0] != 1:
            sys.exit("%s has no xpsave_users table: start the mod once with db_mode 2 so it creates it" % etl_path)

        def work():
            done = 0
            for (cl_guid,) in con.execute("SELECT DISTINCT cl_guid FROM guid_link WHERE status = 'approved' "
                                          "ORDER BY cl_guid").fetchall():
                xp = apply_one(con, cl_guid, how)
                if xp is not None:
                    done += 1
                    print("%s  %s" % (cl_guid, xp))
            return done

        done = transaction(con, work)
    finally:
        con.close()
    print("applied %d cl_guid(s) with merge=%s (WolfAdmin levels are carried over by the module on connect)"
          % (done, how))
    return done


def apply_one(con, cl_guid, how):
    """Same rule as nitmod_link.lua: best XP per skill over the player's n_guids, merged into etl.db
    (attached to con as 'etl')."""
    rows = con.execute("SELECT u.xp0,u.xp1,u.xp2,u.xp3,u.xp4,u.xp5,u.xp6 FROM guid_link l "
                       "JOIN nitmod_users u USING (n_guid) WHERE l.cl_guid = ? AND l.status = 'approved'",
                       (cl_guid,)).fetchall()
    if not rows:
        return None
    nitmod = [max(col) for col in zip(*rows)]
    old = con.execute("SELECT skills, medals FROM etl.xpsave_users WHERE guid = ?", (cl_guid,)).fetchone()
    if old is None:
        if any(nitmod):
            con.execute("INSERT INTO etl.xpsave_users (guid, skills, medals, created, updated) "
                        "VALUES (?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)",
                        (cl_guid, pack_ints(nitmod), pack_ints([0] * SK_NUM_SKILLS)))
        result = nitmod
    else:
        result = merge_xp(unpack_ints(old[0]), nitmod, how)
        con.execute("UPDATE etl.xpsave_users SET skills = ?, updated = CURRENT_TIMESTAMP WHERE guid = ?",
                    (pack_ints(result), cl_guid))
    con.execute("UPDATE guid_link SET status = 'applied', applied = CURRENT_TIMESTAMP "
                "WHERE cl_guid = ? AND status = 'approved'", (cl_guid,))
    return result


def cmd_show(args):
    bridge = open_bridge(args.bridge)
    key = args.guid.strip()
    for r in bridge.execute("SELECT l.n_guid, l.cl_guid, l.status, l.method, u.name, "
                            "u.xp0,u.xp1,u.xp2,u.xp3,u.xp4,u.xp5,u.xp6 FROM guid_link l "
                            "LEFT JOIN nitmod_users u USING (n_guid) WHERE l.n_guid = ? OR l.cl_guid = ?",
                            (key, key.upper())):
        print("link  %s -> %s  %s (%s)  nitmod %r xp %s" % (r[0], r[1], r[2], r[3], r[4], list(r[5:])))
    u = bridge.execute("SELECT name, ip, level, xp0,xp1,xp2,xp3,xp4,xp5,xp6, sources FROM nitmod_users "
                       "WHERE n_guid = ?", (key,)).fetchone()
    if u:
        print("nitmod %r ip %s level %s xp %s from %s" % (u[0], u[1], u[2], list(u[3:10]), u[10]))
    if args.etl_db:
        row = open_ro(args.etl_db).execute("SELECT skills, medals, updated FROM xpsave_users WHERE guid = ?",
                                           (key.upper(),)).fetchone()
        if row:
            print("etl.db skills %s medals %s updated %s" % (unpack_ints(row[0]), unpack_ints(row[1]), row[2]))


# --------------------------------------------------------------------------
# harvest: rcon status + dumpuser on running N!tmod servers
# --------------------------------------------------------------------------

STATUS_RE = re.compile(r"^\s*(\d+)\s+(-?\d+)\s+(\S+)\s+(.*?)\s+(\d+)\s+(\S+)\s+(\d+)\s+(\d+)(?:\s+(\d+))?\s*$")
ADDR_RE = re.compile(r"^\[?[0-9A-Fa-f.:]+\]?:\d+$")


class Rcon(object):
    """Out-of-band rcon. The VPS firewall passes about one such packet per second per
    destination, so every request waits `gap` seconds after the last one."""

    def __init__(self, host, port, password, gap=1.2):
        self.addr = (host, port)
        self.password = password
        self.gap = gap
        self.last = 0.0
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

    def __call__(self, command):
        wait = self.last + self.gap - time.time()
        if wait > 0:
            time.sleep(wait)
        self.sock.sendto(b"\xff\xff\xff\xffrcon \"%s\" %s" % (self.password.encode("latin-1"),
                                                              command.encode("latin-1")), self.addr)
        self.last = time.time()
        out, deadline = [], time.time() + 1.0
        while time.time() < deadline:
            self.sock.settimeout(max(0.05, deadline - time.time()))
            try:
                data = self.sock.recv(65536)
            except socket.timeout:
                break
            if data.startswith(b"\xff\xff\xff\xffprint\n"):
                out.append(data[10:].decode("latin-1"))
                deadline = time.time() + 0.3      # more packets may follow
        return "".join(out)


def parse_status(text):
    players = []
    for line in text.splitlines():
        m = STATUS_RE.match(line)
        if m and ADDR_RE.match(m.group(6)):
            players.append({"slot": int(m.group(1)), "name": m.group(4).strip(),
                            "ip": m.group(6).rsplit(":", 1)[0].strip("[]")})
    return players


def parse_userinfo(text):
    info, started = {}, False
    for line in text.splitlines():
        if line.startswith("--------"):
            started = True
            continue
        if started and line.strip():
            parts = line.split(None, 1)
            info[parts[0]] = parts[1].strip() if len(parts) > 1 else ""
    return info


def strip_colors(name):
    return re.sub(r"\^.", "", name)


def harvest_once(rcon, bridge, tag, dry_run):
    status = rcon("status")
    if "Bad rconpassword" in status or "No rconpassword" in status:
        sys.exit("%s: %s" % (tag, status.strip()))
    if "map" not in status:
        print("%s: no status reply (packet dropped, wrong address or server down)" % tag)
        return 0, 0
    players = parse_status(status)
    names = [strip_colors(p["name"]).lower() for p in players]
    found = 0
    for p in players:
        clean = strip_colors(p["name"]).lower()
        if names.count(clean) != 1 or '"' in p["name"] or not clean:
            continue      # dumpuser looks players up by name: only unique names are safe
        # status adds ^7 to every name, dumpuser also matches the colour-free name
        info = parse_userinfo(rcon('dumpuser "%s"' % strip_colors(p["name"])))
        # N!tmod 2.3.x sends n_guid (nkey.dat), nitmod_custom sends nc_guid (nckey.dat)
        cl_guid = norm_cl_guid(info.get("cl_guid"))
        n_guid = info.get("n_guid") or info.get("nc_guid") or ""
        if strip_colors(info.get("name", "")).lower() != clean:
            continue      # someone renamed between the two requests, or no reply
        if not cl_guid or not n_guid_valid(n_guid):
            continue      # 2.60b client (no etkey guid) or no N!tmod client
        found += 1
        result = "dry-run" if dry_run else add_link(bridge, n_guid, cl_guid, "harvest:" + tag, "approved")
        print("%s  %-24s %s -> %s  %s" % (tag, p["name"][:24], n_guid, cl_guid, result))
    if not dry_run:
        bridge.commit()
    return len(players), found


def cmd_harvest(args):
    password = os.environ.get(args.password_env) if args.password_env else None
    if args.password_file:
        with open(args.password_file) as fh:
            password = fh.read().strip()
    if not password:
        sys.exit("give the rcon password with --password-env NAME or --password-file FILE")
    host, _, port = args.server.rpartition(":")
    rcon = Rcon(host or "127.0.0.1", int(port), password)
    bridge = open_bridge(args.bridge)
    tag = args.tag or args.server
    while True:
        seen, found = harvest_once(rcon, bridge, tag, args.dry_run)
        print("%s  %s: %d players, %d pairs" % (time.strftime("%H:%M:%S"), tag, seen, found))
        if args.once:
            break
        time.sleep(args.interval)


# --------------------------------------------------------------------------

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("guid", help="compute guids from a player's key files")
    p.add_argument("--etkey", help="etmain/etkey")
    p.add_argument("--nkey", action="append", help="nitmod/nkey.dat or nitmod_custom/nckey.dat (repeatable)")

    def bridge_arg(q):
        q.add_argument("--bridge", required=True, help="bridge database, e.g. <homepath>/legacy_eg/nitmod_import.sqlite")

    def write_args(q):
        q.add_argument("--write", action="store_true",
                       help="change the files (default: dry run on temporary copies, nothing written)")
        q.add_argument("--server", action="append", metavar="HOST:PORT",
                       help="with --write: the game server that uses these files; the tool refuses while it "
                            "answers (repeatable)")

    p = sub.add_parser("build", help="load N!tmod databases into the bridge (dry run unless --write)")
    bridge_arg(p)
    write_args(p)
    p.add_argument("--tag", help="source name stored with the rows (default: the DB's folder)")
    p.add_argument("nitmod_db", nargs="+", help="NITMOD_DB.sqlite files (read only)")

    p = sub.add_parser("harvest", help="collect n_guid/cl_guid pairs from running N!tmod servers")
    bridge_arg(p)
    p.add_argument("--server", required=True, help="host:port of the N!tmod server")
    p.add_argument("--password-env", help="environment variable holding the rcon password")
    p.add_argument("--password-file", help="file holding the rcon password")
    p.add_argument("--tag", help="name stored with the pairs")
    p.add_argument("--interval", type=int, default=120, help="seconds between rounds")
    p.add_argument("--once", action="store_true")
    p.add_argument("--dry-run", action="store_true", help="print pairs, store nothing")

    p = sub.add_parser("link", help="link an n_guid to a cl_guid by hand")
    bridge_arg(p)
    p.add_argument("n_guid")
    p.add_argument("cl_guid")
    p.add_argument("--note")

    p = sub.add_parser("pending", help="list links waiting for an admin")
    bridge_arg(p)
    for name in ("approve", "reject"):
        p = sub.add_parser(name, help="%s a pending link" % name)
        bridge_arg(p)
        p.add_argument("n_guid")
    for name in ("approve-level", "reject-level"):
        p = sub.add_parser(name, help="%s a WolfAdmin level that waits for an admin" % name.split("-")[0])
        bridge_arg(p)
        p.add_argument("cl_guid")

    p = sub.add_parser("apply", help="write approved links into etl.db (server stopped; dry run unless --write)")
    bridge_arg(p)
    write_args(p)
    p.add_argument("--etl-db", required=True)
    p.add_argument("--merge", choices=MERGES, default="max",
                   help="when the cl_guid already has XP in etl.db (default: max per skill)")
    p.add_argument("--server-stopped", action="store_true", help=argparse.SUPPRESS)   # 2.0: replaced by --write

    p = sub.add_parser("show", help="show one player by n_guid or cl_guid")
    bridge_arg(p)
    p.add_argument("guid")
    p.add_argument("--etl-db")

    args = ap.parse_args(argv)
    handlers = {"guid": cmd_guid, "build": cmd_build, "harvest": cmd_harvest, "link": cmd_link,
                "pending": cmd_pending, "apply": cmd_apply, "show": cmd_show,
                "approve": lambda a: cmd_set_status(a, "approved"),
                "reject": lambda a: cmd_set_status(a, "rejected"),
                "approve-level": lambda a: cmd_set_level(a, "approved"),
                "reject-level": lambda a: cmd_set_level(a, "rejected")}
    handlers[args.cmd](args)


if __name__ == "__main__":
    main()
