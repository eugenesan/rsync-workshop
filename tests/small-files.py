"""Gain and cost of the basename tier for small moved-and-edited files.

    python3 testing/small-files.py RSYNC WORKDIR COUNT SIZE
"""
import os, sys, subprocess, time, shutil
R, W, m, size = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
def build():
    shutil.rmtree(W, ignore_errors=True)
    for i in range(m):
        data = (b"%08d" % i) * (size // 8)
        for side, d in (("dst", "site-old"), ("src", "site-new")):
            p = f"{W}/{side}/{d}/p{i:06d}/index.html"
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "wb") as f: f.write(data + (b"edited" if side == "src" else b""))
for opt in ([], ["--fuzzy-tree"]):
    build(); t = time.time()
    out = subprocess.run([R, "-a", "--no-whole-file", "--delete", "--stats"] + opt + [W + "/src/", W + "/dst/"], capture_output=True, text=True).stdout
    lit = [l for l in out.splitlines() if l.startswith("Literal")][0]
    print(f"  {m} x {size} B  {' '.join(opt) or '(baseline)':14s} {time.time()-t:6.2f}s  {lit}")
shutil.rmtree(W, ignore_errors=True)
