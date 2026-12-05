# Installing nitmod_link on a game server

Setting up a server for the first time, WolfAdmin included? Follow [SERVER_SETUP.md](SERVER_SETUP.md) with the release
zip instead. This page is for installing from the repository, or adding nitmod_link to a server that already runs WolfAdmin.

This guide uses `legacy_eg` as the mod folder and `/srv/et/egmod` as the server's home; use your own paths.
On a typical Linux server `fs_basepath` and `fs_homepath` are the same folder, so the mod folder is `/srv/et/egmod/legacy_eg`.

## 1. Check the server

- The mod is ET:Legacy 2.86 based (eGmod) and its qagame has Lua with `luasql.sqlite3` (eGmod: Lua 5.4, built in).
- `db_mode 2` and `db_uri` point at an `etl.db` file, e.g. `+set db_mode 2 +set db_uri "legacy_eg/etl.db"`.
- `g_xpSave 1` and an objective/campaign gametype, otherwise ET:Legacy does not load saved XP at all.
- The game server's user can write the mod folder (the bridge database is created there).

## 2. Get WolfAdmin (for bans, mutes and levels)

WolfAdmin 1.2.x, e.g. the `wolfadmin.tar.gz` that ET:Legacy offers on its mirror. Extract it anywhere; the folder holds
`luascripts/`, `lualibs/`, `config/` and `database/`. Without WolfAdmin, nitmod_link still carries XP and refuses banned
players, but cannot move bans, mutes or levels anywhere.

## 3. Install

```sh
git clone <this repo> nitmod_link
nitmod_link/install/install_server.sh /srv/et/egmod/legacy_eg /path/to/extracted/wolfadmin
```
The script
1. copies `luascripts/nitmod_link/nitmod_link.lua` to `legacy_eg/luascripts/nitmod_link/`;
2. if a WolfAdmin folder is given: copies `luascripts/wolfadmin` and `lualibs`, copies the `.toml` configs (never overwrites
   yours) and creates `wolfadmin.db` from WolfAdmin's `database/new/sqlite.sql` (never overwrites an existing one);
3. copies `luascripts/wolfadmin/db/luasql_compat.lua` and changes one line in `luascripts/wolfadmin/db/sqlite3.lua`.

Run it as the server's user, or fix ownership afterwards (`chown -R <server user> legacy_eg/luascripts legacy_eg/lualibs legacy_eg/wolfadmin.db`).

### Doing it by hand

```
legacy_eg/luascripts/nitmod_link/nitmod_link.lua        <- luascripts/nitmod_link/nitmod_link.lua
legacy_eg/luascripts/wolfadmin/...                      <- WolfAdmin release
legacy_eg/lualibs/...                                   <- WolfAdmin release
legacy_eg/wolfadmin.toml (+ banners/greetings/rules)    <- WolfAdmin release config/
legacy_eg/wolfadmin.db                                  <- sqlite3 wolfadmin.db < database/new/sqlite.sql
legacy_eg/luascripts/wolfadmin/db/luasql_compat.lua     <- luascripts/wolfadmin/db/luasql_compat.lua
```
and in `legacy_eg/luascripts/wolfadmin/db/sqlite3.lua` replace
```lua
local luasql = require "luasql.sqlite3"
```
with
```lua
local luasql = wolfa_requireModule("db.luasql_compat")
```

**Why the WolfAdmin change is needed.** eGmod's qagame ships a newer luasql that steps to the first row inside `execute()`.
When a query finds nothing, the first `fetch` returns a row of NULLs instead of nil; in WolfAdmin's `"a"` fetch mode that is
an empty table, which Lua treats as true. WolfAdmin's `getPlayer()` then "finds" every new player, never adds them, and the
ban check at connect fails with `attempt to concatenate a nil value`. `luasql_compat.lua` turns that empty row back into
nil; on a stock luasql it changes nothing. `nitmod_link.lua` has its own guard and needs no change.

## 4. Configure

Add to the config the server execs (see `install/server.cfg.example` for every option):
```
set lua_modules "luascripts/nitmod_link/nitmod_link.lua luascripts/wolfadmin/main.lua"
set nml_import "/srv/et/nitmod1/nitmod/NITMOD_DB.sqlite;/srv/et/nitmod2/nitmod_custom/NITMOD_DB.sqlite"
```

| cvar | default | meaning |
|---|---|---|
| `nml_import` | (empty) | N!tmod databases to import once, `;`-separated; absolute or relative to `fs_homepath` |
| `nml_autoApprove` | `ip` | `ip`: link at once when the connecting IP equals N!tmod's last IP for that account, else wait for an admin; `always`; `never` |
| `nml_merge` | `max` | when `etl.db` already has XP for the player: `max` per skill, `add`, `replace`, `skip` |
| `nml_bans` | `1` | carry N!tmod bans and mutes over; `0` ignores them |
| `nml_ipBans` | `1` | refuse players whose IP has a running N!tmod ban (of another account, or of no account) |
| `nml_levels` | (empty = off) | N!tmod level → WolfAdmin level, e.g. `"1:1,2:2,3:3,4:4,5:5"`; only raises, only to existing levels |
| `nml_autoLevels` | `0` | `0`: a link approved automatically (by IP) gives the XP at once, its level waits for an admin (`nml_approvelevel`); `1`: the level at once too |
| `nml_pendingDays` | `7` | a claim that waits for an admin longer than this can be replaced by any later claim (one from the account's IP always replaces it); `0` = never |
| `nml_wolfadmin` | `wolfadmin.db` | WolfAdmin's database in the mod folder; `""` = no WolfAdmin |
| `nml_bridge` | `nitmod_import.sqlite` | the bridge database in the mod folder |

Notes
- **Module order:** nitmod_link must come before WolfAdmin in `lua_modules`, so a level or mute it writes is already in
  WolfAdmin's database when WolfAdmin reads the player on the same connect.
- **N!tmod databases on the same machine** are opened only to read them; a missing path is logged and skipped (the module never
  creates an empty file). The server's user needs read access.
- **N!tmod databases on other machines:** copy them over (a consistent copy: `sqlite3 NITMOD_DB.sqlite ".backup copy.sqlite"`)
  and list the copies in `nml_import`, or merge them with `nitmod_link.py build` (see [ADMIN.md](ADMIN.md)).
- Each file in `nml_import` is imported **once**, in one transaction; the bridge's `import_log` remembers it.
  `nml_importnow force` reads them again, `nml_importnow dry` shows what an import would read without writing anything.
  Before an import changes a bridge that already holds data, the module copies it to `nitmod_import.sqlite.bak-<time>`;
  if that copy fails, nothing is imported.

## 5. Start and check

Restart the server (a `map` change also reloads the Lua modules; `lua_restart` does too, but WolfAdmin only sets itself up in
`et_InitGame`, so prefer a restart or map change). The server log should show lines like these (the counts are an example):
```
Lua 5.4 API: file 'luascripts/nitmod_link/nitmod_link.lua' loaded into Lua VM
Lua 5.4 API: file 'luascripts/wolfadmin/main.lua' loaded into Lua VM
nitmod_link: 2.1.0: bridge .../legacy_eg/nitmod_import.sqlite, etl.db .../legacy_eg/etl.db, WolfAdmin .../legacy_eg/wolfadmin.db, ...
nitmod_link: import .../NITMOD_DB.sqlite: 812 users (14 skipped), 3 running bans, 1 running mutes
[WolfAdmin] Module 1.2.1 (14 April 2020) loaded successfully. ...
```
and over rcon `nml_status` prints the counts and the imported files.

Messages that mean something is missing:
- `luasql.sqlite3 is not available in this build: module idle`: the qagame has no luasql.
- `needs db_mode 2 (etl.db on disk): module idle`
- `note: g_xpSave is 0, imported XP is only loaded in campaign mode`
- `import needs Lua 5.3 or newer: skipped` (only the import needs it; linking still works)

## 6. Tell the players

Give them `client/set_nmlink.ps1` / `client/set_nmlink.sh` and [PLAYERS.md](PLAYERS.md).

## Upgrading from 1.x

1.x was a single `nitmod_link.lua` in the mod folder, loaded as `lua_modules "nitmod_link.lua"`, with the bridge built by
`nitmod_link.py build`. 2.0 uses the same bridge file and adds two tables to it on first start; links and XP already applied
stay as they are.
1. Install as above, delete the old `legacy_eg/nitmod_link.lua`.
2. Change `lua_modules` to the new path (plus WolfAdmin).
3. Optional: set `nml_import` to let the module read the N!tmod databases itself from now on.

## Upgrading from 2.0

Replace `luascripts/nitmod_link/nitmod_link.lua`; nothing else is needed. On first start 2.1 adds the table `level_grant`
to the bridge. What changes for admins:
- A link approved by IP no longer gives a WolfAdmin level by itself; it waits for `nml_approvelevel <cl_guid>`
  (`set nml_autoLevels 1` keeps 2.0's behaviour).
- The log names accounts `#<number>` instead of their `n_guid`; commands accept both.
- `nitmod_link.py build` and `apply` only write with `--write --server host:port` (`--server-stopped` is gone).

## Upgrading from 2.1

Replace `luascripts/nitmod_link/nitmod_link.lua` and give players the new `client/set_nmlink.ps1` / `set_nmlink.sh`.
No database or cvar changes. Players linked already who still send `nm_link` are told on each join that they can remove
it; the helpers' new one-time mode (`-Once` / `--once`) sends the line for one game session only.

## Backup and rollback

Before installing, keep copies of `etl.db`, the bridge and (if present) `wolfadmin.db`, made with the server stopped or with
`sqlite3 <db> ".backup <copy>"`. To roll back, restore the config's `lua_modules` line and those files.
