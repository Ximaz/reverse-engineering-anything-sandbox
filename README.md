# reverse-engineering-anything-sandbox

A Docker workspace for agentic reverse engineering. You SSH in and prompt [opencode](https://opencode.ai), which only talks to the inference server you choose and drives [REA](https://github.com/morluto/rea), [zword](https://github.com/sai2fast/zword), [GhidraMCP](https://github.com/LaurieWired/GhidraMCP), [Kuna](https://github.com/Noelo-Lab/kuna), [JADX](https://github.com/skylot/jadx) and the [ponytail](https://github.com/DietrichGebert/ponytail) skills. The Fedora image also ships Ghidra, Android, .NET and firmware tools, [AFL++](https://github.com/AFLplusplus/AFLplusplus), [angr](https://angr.io), [Frida](https://frida.re), Python 3.15, OpenJDK, Rust and C/C++ toolchains, debuggers and fast CLI tools. Its only outbound connection is to the model you point it at — every other connection is dropped, so a target under analysis cannot phone home — and web search is off unless you connect your own search server. It supports amd64 and arm64 and runs as an unprivileged user with every Linux capability dropped. SSH accepts only your public key.

## Setup

```sh
mkdir -p data    # shared with the container as /data
cat > .env <<EOF
SSH_PUBLIC_KEY=$(cat ~/.ssh/id_ed25519.pub)
INFERENCE_SERVER_URL=http://host.docker.internal:8000/v1
UID=$(id -u)
GID=$(id -g)
EOF
docker compose up -d --build
ssh -p 2222 agent@127.0.0.1    # then run: opencode
```

Both variables are mandatory. `INFERENCE_SERVER_URL` is an OpenAI-compatible endpoint; `host.docker.internal` is your own machine. Building takes about 7 GB of free memory (it uses every core; set `JOBS=2` in `.env` if it runs out); to skip it, use `docker compose pull && docker compose up -d` (on Linux, only if your uid is 1000). To use the `ghidra` tools, load a program with `ghidra-open /data/binary`. Run `./tests/test.sh` to check the image and `./tests/firewall.sh` to check the egress lock.

### Networking

The container has **no general internet access**. A small `gateway` service holds the only network; it firewalls egress to the inference server alone and publishes the SSH port, and the `rea` container shares its network namespace, so the lock covers everything the agent and any analyzed target do. The allowlist is built from `INFERENCE_SERVER_URL` each time the gateway starts, so changing the model URL (an upgrade or a different provider) is picked up on the next `docker compose up` — nothing to edit. If the server will not resolve, the gateway fails closed and `rea` never gets a network.

This suits malware and firmware work: a target cannot call home. Point `INFERENCE_SERVER_URL` at a host and port the gateway can reach (an IP, or a resolvable name). To allow open internet instead, drop the `network_mode` and `depends_on` from the `rea` service, give it back the `ports` and `extra_hosts`, and remove the `gateway` service.

### Web search

Off by default: the agent does not even see the tool. To enable it, run your own [SearXNG](https://docs.searxng.org) server with `json` listed under `search.formats` in its `settings.yml`, then set its address in `.env` and run `docker compose up -d`:

```sh
WEB_SEARCH_URL=http://host.docker.internal:8080
```

Any server that answers SearXNG's `/search?q=…&format=json` works. The firewall opens for that address only, and opencode's built-in cloud providers stay blocked. The agent gets titles, links and excerpts, but cannot open the pages. Keep it off for hostile targets: what the agent searches for does leave the sandbox.

### Versions

`latest` is the newest release. To stay on one, set `VERSION=v1.0.0` in `.env`: version tags never change. `edge` follows `main`.

### Offline systems

Each release has its image attached to the [releases page](https://github.com/Ximaz/reverse-engineering-anything-sandbox/releases) as an archive, split in parts under 2 GB, which fit on any USB stick. Copy the parts for your architecture (`amd64` or `arm64`), `SHA256SUMS` and `compose.yaml`, then on the offline machine:

```sh
sha256sum -c --ignore-missing SHA256SUMS
cat reverse-engineering-anything-sandbox-amd64.tar.zst.* | docker load
```

Write the `.env` file as above and run `docker compose up -d`, without `--build`.

## License

Released under the [MIT License](LICENSE). The bundled tools keep their own licenses.
