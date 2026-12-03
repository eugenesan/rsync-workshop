"""Matching cost with many moved-and-edited files.

    python3 testing/perf.py RSYNC WORKDIR N_UNCHANGED N_MOVED
"""
import os, sys, subprocess, time, shutil
R = sys.argv[1]; W = sys.argv[2]; n = int(sys.argv[3]); moved = int(sys.argv[4])
shutil.rmtree(W, ignore_errors=True)
for d in ("src/a", "src/b", "dst/a", "dst/old"): os.makedirs(os.path.join(W, d))
for i in range(n):
    data = ("%08d" % i) * 9000   # 72 KB, above the delta threshold
    p = os.path.join(W, "src/a", f"file_{i:07d}.dat")
    with open(p, "w") as f: f.write(data)
    os.utime(p, (1e9 + i, 1e9 + i))
    shutil.copy2(p, os.path.join(W, "dst/a", f"file_{i:07d}.dat"))
for i in range(moved):           # moved and edited: only the delta tiers can match
    data = ("%08d" % (n + i)) * 9000
    p = os.path.join(W, "src/b", f"moved_{i:07d}.dat")
    with open(p, "w") as f: f.write(data + "edited")
    with open(os.path.join(W, "dst/old", f"moved_{i:07d}.dat"), "w") as f: f.write(data)
for opt in ([], ["--fuzzy-tree"]):
    t = time.time()
    subprocess.run([R, "-a", "-n", "--no-whole-file"] + opt + [W + "/src/", W + "/dst/"], check=True, stdout=subprocess.DEVNULL)
    print(f"  {n} unchanged + {moved} moved/edited  {' '.join(opt) or '(baseline)':14s} {time.time()-t:6.2f}s")
shutil.rmtree(W, ignore_errors=True)
