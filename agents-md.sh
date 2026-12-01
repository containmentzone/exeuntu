#!/bin/bash
# Copies the image's AGENTS.md from /usr/local/share/cyac into the home if
# the home has none. It is a copy, not a link, since the file is the user's
# to edit. The image runs it for its home; run it in a home from an older
# image, which has none.
set -eu

src=/usr/local/share/cyac/AGENTS.md
dst="$HOME/AGENTS.md"

if [ ! -e "$dst" ] && [ ! -L "$dst" ]; then
	cp "$src" "$dst"
	echo "copied $src to $dst"
fi
