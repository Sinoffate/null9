#!/bin/sh
# Cuts this computer off from the test servers on it, or puts it back. Needs root.
# usage: cut_network.sh on|off <port of the Null9 server>
set -eu
case $1 in
on) change=-I ;;
off) change=-D ;;
*) exit 2 ;;
esac
for kind in tcp udp; do
    iptables "$change" INPUT -i lo -p "$kind" -m multiport \
        --ports "7880,7881,7882,3478,$2" -j DROP
done
