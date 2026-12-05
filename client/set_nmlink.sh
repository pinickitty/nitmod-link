#!/bin/sh
# Lets an eGmod server find your N!tmod XP (Linux / macOS).
# Writes   setu nm_link "<hash>"   to your ET:Legacy autoexec.cfg. The hash is
# SHA-1 of your N!tmod GUID; the GUID itself is never sent.
# --once: writes it to etmain/nmlink.cfg instead, which you run with /exec nmlink.cfg
#   just before joining the eGmod server; it is gone when you quit the game, so other
#   servers never see it. --server host:port adds the connect to that file.
# usage: set_nmlink.sh [--once [--server host:port]] [--remove] [path/to/nkey.dat ...]
set -eu
SALT='eGmod-nitmod-link:'
if [ -d "$HOME/Library/Application Support/etlegacy" ]; then
	HOMEPATH="$HOME/Library/Application Support/etlegacy"
else
	HOMEPATH="${ETL_HOMEPATH:-$HOME/.etlegacy}"
fi
AUTOEXEC="$HOMEPATH/legacy/autoexec.cfg"
[ -f "$AUTOEXEC" ] || AUTOEXEC="$HOMEPATH/etmain/autoexec.cfg"
ONCECFG="$HOMEPATH/etmain/nmlink.cfg"     # etmain is searched whatever mod the client runs

strip_old() {
	if [ -f "$AUTOEXEC" ]; then
		grep -v '^[[:space:]]*setu[[:space:]]\{1,\}nm_link\b' "$AUTOEXEC" > "$AUTOEXEC.tmp" || true
		mv "$AUTOEXEC.tmp" "$AUTOEXEC"
	fi
}

ONCE=0
SERVER=""
while [ $# -gt 0 ]; do
	case "$1" in
	--remove)
		strip_old
		rm -f "$ONCECFG"
		echo "Removed nm_link from $AUTOEXEC (and $ONCECFG)"
		exit 0 ;;
	--once) ONCE=1; shift ;;
	--server)
		SERVER="${2:-}"
		# only host:port characters: the address goes into a cfg file
		case "$SERVER" in
			'' | *[!][A-Za-z0-9.:-]*) echo "bad --server address"; exit 1 ;;   # host:port characters only
		esac
		[ "${#SERVER}" -le 80 ] || { echo "bad --server address"; exit 1; }
		shift 2 ;;
	*) break ;;
	esac
done
[ -z "$SERVER" ] || [ "$ONCE" = 1 ] || { echo "--server only goes with --once"; exit 1; }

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
	echo "found  $f  (GUID ends in $(printf '%s' "$guid" | cut -c29-32))"
done
[ -n "$HASHES" ] || { echo "No valid nkey.dat found; pass its path."; exit 1; }

CMD="setu nm_link \"$HASHES\""
echo
echo "Console command:  /$CMD"
strip_old
if [ "$ONCE" = 1 ]; then
	mkdir -p "$(dirname "$ONCECFG")"
	{
		echo "// set_nmlink: your N!tmod link hash, sent until you quit the game"
		echo "$CMD"
		[ -z "$SERVER" ] || echo "connect $SERVER"
	} > "$ONCECFG"
	echo "Written to $ONCECFG (nothing in autoexec.cfg)."
	if [ -n "$SERVER" ]; then
		echo "In ET:Legacy, open the console and type:  /exec nmlink.cfg   (it joins $SERVER)"
	else
		echo "In ET:Legacy, open the console, type  /exec nmlink.cfg  and then join the eGmod server."
	fi
	echo "Once the server says your XP has been carried over you don't need it again."
	exit 0
fi
mkdir -p "$(dirname "$AUTOEXEC")"
printf '%s\n' "$CMD" >> "$AUTOEXEC"
echo "Written to $AUTOEXEC - restart ET:Legacy, then join the eGmod server."
echo "Once the server says your XP has been carried over, run this again with --remove: every server you join sees the line."
