#!/bin/sh
# Cuts this computer off from the test servers on it, or puts it back. Needs root.
# With "direct", it cuts everything that two devices in one test send each other directly.
# usage: cut_network.sh on|off <port of the Null9 server>|direct
set -eu
case $1 in
on) change=-I ;;
off) change=-D ;;
*) exit 2 ;;
esac
if [ "$2" = direct ]; then
    # The media library uses these ports, and names are looked up on a lower one.
    for program in iptables ip6tables; do
        "$program" "$change" INPUT -i lo -p udp --dport 1024: --sport 1024: -j DROP
    done
    exit
fi
for kind in tcp udp; do
    iptables "$change" INPUT -i lo -p "$kind" -m multiport \
        --ports "7880,7881,7882,3478,$2" -j DROP
done
