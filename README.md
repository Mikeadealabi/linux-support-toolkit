# Linux Support Toolkit

A small Bash project for two everyday Linux support jobs:

1. **Collect evidence.** Gather logs and system facts into one redacted support bundle that can be attached to a ticket.
2. **Watch services.** Check systemd services, HTTP endpoints, disk, inodes and memory, and optionally restart what has failed, with a limit so it never restarts forever.

It uses Bash and the standard tools already on a Linux server. Built and tested on Ubuntu.

## Layout

| Path | Purpose |
| --- | --- |
| `bin/collect-logs.sh` | Builds the support bundle |
| `bin/monitor-services.sh` | Health checks and service recovery |
| `lib/common.sh` | Shared logging and secret redaction |
| `config/monitor.conf` | Services, thresholds and restart limits |
| `systemd/` | Service and timer that run the monitor every 5 minutes |
| `demo/` | A throwaway web service you can break and recover |
| `tests/test.sh` | Tests that need neither root nor systemd |
| `docs/runbook.md` | What to do when a check fails |

## Quick start

```bash
git clone https://github.com/Mikeadealabi/linux-support-toolkit.git
cd linux-support-toolkit

bash tests/test.sh
bash bin/monitor-services.sh
sudo bash bin/collect-logs.sh -o /tmp/bundles -u cron
```

Requirements: Bash 4.4 or later, systemd and coreutils. `curl` is needed for HTTP checks, and `python3` for the demo.

## Demo: break it, then fix it

```bash
sudo bash demo/demo.sh setup     # start a small web service on 127.0.0.1:8099
sudo bash demo/demo.sh check     # everything OK, exit code 0

sudo bash demo/demo.sh crash     # kill the process
sudo bash demo/demo.sh check     # CRIT: state is failed
sudo bash demo/demo.sh fix       # restart it and verify that it recovered

sudo bash demo/demo.sh hang      # freeze it: systemd still reports "active"
sudo bash demo/demo.sh check     # CRIT: active but not answering
sudo bash demo/demo.sh fix

sudo bash demo/demo.sh cleanup
```

The `hang` case is the interesting one. A service can be `active` and still be useless to its users, so the monitor also asks it for a response.

## Collecting logs

```bash
sudo bash bin/collect-logs.sh [-o DIR] [-s "2 hours ago"] [-u nginx] [-u ssh]
```

The result is `support-<host>-<timestamp>.tar.gz` with a SHA-256 checksum. It contains:

- `summary.txt`: failed units, full filesystems, out-of-memory kills and the most repeated errors
- `system.txt`, `resources.txt`, `network.txt`, `services.txt`
- `logs/`: journal errors, kernel messages, the units you asked for and syslog

The collector only reads from the host. A missing command or a permission problem is recorded in the bundle instead of stopping the run.

## Monitoring services

```bash
bash bin/monitor-services.sh [-c CONFIG] [-r]
```

| Exit code | Meaning |
| --- | --- |
| 0 | OK |
| 1 | Warning, including "recovered after restart" |
| 2 | Critical |
| 3 | Usage or configuration error |

To install it under `/opt` and run it on a systemd timer:

```bash
sudo bash install.sh
systemctl list-timers support-monitor.timer
journalctl -u support-monitor -n 30
sudo bash uninstall.sh
```

Automatic restart is off by default. Turn it on with `AUTO_RESTART=true` in `/etc/linux-support-toolkit/monitor.conf`.

Before planned work on a service, stop the monitor from restarting it:

```bash
sudo touch /var/lib/linux-support-toolkit/nginx.maintenance
```

## Design decisions

- **Restarts are limited** (3 in 15 minutes by default). A service that keeps failing needs a person, not a loop.
- **A restart is verified.** The monitor checks health again rather than trusting the exit status of `systemctl restart`.
- **A recovery is still a warning,** because the root cause has not been found yet.
- **One run at a time,** using `flock`, so two runs cannot restart the same service together.
- **Bundles are private.** Files are created with `umask 077` and common secrets are masked.

## Limitations

- Redaction is best-effort and pattern based. Review a bundle before sharing it. It can still contain usernames, hostnames and IP addresses.
- The monitor reports to its log and exit code only. It sends no email or chat alerts.
- The config file is executed as Bash, so only root should be able to edit it.
- This is a learning and demonstration project, not a replacement for tools such as Prometheus, Nagios or `sos report`.

## Licence

MIT
