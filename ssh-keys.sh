#!/bin/sh
# cyac-ssh-keys.service: adds each key of the credential ssh-authorized-keys
# to ubuntu's ~/.ssh/authorized_keys unless a line there is that key
# already. It only adds: a key taken off the credential stays until
# someone removes it from the file.
set -eu
keys=/run/cyac/credentials/ssh-authorized-keys
# As ubuntu, so the home's files stay ubuntu's and a link there can't point
# root's writes elsewhere. The keys come on stdin: ubuntu can't read them.
runuser -u ubuntu -- sh -eu -c '
	umask 077
	mkdir -p ~/.ssh
	touch ~/.ssh/authorized_keys
	while IFS= read -r key || [ -n "$key" ]; do
		case "$key" in "" | "#"*) continue ;; esac
		if ! grep -qxF -- "$key" ~/.ssh/authorized_keys; then
			# A file without a final newline would join the key to its last line.
			if [ -s ~/.ssh/authorized_keys ] && [ "$(tail -c 1 ~/.ssh/authorized_keys)" != "" ]; then
				echo >>~/.ssh/authorized_keys
			fi
			printf "%s\n" "$key" >>~/.ssh/authorized_keys
			echo "added a key"
		fi
	done
' <"$keys"
