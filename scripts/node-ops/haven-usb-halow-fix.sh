#!/bin/sh
#
# Let a USB HaLow radio (Morse Micro) work in any USB port on a Haven 2 / Pi 5 node.
#
# Bug: the firmware's /lib/wifi/morse.sh (netifd-morse) skips the Morse radio
# whenever the configured USB path no longer matches a radio, including when
# the only radio just moved to another USB port. The wireless config keeps the
# old path, so LuCI and netifd never bring the radio up on the new port.
# Fix: skip only when the old path still belongs to a different Morse radio
# that is present. Otherwise update the path, as the script already intends.
#
# Run once on the node. Safe to re-run. A firmware upgrade replaces the file,
# so run it again afterwards unless the new firmware already has the fix.
#
# Usage: wget -O- https://raw.githubusercontent.com/buildwithparallel/haven-manet-ip-mesh-radio/main/scripts/node-ops/haven-usb-halow-fix.sh | sh

set -u

F=/lib/wifi/morse.sh
BAK=/root/morse.sh.orig
BROKEN='if [ "$phy" != "$dev" ]; then'
FIXED='if [ -n "$phy" ] && [ "$phy" != "$dev" ]; then'

if [ ! -f "$F" ]; then
	echo "No $F: this firmware has no Morse USB detect script. Nothing to do."
	exit 0
fi

if grep -qF "$FIXED" "$F"; then
	echo "Already fixed: $F"
else
	n=$(grep -cF "$BROKEN" "$F")
	if [ "$n" != "1" ]; then
		echo "ERROR: expected the known line once in $F, found $n. Nothing changed." >&2
		exit 1
	fi
	cp "$F" "$BAK"
	sed -i 's/if \[ "\$phy" != "\$dev" \]; then/if [ -n "$phy" ] \&\& [ "$phy" != "$dev" ]; then/' "$F"
	if ! sh -n "$F" || ! grep -qF "$FIXED" "$F"; then
		cp "$BAK" "$F"
		echo "ERROR: patch did not apply cleanly. Restored the original." >&2
		exit 1
	fi
	echo "Fixed $F (original saved to $BAK)"
fi

# If the radio already sits on a new port, update its path and bring it up now.
DEV=$(uci -q show wireless | sed -n "s/^wireless\.\([^.]*\)\.type='morse'$/\1/p" | head -1)
if [ -z "$DEV" ]; then
	echo "No Morse radio configured yet. Plug in the HaLow radio; it will be detected."
	exit 0
fi
before=$(uci -q get "wireless.$DEV.path")
wifi config
after=$(uci -q get "wireless.$DEV.path")
if [ "$before" != "$after" ]; then
	echo "Updated $DEV path for the new USB port. Restarting Wi-Fi."
	wifi reload
fi
echo "Done. The HaLow radio now works in any USB port. After moving it, give it about 10 seconds and refresh LuCI."
