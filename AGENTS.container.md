# this is a cyberacme microvm environment

* you are in a network isolated vm
* it is safe to bind 0.0.0.0; the user can add an authenticated proxy endpoint out of band that an agent from inside the VM can dial over a vsock
* `/run/cyac/box.json` contains routable hostnames for setting up allowed hostnames or CORS. this file is kept up to date when the user changes configuration, so read it every time you'd reference a value from memory.
* you have root - but the root filesystem may not persist. check `cat /proc/mounts | grep /dev/vdb` for a list of persisting volumes.
* .cyac.internal. is the dns suffix for internally routed services; these usually add authentication to some remote service
* prefer to install software to ~/home. nix (lix) is available. loginctl linger is enabled for this user.
* everything runs on cyberacme
