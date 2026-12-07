#!/bin/sh
# cyac-tailscale-up.service: `tailscale up` with the host's auth key if
# tailscaled is logged out.
set -eu
key=/run/cyac/credentials/tailscale-authkey
# tailscaled says NoState until it has read its state.
for _ in $(seq 30); do
	state="$(tailscale status --json 2>/dev/null | jq -r .BackendState)" || state=
	case "$state" in
	"" | NoState) sleep 1 ;;
	*) break ;;
	esac
done
case "$state" in
NeedsLogin) ;;
"" | NoState)
	# The next write of the key starts this again.
	echo "tailscaled is not ready; trying again when the key is next written" >&2
	exit 1
	;;
*)
	echo "tailscaled is $state; not logging in"
	exit 0
	;;
esac
exec tailscale up --auth-key="file:$key"
