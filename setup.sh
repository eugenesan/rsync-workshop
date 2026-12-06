#!/bin/bash
# Check out the rsync source tree used by this workshop repository.
#
# Usage: ./setup.sh [master|3.5.2]
#
# rsync/ is not tracked by this repository.  It is cloned on first use and
# fetched/updated in place afterwards.  Set RSYNC_URL to use another remote,
# or RSYNC_FETCH=0 to skip the network fetch (useful when offline).

set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DIR="$ROOT/rsync"
URL=${RSYNC_URL:-git@github.com:eugenesan/rsync.git}
REF=${1:-master}

case "$REF" in
    master|3.5.2) ;;
    *)
        echo "Unknown ref '$REF' (expected master or 3.5.2)" >&2
        exit 2
        ;;
esac

if [ -e "$DIR" ] && [ ! -d "$DIR/.git" ]; then
    echo "error: $DIR exists but is not a git checkout" >&2
    exit 1
fi

if [ ! -d "$DIR/.git" ]; then
    echo "==> cloning $URL into $DIR"
    git clone --origin origin "$URL" "$DIR"
elif [ "${RSYNC_FETCH:-1}" = 0 ]; then
    echo "==> skipping fetch of $URL"
else
    echo "==> fetching origin in $DIR"
    git -C "$DIR" fetch --tags --prune origin
fi

current=$(git -C "$DIR" symbolic-ref --short -q HEAD || true)
dirty=$(git -C "$DIR" status --porcelain)

if [ -n "$dirty" ] && [ "$current" != "$REF" ]; then
    echo "error: $DIR has local changes on '${current:-detached HEAD}'." >&2
    echo "       Commit or stash them before switching to '$REF'." >&2
    exit 1
fi

if [ "$current" != "$REF" ]; then
    echo "==> checking out $REF"
    git -C "$DIR" checkout "$REF"
elif [ -z "$dirty" ] && git -C "$DIR" rev-parse --verify -q "origin/$REF" >/dev/null; then
    if git -C "$DIR" merge-base --is-ancestor HEAD "origin/$REF"; then
        echo "==> fast-forwarding $REF"
        git -C "$DIR" merge --ff-only "origin/$REF"
    fi
fi

echo "==> rsync is on $(git -C "$DIR" rev-parse --short HEAD) ($REF)"
