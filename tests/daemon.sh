#!/bin/bash
# Daemon receiver rules: daemon excludes are never candidates, and identical
# content is only adopted with -c.  Needs root (uid = root module) and port
# 28730 on 127.0.0.1.   R=/path/to/rsync testing/daemon.sh
P=${R:-rsync}
W=$(mktemp -d /tmp/ft-c3.XXXX); cd $W; mkdir -p mod/secret mod/old src/new
head -c 200000 /dev/urandom > mod/secret/key.bin; touch -d 2020-01-01 mod/secret/key.bin
head -c 200000 /dev/urandom > mod/old/pub.bin; touch -d 2020-01-01 mod/old/pub.bin
# client claims a file with the secret's size/mtime and name
head -c 200000 /dev/zero > src/new/key.bin; touch -d 2020-01-01 src/new/key.bin
cp -p mod/old/pub.bin src/new/pub.bin
cat > rsyncd.conf <<CONF
pid file = $W/rsyncd.pid
port = 28730
use chroot = no
uid = root
gid = root
[m]
  path = $W/mod
  read only = no
  exclude = /secret/
CONF
$P --daemon --config=$W/rsyncd.conf; sleep 1
echo "1) push to daemon, no -c: exact tier off, excluded dir never a candidate"
$P -a --no-whole-file --fuzzy-tree --stats src/ rsync://127.0.0.1:28730/m/ | grep -E "Literal"
cmp -s src/new/key.bin mod/new/key.bin && echo "   key.bin = client data (secret not used)" || echo "   key.bin WRONG"
cmp -s src/new/pub.bin mod/new/pub.bin && echo "   pub.bin OK"
rm -rf mod/new
echo "2) push to daemon with -c: exact tier allowed"
$P -a -c --fuzzy-tree --stats src/ rsync://127.0.0.1:28730/m/ | grep -E "Literal"
cmp -s src/new/pub.bin mod/new/pub.bin && echo "   pub.bin OK"
kill $(cat $W/rsyncd.pid); rm -rf $W
