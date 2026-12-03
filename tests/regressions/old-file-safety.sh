#!/bin/bash
# Hard-link staging + in-place delta: does any other link to the old inode get rewritten?
R=${R:-rsync}
W=$(mktemp -d /tmp/ft-r2.XXXX); cd $W
setup() {
  rm -rf src dst snap bak
  mkdir -p src/new-dir dst/old-dir
  head -c 400000 /dev/urandom > dst/old-dir/report.dat
  touch -d '2020-01-01' dst/old-dir/report.dat
  cp dst/old-dir/report.dat src/new-dir/report.dat
  # edit the moved file (new mtime, a few changed bytes)
  printf 'EDITED-EDITED-EDITED' | dd of=src/new-dir/report.dat bs=1 seek=200000 conv=notrunc 2>/dev/null
  sha256sum dst/old-dir/report.dat | cut -c1-16 > orig.sum
}
check() { # $1=label $2=file that must still hold the original bytes
  if [ -f "$2" ]; then
    if [ "$(sha256sum "$2" | cut -c1-16)" = "$(cat orig.sum)" ]; then echo "  $1: OK (original bytes)";
    else echo "  $1: *** MODIFIED *** ($2 now equals new src: $(cmp -s "$2" src/new-dir/report.dat && echo yes || echo no))"; fi
  else echo "  $1: missing"; fi
}
echo "A) rsnapshot style: cp -al dst snap; rsync -a --delete --fuzzy-tree"
setup; cp -al dst snap
$R -a --no-whole-file --delete --fuzzy-tree --info=copy1 src/ dst/ | grep "tree basis"
check "snapshot copy (other hard link)" snap/old-dir/report.dat
cmp -s src/new-dir/report.dat dst/new-dir/report.dat && echo "  dst new file OK"

echo "B) --delete --backup --backup-dir"
setup
$R -a --no-whole-file --delete --backup --backup-dir=$W/bak --fuzzy-tree --info=copy1 src/ dst/ | grep "tree basis"
check "backup of deleted file" bak/old-dir/report.dat

echo "C) --delete-before --backup (suffix backup in place)"
setup
$R -a --no-whole-file --delete-before --backup --fuzzy-tree --info=copy1 src/ dst/ | grep "tree basis"
check "backup old-dir/report.dat~" dst/old-dir/report.dat~

echo "D) --delete --max-delete=0 (deletion refused, old file survives)"
setup
$R -a --no-whole-file --delete --max-delete=0 --fuzzy-tree --info=copy1 src/ dst/ 2>&1 | grep -E "tree basis|max-delete|Deletions"
check "surviving old file" dst/old-dir/report.dat

echo "E) --delete with a sender-side I/O error (deletions skipped)"
setup; mkdir -p src/unreadable; echo x > src/unreadable/f; chmod 000 src/unreadable/f
if [ "$(id -u)" = 0 ]; then echo "  (root: simulating I/O error via vanished-arg)"; EXTRA="src/does-not-exist"; else EXTRA=""; fi
$R -a --no-whole-file --delete --fuzzy-tree --info=copy1 src/ $EXTRA dst/ 2>&1 | grep -E "tree basis|IO error|skipping"
check "surviving old file" dst/old-dir/report.dat
