# Changelog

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
