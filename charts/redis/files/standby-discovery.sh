#!/bin/bash
set -euo pipefail
umask 077

# shellcheck source=charts/redis/files/transport.sh
source /shutdown/transport.sh
marker_file=${REDIS_STANDBY_WRITER_MARKER_FILE:?missing standby writer grant}
master_set=${REDIS_SHUTDOWN_MASTER_SET:?missing Sentinel master set}
data_host=${REDIS_STANDBY_SENTINEL_DATA_HOST:?missing advertised Redis address}
runtime=/run/redis-config/standby-discovery
mkdir -p "$runtime"

discovery_commands='+hello +ping +info +role +client|getname +client|id +client|setname +client|setinfo +command +sentinel|get-master-addr-by-name +sentinel|sentinels +sentinel|replicas +sentinel|master +sentinel|masters +subscribe +unsubscribe &+switch-master'
hash() { printf '%s' "$1" | sha256sum | awk '{print $1}'; }
discovery_user() {
    local username=$1 enabled=$2 password=$3
    [[ "$username" =~ ^[a-zA-Z0-9_-]+$ && -n "$password" ]]
    printf 'user %s reset %s #%s %s\n' "$username" "$enabled" "$(hash "$password")" "$discovery_commands"
}

{
    if [[ "${REDIS_USERNAME:-default}" != default ]]; then printf 'user default off\n'; fi
    discovery_user "${REDIS_USERNAME:-default}" on "$REDISCLI_AUTH"
    if [[ -n "${REDIS_DISCOVERY_USERNAME:-}" ]]; then
        discovery_user "$REDIS_DISCOVERY_USERNAME" on "$(< "${REDIS_DISCOVERY_PASSWORD_FILE:?}")"
    fi
    while IFS=$'\t' read -r username enabled _; do
        [[ -n "$username" ]] || continue
        discovery_user "$username" "$enabled" "$(< "/secrets/$username")"
    done < /config/users
} > "$runtime/users.acl"

write_config() {
    local password
    password=$(standby_observer_password)
    {
        printf 'sentinel resolve-hostnames yes\nsentinel announce-hostnames yes\n'
        printf 'sentinel monitor %s %s 6379 2\n' "$master_set" "$data_host"
        cat /config/sentinel.conf
        printf 'dir %s\naclfile %s/users.acl\n' "$runtime" "$runtime"
        printf 'sentinel auth-user %s redis-standby-observer\n' "$master_set"
        printf 'sentinel auth-pass %s "%s"\n' "$master_set" "$password"
    } > "$runtime/sentinel.conf"
}

writer_ready() {
    local marker role loaded
    [[ -r "$marker_file" ]] || return 1
    marker=$(< "$marker_file")
    [[ "$marker" =~ ^[0-9a-f]{32}$ ]] || return 1
    role=$(cli -h 127.0.0.1 -p 6379 ROLE 2>/dev/null) || return 1
    [[ "${role%%$'\n'*}" == master ]] || return 1
    loaded=$(cli -h 127.0.0.1 -p 6379 GET __redis_ha:writer-marker 2>/dev/null) || return 1
    [[ "$loaded" == "$marker" ]]
}

sentinel_pid=''
stop_sentinel() {
    if [[ -n "$sentinel_pid" ]]; then
        kill "$sentinel_pid" 2>/dev/null || true
        wait "$sentinel_pid" || true
        sentinel_pid=''
    fi
}
trap stop_sentinel EXIT
trap 'exit 0' TERM INT

# The dormant sidecar stays ready while the data container follows the other
# site. Only Redis readiness controls the shared Pod and replication endpoint.
while true; do
    if writer_ready; then
        if [[ -z "$sentinel_pid" ]]; then
            write_config
            redis-server "$runtime/sentinel.conf" --sentinel &
            sentinel_pid=$!
        elif ! kill -0 "$sentinel_pid" 2>/dev/null; then
            wait "$sentinel_pid"
            exit 1
        fi
    else
        stop_sentinel
    fi
    sleep 1
done
