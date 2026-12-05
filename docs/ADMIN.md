# Running nitmod_link

## How a player gets linked

A link joins one N!tmod account (`n_guid`) to one ET:Legacy identity (`cl_guid`). There are three ways:

1. **Self-service (usual).** The player ran `set_nmlink` (see [PLAYERS.md](PLAYERS.md)), so their userinfo carries
   `nm_link`: one or more SHA-1 hashes of their N!tmod GUIDs. On the next connect the module finds the account with that
   hash and links it: at once if the player's IP equals N!tmod's last IP for that account (`nml_autoApprove ip`),
   otherwise as **pending** until an admin approves. A pending claim from the same `cl_guid` that later connects from
   the account's IP is approved then. Once the link is applied, a player who still sends `nm_link` is told on each join
   that they no longer need it (the hash is not a strong secret, see `docs/METHODOLOGY.md`, nkey).
2. **Harvest.** Players who play on a N!tmod server with an ET:Legacy client send both GUIDs to that server.
   `nitmod_link.py harvest` reads them over rcon and stores approved links. No player action needed.
3. **By hand.** `nml_link <#number|n_guid> <cl_guid>` (rcon) or `nitmod_link.py link`.

Rules
- Each `n_guid` can be linked to one `cl_guid` only. A second claim is refused and logged ("already linked by").
- A **pending** claim does not lock the account (2.1): a later claim from another `cl_guid` that auto-approves (its IP is
  N!tmod's last IP for the account) replaces it, and once the pending claim is older than `nml_pendingDays` (default 7,
  0 = never) any later claim replaces it. Until then later claims are refused and logged ("already claimed by"), and an
  admin decides. Harvest and manual links replace a pending claim too. An approved, applied or rejected link is only
  changed by an admin (`nml_reject`, then `nml_link`).
- Accounts are shown as `#<number>` (the account's row number in the bridge) in the log and in console replies, never by
  their `n_guid`, which is the player's login on N!tmod servers (2.1). Every command accepts `#number` or the `n_guid`.
- One `cl_guid` may hold several `n_guid`s (e.g. `nitmod/nkey.dat` and `nitmod_custom/nckey.dat`); it gets the best XP per
  skill over all of them, and the highest mapped level.
- Everything happens on the player's **first connect of a session** (not on map changes): ET:Legacy runs the Lua
  `et_ClientConnect` hook before it loads saved XP, so the XP is there at once. An approved link is applied on the player's
  next connect.
- XP is written **once** per link (status `applied`). Later N!tmod XP is not added again.

## Bans, mutes and levels

- A running N!tmod **ban** of a linked account is written into WolfAdmin's `ban` table for that `cl_guid`, and the player is
  refused on that connect. From then on WolfAdmin enforces it; `!unban` (WolfAdmin) lifts it. Permanent N!tmod bans become
  WolfAdmin bans that expire at the end of 32-bit time (2038), as WolfAdmin has no permanent ban.
- Any player whose IP has a running N!tmod ban of another account, or of no account (a pure IP ban), is refused by
  nitmod_link itself (`nml_ipBans 1`), linked or not; so is a player who is **not linked** and whose `nm_link` is a banned
  account. Nothing is written into WolfAdmin then: the ban stays `active` in the bridge and refuses every connect until it
  expires or `nml_lift <ip|n_guid>` lifts it.
- Anyone presenting a banned account's `nm_link` from a **different** `cl_guid` is refused (ban evasion with a new etkey).
  Limits: a new etkey that sends **no** `nm_link` presents no N!tmod account, so nothing links it to the ban. While the ban
  is still `active` in the bridge, its IP (if it has one, `nml_ipBans 1`) still refuses that player; once the ban has moved
  to WolfAdmin, the module no longer checks its IP, and WolfAdmin bans by `cl_guid` only.
- **Mutes** of a linked account are written into WolfAdmin's `mute` table (chat and voice) with the same expiry;
  `!unmute` lifts them.
- A player presenting a muted account's `nm_link` from a **different** `cl_guid` (mute evasion with a new etkey) gets the
  mute too: it is copied into WolfAdmin for their `cl_guid`, once while WolfAdmin holds a running mute for them; the
  account's own player still gets it as well (2.0.3). A player who is not linked and sends no muted account's `nm_link`
  is not muted: mutes are never applied by IP.
- **Levels** (only with `nml_levels`, e.g. `"1:1,2:2,3:3,4:4,5:5"`): when a link is applied, the player's WolfAdmin level is
  raised to the mapped level, if that level exists in WolfAdmin. It never lowers a level and is done once per link.
  A link an admin made or approved (`nml_approve`, `nml_link`, harvest, `nitmod_link.py link`) gives the level at once.
  A link **approved automatically** by the IP check (or `nml_autoApprove always`) gives the XP at once, but its level
  **waits for an admin** (2.1): `nml_pending` lists it, `nml_approvelevel <cl_guid>` gives it on the player's next
  connect, `nml_rejectlevel <cl_guid>` refuses it. A shared or reused IP is enough for the XP, not for admin rights.
  `set nml_autoLevels 1` gives such levels at once, as 2.0 did.
  Turning `nml_levels` on later does not touch links already applied. To apply it to one of them, set that link's status
  back to `approved` in the bridge (`guid_link`); the next connect then applies the level, and the XP again, which is
  harmless with `nml_merge max` (the default) but adds the XP a second time with `add`.
- Imported bans and mutes are issued by WolfAdmin's console player (id 1); the reason reads `N!tmod: <reason> (by <issuer>)`.
- A banned player's XP waits (link stays approved) and is applied on the first connect that is not refused.

## Server console (rcon)

```
nml_status                      version, paths, counts, imported files
nml_pending                     links waiting for approval (#number -> cl_guid, N!tmod name and last IP)
                                and WolfAdmin levels waiting for approval (cl_guid -> level)
nml_approve <account>           approve; the XP (and level) is written on the player's next connect
nml_reject  <account>           reject (the account can then be linked again with nml_link)
nml_link <account> <cl_guid>    manual link, approved
nml_approvelevel <cl_guid>      give a waiting level on the player's next connect
nml_rejectlevel  <cl_guid>      refuse a waiting level
nml_banlist                     N!tmod bans and mutes still running: in the bridge or moved to WolfAdmin
nml_lift <account|ip>           lift them in the bridge; for copies already in WolfAdmin also use !unban / !unmute
nml_importnow                   import nml_import files not imported yet (bridge backed up first)
nml_importnow force             import all nml_import files again (bridge backed up first)
nml_importnow dry [force]       show what an import would read; writes nothing
```
`<account>` is the `#number` that `nml_pending`, `nml_banlist` and the log show, or the `n_guid`.
With rcon: `/rcon nml_pending` from a client, or the server console directly. Replies to rcon go only to the rcon
client, not to the server's console log; typed in the server console they are in its output.

## Everyday workflows

**A player says their XP did not come over.**
1. `nml_pending`: is their link pending (IP did not match)? Check it is really them, then `nml_approve #<number>` and ask them to reconnect.
2. No link at all: they have not run `set_nmlink`, or their N!tmod account is not in the imported databases.
   `nitmod_link.py guid --nkey nkey.dat` on their file shows their `n_guid`; `nitmod_link.py show <n_guid> --bridge ...` shows what the bridge has.
3. "linked to another player": someone else linked that account first. Check, `nml_reject #<number>`, then `nml_link #<number> <cl_guid>`.
   "has a claim waiting": someone else's claim waits. Reject it, or let the player connect from their N!tmod IP, which replaces it.

**A player says their admin level did not come over.** `nml_pending` lists levels that wait because the link was
approved by IP; check it is really them, then `nml_approvelevel <cl_guid>` and ask them to reconnect.

**A N!tmod server keeps running and gets new players.** Import a fresh copy under a new file name and add it to
`nml_import` (files already imported are skipped), or run `nml_importnow force` on the same path. Re-importing only raises XP
that has not been carried over yet; lifted bans stay lifted.

**Unban someone.** If `nml_banlist` shows the ban as `transferred -> <cl_guid>`, use WolfAdmin's `!unban` (and `nml_lift #<number>`
so the module stops refusing others holding that nkey). If it shows `active`, `nml_lift <#number|ip>` is enough.

**Unmute someone.** Use WolfAdmin's `!unmute` (and `nml_lift #<number>`). WolfAdmin keeps the mute of a connected player in
memory: if you end the mute in `wolfadmin.db` by hand instead, the player stays muted until they reconnect. For a mute
copied to a new etkey, `!unmute` alone is undone on that player's next connect while the N!tmod mute still runs in the
bridge: also use `nml_lift #<number>`.

## The Python tool (`nitmod_link.py`)

Python 3.8+, standard library only. It works on the same bridge file as the module and is optional.

`build` and `apply` are **dry runs** unless you add `--write` (2.1): they run on temporary copies and print what would
change. With `--write` the tool
- refuses while the game server runs: it asks every `--server HOST:PORT` you give (required with `--write`; repeat it for
  more servers) with `getstatus`, and on Linux and Windows also refuses while another process has one of the files open
  (a running ET:Legacy keeps `etl.db` open). On Linux it can only look into processes of your own user (or all as root);
  it says when some could not be checked;
- copies each file it changes to `<file>.bak-<YYYYmmdd-HHMMSS>` next to it first (SQLite's backup API);
- makes all its changes in one transaction (`apply`: the bridge and `etl.db` together), so an error leaves both as they were;
- changes nothing on a second run with the same input.

```
python3 nitmod_link.py guid --etkey etkey --nkey nkey.dat [--nkey nckey.dat]
    cl_guid, n_guid and nm_link hash from a player's own files

python3 nitmod_link.py build --bridge <mod>/nitmod_import.sqlite [--tag name] NITMOD_DB.sqlite [...]
        [--write --server host:port]
    load N!tmod databases (opened read only) into the bridge: users, XP, levels, running bans and mutes.
    Safe to repeat: XP is merged as the maximum per skill, links stay; a second run changes nothing.

RCON=secret python3 nitmod_link.py harvest --bridge ... --server host:port --password-env RCON [--tag name]
        [--interval 120] [--once] [--dry-run]
    on a running N!tmod server: rcon status + dumpuser, stores n_guid/nc_guid + cl_guid pairs as approved links.
    --password-file reads the password from a file. Requests are spaced 1.2 s apart (firewalls often drop
    more than about one rcon packet per second). Bots and duplicate names are skipped.

python3 nitmod_link.py link    --bridge ... <n_guid> <cl_guid> [--note text]
python3 nitmod_link.py pending --bridge ...
python3 nitmod_link.py approve --bridge ... <n_guid>
python3 nitmod_link.py reject  --bridge ... <n_guid>
python3 nitmod_link.py approve-level --bridge ... <cl_guid>
python3 nitmod_link.py reject-level  --bridge ... <cl_guid>
python3 nitmod_link.py show    --bridge ... <cl_guid or n_guid> [--etl-db <mod>/etl.db]

python3 nitmod_link.py apply --bridge ... --etl-db ... [--merge max|add|replace|skip] [--write --server host:port]
    bulk XP write without the game; only with the server stopped, because a running server overwrites
    xpsave rows of online players at map end. Levels are not given here: the module gives them on connect,
    and only for links whose XP it applies itself. (2.0's --server-stopped is ignored: use --write.)
```

## Files the module keeps

| file | what |
|---|---|
| `legacy_eg/nitmod_import.sqlite` (bridge) | `nitmod_users` (imported accounts, XP, level, last IP, link hash), `guid_link` (links, their status and how they were made: `userinfo:ip` / `userinfo:always` = approved automatically), `nitmod_bans` (bans/mutes and whether they were moved to WolfAdmin or lifted), `import_log`, `level_grant` (levels waiting for or given after an admin's approval) |
| `legacy_eg/nitmod_import.sqlite.bak-<time>` | copies of the bridge, made before an import changed it; delete old ones when you no longer need them |
| `legacy_eg/etl.db` | ET:Legacy's own; the module writes `xpsave_users` rows |
| `legacy_eg/wolfadmin.db` | WolfAdmin's own; the module adds `player`, `ban`, `mute` rows and raises `level_id` |

Log lines start with `nitmod_link:` in the server log (`G_LogPrint`), e.g.
```
nitmod_link: <cl_guid> claims N!tmod account #12 (approved)
nitmod_link: <cl_guid> claims N!tmod account #14 (approved), replaces the waiting claim of <other cl_guid>
nitmod_link: <cl_guid> gets N!tmod XP 140,90,50,20,140,90,140 (merge max)
nitmod_link: <cl_guid> WolfAdmin level 3 waits for an admin (link approved by IP): nml_approvelevel <cl_guid>
nitmod_link: <cl_guid>: N!tmod ban of account #12 moved to WolfAdmin
nitmod_link: <cl_guid> refused: N!tmod ban (account -, ip 198.51.100.77)
```
