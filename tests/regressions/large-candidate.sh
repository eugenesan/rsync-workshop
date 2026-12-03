#!/bin/bash
# >4 GiB candidate in an extraneous directory (delete_dir_contents path) vs. in an existing directory
R=${R:-rsync}
W=$(mktemp -d /tmp/ft-r6.XXXX); cd $W
mkdir -p src/new dst/old src/keep dst/keep
truncate -s 5G src/new/disk.img; printf 'hdr' | dd of=src/new/disk.img conv=notrunc 2>/dev/null; touch -d 2022-02-02 src/new/disk.img
cp --sparse=always -p src/new/disk.img dst/old/disk.img
echo "1) candidate under extraneous dir old/ (dry-run):"
$R -a -n --fuzzy-tree --info=copy1 src/ dst/ | grep "tree basis" || echo "   no basis found"
rm -rf dst/old; mkdir -p dst/old; truncate -s 3G src/new/disk.img; touch -d 2022-02-02 src/new/disk.img
cp --sparse=always -p src/new/disk.img dst/old/disk.img
echo "2) same with a 3 GiB file:"
$R -a -n --fuzzy-tree --info=copy1 src/ dst/ | grep "tree basis" || echo "   no basis found"
