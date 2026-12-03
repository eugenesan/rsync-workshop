"""Worst case for the name tiers: N renamed files (random names, so nothing
matches) in one directory of N old files of the same type and similar size.
Sparse files, dry run: measures matching only.
    python3 worst.py RSYNC WORKDIR N SIZE"""
import os, sys, subprocess, time, shutil, random
R, W, n, size = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
shutil.rmtree(W, ignore_errors=True)
rnd = random.Random(1)
for side in ("src", "dst"):
    os.makedirs(f"{W}/{side}/photos")
    for i in range(n):
        name = "".join(rnd.choice("abcdefghijklmnopqrstuvwxyz") for _ in range(12)) + ".jpg"
        with open(f"{W}/{side}/photos/{name}", "wb") as f:
            f.truncate(size + rnd.randrange(size // 2))
for opt in ([], ["--fuzzy-tree"]):
    t = time.time()
    out = subprocess.run([R, "-a", "-n", "--no-whole-file", "--debug=fuzzy1"] + opt + [W + "/src/", W + "/dst/"],
                         capture_output=True, text=True).stdout
    dbg = [l for l in out.splitlines() if l.startswith("fuzzy-tree:")]
    print(f"  {n} x ~{size//1024} KiB  {' '.join(opt) or '(baseline)':14s} {time.time()-t:6.2f}s  {dbg[0] if dbg else ''}")
shutil.rmtree(W, ignore_errors=True)
