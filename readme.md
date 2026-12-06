# rsync --fuzzy-tree

A (hopefully temporary) fork of rsync that adds `--fuzzy-tree`: a safe
extension of `--fuzzy` that looks for a basis anywhere in the destination
tree, not only in the new file's own directory.

Goals, in order: never damage existing data, avoid sending data that the
receiver already has, and write as little as possible on the receiver.

## Status

- Implementation, built-in test and man page: done (redesign, see History).
- One commit per branch, author Eugene San (eugenesan).  Both pass the full
  test suites (default protocol, `check29`, `check30`) as root and non-root;
  the `fuzzy-tree` test also passes under ASan/UBSan and on XFS (reflinks).
  Master: Clang static analyser and Cppcheck report nothing in the change.
- Next: open the upstream pull request from `fuzzy-tree-master-cc`; qt-rsync
  integration.

## Checkout

The rsync source is not tracked by this repository.  Clone it once and
checkout the branch you want to build:

```sh
./setup.sh master      # or: ./setup.sh 3.5.2
```

`setup.sh` clones `git@github.com:eugenesan/rsync.git` into `rsync/` on first
use, fetches it afterwards, and checks out the requested branch.  Set
`RSYNC_URL` to use another remote, or `RSYNC_FETCH=0` to skip the fetch.  The
branch is the source of truth: the workshop repo no longer pins a submodule
commit.

## Branches and patches

| Branch | Base | Use |
|---|---|---|
| `fuzzy-tree-3.5.2-cc` | `41bbd895` (tag v3.5.2) | Debian/Ubuntu packaging |
| `fuzzy-tree-master-cc` | `4da56401` (upstream master) | upstream pull request |
| `fuzzy-tree-3.5.2`, `master` (fork) | | first port (superseded, kept for reference) |

Each branch is one commit, exported in `patches/`:

```sh
git checkout -b fuzzy-tree-3.5.2-cc v3.5.2
git am -s patches/rsync-3.5.2/0001-*.patch    # -s adds your Signed-off-by

git checkout -b fuzzy-tree-master-cc upstream/master
git am -s patches/rsync-master/0001-*.patch
```

The code is the same on both branches (`fuzzytree.c` is identical).  The master
port differs only where master itself changed:

- `hard_link_one()` and `copy_altdest_file()` take parent-fd arguments (`-1`
  for paths relative to the destination);
- the receiver's basis open sits next to master's per-directory and backup
  bases; `copy_file_from_fd()` only clones when copying a whole file;
- NEWS: one entry in the 4.0.0 (unreleased) section;
- the test lives at `testsuite/tests/transfer/fuzzy-tree.py` and uses master's
  harness (`metadata(..., min_peer='4.0.0')`).

Both branches now look up candidates with `do_lstat_at()` (no symlink in any
parent), and the test no longer needs Python 3.9 (`randbytes`), as master
supports 3.7.

## What it does

For every regular source file that is missing on the receiver, rsync looks
through the destination for a file to use instead of sending the data: an
*extraneous* file (one that is not part of the transfer), or a file of the
transfer that is already up to date (so a file copied on the sender is built
from the original at the receiver).

| Case | What rsync does | Data sent | Data written |
|---|---|---|---|
| directory renamed or moved, files unchanged | identical files are linked (with `--delete`) or copied | none | none with `--delete`; a copy otherwise (shared blocks on a reflink filesystem) |
| file renamed or moved, unchanged | same as above when identity is certain (see below), else a delta basis, verified and linked (with `--delete`) when size and mtime second agree | none (block checksums when verified) | as above; none when verified and linked; else the whole file, or only metadata on a reflink filesystem |
| file renamed or moved and edited | a delta basis (a local copy uses it where reflinks work) | the changes | the whole file; only the changed blocks on a reflink filesystem |
| file copied on the sender (and maybe edited) | the original, still in place, is the basis (copy or delta) | none / the changes | as above |
| file edited under the same name | ordinary rsync, but the update starts from a reflink clone | the changes | only the changed blocks on a reflink filesystem |

Reflink filesystems: Btrfs, XFS created with `reflink=1`, bcachefs, ZFS 2.2+
with block cloning.  ext4 has no reflinks.

## How it works

1. **Map before fork.**  After the complete file list is received and before
   the generator and receiver processes are forked, the receiving side
   checks which regular files are missing.  If none are, it stops there (no
   cost on a steady-state run).  Otherwise it walks the destination once,
   without following symlinks, honoring daemon `exclude` rules and `-x`, and
   records as candidates every extraneous regular file, and every regular
   file of the transfer that passes rsync's quick check (with `-c`, also its
   checksum, checked lazily) so this run will not rewrite it.  Both processes
   inherit the resulting map, so no basis path from the peer is ever trusted.
   Incremental recursion is disabled to have the full file list.

2. **Tiers.**  Candidates are matched strongest first; each tier's
   assignments are final before the next one runs:

   | Tier | Missing files | Rule | Result |
   |---|---|---|---|
   | exact | any size | same whole-file checksum with `-c`; otherwise same size and mtime down to equal **non-zero** nanoseconds, paired unambiguously | link or copy |
   | basename | any size | same name ignoring case; size within 4x; best common trailing path | delta basis |
   | same-dir | any size | the file's own directory (what `--fuzzy` does): similar name with the same extension, else another extension, else same size and modified second; size within 4x | delta basis |
   | directory | >= 8 KiB | the dir D that already-matched files of the same new dir came from: same extension, size within 2x, similar name, else same size and modified second | delta basis |
   | similar | >= 8 KiB | anywhere: same extension, size within 2x, similar name; nearer paths win | delta basis |
   | size | >= 32 MiB | anywhere: same extension, size within 1%, any name | delta basis |

   **Similar names**: compared without extension and ignoring case; the
   longest common substring must cover 60% of the shorter name and be at
   least 3 characters.  `unreported.txt` / `Reported-20261201.txt` match
   (`reported`, 8 of 10); `linux-distro-latest` / `linux-distro-1.0` match;
   `IMG00001` / `IMG01234` do not (`img0`, 4 of 8).  Extensions compare
   ignoring case (`.JPG` = `.jpg`).

   **Exact pairing** is unambiguous when the candidate is the single
   best-placed match for the file (same name first, then the longest common
   directory path) and the file is the single best-placed taker of the
   candidate among files with the same size and time.  Files stamped
   together (`touch -r`, `cp -p` of a batch, `tar` with whole seconds) are
   therefore never paired arbitrarily: they fall through to the delta tiers,
   where the transfer verifies them.  Exact candidates may be shared.

   **Delta tiers** collect proposals per file (best 4 kept), sort them
   globally (rank, then size difference, then list order) and hand
   candidates out best-first, each to one file only, so a file early in the
   list cannot take the basis that suits a later one better.  Ranks:
   basename = path score (+1000 same name, +1 same case, +2 per common
   trailing directory); directory/similar = name coverage, then path
   nearness, then length difference; size = size difference, then nearness.
   All size-only proposals rank after all name matches.

   Every tier is a sorted-index lookup (ranges found by binary search) or a
   scan bounded per file.  Worst case measured: 100,000 renamed files with
   unrelated names in one directory of 100,000 old files (nothing can
   match, so every file is compared with 256 candidates in two tiers): 18.6
   s for 200 KB files, 24.6 s for 9 KB files.  The basename
   tier sorts same-named candidates by directory, deepest component first,
   so the best-placed ones are next to the file's own position and only 16
   on each side are examined.  Measured: 200,000 up-to-date + 50,000 moved
   `index.html` files + 50,000 extraneous files, dry run, 1.4 s without the
   option, 2.7 s with it, 68 MB peak memory.

3. **Exact matches** are created by the generator without any transfer: a
   hard link when the candidate is extraneous, a `--delete` option is given,
   the attributes already match (like `--link-dest`) and `--inplace` is not
   in use; otherwise a copy (a reflink clone where possible).  A file that
   stays (an up-to-date candidate) is never linked to another name.  Shown
   as `hf`/`cf` in `--itemize-changes`.

4. **Delta bases** are opened read-only by both generator and receiver.  The
   new file goes to a normal temporary file and is renamed into place.  Where
   the filesystem supports it, the temporary file starts as a reflink clone of
   the basis and only blocks that differ are written.  The same cloning is
   applied to every delta update while `--fuzzy-tree` is on, including a
   file that `--inplace` creates.

5. **Verify, then link.**  Where a basis cannot be cloned (ext4 class), a
   delta basis with the same size and mtime second that could be linked if
   it were identical (extraneous, a `--delete` option, matching attributes,
   no `--inplace`, `--delay-updates` or `--sparse`) gets a delta update even
   on a local copy.  The receiver writes nothing while every block matches
   at its own offset; at the first literal or moved block it writes the
   verified prefix from the basis and carries on as usual.  If the whole
   file and its checksum match, the empty temporary file is dropped and the
   basis (re-checked: device, inode, size, mtime) is hard-linked to the new
   name.  Cost: a read of both files and the block checksums on the wire
   (about 3% of the data); gain: no data written.  This covers whole-second
   mtimes and files sharing one timestamp, which the exact tier refuses.

6. **Deferred deletion.**  `--delete-before` and `--delete-during` would
   remove a basis before it is used, so the deletion of a basis (or a
   directory holding one) is deferred to the end of the transfer.  Backups of
   deleted files are made then, from untouched originals.

## Tuning constants

Compile-time `#define`s at the top of `fuzzytree.c`, as is usual in rsync
(`BLOCK_SIZE`, `MAX_BASIS_DIRS`, ...; `--fuzzy` hard-codes its own name
threshold as `25 << 16` in `find_fuzzy()`).

| Constant | Value | Practical meaning |
|---|---|---|
| `FT_MIN_NAME_SIZE` | 8 KiB | directory and similar tiers (names across directories) only serve files at least this big.  Below it: same name anywhere, or similar name in the own directory.  Bounds the work; at 8 KiB a basis already saves about 94%. |
| `FT_MIN_SIZE_TIER` | 32 MiB | the size tier ignores names; among many files of one type (photos), smaller size-only matches are mostly coincidences |
| `FT_NEAR_SIZE_FACTOR` | 4 | basename and same-dir tiers: a basis may be a quarter to four times the size (a strong name hint, even if the file grew a lot) |
| `FT_SIZE_FACTOR` | 2 | the same for the directory and similar tiers |
| `FT_SIZE_TIER_PERMILLE` | 10 | size tier: within 1% |
| `FT_NAME_COVERAGE` / `FT_MIN_COMMON` | 60% / 3 | name similarity, see above |
| `FT_MAX_NAME_CMP` | 255 | longer names (without extension) only match when equal |
| `FT_SIMILAR_LIMIT` | 256 | same-dir, directory, similar and size tiers: at most this many candidates, nearest in size first, are compared per file.  With thousands of same-extension files of about the same size, the right one can be outside this window and is missed. |
| `FT_NAME_WINDOW` | 16 | basename tier: candidates examined on each side of the file's position among same-named candidates |
| `FT_MAX_PROPOSALS` | 4 | proposals kept per file and tier (memory bound) |
| `FT_MAX_KEY_GROUP` | 1000 | exact tier without `-c`: larger groups of files sharing size and time are left to the delta tiers |

The basename tier has no minimum size.  Measured on 20,000 moved and edited
files: 320 B files gain nothing (smaller than one 700-byte rsync block) but
cost nothing measurable; 2 KiB files send 68% less; 8 KiB files 94% less.

## Safety guarantees

- Old destination files are never written: other hard links to them (e.g.
  snapshot trees), their `--backup` copies, and files kept by `--max-delete`,
  protect rules or a sender I/O error keep their exact content.
- Without a `--delete` option nothing pre-existing in the destination changes
  (content, modes, or anything else).
- A basis is never reached through a symlink: the walk does not follow any,
  every open refuses symlinks along the path, and a candidate is re-checked
  (device, inode, size, mtime) before use.
- Daemon receivers never use files hidden by daemon `exclude` rules, and only
  adopt content without transfer when `-c` confirms it.
- The only unverified adoption is the exact tier without `-c`, with the same
  trust that rsync's quick check already places in size and mtime, but
  stricter (nanoseconds, unambiguous pairing).  Use `-c` for full
  verification.

## Interactions

| Option | Interaction |
|---|---|
| `--delete*` | enables hard-link adoption; bases are deleted at the end |
| `--checksum`, `-c` | exact tier by checksum; required for whole-second mtimes and protocol < 31 |
| local copy (implied `--whole-file`) | delta updates per file where the basis can be reflink-cloned (probed once in the destination), or verified and linked (`--delete`, same size and second); otherwise whole files, and `-v` says how many missing files went without a match |
| explicit `-W` / `--no-whole-file` | obeyed: never / always delta |
| `--backup`, `--backup-dir` | backups hold original content; a backup of a hard-linked (identical) file shares its inode with the new file |
| `--fuzzy` | `--fuzzy-tree` covers it (same-dir tier): use one or the other.  With both, `--fuzzy` only serves files left without a basis; `-yy` still searches alt-dest dirs, which `--fuzzy-tree` does not |
| `--inplace` | allowed; identical files are copied, never linked; a new file starts as a clone of its basis; existing files are updated in place as usual |
| `--partial-dir`, `--delay-updates` | work as usual; an existing partial file wins |
| `--sparse` | allowed; cloning is not used |
| `--link-dest`/`--copy-dest`/`--compare-dest` | tried first |
| `-H` | supported (the last link of a group is matched, others follow) |
| `--dry-run` | reports what it would do, creates nothing |
| `--append`, `--read-batch`, `--write-batch` | rejected |
| remote shell / daemon | protocol unchanged; the receiver must have the option (a push to an unpatched receiver fails with "unknown option", a pull from an unpatched sender works) |

## Output

With `--info=copy1` (included in `-vv`) the receiving side prints one line per
match:

```
found tree basis: OLD-PATH => NEW-PATH (link|copy|delta|verify)
verified tree basis: OLD-PATH => NEW-PATH (link|copy)
```

The second line follows a `verify` basis that turned out identical: `link`
normally, `copy` if the link failed (the data is then written).

It is a plain informational line, not an itemized record.  Itemized output is
`hf+++++++++ NEW => OLD` for a link, `cf+++++++++ NEW` for a copy and the usual
`>f+++++++++ NEW` for a delta transfer; deletions of deferred bases appear as
`*deleting` at the end of the run.  `--stats` reports "Number of 4 KiB
logical blocks touched", which measures data writes, including the
generator's local copies (shared with the receiver process through an
anonymous shared mapping set up before the fork).  Non-ASCII names are
escaped (`\#ooo`) unless the locale is UTF-8 or `-8` is given, as for all
rsync output.  `--debug=fuzzy1` prints a summary of the map.

## Filesystem classes

What a destination gains depends on its filesystem (also in the man page):

| Class | Examples | Gains |
|---|---|---|
| hard links + nanosecond times, no reflinks | ext4; NFS (any version) exported from ext4 | moved/copied identical files reused (link or copy) without sending data; with `--delete`, also whole-second or shared-timestamp files (verified, then linked); delta bases save network transfer on remote runs; changed files still written in full (a local copy keeps whole files) |
| + reflinks | Btrfs, XFS (`reflink=1`), ZFS 2.2+ block cloning; NFS 4.2 exported from these | everything: only changed blocks are written, on local copies too |
| no hard links or coarse times | exFAT, FAT, most SMB shares | little: identical files need `-c`, and are then copied in full; remote runs still save network transfer through delta bases |

NFS: v3 and v4 carry nanosecond times and support hard links, so NFS takes
the class of the exported filesystem.  Reflinks need NFS 4.2 (`CLONE`) and a
server filesystem that can clone; the probe (an `O_TMPFILE` is not available
on NFS, so two named temporary files are created and removed at once) tests
the real client/server path.  Not tested here (no NFS server in the build
sandbox): see the testing plan.

## Limitations and trade-offs

- On a filesystem without reflinks, a delta update writes the whole new file
  (rsync never patches a file in place unless `--inplace` is given).  An
  opt-in "claim" mode (rename the old file and patch it in place) was left
  out on purpose: it is only safe under many conditions and is not needed on
  reflink filesystems.
- An exact match without `--delete`, or with differing attributes, is copied
  (cloned where possible) rather than linked, so two visible names never
  silently share an inode.
- Files of the transfer that are not up to date (they will be rewritten in
  this run) are not candidates.
- A file under 8 KiB that was renamed, edited and moved to another
  directory is sent in full (it is matched by the same name anywhere, or by
  a similar name in its own directory).
- Candidates are kept in memory (their path plus 64 bytes each, plus
  a checksum slot with `-c`).

## History

The first port (`fuzzy-tree-3.5.2`, `master`) followed the rsync-patches
`detect-renamed` design: hard links staged in the partial-dir and patched in
place.  A review found that this modified other links to the old file and its
backups (`--delete --backup`, `--max-delete`, snapshot trees, sender I/O
errors), corrupted memory with `-c`, missed candidates over 4 GiB, changed
modes without `--delete`, created directories through destination symlinks,
and had a quadratic name search.  The redesign above removes the staging and
the in-place writes altogether.  `testing/regressions/` reproduces each issue.

Porting started from the 3.1.1 patchset and later used parts of 3.3.0
(`patches-orig/`).

## Layout

```
readme.md                       this file
setup.sh                        clone/fetch the rsync branch into rsync/
build.sh                        build, test and package driver
test.sh                         extensive test driver
patches/rsync-3.5.2-fuzzy-tree.patch
patches/rsync-4.0.0-fuzzy-tree.patch
pkg/                            Debian metadata tarballs
docs/extensive-testing-plan.md
docs/pull-request.md
tests/extensive/                fixture, interop and GUI test scripts
rsync/                          rsync checkout (ignored by this repo)
```

## Building and testing

```sh
./configure && make -j8
make check-progs
python3 -S runtests.py --rsync-bin=$PWD/rsync fuzzy-tree fuzzy fuzzy-basis   # 3.5.2
python3 -S testsuite/runtests.py fuzzy-tree fuzzy fuzzy-basis              # master
make check && make check29 && make check30
```

The built-in test is `testsuite/fuzzy-tree_test.py` (3.5.2) or
`testsuite/tests/transfer/fuzzy-tree.py` (master).  It verifies reflink
cloning when the scratch directory (`testtmp/`) is on a reflink filesystem,
and skips that part otherwise.  See `docs/EXTENSIVE-TESTING-PLAN.md` for the
fixture-based and write-measurement runs.

## References

- http://www.mail-archive.com/rsync@lists.samba.org/msg19613.html
- https://github.com/RsyncProject/rsync-patches/tree/master
- https://lists.ubuntu.com/archives/foundations-bugs/2018-June/360755.html
- https://unix.stackexchange.com/questions/628201/detecting-directory-moves-with-rsync
- https://github.com/javier-lopez/learn/tree/master/patches
