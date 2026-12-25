# reverse-engineering-anything-sandbox

A Docker workspace for agentic reverse engineering. You SSH in and prompt [opencode](https://opencode.ai), which only talks to the inference server you choose and drives [REA](https://github.com/morluto/rea), [zword](https://github.com/sai2fast/zword), [GhidraMCP](https://github.com/LaurieWired/GhidraMCP), [Kuna](https://github.com/Noelo-Lab/kuna), [JADX](https://github.com/skylot/jadx) and the [ponytail](https://github.com/DietrichGebert/ponytail) skills. The Fedora image also ships Ghidra, Android, .NET and firmware tools, [AFL++](https://github.com/AFLplusplus/AFLplusplus), [angr](https://angr.io), [Frida](https://frida.re), Python 3.15, OpenJDK, Rust and C/C++ toolchains, debuggers and fast CLI tools. It needs no internet access once built, and web search is off unless you enable it. It supports amd64 and arm64 and runs as an unprivileged user with every Linux capability dropped. SSH accepts only your public key.

## Setup

```sh
mkdir -p data    # becomes the home directory in the container
cat > .env <<EOF
SSH_PUBLIC_KEY=$(cat ~/.ssh/id_ed25519.pub)
INFERENCE_SERVER_URL=http://host.docker.internal:8000/v1
UID=$(id -u)
GID=$(id -g)
EOF
docker compose up -d --build
ssh -p 2222 agent@127.0.0.1    # then run: opencode
```

Both variables are mandatory. `INFERENCE_SERVER_URL` is an OpenAI-compatible endpoint; `host.docker.internal` is your own machine. Building takes about 7 GB of free memory (it uses every core; set `JOBS=2` in `.env` if it runs out); to skip it, use `docker compose pull && docker compose up -d` (on Linux, only if your uid is 1000). To use the `ghidra` tools, load a program with `ghidra-open binary`. Run `./tests/test.sh` to check the image.

### Podman

`podman.quadlets` is the same stack for rootless [Podman](https://podman.io) on Linux, as systemd units (tested with Podman 6.2). It expects `.env` and `data` in `~/rea`:

```sh
mkdir -p ~/rea/data && cp .env ~/rea/    # the .env file from above; UID, GID and JOBS are not needed
podman quadlet install podman.quadlets
systemctl --user start rea
```

After editing `~/rea/.env`, run `systemctl --user restart rea`: `VERSION` and web search work as with Docker. To update, run `podman pull` on the image, then restart. After changing `podman.quadlets` itself, install it again with `--replace`. The sandbox stops when you log out, unless you ran `loginctl enable-linger`.

Prefer this to `podman compose`, with which the agent cannot write to its home directory.

### Web search

Off by default: the agent does not even see the tool. To enable it, add these lines to `.env` and run `docker compose up -d`:

```sh
COMPOSE_PROFILES=search
WEB_SEARCH_URL=http://searxng:8080
```

This starts a private [SearXNG](https://docs.searxng.org) next to the workspace, which passes queries on to public search engines. To use your own instance, set only `WEB_SEARCH_URL`; it must allow the `json` format. opencode's cloud search providers stay blocked.

### Network isolation

**The container's network is not filtered.** The agent, and any program you run in there, can reach the internet and your local network. For sensitive work, hostile targets or air-gapped environments, put your own firewall around the container:

- allow only your inference server, and SearXNG if you use it;
- block your local network first (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `169.254.0.0/16`), so that nothing can discover your machines or leak data through them;
- leave web search off: queries leave the sandbox.

On Linux, filter in Docker's [`DOCKER-USER` chain](https://docs.docker.com/engine/network/packet-filtering-firewalls/); traffic to the host itself goes through `INPUT` instead. With Docker Desktop, run the workspace in a virtual machine and filter there.

### Versions

`latest` is the newest release. To stay on one, set `VERSION=v1.0.0` in `.env`: version tags never change. `edge` follows `main`.

### Offline systems

Each release has its image attached to the [releases page](https://github.com/Ximaz/reverse-engineering-anything-sandbox/releases) as an archive, split in parts under 2 GB, which fit on any USB stick. Copy the parts for your architecture (`amd64` or `arm64`), `SHA256SUMS` and `compose.yaml`, then on the offline machine:

```sh
sha256sum -c --ignore-missing SHA256SUMS
cat reverse-engineering-anything-sandbox-amd64.tar.zst.* | docker load
```

Write the `.env` file as above and run `docker compose up -d`, without `--build`. With Podman, copy `podman.quadlets` instead of `compose.yaml` and use `podman load`.

## License

Released under the [MIT License](LICENSE). The bundled tools keep their own licenses.
