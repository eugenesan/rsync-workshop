#!/bin/bash
# Build one of the two rsync source trees under build/.
#
# Usage:
#   ./build.sh <3.5.2+ds1|master> [options] [make-targets...]
#
# Aliases: 3.5.2, 3.5.2-ub  -> 3.5.2+ds1
#          master-ub, 4.0.0, 4.0.0+ds1 -> master
#
# Options:
#   --clean       remove and re-extract the source tree first
#   --test        run the built-in fuzzy-tree test after building
#   --check-all   run the full upstream suite (make check)
#   --deb         build the Debian source and binary packages with
#                 dpkg-buildpackage -us -uc -d
#
# Environment:
#   JOBS          parallel make jobs (default 8)
#   CCACHE_DIR    ccache directory (default $HOME/.cache/ccache)
#
# With --deb, the orig tarball is regenerated from the rsync checkout with
# git archive, and the debian/ directory is unpacked from the tracked tarball
# in pkg/.  The resulting source and binary packages are written to build/.
# The rsync checkout is created by ./setup.sh and is not tracked here.

set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BUILD="$ROOT/build"

case "${1:-}" in
    3.5.2+ds1|3.5.2|3.5.2-ub)
        TARGET=3.5.2+ds1
        DIR="$BUILD/rsync-3.5.2+ds1"
        DSC="$BUILD/rsync_3.5.2+ds1-2ubuntu0.26.04.1~eugenesan~resolute1.dsc"
        ARCHIVE_REF=v3.5.2
        ARCHIVE_PREFIX=rsync-3.5.2/
        ARCHIVE_DIR=rsync-3.5.2
        DEBIAN_TAR="$ROOT/pkg/rsync_3.5.2+ds1-2ubuntu0.26.04.1~eugenesan~resolute1.debian.tar.xz"
        ORIG="$BUILD/rsync_3.5.2+ds1.orig.tar.xz"
        RUNNER=runtests.py
        ;;
    master|master-ub|4.0.0|4.0.0+ds1)
        TARGET=master
        DIR="$BUILD/rsync-4.0.0+ds1"
        DSC="$BUILD/rsync_4.0.0+ds1-0ubuntu0.26.04.1~eugenesan~resolute1.dsc"
        ARCHIVE_REF=origin/master
        ARCHIVE_PREFIX=rsync-4.0.0/
        ARCHIVE_DIR=rsync-4.0.0
        DEBIAN_TAR="$ROOT/pkg/rsync_4.0.0+ds1-0ubuntu0.26.04.1~eugenesan~resolute1.debian.tar.xz"
        ORIG="$BUILD/rsync_4.0.0+ds1.orig.tar.xz"
        RUNNER=testsuite/runtests.py
        ;;
    *)
        echo "Usage: $0 <3.5.2+ds1|master> [--clean] [--test] [--check-all] [--deb] [make-targets...]" >&2
        exit 2
        ;;
esac
shift

CLEAN=0
DO_TEST=0
CHECK_ALL=0
DO_DEB=0
TARGETS=""
for arg in "$@"; do
    case "$arg" in
        --clean) CLEAN=1 ;;
        --test) DO_TEST=1 ;;
        --check-all) CHECK_ALL=1 ;;
        --deb) DO_DEB=1 ;;
        *) TARGETS="$TARGETS $arg" ;;
    esac
done

export CCACHE_DIR="${CCACHE_DIR:-$HOME/.cache/ccache}"
JOBS="${JOBS:-8}"

reconstruct() {
    [ -f "$DEBIAN_TAR" ] || {
        echo "Missing Debian metadata: $DEBIAN_TAR" >&2
        exit 1
    }
    [ -d "$ROOT/rsync/.git" ] || {
        echo "Missing rsync checkout at $ROOT/rsync (run ./setup.sh master or ./setup.sh 3.5.2)" >&2
        exit 1
    }
    git -C "$ROOT/rsync" rev-parse --verify -q "$ARCHIVE_REF^{commit}" >/dev/null || {
        echo "Missing rsync ref $ARCHIVE_REF in $ROOT/rsync (run ./setup.sh to fetch it)" >&2
        exit 1
    }
    echo "==> regenerating $(basename "$ORIG") from rsync $ARCHIVE_REF"
    git -C "$ROOT/rsync" archive --prefix="$ARCHIVE_PREFIX" "$ARCHIVE_REF" \
        | xz -9 > "$ORIG"
    rm -rf "$DIR"
    (cd "$BUILD" && tar xf "$(basename "$ORIG")")
    mv "$BUILD/$ARCHIVE_DIR" "$DIR"
    echo "==> unpacking debian/ from $(basename "$DEBIAN_TAR")"
    tar -xf "$DEBIAN_TAR" -C "$DIR"
}

if [ "$DO_DEB" -eq 1 ]; then
    reconstruct
fi

if [ "$CLEAN" -eq 1 ]; then
    echo "==> removing $DIR"
    rm -rf "$DIR"
fi

if [ ! -d "$DIR" ]; then
    if [ ! -f "$DSC" ]; then
        echo "Missing package source: $DSC" >&2
        echo "Place the .dsc, orig.tar.xz and debian.tar.xz in build/ first." >&2
        exit 1
    fi
    echo "==> extracting $DSC into $BUILD"
    (cd "$BUILD" && dpkg-source -x "$DSC")
fi

[ -d "$DIR" ] || { echo "No source tree: $DIR" >&2; exit 1; }
cd "$DIR"

# Ensure the quilt series (including the fuzzy-tree patch) is applied.  This
# is a no-op when the patches are already in place.
echo "==> applying patch series in $DIR"
export QUILT_PATCHES=debian/patches
dpkg-source --before-build .
# quilt exits 2 with "File series fully applied" when there is nothing to do;
# that is success for us.  Any other failure is fatal.
quilt_out=$(quilt push -a 2>&1) || true
printf '%s\n' "$quilt_out" | tail -1
case "$quilt_out" in
    *"File series fully applied"*|*"No patches in series"*|"") ;;
    *) printf '%s\n' "$quilt_out" >&2; exit 1 ;;
esac

if [ "$DO_DEB" -eq 1 ]; then
    # Let dpkg-buildpackage do the configuring and compiling: a plain make
    # first leaves build artifacts that dpkg-source -b cannot represent.
    echo "==> dpkg-buildpackage"
    dpkg-buildpackage -us -uc -d
else
    if [ ! -f Makefile ]; then
        echo "==> configuring $DIR"
        ./configure --with-included-zlib=no --disable-md5-asm --with-rrsync
    fi
    if [ -z "$TARGETS" ]; then
        TARGETS="rsync check-progs"
    fi
    echo "==> make -j$JOBS $TARGETS"
    make -j"$JOBS" $TARGETS
fi

if [ "$DO_TEST" -eq 1 ]; then
    echo "==> fuzzy-tree test"
    python3 -S "$RUNNER" --rsync-bin="$DIR/rsync" fuzzy-tree
fi
if [ "$CHECK_ALL" -eq 1 ]; then
    echo "==> full test suite"
    make -j"$JOBS" check
fi
echo "==> build complete: $TARGET ($DIR)"
