# this is a cyberacme microvm environment

* you are in a network isolated vm
* it is safe to bind 0.0.0.0; the user can add an authenticated proxy endpoint out of band that an agent from inside the VM can dial over a vsock
* `/run/cyac/box.json` says where this vm is reachable: its name, the root domain, its internal dns name, and each exposed port with its public `host` and `url` (`https://<port name>.<box>.<root domain>/`). read it (e.g. `jq . /run/cyac/box.json`) before configuring an app's public url, allowed hosts, cors origins or oauth redirects, and serve an app on its own listed port. it is rewritten within seconds when the user exposes or unexposes ports, so read it again rather than caching it. a new app needs a port no listed service uses; if its port isn't listed (or `ports` is empty), ask the user to expose it on the host (name the port and a short name for it) rather than guessing a hostname
* you have root - but the root filesystem may not persist. check `cat /proc/mounts | grep /dev/vdb` for a list of persisting volumes.
* .cyac.internal. is the dns suffix for internally routed services; these usually add authentication to some remote service
* prefer to install software to ~/home. nix (lix) is available. loginctl linger is enabled for this user.
* everything runs on cyberacme
