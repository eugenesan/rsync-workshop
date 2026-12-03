I've built the redesign on a new fuzzy-tree-3.5.2-cc branch from v3.5.2 (41bbd895) and exported it as one patch, 0001-Add-fuzzy-tree-find-a-basis-anywhere-in-the-destinat.patch. It applies cleanly with git am and gives exactly the tree I tested. The full rsync test suite passes with no failures (default protocol, check29 and check30), as root and as a normal user. The new --fuzzy-tree tests also pass on an XFS reflink filesystem and with memory-error checking (ASan/UBSan) turned on.

sh
git checkout -b fuzzy-tree-3.5.2-cc 41bbd895
git am -s 0001-Add-fuzzy-tree-*.patch

I set the author to Eugene San to match the earlier commits. I did not add a Signed-off-by line, because that's a personal certification; -s adds yours. The commit message is written to double as the upstream cover letter, so the old cover letter doc is no longer needed.

What the patch does (as in the design I proposed):

One scan, shared by both processes. The destination is scanned only when a file is missing, without following symlinks, and the match list is built before rsync splits into its two receiving processes.
Four matching steps, strongest first: identical file, same name in a similar path, similar name in the folder its neighbours came from, then similar name with the same extension and size.
Identical files: hard-linked with --delete, otherwise copied, and copied by reflink where the filesystem supports it.
Everything else is used as a read-only basis for the delta transfer.
Deletion waits: a file being used as a basis is deleted at the end of the run, so --delete-before and --delete-during can't remove it early.
No disk-write cost on large trees: 50,000 unchanged plus 10,000 moved files added about 0.1 s.

Disk writes (50 MB file with a small edit):

Case	ext4	XFS with reflinks
Renamed and edited	12,208 blocks (whole file)	3 blocks
Edited under the same name	12,208 blocks	2 blocks
Moved, unchanged, with --delete	0 blocks (hard link)	0 blocks

Decisions you should check:

Stricter rule for "identical". Without -c, a file is only reused unchecked when its size and modification time match to the nanosecond, and the pairing is unambiguous. In testing, files stamped with the same time (by touch -r, or copied together with cp -p) got matched to the wrong partner. Those, and files with whole-second times (common after unpacking archives), now go through the verified delta path instead. Nothing is sent over the network, but on ext4 the whole file is written. Use -c if you want them reused with zero writes.
Rename-and-patch mode left out. The "claim" mode for ext4 (rename the old file, then patch it in place) isn't implemented. It's only safe under a long list of conditions, and reflink filesystems don't need it.
Cloning applies to every update. While --fuzzy-tree is on, any delta update starts from a reflink clone, including a file edited under its own name.
Local copies. rsync copies whole files by default on a local copy, so only identical files are reused unless you add --no-whole-file.
Output change for qt-rsync. The found tree basis: line now ends with (link), (copy) or (delta), so qt-rsync's parser will need to allow for that.

Docs and scripts (in rsync.cc-fuzzy-tree-3.5.2-cc.zip):

readme.md now includes the content of FUZZY-TREE.md and PORT-NOTES.md, which I removed. It covers the design, safety guarantees, how it works with other options, the output format and the history.
docs/EXTENSIVE-TESTING-PLAN.md is rewritten with expected results I measured.
The ROOT= line in make-fixtures.py's usage instructions now works. The script also gained a --whole-seconds mode and real nanosecond timestamps.
testing/ has new scripts:
run-scenarios.sh runs every fixture scenario with each delete mode and fails automatically if any file comes out wrong.
Separate scripts cover option combinations, write measurement, mixed rsync versions, daemons and speed.
testing/regressions/ reproduces each defect from the first port.

The next step is to run testing/run-scenarios.sh on your own machine with large files, on both ext4 and a reflink filesystem.
