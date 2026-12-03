#!/bin/sh
#
# Haven Gate - Gateway Node Setup Script
# Configures basic mesh networking with internet sharing
#
# Usage: sh setup-haven-gate.sh
#

set -e

#═══════════════════════════════════════════════════════════════════════════════
# CONFIGURATION - Modify these values as needed
#═══════════════════════════════════════════════════════════════════════════════

# Node identity
HOSTNAME="green"
ROOT_PASSWORD="havengreen"

# Mesh network settings
MESH_ID="haven"
MESH_KEY="havenmesh"
MESH_IP="10.41.0.1"           # Initial IP; openmanetd may reassign after boot
MESH_NETMASK="255.255.0.0"

# HaLow radio settings (802.11ah)
HALOW_CHANNEL="27"        # US channel 27 = 915.5 MHz
HALOW_HTMODE="HT10"       # HT10=1MHz, HT20=2MHz, HT40=4MHz, HT80=8MHz

# WiFi AP settings
WIFI_2GHZ_SSID="green"
WIFI_2GHZ_KEY="greengreen"
WIFI_2GHZ_CHANNEL="6"

WIFI_5GHZ_SSID="green-5ghz"
WIFI_5GHZ_KEY="green-5ghz"
WIFI_5GHZ_CHANNEL="36"

# DHCP settings for mesh clients
DHCP_START="100"
DHCP_LIMIT="16"
DHCP_LEASETIME="12h"

#═══════════════════════════════════════════════════════════════════════════════
# SCRIPT START
#═══════════════════════════════════════════════════════════════════════════════

echo "═══════════════════════════════════════════════════════════════════"
echo "  Haven Gate Setup - Mesh Gateway Node"
echo "═══════════════════════════════════════════════════════════════════"
echo ""

if [ ! -f /etc/openwrt_release ]; then
    echo "ERROR: This script must be run on OpenWrt/OpenMANET"
    exit 1
fi

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
if [ -f "$SCRIPT_DIR/../node-ops/haven-set-halow.sh" ]; then
    cp "$SCRIPT_DIR/../node-ops/haven-set-halow.sh" /usr/sbin/haven-set-halow
    chmod 755 /usr/sbin/haven-set-halow
fi

echo "[1/7] Setting hostname and password..."
uci set system.@system[0].hostname="$HOSTNAME"
uci commit system
(echo "$ROOT_PASSWORD"; echo "$ROOT_PASSWORD") | passwd root

echo "[2/7] Configuring HaLow mesh radio (802.11ah)..."
HALOW_RADIO=$(uci show wireless | grep "morse" | head -1 | cut -d. -f2)
if [ -z "$HALOW_RADIO" ]; then
    echo "WARNING: No HaLow radio found, skipping"
else
    echo "  Found HaLow radio: $HALOW_RADIO"
    uci set wireless.$HALOW_RADIO.disabled='0'
    uci set wireless.$HALOW_RADIO.channel="$HALOW_CHANNEL"
    uci set wireless.$HALOW_RADIO.htmode="$HALOW_HTMODE"

    HALOW_IFACE=$(uci show wireless | grep "wireless\..*\.device='$HALOW_RADIO'" | head -1 | cut -d. -f2)
    if [ -z "$HALOW_IFACE" ]; then
        HALOW_IFACE="mesh_halow"
        uci set wireless.$HALOW_IFACE=wifi-iface
    fi

    uci set wireless.$HALOW_IFACE.device="$HALOW_RADIO"
    uci set wireless.$HALOW_IFACE.mode='mesh'
    uci set wireless.$HALOW_IFACE.mesh_id="$MESH_ID"
    uci set wireless.$HALOW_IFACE.encryption='sae'
    uci set wireless.$HALOW_IFACE.key="$MESH_KEY"
    uci set wireless.$HALOW_IFACE.network='batmesh'
    uci set wireless.$HALOW_IFACE.mesh_fwding='0'
    uci set wireless.$HALOW_IFACE.beacon_int='1000'

    # batmesh — binds the HaLow wlan to bat0 as a hard interface
    uci set network.batmesh=interface
    uci set network.batmesh.proto='batadv_hardif'
    uci set network.batmesh.master='bat0'
fi

echo "[3/7] Configuring 2.4GHz access point..."
USB_2G_RADIO=""
ONBOARD_2G_RADIO=""
for r in $(uci show wireless | grep "=wifi-device" | cut -d. -f2 | cut -d= -f1); do
    band=$(uci get wireless.$r.band 2>/dev/null)
    path=$(uci get wireless.$r.path 2>/dev/null)
    [ "$band" != "2g" ] && continue
    case "$path" in
        *usb*) USB_2G_RADIO="$r" ;;
        *)     ONBOARD_2G_RADIO="$r" ;;
    esac
done

if [ -n "$USB_2G_RADIO" ]; then
    WIFI2_RADIO="$USB_2G_RADIO"
    echo "  Detected Panda USB adapter: $WIFI2_RADIO"
    for r in $(uci show wireless | grep "=wifi-device" | cut -d. -f2 | cut -d= -f1); do
        path=$(uci get wireless.$r.path 2>/dev/null)
        type=$(uci get wireless.$r.type 2>/dev/null)
        [ "$type" = "morse" ] && continue
        case "$path" in *usb*) continue ;; esac
        uci set wireless.$r.disabled='1'
        echo "  Disabled onboard radio: $r"
    done
elif [ -n "$ONBOARD_2G_RADIO" ]; then
    WIFI2_RADIO="$ONBOARD_2G_RADIO"
    echo "  No USB adapter found — using onboard radio: $WIFI2_RADIO"
    echo "  NOTE: onboard radio is less reliable (drops in and out). A Panda USB adapter is recommended."
else
    echo "  WARNING: No 2.4GHz radio found — skipping client AP."
fi

if [ -n "$WIFI2_RADIO" ]; then
    uci set wireless.$WIFI2_RADIO.disabled='0'
    uci set wireless.$WIFI2_RADIO.channel="$WIFI_2GHZ_CHANNEL"
    uci set wireless.$WIFI2_RADIO.htmode='HT20'
    uci set wireless.$WIFI2_RADIO.country='US'

    # Delete all existing AP ifaces on this radio and create a clean one
    for iface in $(uci show wireless | grep "wireless\..*\.device='$WIFI2_RADIO'" | grep -v mesh | cut -d. -f2); do
        uci delete wireless.$iface 2>/dev/null || true
    done
    uci set wireless.ap_2ghz=wifi-iface
    uci set wireless.ap_2ghz.device="$WIFI2_RADIO"
    uci set wireless.ap_2ghz.mode='ap'
    uci set wireless.ap_2ghz.ssid="$WIFI_2GHZ_SSID"
    uci set wireless.ap_2ghz.encryption='sae'
    uci set wireless.ap_2ghz.key="$WIFI_2GHZ_KEY"
    uci set wireless.ap_2ghz.network='ahwlan'
    echo "  2.4GHz AP configured: SSID=$WIFI_2GHZ_SSID"
fi

echo "[4/7] Configuring 5GHz access point..."
if [ -n "$USB_2G_RADIO" ]; then
    echo "  Panda USB adapter present — skipping onboard 5GHz (already disabled above)"
else
    WIFI5_RADIO=$(uci show wireless | grep "\.band='5g'" | head -1 | cut -d. -f2)
    if [ -z "$WIFI5_RADIO" ]; then
        echo "  WARNING: No 5GHz radio found, skipping"
    else
        echo "  Found 5GHz radio: $WIFI5_RADIO"
        uci set wireless.$WIFI5_RADIO.disabled='0'
        uci set wireless.$WIFI5_RADIO.channel="$WIFI_5GHZ_CHANNEL"
        uci set wireless.$WIFI5_RADIO.htmode='VHT80'

        WIFI5_IFACE=$(uci show wireless | grep "wireless\..*\.device='$WIFI5_RADIO'" | grep -v mesh | head -1 | cut -d. -f2)
        if [ -z "$WIFI5_IFACE" ]; then
            WIFI5_IFACE="ap_5ghz"
            uci set wireless.$WIFI5_IFACE=wifi-iface
        fi

        uci set wireless.$WIFI5_IFACE.device="$WIFI5_RADIO"
        uci set wireless.$WIFI5_IFACE.mode='ap'
        uci set wireless.$WIFI5_IFACE.ssid="$WIFI_5GHZ_SSID"
        uci set wireless.$WIFI5_IFACE.encryption='psk2'
        uci set wireless.$WIFI5_IFACE.key="$WIFI_5GHZ_KEY"
        uci set wireless.$WIFI5_IFACE.network='ahwlan'
    fi
fi

echo "[5/7] Configuring bridge and BATMAN-adv..."
uci set network.ahwlan=interface
uci set network.ahwlan.proto='static'
uci set network.ahwlan.ipaddr="$MESH_IP"
uci set network.ahwlan.netmask="$MESH_NETMASK"
uci set network.ahwlan.delegate='0'
# NOTE: Do NOT set network.ahwlan.type='bridge' — it auto-creates anonymous
# bridge devices that conflict with our explicit ahwlan_dev definition.
# Gate must NEVER have a gateway on ahwlan — it IS the mesh gateway.
# A gateway here would create a default route into the mesh instead of
# out via eth0 to the upstream router, breaking internet for all clients.
uci delete network.ahwlan.gateway 2>/dev/null || true
uci delete network.ahwlan.dns 2>/dev/null || true

uci set network.bat0=interface
uci set network.bat0.proto='batadv'
uci set network.bat0.routing_algo='BATMAN_V'
uci set network.bat0.aggregated_ogms='1'
uci set network.bat0.gw_mode='server'
uci set network.bat0.orig_interval='1000'

uci set network.ahwlan.device='br-ahwlan'

# Remove anonymous bridge devices for br-ahwlan — these conflict with the
# named ahwlan_dev and cause bat0 to be left out of the bridge.
i=0
while uci get network.@device[$i] >/dev/null 2>&1; do
    dev_name=$(uci get network.@device[$i].name 2>/dev/null)
    if [ "$dev_name" = "br-ahwlan" ]; then
        echo "  Removing conflicting anonymous device[$i] for br-ahwlan"
        uci delete network.@device[$i]
        continue
    fi
    i=$((i + 1))
done

# Named bridge device with bat0 — explicit ports list (not add_list, to avoid dupes)
uci set network.ahwlan_dev=device
uci set network.ahwlan_dev.name='br-ahwlan'
uci set network.ahwlan_dev.type='bridge'
uci delete network.ahwlan_dev.ports 2>/dev/null || true
uci add_list network.ahwlan_dev.ports='bat0'
uci commit network

echo "[6/7] Configuring DHCP server..."
uci set dhcp.ahwlan=dhcp
uci set dhcp.ahwlan.interface='ahwlan'
uci set dhcp.ahwlan.ignore='0'
uci set dhcp.ahwlan.start="$DHCP_START"
uci set dhcp.ahwlan.limit="$DHCP_LIMIT"
uci set dhcp.ahwlan.leasetime="$DHCP_LEASETIME"
uci set dhcp.ahwlan.force='1'
uci commit dhcp

echo "[7/7] Configuring firewall and NAT..."
# ahwlan goes in the lan zone (zone[0]) alongside eth0, which already has
# masq='1' — that's what NATs mesh traffic out to the upstream router.
# zone[1] is wan but has no interface on this OpenMANET image, so don't touch it.
uci add_list firewall.@zone[0].network='ahwlan' 2>/dev/null || true
uci set firewall.@zone[0].masq='1'
uci set firewall.@zone[0].mtu_fix='1'
uci commit firewall

uci commit wireless

echo ""
echo "═══════════════════════════════════════════════════════════════════"
echo "  Haven Gate Setup Complete!"
echo "═══════════════════════════════════════════════════════════════════"
echo ""
echo "  Hostname:     $HOSTNAME"
echo "  Mesh IP:      $MESH_IP"
echo "  2.4GHz SSID:  $WIFI_2GHZ_SSID"
if [ -n "$USB_2G_RADIO" ]; then
    echo "  5GHz:         disabled (Panda USB active — re-enable in LuCI if needed)"
else
    echo "  5GHz SSID:    $WIFI_5GHZ_SSID"
fi
echo "  Mesh ID:      $MESH_ID"
echo ""
echo "  Optional next steps after reboot:"
echo "    - Install Reticulum:  sh setup-reticulum.sh"
echo "    - Install ATAK bridge: sh setup-cot-bridge.sh"
echo ""
echo "═══════════════════════════════════════════════════════════════════"
echo ""
echo "  Rebooting in 5 seconds..."
sleep 5
reboot -f
