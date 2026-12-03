"""Scale check: N unchanged files, M moved+edited small files (basename tier),
K extraneous files, and a large group of identical basenames.
    python3 scale.py RSYNC WORKDIR N M K"""
import os, sys, subprocess, time, shutil, resource
R, W, n, m, k = sys.argv[1], sys.argv[2], *map(int, sys.argv[3:6])
shutil.rmtree(W, ignore_errors=True)
def w(p, data, t=1e9):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, 'wb') as f: f.write(data)
    os.utime(p, (t, t))
for i in range(n):                       # unchanged, 1000 per dir
    d = f"keep/d{i // 1000:04d}"
    data = b"%08d" % i * 16
    w(f"{W}/src/{d}/f{i:07d}.txt", data); w(f"{W}/dst/{d}/f{i:07d}.txt", data)
for i in range(m):                       # moved tree, every file named index.html
    data = b"%08d" % (n + i) * 40
    w(f"{W}/dst/site-old/p{i:06d}/index.html", data)
    w(f"{W}/src/site-new/p{i:06d}/index.html", data + b"edited", 1e9 + 5)
for i in range(k):                       # extraneous junk
    w(f"{W}/dst/junk/j{i // 1000:04d}/x{i:07d}.log", b"j" * 50)
for opt in ([], ["--fuzzy-tree"]):
    t = time.time()
    p = subprocess.run(["/usr/bin/time", "-f", "%M", R, "-a", "-n", "--no-whole-file", "--debug=fuzzy1"] + opt
                       + [W + "/src/", W + "/dst/"], capture_output=True, text=True)
    rss = p.stderr.strip().splitlines()[-1]
    dbg = [l for l in p.stdout.splitlines() if l.startswith("fuzzy-tree:")]
    print(f"  {' '.join(opt) or '(baseline)':14s} {time.time()-t:7.2f}s  max RSS {int(rss)//1024} MB  {dbg[0] if dbg else ''}")
