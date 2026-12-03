#!/bin/bash
# Run the non-GUI additional tests from docs/extensive-testing-plan.md and
# the rsync-level checks in ../qt-rsync/docs/fuzzy-tree-gui-testing.md.
#
# Usage:
#   ./test.sh [--quick] [--full] [--size-mb N] [--base DIR[:DIR...]] [--unpatched PATH]
#
# Environment:
#   R       patched rsync (default: build/rsync-3.5.2+ds1/rsync)
#   O       unpatched rsync for interop (optional)
#   BASE    one or more writable roots, colon separated (default: /tmp)
#   SIZE    fixture file size in MiB (default: 2; --full uses 8)
#
# The GUI steps in the two documents are intentionally not run here.

set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
R=${R:-$ROOT/build/rsync-3.5.2+ds1/rsync}
O=${O:-}
BASE=${BASE:-/tmp}
SIZE=${SIZE:-2}
QUICK=0
FULL=0

while [ $# -gt 0 ]; do
    case "$1" in
        --quick) QUICK=1; SIZE=2 ;;
        --full) FULL=1; SIZE=8 ;;
        --size-mb) SIZE=$2; shift ;;
        --base) BASE=$2; shift ;;
        --unpatched) O=$2; shift ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

[ -x "$R" ] || { echo "Patched rsync not found: $R" >&2; exit 1; }
export R

FAILED=0
run() {
    label=$1; shift
    echo
    echo "=== $label ==="
    if "$@"; then
        echo "PASS: $label"
    else
        echo "FAIL: $label" >&2
        FAILED=$((FAILED + 1))
    fi
}

skip() { echo "SKIP: $1"; }

# 1. Capability gate (qt-rsync §6, non-GUI part)
echo "=== capability gate ==="
if "$R" --help | grep -q -- '--fuzzy-tree'; then
    echo "PASS: patched --help advertises --fuzzy-tree"
else
    echo "FAIL: patched --help lacks --fuzzy-tree" >&2
    FAILED=$((FAILED + 1))
fi
if [ -n "$O" ] && [ -x "$O" ]; then
    if "$O" --help | grep -q -- '--fuzzy-tree'; then
        echo "FAIL: unpatched --help unexpectedly advertises --fuzzy-tree" >&2
        FAILED=$((FAILED + 1))
    else
        echo "PASS: unpatched --help has no --fuzzy-tree"
    fi
else
    skip "unpatched capability probe (set O=...)"
fi

# 2. Advisory line format, including the parenthesised result tag
W=$(mktemp -d "${TMPDIR:-/tmp}/ft-test.XXXX")
python3 -I "$ROOT/tests/make-fixtures.py" --root "$W/fixtures" --size-mb "$SIZE" dir-move >/dev/null
OUT=$("$R" -a --fuzzy-tree --info=copy1 --stats \
        "$W/fixtures/dir-move/src/" "$W/fixtures/dir-move/dst/" 2>&1)
echo
echo "=== advisory lines ==="
if grep -Eq '^found tree basis: .+ => .+ \((link|copy|delta|verify)\)$' <<<"$OUT"; then
    echo "PASS: tagged found tree basis lines"
else
    echo "FAIL: expected tagged found tree basis lines" >&2
    FAILED=$((FAILED + 1))
fi
if grep -q 'found tree basis' <<<"$OUT"; then
    grep 'found tree basis' <<<"$OUT" | head -3
fi

# 3. Fixture scenarios and flag matrix (plan §1-§3)
run "fixture scenarios" env R="$R" "$ROOT/tests/run-scenarios.sh" --size-mb "$SIZE"
run "option matrix" env R="$R" "$ROOT/tests/option-matrix.sh"

# 4. Local copies and filesystem classes (plan §2b, qt §7)
ROOTS=$(printf '%s' "$BASE" | tr ':' ' ')
run "local default across roots: $ROOTS" env R="$R" bash -c \
    "cd '$ROOT' && exec '$ROOT/tests/local-default.sh' $ROOTS"
FIRST_ROOT=${BASE%%:*}
run "write measurement on $FIRST_ROOT" env R="$R" BASE="$FIRST_ROOT" \
    "$ROOT/tests/measure-writes.sh"

# 5. Regressions of the first port (plan §4, old-file safety)
for t in "$ROOT"/tests/regressions/*.sh; do
    [ -f "$t" ] || continue
    case "$(basename "$t")" in
        nonroot-no-side-effects.sh|io-error-keeps-old.sh)
            if [ "$(id -u)" -eq 0 ] && command -v setpriv >/dev/null; then
                run "regression $(basename "$t") (unprivileged)" \
                    setpriv --reuid=65534 --regid=65534 --clear-groups env R="$R" "$t"
            else
                skip "regression $(basename "$t") (needs root + setpriv)"
            fi
            ;;
        *)
            run "regression $(basename "$t")" env R="$R" "$t"
            ;;
    esac
done

# 6. Mixed versions and daemon (plan §5; qt §6 push-to-unpatched)
if [ -n "$O" ] && [ -x "$O" ]; then
    run "unpatched peer interop" env R="$R" O="$O" "$ROOT/tests/interop.sh"
else
    skip "unpatched peer interop (set O=...)"
fi
if [ "$(id -u)" -eq 0 ]; then
    run "daemon safety" env R="$R" "$ROOT/tests/daemon.sh"
else
    skip "daemon safety (needs root)"
fi

# 7. Optional scale/perf (plan §6)
if [ "$FULL" -eq 1 ]; then
    W2=$(mktemp -d "${TMPDIR:-/tmp}/ft-scale.XXXX")
    run "scale 1000/100/10" python3 "$ROOT/tests/scale.py" "$R" "$W2" 1000 100 10
    run "perf 1000/100" python3 "$ROOT/tests/perf.py" "$R" "$W2" 1000 100
    rm -rf "$W2"
else
    skip "scale/perf (use --full)"
fi

rm -rf "$W"
echo
if [ "$FAILED" -eq 0 ]; then
    echo "ALL NON-GUI TESTS PASSED"
else
    echo "$FAILED TEST GROUP(S) FAILED" >&2
    exit 1
fi
