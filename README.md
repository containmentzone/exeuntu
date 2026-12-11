# exeuntu (minimal)

A fork of [boldsoftware/exeuntu](https://github.com/boldsoftware/exeuntu), the
exe.dev base image, with the exe.dev-specific parts removed: Shelley and its
headless Chromium, the `exeuntu` helper CLI, the bundled coding agents and
their exe.dev plugins, `/exe.dev/setup`, the MOTD, nginx and the exe.dev
branding.

What's left is an Ubuntu 26.04 dev box that boots systemd as PID 1 and acts
like a small VM under [cyac](https://github.com/containmentzone/cyacrt):

- `/usr/local/bin/init` mounts cgroup2 if needed and execs systemd.
- The login user is `ubuntu` (uid 1000, passwordless sudo, lingering),
  advertised with the `cyac.nullvoid.space/login-user` label.
- `/etc/fstab` grows the root filesystem on `/dev/vda` at boot.
- `/home`, `/root`, `/var/log`, `/var/lib/tailscale`, `/var/lib/docker`,
  `/var/lib/containerd` and `/nix` are declared `VOLUME`s, so they persist when a box moves to a newer image while the
  rest of the root is replaced (once cyac reads image volumes; today it
  ignores them).
- The host provides `/etc/resolv.conf`, `/etc/hosts` and `/etc/hostname`;
  systemd-resolved is not installed.
- OpenSSH server, started by `ssh.socket` on the first connection to port
  22, limited to post-quantum hybrid key exchange (`mlkem768x25519-sha256`
  and `sntrup761x25519-sha512`, see `/etc/ssh/sshd_config.d/cyac.conf`).
  The image has no host keys: each box generates its own at boot. The keys
  cyac gives the box as the credential `ssh-authorized-keys` (`cyac
  credential set`) are added to `ubuntu`'s `~/.ssh/authorized_keys`, each
  unless it is there already, whenever cyac writes them. Keys are only
  added: one taken off the credential stays in the file until removed.
- Tailscale from its apt repository, with `tailscaled` enabled but not
  logged in: run `sudo tailscale up` in the box, or give the box the cyac
  credential `tailscale-authkey` (`cyac credential set`), and
  `cyac-tailscale-up.service` logs in with it while `tailscaled` is
  logged out. It runs on every write of the key (cyac rewrites it each
  minute), so a failed login is retried and a replaced key is used. Use a
  reusable key if several boxes share it.
- The image asks for those two credentials with
  `cyac.nullvoid.space/credential.<name>` labels; the host writes them to
  `/run/cyac/credentials/<name>` (root, 0600).
- Tools: build-essential, Go, Python with pipx and uv, Node.js, git, gh,
  zellij, nano, Docker (started on first use through docker.socket), and the
  usual CLI basics.
- [Lix](https://lix.systems) as a multi-user install with flakes on;
  `nix-daemon.socket` starts the daemon on first use, so `ubuntu` uses
  nix without sudo. `/nix` is a volume, so profiles and the store
  survive a move to a newer image; Lix itself then comes from the image
  only on first seed; upgrade it with the upgrade script on
  [lix.systems/install](https://lix.systems/install/).
- Full image only: the [pi](https://github.com/earendil-works/pi) coding agent, with
  [pi-web-cyac](https://github.com/containmentzone/pi-web-cyac) installed
  for `ubuntu`. The user unit `pi.service` starts it at boot as `ubuntu`,
  in tmux (`tmux -L pi attach` to get the TUI), with the web UI on port
  8787 on all interfaces, so the cyac proxy can reach it at the box's
  address. The label `cyac.nullvoid.space/expose.pi=8787` makes
  `cyac expose <box>` serve it at `pi.<box>.<root domain>`. The web UI has no login of its own: the proxy asks for the box
  token, but other boxes on the same network reach it directly. Put
  overrides such as `PI_WEB_HOST=127.0.0.1` in `~/.config/pi-web.env`, and
  `systemctl --user stop pi` stops it.
- A pi extension, `~/.pi/agent/extensions/pi-endpoints.ts`, adds the
  models of OpenAI-compatible endpoints listed in `~/.pi/agent/endpoints`,
  usually cyac services such as a `cyac-inject` proxy. One per line,
  `[name] <base URL> [key=<api key>] [models=<pattern>,...]`, where
  `<base URL>/models` lists the models:

  ```
  nanogpt http://nanogpt.cyac.internal
  local http://llm.cyac.internal:8080/v1 models=qwen*,llama*
  ```

  The image's list has `http://nanogpt.cyac.internal` and
  `http://openrouter.cyac.internal` (named `openrouter-cyac`), so a box on a network with those
  services finds their models without setup. The name is the provider in
  `/model` (default: the first label of the host). It can't be one of pi's
  own providers such as `openrouter`, since pi would send that provider's
  stored key to the endpoint. The key takes pi's syntax (`$VAR`, `!command`, no spaces) and can
  be left out when a proxy adds the real one. An endpoint whose name or URL
  contains a provider ID from `~/.pi/agent/endpoint-presets.json` (in
  `models.json`'s format; the image has `nanogpt` and `openrouter`) gets
  only that provider's models, with its metadata, since those services list
  hundreds. `models=` keeps only the IDs that match (`*` matches anything).
  The rest comes from what the endpoint reports, else from pi's catalog
  when the ID is one it knows. pi asks each
  endpoint once at startup; one that doesn't answer yet (DNS or its gateway
  still coming up) is retried in the background, backing off to once a
  minute. `/endpoints` asks them all again; after editing the files,
  `/reload`. The NanoGPT preset tags the models its subscription covers with
  `[sub]` and `/usage` shows the subscription's daily and weekly use. The
  tags need the proxy's upstream at `https://nano-gpt.com/api` and the base
  URL ending in `/v1`, since the subscription's model list is outside
  `/api/v1`. The extension and the presets are links to
  `/usr/local/share/cyac/pi`, so they follow the image; replace a link
  with your own file to take it over. The endpoints list is a copy in the
  home volume and stays yours. `cyac-pi-links` sets the links (a home from
  before them has copies, each kept as `<name>.bak`) and copies the
  image's endpoints list when the home has none.
- Full image only: [Claude Code](https://code.claude.com), the `claude`
  command, installed system-wide from npm. Run `claude` and sign in. Its
  self-update needs `sudo npm install -g @anthropic-ai/claude-code@latest`
  here; each image build takes the newest release.
- Full image only: the [Antigravity CLI](https://antigravity.google/docs/cli/install),
  Google's coding agent, as `agy` in `/usr/local/bin`. Each image build
  takes the newest release from Google's release manifest, checked against
  its SHA-512. Run `agy` and sign in (it prints a URL to open in your own
  browser, then takes the code back); `sudo agy update` updates it.
- Full image only: `~/public`, served read-only by
  [miniserve](https://github.com/svenstaro/miniserve) on port 8788 with a
  browsable listing, `README.md` rendering and `.tar.gz` downloads of
  folders. The user unit `cyac-public.service` creates the directory if it
  is missing and starts at boot as `ubuntu`; the label
  `cyac.nullvoid.space/expose.public=8788` makes `cyac expose <box>` serve
  it at `public.<box>.<root domain>`. Like pi, it has no login of its own:
  the proxy asks for the box token, but other boxes on the same network
  reach it directly. Symlinks in `~/public` are followed, so a link
  publishes its target. Settings are miniserve's `MINISERVE_*` variables;
  put overrides in `~/.config/cyac-public.env`, e.g.
  `MINISERVE_ALLOWED_UPLOAD_DIR=/` to allow uploads, and
  `systemctl --user stop cyac-public` stops it.
- Full image only: [T3 Code](https://t3.codes), a web UI for coding
  agents, with the `t3` command from `/usr/local/lib/t3code`. It is off by
  default. Run `cyac-t3-service` once as `ubuntu` to turn it on: it copies
  that build to `~/.t3/runtime`, sets `T3CODE_HOST=0.0.0.0` and
  `T3CODE_PORT=3773` in `~/.t3/service.env` (unless already set) and runs
  `t3 service install`. That gives `ubuntu` T3's own user service,
  `t3code.service`, so T3 manages it from then on:
  `t3 service status|restart|uninstall`, and `t3 update` for new versions,
  since a newer image doesn't change the copy in `~/.t3`. The label
  `cyac.nullvoid.space/expose.t3=3773` makes `cyac expose <box>` serve it
  at `t3.<box>.<root domain>`. Unlike pi and `~/public`, it has a login of
  its own: each browser pairs once, with a link from `t3 pair` (swap its
  address for `https://t3.<box>.<root domain>`). It finds pi and Claude
  Code; install other agents yourself. User services have
  `~/.local/bin` on `PATH` for those.
- `~/AGENTS.md` tells coding agents about the environment (network
  isolation, which mounts persist, the `.cyac.internal.` DNS suffix, and
  `/run/cyac/box.json`, where cyac writes the box's exposed hosts). It is
  a copy of `/usr/local/share/cyac/AGENTS.md` and stays yours;
  `cyac-agents-md` copies it into a home that has none. A home that
  already has one keeps it when the image changes; compare it with
  `/usr/local/share/cyac/AGENTS.md` to pick up new notes.

pi-web-cyac comes from GitHub Packages, which needs a token with
`read:packages` even to install. The build takes it as the BuildKit secret
`npm_token`, so it stays out of the image; `make` reads it from
`$NPM_TOKEN`, or else from `gh auth token`:

```sh
NPM_TOKEN=ghp_... make
```

CI uses the job's `GITHUB_TOKEN`, which can read the package once the
package's settings (Manage Actions access) give this repository read
access, or a `PACKAGES_TOKEN` repository secret if one is set.
`NODE_VERSION`, `ZELLIJ_VERSION`, `LIX_VERSION`, `PI_VERSION`,
`T3_VERSION` and `PI_WEB_VERSION` are build args;
`PI_WEB_VERSION` defaults to the latest release.

## Images

The Dockerfile has two targets, pushed by CI with a `:<commit SHA>` tag
and, from `main`, `:latest`:

- `minimal` → `ghcr.io/containmentzone/exeuntu-minimal`: the box without
  pi, pi-web-cyac, the pi extension and `~/AGENTS.md`. Node.js stays. A
  base for other images; it builds without the `npm_token` secret
  (`make build-minimal`). Write into the volume paths (`/home`, …) with
  BuildKit, which keeps such changes, and if you install packages, empty
  `/etc/machine-id` again at the end (see the Dockerfile).
- `full` (the default) → `ghcr.io/containmentzone/exeuntu`: `minimal`
  plus everything pi, T3 Code and the `~/public` file server.

Build it with `make`. Running systemd under plain Docker works with the
flags in the Makefile's `run` target; the root grow unit fails there, since
there is no `/dev/vda`.

Apache 2.0, as upstream (see LICENSE).
