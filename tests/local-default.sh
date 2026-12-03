#!/bin/bash
# Local copy with neither -W nor --no-whole-file, per destination filesystem:
# a renamed+edited file and a same-name edit; then a moved directory whose
# files have whole-second mtimes (not "identical" without -c), with --delete,
# which is verified and linked even without reflinks.  Usage:
#   R=/path/to/rsync testing/local-default.sh /tmp /mnt/xfs /mnt/nfs ...
R=${R:-rsync}
for base in "$@"; do
  W=$(mktemp -d "$base/ft-ld.XXXX"); cd "$W"
  mkdir -p src/new dst/old
  head -c 20000000 /dev/urandom > dst/old/linux-distro-1.0.iso
  cp dst/old/linux-distro-1.0.iso src/new/linux-distro-latest.iso
  printf PATCH | dd of=src/new/linux-distro-latest.iso bs=1 seek=10000000 conv=notrunc 2>/dev/null
  head -c 20000000 /dev/urandom > dst/same.img; touch -d 2020-01-01 dst/same.img
  cp dst/same.img src/same.img; printf PATCH | dd of=src/same.img bs=1 seek=100 conv=notrunc 2>/dev/null
  fs=$(df -T "$base" | awk 'NR==2 {print $2}')
  for opt in "" "-W" "--no-whole-file"; do
    rm -rf run && cp -a . /tmp/ld-copy 2>/dev/null; rm -rf dstw && cp -a dst dstw
    out=$($R -a --fuzzy-tree -v $opt --stats --debug=fuzzy1 src/ dstw/ 2>&1)
    printf '%-6s %-16s %-55s %s | %s\n' "$fs" "${opt:-(default)}" \
      "$(grep -E 'reflinks|found tree basis|without an identical' <<<"$out" | sed 's/^fuzzy-tree: //' | tr '\n' ';' | cut -c1-55)" \
      "$(sed -n 's/^Literal data: //p' <<<"$out")" "blocks $(sed -n 's/^Number of 4 KiB logical blocks touched: //p' <<<"$out")"
    cmp -s src/new/linux-distro-latest.iso dstw/new/linux-distro-latest.iso && cmp -s src/same.img dstw/same.img || echo "   CONTENT WRONG"
  done
  rm -rf src dst dstw && mkdir -p src/photos-2026 dst/photos-old
  for i in 1 2 3; do head -c 10000000 /dev/urandom > dst/photos-old/IMG_000$i.RAW; done
  mv dst/photos-old/IMG_0003.RAW dst/photos-old/renamed.RAW
  cp dst/photos-old/IMG_0001.RAW dst/photos-old/IMG_0002.RAW src/photos-2026/
  cp dst/photos-old/renamed.RAW src/photos-2026/IMG_0003.RAW
  touch -d '2026-01-01 12:00:00' src/photos-2026/* dst/photos-old/*
  for opt in "" "--no-whole-file"; do
    rm -rf dstw && cp -a dst dstw
    out=$($R -a --fuzzy-tree --delete $opt --stats --info=copy src/ dstw/ 2>&1)
    printf '%-6s %-16s %-55s %s | %s\n' "$fs" "${opt:-(default)} -d" \
      "$(grep -c '^verified tree basis.*(link)' <<<"$out") of 3 verified and linked" \
      "$(sed -n 's/^Literal data: //p' <<<"$out")" "blocks $(sed -n 's/^Number of 4 KiB logical blocks touched: //p' <<<"$out")"
    for f in src/photos-2026/*; do cmp -s "$f" "dstw/${f#src/}" || echo "   CONTENT WRONG: $f"; done
  done
  cd /; rm -rf "$W" /tmp/ld-copy
done
