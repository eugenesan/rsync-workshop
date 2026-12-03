# Regression scripts

Each script reproduces a defect found in the first `--fuzzy-tree` port
(staging a hard link in the partial-dir and patching it in place) and checks
the invariant that the redesign guarantees.  Run with `R=/path/to/rsync`.

| Script | Invariant |
|---|---|
| `old-file-safety.sh` | other hard links (snapshots), `--backup` copies and `--max-delete` survivors keep their original bytes |
| `io-error-keeps-old.sh` (non-root) | a file kept because of a sender I/O error is not modified |
| `nonroot-no-side-effects.sh` (non-root, section F) | without `--delete`, modes in the destination are untouched |
| `checksum-candidates.sh` | `-c` with candidates in an existing directory: no memory corruption, every extraneous file deleted |
| `large-candidate.sh` | a candidate over 4 GiB is found (sparse files, dry run) |
| `misc.sh` | no unrelated files used, an exact basis is not displaced, new directories get normal modes, nothing created through a destination symlink |

The non-root scripts can be run as `nobody` with
`setpriv --reuid=65534 --regid=65534 --clear-groups`.
