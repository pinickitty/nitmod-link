# Server setup from scratch: eGmod + WolfAdmin + nitmod_link

This guide is for a server admin who has never set up WolfAdmin. It takes you from an ET:Legacy / eGmod server with no
admin system to one where:

- **WolfAdmin** gives you and your admins `!ban`, `!mute`, `!kick`, `!setlevel`, `!put` and about 60 other commands;
- **nitmod_link** brings your players' XP, bans, mutes and (optionally) admin levels over from your old N!tmod servers.

Allow about 30 minutes. You need access to the server's files (SSH/SFTP, or the folder on Windows) and to its console
or rcon.

---

## 1. Pick the right download

The release has two zips with the same nitmod_link files:

| zip | use it when |
|---|---|
| `nitmod_link-<version>-with-wolfadmin.zip` | **your server has no WolfAdmin yet** (this guide). Holds WolfAdmin 1.2.1 already fixed for eGmod, with nitmod_link added: one folder to copy in. |
| `nitmod_link-<version>.zip` | your server **already runs WolfAdmin** (keep your config and database: see [INSTALL.md](INSTALL.md)), or you want nitmod_link **without** WolfAdmin (then it carries XP and refuses banned players, but can't apply mutes or admin levels). |

Never copy the with-wolfadmin zip over a server that already has WolfAdmin: it holds a fresh, empty `wolfadmin.db` and
default `.toml` configs that would replace yours.

**Installed ET:Legacy from its official package?** The ET:Legacy 2.86.2 package comes with WolfAdmin, but puts it in
the `legacy/` folder (`legacy/luascripts/wolfadmin/`, `legacy/lualibs/`, `legacy/wolfadmin.toml` and the other
`.toml` files). eGmod runs from its own folder (`legacy_eg`), so that copy is never loaded, and it doesn't have the
eGmod fix (section 4). For this guide your server has **no WolfAdmin yet**: take the with-wolfadmin zip and leave
`legacy/` as it is. Only if WolfAdmin already runs from your eGmod folder (its lines appear at start, section 7)
take the other zip.

## 2. Check the server

You need:

- an **ET:Legacy 2.86** dedicated server running **eGmod** (or another ET:Legacy 2.86 mod whose game module has Lua and
  `luasql.sqlite3`; eGmod has both built in);
- the server started with these settings (in its start command or its config):
  ```
  set db_mode 2                    // keep ET:Legacy's database (etl.db) in a file
  set db_uri "legacy_eg/etl.db"    // that file, relative to fs_homepath
  set g_xpSave 1                   // save and load players' XP
  ```
  Without `db_mode 2` and `g_xpSave 1`, XP can't be carried over at all.

## 3. Find your folders

ET:Legacy works with three settings. Type them into the **server console** (or `/rcon <name>` from the game) and it
prints their values:

| setting | what it is | typical Linux value | typical Windows value |
|---|---|---|---|
| `fs_basepath` | where the server is installed | `/home/et/etlegacy` | `C:\ETLegacy` |
| `fs_homepath` | where the server writes its files | the same as `fs_basepath`, or `~/.etlegacy` | `C:\Users\<user>\Documents\ETLegacy` |
| `fs_game` | the mod folder's name | `legacy_eg` | `legacy_eg` |

In this guide:

- **the mod folder** = `<fs_homepath>/<fs_game>`, e.g. `/home/et/etlegacy/legacy_eg`. WolfAdmin's config and
  database, nitmod_link's bridge database and `etl.db` live there.
- **the scripts folder** = `<fs_basepath>/<fs_game>`. The Lua scripts (`luascripts/`, `lualibs/`) go there.

On most Linux servers both are the same folder, and you copy everything to one place. If yours differ, section 4 says
which part goes where.

Your mod folder may not be called `legacy_eg`: the zip uses `legacy_eg` because that is eGmod's usual name. Use your own
`fs_game` name wherever this guide says `legacy_eg`.

## 4. Copy the files

1. **Stop the server**, and back up the mod folder (at least `etl.db` and your config).
2. Unzip `nitmod_link-<version>-with-wolfadmin.zip` on your PC or the server.
3. Copy the **contents** of its `legacy_eg/` folder into your mod folder, merging with the folders already there:

```
legacy_eg/
├── luascripts/
│   ├── nitmod_link/nitmod_link.lua         nitmod_link                               -> scripts folder
│   └── wolfadmin/...                       WolfAdmin 1.2.1, fixed for eGmod (below)  -> scripts folder
├── lualibs/
│   ├── toml.lua                            needed by WolfAdmin                       -> scripts folder
│   └── legacydb.lua                        needed by WolfAdmin                       -> scripts folder
├── wolfadmin.toml                          WolfAdmin's main config                   -> mod folder
├── banners.toml, greetings.toml, rules.toml  WolfAdmin's message files               -> mod folder
├── wolfadmin.db                            WolfAdmin's database, new and empty       -> mod folder
└── import/                                 empty: put the N!tmod databases here (section 6)  -> mod folder
```

4. Make sure the game server's user owns the files and can write the mod folder (Linux example, if the server runs as
   `et`):
   ```sh
   chown -R et:et /home/et/etlegacy/legacy_eg
   ```
   The server must be able to write `wolfadmin.db`, `etl.db` and create `nitmod_import.sqlite` (nitmod_link's bridge
   database) in the mod folder.

**What "fixed for eGmod" means.** eGmod's game module answers database lookups that find nothing slightly differently
from stock ET:Legacy, which makes an unmodified WolfAdmin fail to add new players and break at connect. The zip's WolfAdmin
already has the fix: the file `luascripts/wolfadmin/db/luasql_compat.lua`, loaded by one changed line in
`luascripts/wolfadmin/db/sqlite3.lua`. Nothing for you to do; on a stock ET:Legacy mod the fix changes nothing. Details
for the eGmod developer: [EGMOD_MENU_TEXT.md](EGMOD_MENU_TEXT.md).

**Country flags (`GeoIP.dat`).** The ET:Legacy package also puts `GeoIP.dat`, the country database behind players'
flags, in `legacy/`. The game module looks for it only in the mod's own folder and in `etmain`, so under `legacy_eg`
the log shows `GeoIP: Error opening database GeoIP.dat` and there are no flags. Copy `legacy/GeoIP.dat` into your
`legacy_eg/` folder (mod or scripts folder, both are searched); after the next start or map change the log shows
`GeoIP is enabled`. This has nothing to do with WolfAdmin or nitmod_link.

WolfAdmin also offers an optional client pk3 (vote menu and sounds). It is **not** in the zip: it replaces menu files,
and it has not been tested with eGmod. WolfAdmin works fully without it.

## 5. Configure the server

Add these lines to the config your server runs at start (often `legacy_eg/server.cfg`, or the file named by
`+exec` in the start command). `server.cfg.example` in the zip holds every option with comments.

```
// Lua modules: nitmod_link first, then WolfAdmin (order matters)
set lua_modules "luascripts/nitmod_link/nitmod_link.lua luascripts/wolfadmin/main.lua"

// the N!tmod databases to import (section 6), separated by ';', relative to fs_homepath
set nml_import "legacy_eg/import/server1_nitmod.sqlite;legacy_eg/import/server2_nitmod_custom.sqlite"

// optional: give players their N!tmod admin level in WolfAdmin (N!tmod level:WolfAdmin level);
// a link approved only by the player's IP waits for nml_approvelevel before the level is given
// set nml_levels "1:1,2:2,3:3,4:4,5:5"
```

If you already load other Lua modules, keep them in the same `lua_modules` line (separated by spaces); nitmod_link must
come before WolfAdmin.

All other nitmod_link settings have sensible defaults; [INSTALL.md](INSTALL.md#4-configure) lists them.

## 6. Bring over the N!tmod databases

### Where N!tmod keeps them

Each N!tmod server keeps all its players, XP, admin levels, bans and mutes in **one file called `NITMOD_DB.sqlite`**, in
its mod folder:

| N!tmod version | file on the N!tmod server |
|---|---|
| N!tmod 2.3.x | `<fs_homepath>/nitmod/NITMOD_DB.sqlite` |
| nitmod_custom | `<fs_homepath>/nitmod_custom/NITMOD_DB.sqlite` |

`<fs_homepath>` is the N!tmod server's own home folder, e.g. `/home/nitmod/nitmod/NITMOD_DB.sqlite`. On an old ET 2.60b
Linux server the default home is `~/.etwolf`, so look in `~/.etwolf/nitmod/`. If you can't find it:

```sh
find / -name NITMOD_DB.sqlite 2>/dev/null        # Linux
```
On Windows, search the server's drive for `NITMOD_DB.sqlite`.

You can import as many N!tmod servers as you like; a player who played on several gets the best XP of each skill.

### Copy them safely

N!tmod writes to the file while it runs. Take a consistent copy:

- **simplest:** stop the N!tmod server, copy the file, start it again; or
- **while it runs** (needs the `sqlite3` tool):
  ```sh
  sqlite3 /home/nitmod/nitmod/NITMOD_DB.sqlite ".backup /tmp/server1_nitmod.sqlite"
  ```

Put the copies in the eGmod server's `legacy_eg/import/` folder under names that tell them apart, e.g.
`server1_nitmod.sqlite` and `server2_nitmod_custom.sqlite`, and list them in `nml_import` (section 5).

nitmod_link only reads these files. Each one is imported **once**; the bridge database remembers it. To import a newer
copy later, give it a new name and add it to `nml_import`, or run `nml_importnow force` in the server console.

If the N!tmod server runs on the same machine, you may also point `nml_import` straight at its `NITMOD_DB.sqlite` (with
the full path); the eGmod server's user then needs read access to it.

## 7. Start and check

Start the server. Its console or log should show (your numbers will differ):

```
Lua 5.4 API: file 'luascripts/nitmod_link/nitmod_link.lua' loaded into Lua VM
Lua 5.4 API: file 'luascripts/wolfadmin/main.lua' loaded into Lua VM
nitmod_link: 2.1.0: bridge .../legacy_eg/nitmod_import.sqlite, etl.db .../legacy_eg/etl.db, WolfAdmin .../legacy_eg/wolfadmin.db, ...
nitmod_link: import .../legacy_eg/import/server1_nitmod.sqlite: 812 users (14 skipped), 3 running bans, 1 running mutes
[WolfAdmin] Module 1.2.1 (14 April 2020) loaded successfully. Created by Timo 'Timothy' Smit.
[WolfAdmin] WolfAdmin running in standalone mode on unix.
```

Then in the server console:

```
nml_status        nitmod_link: version, files, counts of imported players, links, bans and mutes
nml_banlist       the N!tmod bans and mutes still running
```

If a line is missing, see section 11.

## 8. Make yourself WolfAdmin's server owner

A new WolfAdmin knows nobody: everyone, you included, starts as level 0 (Guest). The **server console** always has the
top level, so give yourself the top level from there:

1. Join the server with your game client.
2. In the **server console** (or with `/rcon` from the game) type `status` and find your slot number (the `num` column).
3. Type:
   ```
   !setlevel <your slot number> 5
   ```
   From the game: `/rcon !setlevel <slot> 5`. The server announces that you are now a level 5 player.
4. In game, type `!admintest` in chat: it shows your level. `!help` lists the commands you can use.

WolfAdmin remembers you by your ET:Legacy `cl_guid` (from your `etkey` file), so keep that file: with a new etkey you
are a new player. Give your admins their levels the same way, or in game with `!setlevel <name|slot> <level>`.

The levels WolfAdmin starts with:

| level | name | can, for example |
|---|---|---|
| 0 | Guest | `!help`, `!admintest`, `!time`, `!greeting` |
| 1 | Regular | as 0, plus `!listmaps`, `!rules` |
| 2 | VIP | as 1, plus `!listplayers`, team lists |
| 3 | Admin | as 2, plus `!mute`, `!vmute`, `!warn`, `!put`, `!balance`, `!pause`, `!restart`, `!nextmap`, ban and history lists |
| 4 | Senior Admin | as 3, plus `!kick`, `!ban`, `!slap`, `!gib`, `!rename`, `!shuffle`, `!swap`, team locks, vote control |
| 5 | Server Owner | everything, including `!setlevel`, permanent bans and `!readconfig` |

From the server console, `acl listlevels` shows the levels and `acl listpermissions <level>` what each may do;
`acl addpermission` / `acl removepermission` change that. WolfAdmin's own documentation covers every command and
setting: <https://dev.timosmit.com/wolfadmin/> (configuration: <https://dev.timosmit.com/wolfadmin/configuration.html>).
The settings live in `wolfadmin.toml` in the mod folder; the defaults work.

## 9. Tell your players

Players link their N!tmod account once, so the server knows whose XP is whose. Give them `client/set_nmlink.ps1`
(Windows) or `client/set_nmlink.sh` (Linux/macOS) from the zip and [PLAYERS.md](PLAYERS.md). The script finds their
N!tmod key files itself:

| player's file | where it usually is |
|---|---|
| N!tmod key | `Documents\ETLegacy\nitmod\nkey.dat`, or `nitmod\nkey.dat` in the old ET 2.60b install folder |
| nitmod_custom key | `Documents\ETLegacy\nitmod_custom\nckey.dat` (same places) |

It makes one line, `setu nm_link "..."`. Tell players to use the one-time mode,
`set_nmlink.ps1 -Once -Server <your server's address>` (or `sh set_nmlink.sh --once --server ...`), and then type
`/exec nmlink.cfg` in the game console: the line goes only to your server and is gone when they quit the game. Without
`-Once` the line goes into their `autoexec.cfg` and every server they join sees it (see
[PLAYERS.md](PLAYERS.md#is-it-safe)). The key files never leave the player's PC; the server only sees a hash of the
N!tmod ID. On their next join they get the message `your N!tmod XP has been carried over`. A linked player who still
sends the line is told `you are linked and no longer need nm_link` on every join until they remove it.

If the player's IP differs from the one N!tmod last saw for that account, the link waits for you:
`nml_pending` lists waiting links, `nml_approve #<number>` approves one. Everyday admin work is in [ADMIN.md](ADMIN.md).

## 10. What happens to bans, mutes and levels

| N!tmod had | on the eGmod server |
|---|---|
| a running **ban** on the account | when the player links: moved into WolfAdmin, player refused; `!unban` lifts it |
| a running ban on an **IP** | anyone connecting from that IP is refused by nitmod_link; `nml_lift <ip>` lifts it |
| a running **mute** | when the player links: moved into WolfAdmin (chat and voice); `!unmute` lifts it |
| an **admin level** | only with `nml_levels` set: the WolfAdmin level is raised to the mapped level, once; when the link was approved only by the player's IP, after you confirm it with `nml_approvelevel <cl_guid>` |

A banned or muted player who comes back with a new etkey but still presents the same N!tmod account (`nm_link`) is
refused or muted too. More, and
the limits: [ADMIN.md](ADMIN.md#bans-mutes-and-levels).

## 11. If something is wrong

| you see | cause and fix |
|---|---|
| no `nitmod_link` or `WolfAdmin` lines at start | `lua_modules` not set, or set in a config the server doesn't run, or a typo in the paths |
| `luasql.sqlite3 is not available in this build: module idle` | the game module has no luasql: not eGmod / ET:Legacy with luasql |
| `needs db_mode 2 (etl.db on disk): module idle` | add `set db_mode 2` and `set db_uri` (section 2) |
| `note: g_xpSave is 0 ...` | add `set g_xpSave 1` |
| `nitmod_link: import: no such file ...` / nothing imported | wrong path in `nml_import`: paths are relative to `fs_homepath`, or absolute |
| WolfAdmin: `attempt to concatenate a nil value` when a player connects | the eGmod fix is missing: you used an unmodified WolfAdmin. Use the zip's, or apply the fix ([INSTALL.md](INSTALL.md#doing-it-by-hand)) |
| `!setlevel` from the console does nothing | the player must be connected, use the slot number from `status`; level 5 must exist (`acl listlevels`) |
| a player's XP didn't come over | they haven't run `set_nmlink` (or typed the line only in the console, which lasts until they quit); or their link waits for approval: `nml_pending` |
| `GeoIP: Error opening database GeoIP.dat` | no `GeoIP.dat` in the eGmod folder: copy it from `legacy/` (section 4); only country flags depend on it |
| in-game menus show `MSGID_...` text | an eGmod issue with mod folders not called `legacy`, not caused by these modules: [EGMOD_MENU_TEXT.md](EGMOD_MENU_TEXT.md) |
| `nml_import` typed in the console shows a value instead of importing | that is the setting; the command is `nml_importnow` |

## 12. Update or remove

- **Update** to a newer release: stop the server, replace `luascripts/nitmod_link/nitmod_link.lua` (and WolfAdmin's
  scripts if the release notes say so). Never replace `wolfadmin.db`, the `.toml` files, `etl.db` or
  `nitmod_import.sqlite`: they hold your data and settings.
- **Remove nitmod_link:** take it out of `lua_modules`. Imported XP stays in `etl.db`, moved bans and mutes stay in
  WolfAdmin.
- **Remove WolfAdmin:** take it out of `lua_modules`.
- **Roll back:** restore the backup from section 4.

---

nitmod_link is GPL-3.0 (see `LICENSE.md`). WolfAdmin 1.2.1 is by Timo 'Timothy' Smit, GPL-3.0, from
<https://mirror.etlegacy.com/wolfadmin/>; the zip's copy has the one-line change described in section 4
(listed in `wolfadmin/CHANGES.txt`).
