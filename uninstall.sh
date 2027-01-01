#!/usr/bin/env bash
# Remove the program and units. Config and logs are left in place.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }
systemctl disable --now support-monitor.timer 2>/dev/null || true
rm -f /etc/systemd/system/support-monitor.{service,timer}
rm -rf /opt/linux-support-toolkit
systemctl daemon-reload
echo "removed. Kept: /etc/linux-support-toolkit and /var/log/linux-support-toolkit.log"
