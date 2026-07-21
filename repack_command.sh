#!/usr/bin/bash
set -euo pipefail

BASE="$(dirname "$(readlink -f "$0")")"
WORKDIR="$BASE/rocky84-repack-from-xskyos/work-new"

umount "$WORKDIR/src-mnt" 2>/dev/null || true
rm -rf "$WORKDIR"

bash "$BASE/iso_repack_tool.sh" \
  -i "$BASE/Rocky-8.4-x86_64-dvd1.iso" \
  -o "$BASE/Rocky-8.4-x86_64-sds-auto.iso" \
  --customize "$BASE/rocky84-repack-from-xskyos/customize" \
  --custompkg "$BASE/rocky84-repack-from-xskyos/custompkg" \
  --localrepo "$BASE/rocky84-repack-from-xskyos/localrepo/Packages" \
  --from-ks "$BASE/xskyos842-rocky84-fixed.ks" \
  --workdir "$WORKDIR" \
  --keep-workdir

