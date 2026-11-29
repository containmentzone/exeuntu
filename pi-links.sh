#!/bin/bash
# Turns copies of the image's pi files in ~/.pi/agent into links to
# /usr/local/share/exeuntu/pi, so they follow the image. A new home gets the
# links from the image; a home from an image older than that has copies,
# which the home volume keeps across reseeds. pi.service runs this first.
#
# Only a copy that is byte for byte one an earlier image shipped is
# replaced. An edited copy is the user's and stays, as does a missing one.
set -eu

share=/usr/local/share/exeuntu/pi
agent="$HOME/.pi/agent"

# sha256 and path of every copy an earlier image put in the home.
shipped='2463e89c2d2628d1fbdea9e867c06903ac7d9cd1a6797315e0488ed3960d32c1 extensions/pi-endpoints.ts
b1dad367da3778fd1a62d8ad347be4e8623d13e92c1fe53c039819b9d79f24c5 extensions/pi-endpoints.ts
c633dd12e0220abbfbbb6bdca752a0cd16b4b11e62deb7e71876b077aca04f00 extensions/pi-endpoints.ts
61b016d3ba58aec94ce3837169f97e7d4bfe4d47482f0fa124ebf43a443f4bf2 endpoint-presets.json'

for f in extensions/pi-endpoints.ts endpoint-presets.json; do
	dst="$agent/$f"
	if [ -L "$dst" ] || [ ! -f "$dst" ]; then
		continue
	fi
	sum="$(sha256sum < "$dst" | cut -d' ' -f1)"
	if grep -qxF "$sum $f" <<< "$shipped"; then
		ln -sfn "$share/$f" "$dst"
		echo "pi-links: $dst now links to $share/$f"
	else
		echo "pi-links: $dst is edited, leaving it; ln -sf $share/$f $dst follows the image"
	fi
done
