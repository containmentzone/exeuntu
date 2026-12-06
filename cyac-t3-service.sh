#!/bin/bash
# Sets up T3 Code's own background service (`t3 service install`) for the
# login user, once, from cyac-t3-setup.service: it needs the running user
# manager, so it can't happen at build time. The service runs its own copy of
# T3 in ~/.t3/runtime, and from then on T3 manages it: `t3 service status`,
# `t3 update`.
set -euo pipefail

home="${T3CODE_HOME:-$HOME/.t3}"
version="$(t3 --version)"
version="${version#t3 v}"

# Copy the image's build where `t3 service install` looks for it, so it
# doesn't download the same release again. The marker is what T3 itself
# writes once a download is complete.
runtime="$home/runtime/versions/$version"
if [ ! -e "$runtime" ]; then
	mkdir -p "$(dirname "$runtime")"
	cp -a /usr/local/lib/t3code "$runtime.cyac-copy"
	echo "$version" > "$runtime.cyac-copy/.install-complete"
	mv "$runtime.cyac-copy" "$runtime"
fi

# All interfaces on port 3773, so the cyac proxy reaches it at the box's
# address. Only where service.env doesn't set them yet, so the user's own
# choices stay.
env="$home/service.env"
touch "$env"
grep -q '^T3CODE_HOST=' "$env" || echo 'T3CODE_HOST=0.0.0.0' >> "$env"
grep -q '^T3CODE_PORT=' "$env" || echo 'T3CODE_PORT=3773' >> "$env"

t3 service install
