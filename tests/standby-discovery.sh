#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
image=$(awk '$1 == "image:" {gsub(/"/, "", $2); print $2; exit}' "$root/charts/redis/values.yaml")
docker run --rm -i --network none --entrypoint bash \
    -v "$root/charts/redis/files:/shutdown:ro" "$image" -se <<'CONTAINER'
set -uo pipefail
mkdir -p /config /secrets /run/redis-config
export REDIS_PASSWORD_FILE=/secrets/redis-password
export REDIS_STANDBY_WRITER_MARKER_FILE=/tmp/writer-marker
export REDIS_SHUTDOWN_MASTER_SET=redis
export REDIS_STANDBY_SENTINEL_DATA_HOST=localhost
echo fixture-secret > "$REDIS_PASSWORD_FILE"
echo fixture-client > /secrets/app
printf 'app\ton\t+@all\t~app:*\t&app:*\n' > /config/users
printf 'bind 0.0.0.0\nprotected-mode yes\nport 26379\n' > /config/sentinel.conf
touch "$REDIS_STANDBY_WRITER_MARKER_FILE"
redis-server --bind 127.0.0.1 --port 6379 --requirepass fixture-secret --save '' --daemonize yes
export REDISCLI_AUTH=fixture-secret
source /shutdown/transport.sh
observer_password=$(standby_observer_password)
redis-cli -e ACL SETUSER redis-standby-observer on ">$observer_password" +ping +info +role '+client|setname' '+client|setinfo'
bash /shutdown/standby-discovery.sh &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true' EXIT

client() { REDISCLI_AUTH=fixture-client timeout 2 redis-cli --user app -p 26379 --raw -e "$@"; }
wait_until() {
    for _ in {1..25}; do
        if "$@"; then return 0; fi
        sleep 0.2
    done
    printf 'Timed out waiting for %s\n' "$1" >&2
    return 1
}
closed() { ! timeout 1 redis-cli -p 26379 --raw PING >/dev/null 2>&1; }
published() {
    local address observed fresh
    address=$(client SENTINEL GET-MASTER-ADDR-BY-NAME redis 2>/dev/null) || return 1
    [[ "$address" == localhost$'\n'6379 ]] || return 1
    observed=$(client SENTINEL MASTER redis) || return 1
    fresh=$(awk '$0 == "info-refresh" { getline; print; exit }' <<< "$observed")
    [[ "$fresh" =~ ^[0-9]{1,4}$ ]] && (( fresh < 5000 ))
}

# A persisted grant alone cannot trigger discovery if Redis has a different marker.
marker=0123456789abcdef0123456789abcdef
printf '%s\n' "$marker" > "$REDIS_STANDBY_WRITER_MARKER_FILE"
sleep 2
closed
redis-cli -e SET __redis_ha:writer-marker "$marker"
wait_until published
if client SENTINEL FAILOVER redis; then
    echo 'Discovery credential allowed a Sentinel mutation' >&2
    exit 1
fi
# Clearing the grant immediately withdraws discovery even before the data process is restarted.
: > "$REDIS_STANDBY_WRITER_MARKER_FILE"
wait_until closed
printf '%s\n' "$marker" > "$REDIS_STANDBY_WRITER_MARKER_FILE"
wait_until published
redis-cli -e REPLICAOF 127.0.0.1 6399
wait_until closed
echo 'PASS: standby Sentinel requires the active grant and a primary data role; discovery credentials cannot change it'
CONTAINER
