#!/usr/bin/env bash
# Install My Extension on a Haven mesh, from a computer that can SSH to the gate.
#
#   ./install.sh root@<gate> [<point mesh IP> ...]          install
#   ./install.sh --remove root@<gate> [<point mesh IP> ...] remove
#
# Points are reached by jumping through the gate, so this computer does not
# need to be on the mesh. Each node asks for its root password unless you use
# SSH keys. Safe to run again.
#
# Template: this example copies files/my-extension.sh to /usr/bin/my-extension
# on every node. Change NAME, then install_on, remove_on and check_on.
set -euo pipefail

cd "$(dirname "$0")"
NAME=my-extension

REMOVE=0
if [[ "${1:-}" == "--remove" ]]; then REMOVE=1; shift; fi
if [[ $# -lt 1 ]]; then
	sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'
	exit 1
fi
GATE="$1"; shift
POINTS=("$@")
SSH_OPTS=(-o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new)

gate() { ssh "${SSH_OPTS[@]}" "$GATE" "$@"; }
point() { local ip="$1"; shift; ssh "${SSH_OPTS[@]}" -o ProxyCommand="ssh ${SSH_OPTS[*]} -W %h:%p $GATE" "root@$ip" "$@"; }

# Each step runs on one node: "$@" is either `gate` or `point <ip>`.
install_on() {
	"$@" "cat > /usr/bin/$NAME.new && chmod 755 /usr/bin/$NAME.new && mv /usr/bin/$NAME.new /usr/bin/$NAME && sync" < "files/$NAME.sh"
}
remove_on() {
	"$@" "rm -f /usr/bin/$NAME && sync"
}
check_on() {
	"$@" "$NAME"
}

# Runs one step on the gate, then on each point.
each_node() {
	local ip
	echo "Gate ($GATE)"
	"$1" gate
	# ${POINTS[@]+...} keeps macOS's bash 3.2 happy when no points are given.
	for ip in ${POINTS[@]+"${POINTS[@]}"}; do
		echo "Point $ip"
		"$1" point "$ip"
	done
}

if [[ $REMOVE == 1 ]]; then
	each_node remove_on
	echo "Removed."
	exit 0
fi

each_node install_on
echo "Checking every node"
each_node check_on
echo "Installed."
