#!/usr/bin/env bash
# Install Haven Console on a Haven mesh, from a computer that can SSH to the gate.
#
#   ./install.sh root@<gate> [<point mesh IP> ...]          install
#   ./install.sh --remove root@<gate> [<point mesh IP> ...] remove
#
# Every node gets the console (/usr/bin/haven-console) and the node agent
# (/www/cgi-bin/haven-node), so a phone opens the page on the node it joined.
# The page is https://<that-node>:8444 on every node. Port 8443 remains
# available for a node's aircraft map. Any
# node with an RTL-SDR plugged in also gets the SDR agent (/usr/bin/haven-sdr,
# port 8090) for the SDR tab; plug the SDR in before running this.
# Points are reached by jumping through the gate, so this computer does not
# need to be on the mesh. Each node asks for its root password unless you use
# SSH keys.
#
# On a small-flash Heltec, the installer adds the xz unpacker with opkg and
# stores a packed console that runs from RAM. No UCI, radio, firewall or key
# setting is changed.
set -euo pipefail

cd "$(dirname "$0")"
REMOVE=0
if [[ "${1:-}" == "--remove" ]]; then REMOVE=1; shift; fi
if [[ $# -lt 1 ]]; then
	sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
	exit 1
fi
GATE="$1"; shift
POINTS=("$@")
BIN=build/haven-console-linux-arm64
SDR_BIN=build/haven-sdr-linux-arm64
SSH_OPTS=(-o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new)

gate() { ssh "${SSH_OPTS[@]}" "$GATE" "$@"; }
point() { local ip="$1"; shift; ssh "${SSH_OPTS[@]}" -o ProxyCommand="ssh ${SSH_OPTS[*]} -W %h:%p $GATE" "root@$ip" "$@"; }

if [[ $REMOVE == 1 ]]; then
	echo "Removing from the gate ($GATE)"
	RM_SDR='/etc/init.d/haven-sdr stop 2>/dev/null; /etc/init.d/haven-sdr disable 2>/dev/null; rm -f /etc/init.d/haven-sdr /usr/bin/haven-sdr'
	gate "/etc/init.d/haven-console stop 2>/dev/null; /etc/init.d/haven-console disable 2>/dev/null; rm -f /etc/init.d/haven-console /usr/bin/haven-console /www/cgi-bin/haven-node; rm -rf /etc/haven-console; $RM_SDR"
	for ip in "${POINTS[@]}"; do
		echo "Removing from $ip"
		point "$ip" "/etc/init.d/haven-console stop 2>/dev/null; /etc/init.d/haven-console disable 2>/dev/null; rm -f /etc/init.d/haven-console /usr/bin/haven-console /www/cgi-bin/haven-node; rm -rf /etc/haven-console; $RM_SDR"
	done
	echo "Removed."
	exit 0
fi

if [[ ! -f "$BIN" ]]; then
	command -v go >/dev/null || { echo "Missing $BIN and Go is not installed to build it." >&2; exit 1; }
	echo "Building $BIN"
	GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o "$BIN" .
fi
if [[ ! -f "$SDR_BIN" ]]; then
	command -v go >/dev/null || { echo "Missing $SDR_BIN and Go is not installed to build it." >&2; exit 1; }
	echo "Building $SDR_BIN"
	GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o "$SDR_BIN" ./sdr-agent
fi

# Adds the SDR agent to a node that has an RTL-SDR and rtl_tcp. $1 runs a
# command on that node (gate or point <ip>).
HAS_SDR='lsusb 2>/dev/null | grep -q -i -E "0bda:283[28]|rtl28" && command -v rtl_tcp >/dev/null'
sdr_agent() {
	if "$@" "$HAS_SDR"; then
		echo "  RTL-SDR found: SDR agent"
		"$@" 'cat > /usr/bin/haven-sdr.new && chmod 755 /usr/bin/haven-sdr.new && mv /usr/bin/haven-sdr.new /usr/bin/haven-sdr && sync' < "$SDR_BIN"
		"$@" 'cat > /etc/init.d/haven-sdr && chmod 755 /etc/init.d/haven-sdr && /etc/init.d/haven-sdr enable && /etc/init.d/haven-sdr restart && sync' < init.d-haven-sdr
	fi
}

arch=$(gate 'uname -m')
if [[ "$arch" != "aarch64" ]]; then
	echo "The gate is $arch. The console is built for aarch64 (Raspberry Pi 4 or 5)." >&2
	exit 1
fi

echo "Gate ($GATE): agent and console"
gate 'cat > /www/cgi-bin/haven-node && chmod 755 /www/cgi-bin/haven-node && sync' < agent/haven-node.uc
gate 'cat > /usr/bin/haven-console.new && chmod 755 /usr/bin/haven-console.new && mv /usr/bin/haven-console.new /usr/bin/haven-console && sync' < "$BIN"
gate 'cat > /etc/init.d/haven-console && chmod 755 /etc/init.d/haven-console && /etc/init.d/haven-console enable && sync' < init.d-haven-console
sdr_agent gate

install_console() { # $1 is gate, or point <ip>
	local arch bin
	arch=$("$@" uname -m)
	case "$arch" in
		aarch64) bin="$BIN" ;;
		mips) bin="build/haven-console-linux-mipsle" ;;
		*) echo "  $arch has no console build; agent only" >&2; return 0 ;;
	esac
	if [[ ! -f "$bin" ]]; then
		echo "Building $bin"
		if [[ "$arch" == mips ]]; then
			GOOS=linux GOARCH=mipsle GOMIPS=softfloat CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o "$bin" .
		else
			GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o "$bin" .
		fi
	fi
	local need free
	need=$(wc -c < "$bin")
	free=$("$@" "df -k /overlay 2>/dev/null | awk 'NR==2 {print \$4}'")
	if [[ -z "$free" || "$free" -lt $((need / 1024 + 512)) ]]; then
		if [[ "$arch" == mips ]] && ! "$@" 'command -v xzcat >/dev/null'; then
			echo "  adding the xz unpacker for the packed console"
			if ! "$@" 'opkg update >/tmp/haven-opkg-update.log 2>&1 || true; opkg install xz'; then
				echo "  xz could not be installed; agent only" >&2
				return 0
			fi
		fi
		if [[ "$arch" != mips ]] || ! "$@" 'command -v xzcat >/dev/null'; then
			echo "  not enough flash for the console ($need bytes, ${free:-0}K free); agent only" >&2
			return 0
		fi
		local packed="$bin.xz"
		xz -9 -c "$bin" > "$packed"
		need=$(wc -c < "$packed")
		if [[ "$free" -lt $((need / 1024 + 512)) ]]; then
			echo "  not enough flash for the packed console ($need bytes, ${free}K free); agent only" >&2
			return 0
		fi
		echo "  limited flash: storing the packed console and unpacking it to RAM at boot"
		"$@" 'mkdir -p /etc/haven-console; cat > /etc/haven-console/haven-console.xz; rm -f /usr/bin/haven-console; sync' < "$packed"
	else
		"$@" 'cat > /usr/bin/haven-console.new && chmod 755 /usr/bin/haven-console.new && mv /usr/bin/haven-console.new /usr/bin/haven-console && rm -f /etc/haven-console/haven-console.xz && sync' < "$bin"
	fi
	"$@" 'cat > /etc/init.d/haven-console && chmod 755 /etc/init.d/haven-console && sync' < init.d-haven-console
	"$@" '/etc/init.d/haven-console enable && /etc/init.d/haven-console restart'
}

for ip in "${POINTS[@]}"; do
	echo "Point $ip: agent and console"
	point "$ip" 'cat > /www/cgi-bin/haven-node && chmod 755 /www/cgi-bin/haven-node && sync' < agent/haven-node.uc
	install_console point "$ip"
	sdr_agent point "$ip"
done

mesh_ip=$(gate "ip -4 -o addr show br-ahwlan 2>/dev/null | awk '{print \$4}' | cut -d/ -f1")
gate_port=$(gate 'cat /etc/haven-console/port 2>/dev/null || echo 8444')
node_csv="$mesh_ip"
for ip in "${POINTS[@]}"; do
	node_csv="${node_csv:+$node_csv,}$ip"
done
gate "mkdir -p /etc/haven-console; printf '%s\n' '$node_csv' > /etc/haven-console/nodes; rm -f /etc/haven-console/talk-upstream"
for ip in "${POINTS[@]}"; do
	point "$ip" "mkdir -p /etc/haven-console; printf '%s\n' '$node_csv' > /etc/haven-console/nodes; printf '%s\n' 'https://$mesh_ip:$gate_port' > /etc/haven-console/talk-upstream; /etc/init.d/haven-console restart"
done

# Start the console last: an address that does not answer as a node is
# skipped for 10 minutes, so it must not probe points before their agents exist.
echo "Starting the console"
gate '/etc/init.d/haven-console restart'

echo "Checking"
sleep 4
gate 'wget -q -T 3 -O - http://127.0.0.1/cgi-bin/haven-node | grep -q "\"k\": \"node\"" && echo "  gate agent: ok" || echo "  gate agent: NO ANSWER"'
for ip in "${POINTS[@]}"; do
	gate "wget -q -T 3 -O - http://$ip/cgi-bin/haven-node | grep -q '\"k\": \"node\"' && echo '  $ip agent: ok' || echo '  $ip agent: NO ANSWER'"
done
gate 'wget -q --no-check-certificate -T 3 -O - https://127.0.0.1:8444/api/mesh >/dev/null && echo "  console: ok" || echo "  console: NO ANSWER (logread -e haven-console)"'
echo
echo "Open https://${mesh_ip:-<gate mesh IP>}:8444 from a phone on the gate's Wi-Fi."
echo "A phone on another node opens that node's address on the same port."
