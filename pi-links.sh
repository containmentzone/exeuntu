#!/bin/bash
# Links the image's pi files in /usr/local/share/exeuntu/pi into
# ~/.pi/agent, so they follow the image although the home is a volume. The
# image runs it for its home; run it in a home from an older image, which
# has copies instead. A file in the way is kept as <name>.bak (pi loads
# only .ts and .js extensions).
set -eu

share=/usr/local/share/exeuntu/pi
agent="$HOME/.pi/agent"

for f in extensions/pi-endpoints.ts endpoint-presets.json; do
	dst="$agent/$f"
	mkdir -p "$(dirname "$dst")"
	if [ -e "$dst" ] && [ ! -L "$dst" ]; then
		mv "$dst" "$dst.bak"
		echo "kept $dst as $dst.bak"
	fi
	ln -sfn "$share/$f" "$dst"
	echo "$dst -> $share/$f"
done
