#!/usr/bin/env bash
# Install to /opt and enable the 5 minute timer. Existing config is kept.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

install -d /opt/linux-support-toolkit/{bin,lib,config} /etc/linux-support-toolkit
install -m 755 "$SRC"/bin/*.sh /opt/linux-support-toolkit/bin/
install -m 644 "$SRC"/lib/common.sh /opt/linux-support-toolkit/lib/
install -m 644 "$SRC"/config/monitor.conf /opt/linux-support-toolkit/config/
[[ -f /etc/linux-support-toolkit/monitor.conf ]] ||
    install -m 644 "$SRC"/config/monitor.conf /etc/linux-support-toolkit/monitor.conf
install -m 644 "$SRC"/systemd/support-monitor.{service,timer} /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now support-monitor.timer
echo "installed. Edit /etc/linux-support-toolkit/monitor.conf, then: systemctl list-timers support-monitor.timer"
