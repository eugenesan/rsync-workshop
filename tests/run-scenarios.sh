#!/bin/bash
# Run every make-fixtures.py scenario with the documented flag variants and
# check the invariants automatically.
#
#   R=/path/to/rsync testing/run-scenarios.sh [--root DIR] [--size-mb N] [--whole-seconds]
#
# For each scenario and variant this prints the tree-basis kinds used,
# literal data, and 4 KiB blocks written (rsync's own --stats counter), and
# fails loudly if:
#   - any source file is not reproduced exactly in the destination;
#   - without a --delete option, any pre-existing destination file changed;
#   - a --backup copy of a deleted file differs from the original.
# Put --root on a reflink filesystem (Btrfs, XFS with reflink=1) to see the
# write savings of cloning; on ext4 delta updates write whole files.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
R=${R:-rsync}
ROOT_ARGS=("$@")
[ ${#ROOT_ARGS[@]} -gt 0 ] || ROOT_ARGS=(--size-mb 8)

FIX=$(mktemp -d "${TMPDIR:-/tmp}/ft-scenarios.XXXX")
python3 -I "$HERE/make-fixtures.py" --root "$FIX/pristine" "${ROOT_ARGS[@]}" >/dev/null || exit 1

VARIANTS=(
	""
	"--delete"
	"--delete-before"
	"--delete-after --backup --backup-dir=@BAK@"
	"--delete --backup --backup-dir=@BAK@"
	"--checksum --delete"
)

fail=0
for scen in $(cd "$FIX/pristine" && ls); do
	for v in "${VARIANTS[@]}"; do
		W="$FIX/run"; rm -rf "$W"; cp -a "$FIX/pristine/$scen" "$W"
		opts=${v//@BAK@/$W/bak}
		out=$("$R" -a --no-whole-file --fuzzy-tree --info=copy1 --stats $opts "$W/src/" "$W/dst/" 2>&1)
		rc=$?
		kinds=$(grep -o '([a-z]*)$' <<<"$out" | sort | uniq -c | awk '{printf "%s%s ", $2, $1}')
		lit=$(sed -n 's/^Literal data: //p' <<<"$out")
		blk=$(sed -n 's/^Number of 4 KiB logical blocks touched: //p' <<<"$out")
		res=ok
		[ $rc = 0 ] || res="rc=$rc"
		(cd "$W/src" && find . -type f) | while read -r f; do
			cmp -s "$W/src/$f" "$W/dst/$f" || echo "differs: $f"
		done > "$W/diffs"
		[ -s "$W/diffs" ] && res="$res CONTENT($(wc -l < "$W/diffs"))"
		# Pre-existing destination files: unchanged where they still exist,
		# and backups must hold the original bytes.
		sed -n '/^Destination files/,/^$/p' "$W/manifest.txt" | awk 'NF==3 {print $1" "$2}' |
		while read -r sum rel; do
			for f in "$W/dst/$rel" "$W/bak/$rel"; do
				[ -f "$f" ] || continue
				[ "$(sha256sum < "$f" | cut -d' ' -f1)" = "$sum" ] || echo "modified: $f"
			done
		done > "$W/mods"
		# Without a delete, a pre-existing path may also hold new data only if
		# the transfer itself writes there (never the case in these fixtures).
		[ -s "$W/mods" ] && res="$res OLD-MODIFIED($(wc -l < "$W/mods"))"
		printf '%-13s %-44s %-24s literal %-12s blocks %-8s %s\n' \
			"$scen" "${v:-(no delete)}" "${kinds:--}" "$lit" "${blk:-?}" "$res"
		if [ "$res" != ok ]; then
			fail=1
			head -3 "$W/diffs" "$W/mods" 2>/dev/null | sed 's/^/      /'
		fi
	done
done
rm -rf "$FIX"
exit $fail
