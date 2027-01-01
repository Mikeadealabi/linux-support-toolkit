# Runbook

For each alert: confirm it, collect evidence, fix, verify, then record what happened.

## Service state is failed or inactive

```bash
systemctl status <service> --no-pager -l
journalctl -u <service> -n 50 --no-pager
systemctl cat <service>
```

Look for a configuration error, a missing file, wrong permissions, a port already in use (`ss -tulpn`) or an out-of-memory kill (`journalctl -k | grep -i oom`). Fix the cause, restart, then run the monitor again.

## Active but not answering

```bash
ss -tulpn | grep <port>
curl -v http://127.0.0.1:<port>/
ps -o pid,stat,wchan,cmd -p "$(systemctl show -p MainPID --value <service>)"
```

A process state of `T` means it is stopped and `D` means it is waiting on I/O. If nothing is listening, check the configured address and port.

## Restart limit reached

Do not raise the limit to silence the alert. Collect a bundle and escalate:

```bash
sudo bash bin/collect-logs.sh -s "1 hour ago" -u <service>
```

## Disk usage is high

```bash
df -h
sudo du -xh /var --max-depth=2 | sort -rh | head
journalctl --disk-usage
sudo lsof +L1
```

`lsof +L1` lists deleted files that a process still holds open: their space is not freed until the process closes them.

## Inode usage is high

Free space can look fine while no new files can be created.

```bash
df -i
sudo find /var -xdev -type f | cut -d/ -f1-4 | sort | uniq -c | sort -rn | head
```

## Memory usage is high

```bash
free -h
ps -eo pid,user,rss,comm --sort=-rss | head
journalctl -k --since today | grep -i -E 'oom|killed process'
```

## Ticket note template

```
Issue:        what the user or alert reported
Impact:       who or what was affected, and since when
Evidence:     commands run, log lines, bundle name
Root cause:   what actually failed (or "not yet known")
Action:       what was changed
Verification: how recovery was confirmed
Follow-up:    prevention, monitoring or escalation
```
