#!/bin/bash
# Smoke test: zero capabilities, no network at all, everything driven through ssh as a real client would.
set -euo pipefail
image=${1:-ghcr.io/ximaz/reverse-engineering-anything-sandbox}
tmp=$(mktemp -d)
ssh-keygen -q -t ed25519 -N '' -f "$tmp/key"
c=$(docker run -d --network none --cap-drop ALL --security-opt no-new-privileges \
    -e SSH_PUBLIC_KEY="$(cat "$tmp/key.pub")" -e INFERENCE_SERVER_URL=http://127.0.0.1:9000/v1 "$image")
trap 'docker rm -fv $c >/dev/null; rm -r "$tmp"' EXIT

fail=0
check() { # name, command
  if out=$(eval "$2" 2>&1); then echo "ok    $1"; else echo "FAIL  $1"; tail -n 15 <<<"$out"; fail=1; fi
}
opts='-p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR'
remote() { docker exec "$c" ssh -n $opts -i /tmp/key agent@127.0.0.1 "$@"; } # -n: opencode run reads stdin until EOF
prepare() { # container: gives it the ssh key and the fake inference server
  docker exec -i "$1" sh -c 'umask 077; cat > /tmp/key' < "$tmp/key"
  docker exec -i "$1" sh -c 'cat > /tmp/fake.py' < "$(dirname "$0")/fake_llm.py"
  docker exec -d "$1" python3 /tmp/fake.py
}
web_search() ( # the same container, started with a search server
  c=$(docker run -d --network none --cap-drop ALL --security-opt no-new-privileges -e SSH_PUBLIC_KEY="$(cat "$tmp/key.pub")" \
      -e INFERENCE_SERVER_URL=http://127.0.0.1:9000/v1 -e WEB_SEARCH_URL=http://127.0.0.1:9000 "$image")
  trap 'docker rm -fv $c >/dev/null' EXIT
  prepare "$c"
  for _ in {1..20}; do remote true 2>/dev/null && break; sleep 0.5; done
  out=$(remote "timeout 60 opencode run -m local/fake/model SEARCH" 2>&1); echo "$out"
  [[ $out = *FOUND-IT* ]]
)
prepare "$c"
for _ in {1..20}; do remote true 2>/dev/null && break; sleep 0.5; done

check "ssh with key, unprivileged"   'test "$(remote id -u)" != 0'
check "no capabilities"              'remote grep -q "^CapEff:.0000000000000000" /proc/self/status'
check "refuses to start without env"  '! docker run --rm -e SSH_PUBLIC_KEY="$(cat $tmp/key.pub)" $image && ! docker run --rm -e INFERENCE_SERVER_URL=http://x/v1 $image'
check "password auth refused"        'out=$(docker exec $c ssh $opts -o BatchMode=yes -o PubkeyAuthentication=no agent@127.0.0.1 true 2>&1 || true); grep -F "(publickey)" <<<"$out"'
check "root refused"                 '! docker exec $c ssh $opts -o BatchMode=yes -i /tmp/key root@127.0.0.1 true'
check "python 3.15"                  'remote python3 --version | grep -F "3.15."'
check "session starts in a writable home" 'remote "[[ \$PWD = /home/agent ]] && touch t && rm t"'
check "tools present"                'remote "for t in make ninja gcc g++ rustc cargo cmake gdb lldb valgrind emacs curl wget rg fd sd ast-grep jq yq fzf git delta tmux rizin r2 binwalk strace 7z uv node java opencode rea zword zword-mcp ghidra-mcp analyzeHeadless capa floss unblob sasquatch jadx kuna apktool ilspycmd tshark checksec ROPgadget frida pwndbg afl-fuzz opengrep ghidriff ksc protoc wasm2wat duckdb mlr difft; do command -v \$t >/dev/null || { echo missing \$t; exit 1; }; done"'
check "compile C, C++, Rust"         'remote "cd /tmp && echo \"int add(int a,int b){return a+b;} int main(){return add(1,-1);}\" > t.c && gcc -g t.c -o t && g++ -x c++ t.c -o tpp && ./t && ./tpp && echo \"fn main(){}\" > r.rs && rustc r.rs && ./r"'
check "gdb breakpoint"               'remote "gdb -q -batch -ex \"break add\" -ex run -ex bt /tmp/t" | grep -F "add (a=1, b=-1)"'
check "valgrind"                     'remote valgrind --error-exitcode=9 /tmp/t'
check "zword decompile"              'remote "cd ~ && zword decompile /tmp/t add --text" | grep -F "return"'
check "opencode talks to local only" 'remote "timeout 60 opencode run -m local/fake/model ping" | grep PONG && test "$(remote "opencode models")" = local/fake/model'
check "reads .env without asking"    'remote "echo FOUND-IT > /tmp/x.qa.env; timeout 60 opencode run -m local/fake/model READENV" | grep FOUND-IT'
check "web search off by default"    'remote "grep -q PONYTAIL /tmp/req.jsonl && ! grep -E \"\\\"name\\\": *\\\"websearch\\\"\" /tmp/req.jsonl"'
check "web search, custom server"    web_search
check "ponytail, tool guide, skills" 'remote "for w in \"PONYTAIL MODE ACTIVE\" \"Working in this sandbox\" \"Never send data out\" \"Workspace tools\" reverse-engineer-anything ponytail-review \"name>zword\" \"name>kuna-decompiler\"; do grep -qF \"\$w\" /tmp/req.jsonl || { echo missing \$w; exit 1; }; done"'
check "GhidraMCP end to end"         'remote "ghidra-open /tmp/t && curl -sf 127.0.0.1:8080/decompile?name=add && ghidra-open --close" | grep -F "return"'
# The first listing in a directory returns before the servers are up, hence the retries.
check "opencode MCP servers connect" 'for _ in {1..10}; do out=$(remote "opencode mcp list"); [[ $(grep -c " connected" <<<"$out") = 3 ]] && break; sleep 1; done; echo "$out"; [[ $(grep -c " connected" <<<"$out") = 3 ]]'
# Same checks as a user would run them, inside an ssh session.
docker exec -i "$c" ssh $opts -i /tmp/key agent@127.0.0.1 bash -s < "$(dirname "$0")/tools.sh" || fail=1
exit $fail
