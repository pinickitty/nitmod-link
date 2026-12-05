# Testing

## Running the tests

On Linux or WSL with `bash`, `gcc` and `python3`:

```sh
tests/run_all.sh <etlegacy source dir> <wolfadmin dir>
```
- `<etlegacy source dir>`: an ET:Legacy checkout (tag `v2.86.2` was used) with `libs/` initialised
  (`git submodule update --init libs`). It provides Lua 5.4, luasql and SQLite (the sources ET:Legacy bundles) and `md5.c`.
  Nothing is built or changed inside it; everything goes to `tests/.build/`.
- `<wolfadmin dir>`: the extracted WolfAdmin 1.2.x release (the folder that holds `luascripts/` and `database/`).

The run ends with `ALL TESTS PASSED`, or stops at the first failure. Python's unit tests and the helper test run without
those two: `python3 tests/test_python.py` (also on Windows) and `python3 tests/test_helpers.py`.

All test data is **synthetic** (`tests/fixture.py`): generated GUIDs, documentation IP ranges (192.0.2.x, 198.51.100.x,
203.0.113.x), made-up names. No real player data is in the repository.

## What runs

| step | file | checks |
|---|---|---|
| Python unit tests | `tests/test_python.py` | `cl_guid` from etkey (vector from ET:Legacy's `md5.c`), standard MD5 at seed 0, `n_guid` from both `nkey.dat` formats and rejection of bad files, XP field parsing (odd and broken values), GUID rules, merge modes, rcon `status`/`dumpuser` parsing, harvest with canned replies (colour codes, bots, duplicate names, `nc_guid`, dropped reply), links (one owner, only a manual link replaces a rejected one, an approved pair replaces a pending claim). **S8:** `build` and `apply` without `--write` write nothing (the bridge is not even created); `--write` without `--server` refused; refused while a fake server answers `getstatus`; `apply --write` refused while another process holds `etl.db` open; `build --write` strips the port from IPs; a second `build --write` reports 0 new / 0 updated and leaves the rows equal to its backup; a trigger failing on the second player leaves **both** files unchanged (one transaction); `apply --write` backs up both files, a second run applies 0; `pending` lists a waiting level, `approve-level` approves it |
| player helpers | `tests/test_helpers.py` | `set_nmlink.sh` on a made-up client home writes `setu nm_link "<hash>,<hash>"` with the same hashes as `nitmod_link.py` (`nkey.dat` and `nckey.dat`), replaces an old line, keeps other lines, never prints a whole GUID, `--remove` works; the one-time mode (`--once`) writes only `etmain/nmlink.cfg` (plus `connect` with `--server`) and takes the line out of `autoexec.cfg`, a `--server` that could add commands is refused, `--remove` deletes `nmlink.cfg`, only the last 4 GUID characters are printed; on Windows the same checks run `set_nmlink.ps1`; `PLAYERS.md` says `setu`, not `set`, and explains `/exec nmlink.cfg` |
| MD5 cross-check | `tests/md5/run_md5_check.sh` | Python `cl_guid` equals ET:Legacy's own `Com_MD5FileETCompat` (compiled from the checkout) on three keys |
| Lua build | `tests/build_lua.sh` | Lua 5.4.3 + luasql.sqlite3 from ET:Legacy's bundled sources |
| module scenarios ×2 | `tests/fixture.py`, `tests/test_module.lua`, `tests/check_state.py` | the whole module against three N!tmod databases, `etl.db` and a fresh WolfAdmin database, once with stock luasql and once with eGmod-style luasql (`PHANTOM=1`); the two logs must match |
| no n_guid printed (S3) | `tests/check_logs.py` | no fixture `n_guid` (either case) in any `[log]`, `[con]` or `[sent]` line of both phases; accounts appear as `N!tmod account #<n>` |
| Python = Lua | `tests/check_schema.py` | `nitmod_link.py build --write` and the module's import give the same schema, users (incl. SHA-1 link hashes, name, IP without port, MAC, last seen) and bans |
| WolfAdmin fix | `tests/test_wolfadmin_compat.lua` | WolfAdmin's real `db/sqlite3.lua` on eGmod-style luasql: fails a new player's connect without the fix; with it, unknown players are nil, new players are added, console player found, empty lists empty |

### Module scenarios in detail

Phase 1 (first map):
- import of two databases (one N!tmod 2.3.5 style, one nitmod_custom style) and a missing path (logged, skipped, not created);
  bots and broken GUIDs skipped; an expired ban not imported;
- **Alpha**, IP matches: linked at once (method `userinfo:ip`); XP = best of both servers per skill; the WolfAdmin level 3
  from `nml_levels "3:3"` is **not** given but waits in `level_grant` (S4); `nml_approvelevel` approves it;
- **Bravo** (hash sent in lower case), IP matches: linked; XP merged `max` with existing eGmod XP, medals kept; running mute moved to WolfAdmin;
- **Charlie**, permanently banned: linked, ban moved to WolfAdmin (expires 2147483647, reason `N!tmod: aimbot (by Admin)`), refused;
- an unlinked player on a banned IP: refused, nothing written to WolfAdmin;
- another `cl_guid` presenting Charlie's banned `nm_link`: refused, not linked;
- a new etkey presenting Bravo's muted `nm_link` from another IP: let in, not linked, the mute copied to WolfAdmin for its
  `cl_guid`; connecting again adds no second copy;
- **Delta** (N!tmod level 5) from another IP: pending; `nml_approve #2` (by account number), `nml_reject <n_guid>`, then
  `nml_link` replaces the rejected link (method `console`);
- **Echo** (S6): another `cl_guid` claims it first from a wrong IP (pending); the owner then claims from Echo's IP: the
  pending claim is replaced, linked and XP applied at once;
- **Foxtrot** (S6): F1 claims from a wrong IP (pending); F2 from another wrong IP is ignored while F1's claim is fresh;
  F1's claim is aged past `nml_pendingDays` (7) and F2's next claim replaces it (still pending); F3 right after is ignored;
- SQL-injection attempts in `cl_guid`, `ip` and `nm_link`: ignored, no error;
- map change (`firstTime 0`): nothing happens;
- `nml_status`, `nml_pending` (links and levels), `nml_banlist`, `nml_importnow` (skips imported files), usage errors
  (also `#999`, a bad `cl_guid`), `nml_rejectlevel` with nothing waiting, `nml_lift <ip>`.

Phase 2 (module reloaded, first call is `et_ClientConnect` as after `lua_restart`):
- Charlie is let through by the module (WolfAdmin now owns his ban); the lifted IP is let in; Delta gets his XP and
  WolfAdmin level 4 at once (`5:4`, admin-made link); Alpha gets no XP again but now the approved level 3; the mute
  evader gets no second copy;
- F2 connects again from Foxtrot's IP: its own pending claim is approved and the XP applied;
- a third file is added to `nml_import`: `nml_importnow dry` reads it (log: "dry run, nothing written") and leaves no
  user, no `import_log` row and no backup; `nml_importnow` then imports it after backing the bridge up;
- `nml_importnow force` re-reads all files (another backup first) without bringing back the lifted ban or re-applying XP.

`check_state.py` then asserts every link and its method, XP blob, medal blob, bridge ban state, WolfAdmin player/ban/mute
row and level, the `level_grant` rows, the two bridge backups (valid, the first without the third file's account, the
second with it), and runs `integrity_check` on all three databases and `foreign_key_check` on WolfAdmin's.

## Results (2026-12-05, 2.2.0)

- `tests/run_all.sh`: all steps pass (same setup as 2.1.0), including the new helper checks and the module scenarios'
  check that linked players who still send `nm_link` are told they no longer need it (and unlinked or pending ones are not).
- `python tests/test_helpers.py` on Windows 11 runs the same helper checks against both `set_nmlink.sh` (Git Bash) and
  `set_nmlink.ps1` (Windows PowerShell 5.1); `python tests/test_python.py` passes there too.
- The helper test found that `set_nmlink.sh` accepted a `--server` value with a newline (its check was line-based);
  fixed before release.
- Not re-run for 2.2: the live tests below. Not tested live: `/exec nmlink.cfg` from `etmain` in a real client.

## Results (2026-12-05, 2.1.0)

- `tests/run_all.sh`: all steps pass (ET:Legacy `v2.86.2`, WolfAdmin 1.2.1, WSL Ubuntu 24.04, gcc, Python 3.12):
  Python unit and S8 tests, helper test, MD5 cross-check, both module scenario runs with state, log and schema checks,
  identical logs for both luasql behaviours, WolfAdmin compat.
- `python tests/test_python.py` also passes on Windows 11 (Python 3.14), where the file-in-use check uses an exclusive open.
- Not re-run for 2.1: the live tests below (test server, real client); the changed paths are covered by the scenarios.

## Results (2026-12-03)

- `tests/run_all.sh`: all steps pass (ET:Legacy `v2.86.2`, WolfAdmin 1.2.1, WSL Ubuntu 24.04, gcc, Python 3.12).
- Earlier, with copies of two live N!tmod databases (2.3.5 and nitmod_custom 1.0.2) and a real `etl.db`: same scenarios pass;
  Python and Lua bridges identical. (Those copies hold real player data and are not in the repository.)
- Player helpers (`set_nmlink.ps1`, `set_nmlink.sh`) on a fake client home: same hashes as Python, old line replaced, other
  `autoexec.cfg` lines kept, `-Remove`/`--remove` works, the old 100-byte `nkey.dat` read correctly.
- Harvest: rcon `status` + `dumpuser` against a live nitmod_custom server as a read-only dry run.

### On a test server

ET:Legacy 2.86.2 dedicated server, eGmod qagame and pk3, mod folder `legacy_eg`, `db_mode 2`, `g_xpSave 1`, real ET:Legacy
2.86.2 Windows client:
- 1.0.0: the first join exposed eGmod's luasql behaviour (fixed in 1.0.1, guard added to everything since).
- 2.0.0 with WolfAdmin 1.2.1 + `luasql_compat.lua`: both modules load in order; the one-time import ran once (snapshot
  copies of two live N!tmod databases); `nml_status` answers over rcon.
- Real join without `nm_link`: WolfAdmin added the player and alias (impossible without the fix); nitmod_link did nothing.
- Real join with `nm_link`: link by IP match, XP written (`etl.db` row correct), still correct after the player left;
  WolfAdmin counted the second visit.

### Live tests of bans, mutes and levels (2.0.2 and 2.0.3, 2026-12-03)

Same test server and client, nitmod_link 2.0.1/2.0.2 with WolfAdmin 1.2.1 + `luasql_compat.lua`, one real player whose
N!tmod account was already linked. The live N!tmod databases hold no bans, mutes or admin levels for that player, so each
test changed the server's **snapshot copy** of a N!tmod database (backup first), re-imported it, had the player reconnect,
then lifted the change and restored the snapshot from the backup.

| test | set up | result |
|---|---|---|
| ban | 1-hour ban row in the snapshot's `bans`, re-imported | 1st connect refused by nitmod_link ("You are banned (N!tmod ban carried over)", reason, expiry); bridge row `transferred` to the player's `cl_guid`; WolfAdmin `ban` row with the same expiry to the second and reason `N!tmod: <reason> (by <issuer>)`; 2nd connect refused by WolfAdmin itself |
| ban lifted | `nml_lift <n_guid>`, WolfAdmin ban set to expire now | player joins again; `nml_importnow force` did not bring the ban back |
| mute | 1-hour mute row in the snapshot's `mutes`, imported with `nml_importnow force` | player joins; "N!tmod mute ... moved to WolfAdmin" logged; WolfAdmin `mute` row type 3 (chat and voice), same expiry; player muted in game |
| mute lifted | `nml_lift <n_guid>`, WolfAdmin mute set to expire now | player still muted while connected (WolfAdmin keeps the mute in memory), unmuted after reconnecting |
| level | N!tmod level 3 in the snapshot's `users`, `nml_importnow force`, `set nml_levels "1:1,2:2,3:3,4:4,5:5"`, link set back to `approved` | "WolfAdmin level 0 -> 3 (N!tmod level map)" logged; WolfAdmin player level 3 (Admin), admin commands available in game; XP applied again with merge `max`, which never lowers a skill; link `applied` again |
| level undone | WolfAdmin level back to 0, bridge level 0, snapshot restored, `nml_levels ""` | player back to Guest after reconnecting |
| IP ban | 1-hour ban row with no N!tmod guid on the player's last IP, `nml_importnow force` | `nml_banlist` shows it `active` with no n_guid; the (linked) player is refused by nitmod_link with the carried-over ban message; logged "refused: N!tmod ban (n_guid , ip ...)"; bridge row stays `active` with no `cl_guid`; nothing written to WolfAdmin |
| IP ban lifted | `nml_lift <ip>`, snapshot restored | bridge row `lifted`; player can join at once (no WolfAdmin copy, no reconnect needed) |
| ban evasion | 1-hour ban row with the player's N!tmod guid and **no IP**, `nml_importnow force`; player connects with the main etkey, then quits, swaps in a second etkey (new `cl_guid`, unknown to the server) and connects again with `nm_link` set (`setu nm_link <hash>`) | main etkey: refused, ban moved to WolfAdmin for that `cl_guid`. Second etkey: WolfAdmin lets the unknown `cl_guid` through; nitmod_link logs "claims n_guid ..., already linked to ...: ignored" and "refused: holds the nkey of ..., banned on ..." and refuses it with the carried-over ban message; the existing link is unchanged |
| ban evasion without `nm_link` | the same second etkey connecting without `nm_link` (the setting had not survived a game restart) | let in: it presents no N!tmod account and the ban has no IP (see the limits in [ADMIN.md](ADMIN.md)); WolfAdmin added it as a new Guest |
| ban evasion undone | `nml_lift <n_guid>`, WolfAdmin ban set to expire now, snapshot restored, main etkey back | no bans running |
| IP ban, unlinked player | 1-hour ban row with no N!tmod guid on the player's last IP, `nml_importnow force`; the second etkey (no link, not in WolfAdmin) connects without `nm_link` after a game restart | refused by nitmod_link with the carried-over ban message; logged "refused: N!tmod ban (n_guid , ip ...)"; bridge row stays `active`; WolfAdmin never saw the connect (no player row added: the first refusal stops the later Lua modules) |
| IP ban, unlinked player, lifted | `nml_lift <ip>`, snapshot restored, main etkey back | bridge row `lifted`; player can join at once |
| mute, unlinked player (2.0.2) | 1-hour mute row with the player's N!tmod guid and IP, `nml_importnow force`; the second etkey connects without `nm_link`, then with it | not muted either time; with `nm_link` only "claims n_guid ..., already linked to ...: ignored" logged; bridge row stays `active`, nothing in WolfAdmin. Without `nm_link` this is expected (mutes are never applied by IP); with it, it was a gap (a ban is refused in the same case), fixed in 2.0.3 |
| mute, unlinked player, lifted | `nml_lift <n_guid>`, the second etkey's WolfAdmin player deleted, snapshot restored, main etkey back | no mutes running |
| mute, unlinked player (2.0.3) | the same mute row, `nml_importnow force`, module 2.0.3; the second etkey connects without `nm_link`, then with it | without `nm_link`: not muted (expected). With it: muted in game; logged "claims n_guid ..., already linked to ...: ignored" and "holds the nkey of ..., muted on N!tmod: mute copied to WolfAdmin"; WolfAdmin `mute` row type 3 for the new `cl_guid` with the N!tmod expiry; bridge row stays `active` (the account's own player would still get it) |
| mute, unlinked player (2.0.3), lifted | `nml_lift <n_guid>`, the second etkey's WolfAdmin player deleted with its alias and test mute, snapshot restored, main etkey back | no mutes running |
| IP mute, unlinked player (2.0.3) | 1-hour mute row with no N!tmod guid on the player's last IP, `nml_importnow force`; the second etkey connects without `nm_link` | not muted, as designed (mutes are never applied by IP); no module log line for that player; bridge row stays `active` with no `cl_guid`; nothing in WolfAdmin |
| IP mute, unlinked player, lifted | `nml_lift <ip>`, the second etkey's WolfAdmin player deleted with its alias, snapshot restored, main etkey back | no mutes running |

Found by these tests and fixed in 2.0.2: the rcon commands `nml_import` and `nml_bans` had the names of cvars, so the
engine handled them as cvars and the module never saw them (`nml_import force` set the cvar `nml_import` to `force`).
They are now `nml_importnow` and `nml_banlist`, and `test_module.lua` fails on any command named like a cvar. After the
deploy, `nml_importnow force` and `nml_banlist` worked from the server console.

### Not tested yet

- Bans, mutes and admin levels from a real N!tmod moderation history (the live tests used rows added to a snapshot copy).
- Harvest with real players online on a N!tmod server (only bots were online).
- Lua builds other than 5.4 (the import needs 5.3+).
- WolfAdmin with MySQL (`luasql_compat.lua` only wraps the SQLite driver).
