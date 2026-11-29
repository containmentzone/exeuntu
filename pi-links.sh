#!/bin/bash
# Links the image's pi files in /usr/local/share/cyac/pi into
# ~/.pi/agent, so they follow the image although the home is a volume, and
# copies the endpoints list there if there is none, since that one is the
# user's to edit. The image runs it for its home; run it in a home from an
# older image, which has copies instead. A file in the way is kept as
# <name>.bak (pi loads only .ts and .js extensions); an older .bak is kept
# as .bak.~N~.
set -eu

share=/usr/local/share/cyac/pi
agent="$HOME/.pi/agent"

for f in extensions/pi-endpoints.ts endpoint-presets.json; do
	dst="$agent/$f"
	mkdir -p "$(dirname "$dst")"
	if [ -e "$dst" ] && [ ! -L "$dst" ]; then
		mv --backup=numbered "$dst" "$dst.bak"
		echo "kept $dst as $dst.bak"
	fi
	ln -sfn "$share/$f" "$dst"
	echo "$dst -> $share/$f"
done

if [ ! -e "$agent/endpoints" ] && [ ! -L "$agent/endpoints" ]; then
	cp "$share/endpoints" "$agent/endpoints"
	echo "copied $share/endpoints to $agent/endpoints"
fi
