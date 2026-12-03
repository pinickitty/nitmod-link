#!/usr/bin/env python3
"""Build the two release zips of nitmod_link.

    python3 tools/build_release.py --wolfadmin <extracted WolfAdmin 1.2.1 release> [--out dist] [--allow-dirty]

<extracted WolfAdmin release> is the folder from https://mirror.etlegacy.com/wolfadmin/wolfadmin.tar.gz that holds
luascripts/, lualibs/, config/ and database/.

Writes to --out:
  nitmod_link-<version>.zip                  our files only (for servers that already run WolfAdmin, or none)
  nitmod_link-<version>-with-wolfadmin.zip   WolfAdmin 1.2.1, fixed for eGmod, with nitmod_link added: a complete
                                             legacy_eg/ folder for a first-time setup
  SHA256SUMS.txt

The zips are built from the files as committed (the working tree must be clean unless --allow-dirty) with fixed
timestamps, so the same commit and WolfAdmin release give the same zips.
"""
import argparse
import hashlib
import os
import re
import sqlite3
import subprocess
import sys
import tempfile
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MOD = "legacy_eg"
WOLFADMIN_VERSION = "1.2.1"
WOLFADMIN_SOURCE = "https://mirror.etlegacy.com/wolfadmin/wolfadmin.tar.gz"
ORIGINAL_LINE = 'local luasql = require "luasql.sqlite3"'
PATCHED_LINE = ('local luasql = wolfa_requireModule("db.luasql_compat") '
                '-- changed for eGmod by nitmod_link, see wolfadmin/CHANGES.txt')
EXECUTABLE = {"install/install_server.sh", "client/set_nmlink.sh", "nitmod_link.py"}

# repository files shipped in both zips (path in the repo -> path in the zip, below the zip's top folder)
COMMON = {
    "README.md": "README.md",
    "CHANGELOG.md": "CHANGELOG.md",
    "LICENSE.md": "LICENSE.md",
    "nitmod_link.py": "nitmod_link.py",
    "client/set_nmlink.ps1": "client/set_nmlink.ps1",
    "client/set_nmlink.sh": "client/set_nmlink.sh",
    "install/server.cfg.example": "server.cfg.example",
    "luascripts/nitmod_link/nitmod_link.lua": MOD + "/luascripts/nitmod_link/nitmod_link.lua",
}
DOCS = ["SERVER_SETUP.md", "INSTALL.md", "ADMIN.md", "PLAYERS.md", "METHODOLOGY.md", "TESTING.md", "EGMOD_MENU_TEXT.md"]
STANDALONE_ONLY = {
    "install/install_server.sh": "install/install_server.sh",
    "luascripts/wolfadmin/db/luasql_compat.lua": MOD + "/luascripts/wolfadmin/db/luasql_compat.lua",
}

IMPORT_README = """Put copies of your N!tmod servers' NITMOD_DB.sqlite files here, under names that tell them apart,
e.g. server1_nitmod.sqlite and server2_nitmod_custom.sqlite, and list them in nml_import:

    set nml_import "legacy_eg/import/server1_nitmod.sqlite;legacy_eg/import/server2_nitmod_custom.sqlite"

Where N!tmod keeps the file and how to copy it safely: docs/SERVER_SETUP.md, section 6.
"""

START_FULL = """# nitmod_link {v} with WolfAdmin {wv}: start here

For a server that has **no WolfAdmin yet**. Follow **[docs/SERVER_SETUP.md](docs/SERVER_SETUP.md)** step by step.
The WolfAdmin that the ET:Legacy package puts in `legacy/` doesn't count: eGmod never loads it.

In short: copy the contents of `legacy_eg/` into your server's mod folder (with the server stopped), add the lines from
`server.cfg.example` to your server config, put copies of your N!tmod databases in `legacy_eg/import/`, start the server,
then make yourself WolfAdmin's server owner with `!setlevel <slot> 5` from the server console.

Already running WolfAdmin? Don't use this zip (its `wolfadmin.db` and `.toml` files would replace yours): use
`nitmod_link-{v}.zip`.

| folder / file | what it is |
|---|---|
| `legacy_eg/` | everything the server needs, in its place: copy into your mod folder |
| `server.cfg.example` | the config lines to add, with comments |
| `docs/` | setup guide, admin guide, player guide, how it was built and tested |
| `client/` | the script your players run once (`set_nmlink.ps1` for Windows, `set_nmlink.sh` for Linux/macOS) |
| `nitmod_link.py` | optional admin tool (Python 3): offline import, key checks; see `docs/ADMIN.md` |
| `wolfadmin/` | WolfAdmin's licence, readme, database scripts and the list of our change to it |
| `LICENSE.md` | GPL-3.0 |
"""

START_STANDALONE = """# nitmod_link {v}: start here

For a server that **already runs WolfAdmin** from its eGmod folder, or that runs no WolfAdmin at all (then nitmod_link
carries XP and refuses banned players, but can't apply mutes or admin levels). The WolfAdmin that the ET:Legacy
package puts in `legacy/` doesn't count: eGmod never loads it.

Setting up WolfAdmin for the first time? Use `nitmod_link-{v}-with-wolfadmin.zip` and `docs/SERVER_SETUP.md` instead.

Install on Linux (keeps your WolfAdmin config and database, applies WolfAdmin's eGmod fix):

```sh
sh install/install_server.sh /path/to/your/mod/folder
```

or by hand, and the rest of the setup: [docs/INSTALL.md](docs/INSTALL.md). Where the N!tmod databases are and how to copy
them: [docs/SERVER_SETUP.md](docs/SERVER_SETUP.md#6-bring-over-the-nitmod-databases).

| folder / file | what it is |
|---|---|
| `legacy_eg/luascripts/nitmod_link/nitmod_link.lua` | the module: goes to `<mod folder>/luascripts/nitmod_link/` |
| `legacy_eg/luascripts/wolfadmin/db/luasql_compat.lua` | WolfAdmin's eGmod fix: goes to `<mod folder>/luascripts/wolfadmin/db/`, plus a one-line change (see INSTALL.md) |
| `install/install_server.sh` | does the copying and the one-line change for you (Linux) |
| `server.cfg.example` | the config lines to add, with comments |
| `docs/`, `client/`, `nitmod_link.py`, `LICENSE.md` | guides, the players' script, the optional admin tool, GPL-3.0 |
"""

CHANGES = """WolfAdmin {wv} in this package
=============================

Source: {src}
        (WolfAdmin by Timo 'Timothy' Smit, GPL-3.0; licence in LICENSE.md next to this file)

Changed by nitmod_link {v} for eGmod:

1. luascripts/wolfadmin/db/sqlite3.lua, line {line}:
       {orig}
   became
       {patched}

2. Added luascripts/wolfadmin/db/luasql_compat.lua (GPL-3.0, part of nitmod_link).

Why: eGmod's game module ships a luasql whose first fetch of a query that finds nothing returns an empty row instead of
nil. WolfAdmin then takes every new player for a known one and fails at connect. luasql_compat.lua turns the empty row
back into nil; on a stock ET:Legacy luasql it changes nothing. Details: docs/EGMOD_MENU_TEXT.md, issue 2.

Also built from the release: legacy_eg/wolfadmin.db, created from database/new/sqlite.sql unchanged.
Not included: WolfAdmin's optional client pk3 (pk3/ in the release) and deploy.sh.
Everything else under legacy_eg/luascripts/wolfadmin/ and legacy_eg/lualibs/, and the config files, is as released.
"""


def git(*args):
    return subprocess.run(["git", "-C", ROOT] + list(args), check=True, capture_output=True, text=True).stdout


def committed(path):
    """the file as committed in HEAD (bytes), with the line endings .gitattributes gives it in a checkout"""
    data = subprocess.run(["git", "-C", ROOT, "show", "HEAD:" + path], check=True, capture_output=True).stdout
    if path.endswith(".ps1"):
        data = data.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
    return data


class Zip:
    def __init__(self, path, top, stamp):
        self.zf = zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=9)
        self.top = top
        self.stamp = stamp
        self.names = []

    def add(self, name, data, executable=False):
        info = zipfile.ZipInfo(self.top + "/" + name, date_time=self.stamp)
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = (0o100755 if executable else 0o100644) << 16
        info.create_system = 3
        self.zf.writestr(info, data)
        self.names.append(name)

    def close(self):
        self.zf.close()


def read(path):
    with open(path, "rb") as fh:
        return fh.read()


def add_common(z, version):
    for src, dst in COMMON.items():
        z.add(dst, committed(src), src in EXECUTABLE)
    for doc in DOCS:
        z.add("docs/" + doc, committed("docs/" + doc))
    z.add(MOD + "/import/README.txt", IMPORT_README.encode())


def wolfadmin_files(wa):
    """every file of the WolfAdmin release that goes into legacy_eg/ (path below wa -> path in the zip)"""
    out = {}
    for sub in ("luascripts/wolfadmin", "lualibs"):
        base = os.path.join(wa, sub)
        for dirpath, _, files in os.walk(base):
            for f in files:
                full = os.path.join(dirpath, f)
                rel = os.path.relpath(full, wa).replace(os.sep, "/")
                out[rel] = MOD + "/" + rel
    for f in sorted(os.listdir(os.path.join(wa, "config"))):
        if f.endswith(".toml"):
            out["config/" + f] = MOD + "/" + f
    return out


def patch_sqlite3(data):
    text = data.decode("utf-8")
    lines = text.split("\n")
    hits = [i for i, l in enumerate(lines) if l.rstrip("\r") == ORIGINAL_LINE]
    if len(hits) != 1:
        sys.exit("expected the line '%s' once in db/sqlite3.lua, found it %d times" % (ORIGINAL_LINE, len(hits)))
    i = hits[0]
    eol = "\r" if lines[i].endswith("\r") else ""
    lines[i] = PATCHED_LINE + eol
    return "\n".join(lines).encode("utf-8"), i + 1


def fresh_wolfadmin_db(wa):
    sql = read(os.path.join(wa, "database/new/sqlite.sql")).decode("utf-8")
    fd, tmp = tempfile.mkstemp(suffix=".db")
    os.close(fd)
    try:
        con = sqlite3.connect(tmp)
        con.executescript(sql)
        con.commit()
        levels = con.execute("SELECT count(*) FROM level").fetchone()[0]
        console = con.execute("SELECT level_id FROM player WHERE id = 1").fetchone()
        con.execute("VACUUM")
        con.close()
        if levels < 6 or not console or console[0] != 5:
            sys.exit("WolfAdmin's sqlite.sql did not give levels 0-5 and the console player at level 5")
        return read(tmp)
    finally:
        os.remove(tmp)


def check_wolfadmin(wa):
    main = read(os.path.join(wa, "luascripts/wolfadmin/main.lua")).decode("utf-8")
    m = re.search(r'local version = "([^"]+)"', main)
    if not m or m.group(1) != WOLFADMIN_VERSION:
        sys.exit("not WolfAdmin %s: %s" % (WOLFADMIN_VERSION, m.group(1) if m else "no version found"))
    for need in ("luascripts/wolfadmin/db/sqlite3.lua", "lualibs", "config/wolfadmin.toml", "database/new/sqlite.sql",
                 "LICENSE.md"):
        if not os.path.exists(os.path.join(wa, need)):
            sys.exit("missing in the WolfAdmin release: " + need)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--wolfadmin", required=True, help="extracted WolfAdmin 1.2.1 release folder")
    ap.add_argument("--out", default=os.path.join(ROOT, "dist"))
    ap.add_argument("--allow-dirty", action="store_true", help="build although the working tree has changes")
    a = ap.parse_args()

    if git("status", "--porcelain").strip() and not a.allow_dirty:
        sys.exit("the working tree has uncommitted changes: commit them first (the zips are built from HEAD)")
    lua = committed("luascripts/nitmod_link/nitmod_link.lua").decode("utf-8")
    version = re.search(r'local VERSION = "([^"]+)"', lua).group(1)
    stamp_s = git("log", "-1", "--format=%cd", "--date=format:%Y %m %d %H %M %S").split()
    stamp = tuple(int(x) for x in stamp_s)
    commit = git("rev-parse", "--short", "HEAD").strip()
    wa = os.path.abspath(a.wolfadmin)
    check_wolfadmin(wa)
    os.makedirs(a.out, exist_ok=True)

    # stand-alone
    name = "nitmod_link-%s" % version
    z = Zip(os.path.join(a.out, name + ".zip"), name, stamp)
    z.add("START_HERE.md", START_STANDALONE.format(v=version).encode())
    add_common(z, version)
    for src, dst in STANDALONE_ONLY.items():
        z.add(dst, committed(src), src in EXECUTABLE)
    z.close()
    built = [name + ".zip"]

    # with WolfAdmin
    name = "nitmod_link-%s-with-wolfadmin" % version
    z = Zip(os.path.join(a.out, name + ".zip"), name, stamp)
    z.add("START_HERE.md", START_FULL.format(v=version, wv=WOLFADMIN_VERSION).encode())
    add_common(z, version)
    line_no = None
    for src, dst in sorted(wolfadmin_files(wa).items()):
        data = read(os.path.join(wa, src))
        if src == "luascripts/wolfadmin/db/sqlite3.lua":
            data, line_no = patch_sqlite3(data)
        z.add(dst, data)
    z.add(MOD + "/luascripts/wolfadmin/db/luasql_compat.lua", committed("luascripts/wolfadmin/db/luasql_compat.lua"))
    z.add(MOD + "/wolfadmin.db", fresh_wolfadmin_db(wa))
    for f in ("LICENSE.md", "README.md"):
        z.add("wolfadmin/" + f, read(os.path.join(wa, f)))
    for dirpath, _, files in os.walk(os.path.join(wa, "database")):
        for f in sorted(files):
            rel = os.path.relpath(os.path.join(dirpath, f), wa).replace(os.sep, "/")
            z.add("wolfadmin/" + rel, read(os.path.join(wa, rel)))
    z.add("wolfadmin/CHANGES.txt", CHANGES.format(wv=WOLFADMIN_VERSION, src=WOLFADMIN_SOURCE, v=version, line=line_no,
                                                  orig=ORIGINAL_LINE, patched=PATCHED_LINE).encode())
    z.close()
    built.append(name + ".zip")

    with open(os.path.join(a.out, "SHA256SUMS.txt"), "w", newline="\n") as fh:
        for b in built:
            fh.write("%s  %s\n" % (hashlib.sha256(read(os.path.join(a.out, b))).hexdigest(), b))
    for b in built:
        print("built %s (%d bytes) from commit %s" % (os.path.join(a.out, b), os.path.getsize(os.path.join(a.out, b)),
                                                         commit))


if __name__ == "__main__":
    main()
