#!/usr/bin/env python3
"""The player helpers write `setu nm_link "<hash>"` (a plain `set` never reaches the server) with the same hash
as nitmod_link.py, either into autoexec.cfg or, in the one-time mode, into etmain/nmlink.cfg only.

Runs set_nmlink.sh on a made-up client home when `sh` is there (Linux, macOS, WSL, Git Bash), and set_nmlink.ps1
when run on Windows; checks PLAYERS.md as text.
usage: python3 tests/test_helpers.py   (set_nmlink.sh needs sh, base64, od, awk and sha1sum or shasum)
"""
import base64
import os
import re
import shutil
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
LINE = 'setu nm_link "%s,%s"' % (nm.link_hash(G1), nm.link_hash(G2))     # nkey.dat first, then nckey.dat


def client_home():
    """A made-up ET:Legacy home with both key files and an autoexec.cfg holding an old nm_link line."""
    etl = tempfile.mkdtemp(prefix="nml-helper-")
    for sub, name, guid in (("nitmod", "nkey.dat", G1), ("nitmod_custom", "nckey.dat", G2)):
        os.makedirs(os.path.join(etl, sub))
        with open(os.path.join(etl, sub, name), "wb") as fh:
            fh.write(base64.b64encode(guid.encode()))
    os.makedirs(os.path.join(etl, "legacy"))
    with open(os.path.join(etl, "legacy", "autoexec.cfg"), "w") as fh:
        fh.write('set name "keepme"\nsetu nm_link "OLD"\n')
    return etl


def read(path):
    return open(path).read().splitlines() if os.path.exists(path) else None


def check(run, opt):
    """run(args) -> CompletedProcess for one helper; opt maps the option names of that helper."""
    etl = client_home()
    autoexec, once = os.path.join(etl, "legacy", "autoexec.cfg"), os.path.join(etl, "etmain", "nmlink.cfg")
    out = run(etl, [])
    assert out.returncode == 0, out.stdout + out.stderr
    assert read(autoexec) == ['set name "keepme"', LINE], read(autoexec)     # old line replaced, other lines kept
    for g in (G1, G2):
        assert g[24:] not in out.stdout and g[28:] in out.stdout, out.stdout    # only the last 4 characters shown
    assert read(once) is None
    # one-time mode: the line goes to etmain/nmlink.cfg, autoexec.cfg loses it
    out = run(etl, [opt["once"]])
    assert out.returncode == 0, out.stdout + out.stderr
    assert read(autoexec) == ['set name "keepme"'], read(autoexec)
    cfg = read(once)
    assert cfg[1:] == [LINE] and cfg[0].startswith("//"), cfg
    assert "/exec nmlink.cfg" in out.stdout, out.stdout
    out = run(etl, [opt["once"], opt["server"], "192.0.2.1:27960"])
    assert out.returncode == 0 and read(once)[1:] == [LINE, "connect 192.0.2.1:27960"], read(once)
    # an address that could add commands to the cfg file is refused, and nothing changes
    for bad in ("192.0.2.1;quit", "a b", "x\nquit", "192.0.2.1\n", 'a"b', "x" * 81):
        out = run(etl, [opt["once"], opt["server"], bad])
        good = [LINE, "connect 192.0.2.1:27960"]
        if out.returncode == 0 and bad.strip() != bad:    # Windows argv parsing may drop a trailing newline first
            good = [LINE, "connect " + bad.strip()]
        assert (out.returncode != 0 or good[1] != "connect 192.0.2.1:27960") and read(once)[1:] == good, \
            (bad, out.stdout)
        if good[1] != "connect 192.0.2.1:27960":
            run(etl, [opt["once"], opt["server"], "192.0.2.1:27960"])
    out = run(etl, [opt["server"], "192.0.2.1:27960"])
    assert out.returncode != 0, out.stdout                              # --server only with --once
    out = run(etl, [opt["remove"]])
    assert out.returncode == 0 and read(once) is None and read(autoexec) == ['set name "keepme"'], out.stdout
    shutil.rmtree(etl, ignore_errors=True)


ran = []
if shutil.which("sh"):
    def run_sh(etl, args):
        env = dict(os.environ, ETL_HOMEPATH=etl.replace("\\", "/"), HOME=etl.replace("\\", "/"))
        return subprocess.run(["sh", os.path.join(ROOT, "client", "set_nmlink.sh").replace("\\", "/")] + args,
                              env=env, capture_output=True, text=True)
    check(run_sh, {"once": "--once", "server": "--server", "remove": "--remove"})
    ran.append("set_nmlink.sh")
if os.name == "nt":
    shell = shutil.which("powershell") or shutil.which("pwsh")
    def run_ps(etl, args):
        return subprocess.run([shell, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                               os.path.join(ROOT, "client", "set_nmlink.ps1"), "-HomePath", etl,
                               "-NKey", os.path.join(etl, "nitmod", "nkey.dat") + "," +
                               os.path.join(etl, "nitmod_custom", "nckey.dat")] + args,
                              capture_output=True, text=True)
    check(run_ps, {"once": "-Once", "server": "-Server", "remove": "-Remove"})
    ran.append("set_nmlink.ps1")
assert ran, "neither sh nor Windows PowerShell found"

ps1 = open(os.path.join(ROOT, "client", "set_nmlink.ps1"), encoding="utf-8").read()
assert "'setu nm_link \"'" in ps1, "set_nmlink.ps1 must write setu"
assert not re.search(r"['\"]set nm_link", ps1), "set_nmlink.ps1 writes set instead of setu"
players = open(os.path.join(ROOT, "docs", "PLAYERS.md"), encoding="utf-8").read()
assert 'setu nm_link "' in players and "`set`" in players, "PLAYERS.md must say setu, not set"
assert not re.search(r"^\s*/?set nm_link", players, re.M), "PLAYERS.md shows a set line"
assert "/exec nmlink.cfg" in players, "PLAYERS.md must explain the one-time mode"
print("helper tests ok (%s): setu with the same hashes as nitmod_link.py, one-time mode" % ", ".join(ran))
