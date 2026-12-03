# Extensive local testing plan for `--fuzzy-tree`

## Purpose

`rsync/testsuite/fuzzy-tree_test.py` (or `testsuite/tests/transfer/fuzzy-tree.py`
on master) is the CI regression test.  This plan covers deeper local validation
with realistic data sizes, write measurement on ext4 and on a reflink
filesystem, option interactions, peers of other versions, daemons, and driving
the feature through qt-rsync.  Everything here is scripted under `tests/`; each
script takes the binary under test in `R`.  `./test.sh --quick` runs the
non-GUI groups automatically; `./test.sh --full` adds scale and perf runs.

## 0. Setup

```sh
R=/path/to/fuzzy-tree-3.5.2-cc/rsync      # patched build
O=/path/to/pristine-3.5.2/rsync           # unpatched build (interop only)
export R O
```

A reflink filesystem shows the write savings.  Without a spare disk, a loop
image is enough (root):

```sh
truncate -s 4G /var/tmp/xfs.img
mkfs.xfs -q -m reflink=1 /var/tmp/xfs.img        # or: mkfs.btrfs -q
mkdir -p /mnt/xfs && mount -o loop /var/tmp/xfs.img /mnt/xfs
```

Run everything below once on ext4 (e.g. `/tmp`) and once with
`TMPDIR=/mnt/xfs` / `BASE=/mnt/xfs`.

## 1. Fixture scenarios

`tests/make-fixtures.py` builds source/destination pairs with real random
data (`/dev/urandom`, `bs=1M`, up to 1024 MiB per base file), at least three
directory levels and three candidates per case, and UTF-8 names (Greek,
Cyrillic, Japanese, Chinese).  Every file's mtime carries fixed non-zero
nanoseconds, like files written by ordinary programs; `--whole-seconds`
gives whole-second mtimes instead, like many archive tools.

```sh
ROOT=$(tests/make-fixtures.py | tail -1 | cut -d= -f2)
tests/make-fixtures.py --root /tmp/ft --size-mb 256 dir-move moved-edited
tests/make-fixtures.py --sparse --size-mb 1024 file-rename   # smoke test only
```

Each scenario directory has `src/`, `dst/` and `manifest.txt` (SHA-256 of
every file plus a suggested command).

`tests/run-scenarios.sh` runs all six scenarios with six flag variants
(no delete, `--delete`, `--delete-before`, `--delete-after --backup
--backup-dir`, `--delete --backup --backup-dir`, `--checksum --delete`) and
fails if any source file is not reproduced exactly, or if any pre-existing
destination file (or its backup) changed.  It prints the basis kinds,
literal data and 4 KiB blocks written for each run.

```sh
R=$R tests/run-scenarios.sh --size-mb 8
R=$R tests/run-scenarios.sh --size-mb 8 --whole-seconds
TMPDIR=/mnt/xfs R=$R tests/run-scenarios.sh --size-mb 8 --whole-seconds
```

### Expected results (verified on 3.5.2-cc, ext4)

`--size-mb 8`; blocks = 4 KiB blocks written (local copies included);
nanosecond mtimes unless noted.

| Scenario | Setup | Kinds (no delete / with delete) | Literal | Blocks (no delete / with delete) |
|---|---|---|---|---|
| `dir-move` | 3 files moved to a new tree | copy 3 / link 3 | 0 | 6,144 / 0 |
| `file-rename` | 3 renamed files, one shared timestamp | delta 3 / delta 3, verified and linked (`-c`: link 3) | 0 | 6,144 / 0 |
| `moved-edited` | 3 moved and renamed (v1 -> v2), edited | delta 3 | ~8.7 KB | 6,144 |
| `coincidental` | 3 same name/size/second, unrelated data | delta 3 | ~25 MB (all) | 6,144 |
| `restructure` | 3 dirs x 3 files moved, same names per dir | copy 9 / link 9 | 0 | 9,216 / 0 |
| `mixed` | 3 moved + 3 moved/renamed/edited + 3 new + 3 stale | copy or link 3, delta 3 | ~6.3 MB (the new files) | 9,216 / 3,072 |

Notes:

- `file-rename`: the three files share size and nanosecond mtime, so pairing
  them by metadata would be a guess; they are verified as delta bases
  (nothing is sent) unless `-c` proves identity.  With a `--delete` option
  the verified bases are hard-linked, so nothing is written either
  (`verified tree basis: ... (link)`).
- `coincidental`: whole-second mtimes are never trusted, so the unrelated
  data is detected by the transfer and sent in full; old files unchanged.
- `mixed`: stale files are a quarter of the new files' size, outside every
  size window, and are never used.
- With `--whole-seconds`, every exact match except with `-c` becomes a
  delta: `dir-move`, `restructure` still send nothing; they write 6,144 /
  9,216 blocks on ext4 without a delete option, and 0 with one (verified,
  then linked).
- `coincidental` with `--delete`: the bases are verified, differ at the
  first block, and are written out as usual (no link).
- The size tier (unrelated names) only applies from 32 MiB: check it with
  `--size-mb 128 file-rename` and with `tests/regressions` style clones.
- On XFS with reflinks every delta row writes only changed blocks (0 for an
  unchanged file, a few blocks for an edit).

For UTF-8 names, check the `found tree basis:` lines under a UTF-8 locale
(`LC_ALL=C.UTF-8`, or `-8`); otherwise rsync escapes them as `\#ooo`.

## 2. Write measurement

rsync's `--stats` now reports "Number of 4 KiB logical blocks touched" (data
blocks written by the receiver), which is the number to compare.  Skipped
(already-present) blocks are seeks and are not counted.

```sh
R=$R tests/measure-writes.sh                 # ext4
R=$R BASE=/mnt/xfs tests/measure-writes.sh   # reflink
```

Expected for a 50 MB file with a 13-byte edit:

| Case | ext4 | XFS reflink |
|---|---|---|
| renamed + edited, with or without `--delete` | 12,208 blocks (whole file) | 3 blocks |
| same name edited (plain rsync case) | 12,208 | 2 (12,208 without `--fuzzy-tree`) |

For cross-checking outside rsync: `write_bytes` in `/proc/<pid>/io` of the
rsync processes, `systemd-run --scope -p IOAccounting=yes`, or
`btrfs filesystem du` for shared extents.  `strace` counts calls, not bytes.

## 2b. Local copies and filesystem classes

A local copy defaults to `--whole-file`; `--fuzzy-tree` then uses delta
updates per file only where the basis can be reflink-cloned, or where it can
be verified and linked (a `--delete` option, same size and mtime second).

```sh
R=$R tests/local-default.sh /tmp /mnt/xfs      # one dir per filesystem
```

Expected (20 MB renamed+edited file and 20 MB same-name edit):

| Filesystem | default | `-W` | `--no-whole-file` |
|---|---|---|---|
| ext4, tmpfs | whole files, 9,766 blocks, notice "missing files without an identical match" | 9,766, no notice | delta, 8.9 KB sent, 9,766 blocks |
| XFS reflink | delta, 8.9 KB, 4 blocks | 9,766 | delta, 4 blocks |

The script then moves a directory of three 10 MB files with whole-second
mtimes (one also renamed) and runs with `--delete`: on ext4, "3 of 3 verified
and linked", 0 bytes, 0 blocks, by default and with `--no-whole-file`; on XFS
the bases are cloned instead (0 blocks, "0 of 3").

### NFS (not covered by the sandbox: please run)

1. Export an XFS or Btrfs directory from a Linux server; mount it with
   `-o vers=4.2` and, separately, `-o vers=4.1` (or `vers=3`).
2. `R=$R tests/local-default.sh /mnt/nfs42 /mnt/nfs41` and check:
   - v4.2: `reflinks work`, about 4 blocks (as XFS) and the server's
     filesystem shows shared extents (`xfs_bmap -v` / `btrfs fi du` on the
     server);
   - v4.1 / v3: `reflinks do not work`, whole files, notice (as ext4); the
     whole-second directory move is still "3 of 3 verified and linked".
3. Export an ext4 directory with `vers=4.2`: `reflinks do not work`.
4. With `--debug=fuzzy1`, confirm no `.fuzzy-tree-probe.*` file is left in
   the destination (the NFS probe uses named temporary files).
5. Repeat `tests/option-matrix.sh` with `BASE` on the v4.2 mount.

## 3. Option matrix

`tests/option-matrix.sh` combines an exact match, a renamed-and-edited
file, a moved-and-edited file and an `-H` link group with 22 option sets
(all delete modes, backups, `-H`, `--dry-run`, `--inplace`, `--fuzzy`,
`--partial-dir`, `--delay-updates`, `-x`, `-c`, `--size-only`, `-I`,
`--max-delete`, `--remove-source-files`, and snapshot trees made with
`cp -al`).  Every line must say `ok`; `--max-delete=1` is expected to exit 25.

```sh
R=$R tests/option-matrix.sh
R=$R BASE=/mnt/xfs tests/option-matrix.sh
```

## 4. Regressions of the first port

```sh
for t in tests/regressions/*.sh; do R=$R $t; done
setpriv --reuid=65534 --regid=65534 --clear-groups env R=$R tests/regressions/io-error-keeps-old.sh
setpriv --reuid=65534 --regid=65534 --clear-groups env R=$R tests/regressions/nonroot-no-side-effects.sh
```

See `tests/regressions/README.md` for what each checks.  Every check must
report the original bytes / unchanged modes.

## 5. Mixed versions and daemons

```sh
R=$R O=$O tests/interop.sh    # pull from unpatched works; push to unpatched: "unknown option"
R=$R tests/daemon.sh          # root; port 28730
```

`daemon.sh` checks that a file hidden by a daemon `exclude` rule is never
used, and that identical content is only adopted with `-c`.

## 6. Scale

```sh
python3 tests/perf.py $R /tmp/ft-perf 50000 10000
python3 tests/scale.py $R /tmp/ft-scale 200000 50000 50000
python3 tests/small-files.py $R /tmp/ft-small 20000 2048
python3 tests/worst-case.py $R /tmp/ft-worst 100000 10000
```

References (dry run unless noted):

- `perf.py` 50,000 unchanged + 10,000 moved/edited: 0.27 s without the
  option, 0.38 s with it.
- `scale.py` 200,000 up-to-date + 50,000 moved `index.html` (one shared
  name, the worst case for the basename tier) + 50,000 extraneous: 1.4 s
  without, 2.7 s with, 68 MB peak; all 50,000 paired correctly (a real run
  then leaves the trees identical).
- `small-files.py`: 20,000 moved and edited files; 320 B: no gain, no
  measurable cost; 2 KiB: 68% less sent; 8 KiB: 94% less.
- `worst-case.py` 100,000 renamed files with unrelated names in one
  directory of 100,000 old ones (nothing matches, every file compared with
  256 candidates in two tiers): 18.6 s for 200 KB files, 24.6 s for 9 KB.  Also try a tree with a million files to
check memory (candidates cost their path plus 64 bytes each).

## 7. Sanitizers

```sh
CFLAGS="-g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer" \
LDFLAGS="-fsanitize=address,undefined" ./configure ... && make
ASAN_OPTIONS=detect_leaks=0 R=$PWD/rsync tests/option-matrix.sh
ASAN_OPTIONS=detect_leaks=0 R=$PWD/rsync tests/run-scenarios.sh --size-mb 2
```

## 8. qt-rsync

qt-rsync now exposes the option in Edit Profile → Transfer options → Fuzzy
basis: Off (default), `--fuzzy`, `--fuzzy-tree` or Both. Compare and Verify
are unchanged, and qt-rsync passes neither `--whole-file` nor
`--no-whole-file`. The startup journal reports the resolved rsync path,
version and whether `--fuzzy-tree` is supported.

Run the checklist below twice, once with fixtures under `/tmp` (tmpfs/ext4
class) and once under `/tmp2` (Btrfs reflink class):

1. generate fixtures, copy a scenario into a disposable working directory,
   point the GUI at `<dir>/src` and `<dir>/dst` (for example with
   `--dir-pair`), select the patched binary with `--rsync-path $R`, choose
   `--fuzzy-tree` (or Both) in the profile's Transfer options, and turn on
   raw rsync logging;
2. start a comparison, open the review dialog (Synchronize / F8) and confirm
   the command has `--fuzzy-tree --info=copy1` and no whole-file flag; with
   an unpatched local rsync the startup journal says "not supported" and the
   flag is omitted;
3. run a no-delete Update: the journal reports one `Tree basis: N match(es)`
   aggregate, the raw log contains the advisory `found tree basis:` lines and
   `cf+++++++++` / `>f+++++++++` records, and the synchronization run has no
   `*deleting`;
4. run a Mirror variant: the raw log shows `hf+++++++++ NEW => OLD` for exact
   links and `*deleting` entries for deferred bases at the end of the run;
5. on a non-reflink root, also Mirror the `file-rename` fixture: the raw log
   shows `found tree basis: OLD => NEW (verify)` followed by `verified tree
   basis: OLD => NEW (link)`, with `Literal data: 0` and 0 blocks touched.
   The GUI must count one match, not two.  On a reflink root the same case
   reports `(delta)` instead;
6. check the destination afterwards, UTF-8 names and old-file safety.

Expected filesystem differences: `moved-edited` is sent whole on tmpfs/ext4
but uses delta clones on Btrfs; `file-rename` Mirror verifies and links on
tmpfs/ext4 but clones on Btrfs.  See `tests/local-default.sh` and
`../qt-rsync/docs/fuzzy-tree-gui-testing.md` for exact commands and output.

The tag in parentheses at the end of the advisory lines is new compared with
the first port; a parser that matched the whole line must allow for it.

## Cleanup

Fixtures live under `${TMPDIR}/fuzzy-tree-fixtures-*` (or `--root`);
`run-scenarios.sh` removes its own.  Nothing in the source tree is modified.
