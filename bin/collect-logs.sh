#!/usr/bin/env bash
# Collect diagnostics into one compressed, redacted support bundle.
# Read-only: it changes nothing on the host apart from writing the bundle.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"

usage() {
    cat <<EOF
Usage: ${0##*/} [-o DIR] [-s SINCE] [-u UNIT]... [-h]
  -o DIR    where to write the bundle (default: current directory)
  -s SINCE  journal time window (default: "24 hours ago")
  -u UNIT   also collect status and logs for this service (repeatable)
  -h        show this help
Run with sudo for the most complete bundle.
EOF
}

OUT_DIR="$PWD"
SINCE="24 hours ago"
UNITS=()
while getopts ':o:s:u:h' opt; do
    case "$opt" in
        o) OUT_DIR="$OPTARG" ;;
        s) SINCE="$OPTARG" ;;
        u) UNITS+=("$OPTARG") ;;
        h) usage; exit 0 ;;
        :) die "option -$OPTARG needs a value" ;;
        *) usage >&2; exit 3 ;;
    esac
done

mkdir -p "$OUT_DIR" || die "cannot create $OUT_DIR"
umask 077 # bundles can hold sensitive data

NAME="support-$(uname -n)-$(date +%Y%m%d-%H%M%S)"
WORK="$(mktemp -d)" || die "mktemp failed"
trap 'rm -rf "$WORK"' EXIT
ROOT="$WORK/$NAME"
mkdir -p "$ROOT/logs"

# capture FILE COMMAND...: append the command and its output. A failure never stops the run.
capture() {
    local file="$ROOT/$1" rc
    shift
    {
        printf '### %s\n' "$*"
        if have "$1"; then
            "$@" 2>&1
            rc=$?
            ((rc == 0)) || printf '(exit status %s)\n' "$rc"
        else
            printf '(skipped: %s is not installed)\n' "$1"
        fi
        printf '\n'
    } | redact >>"$file"
}

log INFO "collecting system information"
capture system.txt uname -a
capture system.txt cat /etc/os-release
capture system.txt uptime
capture system.txt id

log INFO "collecting resource usage"
capture resources.txt df -hT
capture resources.txt df -i
capture resources.txt free -h
capture resources.txt ps -eo pid,user,%cpu,%mem,stat,comm --sort=-%mem

log INFO "collecting network information"
capture network.txt ip -brief address
capture network.txt ip route
capture network.txt ss -tulpn
capture network.txt cat /etc/resolv.conf

log INFO "collecting service status"
capture services.txt systemctl --failed --no-pager
capture services.txt systemctl list-units --type=service --state=running --no-pager

log INFO "collecting logs since: $SINCE"
capture logs/journal-errors.log journalctl --no-pager -p err --since "$SINCE"
capture logs/kernel.log journalctl --no-pager -k --since "$SINCE"
for unit in "${UNITS[@]}"; do
    safe="${unit//[^A-Za-z0-9_.@-]/_}"
    capture services.txt systemctl status "$unit" --no-pager -l
    capture "logs/unit-$safe.log" journalctl --no-pager -u "$unit" --since "$SINCE" -n 2000
done
for file in /var/log/syslog /var/log/messages; do
    [[ -r "$file" ]] && capture "logs/$(basename "$file").log" tail -n 2000 "$file"
done

log INFO "writing summary"
ERRORS="$ROOT/logs/journal-errors.log"
{
    echo "Support bundle summary"
    echo "Host:      $(uname -n)"
    echo "Collected: $(date '+%Y-%m-%d %H:%M:%S %Z')"
    echo "Window:    since $SINCE"
    [[ $EUID -eq 0 ]] || echo "NOTE: not run as root, some logs may be missing."
    echo
    echo "== Failed units =="
    if have systemctl; then
        systemctl --failed --no-legend --no-pager 2>&1 | grep . || echo "none"
    else
        echo "systemctl not available"
    fi
    echo
    echo "== Filesystems at 80% or more =="
    df -P -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null |
        awk 'NR>1 {u=$5; sub(/%/, "", u); if (u+0 >= 80) print $6 " " $5}' | grep . || echo "none"
    echo
    echo "== Out-of-memory kills in the window =="
    grep -ciE 'out of memory|oom-kill' "$ROOT/logs/kernel.log" || true
    echo
    echo "== Most repeated errors =="
    # Strip timestamp and host, then mask PIDs and numbers so repeats group together.
    grep -vE '^(###|--|\(|$)' "$ERRORS" 2>/dev/null |
        sed -E 's/^[A-Z][a-z]{2} +[0-9]+ [0-9:]{8} [^ ]+ //; s/\[[0-9]+\]//; s/[0-9]+/N/g' |
        sort | uniq -c | sort -rn | head -n 10 | grep . || echo "none"
} | redact >"$ROOT/summary.txt"

BUNDLE="$OUT_DIR/$NAME.tar.gz"
tar -czf "$BUNDLE" -C "$WORK" "$NAME" || die "could not create $BUNDLE"
(cd "$OUT_DIR" && sha256sum "$NAME.tar.gz" >"$NAME.tar.gz.sha256")

# Under sudo, hand the files back to the person who ran the command.
if [[ $EUID -eq 0 && -n "${SUDO_USER:-}" ]]; then
    chown "$SUDO_USER" "$BUNDLE" "$BUNDLE.sha256"
fi

cat "$ROOT/summary.txt"
echo
log INFO "bundle ready: $BUNDLE"
log INFO "redaction is best-effort: review the contents before sharing"
