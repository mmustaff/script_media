#!/usr/bin/env bash
# List component versions in a Kobuk PPA snapshot (no sudo/apt changes needed).
#
# usage: kobuk-versions.sh [-b] [-s suite] [-a arch] <snapshot> [other-snapshot]
#   <snapshot> may be: a timestamp (20261110T100000Z), a snapshot URL,
#                      a .sources/.list file containing the URL, or "live".
#   -b         list binary packages (e.g. libigdgmm-dev) instead of source components
#   -s suite   Ubuntu suite (default: resolute)
#   -a arch    architecture for -b (default: amd64)
#   Giving two snapshots prints only components whose versions differ.
set -euo pipefail

PPA=kobuk-team/intel-graphics
SUITE=resolute
ARCH=amd64
BINARY=0

while getopts "bs:a:h" opt; do
  case $opt in
    b) BINARY=1 ;;
    s) SUITE=$OPTARG ;;
    a) ARCH=$OPTARG ;;
    *) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
  esac
done
shift $((OPTIND - 1))
[ $# -ge 1 ] || { sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

base_url() {
  local in=$1 ts
  if [ "$in" = live ]; then
    echo "https://ppa.launchpadcontent.net/$PPA/ubuntu"; return
  fi
  [ -f "$in" ] && in=$(cat "$in")
  ts=$(grep -oE '[0-9]{8}T[0-9]{6}Z' <<<"$in" | head -1 || true)
  [ -n "$ts" ] || { echo "error: no snapshot timestamp found in '$1'" >&2; exit 1; }
  echo "https://snapshot.ppa.launchpadcontent.net/$PPA/ubuntu/$ts"
}

list() {
  local url=$1 idx data
  if [ "$BINARY" = 1 ]; then
    idx="$url/dists/$SUITE/main/binary-$ARCH/Packages.gz"
  else
    idx="$url/dists/$SUITE/main/source/Sources.gz"
  fi
  data=$(curl -sfL "$idx" | gunzip 2>/dev/null) || { echo "error: cannot fetch $idx" >&2; exit 1; }
  echo "$data" |
    awk '/^Package:/{p=$2} /^Version:/{v=$2; u=v; sub(/^[0-9]+:/,"",u); sub(/-[^-]*$/,"",u); print p, u, v}' |
    sort -u
}

U1=$(base_url "$1")
L1=$(list "$U1")
if [ $# -eq 1 ]; then
  echo "# $U1  [suite=$SUITE$([ "$BINARY" = 1 ] && echo ", arch=$ARCH")]"
  { echo "PACKAGE UPSTREAM FULL_VERSION"; echo "$L1"; } | column -t
else
  L2=$(list "$(base_url "$2")")
  join -a1 -a2 -e '-' -o 0,1.2,2.2 <(cut -d' ' -f1,3 <<<"$L1") <(cut -d' ' -f1,3 <<<"$L2") |
    awk '$2 != $3' |
    { echo "PACKAGE $1 $2"; cat; } | column -t
fi
