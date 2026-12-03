#!/bin/bash
# --checksum with candidates found by delete_in_dir() (parent dir exists in src+dst)
R=${R:-rsync}
W=$(mktemp -d /tmp/ft-r5.XXXX); cd $W
mkdir -p src/keep src/new dst/keep
echo k > src/keep/k; cp -p src/keep/k dst/keep/k
for i in 1 2 3 4 5 6; do head -c $((50000+i)) /dev/urandom > src/new/file$i.dat; cp src/new/file$i.dat dst/keep/old-name-$i.dat; touch -d 2001-01-0$i dst/keep/old-name-$i.dat; done
ls dst/keep
$R -a --no-whole-file --checksum --delete --fuzzy-tree --info=copy1,del1 --stats src/ dst/ 2>&1 | grep -Ev "^(Number|Total|File list|sent|total|Matched|$)"
echo "rc=$?"; ls dst/keep dst/new
