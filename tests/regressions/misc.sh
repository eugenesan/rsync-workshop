#!/bin/bash
R=${R:-rsync}
W=$(mktemp -d /tmp/ft-r4.XXXX); cd $W
echo "G) name-similarity fallback picks unrelated files"
mkdir -p src/docs dst/old
head -c 100000 /dev/urandom > src/docs/report.txt
head -c 150000 /dev/urandom > dst/old/zzz.bin          # unrelated name and data
head -c 120000 /dev/urandom > dst/old/photo.jpg
$R -a --no-whole-file --fuzzy-tree --info=copy1 --stats src/ dst/ | grep -E "tree basis|Literal"

echo "H) two candidates for one new file: exact match staged first, then overwritten?"
rm -rf src dst; mkdir -p src/n dst/a dst/b
head -c 300000 /dev/urandom > src/n/data.bin; touch -d 2021-01-01 src/n/data.bin
cp -p src/n/data.bin dst/b/data.bin                   # exact size+mtime+name match
head -c 290000 /dev/urandom > dst/a/data.bix           # similar name, unrelated data
$R -a --no-whole-file --fuzzy-tree --info=copy1 --stats src/ dst/ | grep -E "tree basis|Literal"
rm -rf dst/n
echo "   ...with --delete:"
$R -a --no-whole-file --delete --fuzzy-tree --info=copy1 --stats src/ dst/ | grep -E "tree basis|Literal"

echo "I) -rt (no -p): new directory created by staging gets 0700"
rm -rf src dst; mkdir -p src/newdir dst/old; head -c 100000 /dev/urandom > src/newdir/f.bin; cp -p src/newdir/f.bin dst/old/f.bin
chmod 755 src/newdir
umask 022
$R -rt --no-whole-file --fuzzy-tree -i src/ dst/
stat -c '   %a %n' dst/newdir
rm -rf dst/newdir; mkdir -p dst/old; cp -p src/newdir/f.bin dst/old/f.bin
$R -rt --no-whole-file -i src/ dst/ >/dev/null; stat -c '   without option: %a %n' dst/newdir

echo "J) dst symlink where src has a directory"
rm -rf src dst /tmp/ft-outside; mkdir -p src/b dst/old /tmp/ft-outside
head -c 100000 /dev/urandom > src/b/payload.bin; cp -p src/b/payload.bin dst/old/payload.bin
ln -s /tmp/ft-outside dst/b
$R -a --no-whole-file --fuzzy-tree --info=copy1 src/ dst/
echo "   outside dir now contains:"; find /tmp/ft-outside -printf '   %p\n'
ls -la dst/ | sed 's/^/   /'
