#!/usr/bin/env bash
# Check services, HTTP endpoints, disk, inodes and memory. Optionally restart failed services.
# Exit codes (Nagios style): 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN (usage or config error).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"

usage() {
    cat <<EOF
Usage: ${0##*/} [-c CONFIG] [-r] [-h]
  -c FILE  config file (default: /etc/linux-support-toolkit/monitor.conf,
           falling back to config/monitor.conf in the project)
  -r       restart unhealthy services (same as AUTO_RESTART=true)
  -h       show this help
EOF
}

CONFIG=""
FORCE_RESTART=false
while getopts ':c:rh' opt; do
    case "$opt" in
        c) CONFIG="$OPTARG" ;;
        r) FORCE_RESTART=true ;;
        h) usage; exit 0 ;;
        :) die "option -$OPTARG needs a value" ;;
        *) usage >&2; exit 3 ;;
    esac
done

if [[ -z "$CONFIG" ]]; then
    CONFIG=/etc/linux-support-toolkit/monitor.conf
    [[ -f "$CONFIG" ]] || CONFIG="$SCRIPT_DIR/../config/monitor.conf"
fi
[[ -r "$CONFIG" ]] || die "cannot read config: $CONFIG"

# Defaults, overridden by the config file.
SERVICES=()
HTTP_CHECKS=()
DISK_MOUNTS=(/)
DISK_WARN=80 DISK_CRIT=90
MEM_WARN=80 MEM_CRIT=90
AUTO_RESTART=false
MAX_RESTARTS=3
RESTART_WINDOW=900
STATE_DIR=/var/lib/linux-support-toolkit
MEMINFO="${MEMINFO:-/proc/meminfo}"

# The config is sourced as shell code: keep it writable by root only.
# shellcheck source=../config/monitor.conf
source "$CONFIG" || die "failed to load config: $CONFIG"
[[ "$FORCE_RESTART" == true ]] && AUTO_RESTART=true

have systemctl || die "systemctl not found: this monitor needs a systemd based distro"

if ! mkdir -p "$STATE_DIR" 2>/dev/null || [[ ! -w "$STATE_DIR" ]]; then
    STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/linux-support-toolkit"
    mkdir -p "$STATE_DIR" || die "cannot create a state directory"
fi

# Stop overlapping runs from restarting the same service twice.
if have flock; then
    exec 9>"$STATE_DIR/.lock"
    flock -n 9 || die "another monitor run is already in progress"
fi

WORST=0
report() { # report CODE MESSAGE
    local code="$1" names=(OK WARN CRIT)
    shift
    log "${names[$code]}" "$@"
    if ((code > WORST)); then WORST=$code; fi
}

http_url_for() { # print the URL configured for a service, if any
    local entry
    for entry in "${HTTP_CHECKS[@]}"; do
        [[ "${entry%%|*}" == "$1" ]] && printf '%s' "${entry#*|}"
    done
}

# Sets REASON when the service is unhealthy.
service_healthy() {
    local svc="$1" state url
    state="$(systemctl is-active "$svc" 2>/dev/null)"
    if [[ "$state" != active ]]; then
        REASON="state is ${state:-unknown}"
        return 1
    fi
    url="$(http_url_for "$svc")"
    if [[ -n "$url" ]]; then
        have curl || { REASON="curl is missing, cannot check $url"; return 1; }
        if ! curl -fsS -o /dev/null --max-time 5 "$url" 2>/dev/null; then
            REASON="active but not answering on $url"
            return 1
        fi
    fi
    return 0
}

restart_service() {
    local svc="$1" history="$STATE_DIR/$1.restarts" now stamp recent=()
    now="$(date +%s)"
    if [[ -f "$history" ]]; then
        while read -r stamp; do
            ((now - stamp < RESTART_WINDOW)) && recent+=("$stamp")
        done <"$history"
    fi

    if ((${#recent[@]} >= MAX_RESTARTS)); then
        report 2 "service $svc: $REASON. Restart limit reached ($MAX_RESTARTS in ${RESTART_WINDOW}s), escalate: journalctl -u $svc -n 50"
        return
    fi

    printf '%s\n' "${recent[@]}" "$now" | grep . >"$history"
    log INFO "service $svc: $REASON. Restart attempt $((${#recent[@]} + 1)) of $MAX_RESTARTS"
    systemctl reset-failed "$svc" >/dev/null 2>&1
    systemctl restart "$svc" >/dev/null 2>&1

    # "restart succeeded" is not proof: verify the service is really healthy.
    local try
    for try in 1 2 3 4 5; do
        sleep 1
        if service_healthy "$svc"; then
            report 1 "service $svc: recovered after restart (check ${try}), find the root cause"
            return
        fi
    done
    report 2 "service $svc: still unhealthy after restart, $REASON"
}

check_service() {
    local svc="$1"
    if [[ "$(systemctl show -p LoadState --value "$svc" 2>/dev/null)" == not-found ]]; then
        report 2 "service $svc: not installed (check the name in $CONFIG)"
    elif service_healthy "$svc"; then
        report 0 "service $svc is healthy"
    elif [[ -e "$STATE_DIR/$svc.maintenance" ]]; then
        report 1 "service $svc: $REASON. In maintenance, not restarting"
    elif [[ "$AUTO_RESTART" == true ]]; then
        restart_service "$svc"
    else
        report 2 "service $svc: $REASON"
    fi
}

level_for() { # level_for VALUE WARN CRIT
    if (($1 >= $3)); then echo 2; elif (($1 >= $2)); then echo 1; else echo 0; fi
}

check_usage() { # check_usage LABEL DF_FLAGS MOUNT
    local used
    used="$(df "$2" "$3" 2>/dev/null | awk 'NR==2 {sub(/%/, "", $5); print $5}')"
    if [[ ! "$used" =~ ^[0-9]+$ ]]; then
        report 1 "$1 usage on $3: could not be read"
        return
    fi
    report "$(level_for "$used" "$DISK_WARN" "$DISK_CRIT")" "$1 usage on $3 is ${used}%"
}

check_memory() {
    local used
    used="$(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} END {if (t) printf "%d", (t-a)*100/t}' "$MEMINFO")"
    if [[ -z "$used" ]]; then
        report 1 "memory usage: could not be read"
        return
    fi
    report "$(level_for "$used" "$MEM_WARN" "$MEM_CRIT")" "memory usage is ${used}%"
}

for svc in "${SERVICES[@]}"; do check_service "$svc"; done
for mount in "${DISK_MOUNTS[@]}"; do
    check_usage disk -P "$mount"
    check_usage inode -Pi "$mount"
done
check_memory

STATUS=(OK WARNING CRITICAL)
log INFO "overall status: ${STATUS[$WORST]}"
exit "$WORST"
