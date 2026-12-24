#!/bin/bash
# Verifies the egress gateway: traffic to the configured inference server is allowed,
# and to WEB_SEARCH_URL when set; everything else is dropped.
# Hermetic — needs no internet: the "model" is a listener on a private test network,
# and the blocked probe is expected to fail to connect.
set -euo pipefail
image=${1:-ghcr.io/ximaz/reverse-engineering-anything-sandbox}
net=fw-$$
docker network create "$net" >/dev/null
trap 'docker rm -f model-$$ gw-$$ app-$$ >/dev/null 2>&1; docker network rm "$net" >/dev/null 2>&1' EXIT

# Stand-in model: an HTTP listener on :9000. Address it by IP, as a real deployment
# points INFERENCE_SERVER_URL at the model's host:port.
docker run -d --rm --network "$net" --name "model-$$" --entrypoint python3 "$image" \
    -m http.server 9000 >/dev/null
docker exec -d "model-$$" python3 -m http.server 9001 # the search server
docker exec -d "model-$$" python3 -m http.server 9002 # something else on that host
sleep 1
model_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "model-$$")
# Gateway: allow only the model.
docker run -d --rm --network "$net" --name "gw-$$" --user root \
    --cap-drop ALL --cap-add NET_ADMIN --entrypoint egress-firewall \
    -e INFERENCE_SERVER_URL="http://$model_ip:9000/v1" -e WEB_SEARCH_URL="http://$model_ip:9001" "$image" >/dev/null
# Captured, not piped to `grep -q`: that exits on the match, and pipefail then reports docker's SIGPIPE as a failure.
default_drop() { [[ $(docker exec "gw-$$" nft list chain inet egress output 2>/dev/null) == *'policy drop;'* ]]; }
for _ in {1..20}; do
    default_drop && break
    sleep 1
done
# The agent side: zero caps, no network of its own, shares the gateway's namespace.
docker run -d --rm --network "container:gw-$$" --name "app-$$" --cap-drop ALL --entrypoint sleep "$image" 120 >/dev/null

fail=0
probe() { # host port  -> prints ALLOWED / BLOCKED
    docker exec "app-$$" timeout 6 bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null && echo ALLOWED || echo BLOCKED
}
check() { # label  got  want
    if [[ $2 == "$3" ]]; then echo "ok    $1 ($2)"; else echo "FAIL  $1: got $2 want $3"; fail=1; fi
}
check "model reachable"        "$(probe "$model_ip" 9000)" ALLOWED
check "search reachable"       "$(probe "$model_ip" 9001)" ALLOWED
check "other port on model"    "$(probe "$model_ip" 9002)" BLOCKED
check "arbitrary internet"     "$(probe 1.1.1.1 443)"      BLOCKED
# The drop policy must actually be the default, not an empty chain.
default_drop \
    && echo "ok    default-drop policy" || { echo "FAIL  no default-drop policy"; fail=1; }
exit $fail
