# reverse-engineering-anything-sandbox

A Docker workspace for agentic reverse engineering. You SSH in and prompt [opencode](https://opencode.ai), which only talks to the inference server you choose and drives [REA](https://github.com/morluto/rea), [zword](https://github.com/sai2fast/zword), [GhidraMCP](https://github.com/LaurieWired/GhidraMCP) and the [ponytail](https://github.com/DietrichGebert/ponytail) skills. The Fedora image also ships Ghidra, Python 3.14, OpenJDK, Rust and C/C++ toolchains, debuggers and fast CLI tools. It needs no internet access once built, supports amd64 and arm64, and runs as an unprivileged user with every Linux capability dropped. SSH accepts only your public key.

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

Both variables are mandatory. `INFERENCE_SERVER_URL` is an OpenAI-compatible endpoint; `host.docker.internal` is your own machine. Building takes about 6 GB of free memory (set `JOBS` above 2 to compile zword with more threads); to skip it, use `docker compose pull && docker compose up -d` (on Linux, only if your uid is 1000). To use the `ghidra` tools, load a program with `ghidra-open /data/binary`. Run `./tests/test.sh` to check the image.

## License

Released under the [MIT License](LICENSE). The bundled tools keep their own licenses.
