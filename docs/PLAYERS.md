# For players: bringing your N!tmod XP to the eGmod server

The eGmod server cannot see your N!tmod key, so you tell it once which N!tmod account is yours.

## Windows

1. Download `client/set_nmlink.ps1`.
2. Right-click → *Run with PowerShell*, or in a terminal:
   ```
   powershell -ExecutionPolicy Bypass -File set_nmlink.ps1
   ```
3. Restart ET:Legacy and join the eGmod server.

The script looks for `nkey.dat` / `nckey.dat` in your ET:Legacy folder (`Documents\ETLegacy\<mod>\`) and in the
ET 2.60b install, and adds one line to your `autoexec.cfg`:
```
setu nm_link "<hash>[,<hash>...]"
```
Options: `-HomePath <folder>` if your ET:Legacy folder is elsewhere, `-NKey <file>` to name the key file(s) yourself,
`-NoWrite` to only print the line, `-Remove` to take the line out again.

## Linux / macOS

```
sh set_nmlink.sh                 # finds the key files itself
sh set_nmlink.sh path/to/nkey.dat
sh set_nmlink.sh --remove
```
`ETL_HOMEPATH=/path` if your ET:Legacy home is not `~/.etlegacy` (macOS: `~/Library/Application Support/etlegacy`).

## Without the script

Paste the line the script prints into the game console before joining (it lasts until you quit the game).

## What happens

- On your next join you get a chat line from the server: `your N!tmod XP has been carried over`. Your XP is there at once.
- `your N!tmod XP waits for an admin to approve the link`: you joined from a different IP than N!tmod last saw for your
  account. An admin approves it; your XP arrives the next time you join.
- `that N!tmod account is linked to another player; ask an admin`: someone already linked that account.
- With the server's level mapping on: `your N!tmod admin level has been carried over`.
- XP is carried over once. Your N!tmod XP after that stays on N!tmod.

## Is it safe?

The line holds a **SHA-1 hash** of your N!tmod GUID, not the GUID itself. Servers you visit see the hash, which cannot be used
to pose as you on N!tmod servers. The script only reads your key files; it changes nothing else but that one line.
