# Notes for the eGmod developer: two issues

**Build checked:** `eGmod_2.86-dirty.pk3` (sha256 `fc5ed2c9efec9e4f…`), served by a server with the matching `qagame.mp.x86_64.so` (sha256 `a979d1c4a953b607…`).
**Found on:** 2026-12-03, on a test server running with `fs_game legacy_eg`, joined from an ET:Legacy 2.86.2 Windows client.
**Updated:** 2026-12-03, adding issue 2; later the same day, adding what the workaround for issue 2 was checked against
live (the build on the test server was unchanged); then adding a summary of the day's testing; then adding where
the workaround for issue 2 is published (nitmod_link 2.0.3 release); then adding a note on `GeoIP.dat` under
`legacy_eg`. **Updated 2026-12-05:** the wrapper is now published in the nitmod_link 2.2.0 release (the older releases
were taken down; the wrapper is unchanged since 2.0.3).

1. [In-game menus show raw `MSGID_…` keys when the mod folder is not `legacy`](#1-in-game-menus-show-raw-msgid-keys-when-the-mod-folder-is-not-legacy) (cgame/ui)
2. [luasql returns a row of NULLs for a query that finds nothing](#2-luasql-returns-a-row-of-nulls-for-a-query-that-finds-nothing) (qagame), which breaks WolfAdmin

Also: [Summary of the testing on eGmod, 2026-12-03](#summary-of-the-testing-on-egmod-2026-12-03) (what else was exercised, all
working apart from the two issues), and a [note on `GeoIP.dat`](#note-geoipdat-is-not-found-under-legacy_eg) (not an
eGmod bug, but admins will run into it).

---

# 1. In-game menus show raw MSGID keys when the mod folder is not `legacy`

## What players see

The in-game menus show their translation keys instead of text. For example, the main in-game menu shows
`MSGID_MENU_INGAME_LIMBO_MENU` where it should show `LIMBO MENU`, and every other menu entry that uses a key does the same.
It happens from the first join, with nothing else installed on the server. Lua modules play no part in it.

## Why

eGmod's menu files don't hold the text themselves; they hold message keys, e.g. `ui/ingame_main.menu`:

```
BUTTONEXT( 6, 32, CUSTOM_WINDOW_WIDTH-12, 18, _("MSGID_MENU_INGAME_LIMBO_MENU"), ...
```

The English text is in the pk3's `locale/mod/en.po`:

```
msgid "MSGID_MENU_INGAME_LIMBO_MENU"
msgstr "^_LIMBO MENU"
```

That catalog is only loaded when the mod folder is empty or exactly `legacy`. See `src/qcommon/i18n.c`, `I18N_RefreshLanguage()` (line numbers from ET:Legacy tag `v2.86.2`):

```c
trap_Cvar_VariableStringBuffer("fs_game", gameDir, sizeof(gameDir));
i18nTranslateMod = !gameDir[0] || !Q_stricmp(gameDir, MODNAME);   /* MODNAME is "legacy" (q_shared.h:57) */
...
if (!i18nTranslateMod)
{
	I18N_ClearCatalog(&i18nModCatalog);
	I18N_ClearCatalog(&i18nModEnglishCatalog);
	i18nModCatalog.attempted = qtrue;
	return;
}
```

`I18N_TranslateMod()` then returns the key unchanged:

```c
if (!i18nTranslateMod)
{
	return msgid;
}
```

Under any other folder name (`legacy_eg`, `egmod`, …) the catalog is never loaded, so `_("MSGID_…")` comes back as the key itself.
English is affected too, because the menus use keys rather than English text (the code says so: "Mod translations are not identity even in English because menu assets use msgids").

The same code is built into the mod's own `cgame` and `ui` (the `#if MODLIB` branch in `i18n.c`, listed in `cmake/ETLSetupFeatures.cmake`). So eGmod can fix it in its own `cgame`/`ui` build; players don't need a different ET:Legacy client.

## Suggested fix (in eGmod's source)

Either of these works. **B** is the more robust choice.

**A.** Also accept eGmod's own folder name:

```c
i18nTranslateMod = !gameDir[0] || !Q_stricmp(gameDir, MODNAME) || !Q_stricmp(gameDir, "legacy_eg");
```

**B.** Load the mod catalog whenever the mod ships one, whatever the folder is called. Remove the `fs_game` test, or keep it only to skip the work when no `locale/mod/<lang>.po` / `locale/mod/en.po` is present in the search path:

```c
/* translate the mod's strings whenever it has a catalog, whatever fs_game is */
i18nTranslateMod = qtrue;
```

Make the same change in both the `MODLIB` and engine branches if eGmod also ships its own client. Then rebuild `cgame` and `ui` for every platform in the pk3: `cgame_mp_x86.dll`, `cgame_mp_x64.dll`, `cgame.mp.*.so`, `cgame_mac`, and the same for `ui`.

## How to check the fix

1. Start a server with `+set fs_game legacy_eg` (or any name other than `legacy`) and the rebuilt pk3.
2. Join with a stock ET:Legacy 2.86.2 client. Open the in-game menu (Esc) and the limbo menu.
3. Expect "LIMBO MENU", "VOTE", etc. instead of `MSGID_…` keys. Also try `/cl_lang de` (then restart the client); the menus should show German.

## Workaround (not recommended)

Running the server as `fs_game legacy` hides the problem. But then eGmod's pk3 shares a folder with players' stock ET:Legacy files (`legacy_v2.86.2.pk3`, `legacy/` configs and `etl.db` paths), which is likely to cause other conflicts.

---

# 2. luasql returns a row of NULLs for a query that finds nothing

## What server admins see

Lua modules that use `luasql.sqlite3` behave as if a lookup found a row when it found none. WolfAdmin 1.2.1 is the
best-known case: a player it has never seen is never added to its database, and the connect fails in its ban check:

```
db/sqlite3.lua: attempt to concatenate a nil value
```

`getPlayer()` gets a "row" for the unknown player, so WolfAdmin skips adding them, and then calls
`getBanByPlayer(player["id"])` with a nil id. `getBanByPlayer()`, `getMuteByPlayer()`, `getLevel()` and every other
"find one" query are affected the same way.

## Why

With stock ET:Legacy's luasql (the one in ET:Legacy's `libs/`), the first `cur:fetch()` of a query that matches nothing
returns `nil`. eGmod's qagame ships a different luasql build: its `execute()` already steps the first row, and the first
`fetch()` then returns a row even when that step found none. Every column of that row is NULL, so:

- `cur:fetch({}, "a")` returns an **empty table** `{}` instead of `nil` (Lua code tests `if row then`, which is true);
- `cur:fetch()` returns `nil` values, so code that only reads the first value happens to work.

How we found it:
- a live join on the test server: our own module (nitmod_link 1.0.0) logged "already linked to nil" for a lookup that
  should have found nothing;
- disassembly of `cur_fetch` in eGmod's `qagame.mp.x86_64.so` (the build above);
- a stand-in luasql with the same behaviour reproduces both that log line and WolfAdmin's failure exactly; stock luasql
  shows neither.

## Suggested fix (in eGmod's luasql)

Keep the result of the `sqlite3_step()` that `execute()` does. If it was `SQLITE_DONE` (no row; `sqlite3_data_count(stmt)`
is then 0), the first `fetch()` must return `nil`, not a row of NULLs. That matches stock luasql and the luasql documentation: fetch returns nil when there are no
more rows.

## How to check the fix

```lua
local luasql = require "luasql.sqlite3"
local env = luasql.sqlite3()
local con = env:connect(":memory:")
con:execute("CREATE TABLE t (id INTEGER NOT NULL)")
local cur = con:execute("SELECT id FROM t WHERE id = 1")
print(cur:fetch({}, "a"))   -- must print: nil
```

Run it from a server Lua module (for example in `et_InitGame`). With the current build it prints a table.

## Workaround we use meanwhile

A small wrapper, `luascripts/wolfadmin/db/luasql_compat.lua`, turns an empty row back into `nil`. It's loaded by changing
one line in WolfAdmin's `db/sqlite3.lua`:

```lua
local luasql = wolfa_requireModule("db.luasql_compat")   -- was: local luasql = require "luasql.sqlite3"
```

It's safe because every WolfAdmin table has a NOT NULL `id`, so a real row is never empty. With it, WolfAdmin works on
eGmod on our test server (same build as above, live tests with a real ET:Legacy 2.86.2 client on 2026-12-03):

- new players are added, with their alias; a returning player's visit is counted;
- a ban written into WolfAdmin refuses the player on the next connect, with the right expiry;
- a mute written into WolfAdmin mutes chat and voice in game; a mute ended in the database is gone after reconnecting;
- a raised admin level is in force on the next connect (admin commands work) and a lowered one likewise;
- `getBanByPlayer()` / `getMuteByPlayer()` find nothing for players without a ban or mute, so they join normally.

All of these go through the "find one" queries that fail without the wrapper. A fix in eGmod would make the wrapper
unnecessary and also fix any other Lua module that uses luasql.

The wrapper is published with nitmod_link 2.2.0 (GPL-3.0, https://github.com/pinickitty/nitmod-link/releases/tag/v2.2.0),
so servers running eGmod with WolfAdmin will carry it until a fixed build is out:

- `nitmod_link-2.2.0-with-wolfadmin.zip` contains WolfAdmin 1.2.1 with the line above already changed and the wrapper
  added (both listed in the zip's `wolfadmin/CHANGES.txt`);
- `nitmod_link-2.2.0.zip` adds the wrapper to an existing WolfAdmin and changes the line (`install/install_server.sh`).

On a luasql that already returns `nil` for an empty result (stock ET:Legacy's, checked by our tests) the wrapper
changes nothing, so it can stay in place after eGmod is fixed.

---

# Note: GeoIP.dat is not found under legacy_eg

Not a bug in eGmod, but something eGmod's install instructions could mention, because it comes from running under a
folder other than `legacy` (like issue 1).

The official ET:Legacy 2.86.2 package installs `GeoIP.dat` (the country database behind players' flags) into
`legacy/`, together with WolfAdmin (CMake options `INSTALL_GEOIP` and `INSTALL_WOLFADMIN`). The game module opens it
with `trap_FS_FOpenFile("GeoIP.dat", ...)` in `GeoIP_open()` (`src/game/g_geoip.c`), which searches only the
`fs_game` folder and `etmain`. Under `fs_game legacy_eg` the server log shows

```
GeoIP: Error opening database GeoIP.dat
```

and there are no country flags. Copying `legacy/GeoIP.dat` into `legacy_eg/` fixes it: on our test server the next map
change logged `GeoIP is enabled. Database memory size: 2100.66 kb`. The same applies to the package's WolfAdmin: it
stays in `legacy/` and is never loaded under `legacy_eg`.

---

# Summary of the testing on eGmod, 2026-12-03

For context: why we were on eGmod, and what besides the two issues above was exercised. Apart from those two, eGmod
behaved like stock ET:Legacy 2.86.2 in everything we touched.

## Setup

- ET:Legacy 2.86.2 dedicated server (Linux x86_64) with the eGmod build named at the top, `fs_game legacy_eg`,
  `db_mode 2` (`etl.db` on disk), `g_xpSave 1`.
- Two server Lua modules, loaded in this order by `lua_modules`:
  - **nitmod_link** (versions 2.0.1 to 2.0.3 over the day; at the end of the day the file from the published 2.0.3
    release, which loaded cleanly beside WolfAdmin on a map change): our module that carries players' XP, bans, mutes
    and admin levels over from N!tmod servers into ET:Legacy's `etl.db` and WolfAdmin;
  - **WolfAdmin 1.2.1**, with the luasql wrapper described under issue 2.
- Client: stock ET:Legacy 2.86.2 for Windows, one real player, with a second etkey for the tests that need a new player.
- Bans, mutes and levels were test rows added to a copy of a N!tmod database on the server, each lifted and undone after
  its test.

## What was tested live

| test | result |
|---|---|
| XP carried over on a player's first connect | written to `etl.db` in `et_ClientConnect`, in force on that same connect, still correct after the player left |
| ban, moved into WolfAdmin | first connect refused by nitmod_link with its own message; the next connect refused by WolfAdmin itself |
| mute, moved into WolfAdmin | player muted in game (chat and voice) |
| admin level, moved into WolfAdmin | player became Admin on that connect; admin commands worked; set back to Guest after reconnecting |
| IP ban, linked and unlinked player | refused by nitmod_link; for the unlinked player WolfAdmin added no player (it never saw the refused connect) |
| ban evasion: banned player with a new etkey | refused by nitmod_link although WolfAdmin let the new `cl_guid` through |
| mute evasion: muted player with a new etkey | not muted in 2.0.2 (a gap in our module); muted after our 2.0.3 fix |
| IP-only mute | not applied, as our module is designed |

All passed as expected for the module version in use. The only problems found that lie in eGmod are the two issues
above; the menu keys were seen on the first join.

## eGmod / ET:Legacy behaviour these tests relied on (all as in stock ET:Legacy)

- `et_ClientConnect`: returning a string refuses the client with that text, and later Lua modules are not called for
  that connect (WolfAdmin added no player for a refused connect). It runs before the XP is loaded, so XP written into
  `etl.db` there is in force on the same connect.
- `et_InitGame` on a map change reloads both modules (as in stock, `lua_restart` alone does not call it).
- Custom userinfo keys set by the client with `setu` (ours is `nm_link`) arrive in `et.trap_GetUserinfo()`.
- `et_ConsoleCommand` receives server console commands. A command with the same name as a cvar never reaches Lua: the
  engine shows or sets the cvar instead. This is stock behaviour; it caught us out once, and our command names were
  changed (2.0.2).
- `luasql.sqlite3`: correct apart from issue 2; with the wrapper, WolfAdmin's reads and writes behaved correctly in every
  test.
