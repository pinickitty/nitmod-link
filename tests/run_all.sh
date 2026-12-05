#!/bin/bash
# Runs every test of the package on Linux (or WSL).
# usage: tests/run_all.sh <etlegacy source dir> <wolfadmin dir>
#   <etlegacy source dir>  ET:Legacy checkout (tag v2.86.2 was used) with libs/ initialised
#   <wolfadmin dir>        the extracted WolfAdmin 1.2.x release (holds luascripts/ and database/)
# needs: bash, gcc, python3
set -e
ETL=${1:?usage: run_all.sh <etlegacy source dir> <wolfadmin dir>}
WA=${2:?usage: run_all.sh <etlegacy source dir> <wolfadmin dir>}
T=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$T/.." && pwd)
B=$T/.build
MOD=$ROOT/luascripts/nitmod_link/nitmod_link.lua
WA_SQL=$WA/database/new/sqlite.sql
WA_LUA=$WA/luascripts/wolfadmin
[ -f "$WA_SQL" ] && [ -d "$WA_LUA" ] || { echo "not a WolfAdmin release dir: $WA"; exit 1; }

echo "########## python unit tests"
python3 "$T/test_python.py"

echo "########## player helpers"
python3 "$T/test_helpers.py"

echo "########## md5 cross-check against ET:Legacy"
bash "$T/md5/run_md5_check.sh" "$ETL"

[ -x "$B/lua" ] || bash "$T/build_lua.sh" "$ETL" "$B"
export LUA_CPATH="$B/?.so"

for phantom in 0 1; do
  H=$B/home_$phantom
  echo "########## module scenarios, PHANTOM=$phantom"
  python3 "$T/fixture.py" "$H" "$WA_SQL"
  PHANTOM=$phantom "$B/lua" "$T/test_module.lua" "$T" "$MOD" "$H" 1 > "$B/phase1_$phantom.log"
  PHANTOM=$phantom "$B/lua" "$T/test_module.lua" "$T" "$MOD" "$H" 2 > "$B/phase2_$phantom.log"
  grep -h "DONE\|REFUSED\|error" "$B/phase1_$phantom.log" "$B/phase2_$phantom.log"
  python3 "$T/check_state.py" "$H"
  python3 "$T/check_logs.py" "$H" "$B/phase1_$phantom.log" "$B/phase2_$phantom.log"
  python3 "$T/check_schema.py" "$H" "$B/py_bridge_$phantom.sqlite"
done
# both luasql behaviours must give the same log (apart from time stamps and the mode line)
norm() { grep -v "^\[mode\]" "$1" | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9:]{5,8}/<time>/g; s/bak-[0-9]{8}-[0-9]{6}(-[0-9]+)?/bak-<time>/g; s#home_[01]#home#g'; }
for p in 1 2; do
  diff <(norm "$B/phase${p}_0.log") <(norm "$B/phase${p}_1.log") > /dev/null \
    && echo "phase $p: stock and eGmod-style luasql identical" \
    || { echo "phase $p: logs differ"; diff <(norm "$B/phase${p}_0.log") <(norm "$B/phase${p}_1.log"); exit 1; }
done

echo "########## WolfAdmin on eGmod-style luasql"
for c in 0 1; do
  H=$B/wa_$c
  rm -r "$H" 2>/dev/null || true
  mkdir -p "$H/legacy_eg"
  python3 -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.executescript(open(sys.argv[2], encoding='utf-8').read()); c.commit()" \
    "$H/legacy_eg/wolfadmin.db" "$WA_SQL"
  W=$B/wa_lua_$c
  rm -r "$W" 2>/dev/null || true
  cp -r "$WA_LUA" "$W"
  cp "$ROOT/luascripts/wolfadmin/db/luasql_compat.lua" "$W/db/"
  "$B/lua" "$T/test_wolfadmin_compat.lua" "$T" "$W" "$H" $c 2>&1 | grep -v "^\[mode\]"
done
echo "########## ALL TESTS PASSED"
