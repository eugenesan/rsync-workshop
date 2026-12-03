# Add --fuzzy-tree: find a basis anywhere in the destination tree

## Why

`--fuzzy` only looks for a basis in the new file's own directory. When a
directory is renamed, or files are moved or renamed, rsync sends them again in
full and writes them in full. This is the long-standing "detect renamed files"
request (rsync-patches `detect-renamed`, many list and forum threads).

`--fuzzy-tree` looks for a basis anywhere in the destination tree. It covers
what `--fuzzy` does, so a user picks one or the other.

## What it does

| Case | Data sent | Data written |
|---|---|---|
| directory renamed or moved, files unchanged | none | none with `--delete` (hard link); a copy otherwise, shared blocks with reflinks |
| file renamed or moved, unchanged | none | as above; files with whole-second or shared mtimes are verified block by block and then linked |
| file renamed or moved and edited | the changes | the whole file; only changed blocks with reflinks |
| file copied on the sender | none / the changes | as above (the original, still in place, is the basis) |
| file edited under the same name | the changes (plain rsync) | only changed blocks with reflinks |

Old destination files are never modified. Other hard links to them (snapshot
trees), their `--backup` copies, and files kept by `--max-delete`, protect
rules or an I/O error keep their exact content. Without a `--delete` option
nothing pre-existing in the destination changes.

## How

- **One map, built before the fork.** After the full file list arrives, the
  receiving side checks for missing regular files. If there are none it stops
  (no cost on a steady-state run). Otherwise it walks the destination once
  with `openat`/`fstatat` (no symlinks followed, daemon excludes and `-x`
  honored) and records candidates: extraneous files, and files of the
  transfer that are already up to date. Generator and receiver inherit the
  same map, so no basis path from the peer is trusted.
- **Tiers, strongest first:** exact (checksum with `-c`, else size and mtime
  to equal non-zero nanoseconds, paired only when unambiguous), basename,
  same directory (what `--fuzzy` does), the directory siblings came from,
  similar name anywhere, and size within 1% for files of 32 MiB or more.
  Delta-tier proposals are assigned globally, best first. Each tier is a
  sorted-index lookup or a bounded scan; limits are `#define`s at the top of
  `fuzzytree.c`.
- **Exact matches** are created by the generator: a hard link when the
  candidate is extraneous, a `--delete` option is given, its attributes
  already match and `--inplace` is not used; otherwise a copy. A daemon does
  this only when `-c` confirms the content.
- **Other matches** are read-only delta bases, opened with
  `secure_relative_open(..., O_NOFOLLOW)`. The new file goes to a temporary
  file as usual.
- **Reflinks (FICLONE):** copies share data, and a delta update starts from a
  clone of its basis, writing only changed blocks. A local copy (implied
  `--whole-file`) switches to per-file delta updates when a one-time probe
  shows the destination can clone. Explicit `-W` / `--no-whole-file` are
  obeyed.
- **Without reflinks:** a delta basis with the same size and mtime second
  that could be linked if identical is verified: the receiver writes nothing
  while blocks match in place, and links the basis if the whole file and its
  checksum match.
- **Deletion:** a basis that `--delete-before`/`--delete-during` would remove
  is deleted at the end of the transfer instead.
- `--stats` "4 KiB logical blocks touched" now includes the generator's local
  copies (shared counter set up before the fork; configure checks `mmap`).

The protocol is unchanged; a remote receiver needs the option. Incremental
recursion is disabled with it. It is refused with `--append`,
`--read-batch` and `--write-batch`.

## Filesystems (also in the man page)

- ext4, and NFS exported from it: moved and copied files are reused without
  sending or writing data; changed files are written in full.
- Btrfs, XFS with reflinks, ZFS block cloning, and NFS 4.2 on them: only
  changed data is written.
- exFAT, FAT, most SMB shares: little (identical files need `-c`).

## Testing

- `testsuite/tests/transfer/fuzzy-tree.py`: links and copies, delta bases per
  delete mode, every tier, small files, up-to-date candidates, `--inplace`,
  ambiguity, safety of old files, links, backups and `--max-delete`, `-c`,
  symlinks, dry run, option conflicts, reflink cloning (when the scratch
  directory supports it), local-copy defaults, and verify-then-link.
- `make check`, `check29`, `check30`, root and non-root: pass, except
  `backup-deleted-directory-attributes`, which fails the same way on
  unmodified master in the test environment.
- `fuzzy-tree` and neighbouring transfer tests under ASan/UBSan; on XFS with
  reflinks; Clang static analyser and Cppcheck clean for the change.
- Out of tree: fixture scenarios with real data at up to 1 GiB per file, a
  22-entry option matrix on ext4 and XFS, interop with 3.5.2 in both
  directions, 300,000-object scale runs (2.7 s vs 1.4 s without the option,
  68 MB) and a worst case of 100,000 unrelated renames (under 25 s).

## Notes for review

- This replaces an earlier port of `detect-renamed`, which staged hard links
  in the partial-dir and patched them in place. That modified other links to
  the old file and its backups, corrupted memory with `-c`, and changed modes
  without `--delete`.
- Not tested here: NFS 4.2 cloning, macOS, BSDs, Cygwin (the reflink code is
  Linux-only and falls back to plain copies elsewhere).
