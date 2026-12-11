# syntax=docker/dockerfile:1

# A general-purpose Ubuntu 26.04 dev box that boots systemd as PID 1, forked
# from exe.dev's exeuntu with the exe.dev-specific parts removed.
#
# Two images: `minimal` is the box alone, a base for other images; `full`
# (the default target) adds the pi coding agent, its add-ons, Claude Code,
# the Antigravity CLI, T3 Code and ~/AGENTS.md on top of it.

FROM docker.io/library/ubuntu:26.04 AS minimal

SHELL ["/bin/bash", "-euxo", "pipefail", "-c"]

RUN apt-get update && \
	# Pull in fixes for packages already in the base layer.
	DEBIAN_FRONTEND=noninteractive apt-get -y \
		-o Dpkg::Options::=--force-confold \
		-o Dpkg::Options::=--force-confdef \
		dist-upgrade && \
	DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
		systemd systemd-sysv dbus dbus-user-session libpam-systemd \
		ca-certificates curl wget gnupg locales sudo less file tree xz-utils \
		nano vim-nox neovim git jq ripgrep sqlite3 unzip rsync man-db manpages \
		build-essential make golang-go python3-pip python-is-python3 pipx \
		iproute2 iputils-ping net-tools netcat-openbsd socat openssh-client \
		openssh-server lsof psmisc procps htop btop ncdu tmux libcap2-bin bubblewrap \
		docker.io docker-buildx docker-compose-v2 && \
	locale-gen en_US.UTF-8 && \
	# openssh-server creates host keys at install. Delete them in this same
	# layer, so no image layer carries keys that every box would share;
	# each box generates its own at boot (see sshd-keygen below).
	rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub && \
	# Allow non-root users to use ping without sudo.
	setcap cap_net_raw=+ep /usr/bin/ping && \
	# The base image ships this to stop services starting during the build;
	# at runtime systemd is in charge.
	rm -f /usr/sbin/policy-rc.d && \
	rm -rf /var/lib/apt/lists/*

ARG GH_VERSION=2.97.0
RUN --mount=type=bind,source=install-gh.sh,target=/tmp/install-gh.sh \
	bash /tmp/install-gh.sh "${GH_VERSION}" && \
	gh --version

# Tailscale from its own apt repository, for this release's codename. The
# image enables tailscaled but never logs in: run `sudo tailscale up` in the
# box. Its node key lives in /var/lib/tailscale, a volume (see the end).
RUN codename="$(. /etc/os-release && echo "${VERSION_CODENAME}")" && \
	curl -fsSL "https://pkgs.tailscale.com/stable/ubuntu/${codename}.noarmor.gpg" \
		-o /usr/share/keyrings/tailscale-archive-keyring.gpg && \
	curl -fsSL "https://pkgs.tailscale.com/stable/ubuntu/${codename}.tailscale-keyring.list" \
		-o /etc/apt/sources.list.d/tailscale.list && \
	apt-get update && \
	DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends tailscale && \
	systemctl enable tailscaled.service && \
	rm -rf /var/lib/apt/lists/* && \
	tailscale version

# With the cyac host's credential tailscale-authkey, the box logs in by
# itself (see cyac-tailscale-up.service and the credential label below).
COPY cyac-tailscale-up.path cyac-tailscale-up.service /etc/systemd/system/
COPY --chmod=0755 tailscale-up.sh /usr/local/bin/cyac-tailscale-up
RUN systemctl enable cyac-tailscale-up.path

# The host writes /etc/resolv.conf; systemd-resolved would fight it.
RUN if dpkg -s systemd-resolved >/dev/null 2>&1; then apt-get purge -y systemd-resolved; fi

RUN curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin sh

# Node.js from nodejs.org (pi needs >= 22.19, newer than some distro builds),
# checked against the release's SHASUMS256.txt.
ARG NODE_VERSION=24.22.3
RUN case "$(dpkg --print-architecture)" in \
		amd64) arch=x64 ;; arm64) arch=arm64 ;; \
		*) echo "no Node.js build for $(dpkg --print-architecture)"; exit 1 ;; \
	esac && \
	tarball="node-v${NODE_VERSION}-linux-${arch}.tar.xz" && \
	cd /tmp && \
	curl -fsSLO "https://nodejs.org/dist/v${NODE_VERSION}/${tarball}" && \
	curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/SHASUMS256.txt" | grep " ${tarball}\$" | sha256sum -c - && \
	tar -xJf "${tarball}" -C /usr/local --strip-components=1 --no-same-owner \
		--exclude CHANGELOG.md --exclude LICENSE --exclude README.md && \
	rm "${tarball}" && \
	node --version && npm --version

# zellij from its GitHub release. The release's .sha256sum is of the binary
# inside the tarball, not of the tarball itself.
ARG ZELLIJ_VERSION=0.45.1
RUN case "$(dpkg --print-architecture)" in \
		amd64) arch=x86_64 ;; arm64) arch=aarch64 ;; \
		*) echo "no zellij build for $(dpkg --print-architecture)"; exit 1 ;; \
	esac && \
	url="https://github.com/zellij-org/zellij/releases/download/v${ZELLIJ_VERSION}/zellij-${arch}-unknown-linux-musl" && \
	tmp="$(mktemp -d)" && \
	curl -fsSL --retry 5 "${url}.tar.gz" | tar -xzf - -C "${tmp}" && \
	echo "$(curl -fsSL --retry 5 "${url}.sha256sum" | cut -d' ' -f1)  ${tmp}/zellij" | sha256sum -c - && \
	install -m 0755 "${tmp}/zellij" /usr/local/bin/zellij && \
	rm -rf "${tmp}" && \
	zellij --version

# Lix (lix.systems), multi-user, from its release tarball checked against
# the .sha256 next to it. See install-lix.sh.
ARG LIX_VERSION=2.96.0
RUN --mount=type=bind,source=install-lix.sh,target=/tmp/install-lix.sh \
	bash /tmp/install-lix.sh "${LIX_VERSION}"

# Configure systemd for a VM-like box with no consoles, udev or modules of its
# own: the host sets up devices, /etc/hosts, /etc/hostname and resolv.conf.
RUN systemctl mask -- \
		getty.target \
		console-getty.service \
		systemd-random-seed.service \
		etc-resolv.conf.mount \
		etc-hosts.mount \
		etc-hostname.mount \
		-.mount \
		systemd-remount-fs.service \
		systemd-sysusers.service \
		systemd-update-done.service \
		systemd-update-utmp.service \
		systemd-journal-catalog-update.service \
		modprobe@.service \
		systemd-modules-load.service \
		systemd-udevd.service \
		systemd-udevd-control.socket \
		systemd-udevd-kernel.socket \
		systemd-udev-trigger.service \
		systemd-udev-settle.service \
		systemd-hwdb-update.service \
		ldconfig.service \
		systemd-ask-password-console.path \
		systemd-ask-password-wall.path \
		man-db.timer \
		dpkg-db-backup.timer \
		e2scrub_all.timer \
		apt-daily-upgrade.timer \
		apt-daily.timer && \
	# docker.socket stays enabled, so Docker starts on first use.
	systemctl disable docker.service containerd.service systemd-logind.service && \
	mkdir -p /etc/systemd/system.conf.d /etc/systemd/journald.conf.d && \
	printf '%s\n' '[Manager]' 'LogLevel=info' 'LogTarget=console' \
		'SystemCallArchitectures=native' 'DefaultOOMPolicy=continue' \
		> /etc/systemd/system.conf.d/container-overrides.conf && \
	printf '%s\n' '[Journal]' 'Storage=persistent' \
		> /etc/systemd/journald.conf.d/persistent.conf && \
	systemctl set-default multi-user.target

# The login user is the base image's ubuntu (uid 1000), with passwordless sudo
# and lingering so its user manager runs without a login.
RUN usermod -aG sudo,docker ubuntu && \
	echo 'ubuntu ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/ubuntu && \
	chmod 0440 /etc/sudoers.d/ubuntu && \
	mkdir -p /var/lib/systemd/linger && \
	touch /var/lib/systemd/linger/ubuntu

# sshd, started on the first connection to port 22 by ssh.socket. The image
# has no host keys: sshd-keygen.service makes them at boot, and the drop-in
# drops its ConditionFirstBoot: a box with an emptied machine-id may not
# count as a first boot, and ssh-keygen -A only creates keys that are missing.
# The keys cyac gives the box are added to ubuntu's ~/.ssh/authorized_keys
# (see cyac-ssh-keys.service and the credential label below).
COPY cyac-sshd.conf /etc/ssh/sshd_config.d/cyac.conf
COPY cyac-ssh-keys.path cyac-ssh-keys.service /etc/systemd/system/
COPY --chmod=0755 ssh-keys.sh /usr/local/bin/cyac-ssh-keys
RUN mkdir -p /etc/systemd/system/sshd-keygen.service.d && \
	printf '%s\n' '[Unit]' 'ConditionFirstBoot=' 'ConditionPathIsReadWrite=/etc/ssh' \
		> /etc/systemd/system/sshd-keygen.service.d/cyac.conf && \
	systemctl enable cyac-ssh-keys.path && \
	systemctl is-enabled ssh.socket sshd-keygen.service

# systemd-growfs@-.service grows the root filesystem when the disk grows.
RUN echo '/dev/vda / ext4 defaults,x-systemd.growfs 0 1' > /etc/fstab

COPY tmpfiles-tmp.conf /etc/tmpfiles.d/tmp.conf

COPY xterm-ghostty.terminfo /tmp/xterm-ghostty.terminfo
RUN tic -x - < /tmp/xterm-ghostty.terminfo && rm /tmp/xterm-ghostty.terminfo

USER ubuntu
WORKDIR /home/ubuntu
RUN echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc && \
	echo 'export XDG_RUNTIME_DIR="/run/user/$(id -u)"' >> ~/.bashrc && \
	echo 'export XDG_RUNTIME_DIR="/run/user/$(id -u)"' >> ~/.profile && \
	touch ~/.hushlogin && \
	git config --global init.defaultBranch main
USER root

RUN rm -rf /etc/update-motd.d/* /etc/motd

# Named init so runtimes that look for an init (cyac, exe.dev's exetini) exec
# it as PID 1 rather than forking it.
COPY init-wrapper.sh /usr/local/bin/init

# Empty, not removed: each box generates its own machine ID on first boot,
# and an absent file would make systemd preset (re-enable) every unit. Keep
# this last, so no later apt-get install bakes in an ID. An image built on
# this one that installs packages should empty it again at its end.
RUN : > /etc/machine-id && \
	ln -sf /etc/machine-id /var/lib/dbus/machine-id

LABEL "cyac.nullvoid.space/login-user"="ubuntu"
# Credentials the cyac host writes to /run/cyac/credentials/<name>, if it
# has them: SSH keys added to ubuntu's authorized_keys, and a Tailscale auth key the
# box joins the tailnet with while logged out.
LABEL "cyac.nullvoid.space/credential.ssh-authorized-keys"="SSH public keys, one per line, added to ubuntu's ~/.ssh/authorized_keys"
LABEL "cyac.nullvoid.space/credential.tailscale-authkey"="Tailscale auth key, used while tailscaled is logged out"
# What outlives the image: once cyac reads image volumes, a box that moves
# to a newer image gets a rebuilt root but keeps these, filled from the
# image only the first time. Homes, logs (the journal too), tailscale's
# node key, and Docker's images and containers (containerd's too, for
# Docker's containerd image store), and /nix, so nix profiles and the store
# survive (Lix itself then comes from the image only on first seed; upgrade
# it with the script on lix.systems/install). Not all of /var/lib: dpkg's database there
# describes /usr, which comes from the new image.
# Last in this stage. An image built on this one can still write into them:
# BuildKit keeps such changes (the legacy builder drops them).
VOLUME ["/home", "/root", "/var/log", "/var/lib/tailscale", "/var/lib/docker", "/var/lib/containerd", "/nix"]
CMD ["/usr/local/bin/init"]


FROM minimal AS full

# The pi coding agent, system-wide. pi's own self-update needs sudo here,
# which the login user has.
ARG PI_VERSION=1.5.2
RUN npm install -g --no-fund --no-audit "@earendil-works/pi-coding-agent@${PI_VERSION}" && \
	npm cache clean --force && \
	pi --version

# Claude Code, system-wide, from npm, which installs Anthropic's native
# binary for this platform through an optional dependency. Like pi, its
# self-update needs sudo here; each image build takes the newest release
# unless the build pins a version.
ARG CLAUDE_CODE_VERSION=latest
RUN npm install -g --no-fund --no-audit "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" && \
	npm cache clean --force && \
	claude --version

# Antigravity CLI (`agy`), Google's coding agent, as its install script
# does it: the release manifest for this platform names the newest build and
# its SHA-512. Here system-wide in /usr/local/bin rather than ~/.local/bin,
# so a home seeded from an older image has it too; its self-update needs sudo.
RUN case "$(dpkg --print-architecture)" in \
		amd64|arm64) platform="linux_$(dpkg --print-architecture)" ;; \
		*) echo "no agy build for $(dpkg --print-architecture)"; exit 1 ;; \
	esac && \
	manifest="$(curl -fsSL --retry 5 "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/${platform}.json")" && \
	url="$(jq -er .url <<<"${manifest}")" && \
	tmp="$(mktemp -d)" && \
	curl -fsSL --retry 5 -o "${tmp}/pkg" "${url}" && \
	echo "$(jq -er .sha512 <<<"${manifest}")  ${tmp}/pkg" | sha512sum -c - && \
	if [[ "${url}" == *.tar.gz* ]]; then \
		tar -xzf "${tmp}/pkg" -C "${tmp}" antigravity && mv "${tmp}/antigravity" "${tmp}/pkg"; \
	fi && \
	install -m 0755 "${tmp}/pkg" /usr/local/bin/agy && \
	rm -rf "${tmp}" && \
	agy --version

# miniserve, a single-binary file server with a web UI, for cyac-public.service.
# Not packaged for 26.04 and its releases publish no checksums, so the
# hashes are pinned here; bump them with the version.
ARG MINISERVE_VERSION=0.35.0
RUN case "$(dpkg --print-architecture)" in \
		amd64) arch=x86_64 sum=c630ee030d5d9d83c88c5cc72f43ae215b0c214d64fd7afc92244fe369af2964 ;; \
		arm64) arch=aarch64 sum=732b1d5b30a3903580cee9ca24b2ff04ba2a5c78fa1ba6579dc5154fc431b40a ;; \
		*) echo "no miniserve build for $(dpkg --print-architecture)"; exit 1 ;; \
	esac && \
	curl -fsSL --retry 5 -o /tmp/miniserve \
		"https://github.com/svenstaro/miniserve/releases/download/v${MINISERVE_VERSION}/miniserve-${MINISERVE_VERSION}-${arch}-unknown-linux-musl" && \
	echo "${sum}  /tmp/miniserve" | sha256sum -c - && \
	install -m 0755 /tmp/miniserve /usr/local/bin/miniserve && \
	rm /tmp/miniserve && \
	miniserve --version

# T3 Code (t3.codes), a web UI for coding agents, from its GitHub release:
# the standalone build that its install script and npm launcher fetch into
# ~/.t3, here on the root disk as the `t3` command. Checked against the
# release's SHA256SUMS. T3's own service runs a copy in ~/.t3 (see
# cyac-t3-service below).
ARG T3_VERSION=0.1.14
RUN case "$(dpkg --print-architecture)" in \
		amd64) arch=x64 ;; arm64) arch=arm64 ;; \
		*) echo "no T3 Code build for $(dpkg --print-architecture)"; exit 1 ;; \
	esac && \
	tarball="t3-${T3_VERSION}-linux-${arch}.tar.gz" && \
	base="https://github.com/pingdotgg/t3code/releases/download/v${T3_VERSION}" && \
	cd /tmp && \
	curl -fsSLO --retry 5 "${base}/${tarball}" && \
	curl -fsSL --retry 5 "${base}/SHA256SUMS" | grep " ${tarball}\$" | sha256sum -c - && \
	mkdir -p /usr/local/lib/t3code && \
	tar -xzf "${tarball}" -C /usr/local/lib/t3code --strip-components=1 --no-same-owner && \
	rm "${tarball}" && \
	ln -s /usr/local/lib/t3code/t3 /usr/local/bin/t3 && \
	t3 --version

# User services get PATH from environment.d. Add ~/.local/bin, where the
# Claude Code installer and others put their command, so T3's service
# finds the agents. Sorts after Ubuntu's 99-environment, which sets PATH
# outright.
RUN echo 'PATH=$HOME/.local/bin:$PATH' > /etc/environment.d/99-local-bin.conf

# The image's pi files that the home links to (see below), and the script
# that sets the links, also for a home from an older image that has copies.
COPY pi-endpoints.ts /usr/local/share/cyac/pi/extensions/pi-endpoints.ts
COPY endpoint-presets.json /usr/local/share/cyac/pi/endpoint-presets.json
COPY endpoints /usr/local/share/cyac/pi/endpoints
COPY --chmod=0755 pi-links.sh /usr/local/bin/cyac-pi-links

# The agent notes for this environment, copied to ~/AGENTS.md (see below).
COPY AGENTS.container.md /usr/local/share/cyac/AGENTS.md
COPY --chmod=0755 agents-md.sh /usr/local/bin/cyac-agents-md

# Sets up T3 Code's own user service. Off by default: run `cyac-t3-service`.
COPY --chmod=0755 cyac-t3-service.sh /usr/local/bin/cyac-t3-service

# Start pi (with the web UI) in ubuntu's user manager at boot. Enabled for
# ubuntu only, not --global: there is one port 8787 to bind.
# cyac-public.service serves ~/public with miniserve on port 8788, the same way.
COPY pi.service cyac-public.service /etc/systemd/user/
RUN wants=/home/ubuntu/.config/systemd/user/default.target.wants && \
	mkdir -p "$wants" && \
	ln -s /etc/systemd/user/pi.service "$wants/pi.service" && \
	ln -s /etc/systemd/user/cyac-public.service "$wants/cyac-public.service" && \
	chown -R ubuntu:ubuntu /home/ubuntu/.config

USER ubuntu

# The pi web UI (/web), as a personal pi package of the login user. It comes
# from GitHub Packages, which needs a read:packages token even to install, so
# the build takes the token as the secret npm_token (see the README). It only
# ever sits in a tmpfs, so it never lands in a layer or the build log. The
# image keeps just the scope-to-registry line, so a later `pi update` needs
# only a token added to ~/.npmrc.
ARG PI_WEB_VERSION=
RUN --mount=type=secret,id=npm_token,uid=1000,required=true \
	--mount=type=tmpfs,target=/tmp/npm \
	printf '%s\n' '@containmentzone:registry=https://npm.pkg.github.com' > ~/.npmrc && \
	cp ~/.npmrc /tmp/npm/npmrc && \
	sed -n '1s|^|//npm.pkg.github.com/:_authToken=|p' /run/secrets/npm_token >> /tmp/npm/npmrc && \
	NPM_CONFIG_USERCONFIG=/tmp/npm/npmrc \
		pi install "npm:@containmentzone/pi-web-cyac${PI_WEB_VERSION:+@${PI_WEB_VERSION}}" && \
	pi list && \
	rm -rf ~/.npm

# A pi extension that adds the models of the endpoints listed in
# ~/.pi/agent/endpoints (the image lists the usual cyac service names), with
# presets that pick a few models from services that list hundreds. The
# extension and presets live on the root disk and the home links to them,
# so a newer image updates them; the list is the user's and is copied.
RUN cyac-pi-links

# Notes for coding agents about this environment. A copy, since the home is
# a volume filled from the image only once and the file is the user's.
RUN cyac-agents-md
USER root

# `cyac expose <box>` serves pi.service's web UI at pi.<box>.<root domain>.
LABEL "cyac.nullvoid.space/expose.pi"="8787"
# ...and ~/public (cyac-public.service) at public.<box>.<root domain>.
LABEL "cyac.nullvoid.space/expose.public"="8788"
# ...and T3 Code, once turned on with cyac-t3-service, at t3.<box>.<root domain>.
LABEL "cyac.nullvoid.space/expose.t3"="3773"
