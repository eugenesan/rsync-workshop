#!/bin/bash
# Run as non-root. (E) I/O error path, (F) chmod side effects without --delete.
R=${R:-rsync}
W=$(mktemp -d /tmp/ft-r3.XXXX); cd $W
setup() {
  rm -rf src dst; mkdir -p src/new-dir dst/old-dir
  head -c 400000 /dev/urandom > dst/old-dir/report.dat; touch -d 2020-01-01 dst/old-dir/report.dat
  cp dst/old-dir/report.dat src/new-dir/report.dat
  printf 'EDITED' | dd of=src/new-dir/report.dat bs=1 seek=200000 conv=notrunc 2>/dev/null
  sha256sum dst/old-dir/report.dat | cut -c1-16 > orig.sum
}
echo "E) --delete + unreadable source file (IOERR_GENERAL => deletions skipped)"
setup; echo x > src/unreadable; chmod 000 src/unreadable
$R -a --no-whole-file --delete --fuzzy-tree --info=copy1 src/ dst/ 2>&1 | grep -E "tree basis|IO error|Permission"
if [ -f dst/old-dir/report.dat ]; then
  [ "$(sha256sum dst/old-dir/report.dat | cut -c1-16)" = "$(cat orig.sum)" ] && echo "  kept old file: OK" || echo "  kept old file: *** MODIFIED ***"
else echo "  old file deleted"; fi

echo "F) no --delete: read-only extraneous file and dir"
setup; mkdir -p dst/ro-dir/sub; echo hi > dst/ro-dir/sub/f; echo z > dst/ro-file
chmod 444 dst/ro-file; chmod 555 dst/ro-dir/sub dst/ro-dir
stat -c '  before %A %n' dst/ro-file dst/ro-dir dst/ro-dir/sub
$R -a --no-whole-file --fuzzy-tree src/ dst/ 2>&1 | grep -v '^$'
stat -c '  after  %A %n' dst/ro-file dst/ro-dir dst/ro-dir/sub
echo "  same without --fuzzy-tree:"
chmod 444 dst/ro-file; chmod 555 dst/ro-dir/sub dst/ro-dir; rm -rf dst/new-dir
$R -a --no-whole-file src/ dst/
stat -c '  after  %A %n' dst/ro-file dst/ro-dir dst/ro-dir/sub
chmod -R u+w dst
