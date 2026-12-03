# Methodology: how nitmod_link was worked out

## The problem

N!tmod and ET:Legacy identify the same person by two unrelated keys, both made on the player's PC:

| | file on the client | key the server sees | how it is made |
|---|---|---|---|
| N!tmod 2.3.x | `nitmod/nkey.dat` | `n_guid` (userinfo) | base64 of a 32-character GUID (letters and digits) whose byte sum divides by 100 |
| N!tmod, older clients | `nitmod/nkey.dat`, 100 bytes | `n_guid` | the same base64, then a NUL and leftover bytes; N!tmod reads only up to the NUL |
| nitmod_custom | `nitmod_custom/nckey.dat` | `nc_guid` | the same, standard base64 |
| ET:Legacy (and eGmod) | `etmain/etkey` | `cl_guid` | bytes 10–27 of the 28-byte etkey (`"0000001002"` + date + random), MD5 with ET's seeded start state (seed `0x00b684a3`), then MD5 of that hex string (seed `0x00051a56`), upper case |

No server ever sees both files, so there is nothing to join the two databases on. The only place both keys exist is the
player's machine, and the only moment both reach one server is when that player connects with both in their userinfo.

## Where each fact comes from

| fact | source | how it was checked |
|---|---|---|
| `cl_guid` algorithm | ET:Legacy 2.86.2 `src/qcommon/md5.c` (`Com_MD5FileETCompat`, `MD5InitSeed`) | Python port compared with ET:Legacy's own `md5.c` compiled into a harness (`tests/md5/`), on several keys; seed 0 gives standard MD5 |
| `n_guid` from `nkey.dat` | N!tmod 2.3.5 cgame, function `nitrox_ReadNKey` (disassembled) | decoded real key files of both formats; a key that fails N!tmod's check is rejected as N!tmod does |
| validity rule (byte sum % 100) | N!tmod 2.3.5 qagame (disassembled) | bots (`…BOT00001`) fail it, as in N!tmod |
| `nc_guid` / `nckey.dat` | nitmod_custom 1.0.2 `NITMOD_DecodeNKey` | decoded a real `nckey.dat` |
| N!tmod database layout | `NITMOD_DB.sqlite` files of two live servers (read only) and the qagame's SQL strings | `users.xp` = base64 of `S0\<xp>\S1\<xp>\…S6\<xp>\`; bans/mutes `INSERT INTO bans VALUES(…, "%d", …)` → `expires` is a number, 0 = permanent, else unix time |
| ET:Legacy XP storage | `src/db/db_sqlite3.c` (`xpsave_users` schema), `src/game/g_xpsave.c` | `skills`/`medals` = 7 little-endian int32 (`SK_NUM_SKILLS`); written blobs read back by the same layout |
| when to write XP | `src/game/g_client.c` `ClientConnect`: `G_LuaHook_ClientConnect` runs before `G_XPSave_Load` (first connect, `g_xpSave`, objective/campaign) | live: XP written in `et_ClientConnect` was there on the same connect and survived the disconnect |
| Lua hook rules | `src/game/g_lua.c`: the first module that returns a string from `et_ClientConnect` refuses the client and later modules are not called; a Lua error is logged and the next module runs; `et_ConsoleCommand` returning 1 claims a command | scenario tests with a mock `et` API |
| eGmod's luasql behaviour | live join (the 1.0.0 module logged "already linked to nil") and disassembly of `cur_fetch` in eGmod's qagame | a test luasql wrapper with the same behaviour reproduces the live log exactly; reported to the eGmod developer in [EGMOD_MENU_TEXT.md](EGMOD_MENU_TEXT.md) (issue 2) |
| WolfAdmin data model | WolfAdmin 1.2.1 source: `database/new/sqlite.sql`, `db/sqlite3.lua`, `admin/admin.lua`, `players/players.lua` | WolfAdmin's real `db/sqlite3.lua` run in the tests |
| eGmod menus showing `MSGID_…` | `src/qcommon/i18n.c` `I18N_RefreshLanguage` | see [EGMOD_MENU_TEXT.md](EGMOD_MENU_TEXT.md) |

## Tools used

- **ET:Legacy 2.86.2 source** (a clean checkout of tag `v2.86.2`) as the reference for engine and game code.
- A **Quake 3 / ET code knowledge base** (search over Q3-derived source) for background on the engine; every finding was
  checked against the 2.86.2 source because the indexed revision differs.
- **GNU binutils** (`objdump`, `nm`, `strings`) under WSL Ubuntu 24.04 to read the N!tmod 2.3.5, nitmod_custom and eGmod
  binaries (no source is published for them). A reverse-engineering MCP server (REA, Ghidra-based) was available but could not
  open the local files, so the disassembly was done with `objdump`.
- **Python 3** with the standard `sqlite3` module to read the databases and build the bridge.
- **Lua 5.4.3 and luasql.sqlite3 built from ET:Legacy's bundled sources** (`tests/build_lua.sh`), with a mock of the `et` API,
  to run the module and WolfAdmin's database code outside the game.
- **WolfAdmin 1.2.1** release from the ET:Legacy mirror.
- **A test server**: stock ET:Legacy 2.86.2 dedicated server with eGmod's qagame and pk3, mod folder `legacy_eg`, and a real
  ET:Legacy 2.86.2 Windows client with real key files.
- Developed with **Claude Code** (Anthropic), directed and tested by the server owner.

## Design

### The bridge database

One SQLite file in the mod folder (`nitmod_import.sqlite`), shared by the Lua module and the Python tool (same schema text):

- `nitmod_users`: one row per N!tmod account: `n_guid`, `link_hash` (SHA-1 of `"eGmod-nitmod-link:" + n_guid`), name,
  last IP, level, XP per skill (max over all imported servers), sources.
- `guid_link`: `n_guid → cl_guid`, how it was made (`userinfo`, `harvest`, `console`, `manual`) and its status
  (`pending`, `approved`, `applied`, `rejected`).
- `nitmod_bans`: running bans and mutes (`kind`, `n_guid`, `ip`, reason, expiry, issuer) and their state (`active`,
  `transferred` to WolfAdmin for one `cl_guid`, `lifted`).
- `import_log`: which N!tmod files have been imported.

### Linking

1. **Self-service hash.** The player's helper script puts `setu nm_link "<SHA-1>,…"` into `autoexec.cfg`. A hash, not the
   GUID, because every server a player visits sees their userinfo; sending the N!tmod GUID would let any server owner pose as
   that player on N!tmod servers. The salt keeps the hash specific to this purpose.
2. **IP check.** A claim is approved at once only if the connecting IP equals N!tmod's last IP for that account
   (`nml_autoApprove ip`); otherwise an admin decides. This stops someone who copied a hash from claiming another player's XP
   without being on that player's connection. Shared or changing IPs fall back to an admin.
3. **Harvest.** On N!tmod servers, ET:Legacy clients already send both GUIDs; rcon `status` + `dumpuser` reads them.
4. **One owner per account.** An `n_guid` links to one `cl_guid`; a second claim is refused and logged.

### Applying

- **XP** is written in `et_ClientConnect` (before ET:Legacy loads saved XP), once per link, merged with existing eGmod XP by
  `nml_merge` (default: max per skill). Writing while a player is online would be overwritten at map end, so nothing is written
  for online players and the bulk `apply` of the Python tool needs the server stopped.
- **Bans and mutes** belong to WolfAdmin once a player is linked, so admins manage them with WolfAdmin's own commands
  (`!unban`, `!unmute`). Before a player is linked, the module enforces N!tmod bans by IP and by `nm_link` itself.
  A ban moved to WolfAdmin is bound to one `cl_guid`; anyone else presenting that banned nkey is refused (new etkey evasion).
- **Levels** are optional and only ever raise a WolfAdmin level, because N!tmod and WolfAdmin level numbers mean different
  things on different servers; the owner supplies the map.

### Owner decisions

- XP is imported once per player; later N!tmod XP is not added again.
- The module reads the N!tmod databases directly for the one-time import (no separate tool needed on the game server).
- Import XP always; bans and mutes into WolfAdmin; admin levels optional.
- The module is its own file in `luascripts/`, next to WolfAdmin.

## Security

- Every value from a client (`cl_guid`, `nm_link`, `ip`) is checked against a strict pattern (hex of fixed length, letters and
  digits, IP characters) before it reaches SQL; everything else is quoted by doubling `'` and removing NULs. The tests send
  SQL-injection attempts in each field.
- The N!tmod databases are only read; the module never creates a file that does not exist (luasql would).
- The `n_guid` is never sent by the client and never shown to players; console output is for admins.
- Limits: the IP auto-approve trusts N!tmod's last recorded IP; on networks where many players share an IP, use
  `nml_autoApprove never`. A player can always present a stale or other key file; the one-owner rule and admin review cover that.

## Limits and known gaps

- WolfAdmin has no permanent ban; permanent N!tmod bans expire in 2038.
- Mutes are applied only to the linked player and (2.0.3) to anyone presenting that account's `nm_link` from another `cl_guid`; never by IP.
- N!tmod `mac` bans are not used (ET:Legacy does not send a MAC).
- Medals are not carried over (N!tmod stores none).
- `nitmod_link.lua`'s import needs Lua 5.3+ (for SHA-1 with integer bit operations); linking works on older Lua too.
