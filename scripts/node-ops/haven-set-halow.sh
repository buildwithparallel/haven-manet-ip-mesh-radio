#!/bin/sh
#
# Change a Haven node's HaLow channel without rebooting.
# The script rolls back invalid channel/width combinations and explicitly
# reattaches the recreated mesh interface to BATMAN-adv.
#
# Usage: haven-set-halow CHANNEL HTMODE
# Example: haven-set-halow 27 HT10

set -u

CHANNEL="${1:-}"
HTMODE="${2:-}"

case "$CHANNEL" in
	''|*[!0-9]*)
		echo "Usage: $0 CHANNEL HT10|HT20|HT40|HT80" >&2
		exit 2
		;;
esac
if [ "$CHANNEL" -lt 1 ] || [ "$CHANNEL" -gt 51 ]; then
	echo "ERROR: channel must be between 1 and 51" >&2
	exit 2
fi
case "$HTMODE" in
	HT10|HT20|HT40|HT80) ;;
	*)
		echo "Usage: $0 CHANNEL HT10|HT20|HT40|HT80" >&2
		exit 2
		;;
esac

RADIO=""
for section in $(uci show wireless | awk -F'[.=]' '/=wifi-device/{print $2}'); do
	type=$(uci -q get "wireless.$section.type")
	band=$(uci -q get "wireless.$section.band")
	if [ "$type" = "morse" ] || [ "$band" = "s1g" ]; then
		RADIO="$section"
		break
	fi
done
[ -n "$RADIO" ] || {
	echo "ERROR: no Morse HaLow radio found" >&2
	exit 1
}

MESH_SECTION=""
for section in $(uci show wireless | awk -F'[.=]' '/=wifi-iface/{print $2}'); do
	device=$(uci -q get "wireless.$section.device")
	mode=$(uci -q get "wireless.$section.mode")
	if [ "$device" = "$RADIO" ] && [ "$mode" = "mesh" ]; then
		MESH_SECTION="$section"
		break
	fi
done
[ -n "$MESH_SECTION" ] || {
	echo "ERROR: no mesh interface is configured on $RADIO" >&2
	exit 1
}

HARDIF_NET=""
for network in $(uci -q get "wireless.$MESH_SECTION.network"); do
	if [ "$(uci -q get "network.$network.proto")" = "batadv_hardif" ]; then
		HARDIF_NET="$network"
		break
	fi
done
[ -n "$HARDIF_NET" ] || {
	echo "ERROR: $MESH_SECTION is not attached to a BATMAN hard-interface network" >&2
	exit 1
}

OLD_CHANNEL=$(uci -q get "wireless.$RADIO.channel")
OLD_HTMODE=$(uci -q get "wireless.$RADIO.htmode")

radio_ifname() {
	ubus call network.wireless status 2>/dev/null |
		jsonfilter -e "@.$RADIO.interfaces[0].ifname" 2>/dev/null
}

wait_for_radio_down() {
	n=0
	while [ "$n" -lt 20 ]; do
		up=$(ubus call network.wireless status 2>/dev/null |
			jsonfilter -e "@.$RADIO.up" 2>/dev/null)
		ifname=$(radio_ifname)
		if [ "$up" != "true" ] || [ -z "$ifname" ] ||
			! ip link show "$ifname" >/dev/null 2>&1; then
			return 0
		fi
		n=$((n + 1))
		sleep 1
	done
	return 1
}

wait_for_radio_up() {
	n=0
	while [ "$n" -lt 30 ]; do
		up=$(ubus call network.wireless status 2>/dev/null |
			jsonfilter -e "@.$RADIO.up" 2>/dev/null)
		ifname=$(radio_ifname)
		if [ "$up" = "true" ] && [ -n "$ifname" ] &&
			ip link show "$ifname" >/dev/null 2>&1; then
			echo "$ifname"
			return 0
		fi
		n=$((n + 1))
		sleep 1
	done
	return 1
}

activate() {
	# Explicit stop/start avoids the asynchronous wifi-reload race. Only the
	# HaLow radio is touched, so the client-access Wi-Fi remains available.
	wifi down "$RADIO" >/dev/null 2>&1 || return 1
	wait_for_radio_down || return 1
	wifi up "$RADIO" >/dev/null 2>&1 || return 1
	ifname=$(wait_for_radio_up) || return 1

	# netifd sometimes recreates the mesh point without adding it back to bat0.
	if ! batctl if 2>/dev/null |
		awk -v dev="$ifname:" '$1 == dev && $2 == "active" { found=1 } END { exit !found }'; then
		batctl if add "$ifname" >/dev/null 2>&1 || return 1
	fi

	echo "$ifname"
}

echo "Changing $RADIO from channel $OLD_CHANNEL/$OLD_HTMODE to $CHANNEL/$HTMODE..."
uci set "wireless.$RADIO.channel=$CHANNEL"
uci set "wireless.$RADIO.htmode=$HTMODE"
uci commit wireless

if IFNAME=$(activate); then
	echo "OK: $IFNAME is active in BATMAN-adv on channel $CHANNEL ($HTMODE)."
	if batctl n 2>/dev/null | awk 'NR > 2 { found=1 } END { exit !found }'; then
		echo "OK: at least one mesh neighbor is visible."
	else
		echo "NOTE: radio and BATMAN are active, but no neighbor is visible yet."
	fi
	exit 0
fi

echo "ERROR: channel $CHANNEL/$HTMODE did not produce an active BATMAN interface." >&2
echo "Rolling back to channel $OLD_CHANNEL/$OLD_HTMODE..." >&2
uci set "wireless.$RADIO.channel=$OLD_CHANNEL"
uci set "wireless.$RADIO.htmode=$OLD_HTMODE"
uci commit wireless
if IFNAME=$(activate); then
	echo "Rollback complete: $IFNAME is active on $OLD_CHANNEL/$OLD_HTMODE." >&2
else
	echo "CRITICAL: rollback could not restore the BATMAN interface; use local access to inspect the node." >&2
fi
exit 1
