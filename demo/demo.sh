#!/usr/bin/env bash
# Break-and-fix demo using a throwaway web service on 127.0.0.1:8099.
set -euo pipefail

usage() {
    echo "Usage: sudo ${0##*/} setup|crash|hang|check|fix|cleanup"
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MONITOR="$DIR/../bin/monitor-services.sh"
CONF="$DIR/monitor-demo.conf"
UNIT=/etc/systemd/system/demo-web.service

[[ $# -eq 1 ]] || { usage; exit 3; }
[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }

case "$1" in
    setup)
        install -m 644 "$DIR/demo-web.service" "$UNIT"
        rm -rf /run/support-toolkit-demo
        systemctl daemon-reload
        systemctl restart demo-web
        echo "demo-web is running on http://127.0.0.1:8099/"
        ;;
    crash) # the process dies
        systemctl kill -s SIGKILL demo-web
        sleep 1
        echo "demo-web killed: state is $(systemctl is-active demo-web || true)"
        ;;
    hang) # the process is alive but frozen, so systemd still says active
        systemctl kill -s SIGSTOP demo-web
        echo "demo-web frozen: state is $(systemctl is-active demo-web || true)"
        ;;
    check) bash "$MONITOR" -c "$CONF" ;;
    fix) bash "$MONITOR" -c "$CONF" -r ;;
    cleanup)
        systemctl kill -s SIGCONT demo-web 2>/dev/null || true
        systemctl stop demo-web 2>/dev/null || true
        systemctl reset-failed demo-web 2>/dev/null || true
        rm -f "$UNIT"
        rm -rf /run/support-toolkit-demo
        systemctl daemon-reload
        echo "demo removed"
        ;;
    *)
        usage
        exit 3
        ;;
esac
