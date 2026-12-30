#!/usr/bin/env bash
# Runs dori-dock-phone-devclient on the tailnet machine node1, which is not on the Mac's LAN.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
node=${QA_NODE:-node1}

usage() {
	cat >&2 <<'EOF'
usage: node1.sh COMMAND
  ping               tailscale ping -c 3 from this Mac
  run ARGS...        run dori-dock-phone-devclient ARGS on node1, copying it there first if needed; stdin is forwarded
  put FILE           copy FILE into that directory and print its path there, for send --attach
  cleanup            delete the directory on node1
EOF
	exit 64
}

remote() { ssh -o BatchMode=yes -o ConnectTimeout=15 "$node" "$@"; }

ping_node() {
	local output
	# tailscale ping exits non-zero when it has no direct path, even though the relay answered.
	output=$(tailscale ping -c 3 "$node" 2>&1 || true)
	printf '%s\n' "$output"
	[[ $output == *pong* ]] || die "$node did not answer"
}

# The recorded path goes into remote commands, including rm -rf, so it must be exactly what mktemp produces.
remote_dir() {
	local dir
	dir=$(<"$RUN_TMP/node1.dir")
	[[ $dir =~ ^/tmp/dori-dock-qa\.[A-Za-z0-9]{10}$ ]] || die "unexpected remote directory '$dir'"
	printf '%s\n' "$dir"
}

prepare() {
	local dir
	[[ ! -f $RUN_TMP/node1.dir ]] || return 0
	(cd "$repo_root/phone/daemon" && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
		go build -trimpath -o "$RUN_TMP/bin/dori-dock-phone-devclient-linux-amd64" ./cmd/dori-dock-phone-devclient)
	remote mktemp -d /tmp/dori-dock-qa.XXXXXXXXXX </dev/null >"$RUN_TMP/node1.dir.new"
	mv "$RUN_TMP/node1.dir.new" "$RUN_TMP/node1.dir"
	dir=$(remote_dir)
	scp -q -o BatchMode=yes -o ConnectTimeout=15 \
		"$RUN_TMP/bin/dori-dock-phone-devclient-linux-amd64" "$node:$dir/dori-dock-phone-devclient"
	note "copied dori-dock-phone-devclient to $node:$dir"
}

run() {
	local dir args
	prepare
	dir=$(remote_dir)
	printf -v args ' %q' "$@"
	remote "DORI_DOCK_PHONE_DEV=1 DORI_DOCK_PHONE_HOME=$dir $dir/dori-dock-phone-devclient$args"
}

put() {
	local dir name
	[[ -f $1 ]] || die "$1 is not a file"
	prepare
	dir=$(remote_dir)
	name=$(basename "$1")
	scp -q -o BatchMode=yes -o ConnectTimeout=15 "$1" "$node:$dir/$name"
	printf '%s\n' "$dir/$name"
}

cleanup() {
	local dir
	[[ -f $RUN_TMP/node1.dir ]] || return 0
	dir=$(remote_dir)
	remote "rm -rf $dir && test ! -e $dir"
	rm "$RUN_TMP/node1.dir"
	note "deleted $node:$dir"
}

(($# >= 1)) || usage
require_env
command=$1
shift
case $command in
ping) ping_node ;;
run)
	(($# >= 1)) || usage
	run "$@"
	;;
put)
	(($# == 1)) || usage
	put "$1"
	;;
cleanup) cleanup ;;
*) usage ;;
esac
