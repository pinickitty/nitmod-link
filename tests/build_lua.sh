#!/bin/bash
# Builds a test Lua 5.4 interpreter and luasql.sqlite3 from an ET:Legacy source checkout
# (the same sources ET:Legacy bundles), outside that checkout.
# usage: tests/build_lua.sh <etlegacy source dir> [build dir]
# needs: gcc, an ET:Legacy checkout with libs/ initialised (libs/lua, libs/sqlite3) and vendor/luasql
set -e
ETL=${1:?usage: build_lua.sh <etlegacy source dir> [build dir]}
B=${2:-$(cd "$(dirname "$0")" && pwd)/.build}
for d in "$ETL/libs/lua/src" "$ETL/libs/sqlite3/src" "$ETL/vendor/luasql"; do
  [ -d "$d" ] || { echo "missing $d (run: git submodule update --init libs)"; exit 1; }
done
mkdir -p "$B/src" "$B/luasql"
cp "$ETL"/libs/lua/src/*.c "$ETL"/libs/lua/src/*.h "$B/src/"
cp "$ETL"/vendor/luasql/* "$B/src/"
cp "$ETL"/libs/sqlite3/src/sqlite3.c "$ETL"/libs/sqlite3/src/sqlite3.h "$B/src/"
cd "$B/src"
LUA_CORE=$(ls *.c | grep -v -E '^(luac|lua|luasql|ls_sqlite3|sqlite3)\.c$')
gcc -O1 -w -DLUA_USE_LINUX -o "$B/lua" lua.c $LUA_CORE -lm -ldl -Wl,-E
gcc -O1 -w -shared -fPIC -DLUA_USE_LINUX -I. -o "$B/luasql/sqlite3.so" luasql.c ls_sqlite3.c sqlite3.c -lpthread -ldl
"$B/lua" -v
echo "built $B/lua and $B/luasql/sqlite3.so"
