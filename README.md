# nitmod_link: N!tmod players into eGmod / ET:Legacy

Carries players from **N!tmod** servers (2.3.5 and nitmod_custom) over to an **ET:Legacy-based mod** (eGmod, mod folder `legacy_eg`):

- their **XP** goes into ET:Legacy's `etl.db` (`xpsave_users`), once per player;
- their running **bans and mutes** go into **WolfAdmin**;
- their **admin level** can be mapped to a WolfAdmin level (optional).

N!tmod knows players by `n_guid` (from `nitmod/nkey.dat`); ET:Legacy knows them by `cl_guid` (from `etmain/etkey`).
The two keys only meet on the player's own PC, so each player is **linked** once (`n_guid → cl_guid`), and everything moves along that link.

Version **2.2.0** (2026-12-05). Changes: [CHANGELOG.md](CHANGELOG.md).

## Download (server admins)

Get the zips from the [Releases](https://github.com/pinickitty/nitmod-link/releases) page:

- **`nitmod_link-<version>-with-wolfadmin.zip`**: for a server with **no WolfAdmin yet** in its eGmod folder (the copy
  the ET:Legacy package puts in `legacy/` doesn't count: eGmod never loads it). WolfAdmin 1.2.1, already fixed for
  eGmod, with nitmod_link added: a complete `legacy_eg/` folder. Follow [docs/SERVER_SETUP.md](docs/SERVER_SETUP.md).
- **`nitmod_link-<version>.zip`**: for a server that **already runs WolfAdmin** from its eGmod folder (or none). nitmod_link and the WolfAdmin
  fix only; see [docs/INSTALL.md](docs/INSTALL.md).

`tools/build_release.py` builds both from this repository and the WolfAdmin release.

## What is in the package

| path | runs on | what it is |
|---|---|---|
| `luascripts/nitmod_link/nitmod_link.lua` | game server (Lua module) | the module: one-time import of N!tmod databases, linking at connect, XP, bans/mutes, levels, rcon commands |
| `luascripts/wolfadmin/db/luasql_compat.lua` | game server (WolfAdmin) | makes WolfAdmin work with eGmod's luasql (without it WolfAdmin fails every new player's connect) |
| `install/install_server.sh` | game server | installs both Lua files (and WolfAdmin, if given) and applies the one-line WolfAdmin change |
| `install/server.cfg.example` | game server | the config lines to add |
| `nitmod_link.py` | anywhere with Python 3.8+ | optional admin tool: build the bridge from copied databases, harvest links over rcon, inspect, bulk apply |
| `client/set_nmlink.ps1`, `client/set_nmlink.sh` | player's PC | makes the player's link line, for one game session (`-Once`) or in `autoexec.cfg` |
| `tests/` | Linux / WSL | the full test suite (synthetic data only) |
| `tools/build_release.py` | anywhere with Python 3.8+ | builds the two release zips |
| `docs/` | | how it works and how to use it |

## Quick start (server, from the repository)

First-time setup with WolfAdmin: use the release zip and [docs/SERVER_SETUP.md](docs/SERVER_SETUP.md).

```sh
# 1. install (WolfAdmin release optional, but needed for bans/mutes/levels)
install/install_server.sh /path/to/server/legacy_eg /path/to/wolfadmin-1.2.x
# 2. add the lines from install/server.cfg.example to your server config, at least:
#      set lua_modules "luascripts/nitmod_link/nitmod_link.lua luascripts/wolfadmin/main.lua"
#      set nml_import  "/path/to/NITMOD_DB.sqlite;/path/to/other/NITMOD_DB.sqlite"
# 3. restart the server and check over rcon:
#      nml_status
```
Players run `client/set_nmlink.ps1 -Once` (Windows) or `client/set_nmlink.sh --once` (Linux/macOS), type `/exec nmlink.cfg`
in the game console and join ([docs/PLAYERS.md](docs/PLAYERS.md)).

## Documentation

- [docs/SERVER_SETUP.md](docs/SERVER_SETUP.md): first-time server setup with the release zip: WolfAdmin, nitmod_link, where the N!tmod databases are, making yourself admin
- [docs/INSTALL.md](docs/INSTALL.md): installing from the repository or onto an existing WolfAdmin, all settings, upgrade, rollback
- [docs/ADMIN.md](docs/ADMIN.md): rcon commands, the Python tool, everyday workflows
- [docs/PLAYERS.md](docs/PLAYERS.md): what players do and see
- [docs/METHODOLOGY.md](docs/METHODOLOGY.md): how the formats were worked out, design, tools used, security
- [docs/TESTING.md](docs/TESTING.md): how to run the tests, what was tested, results
- [docs/EGMOD_MENU_TEXT.md](docs/EGMOD_MENU_TEXT.md): note for the eGmod developer: menus showing `MSGID_…` keys, and eGmod's luasql returning a row of NULLs for empty results (the reason for `luasql_compat.lua`); both eGmod issues, not part of this package

## Requirements

- ET:Legacy 2.86 based server (eGmod), `db_mode 2` (etl.db on disk), `g_xpSave 1`
- Lua 5.3+ with `luasql.sqlite3` in the game module (eGmod's qagame has Lua 5.4 and luasql built in)
- WolfAdmin 1.2.x for bans, mutes and levels (not included; get it from the ET:Legacy mirror)
- Python 3.8+ only for the optional tool and the tests

## Status

Working on a test server with the eGmod qagame and a real ET:Legacy 2.86.2 client: link by IP match, XP carried over and kept, WolfAdmin adding players, and (2.0.2) a N!tmod ban, mute and admin level each carried into WolfAdmin and enforced there, a N!tmod IP ban enforced by the module on linked and unlinked players, a banned player returning with a new etkey refused, and (2.0.3) a muted player returning with a new etkey muted. The bans, mute and level were test rows added to a snapshot copy of a N!tmod database. See [docs/TESTING.md](docs/TESTING.md).

## Licence

GNU General Public License v3.0: see [LICENSE.md](LICENSE.md).

The repository does not hold WolfAdmin. The `-with-wolfadmin` release zip contains WolfAdmin 1.2.1 by Timo 'Timothy' Smit
(GPL-3.0, from <https://mirror.etlegacy.com/wolfadmin/>) with one changed line and one added file, listed in the zip's
`wolfadmin/CHANGES.txt`, together with WolfAdmin's licence.
