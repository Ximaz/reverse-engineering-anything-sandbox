#!/bin/bash
# Checks podman.quadlets with a local image: rootless Podman under systemd, in a privileged Fedora container.
# Usage: tests/podman.sh IMAGE
set -euo pipefail
cd "$(dirname "$0")/.."
host=podman-$$
trap 'docker rm -fv $host >/dev/null' EXIT
docker build -q -t podman-test - >/dev/null <<'EOF'
FROM fedora:45
RUN dnf -y -q install systemd podman passt openssh-clients && useradd -u 1000 dev && rpm --setcaps shadow-utils \
 && mkdir -p /var/lib/systemd/linger && touch /var/lib/systemd/linger/dev
CMD ["/sbin/init"]
EOF
# The volume gives the inner Podman a real file system: overlay cannot be stacked on overlay.
docker run -d --privileged --cgroupns=private --name "$host" -v /home/dev podman-test >/dev/null
as_dev() { docker exec -i -u dev -w /home/dev -e HOME=/home/dev -e XDG_RUNTIME_DIR=/run/user/1000 "$host" "$@"; }
for _ in {1..30}; do as_dev systemctl --user is-active -q default.target 2>/dev/null && break; sleep 1; done
as_dev sh -c 'cat > podman.quadlets' < podman.quadlets
repo=ghcr.io/ximaz/reverse-engineering-anything-sandbox
# Through a shell: Ubuntu's AppArmor blocks a rootless Podman that `docker exec` starts directly.
docker save "$1" | as_dev sh -c "podman load -q && podman tag '$1' '$repo:under-test'"

as_dev bash -s <<'EOF'
fail=0
check() { if out=$(eval "$2" 2>&1); then echo "ok    $1"; else echo "FAIL  $1"; echo "$out" | tail -20; fail=1; fi; }
remote() { ssh -n -p 2222 -i key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR agent@127.0.0.1 "$@"; }
up() { systemctl --user restart rea && for _ in {1..60}; do remote true 2>/dev/null && return; sleep 1; done; journalctl --user -n 30 --no-pager; return 1; }

ssh-keygen -q -t ed25519 -N '' -f key
mkdir -p rea/data
printf 'SSH_PUBLIC_KEY=%s\nINFERENCE_SERVER_URL=http://host.docker.internal:8000/v1\nVERSION=under-test\n' "$(cat key.pub)" > rea/.env
check "install"                    'podman quadlet install podman.quadlets'
check "start"                      'time up'
check "unprivileged"               'remote "id -u; grep CapBnd /proc/self/status" | tr -d "\n" | grep -x "1000CapBnd:.0*"'
check "files owned by the user"    'remote "touch x" && [[ $(stat -c %u rea/data/x) = $(id -u) ]]'
check "opencode runs"              'remote opencode --version'
check "host reachable by name"     'remote getent hosts host.docker.internal'
check "web search off by default"  '! systemctl --user is-active searxng'
printf 'COMPOSE_PROFILES=search\nWEB_SEARCH_URL=http://searxng:8080\n' >> rea/.env
check "web search on"              'up && remote "curl -sS --retry 30 --retry-delay 1 --retry-all-errors \"\$WEB_SEARCH_URL/search?q=fedora&format=json\"" | grep "\"results\""'
check "stop"                       'systemctl --user stop rea && [[ -z $(podman ps -aq) ]]'
df -h ~ | tail -1
exit $fail
EOF
