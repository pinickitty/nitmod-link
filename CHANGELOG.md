# Changelog

## 2.2.0 (2026-12-05)
S1, option C (the owner's decision of 2026-12-05; no protocol change, `nm_link` stays as it is): the hash goes only
where it is needed. Recorded in `docs/METHODOLOGY.md`, section nkey.
- **Player helpers, one-time mode:** `set_nmlink.ps1 -Once [-Server host:port]` / `set_nmlink.sh --once [--server
  host:port]` write the line to `etmain/nmlink.cfg` instead of `autoexec.cfg` (and take it out of `autoexec.cfg`). The
  player types `/exec nmlink.cfg` just before joining; the line lasts until they quit the game, so other servers never
  see it. `-Server` adds `connect host:port` to the file; only host:port characters are accepted. `-Remove` /
  `--remove` also deletes `nmlink.cfg`. The helpers show only the last 4 characters of each GUID (were 8).
  `set_nmlink.ps1 -NKey a,b` also works under `-File`.
- **Module:** a player whose every presented account is linked to their own `cl_guid` and applied is told on each join
  `you are linked and no longer need nm_link: run set_nmlink with -Remove (or --remove), as every server you join sees
  it`. No log, database or cvar change.
- Docs: `PLAYERS.md`, `SERVER_SETUP.md` and the README recommend the one-time mode; `INSTALL.md` "Upgrading from 2.1";
  `ADMIN.md` mentions the reminder.
- legacy_eg masks `nm_link` in its `Userinfo:` log line (its own repository, part of option C).
- Tests: the helper test covers the one-time mode, `--server` refusals, `--remove` and the 4-character display, and on
  Windows runs `set_nmlink.ps1` too; the module scenarios check who gets the reminder.

## 2.1.0 (2026-12-05)
Fixes for the security findings of legacy_eg's step 5 review (S1, S3, S4, S6, S8).
- **S3, n_guid out of the logs:** the module no longer prints an `n_guid` anywhere (game log, console replies, chat).
  Accounts show as `#<number>`, their row number in the bridge; `nml_approve`, `nml_reject`, `nml_link` and `nml_lift`
  accept `#number` or the `n_guid`. Log lines read `claims N!tmod account #12 (approved)` instead of `claims n_guid …`.
- **S4, levels need an admin:** a link approved automatically (IP match, or `nml_autoApprove always`) still carries the
  XP at once, but its WolfAdmin level waits for an admin: `nml_pending` lists it, `nml_approvelevel <cl_guid>` /
  `nml_rejectlevel <cl_guid>` decide, and the level is given on the player's next connect. Links an admin made or
  approved, and harvested pairs, give the level at once as before. New cvar `nml_autoLevels` (0; 1 = 2.0's behaviour),
  new bridge table `level_grant`, and auto-approved links are stored with method `userinfo:ip` / `userinfo:always`.
- **S6, a pending claim no longer locks the account:** a later claim that auto-approves on the account's IP replaces a
  pending claim of another `cl_guid`; after `nml_pendingDays` (new cvar, 7; 0 = never) any later claim does. A pending
  claim whose own `cl_guid` later connects from the account's IP is approved. In `nitmod_link.py`, a harvested or manual
  (approved) pair replaces a pending claim.
- **S8, safe writes in `nitmod_link.py`:** `build` and `apply` are dry runs on temporary copies unless `--write` is
  given. `--write` needs `--server HOST:PORT` and refuses while that server answers `getstatus` or (Linux, Windows)
  another process holds a target file open; it backs each target up to `<file>.bak-<time>` first and makes all changes
  in one transaction (`apply`: bridge and `etl.db` together). A second run changes nothing. `--server-stopped` is gone.
  New subcommands `approve-level` / `reject-level`; `pending` also lists waiting levels.
- **Module import, same rules where they fit:** each file in one transaction, the bridge copied to
  `nitmod_import.sqlite.bak-<time>` before an import changes it (nothing imported if the copy fails), and
  `nml_importnow dry` shows what would be read without writing.
- **S1, the `nm_link` hash:** checked N!tmod's generator: an NGUID is a SHA-1 of the PC clock (no year) plus four
  letters, about 2^40.5 values, so one GPU inverts any hash in minutes. No protocol change in 2.1; the analysis, options
  and a recommendation are in `docs/METHODOLOGY.md` (section nkey) for the owner to decide. `PLAYERS.md` now says so and
  asks players to remove the line once they are linked.
- `nitmod_link.py build` stored N!tmod's IP with its port (`ip:port`), so the module's IP check never matched accounts
  built by the tool (the Lua import strips the port). Fixed; `check_schema.py` now compares name, IP, MAC and last seen too.
- Players' docs: the line must be `setu nm_link`, not `set` (a plain `set` never reaches the server).
- Tests: scenarios for each fix (claims replaced by IP and after expiry, levels held and approved, an admin-made link
  with an immediate level, import dry run and backups), a log check that no `n_guid` is printed, Python tests of the
  dry run, refusal while a server answers or holds `etl.db` open, backups, the one transaction over both files and a
  second run, and a test of `set_nmlink.sh` writing `setu` with the tool's hashes.

## 2.0.4 (2026-12-03)
- Setup guide (`docs/SERVER_SETUP.md`): servers installed from the official ET:Legacy 2.86.2 package have WolfAdmin and
  `GeoIP.dat` in `legacy/`, which eGmod's folder never uses. Such a server takes the with-wolfadmin zip, and copies
  `legacy/GeoIP.dat` into `legacy_eg/` for players' country flags (new troubleshooting row for the GeoIP error).
  The same hint in the README and in both zips' `START_HERE.md`.
- eGmod developer note: where the luasql workaround is published; the `GeoIP.dat` finding.
- Module: no change in behaviour (version number only).

## 2.0.3 (2026-12-03)
- Mute evasion: a player presenting the `nm_link` of a muted N!tmod account linked to someone else (a new etkey) now gets
  the mute in WolfAdmin too, once while it runs there; the account's own player still gets it. Before, only bans were
  checked this way, so a new etkey shook off a N!tmod mute (found in a live test).
- `nml_status` lists imported files in a fixed order (files imported in the same second could swap places).
- Tests: a mute evader in the module scenarios (muted, no second copy on reconnect).
- First release for server admins: two zips (with WolfAdmin 1.2.1 fixed for eGmod, and stand-alone), built by
  `tools/build_release.py`; `docs/SERVER_SETUP.md`, a first-time setup guide including where the N!tmod databases are
  and making yourself WolfAdmin's server owner. `install_server.sh` also works from the zip layout.
- Licence: GPL-3.0.
- Docs: `nml_ipBans` described correctly (it refuses anyone on a banned IP, not only unlinked players).

## 2.0.2 (2026-12-03)
- rcon commands `nml_import` and `nml_bans` renamed `nml_importnow` and `nml_banlist`: a command with the name of a
  cvar never reaches the module (the engine shows or sets the cvar instead), so `nml_import force` set the cvar
  `nml_import` to `force`. The test now fails on any command named like a cvar.

## 2.0.1 (2026-12-03)
- `nml_link` (rcon) and `nitmod_link.py link` replace a **rejected** link, so "reject, then link to the right player" works.
  Harvest and self-service claims still never override a rejected link.
- `nml_reject` no longer says the XP will be written.

## 2.0.0 (2026-12-03)
- Module moved to `luascripts/nitmod_link/nitmod_link.lua`, loaded beside WolfAdmin.
- One-time import of N!tmod databases by the module itself (`nml_import`), tracked in `import_log`; `nml_import force`.
- N!tmod bans and mutes: moved into WolfAdmin for linked players; unlinked players refused by IP or banned `nm_link`;
  holders of a banned nkey under another `cl_guid` refused.
- Optional N!tmod → WolfAdmin level map (`nml_levels`), raise only, once per link.
- rcon commands `nml_status`, `nml_pending`, `nml_approve`, `nml_reject`, `nml_link`, `nml_bans`, `nml_lift`, `nml_import`.
- `luascripts/wolfadmin/db/luasql_compat.lua`: WolfAdmin fix for eGmod's luasql.
- Bridge schema: new tables `nitmod_bans`, `import_log` (Python tool and module share it); 1.x bridges are upgraded in place.

## 1.0.2 (2026-12-03)
- Module works when loaded by `lua_restart` (which does not call `et_InitGame`).

## 1.0.1 (2026-12-03)
- Guard against eGmod's luasql returning an all-NULL row for empty results (first live join showed
  "already linked to nil" and an empty XP write).

## 1.0.0 (2026-12-03)
- Bridge database, `nitmod_link.py` (guid, build, harvest, link, pending, approve, reject, apply, show),
  Lua module writing XP at `et_ClientConnect`, player helpers `set_nmlink.ps1` / `set_nmlink.sh`.
