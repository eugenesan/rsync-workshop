#!/bin/bash
# Option-interaction matrix.   R=/path/to/rsync [BASE=/mnt/xfs] testing/option-matrix.sh
# Option-interaction matrix: every run must exit 0, produce identical trees,
# and (without a delete) leave old files byte-identical.
P=${R:-rsync}
W=$(mktemp -d ${BASE:-/tmp}/ft-c4.XXXX); cd $W
mk() { rm -rf src dst bak snap; mkdir -p src/a/new src/keep dst/z-old dst/keep
  for i in 1 2 3; do head -c 300000 /dev/urandom > dst/z-old/f$i.iso; touch -d "2020-01-0$i 00:00:00.123456789" dst/z-old/f$i.iso; done
  cp -p dst/z-old/f1.iso src/a/new/f1.iso                                   # exact
  cp dst/z-old/f2.iso src/a/new/f2-v2.iso; printf E | dd of=src/a/new/f2-v2.iso bs=1 seek=150000 conv=notrunc 2>/dev/null  # similar
  cp dst/z-old/f3.iso src/a/new/f3.iso; printf E | dd of=src/a/new/f3.iso bs=1 seek=10 conv=notrunc 2>/dev/null           # basename
  ln src/a/new/f1.iso src/keep/f1-link.iso
  echo k > src/keep/k; cp -p src/keep/k dst/keep/k
  (cd dst && find z-old -type f -exec sha256sum {} +) > old.sums; }
cmp_trees() { (cd src.orig && find . -type f) | while read f; do cmp -s "src.orig/$f" "dst/$f" || { echo BAD; break; }; done | grep -q BAD && return 1; return 0; }
t() { local name="$1"; shift; mk; rm -rf src.orig; cp -a src src.orig; [ "$SNAP" ] && cp -al dst snap
  out=$($P -a --no-whole-file --fuzzy-tree "$@" src/ dst/ 2>&1); rc=$?
  res=ok
  [ $rc = 0 ] || res="rc=$rc"
  case " $* " in *" -n "*|*--dry-run*) [ -d dst/a ] && res="$res dry-run-wrote";; *) cmp_trees || res="$res TREE-DIFF";; esac
  if [ -d dst/z-old ]; then (cd dst && sha256sum -c --quiet ../old.sums 2>/dev/null | grep -q ": FAILED$") && res="$res OLD-MODIFIED"; fi
  [ "$SNAP" ] && { (cd snap && sha256sum -c --quiet ../old.sums >/dev/null 2>&1) || res="$res SNAP-MODIFIED"; }
  [ "$WANT_RC" ] && [ $rc = "$WANT_RC" ] && res=${res/rc=$rc/ok(rc=$rc)}
  printf '%-42s %s\n' "$name" "$res"; [ "$res" = ok ] || echo "$out" | tail -5 | sed 's/^/      /'; }
t "plain"
t "--delete" --delete
t "--delete-before" --delete-before
t "--delete-delay" --delete-delay
t "--delete-after" --delete-after
t "--delete --backup --backup-dir" --delete --backup --backup-dir=$W/bak
t "--delete -H" --delete -H
t "-H" -H
t "--dry-run --delete" -n --delete -i
t "--inplace" --inplace
t "--inplace --delete" --inplace --delete
t "--fuzzy --delete-delay" --fuzzy --delete-delay
t "--partial-dir=.p" --partial-dir=.p
t "--delay-updates --delete" --delay-updates --delete
t "-x --delete" -x --delete
t "-c --delete" -c --delete
t "--size-only" --size-only
t "-I (ignore-times)" -I
WANT_RC=25 t "--max-delete=1 --delete" --max-delete=1 --delete
t "--remove-source-files"  --remove-source-files
SNAP=1 t "snapshot + --delete" --delete
SNAP=1 t "snapshot + --delete-before" --delete-before
cd /; rm -rf $W
