#!/bin/bash
# Installs nitmod_link (and optionally WolfAdmin with the eGmod luasql fix) into a mod folder.
# Safe to run again: it never overwrites wolfadmin.db, the bridge, etl.db or WolfAdmin's .toml configs.
#
# usage: install/install_server.sh <mod folder> [wolfadmin release dir]
#   <mod folder>            e.g. /srv/et/egmod/legacy_eg (fs_homepath/fs_game; also fs_basepath/fs_game here)
#   [wolfadmin release dir] the extracted WolfAdmin 1.2.x release (holds luascripts/, lualibs/, config/,
#                           database/). Without it only nitmod_link is installed; an existing WolfAdmin in
#                           <mod folder>/luascripts/wolfadmin still gets the luasql fix.
# Run it as the user that owns the mod folder, or fix ownership afterwards (the game server must be able
# to write the mod folder, the bridge and wolfadmin.db).
set -e
MOD=${1:?usage: install_server.sh <mod folder> [wolfadmin release dir]}
WA=$2
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# the repository keeps the Lua files in luascripts/, the release zip in legacy_eg/luascripts/
SRC=$ROOT
[ -f "$SRC/luascripts/nitmod_link/nitmod_link.lua" ] || SRC=$ROOT/legacy_eg
[ -f "$SRC/luascripts/nitmod_link/nitmod_link.lua" ] || { echo "nitmod_link.lua not found under $ROOT"; exit 1; }
[ -d "$MOD" ] || { echo "no such folder: $MOD"; exit 1; }

install -d "$MOD/luascripts/nitmod_link"
install -m 0664 "$SRC/luascripts/nitmod_link/nitmod_link.lua" "$MOD/luascripts/nitmod_link/nitmod_link.lua"
echo "installed $MOD/luascripts/nitmod_link/nitmod_link.lua"

if [ -n "$WA" ]; then
  [ -d "$WA/luascripts/wolfadmin" ] || { echo "not a WolfAdmin release dir: $WA"; exit 1; }
  install -d "$MOD/luascripts" "$MOD/lualibs"
  cp -r "$WA/luascripts/wolfadmin" "$MOD/luascripts/"
  cp -r "$WA/lualibs/." "$MOD/lualibs/"
  for f in "$WA"/config/*.toml; do
    [ -e "$MOD/$(basename "$f")" ] || cp "$f" "$MOD/"
  done
  if [ ! -e "$MOD/wolfadmin.db" ]; then
    python3 -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.executescript(open(sys.argv[2], encoding='utf-8').read()); c.commit()" \
      "$MOD/wolfadmin.db" "$WA/database/new/sqlite.sql"
    echo "created $MOD/wolfadmin.db"
  fi
  echo "installed WolfAdmin from $WA"
fi

DB=$MOD/luascripts/wolfadmin/db
if [ -f "$DB/sqlite3.lua" ]; then
  install -m 0664 "$SRC/luascripts/wolfadmin/db/luasql_compat.lua" "$DB/luasql_compat.lua"
  if grep -q 'wolfa_requireModule("db.luasql_compat")' "$DB/sqlite3.lua"; then
    echo "WolfAdmin luasql fix already applied"
  else
    sed -i 's|^local luasql = require "luasql.sqlite3"\r\?$|local luasql = wolfa_requireModule("db.luasql_compat")|' "$DB/sqlite3.lua"
    grep -q 'wolfa_requireModule("db.luasql_compat")' "$DB/sqlite3.lua" \
      && echo "WolfAdmin luasql fix applied to $DB/sqlite3.lua" \
      || { echo "could not find the luasql line in $DB/sqlite3.lua: apply the fix by hand (see docs/INSTALL.md)"; exit 1; }
  fi
else
  echo "no WolfAdmin found in $MOD/luascripts/wolfadmin: bans, mutes and levels will not be carried over"
fi
echo
echo "Now set lua_modules and the nml_* cvars in the server config: see install/server.cfg.example"
