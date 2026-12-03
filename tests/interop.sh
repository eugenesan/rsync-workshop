#!/bin/bash
# Mixed-version checks over a fake remote shell.
#   R=/path/to/patched/rsync O=/path/to/unpatched/rsync testing/interop.sh
# A pull from an unpatched sender must work; a push to an unpatched receiver
# must fail with "unknown option".
FAKESH=$(mktemp /tmp/fakesh.XXXX); printf '#!/bin/sh\nshift\nexec "$@"\n' > "$FAKESH"; chmod +x "$FAKESH"
trap 'rm -f "$FAKESH"' EXIT
P=${R:-rsync}; O=${O:?set O to an unpatched rsync}
W=$(mktemp -d /tmp/ft-c2.XXXX); cd $W
mk() { rm -rf src dst; mkdir -p src/new dst/old; head -c 2000000 /dev/urandom > dst/old/f.iso; touch -d 2020-01-01 dst/old/f.iso
  cp dst/old/f.iso src/new/f2.iso; printf EDIT | dd of=src/new/f2.iso bs=1 seek=1000000 conv=notrunc 2>/dev/null
  cp -p dst/old/f.iso src/new/same.iso; }
chk() { cmp -s src/new/f2.iso dst/new/f2.iso && cmp -s src/new/same.iso dst/new/same.iso && echo "   content OK" || echo "   CONTENT WRONG"; }
echo "1) pull: patched receiver <- pristine sender"; mk
$P -a --no-whole-file --fuzzy-tree --info=copy1 --stats -e $FAKESH --rsync-path=$O fakehost:$W/src/ dst/ | grep -E "tree|Literal"; chk
echo "2) push: patched sender -> pristine receiver (expect unknown option)"; mk
$P -a --fuzzy-tree -e $FAKESH --rsync-path=$O src/ fakehost:$W/dst/ 2>&1 | head -2; echo "   rc=${PIPESTATUS[0]}"
echo "3) push: patched -> patched"; mk
$P -a --no-whole-file --fuzzy-tree --delete --info=copy1 --stats -e $FAKESH --rsync-path=$P src/ fakehost:$W/dst/ | grep -E "tree|Literal"; chk; ls dst
echo "4) pull: patched receiver <- patched sender"; mk
$P -a --no-whole-file --fuzzy-tree --info=copy1 --stats -e $FAKESH --rsync-path=$P fakehost:$W/src/ dst/ | grep -E "tree|Literal"; chk
cd /; rm -rf $W
