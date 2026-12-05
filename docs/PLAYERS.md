# For players: bringing your N!tmod XP to the eGmod server

The eGmod server cannot see your N!tmod key, so you tell it once which N!tmod account is yours. The helper script
reads your key and gives you one line to send, `setu nm_link "<hash>"`. You need to send it only until the server
says your XP has been carried over; after that the server knows you by your ET:Legacy GUID.

There are two ways to send it:
- **One-time (recommended):** `-Once` / `--once` writes the line to `etmain/nmlink.cfg`. In the game console you type
  `/exec nmlink.cfg` just before you join the eGmod server. It lasts until you quit the game, so other servers you
  join later never see it. `-Server host:port` / `--server host:port` makes that file join the server for you.
- **autoexec.cfg:** without `-Once`, the line goes into your `autoexec.cfg` and is sent to **every** server you join
  until you remove it (see [Is it safe?](#is-it-safe)).

## Windows

1. Download `client/set_nmlink.ps1`.
2. In a terminal, in the folder where you saved it:
   ```
   powershell -ExecutionPolicy Bypass -File set_nmlink.ps1 -Once -Server <eGmod server address>
   ```
3. Start ET:Legacy, open the console and type `/exec nmlink.cfg`: it sends the line and joins the server.

Without `-Once` (or with *Run with PowerShell*), the script writes the line to `autoexec.cfg` instead; restart
ET:Legacy and join the eGmod server, and run it with `-Remove` once your XP is carried over.

The script looks for `nkey.dat` / `nckey.dat` in your ET:Legacy folder (`Documents\ETLegacy\<mod>\`) and in the
ET 2.60b install, and writes this line to `etmain
mlink.cfg` (`-Once`) or to your `autoexec.cfg`:
```
setu nm_link "<hash>[,<hash>...]"
```
Options: `-HomePath <folder>` if your ET:Legacy folder is elsewhere, `-NKey <file>` to name the key file(s) yourself,
`-NoWrite` to only print the line, `-Remove` to take the line out of `autoexec.cfg` and delete `nmlink.cfg`.
It shows only the last 4 characters of each GUID it finds.

## Linux / macOS

```
sh set_nmlink.sh --once --server <eGmod server address>   # then /exec nmlink.cfg in the game
sh set_nmlink.sh                 # autoexec.cfg instead; finds the key files itself
sh set_nmlink.sh path/to/nkey.dat
sh set_nmlink.sh --remove        # takes the line out of autoexec.cfg and deletes nmlink.cfg
```
`ETL_HOMEPATH=/path` if your ET:Legacy home is not `~/.etlegacy` (macOS: `~/Library/Application Support/etlegacy`).

## Without the script

Paste the line the script prints into the game console before joining (it lasts until you quit the game).
It must start with `setu`, not `set`: `setu` puts `nm_link` into your userinfo, which is what the server reads.
A plain `set nm_link ...` only sets it on your PC and never reaches the server.

## What happens

- On your next join you get a chat line from the server: `your N!tmod XP has been carried over`. Your XP is there at once.
- `your N!tmod XP waits for an admin to approve the link`: you joined from a different IP than N!tmod last saw for your
  account. An admin approves it; your XP arrives the next time you join. Joining once from the IP you used on N!tmod
  approves it too.
- `that N!tmod account is linked to another player; ask an admin`: someone already linked that account.
- `that N!tmod account has a claim waiting for an admin; ask an admin`: someone else claimed it first and an admin has
  not decided yet. Join from the IP you used on N!tmod and your claim replaces theirs; after a week (the server's
  `nml_pendingDays`) any new claim of yours does.
- With the server's level mapping on: `your N!tmod admin level has been carried over`, or
  `your N!tmod admin level waits for an admin` when the link was approved by your IP alone; an admin then confirms it.
- XP is carried over once. Your N!tmod XP after that stays on N!tmod.
- `you are linked and no longer need nm_link`: your link is done and you still send the line. Run the script with
  `-Remove` / `--remove` (or just stop running `/exec nmlink.cfg`).

## Is it safe?

The line holds a **SHA-1 hash** of your N!tmod GUID, not the GUID itself, and the script only reads your key files; it
changes nothing else but that one line (or the one file `nmlink.cfg`). But every server you join while you send it sees
the hash, not only the eGmod server; from `autoexec.cfg` that is every server, every time. N!tmod makes its GUIDs from the clock of your PC, so there are few enough of them that
someone with a fast graphics card can work the GUID back out of the hash in minutes, and with the GUID pose as you on
N!tmod servers (where it is your only login). N!tmod servers already see your GUID itself whenever you play there.

So: use the one-time mode (`-Once` / `--once`) and send the line only to the eGmod server. If it is in your
`autoexec.cfg`, take it out once the server says `your N!tmod XP has been carried over` (`set_nmlink.ps1 -Remove` or
`sh set_nmlink.sh --remove`); the server reminds you while you still send it. The eGmod server keeps your link
without it.
