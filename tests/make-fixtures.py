#!/usr/bin/env python3
"""Create temporary source/destination directory pairs for --fuzzy-tree tests.

By default files are filled with real random data from /dev/urandom (bs=1M)
and capped at 1024 MiB. This makes delta transfers observable: changed blocks
show up as real literal data rather than being hidden by sparse holes.

Use --sparse only for quick smoke tests where large sizes would otherwise be
inconvenient; sparse files make delta analysis unreliable.

Modified times carry fixed non-zero nanoseconds by default, as files written
by ordinary programs do, so identical files are recognised without -c.  Use
--whole-seconds to give every file a whole-second mtime (as archive tools
often do); then identical files are only adopted with -c, and are otherwise
matched as verified delta bases.

Each scenario gets its own directory under a fresh root:

    <root>/<scenario>/src/
    <root>/<scenario>/dst/
    <root>/<scenario>/manifest.txt

Usage:
    testing/make-fixtures.py [--root DIR] [--size-mb N] [--sparse] [SCENARIO ...]

With no SCENARIO, all are created. Example:

    ROOT=$(testing/make-fixtures.py | tail -1 | cut -d= -f2)
    rsync -a --no-whole-file --fuzzy-tree --info=copy1 --stats \
        "$ROOT/dir-move/src/" "$ROOT/dir-move/dst/"
"""

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

MTIME = 1700000000  # fixed mtime so fixtures are reproducible
NSEC = 123456789     # fixed non-zero nanoseconds (see --whole-seconds)
BLOCK = 4096
MAX_SIZE_MB = 1024

SCENARIOS = (
    'dir-move', 'file-rename', 'moved-edited', 'coincidental',
    'restructure', 'mixed',
)

WHOLE_SECONDS = False


def set_mtime(path: Path, sec: int):
    ns = sec * 1_000_000_000 + (0 if WHOLE_SECONDS else NSEC)
    os.utime(path, ns=(ns, ns))


def write_data(path: Path, size: int, seed: int, sparse: bool = False):
    """Create a file. Dense mode uses /dev/urandom; sparse mode is for smoke tests."""
    path.parent.mkdir(parents=True, exist_ok=True)
    if sparse:
        with open(path, 'wb') as fh:
            fh.truncate(size)
            for offset in (0, size // 2, max(0, size - BLOCK)):
                if offset + BLOCK <= size:
                    fh.seek(offset)
                    fh.write(bytes(((seed * 31 + i) & 0xFF) for i in range(BLOCK)))
    else:
        full_mb = size // (1 << 20)
        remainder = size % (1 << 20)
        if full_mb:
            subprocess.run(
                ['dd', 'if=/dev/urandom', f'of={path}', 'bs=1M',
                 f'count={full_mb}', 'status=none'], check=True)
        if remainder:
            with open(path, 'ab') as fh:
                fh.write(os.urandom(remainder))
    set_mtime(path, MTIME)


def copy_file(src: Path, dst: Path):
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, 'rb') as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def similar(path_old: Path, path_new: Path, size: int, seed: int,
            sparse: bool):
    """Make two similar files with a small, different edited region."""
    write_data(path_new, size, seed, sparse=sparse)
    copy_file(path_new, path_old)
    edit_at = size // 2
    with open(path_new, 'r+b') as fh:
        fh.seek(edit_at)
        fh.write(b'A' * 128)
    with open(path_old, 'r+b') as fh:
        fh.seek(edit_at)
        fh.write(b'Z' * 128)
    # A different mtime rules out an exact match: only a delta basis fits.
    set_mtime(path_old, MTIME - 60)


def build(scenario: str, src: Path, dst: Path, size: int, sparse: bool):
    # At least three directory levels below each root, and at least three
    # candidates per case, so the search has to choose among them.
    deep = Path('level1') / 'level2' / 'level3'

    if scenario == 'dir-move':
        for i, name in enumerate(('alpha.dat', 'βήτα.dat', 'gamma.dat')):
            write_data(src / 'newroot' / deep / name, size, 1 + i, sparse=sparse)
            copy_file(src / 'newroot' / deep / name,
                      dst / 'oldroot' / deep / name)
        write_data(dst / 'unrelated.txt', 1024, 9, sparse=sparse)

    elif scenario == 'file-rename':
        pairs = (('linux-distro-latest.iso', 'linux-distro-1.0.iso'),
                 ('δίσκος-backup.img', 'δίσκος-old.img'),
                 ('archive-current.tar', 'archive-prev.tar'))
        for i, (new, old) in enumerate(pairs):
            write_data(src / 'newroot' / deep / new, size, 2 + i, sparse=sparse)
            copy_file(src / 'newroot' / deep / new, dst / 'oldroot' / deep / old)

    elif scenario == 'moved-edited':
        for i, (new, old) in enumerate((('report-v2.dat', 'report-v1.dat'),
                                        ('レポート-v2.txt', 'レポート-v1.txt'),
                                        ('data-v2.bin', 'data-v1.bin'))):
            similar(dst / 'oldroot' / deep / old,
                    src / 'newroot' / deep / new, size, 3 + i, sparse)

    elif scenario == 'coincidental':
        # Three same-name/same-size/same-second pairs with unrelated content.
        # Whole-second mtimes are never trusted, so these must be verified
        # (identical nanoseconds would be trusted, like rsync's quick check).
        for i, name in enumerate(('a.dat', 'б.dat', 'c.dat')):
            for side, seed in ((src / 'newroot', 4 + i), (dst / 'oldroot', 14 + i)):
                write_data(side / deep / name, size, seed, sparse=sparse)
                os.utime(side / deep / name, (MTIME, MTIME))

    elif scenario == 'restructure':
        for d in ('d1', 'd2', 'd3'):
            deep_d = deep / d
            for i, name in enumerate(('one.dat', 'два.dat', 'three.dat')):
                write_data(src / 'new' / deep_d / name, size // 2, 20 + i,
                           sparse=sparse)
                copy_file(src / 'new' / deep_d / name,
                          dst / 'old' / deep_d / name)

    elif scenario == 'mixed':
        # a) three clean moves
        for i, name in enumerate(('moved1.dat', 'moved2.dat', '移動3.dat')):
            write_data(src / 'new' / deep / name, size, 30 + i, sparse=sparse)
            copy_file(src / 'new' / deep / name, dst / 'old' / deep / name)
        # b) three moved-and-edited files
        for i, (new, old) in enumerate((('note-v2.txt', 'note-v1.txt'),
                                        ('ログ-v2.dat', 'ログ-v1.dat'),
                                        ('tab-v2.bin', 'tab-v1.bin'))):
            similar(dst / 'old' / deep / old, src / 'new' / deep / new,
                    size // 4, 40 + i, sparse)
        # c) three genuinely new files, no candidate in the destination
        for i, name in enumerate(('fresh1.dat', 'свежий2.dat', 'fresh3.dat')):
            write_data(src / 'new' / deep / name, size // 4, 50 + i,
                       sparse=sparse)
        # d) three extraneous destination files that are not candidates
        #    (a quarter of the size of the fresh files: outside the 2x window)
        for i, name in enumerate(('stale1.dat', 'устаревший2.dat', 'stale3.dat')):
            write_data(dst / 'old' / deep / name, size // 16, 60 + i,
                       sparse=sparse)
    else:
        raise SystemExit(f'unknown scenario: {scenario}')


def write_manifest(scenario: str, root: Path, sparse: bool):
    src = root / scenario / 'src'
    dst = root / scenario / 'dst'
    lines = [f'scenario: {scenario}', f'source: {src}', f'destination: {dst}',
             f'mode: {"sparse (smoke test)" if sparse else "dense /dev/urandom"}',
             f'mtimes: {"whole seconds" if WHOLE_SECONDS else "non-zero nanoseconds"}',
             '', 'Source files (sha256):']
    for p in sorted(src.rglob('*')):
        if p.is_file():
            lines.append(f'{sha256(p)}  {p.relative_to(src)}  {p.stat().st_size}')
    lines += ['', 'Destination files (sha256):']
    for p in sorted(dst.rglob('*')):
        if p.is_file():
            lines.append(f'{sha256(p)}  {p.relative_to(dst)}  {p.stat().st_size}')
    lines += ['', 'Suggested command:',
              f'rsync -a --no-whole-file --fuzzy-tree --info=copy1 --stats '
              f'{src}/ {dst}/',
              '', 'For qt-rsync: set Source to the source path above and '
              'Destination to the destination path above; enable the new '
              'tree-basis option once implemented.']
    (root / scenario / 'manifest.txt').write_text(
        '\n'.join(lines) + '\n', encoding='utf-8')


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--root', help='existing directory to create fixtures in '
                    '(default: mktemp -d under TMPDIR)')
    ap.add_argument('--size-mb', type=int, default=8,
                    help=f'base file size in MiB, max {MAX_SIZE_MB} (default: 8)')
    ap.add_argument('--sparse', action='store_true',
                    help='sparse deterministic files (smoke tests only; '
                    'delta analysis unreliable)')
    ap.add_argument('--whole-seconds', action='store_true',
                    help='whole-second mtimes (identical files then need -c)')
    ap.add_argument('scenarios', nargs='*', choices=SCENARIOS,
                    help='scenarios to create (default: all)')
    args = ap.parse_args()
    global WHOLE_SECONDS
    WHOLE_SECONDS = args.whole_seconds

    if not 1 <= args.size_mb <= MAX_SIZE_MB:
        raise SystemExit(f'--size-mb must be between 1 and {MAX_SIZE_MB}')
    root = Path(args.root) if args.root else Path(
        tempfile.mkdtemp(prefix='fuzzy-tree-fixtures-'))
    root.mkdir(parents=True, exist_ok=True)
    size = args.size_mb << 20
    for scenario in (args.scenarios or SCENARIOS):
        base = root / scenario
        shutil.rmtree(base, ignore_errors=True)
        src, dst = base / 'src', base / 'dst'
        src.mkdir(parents=True)
        dst.mkdir(parents=True)
        build(scenario, src, dst, size, args.sparse)
        write_manifest(scenario, root, args.sparse)
        print(f'{scenario}: {src}  {dst}')

    first = (args.scenarios or SCENARIOS)[0]
    print('\nExample run:')
    print(f'  rsync -a --no-whole-file --fuzzy-tree --info=copy1 --stats '
          f'{root}/{first}/src/ {root}/{first}/dst/')
    print(f'\nROOT={root}')  # keep last: see the usage line above
    return 0


if __name__ == '__main__':
    sys.exit(main())
