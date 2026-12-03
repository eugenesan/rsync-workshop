#!/bin/bash
R=${R:-rsync}; W=$(mktemp -d /tmp/ft-r3b.XXXX); cd $W
mkdir -p src/new-dir dst/old-dir
head -c 400000 /dev/urandom > dst/old-dir/report.dat; touch -d 2020-01-01 dst/old-dir/report.dat
cp dst/old-dir/report.dat src/new-dir/report.dat
printf 'EDITED' | dd of=src/new-dir/report.dat bs=1 seek=200000 conv=notrunc 2>/dev/null
S=$(sha256sum dst/old-dir/report.dat | cut -c1-16)
mkdir src/locked; chmod 000 src/locked
$R -a --no-whole-file --delete --fuzzy-tree --info=copy1 src/ dst/ 2>&1 | grep -E "tree basis|IO error|denied"
[ -f dst/old-dir/report.dat ] && { [ "$(sha256sum dst/old-dir/report.dat | cut -c1-16)" = "$S" ] && echo "kept old file: OK" || echo "kept old file: *** MODIFIED ***"; } || echo "old file deleted"
chmod 755 src/locked
