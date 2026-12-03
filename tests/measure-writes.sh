#!/bin/bash
# 4 KiB blocks written for a renamed+edited file and a same-name edit.
#   R=/path/to/rsync [BASE=/mnt/reflink-fs] testing/measure-writes.sh
# Bytes written for each case, on the filesystem holding $BASE.
R=${R:-rsync}
BASE=${BASE:-/tmp}; W=$(mktemp -d $BASE/ft-c1.XXXX); cd $W
mk() { rm -rf src dst; mkdir -p src/new dst/old
  head -c 50000000 /dev/urandom > dst/old/linux-distro-1.0.iso; touch -d 2020-01-01 dst/old/linux-distro-1.0.iso
  cp dst/old/linux-distro-1.0.iso src/new/linux-distro-latest.iso
  printf 'PATCHED-BYTES' | dd of=src/new/linux-distro-latest.iso bs=1 seek=25000000 conv=notrunc 2>/dev/null; }
run() { $R -a --no-whole-file --fuzzy-tree --info=copy1 --stats "$@" src/ dst/ | grep -E "tree basis|Literal|touched" | sed 's/^/   /'
  cmp -s src/new/linux-distro-latest.iso dst/new/linux-distro-latest.iso && echo "   content OK" || echo "   CONTENT WRONG"; }
echo "1) renamed+edited 50 MB file, no --delete"; mk; run
echo "2) same, --delete"; mk; run --delete
echo "3) same name edited in place (case b)"; rm -rf src dst; mkdir src dst
   head -c 50000000 /dev/urandom > dst/f.iso; touch -d 2020-01-01 dst/f.iso; cp dst/f.iso src/f.iso; printf X | dd of=src/f.iso bs=1 seek=100 conv=notrunc 2>/dev/null
   $R -a --no-whole-file --fuzzy-tree --stats src/ dst/ | grep -E "Literal|touched" | sed 's/^/   /'; cmp src/f.iso dst/f.iso && echo "   content OK"
   echo "   without --fuzzy-tree:"
   rm dst/f.iso; cp src/f.iso dst/f.iso; touch -d 2020-01-01 dst/f.iso; printf Y | dd of=src/f.iso bs=1 seek=100 conv=notrunc 2>/dev/null
   $R -a --no-whole-file --stats src/ dst/ | grep -E "touched" | sed 's/^/   /'
cd /; rm -rf $W
