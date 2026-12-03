#!/bin/sh
# Lets an eGmod server find your N!tmod XP (Linux / macOS).
# Writes   setu nm_link "<hash>"   to your ET:Legacy autoexec.cfg. The hash is
# SHA-1 of your N!tmod GUID; the GUID itself is never sent.
# usage: set_nmlink.sh [--remove] [path/to/nkey.dat ...]
set -eu
SALT='eGmod-nitmod-link:'
if [ -d "$HOME/Library/Application Support/etlegacy" ]; then
	HOMEPATH="$HOME/Library/Application Support/etlegacy"
else
	HOMEPATH="${ETL_HOMEPATH:-$HOME/.etlegacy}"
fi
AUTOEXEC="$HOMEPATH/legacy/autoexec.cfg"
[ -f "$AUTOEXEC" ] || AUTOEXEC="$HOMEPATH/etmain/autoexec.cfg"

strip_old() {
	if [ -f "$AUTOEXEC" ]; then
		grep -v '^[[:space:]]*setu[[:space:]]\{1,\}nm_link\b' "$AUTOEXEC" > "$AUTOEXEC.tmp" || true
		mv "$AUTOEXEC.tmp" "$AUTOEXEC"
	fi
}

if [ "${1:-}" = "--remove" ]; then
	strip_old
	echo "Removed nm_link from $AUTOEXEC"
	exit 0
fi

if [ $# -eq 0 ]; then
	set -- "$HOMEPATH"/*/nkey.dat "$HOMEPATH"/*/nckey.dat    # N!tmod 2.3.x / nitmod_custom
fi

if command -v sha1sum >/dev/null 2>&1; then SHA1=sha1sum; else SHA1="shasum -a 1"; fi
HASHES=""
for f in "$@"; do
	[ -f "$f" ] || continue
	# older clients wrote base64, a NUL, then leftover bytes: N!tmod reads up to the NUL
	guid=$(tr '\000' '\n' < "$f" | head -n 1 | tr -d ' \r' | base64 -d 2>/dev/null | tr '\000' '\n' | head -n 1) || guid=""
	sum=$(printf '%s' "$guid" | od -An -tu1 | tr -s ' ' '\n' | awk 'NF{s+=$1} END{print s+0}')
	if ! printf '%s' "$guid" | grep -Eq '^[0-9A-Za-z]{32}$' || [ $((sum % 100)) -ne 0 ]; then
		echo "skipped $f (not a valid N!tmod key)"
		continue
	fi
	h=$(printf '%s%s' "$SALT" "$guid" | $SHA1 | cut -c1-40 | tr 'a-f' 'A-F')
	case ",$HASHES," in *",$h,"*) continue ;; esac
	HASHES="${HASHES:+$HASHES,}$h"
	echo "found  $f  (GUID ends in $(printf '%s' "$guid" | cut -c25-32))"
done
[ -n "$HASHES" ] || { echo "No valid nkey.dat found; pass its path."; exit 1; }

CMD="setu nm_link \"$HASHES\""
echo
echo "Console command:  /$CMD"
mkdir -p "$(dirname "$AUTOEXEC")"
strip_old
printf '%s\n' "$CMD" >> "$AUTOEXEC"
echo "Written to $AUTOEXEC - restart ET:Legacy, then join the eGmod server."
