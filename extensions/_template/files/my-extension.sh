#!/bin/sh
# Example extension command. Prints this node's name, its mesh address and how
# many BATMAN-adv neighbors it hears. Read-only: it changes nothing.
name=$(uci -q get system.@system[0].hostname || cat /proc/sys/kernel/hostname)
addr=$(uci -q get network.ahwlan.ipaddr)
neighbors=$(batctl n -H 2>/dev/null | grep -c .)
echo "$name  ${addr:-no mesh address}  ${neighbors:-0} BATMAN-adv neighbor(s)"
