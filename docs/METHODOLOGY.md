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
| how N!tmod makes an NGUID | N!tmod 2.3.5 cgame, `nitrox_GenerateNKeyFile` (decompiled: i386, x86_64 and Windows DLL agree); `G_SHA1` in the qagame | see [nkey](#nkey-how-ntmod-makes-the-nguid-and-what-the-nm_link-hash-protects) below |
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
   that player on N!tmod servers. The salt keeps the hash specific to this purpose. How much the hash really hides is
   limited by N!tmod's small GUID space: see [nkey](#nkey-how-ntmod-makes-the-nguid-and-what-the-nm_link-hash-protects).
2. **IP check.** A claim is approved at once only if the connecting IP equals N!tmod's last IP for that account
   (`nml_autoApprove ip`); otherwise an admin decides. This stops someone who copied a hash from claiming another player's XP
   without being on that player's connection. Shared or changing IPs fall back to an admin. A pending claim does not
   lock the account (2.1): a later claim that auto-approves replaces it, and after `nml_pendingDays` (7) any later claim
   does; otherwise whoever claimed first with a copied hash could keep the owner out until an admin acts.
3. **Harvest.** On N!tmod servers, ET:Legacy clients already send both GUIDs; rcon `status` + `dumpuser` reads them.
4. **One owner per account.** An `n_guid` links to one `cl_guid`; a second claim is refused and logged (unless the
   first is still pending, see 2).
5. **Levels need a person (2.1).** The IP check is good enough for XP, not for admin rights (shared flats, cafés,
   carrier NAT). A link approved automatically is stored with method `userinfo:ip` (or `userinfo:always`); its WolfAdmin
   level is recorded in `level_grant` as pending and given only after `nml_approvelevel`. Links an admin made or
   approved, and harvested pairs (the client held both keys on an N!tmod server), give the level at once.
   `nml_autoLevels 1` restores 2.0's behaviour.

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

### Changing databases safely (2.1)

The Python tool's `build` and `apply` follow the importer rules: dry run by default (on temporary copies made with
SQLite's backup API), `--write` to change anything; with `--write` it refuses while the game server answers `getstatus`
on the `--server` address(es) or while another process holds a target file open (Linux `/proc`, Windows exclusive open;
a running ET:Legacy keeps `etl.db` open), backs each target up to `<file>.bak-<time>`, and makes all changes in one
transaction (`apply` attaches `etl.db` to the bridge connection, so both commit or neither does; ET:Legacy does not use
WAL). Rows that would not change are not written, so a second run changes nothing. All values go in as SQL parameters.

The module's one-time import runs inside the server, so "refuse while running" cannot apply. It imports each file in
one transaction, copies the bridge to `<bridge>.bak-<time>` before an import changes a bridge that already holds data
(and imports nothing when the copy fails), and `nml_importnow dry` reads the files inside a transaction that is rolled
back. The import is still automatic on start, as the owner decided; luasql has no bound parameters, so values pass the
checks under Security.

## Security

- Every value from a client (`cl_guid`, `nm_link`, `ip`) is checked against a strict pattern (hex of fixed length, letters and
  digits, IP characters) before it reaches SQL; everything else is quoted by doubling `'` and removing NULs. The tests send
  SQL-injection attempts in each field.
- The N!tmod databases are only read; the module never creates a file that does not exist (luasql would).
- The `n_guid` is never sent by the client, never shown to players and never printed by the module (2.1): the game log
  and console replies name accounts `#<number>` (row number in the bridge), and every command accepts that number.
  An rcon reply goes only to the rcon client (ET:Legacy's `Com_Printf` returns before the log when redirecting).
  The Python tool still prints `n_guid`s on the admin's own terminal.
- Limits: the IP auto-approve trusts N!tmod's last recorded IP; on networks where many players share an IP, use
  `nml_autoApprove never`. A player can always present a stale or other key file; the one-owner rule and admin review cover that.

## nkey: how N!tmod makes the NGUID, and what the nm_link hash protects

Checked for the 2.1 review (finding S1 of legacy_eg's step 5 review), from the decompiled N!tmod 2.3.5 cgame
(`nitrox_GenerateNKeyFile`; the i386, x86_64 and Windows builds agree) and qagame (`G_SHA1`, `G_shrubbot_userinfo`):

1. `strftime("%S%j%M%d%w%U%H")` of the PC's local time: second, day of year, minute, day of month, weekday, week number,
   hour. **No year**, so calendars repeat.
2. `G_SHA1` of that string, as 40 upper-case hex digits; the first 28 become NGUID characters 3–30.
3. Four letters `A`–`Z` from `rand()` at positions 1, 2, 31 and 32, chosen so the byte sum divides by 100 (the validity
   rule). The last of them is forced by the other three.

So an NGUID is two letters, 28 hex digits of a SHA-1 of the clock, and two letters. Counted with a script (no player data):

| part | count |
|---|---|
| distinct time strings, keys made 2005–2026 | 4 090 day patterns × 86 400 s (+leap second) ≈ 3.6·10⁸ (2^28.4) |
| letter choices the checksum allows | 1 to 11 726 per time string, about 4 470 on average |
| all NGUIDs | ≈ 1.6·10¹² (2^40.5) |

Inverting one `nm_link` hash = trying SHA-1(`"eGmod-nitmod-link:"` + candidate) over that space: about **80 seconds on
one consumer GPU** (hashcat-class SHA-1, ~2·10¹⁰/s), about 3 hours on 8 CPU cores, faster still when the key's creation
date is roughly known. The salt stops precomputed tables, not this. N!tmod also shows the last 8 characters ("UserID")
in admin commands; those alone give the clock part away almost at once.

**Who can get a hash, and what it buys them.** A `setu nm_link` line in `autoexec.cfg` (the helper's default) sends
the hash to **every** server the player joins, in the userinfo (and many log the whole userinfo). Its owner, or anyone who reads
its logs, can recover the NGUID and with it pose as the player on N!tmod servers, where the NGUID is the only login
(admin level, XP, getting the player banned). On *our* server the NGUID gives nothing the hash does not already give:
claiming needs only the hash, and the IP check, the one-owner rule and admin approval guard that. N!tmod server owners
already see raw NGUIDs (the client sends `n_guid` to every N!tmod server, which is how harvest works), so for them
nothing changes.

**Options**

| | option | protects | cost |
|---|---|---|---|
| A | keep SHA-1, document it honestly | nothing more | none |
| B | slow derivation (e.g. PBKDF2-HMAC-SHA1, ~20 000 rounds, plus a per-server salt) as `nm_link` v2, v1 accepted during a change-over | raises the GPU cost ~10⁴× (minutes → weeks for the whole space; days with a known date). The per-server salt also makes a hash useless on other nitmod_link servers | breaks every helper players already ran (they must run a new one); the Lua import cannot afford 20 000 rounds × thousands of accounts on the game thread, so hashes would be built by `nitmod_link.py build` only; `set_nmlink.sh` needs PBKDF2 (`openssl kdf` or Python), which macOS lacks out of the box |
| C | send the hash only where it is needed: the player removes the line once linked (the server tells them), the helper offers a one-time mode, and legacy_eg masks `nm_link` in its `Userinfo:` log line as it does `n_guid` | the hash reaches one server, once, and stays out of logs | no protocol change; players already linked lose nothing; a one-time mode means running the helper again for a new etkey |
| D | rely on the IP check and admin approval | our server's claims (already done) | does nothing for N!tmod impersonation |

A keyed hash (HMAC with a server secret) is not an option: the client must compute it, so the key would be public.

**Recommendation: C, with A's documentation now; B only if the owner wants it on top.** No derivation the clients and the
module can afford makes a 2^40 space safe, and B breaks every player's setup to buy a constant factor. Limiting where the
hash goes removes most of the exposure without touching the protocol.

**Decision (2026-12-05):** 2.1 changed no protocol and did A (players and admins are told plainly,
[PLAYERS.md](PLAYERS.md#is-it-safe) asks players to remove the line once linked). The owner then chose **option C
alone**, on 2026-12-05: no slow hash (B), no protocol change; `nm_link` stays SHA-1 of the salt and the NGUID. C is done
in two places:
- **nitmod_link 2.2.0:** the helpers' one-time mode (`set_nmlink.ps1 -Once [-Server host:port]`,
  `set_nmlink.sh --once [--server host:port]`) writes the line to `etmain/nmlink.cfg`, which the player runs with
  `/exec nmlink.cfg` just before joining: the hash goes to our server only and is gone when the game quits. `-Remove` /
  `--remove` also deletes that file. The module tells a player whose every presented account is linked to their own
  `cl_guid` and applied that they no longer need `nm_link`, on each join while they still send it. The helpers print
  only the last 4 GUID characters. `PLAYERS.md` and `SERVER_SETUP.md` recommend the one-time mode.
- **legacy_eg:** masks `nm_link` in its `Userinfo:` log line, as it already does `n_guid` (done in that repository).

What C does not cover: a player who keeps the line in `autoexec.cfg` and ignores the reminder still sends the hash to
every server; any server they joined before removing it may have logged it.

## Limits and known gaps

- WolfAdmin has no permanent ban; permanent N!tmod bans expire in 2038.
- Mutes are applied only to the linked player and (2.0.3) to anyone presenting that account's `nm_link` from another `cl_guid`; never by IP.
- N!tmod `mac` bans are not used (ET:Legacy does not send a MAC).
- Medals are not carried over (N!tmod stores none).
- `nitmod_link.lua`'s import needs Lua 5.3+ (for SHA-1 with integer bit operations); linking works on older Lua too.
