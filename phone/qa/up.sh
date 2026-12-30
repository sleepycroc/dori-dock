#!/usr/bin/env bash
# Starts dori-dock-phone-fakepush and dori-dock-phone if they are not running. Arguments after -- go to dori-dock-phone.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if (($# > 0)); then
	[[ $1 == -- ]] || die "usage: up.sh [-- PHONE_ARGS...]"
	shift
fi
require_env
umask 077

require_free_port() {
	local owner
	if owner=$(listeners "$1"); then
		printf '%s\n' "$owner" >&2
		die "port $1 is in use; stop that process or set $2 before sourcing env.sh"
	fi
}

start() {
	local name=$1
	shift
	nohup "$RUN_TMP/bin/$name" "$@" >>"$RUN_TMP/${name#dori-dock-}.log" 2>&1 </dev/null &
	printf '%s\n' "$!" >"$RUN_TMP/$name.pid"
}

require_alive() {
	server_pid "$1" >/dev/null && return
	tail -n 5 "$RUN_TMP/${1#dori-dock-}.log" >&2
	die "$1 exited; see $RUN_TMP/${1#dori-dock-}.log"
}

fakepush_ready() {
	require_alive dori-dock-phone-fakepush
	listeners "$DORI_DOCK_PHONE_FAKEPUSH_PORT" >/dev/null
}

daemon_ready() {
	require_alive dori-dock-phone
	[[ -S $DORI_DOCK_PHONE_HOME/admin.sock ]] && listeners "$DORI_DOCK_PHONE_PORT" >/dev/null
}

# Throwaway keys: fakepush checks no signatures, but the daemon refuses a push.json without valid keys.
write_push_config() {
	local url=https://127.0.0.1:$DORI_DOCK_PHONE_FAKEPUSH_PORT
	openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$DORI_DOCK_PHONE_HOME/apns.p8" 2>/dev/null
	openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$RUN_TMP/fcm.pem" 2>/dev/null
	jq -n --rawfile key "$RUN_TMP/fcm.pem" --arg url "$url" '{
		client_email: "push@dori-dock-qa.iam.gserviceaccount.com", private_key_id: "qa",
		private_key: $key, token_uri: "\($url)/token"
	}' >"$DORI_DOCK_PHONE_HOME/service-account.json"
	jq -n --arg url "$url" '{
		apns: {
			keyPath: "apns.p8", keyId: "QAKEY00001", teamId: "QATEAM0001",
			topic: "io.github.sleepycroc.dori-dock.ios", environment: "sandbox", baseURL: $url
		},
		fcm: {
			serviceAccountPath: "service-account.json", projectId: "dori-dock-qa",
			android: {apiKey: "qa-api-key", appId: "1:123456789012:android:abcdef0123456789", senderId: "123456789012"},
			baseURL: $url, tokenURL: "\($url)/token"
		}
	}' >"$DORI_DOCK_PHONE_HOME/push.json"
}

if pid=$(server_pid dori-dock-phone-fakepush); then
	note "dori-dock-phone-fakepush is already running (PID $pid)"
else
	require_free_port "$DORI_DOCK_PHONE_FAKEPUSH_PORT" DORI_DOCK_PHONE_FAKEPUSH_PORT
	start dori-dock-phone-fakepush --addr "127.0.0.1:$DORI_DOCK_PHONE_FAKEPUSH_PORT" \
		--record "$RUN_TMP/fakepush.jsonl" --cert-out "$RUN_TMP/fakepush.pem"
	wait_for 10 dori-dock-phone-fakepush fakepush_ready
	note "started dori-dock-phone-fakepush (PID $(server_pid dori-dock-phone-fakepush)), recording to $RUN_TMP/fakepush.jsonl"
fi

if pid=$(server_pid dori-dock-phone); then
	(($# == 0)) || die "dori-dock-phone is already running (PID $pid); run 'down.sh --daemon' before starting it with other options"
	note "dori-dock-phone is already running (PID $pid)"
	exit
fi
require_free_port "$DORI_DOCK_PHONE_PORT" DORI_DOCK_PHONE_PORT
[[ -f $DORI_DOCK_PHONE_HOME/push.json ]] || write_push_config

export DORI_DOCK_PHONE_DEV_PUSH_CA=$RUN_TMP/fakepush.pem
start dori-dock-phone --dock-bin "$DORI_DOCK_BIN" --home "$DORI_DOCK_PHONE_HOME" --port "$DORI_DOCK_PHONE_PORT" "$@"
wait_for 20 dori-dock-phone daemon_ready
note "started dori-dock-phone (PID $(server_pid dori-dock-phone)); log $RUN_TMP/phone.log"
listeners "$DORI_DOCK_PHONE_PORT" >&2
