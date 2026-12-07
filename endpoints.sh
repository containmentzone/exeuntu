#!/bin/sh
# cyac-endpoints.service: copies the credential endpoints, which only root
# can read, to /run/cyac-pi/endpoints for ubuntu, whose pi adds the
# endpoints it lists (see pi-endpoints.ts). Without the credential, the
# copy goes too. The directory is root's, so the copy can't be sent
# elsewhere through a link, and the file is ubuntu's alone, since a line
# can hold a key.
set -eu
src=/run/cyac/credentials/endpoints
dir=/run/cyac-pi
if [ ! -e "$src" ]; then
	rm -f "$dir/endpoints"
	exit 0
fi
cmp -s "$src" "$dir/endpoints" && exit 0
install -d -m 0755 "$dir"
install -m 0600 -o ubuntu -g ubuntu "$src" "$dir/endpoints.new"
mv -f "$dir/endpoints.new" "$dir/endpoints"
