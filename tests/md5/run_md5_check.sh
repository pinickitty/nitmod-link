#!/bin/bash
# Compares nitmod_link.py's cl_guid with ET:Legacy's own md5.c on generated etkey files.
# usage: tests/md5/run_md5_check.sh <etlegacy source dir>
set -e
ETL=${1:?usage: run_md5_check.sh <etlegacy source dir>}
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
W=$(mktemp -d)
cp "$HERE/harness.c" "$HERE/q_shared.h" "$HERE/qcommon.h" "$W/"
cp "$ETL/src/qcommon/md5.c" "$W/md5_etl.c"
gcc -w -I"$W" -o "$W/harness" "$W/harness.c" "$W/md5_etl.c"
fail=0
for key in 0000001002202001010123456789 0000001002202612031427551234 000000100219990101ABCDEFGHIJ; do
  printf '%s' "$key" > "$W/etkey"
  c=$("$W/harness" "$W/etkey")
  p=$(python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import nitmod_link as n; print(n.cl_guid_from_etkey(open(sys.argv[2], 'rb').read()))" "$ROOT" "$W/etkey")
  echo "$key  etl=$c  python=$p"
  [ "$c" = "$p" ] || fail=1
done
rm -r "$W"
[ $fail = 0 ] && echo "MD5 CHECK OK" || { echo "MD5 CHECK FAILED"; exit 1; }
